// 播放器和服务端之间的本机代理（只听 127.0.0.1）。播放器自己每次打开、每次跳转都要重新建连接，只有用户点了才开始取数据，
// 而且打开老格式时会在文件的头和尾之间串行来回、回头时把下过的数据再下一遍。代理做四件事：
//   1. 连接常热：和服务端的连接一直留着（多备一条空闲的），打开 / 跳转直接发请求；
//   2. 下过的留着：每一段的开头几 MB 留在内存里，播放器回头再要（TS / MPG 读完时长回到开头、跳回刚看过的地方）不用重下；
//   3. 看开头就知道后面要什么：认出文件格式，把播放器马上会去取的那一段（末尾的索引、时长）并行先取回来；
//   4. 提前取片头：用户的手指 / 鼠标刚落到一部片上（还没松开）就把开头约 1MB 取回来。
// 只代理「一个文件」形式的播放地址；HLS（.m3u8）不走这里。代理出任何问题，播放那边会改用原地址（见 feed.dart）。
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

// 这个文件只用 Dart 自己的库（不引 Flutter）：测速工具（tool/proxy_cli.dart）要把它单独编成命令行程序
/// 「重开过了」的通知（一个只会往上加的计数）
class Generation {
  int _v = 0;
  final List<void Function()> _l = [];
  int get value => _v;
  void bump() {
    _v++;
    for (final f in _l.toList()) {
      f();
    }
  }

  void addListener(void Function() f) => _l.add(f);
  void removeListener(void Function() f) => _l.remove(f);
}

/// 文件里从 start 开始的一段连续字节（最多留 cap 字节）
class _Seg {
  _Seg(this.start, this.cap, {this.pin = false, this.own = false});
  final int start, cap;
  bool own; // 是某个播放请求顺手留下的（它的进度取决于那个请求读得多快，别的请求不能等它）
  final bool pin; // 片头 / 提前取的末尾：不参与淘汰
  final List<Uint8List> chunks = [];
  int len = 0;
  bool live = true; // 还有数据在往里进
  int get end => start + len;
  final List<void Function()> _wait = [];

  Future<void> changed() {
    final c = Completer<void>();
    _wait.add(c.complete);
    return c.future;
  }

  void bump() {
    if (_wait.isEmpty) return;
    final w = List.of(_wait);
    _wait.clear();
    for (final f in w) {
      f();
    }
  }

  void add(List<int> c) {
    chunks.add(c is Uint8List ? c : Uint8List.fromList(c));
    len += c.length;
    bump();
  }

  void stop() {
    live = false;
    bump();
  }

  /// 从文件偏移 from 到这一段末尾的字节
  Iterable<Uint8List> read(int from) sync* {
    var o = start;
    for (final c in chunks) {
      final e = o + c.length;
      if (e > from) yield from <= o ? c : Uint8List.sublistView(c, from - o);
      o = e;
    }
  }

  Uint8List prefix(int n) {
    final b = BytesBuilder(copy: false);
    for (final c in chunks) {
      if (b.length >= n) break;
      b.add(c);
    }
    return b.toBytes();
  }
}

class _Res {
  int? total; // 整个文件多大
  String ctype = 'application/octet-stream';
  final List<_Seg> segs = [];
  int sniffed = 0; // 2 = 看完了
  int get bytes => segs.fold(0, (s, e) => s + e.len);

  /// 盖住 pos 的那一段；没有的话，正在进数据、而且马上就到 pos 的那一段（等它比另发一个请求快）
  _Seg? find(int pos) {
    _Seg? near;
    for (final s in segs) {
      if (s.start <= pos && pos < s.end) return s;
      if (s.live && !s.own && s.start <= pos && pos <= s.end + MediaProxy.skipAhead) near = s;
    }
    return near;
  }
}

class MediaProxy {
  MediaProxy._();
  static final MediaProxy i = MediaProxy._();

  /// 片头取多少：要盖住文件头 + 第一个关键帧 + 解码器出第一帧前要的那几帧
  static const headBytes = 1024 * 1024;
  static const skipAhead = 256 * 1024;
  static const parkAfter = Duration(seconds: 2), parkChunk = 64 * 1024;
  static const _segCap = 4 * 1024 * 1024, _resCap = 40 * 1024 * 1024, _tailMax = 32 * 1024 * 1024, _keep = 4;

  HttpServer? _srv;
  final String _secret = base64Url.encode(List.generate(18, (_) => Random.secure().nextInt(256)));
  final HttpClient _hc = HttpClient()
    ..idleTimeout = const Duration(seconds: 90)
    ..connectionTimeout = const Duration(seconds: 10)
    ..autoUncompress = false;
  final Map<String, _Res> _res = {};
  final Map<String, DateTime> _warmed = {};
  Timer? _warmTimer;
  DateTime _lastUse = DateTime(0);

  bool get running => _srv != null;

  /// 当前登录的服务端的媒体地址前缀（…/k/<会话>）；没登录是 null
  String? Function() base = () => null;

  /// App 现在在不在前台（由 main.dart 接上；测速工具里没有前后台，一直算在）
  bool Function() foreground = () => true;

  /// 用户的手指 / 鼠标落到了这部片上：列表里带了播放地址的，先把片头取回来
  void intent(String? playPath) {
    final b = base();
    if (b == null || playPath == null) return;
    prefetch('$b$playPath');
  }

  Future<void> start() async {
    if (_srv != null) return;
    final s = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _srv = s;
    s.listen((q) => _handle(q).catchError((_) {}), onError: (_) {});
    _warmTimer ??= Timer.periodic(const Duration(seconds: 25), (_) {
      // 最近十分钟用过才续：人走了就让连接自己断。App 不在前台也不续，免得在后台每 25 秒叫醒一次网络
      if (foreground() && DateTime.now().difference(_lastUse) < const Duration(minutes: 10)) {
        for (final o in _warmed.keys.toList()) {
          warm(o, force: true);
        }
      }
    });
  }

  /// 每重开一次加一：用着旧地址、还没放起来的片子据此重新打开
  final Generation generation = Generation();

  /// 从后台回来时查一下本机监听还在不在。iPhone / iPad 上应用被挂起后系统会把它收走，
  /// 而且连上去不是立刻失败，是一直没回应（片子就一直转圈）——不在了就重开
  DateTime _aliveAt = DateTime(0);
  Future<void> ensureAlive({bool notify = true}) async {
    final s = _srv;
    if (s == null) return;
    // 刚查过就不再查（连着开几部片时）
    final now = DateTime.now();
    if (now.difference(_aliveAt) < const Duration(seconds: 2)) return;
    _aliveAt = now;
    try {
      final c = await Socket.connect(InternetAddress.loopbackIPv4, s.port, timeout: const Duration(milliseconds: 400));
      c.destroy();
    } catch (_) {
      await restart();
      if (notify) generation.bump();
    }
  }

  /// 本机监听可能被系统收走（手机切后台久了）：播放失败时重开
  Future<void> restart() async {
    final s = _srv;
    _srv = null;
    await s?.close(force: true).catchError((_) {});
    await start().catchError((_) {});
  }

  /* ── 音画分开存放的文件 ──
   * 有的 MP4 把同一时刻的声音和画面存在相隔几百 MB 的两处（实测一部 2.4GB 的片，最远隔 845MB）。
   * 播放器读这种文件要在两处之间来回跳，每跳一次就是一个新请求：读 30 秒的内容要发 1449 个请求，
   * 只读画面或只读声音各只要 4 个。表现是跳转之后要等 3～17 秒。
   * 这里只负责认出来：同一部片的请求在相隔很远的两处之间来回交替。认出来以后由播放器那边
   * 把声音另开一路读（mpv_backend：audio-add），两路各读各的，就不用来回跳了 */
  static int served = 0; // 播放器一共发来过多少个取数据的请求（实测用）
  static void Function(String key)? onSplit;
  static final Set<String> _split = {};
  final Map<String, List<(DateTime, int)>> _jumps = {};
  static const _splitFar = 8 * 1024 * 1024;

  /// 这个地址（wrap 给出的本机地址）是不是已经认出来是音画分开存放的
  static bool isSplit(String localUrl) => _split.any((k) => localUrl.contains('/$k/'));

  void _noteJump(String key, int start) {
    if (_split.contains(key)) return;
    final now = DateTime.now(), l = _jumps.putIfAbsent(key, () => []);
    l.add((now, start));
    l.removeWhere((e) => now.difference(e.$1) > const Duration(seconds: 2));
    if (_jumps.length > 8) _jumps.remove(_jumps.keys.first);
    // 2 秒内至少 4 次「跳到很远的地方，而且回到了上上次那一带」：A B A B A B
    var n = 0;
    for (var i = 2; i < l.length; i++) {
      if ((l[i].$2 - l[i - 1].$2).abs() > _splitFar && (l[i].$2 - l[i - 2].$2).abs() < _splitFar) n++;
    }
    if (n < 4) return;
    _split.add(key);
    _jumps.remove(key);
    onSplit?.call(key);
  }

  bool _can(String url) => _srv != null && (url.startsWith('http://') || url.startsWith('https://')) && !url.contains('.m3u8');

  static String _ext(String url) => (RegExp(r'\.(\w{2,4})(?:\?|$)').firstMatch(url)?.group(1) ?? 'bin').toLowerCase();

  /// 播放器该用的地址：能代理就给本机地址，否则原样
  String wrap(String url) {
    if (!_can(url)) return url;
    return 'http://127.0.0.1:${_srv!.port}/$_secret/${base64Url.encode(utf8.encode(url))}/v.${_ext(url)}';
  }

  /// 这些格式没有文件头，播放器一定会去读文件末尾算时长：不等认出格式，开头和末尾同时去取
  static const _tailExt = {'ts', 'm2ts', 'mts', 'mpg', 'mpeg', 'vob'};
  /// 播放器算时长要读末尾多少：FFmpeg 7 起能让它只读 50KB（见 mpv_backend 的 duration_probesize），更老的固定读 250KB。
  /// 默认按老的来；播放那边确认是新版后改成 64KB
  static int tailBytes = 320 * 1024;
  static const _tailFirst = 64 * 1024;

  void _spawnTail(String url, _Res r) {
    r.sniffed = 2;
    // 还不知道文件多大，只能要「最后 N 字节」。要读 250KB 的分两路同时取：一路取后一半，另一路从更前面开始、取够前一半就断开
    if (tailBytes <= _tailFirst) {
      _suffix(url, r, tailBytes, tailBytes);
    } else {
      _suffix(url, r, tailBytes ~/ 2, tailBytes ~/ 2);
      _suffix(url, r, tailBytes, tailBytes - tailBytes ~/ 2);
    }
  }

  /// 取文件最后 n 字节里的前 keep 字节
  Future<void> _suffix(String url, _Res r, int n, int keep) async {
    _Seg? seg;
    try {
      final up = await _open(url, 'bytes=-$n', spare: false);
      final m = RegExp(r'bytes (\d+)-\d+/(\d+)').firstMatch(up.headers.value('content-range') ?? '');
      if (up.statusCode != 206 || m == null || int.parse(m.group(1)!) < headBytes) {
        up.listen((_) {}).cancel();
        return;
      }
      r.total ??= int.parse(m.group(2)!);
      seg = _Seg(int.parse(m.group(1)!), keep, pin: true);
      r.segs.add(seg);
      await for (final c in up) {
        if (!seg.live) break;
        seg.add(seg.len + c.length <= keep ? c : Uint8List.sublistView(Uint8List.fromList(c), 0, keep - seg.len));
        if (seg.len >= keep) break;
      }
    } catch (_) {
      if (seg != null && seg.len == 0) r.segs.remove(seg);
    }
    seg?.stop();
  }

  /// 和这个地址的服务器之间备好空闲连接
  void warm(String url, {bool force = false, int? conns}) {
    final u = Uri.tryParse(url);
    if (u == null || !u.hasScheme) return;
    final origin = u.origin;
    final last = _warmed[origin];
    if (!force && last != null && DateTime.now().difference(last) < const Duration(seconds: 20)) return;
    _warmed[origin] = DateTime.now();
    // 片头是分 4 路同时取的：备 4 条。同时发出去的请求各占一条连接，已经空闲着的会被直接拿来用
    for (var k = 0; k < (conns ?? _headCuts.length - 1); k++) {
      () async {
        try {
          final q = await _hc.openUrl('HEAD', Uri.parse('$origin/health'));
          final r = await q.close();
          await r.drain<void>();
        } catch (_) {}
      }();
    }
  }

  _Res _of(String url) {
    final r = _res.remove(url) ?? _Res();
    _res[url] = r;
    while (_res.length > _keep) {
      final old = _res.keys.first;
      for (final s in _res.remove(old)!.segs) {
        s.stop();
      }
    }
    return r;
  }

  void _learn(_Res r, HttpClientResponse up) {
    final cr = RegExp(r'/(\d+)$').firstMatch(up.headers.value('content-range') ?? '');
    if (cr != null) r.total = int.parse(cr.group(1)!);
    r.ctype = up.headers.value('content-type') ?? r.ctype;
  }

  void _trim(_Res r) {
    while (r.bytes > _resCap) {
      final i = r.segs.indexWhere((s) => !s.pin && !s.live);
      if (i < 0) break;
      r.segs.removeAt(i);
    }
  }

  /// 提前把这个地址开头的一段取回来（重复叫没关系）
  void prefetch(String url) {
    if (!_can(url)) return;
    _lastUse = DateTime.now();
    _head(url, _of(url));
  }

  /// 片头由代理自己去取，不跟着播放器的读法走：播放器读个开头就跳去文件末尾、或者往前跳几百 KB（MKV 的索引）再回来，
  /// 这一路都不断。新连接起步慢（头一个来回只能送十几 KB，逐回合翻倍），所以分 4 路同时取，少等两个来回
  static const _headCuts = [0, 128 * 1024, 256 * 1024, 512 * 1024, headBytes];
  void _head(String url, _Res r) {
    if (r.find(0) != null) return;
    if (r.sniffed == 0 && _tailExt.contains(_ext(url))) _spawnTail(url, r);
    for (var k = 0; k + 1 < _headCuts.length; k++) {
      _spawn(url, r, _headCuts[k], _headCuts[k + 1], pin: true);
    }
  }

  /// 把 [from, to) 取进一段里放着，不挂在哪个播放请求上；马上返回那一段（数据随后进来）
  _Seg _spawn(String url, _Res r, int from, int to, {bool pin = false}) {
    final seg = _Seg(from, to - from, pin: pin);
    r.segs.add(seg);
    () async {
      try {
        final up = await _open(url, 'bytes=$from-${to - 1}', spare: false);
        if (up.statusCode != 206) {
          up.listen((_) {}).cancel();
          throw const HttpException('不支持按范围取');
        }
        _learn(r, up);
        seg.bump();
        await for (final c in up) {
          if (!seg.live) break; // 没人要了（播放器跳走了 / 这部片被挤出去了）
          seg.add(c);
          if (from == 0) _sniff(url, r, seg);
          if (seg.len >= seg.cap) break; // 服务端给多了
        }
        if (from == 0 && seg.live) _sniff(url, r, seg, ended: true);
      } catch (_) {
        if (seg.len == 0) r.segs.remove(seg);
      }
      seg.stop();
    }();
    return seg;
  }

  /// 文件开头到手了：认格式，把播放器接下来马上要去取的那一段并行先取回来
  void _sniff(String url, _Res r, _Seg head, {bool ended = false}) {
    final total = r.total;
    // 每来一块就看一次，直到认出来或者看满 64KB（播放器可能只读十几 KB 就跳走，等不到 64KB）
    if (r.sniffed == 2 || total == null || (head.len < 2048 && !ended)) return;
    final from = tailStart(head.prefix(65536), total);
    if (from != null || ended || head.len >= 65536) r.sniffed = 2;
    if (from == null || from <= head.end + skipAhead || from >= total || total - from > _tailMax || r.find(from) != null) return;
    // 新连接起步慢（头一个来回只能送十几 KB，逐回合翻倍）：几百 KB 的索引分 4 路同时取，少等两三个来回
    final n = total - from > 256 * 1024 ? 4 : 1, step = ((total - from) / n).ceil();
    for (var a = from; a < total; a += step) {
      _spawn(url, r, a, min(a + step, total), pin: true);
    }
  }

  /// 看文件开头的字节，返回「播放器打开时会跳去读的那一段」从哪开始（一直到文件末尾）；不需要就返回 null。
  ///   TS / MPG：末尾几百 KB（算时长）；AVI：末尾的索引；MP4 / MOV：排在影片数据后面的索引（moov）；MKV：排在后面的 Cues
  static int? tailStart(Uint8List h, int total) {
    if (h.length < 12) return null;
    int u32(int p) => (h[p] << 24) | (h[p + 1] << 16) | (h[p + 2] << 8) | h[p + 3];
    int le32(int p) => h[p] | (h[p + 1] << 8) | (h[p + 2] << 16) | (h[p + 3] << 24);
    String four(int p) => String.fromCharCodes(h, p, p + 4);
    final tail = tailBytes;
    if (h.length > 376 && h[0] == 0x47 && h[188] == 0x47 && h[376] == 0x47) return max(0, total - tail);
    if (h.length > 396 && h[4] == 0x47 && h[196] == 0x47 && h[388] == 0x47) return max(0, total - tail); // m2ts
    if (u32(0) == 0x000001ba) return max(0, total - tail);
    if (four(0) == 'RIFF' && four(8) == 'AVI ') {
      for (var p = 12; p + 12 <= h.length;) {
        final size = le32(p + 4);
        if (four(p) == 'LIST' && four(p + 8) == 'movi') return p + 8 + size + (size & 1);
        p += 8 + size + (size & 1);
      }
      return null;
    }
    if (u32(0) == 0x1a45dfa3) return _mkvCues(h);
    // MP4 / MOV：一个个盒子走，碰到 mdat 就知道 moov 在它后面
    if (RegExp(r'^[a-z0-9 ]{4}$').hasMatch(four(4))) {
      for (var p = 0; p + 16 <= h.length;) {
        var size = u32(p);
        final type = four(p + 4);
        if (size == 1) size = u32(p + 8) * 4294967296 + u32(p + 12);
        if (type == 'moov' || type == 'moof') return null;
        if (type == 'mdat') return size == 0 ? null : p + size;
        if (size < 8) return null;
        p += size;
      }
    }
    return null;
  }

  static int? _mkvCues(Uint8List h) {
    var p = 0;
    // 读一个元素头：返回 (ID, 内容长度)，p 停在内容开头；读不了返回 null
    (int, int)? head() {
      if (p >= h.length) return null;
      var w = 1;
      while (w <= 4 && (h[p] & (0x80 >> (w - 1))) == 0) {
        w++;
      }
      if (w > 4 || p + w >= h.length) return null;
      var id = 0;
      for (var k = 0; k < w; k++) {
        id = (id << 8) | h[p + k];
      }
      p += w;
      var n = 1;
      while (n <= 8 && (h[p] & (0x80 >> (n - 1))) == 0) {
        n++;
      }
      if (n > 8 || p + n > h.length) return null;
      var size = h[p] & (0xff >> n);
      for (var k = 1; k < n; k++) {
        size = size * 256 + h[p + k];
      }
      p += n;
      return (id, size);
    }

    var e = head();
    if (e == null || e.$1 != 0x1a45dfa3) return null;
    p += e.$2;
    e = head();
    if (e == null || e.$1 != 0x18538067) return null;
    final seg = p;
    for (;;) {
      e = head();
      if (e == null || e.$1 == 0x1f43b675) return null;
      final end = p + e.$2;
      if (e.$1 != 0x114d9b74) {
        p = end;
        continue;
      }
      // SeekHead：找指向 Cues 的那一条
      while (p < end && p < h.length) {
        final s = head();
        if (s == null) return null;
        final sEnd = p + s.$2;
        if (s.$1 == 0x4dbb) {
          var isCues = false;
          int? pos;
          while (p < sEnd && p < h.length) {
            final f = head();
            if (f == null || p + f.$2 > h.length) return null;
            if (f.$1 == 0x53ab) isCues = f.$2 == 4 && h[p] == 0x1c && h[p + 1] == 0x53 && h[p + 2] == 0xbb && h[p + 3] == 0x6b;
            if (f.$1 == 0x53ac) {
              pos = 0;
              for (var k = 0; k < f.$2; k++) {
                pos = pos! * 256 + h[p + k];
              }
            }
            p += f.$2;
          }
          if (isCues && pos != null) return seg + pos;
        }
        p = sEnd;
      }
      return null;
    }
  }

  Future<void> _handle(HttpRequest q) async {
    final res = q.response;
    final seg = q.uri.pathSegments;
    if (seg.length < 2 || seg[0] != _secret || (q.method != 'GET' && q.method != 'HEAD')) {
      res.statusCode = 404;
      return res.close();
    }
    final String url;
    try {
      url = utf8.decode(base64Url.decode(seg[1]));
    } catch (_) {
      res.statusCode = 400;
      return res.close();
    }
    _lastUse = DateTime.now();
    final range = q.headers.value('range');
    final m = RegExp(r'^bytes=(\d+)-$').firstMatch(range ?? 'bytes=0-');
    // 播放器要的都是「从某处到结尾」；别的形式（HEAD、有头有尾的范围）原样转给服务端
    if (q.method == 'GET' && m != null) {
      served++;
      _noteJump(seg[1], int.parse(m.group(1)!));
      return _serve(q, url, int.parse(m.group(1)!), range != null);
    }
    await _pass(q, url, range);
  }

  Future<void> _serve(HttpRequest q, String url, int start, bool ranged) async {
    final res = q.response, r = _of(url);
    HttpClientResponse? up; // 手里没有这一段：现在就去取（顺便知道文件多大）
    try {
      if (start == 0) _head(url, r);
      for (var s = r.find(start); r.total == null && s != null && s.live; s = r.find(start)) {
        await s.changed(); // 片头那一路还没收到响应头
      }
      if (r.total == null || r.find(start) == null) {
        up = await _open(url, 'bytes=$start-');
        if (up.statusCode != 206) return await _relay(q, up);
        _learn(r, up);
      }
    } catch (_) {
      res.statusCode = 502;
      return res.close();
    }
    final total = r.total!;
    res.statusCode = ranged ? 206 : 200;
    res.headers
      ..contentType = ContentType.parse(r.ctype)
      ..contentLength = total - start
      ..set('accept-ranges', 'bytes')
      ..set('connection', 'close');
    if (ranged) res.headers.set('content-range', 'bytes $start-${total - 1}/$total');
    // 直接拿住这条连接：播放器一断开（跳转 / 关掉）马上能知道，好立刻放掉上游那条——不然它会在后台继续占带宽。
    // 响应头也随之先出去：播放器收到新连接的响应才会关掉旧连接
    final Socket out;
    try {
      out = await res.detachSocket();
    } catch (_) {
      up?.listen((_) {}).cancel();
      return;
    }
    var gone = false;
    final leftC = Completer<void>();
    void bye() {
      gone = true;
      if (!leftC.isCompleted) leftC.complete();
    }

    out.listen((_) {}, onDone: bye, onError: (_) => bye(), cancelOnError: true);
    out.done.then((_) => bye(), onError: (_) => bye());
    final left = leftC.future;
    // 安卓：播放器停下不读了（缓冲够了：暂停着的、预加载的下一部），过 2 秒就把这条连接掐掉，上游那一路也随之放掉；
    // 它想接着读时会从断的地方重新连过来（内核自己会重连；已经取到手的那段还留着，直接给）。
    // 原因：安卓 15 的内核（6.6）里，本机连接的接收方停读一阵再读，发送方要过很久才接着发——单独写程序在模拟器上量过，
    // 停 5 秒等 1.5 秒，停 20 秒等 7 秒；这期间播放器内核的读取线程出不来，跳转排在后面干等，
    // 表现为滑到预加载好的片子上第一次跳转要 2～7 秒（之后每次跳转都是新连接，就正常了）。
    // 必须是「掐掉」（linger 0，对方立刻收到复位）：正常关闭的结束标记排在没发完的数据后面，一样被堵着（试过，更糟）。
    // 每次只交给系统一小块：放得慢但一直在读的（缓冲满了以后按码率细水长流）每块都能在 2 秒内交完，不会被误掐
    Future<void> push() => Future.any([
          (Platform.isAndroid
                  ? out.flush().timeout(parkAfter, onTimeout: () {
                      try {
                        out.setRawOption(RawSocketOption(1, 13, Uint8List.fromList(const [1, 0, 0, 0, 0, 0, 0, 0]))); // SOL_SOCKET, SO_LINGER = {开, 0 秒}
                      } catch (_) {}
                      bye();
                    })
                  : out.flush())
              .catchError((_) => bye()),
          left,
        ]);
    // 一块一块交出去；中途对方走了 / 被掐了就停
    Future<void> give(List<int> c) async {
      for (var o = 0; o < c.length && !gone; o += parkChunk) {
        out.add(o == 0 && c.length <= parkChunk ? c : Uint8List.sublistView(c is Uint8List ? c : Uint8List.fromList(c), o, min(o + parkChunk, c.length)));
        await push();
      }
    }

    var pos = start;
    // 片头快给完时先把「片头之后」的请求发出去，等片头给完响应也到了，中间不断流
    Future<HttpClientResponse>? next;
    var nextAt = -1;
    void dropNext() {
      next?.then((u) => u.listen((_) {}).cancel(), onError: (_) {});
      next = null;
    }

    try {
      while (pos < total && !gone) {
        final s = up == null ? r.find(pos) : null;
        if (s != null) {
          if (next == null && pos < headBytes && pos >= headBytes ~/ 2 && headBytes < total && r.find(headBytes) == null) {
            nextAt = headBytes;
            next = _open(url, 'bytes=$nextAt-')..ignore();
          }
          if (pos < s.end) {
            final upTo = s.end;
            for (final c in s.read(pos).toList()) {
              await give(c);
            }
            pos = upTo;
          } else {
            await Future.any([s.changed(), left]);
          }
          continue;
        }
        // 手里没有：从服务端接着取，边给播放器边把开头一段留下
        if (up == null && next != null && nextAt == pos) {
          up = await next;
          next = null;
        }
        up ??= await _open(url, 'bytes=$pos-');
        if (up.statusCode != 206) throw const HttpException('后面的取不到');
        final seg = _Seg(pos, _segCap, own: true);
        r.segs.add(seg);
        _trim(r);
        final it = StreamIterator(up);
        up = null;
        try {
          while (!gone && await Future.any([it.moveNext(), left.then((_) => false)])) {
            final c = it.current;
            if (seg.live && seg.len < seg.cap) {
              seg.add(c);
            } else if (seg.live) {
              seg.stop();
            }
            await give(c);
            pos += c.length;
          }
        } finally {
          seg.stop();
          it.cancel().catchError((_) {}); // 没读完就取消 = 断开上游这条连接
        }
        if (pos < total && !gone) throw const HttpException('服务端提前断了');
      }
      if (!gone) await out.close().timeout(const Duration(seconds: 5));
    } catch (_) {}
    dropNext();
    // 一开头就向服务端要来的那一路，播放器没等到用就走了（快速换片 / 连着跳转）：也得放掉。
    // 不放的话它一直占着一条流和它那份收发窗口，攒到十几条，整条直连上别的请求一个字节也收不到，
    // 要等探活超时（4 秒）断开重连才恢复——实测 Windows 上放三四分钟必现一次
    try {
      up?.listen((_) {}).cancel();
    } catch (_) {}
    // 发了一半出错也是直接断开：播放器会从断的地方重连
    out.destroy();
  }

  Future<HttpClientResponse> _open(String url, String? range, {bool spare = true}) async {
    final q = await _hc.getUrl(Uri.parse(url));
    if (range != null) q.headers.set('range', range);
    final r = await q.close();
    // 这条连接被长下载占住了：马上补一条空闲的，下一次跳转直接用（只补一条：补多了会和眼下这次抢；4 条由定时保活补齐）
    if (spare) warm(url, force: true, conns: 1);
    return r;
  }

  Future<void> _relay(HttpRequest q, HttpClientResponse r) async {
    final res = q.response;
    res.bufferOutput = false;
    res.statusCode = r.statusCode;
    for (final k in const ['content-type', 'content-range', 'accept-ranges']) {
      final v = r.headers.value(k);
      if (v != null) res.headers.set(k, v);
    }
    if (r.contentLength >= 0) res.headers.contentLength = r.contentLength;
    if (q.method == 'HEAD') {
      r.listen((_) {}).cancel();
      return res.close();
    }
    try {
      await res.addStream(r);
    } catch (_) {}
    await res.close().catchError((_) {});
  }

  Future<void> _pass(HttpRequest q, String url, String? range) async {
    try {
      await _relay(q, await _open(url, range, spare: false));
    } catch (_) {
      try {
        q.response.statusCode = 502;
      } catch (_) {}
      q.response.close().catchError((_) {});
    }
  }
}
