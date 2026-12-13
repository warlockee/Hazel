// 播放器和服务端之间的本机代理（只听 127.0.0.1）。播放器自己每次打开、每次跳转都要重新建连接（HTTPS 下是两三个来回），
// 而且只有用户点了才开始取数据。代理做两件事：
//   1. 连接常热：和服务端的连接一直留着（多备一条空闲的），打开 / 跳转直接发请求；
//   2. 提前取片头：用户的手指 / 鼠标刚落到一部片上（还没松开）就把开头约 1MB 取回来，点开时第一帧的数据已经在本机。
// 只代理「一个文件」形式的播放地址；HLS（.m3u8）不走这里。代理出任何问题，播放那边会改用原地址（见 feed.dart）。
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

class _Head {
  _Head(this.url);
  final String url;
  final BytesBuilder buf = BytesBuilder(copy: false);
  int? total; // 整个文件多大
  String ctype = 'application/octet-stream';
  bool done = false, failed = false;
  final List<void Function()> _wait = [];
  Future<void> changed() {
    final c = Completer<void>();
    _wait.add(c.complete);
    return c.future;
  }

  void bump() {
    final w = List.of(_wait);
    _wait.clear();
    for (final f in w) {
      f();
    }
  }
}

class MediaProxy {
  MediaProxy._();
  static final MediaProxy i = MediaProxy._();

  /// 片头取多少：要盖住文件头 + 第一个关键帧 + 解码器出第一帧前要的那几帧
  static const headBytes = 1024 * 1024;
  static const _keep = 6;

  HttpServer? _srv;
  final String _secret = base64Url.encode(List.generate(18, (_) => Random.secure().nextInt(256)));
  final HttpClient _hc = HttpClient()
    ..idleTimeout = const Duration(seconds: 90)
    ..connectionTimeout = const Duration(seconds: 10)
    ..autoUncompress = false;
  final Map<String, _Head> _heads = {};
  final Map<String, DateTime> _warmed = {};
  Timer? _warmTimer;
  DateTime _lastUse = DateTime(0);

  bool get running => _srv != null;

  /// 当前登录的服务端的媒体地址前缀（…/k/<会话>）；没登录是 null
  String? Function() base = () => null;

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
      // 最近十分钟用过才续：人走了就让连接自己断
      if (DateTime.now().difference(_lastUse) < const Duration(minutes: 10)) {
        for (final o in _warmed.keys.toList()) {
          warm(o, force: true);
        }
      }
    });
  }

  /// 本机监听可能被系统收走（手机切后台久了）：播放失败时重开
  Future<void> restart() async {
    final s = _srv;
    _srv = null;
    await s?.close(force: true).catchError((_) {});
    await start().catchError((_) {});
  }

  bool _can(String url) => _srv != null && (url.startsWith('http://') || url.startsWith('https://')) && !url.contains('.m3u8');

  /// 播放器该用的地址：能代理就给本机地址，否则原样
  String wrap(String url) {
    if (!_can(url)) return url;
    final ext = RegExp(r'\.(\w{2,4})(?:\?|$)').firstMatch(url)?.group(1) ?? 'bin';
    return 'http://127.0.0.1:${_srv!.port}/$_secret/${base64Url.encode(utf8.encode(url))}/v.$ext';
  }

  /// 和这个地址的服务器之间备一条空闲连接
  void warm(String url, {bool force = false}) {
    final u = Uri.tryParse(url);
    if (u == null || !u.hasScheme) return;
    final origin = u.origin;
    final last = _warmed[origin];
    if (!force && last != null && DateTime.now().difference(last) < const Duration(seconds: 20)) return;
    _warmed[origin] = DateTime.now();
    () async {
      try {
        final q = await _hc.openUrl('HEAD', Uri.parse('$origin/health'));
        final r = await q.close();
        await r.drain<void>();
      } catch (_) {}
    }();
  }

  /// 提前把这个地址开头的一段取回来（重复叫没关系）
  void prefetch(String url) {
    if (!_can(url) || _heads.containsKey(url)) return;
    _lastUse = DateTime.now();
    final h = _heads[url] = _Head(url);
    while (_heads.length > _keep) {
      _heads.remove(_heads.keys.first);
    }
    () async {
      try {
        final q = await _hc.getUrl(Uri.parse(url));
        q.headers.set('range', 'bytes=0-${headBytes - 1}');
        final r = await q.close();
        final cr = RegExp(r'/(\d+)$').firstMatch(r.headers.value('content-range') ?? '');
        if (r.statusCode != 206 || cr == null) {
          h.failed = true;
          r.listen((_) {}).cancel();
        } else {
          h.total = int.parse(cr.group(1)!);
          h.ctype = r.headers.value('content-type') ?? h.ctype;
          await for (final c in r) {
            h.buf.add(c);
            h.bump();
          }
        }
      } catch (_) {
        h.failed = true;
      }
      h.done = true;
      if (h.failed || h.total == null) _heads.remove(url);
      h.bump();
    }();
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
    final m = RegExp(r'^bytes=(\d+)-(\d*)$').firstMatch(range ?? 'bytes=0-');
    final h = _heads[url];
    // 片头在手里、播放器要的是「从某处到结尾」：先给手里的，同时去取后面的
    if (q.method == 'GET' && h != null && !h.failed && m != null && m.group(2)!.isEmpty) {
      final start = int.parse(m.group(1)!);
      while (h.total == null && !h.done) {
        await h.changed();
      }
      if (h.total != null && start < min(headBytes, h.total!)) {
        return _fromHead(q, h, start, range != null);
      }
    }
    await _pass(q, url, range);
  }

  Future<void> _fromHead(HttpRequest q, _Head h, int start, bool ranged) async {
    final res = q.response, total = h.total!;
    res.bufferOutput = false;
    res.statusCode = ranged ? 206 : 200;
    res.headers
      ..contentType = ContentType.parse(h.ctype)
      ..contentLength = total - start
      ..set('accept-ranges', 'bytes');
    if (ranged) res.headers.set('content-range', 'bytes $start-${total - 1}/$total');
    var gone = false;
    unawaited(res.done.then((_) {}, onError: (_) {}).whenComplete(() => gone = true));
    // 片头已经取完的话，后面的现在就去要（片头还在路上就等它到头，免得两头的字节对不上）
    Future<HttpClientResponse?>? next;
    Future<HttpClientResponse?> rest(int from) => from >= total ? Future.value(null) : _open(h.url, 'bytes=$from-');
    if (h.done) next = rest(h.buf.length);
    var pos = start;
    try {
      for (;;) {
        final have = h.buf.length;
        if (pos < have) {
          res.add(Uint8List.sublistView(h.buf.toBytes(), pos, have));
          pos = have;
          await res.flush();
        }
        if (gone) break;
        if (h.done) {
          if (pos < h.buf.length) continue;
          break;
        }
        await h.changed();
      }
      if (!gone && pos < total) {
        final r = await (next ?? rest(pos));
        if (r != null) {
          if (r.statusCode != 206) throw const HttpException('后面的取不到');
          await res.addStream(r);
        }
      }
      await res.close();
    } catch (_) {
      unawaited(next?.then((r) => r?.listen((_) {}).cancel(), onError: (_) {}));
      res.close().catchError((_) {});
    }
  }

  Future<HttpClientResponse> _open(String url, String? range) async {
    final q = await _hc.getUrl(Uri.parse(url));
    if (range != null) q.headers.set('range', range);
    final r = await q.close();
    // 这条连接被长下载占住了：再备一条空闲的，下一次跳转 / 打开直接用
    warm(url, force: true);
    return r;
  }

  Future<void> _pass(HttpRequest q, String url, String? range) async {
    final res = q.response;
    try {
      final r = await _open(url, range);
      res.bufferOutput = false;
      res.statusCode = r.statusCode;
      for (final k in const ['content-type', 'content-range', 'accept-ranges']) {
        final v = r.headers.value(k);
        if (v != null) res.headers.set(k, v);
      }
      if (r.contentLength >= 0) res.headers.contentLength = r.contentLength;
      if (q.method == 'HEAD') {
        r.listen((_) {}).cancel();
        return await res.close();
      }
      await res.addStream(r);
      await res.close();
    } catch (_) {
      try {
        res.statusCode = 502;
      } catch (_) {}
      res.close().catchError((_) {});
    }
  }
}
