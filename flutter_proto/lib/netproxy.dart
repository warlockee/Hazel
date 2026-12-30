// 播放器和服务端之间的本机代理（只听 127.0.0.1）。播放器自己每次打开、每次跳转都要重新建连接，只有用户点了才开始取数据，
// 而且打开老格式时会在文件的头和尾之间串行来回、回头时把下过的数据再下一遍。代理做四件事：
//   1. 连接常热：和服务端的连接一直留着（多备一条空闲的），打开 / 跳转直接发请求；
//   2. 下过的留着：每一段的开头几 MB 留在内存里，播放器回头再要（TS / MPG 读完时长回到开头、跳回刚看过的地方）不用重下；
//   3. 看开头就知道后面要什么：认出文件格式，把播放器马上会去取的那一段（末尾的索引、时长）并行先取回来；
//   4. 提前取片头：用户的手指 / 鼠标刚落到一部片上（还没松开）就把开头约 1MB 取回来。
//   5. 分块取：一个来回要十几毫秒以上的服务器（不在同一个局域网），打开和跳转之后的数据不是一条连接一路取到底，
//      而是切成小块、同时用很多条连接取（见 _Burst）——新连接起步慢，一条连接要五个来回才送得完的 400KB，
//      十几条连接一个多来回就送完了；之后跟着播放器一直这样取下去，并且管住「已经要了还没到」的总量，
//      不让路上排起长队（排着队的旧数据会让下一次跳转白等，见 _Origin.window）。
// 只代理「一个文件」形式的播放地址；HLS（.m3u8）不走这里。代理出任何问题，播放那边会改用原地址（见 feed.dart）。
import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'rangepool.dart';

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
  _Seg(this.start, this.cap, {this.pin = false, this.own = false, this.temp = false});
  final int start, cap;
  bool own; // 是某个播放请求顺手留下的（它的进度取决于那个请求读得多快，别的请求不能等它）
  bool pin; // 片头 / 提前取的末尾 / 续播的落点：不参与淘汰
  bool spot = false; // 是续播落点那一段（只钉最新的一处，见 MediaProxy._resume）
  final bool temp; // 用完就扔：离落点已经很远的数据，播放器读过就不会回头（见 MediaProxy._work）
  _Burst? of; // 是哪一轮分块取取回来的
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

/// 一轮「分块取」：从 from 起，切成一块一块、用几条连接同时取。每条连接领一块（按文件里的先后顺序发下去），取完再领下一块——
/// 最前面的字节总是最先到齐，播放器是按顺序读的。两种用法：
///   · 定长的（片头、末尾的索引）：取到 limit 为止；
///   · 跟着播放器走的（打开 / 跳转之后）：先取落点起的 1MB，播放器接着往后读，limit 就跟着往后挪（MediaProxy._need），
///     一直取到文件末尾或者播放器走掉。
class _Burst {
  _Burst(this.url, this.target, this.res, this.origin, this.from, this.limit, this.pin, this.born)
      : next = from,
        fixedEnd = limit;
  final String url, target; // target = 请求行里的路径
  final _Res res;
  final _Origin origin;
  final int from, born;
  final bool pin; // 片头 / 末尾的索引：定下的那一段不参与淘汰，播放器走了也取完
  final int fixedEnd; // 一开始定下的那一段到哪为止
  int limit; // 分到这里为止（知道文件多大以后不超过文件末尾）
  int next; // 下一块从哪开始
  final List<(int, int)> holes = []; // 哪条连接中途断了，它没取完的那一截：排在最前面补
  final Map<RangeConn, _Fly> fly = {}; // 每条连接手上那一块
  final List<_Rest> idle = []; // 手上没活、等着领下一块的连接
  int flying = 0; // 已经要了、还没到手的字节
  int lastAny = 0; // 这一轮上一次来数据的时刻（哪条连接都算）
  Timer? watch;
  int workers = 0, dialing = 0; // 在干活的连接、正在建的连接
  int readers = 0; // 正从这一轮拿数据的播放请求
  int fails = 0; // 连着几次什么都没取到
  int errStatus = 0; // 服务器上一次回的错（见 MediaProxy._failed）
  bool stopped = false, over = false, eof = false;

  /// 认出格式后先去取的末尾索引。AVI、索引在末尾的 MP4：播放器读个开头马上就来读它（那时候它就有播放请求跟着了）；
  /// MKV：播放器头一次跳转才来读——不急在这一两秒，先让片头把首帧要的取完，过了 leadAfterMs 还没人来读，再和片头对半分着取
  bool lead = false;

  /// 续播要用的那两段（排在文件末尾的目录、续播的落点）：播放器一读完开头就来要，不等它来要、也不等 leadAfterMs
  bool rush = false;
  bool spot = false; // 取的是续播的落点（取回来的段要标上，见 _Seg.spot）

  /// MPG 跳转时（见 MediaProxy._grope）——keep：落点前后顺带取的那几截，没有播放请求跟着也取完
  /// （和 pin 一样，只是取回来的段照常参与淘汰）；probe：折半探的一下，只给定下的那一小段，播放器留下来了才跟着往后取
  bool keep = false, probe = false;

  /// 以「试探」的身份跟着这一轮的播放请求（MPG 跳转时退的那几步，见 MediaProxy._grope）：它多半读一下就走。
  /// 只剩它们跟着的时候这一轮先不要新的块（frozen），在途的照收——它走了就此收场，留下来了接着取，中间不断流
  int guests = 0;
  bool get frozen => readers == 0 && guests > 0 && !pin && !keep && !stopped && !over;

  /// MPG 跳转的落点那一轮（见 MediaProxy._grope）：停下的时候在途的块一块都不掐，全收完。内核在别处试探完多半还回到落点附近、
  /// 从那儿往下放，这些迟早要用；掐掉的话落点后面留个窟窿，要等它最后留下来才发现、现取——实测那样一次跳转多等 190ms。
  /// 平常掐不掐只看一块还差多少（64KB 以上的掐），而一块的大小在 63～67KB 之间浮动，所以同一个位置有时快有时慢
  bool drain = false;

  final List<_Burst> hand = []; // 这一轮下一条空出来的连接交给谁（见 shed）
  bool begging = false; // 已经向别的轮要了一条连接，还没到手
  int lastIssue = 0; // 上一次发出一块是第几号（MediaProxy._issued）：几轮都被等着的时候，轮着来

  /// 播放器正等着 / 就要用的：有播放请求正跟着这一轮读，或者是正在放的文件的末尾索引（等过了头一阵）。
  /// 同一台服务器上有这样的一轮还有块没要时，别的（片头剩下的部分、提前取的）让路，见 MediaProxy._yields
  bool get wanted =>
      !frozen && (readers > 0 || (res.serving > 0 && (rush || (lead && MediaProxy._clock.elapsedMilliseconds - born >= MediaProxy.leadAfterMs))));

  /// 还有没要的块
  bool get hasWork => holes.isNotEmpty || next < limit;

  /// 跟着播放器往后取的那一轮，块都要到「取在前面」的上限了，但要的数据还有在路上的：播放器多半正等着其中靠前的那一块
  /// （它晚到，后面的先到了也交不出去）。这时候别的轮再往路上要数据，拖慢的正是播放器等着的那一块
  bool get starving => flying > 0 && readers > 0 && !eof && origin.pull && (res.total == null || limit < res.total!);
  final List<void Function()> _wait = [];

  /// pos 这个位置的数据是不是正由这一轮去取（是 = 等着就行）。已经取完的位置不算：数据要么在段里（问的人先查过了），
  /// 要么已经被淘汰——那就不归这一轮管了。离「正在取的地方」太远的也不算：等它一块块取过去，不如从那里另起一轮
  bool covers(int pos) {
    if (over || stopped || pos < from || pos >= min(limit, max(fixedEnd, next + MediaProxy.skipAhead))) return false;
    if (pos >= next) return true;
    for (final h in holes) {
      if (h.$1 <= pos && pos < h.$2) return true;
    }
    for (final f in fly.values) {
      if (f.a <= pos && pos < f.e) return true;
    }
    return false;
  }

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

  /// 手上没活了（路上在途的够多了 / 播放器还没读到）：歇着等。返回 false = 歇了一秒也没等到，这条连接不用再占着
  Future<bool> rest(int active, int thr) {
    final w = _Rest(active, thr);
    idle.add(w);
    w.t = Timer(const Duration(seconds: 1), () {
      if (idle.remove(w)) w.c.complete(false);
    });
    return w.c.future;
  }

  /// 可能有活了（到手了一些 / 往后挪了 / 有连接断了要补）：叫醒一条歇着的连接。叫最近刚干过活的那条——
  /// 它那一路的发送窗口还开着；一直轮不上的那些到点自己走，所以同时在用的连接数会自己落到「刚好够」
  /// 返回叫起来了没有
  bool wake() {
    if (idle.isEmpty) return false;
    if (stopped) {
      wakeAll();
      return true;
    }
    if (holes.isEmpty && next >= limit) return false;
    var best = idle.first;
    for (final w in idle) {
      if (w.active > best.active) best = w;
    }
    final used = origin.used(this);
    if (holes.isNotEmpty || used == 0 || origin.room(used, MediaProxy._clock.elapsedMilliseconds) >= best.thr) {
      idle.remove(best);
      best.t?.cancel();
      best.c.complete(true);
      return true;
    }
    return false;
  }

  /// 同一台服务器上另一轮被等着的 [to] 手上一条连接都没有，现成的都在这一轮歇着（路上没空当，它们在等）：
  /// 让最近刚干过活的那条歇着的走人，它一出来就直接交给 [to]（MediaProxy._work 的收尾）——现建一条要多等一个来回，起步还慢。
  /// 返回 false = 这一轮没有歇着的
  bool shed(_Burst to) {
    if (idle.isEmpty) return false;
    var best = idle.first;
    for (final w in idle) {
      if (w.active > best.active) best = w;
    }
    hand.add(to);
    idle.remove(best);
    best.t?.cancel();
    best.c.complete(false);
    return true;
  }

  void wakeAll() {
    final all = List.of(idle);
    idle.clear();
    for (final w in all) {
      w.t?.cancel();
      w.c.complete(true);
    }
  }

  void _dropTemp() => res.segs.removeWhere((s) => s.temp && identical(s.of, this));

  /// 不要了（播放器跳走了）：不再发新的块。手上那块还差得多的直接断开——让它送完会和接下来要的数据抢路；
  /// 差得不多的让它收完，连接还能接着用
  void stop() {
    if (stopped) return;
    stopped = true;
    for (final e in fly.entries.toList()) {
      if (e.value.left > 64 * 1024 && !drain) e.key.abort();
    }
    _dropTemp();
    wakeAll();
    bump();
    MediaProxy.i._burstEnd(this); // 这时候没有连接在干活的话，就此收场；有的话它们干完会收
    MediaProxy.i._kickLater(origin);
  }

  /// 最后一个跟着这一轮的播放请求走了
  void leave() {
    if (stopped || over) return;
    if (!pin && !keep) return stop();
    // 片头：定下的那一段照样取完（下回打开、回头读都用得上），跟着播放器往后取的那部分不要了
    if (limit > fixedEnd) limit = fixedEnd;
    if (next > fixedEnd) next = fixedEnd;
    holes.removeWhere((h) => h.$1 >= fixedEnd);
    for (final e in fly.entries.toList()) {
      // 通道上片头是一口气要的一大块，它不停的话会一直和播放器接下来要的抢通道（共用一个发送窗口）：掐掉，没取完的回头再补
      if ((e.value.a >= fixedEnd || origin.mux) && e.value.left > 64 * 1024) e.key.abort();
    }
    _dropTemp();
    wakeAll();
    bump();
    MediaProxy.i._burstEnd(this);
    MediaProxy.i._kickLater(origin);
  }
}

/// 读 MKV（EBML）的元素头
/// MKV 开头的布局
class MkvHead {
  MkvHead(this.seg);

  /// Segment 内容的起点（目录里的位置都从这里算起）
  final int seg;

  /// 时间单位是多少纳秒（Info 里的 TimestampScale，缺省 1 毫秒）
  int scale = 1000000;

  /// 文件的起点：第一个 Cluster 的时间（纳秒）。播放器把它当成第 0 秒
  int start = 0;

  /// 画面那一轨的编号
  int? video;

  /// 目录在片头里的位置；不在片头里的话，[later] = 它离 Segment 起点多远（SeekHead 里写的）。都没有 = 没有目录
  int? cues, later;

  /// 播放器跳到第 at 秒时拿去查目录的时间（纳秒）：加上文件的起点，再加内核自己的 5 毫秒容差
  int target(double at) => ((max(at, 0.0) + 0.005) * 1e9 + 0.5).floor() + start;
}

class _Ebml {
  _Ebml(this.h);
  final Uint8List h;
  int p = 0;

  /// 读一个元素头：返回 (ID, 内容长度)，p 停在内容开头；读不了返回 null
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

  /// p 处 n 字节的无符号整数（不挪 p；调用的人先确认过没越界）
  int uint(int n) {
    var v = 0;
    for (var k = 0; k < n && p + k < h.length; k++) {
      v = v * 256 + h[p + k];
    }
    return v;
  }
}

/// 一条歇着等活的连接
class _Rest {
  _Rest(this.active, this.thr);
  final int active, thr; // 它上一次干完活的时刻；路上的空当到多大才叫它
  final Completer<bool> c = Completer();
  Timer? t;
}

/// 一条连接手上那一块：[a, e)，还差 left 字节没到，上一次来数据是 last
class _Fly {
  _Fly(this.a, this.e, this.last, this.seq)
      : left = e - a,
        t0 = last;
  final int a, t0, seq; // t0 = 请求发出的时刻；seq = 它是第几号发出去的（MediaProxy._issued）
  int e, left, last;
  bool head = false; // 响应头到了没有
  int over = 0; // 比它晚发出去的块里，已经有几块的响应头先到了（见 MediaProxy._passed）
  bool lost = false; // 认定在路上丢了、被我们掐掉重取的
}

/// 一台服务器：和它之间的连接，以及从它那里取数据的经验
class _Origin {
  _Origin(this.uri, this.mux) : pool = RangePool(uri);
  final Uri uri;

  /// 是不是「一条连接上跑很多路」的通道（远程直连在本机的入口）。那里所有请求共用一个发送窗口：同时开很多路并不更快，
  /// 反而互相抢——最前面的字节（播放器最先要的）只分到几分之一。所以通道上一次只要一块大的，后面的块接着它的尾巴要
  final bool mux;
  final RangePool pool;

  /// 能不能分块取（不按范围给文件的不行，见 MediaProxy._work）
  bool ok = true;

  /// 这台服务器上还没收场的各轮分块取；上一次有数据到的时刻（哪一轮的都算）
  final Set<_Burst> live = {};
  int lastData = 0;
  Timer? kickTimer;

  /// 在这台服务器上分块取成过没有；一次没成、接连作废了几轮；这个时刻之前先不分块取（见 MediaProxy._failed）
  bool good = false;
  int deaths = 0, coolUntil = 0;

  // —— 一个来回要多久（请求发出到响应头回来，毫秒）。取最近十几秒里见过的最小值；0 = 还不知道 ——
  int _rttA = 0, _rttB = 0, _rttAt = 0;
  int get rtt => _rttA == 0 ? _rttB : (_rttB == 0 ? _rttA : min(_rttA, _rttB));
  void sawRtt(int ms, int now) {
    if (ms < 1) ms = 1;
    if (now - _rttAt > 8000) {
      _rttB = _rttA;
      _rttA = 0;
      _rttAt = now;
    }
    if (_rttA == 0 || ms < _rttA) _rttA = ms;
  }

  /// 一块从请求发出到数据开始回来，最近十几秒里最久的一次（毫秒）。判断「这条连接是不是卡住了」用：比它的两倍还久才算
  int _turnA = 0, _turnB = 0, _turnAt = 0;
  int get turn => max(_turnA, _turnB);
  void sawTurn(int ms, int now) {
    if (now - _turnAt > 8000) {
      _turnB = _turnA;
      _turnA = 0;
      _turnAt = now;
    }
    if (ms > _turnA) _turnA = ms;
  }

  /* —— 服务器每个请求要准备多久 ——
   * rtt 是「最快的一次来回」，探活那种不读盘的请求也算在里面。取数据的请求，服务器要先把那一段从盘上读出来——盘慢、
   * 文件其实在网盘上的话，会比 rtt 久得多。在途上限是按「一个来回送多少」算的，这时候就定小了：要的那点数据早送完了，
   * 下一批还在服务器那头准备，路空着（实算：一个请求要 5 个 rtt 才回来的话，速度会掉到这条路的几分之一）。
   * 路空着的时候没有排队，这时到的那一块从发出到回来花了多久，就是实打实的「一个请求要多久」：记成 lag，之后按它算（见 span）。
   * 只在路真的空了（这台服务器上哪一轮都没有数据在来）、同时又有连接被在途上限拦着的时候才记，连着见到两次才算数
   * （单独一次可能只是网络卡了一下）。每隔几秒让它缩一点：服务器变快了能跟着回来；缩过了头路一空又会量到 */
  int lag = 0;
  int _lagS = 0, _lagAt = 0;
  void sawLag(int ms, int now) {
    if (ms * 8 <= span * 9) return; // 比现在按的只多一成：在途上限本来就留了余量
    if (ms > 4000) ms = 4000;
    if (_lagS > 0 && now - _lagAt < 3 * max(ms, _lagS) + 200) {
      final v = min(ms, _lagS);
      _lagS = 0;
      if (v <= lag) return;
      // 之前「到顶了」的结论是在上限定小了的情况下得出的（路空着，当然不见涨）：作废，重新往上摸
      if (v * 4 > lag * 5) {
        settled = false;
        _lastPeak = 0;
      }
      lag = v;
      MediaProxy.trace?.call('lag $lag');
    } else {
      _lagS = ms;
      _lagAt = now;
    }
  }

  /// 分块取划不划算。离得近的（同一个局域网）不划算：那里连接起步、路上排队都不是事，一条连接一路取到底最省
  bool get pull => ok && MediaProxy.pull && MediaProxy._clock.elapsedMilliseconds >= coolUntil && (rtt == 0 || rtt >= MediaProxy.nearRtt);

  /* —— 在途上限：已经要了、还没到手的字节不超过 window ——
   * 不设上限的话，服务端那头只管把发送窗口越开越大，路上最窄那一段的队列很快排满（实测 20Mbps 的路上排着 125ms 的数据）：
   * 排着队的数据让后面所有的包都跟着等，下一次跳转要的数据排在这些旧数据后面，白等一百多毫秒。
   * 上限 = 一个来回里实际到手的最多字节 peak（≈ 这条路一个来回能送多少）再加一块的余量：
   *   · 还没摸到这条路的上限时（settled 之前）给到 2.5 倍，让它每个来回翻一倍地涨（下一个来回要的量得提前发出去）；
   *   · 摸到以后是 peak 加一块多一点（一块 = 25ms 的量）：在途的在「peak」和「peak + 一块」之间来回，路一直是满的，
   *     排着的队不超过一块——二十几毫秒，不随路的远近变（按 peak 的 1.5 倍给的话，来回 200ms 的路上要排 100ms）。
   * peak 只在「要多少来多少都不够」时才更新换代；每隔几秒把在途的放空一次，量一个不带排队的来回时间（见 maybeDrain）。 */
  final Queue<(int, int)> _q1 = Queue(), _q4 = Queue(); // 最近一个来回、最近四个来回里到手的（时刻，字节）
  int _sum1 = 0, _sum4 = 0, _since = 0;
  int _peakA = 0, _peakB = 0, _peakAt = 0, _lastPeak = 0, _roundAt = 0;
  int limitedAt = -1000000; // 上一次有连接因为「在途的够多了」而歇着的时刻
  bool settled = false;
  bool _draining = false;
  int _probedAt = 0, _drainAt = 0;

  /// 一个请求从发出到数据回来的工夫（毫秒）：在途上限按「这么久里能送多少」定
  int get span => max(max(rtt, 20), lag);
  int get peak => max(_peakA, _peakB);

  /// 一轮起头同时用几条连接：头一个来回每条只能送十几 KB，要让这条路从第一个来回起就是满的，就得有「一个来回的量 ÷ 12KB」条
  int get conns => mux ? 3 : (settled ? (peak / MediaProxy.burstFirst).ceil().clamp(4, MediaProxy.burstConnsMax) : MediaProxy.burstConns);

  /// 一块多大才发一个请求：小了请求太碎，大了路上排的队长（排队的量 ≈ 一块的大小）。取 25ms 的量（每秒最多 40 个请求）
  int get chunk => min(4 << 20, max(MediaProxy.burstFirst, peak * 25 ~/ span));

  int get window {
    if (_draining) return peak ~/ 2;
    if (!settled) return max(peak * 5 ~/ 2, mux ? 256 * 1024 : conns * MediaProxy.burstFirst);
    return max(peak + chunk + peak * MediaProxy.slackMs ~/ span, mux ? 64 * 1024 : 4 * MediaProxy.burstFirst);
  }

  /// 比播放器读到的地方最多往前取多少
  int get ahead => (2 * window).clamp(MediaProxy.headBytes, 8 << 20);

  /// b 这一轮看到的「已经要了、还没到手」的量。在途上限是整条路的，不是每一轮各算各的：有播放请求等着的那几轮只算它们自己的
  /// （后台那些已经在路上的拦不住它们），后台的把所有的都算上——所以后台的只用得到别人没用的空当
  int used(_Burst b) {
    var n = 0;
    for (final x in live) {
      if (!x.stopped && (x.wanted || !b.wanted)) n += x.flying;
    }
    return n;
  }

  /// 路上还能再要多少
  int room(int flying, int now) {
    if (_draining && (flying <= peak ~/ 2 || now - _drainAt > 2000)) {
      _draining = false;
      _probedAt = now;
    }
    return window - flying;
  }

  /// 来回时间是「请求发出到响应头回来」量的，路上排着我们自己的数据时会量大；量大了上限跟着放大，排得更多，越滚越大。
  /// 所以一直满着取的时候，每 5 秒把在途的放空一次（放到半个来回的量以下，约一个来回的工夫），接下来那个请求量到的就是不带排队的
  void maybeDrain(int now, int age) {
    if (_draining || !settled || age < 2000 || now - _probedAt < 5000 || now - limitedAt > 2 * span + 100) return;
    _draining = true;
    _drainAt = now;
    if (lag > 0) {
      lag = lag * 85 ~/ 100;
      if (lag <= max(rtt, 20)) lag = 0;
    }
    MediaProxy.trace?.call('drain');
  }

  void note(int n, int now) {
    final w = span;
    while (_q4.isNotEmpty && _q4.first.$1 < now - 4 * w) {
      _sum4 -= _q4.removeFirst().$2;
    }
    if (_q4.isEmpty) _since = now;
    _q1.add((now, n));
    _q4.add((now, n));
    _sum1 += n;
    _sum4 += n;
    while (_q1.first.$1 < now - w) {
      _sum1 -= _q1.removeFirst().$2;
    }
    // 「一个来回里到手多少」不直接拿一个来回的量：数据会一坨一坨地到（界面卡了一下，几十毫秒的包攒在一起才读到；
    // 服务端从慢盘上一大块一大块地读）。一坨算进来，上限就被抬高，要的块更大，来的坨更大，越滚越大。
    // 所以再拿四个来回的平均压一下：不超过平均的两倍（起步时每个来回翻一倍，两倍刚好不拖它的后腿）
    final k = ((now - _since) / w).clamp(1.0, 4.0);
    final est = min(_sum1, (2 * _sum4 / k).floor());
    // 只有「要多少来多少都不够」的时候（刚被在途上限卡过）到手的量才说明这条路的能力。播放器自己读得慢的时候旧记录不往外挤——
    // 不然看一会儿片子就把这条路估小了，下一次跳转起步就慢
    if (now - limitedAt < 2 * w + 100 && now - _peakAt > 4000) {
      _peakB = _peakA;
      _peakA = 0;
      _peakAt = now;
    }
    if (est > _peakA) _peakA = est;
    if (!settled && now - _roundAt >= w) {
      if (_lastPeak > 0 && peak <= _lastPeak * 1.2) settled = true; // 这一个来回没比上一个多出两成：到顶了
      _lastPeak = peak;
      _roundAt = now;
    }
  }
}

class _Res {
  int? total; // 整个文件多大
  String ctype = 'application/octet-stream';
  final List<_Seg> segs = [];
  final List<_Burst> bursts = [];
  int sniffed = 0; // 2 = 看完了
  int serving = 0; // 播放器正开着几个读这个文件的请求
  final List<(int, int)> guess = []; // 续播时预判播放器会来读的那几段（见 MediaProxy._resume）

  /// MPG：没有索引，播放内核跳转时是在文件里一处处试探着找时间戳的（见 MediaProxy._grope）。
  /// gropeAt = 这一次跳转最近的那个落点（-1 = 还没有）；gropeLow / gropeHigh = 落点前面、后面已经取到（或正在取）哪里；
  /// gropeDeep = 它往回退到过哪里；gropeStep = 这一次跳转里它最近一步退了多少（0 = 还没见它退过）；gropeBackstep = 上一下是往回退的一步；
  /// gropeSeen = 上一下试探的时刻；gropeHops = 这一次跳转里内核估着挪了几回地方（头一个落点不算）；gropeReal = 这一次跳转的
  /// 头一个落点是现取的（不是打开文件时读开头 / 末尾的那几下）；gropeBisect = 这一次跳转里折半过没有：1 = 有一下像，
  /// 2 = 它折半完又退回来了，是真的；
  /// gropeWalk = 这个文件是不是「一步步往回退、每退一步折半一下」的那一种（码率匀的）：2 = 见过，1 = 还不知道、先当它是，0 = 不是；
  /// gropeStride = 那一种文件里它一步退多少（0 = 还不知道）；
  /// gropeLand = 落点那一轮；gropeKeep = 落点前后顺带取的那几截：没有播放请求跟着也取完
  bool gropes = false, gropeBackstep = false, gropeReal = false;
  bool kinded = false; // 开头看过了（认没认出来都算）
  int gropeAt = -1, gropeLow = 0, gropeHigh = 0, gropeDeep = 0, gropeStep = 0, gropeSeen = 0;
  int gropeHops = 0, gropeBisect = 0, gropeWalk = 1, gropeStride = 0;
  _Burst? gropeLand;
  final List<_Burst> gropeKeep = [];

  /// 这一次跳转按「退一步、折半一下」的取法来（见 MediaProxy._grope）
  bool get gropeWalking => gropeBisect == 2 || (gropeReal && (gropeBisect > 0 || gropeWalk > 0));

  /// 续播还在路上：打开时说了要从哪儿接着放（见 MediaProxy._resume），播放器还没跳到落点。0 = 没有；别的 = 第几回（后一回顶掉前一回）。
  /// 这期间播放器读完开头就走（去读目录，再去落点），片头剩下的那部分它这会儿用不上。在通道上（一条连接跑很多路）它开着这个文件的
  /// 时候先不取（见 MediaProxy._yields）：剩下的片头是几大块一起发出去的，和落点共用一个发送窗口，正好挡在落点前面——
  /// 实测跨洋那一档，目录在末尾的 MKV 续播出画面 1.72 秒，不取之后 1.13 秒。
  /// 不是通道的不这么做：那里每条连接各有各的发送窗口，剩下的片头接着取，顺带把这几条连接的窗口撑大了，落点接手时一口气送得多——
  /// 实测让它等反而慢（跨洋 HEVC 的 MKV：0.82 秒变 0.92 秒）
  int aim = 0;
  int? aimAt; // 落点在文件里的位置（照目录算出来之后才有）
  bool gone = false; // 服务器上这个文件被换过了：手里这些作废（见 MediaProxy._replaced）
  bool broke = false; // 眼下给播放器的数据是断着的（见 MediaProxy.broke）
  int get bytes => segs.fold(0, (s, e) => s + e.len);

  /// 正在取 pos 这个位置的那一轮分块取
  _Burst? burstAt(int pos) {
    for (final b in bursts) {
      if (b.covers(pos)) return b;
    }
    return null;
  }

  /// 从文件开头起连着到手的那一段（至少 n 字节，不够就有多少给多少）
  Uint8List prefix(int n) => run(0, n);

  /// 从 from 起连着到手的那一段（至少 n 字节，不够就有多少给多少）
  Uint8List run(int from, int n) {
    final b = BytesBuilder(copy: false);
    var pos = from;
    while (pos < from + n) {
      _Seg? s;
      for (final x in segs) {
        if (x.start <= pos && pos < x.end) {
          s = x;
          break;
        }
      }
      if (s == null) break;
      for (final c in s.read(pos)) {
        b.add(c);
        pos += c.length;
      }
    }
    return b.toBytes();
  }

  /// 手里有 pos 这个字节的那一段
  _Seg? have(int pos) {
    for (final s in segs) {
      if (s.start <= pos && pos < s.end) return s;
    }
    return null;
  }

  /// 从 pos 起手里连着有到哪
  int runEnd(int pos) {
    for (var s = have(pos); s != null; s = have(pos)) {
      pos = s.end;
    }
    return pos;
  }

  /// 盖住 pos 的那一段；没有的话，正在进数据、而且马上就到 pos 的那一段（等它比另发一个请求快）
  _Seg? find(int pos) {
    _Seg? near;
    for (final s in segs) {
      if (s.start <= pos && pos < s.end) return s;
      // 「马上就到」：还在进数据，而且它定下的长度够得着 pos（分块取的一块只有那么长，到头就不会再长了）
      if (s.live && !s.own && s.start <= pos && pos <= s.end + MediaProxy.skipAhead && pos < s.start + s.cap) near = s;
    }
    return near;
  }

  /// pos 归哪一轮分块取管：正在取那里的；或者已经取到那里停着、等播放器往后读了再接着取的
  _Burst? burstNear(int pos) {
    for (final b in bursts) {
      if (!b.over && !b.stopped && b.from <= pos && pos <= b.limit) return b;
    }
    return null;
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

  /// 分块取：一轮起头用几条连接（还不知道这条路多宽时；知道以后见 _Origin.conns，最多 burstConnsMax 条）；
  /// 第一块多大（要能装进新连接的头一个来回——10 个包，按路上最小的包算也够）；一块最大多大
  static const burstConns = 8, burstConnsMax = 32, burstFirst = 12 * 1024, burstMaxChunk = 256 * 1024;

  /// 在途上限在「一个来回的量 + 一块」之上再留多少毫秒的量（见 _Origin.window）
  static int slackMs = 3;

  /// 末尾的索引没人来读的话，过多久开始和片头分着取（见 _Burst.lead）
  static int leadAfterMs = 1500;

  /// 在途的块多久查一遍（卡住的 / 丢了的 / 没回音的，见 _watch）；这一下晚来超过 watchLate 就算本机自己卡了一会儿
  static const watchMs = 50, watchLate = 40;

  /// 上游取不到时拿住播放器的连接等着（见 _serve 的 hold）：头一次等多久再试，之后每次翻倍，最多等多久
  static int holdFirst = 250, holdMax = 2000;

  /// 一条连接取到底的那种（近处的服务器、不能分块取的）：等上游的响应头或者下一段数据，等这么久还没来就当这条连接坏了
  /// （Wi‑Fi 掉了、对方机器没了、中间的路由器忘了这条连接——都不会有任何通知），掐掉重连，从断的地方接着取。
  /// 以前靠播放器自己 20 秒超时重连过来；现在播放器那头只管等（见 mpv_backend 的 network-timeout），这事归代理管。
  /// 分块取的那种另有更快的办法（见 _watch）
  static int silentMs = 20000;
  int _issued = 0;

  /// 一个来回不到这么多毫秒的服务器算「离得近」：不分块取（见 _Origin.pull）
  static int nearRtt = 15;

  /// 总开关（测速对比、测试老办法时关掉）
  static bool pull = true;

  /// 这个地址后面是不是「一条连接上跑很多路」的通道（远程直连在本机的入口，见 _Origin.mux）。默认本机地址都算；测试里换掉
  bool Function(Uri origin) mux = (u) => u.host == '127.0.0.1' || u.host == 'localhost' || u.host == '::1';
  final Map<String, _Origin> _origins = {};
  static final Stopwatch _clock = Stopwatch()..start();

  _Origin? _origin(Uri u) {
    if (u.scheme != 'http' && u.scheme != 'https') return null;
    final k = u.origin;
    final o = _origins.remove(k) ?? _Origin(Uri.parse(k), mux(Uri.parse(k)));
    _origins[k] = o;
    while (_origins.length > 6) {
      final old = _origins.keys.first;
      _origins.remove(old)!.pool.close();
      // 挤出去的不再定时续连接：不然每 25 秒它又被重新建出来，反过来把正在用的那个挤掉（它攒的连接、量出来的快慢全没了）
      _warmed.remove(old);
    }
    return o;
  }

  HttpServer? _srv;
  final String _secret = base64Url.encode(List.generate(18, (_) => Random.secure().nextInt(256)));
  HttpClient _hc = _client();
  static HttpClient _client() => HttpClient()
    ..idleTimeout = const Duration(seconds: 90)
    ..connectionTimeout = const Duration(seconds: 10)
    ..autoUncompress = false;

  /// 上游有一条连接悄悄死了（见 silentMs）：闲着备用的那些多半也一样（同一次断网 / 路由器重启留下的），留着的话
  /// 后面每用到一条就要再白等一轮。闲着的全换掉；正在收数据的不动，它们各自有人看着
  void _silent() {
    trace?.call('up-silent');
    _fresh();
  }

  var _freshAt = -100000;
  void _fresh() {
    // 同一次出事会有好几路一起到期（片头分几路取的）：换一次就够了
    final now = _clock.elapsedMilliseconds;
    if (now - _freshAt < 1000) return;
    _freshAt = now;
    final old = _hc;
    _hc = _client();
    // 老的晚一点再关：关的时候它会把还在握手的连接一并取消（dart:io 的 HttpClient 就是这样）——别的片子头一个请求正巧在握手，
    // 会被连累成「打开失败」，播放页以为代理坏了、改走直连。握手最多 10 秒，过了就没有在握手的了；
    // 它手里闲着的那些这期间没人用（新请求都走新的那个）
    Timer(const Duration(seconds: 15), old.close);
  }
  final Map<String, _Res> _res = {};
  final Map<String, DateTime> _warmed = {};
  Timer? _warmTimer;
  DateTime _lastUse = DateTime(0);

  bool get running => _srv != null;

  /// 当前登录的服务端的媒体地址前缀（…/k/<会话>）；没登录是 null
  String? Function() base = () => null;

  /// App 现在在不在前台（由 main.dart 接上；测速工具里没有前后台，一直算在）
  bool Function() foreground = () => true;

  /// 每台服务器现在的状况，一行（出了事记进诊断，见 diag.dart）：来回多久、一个请求最久等多久、几条闲着的连接、几轮正在取；
  /// 播放器开着几个请求。不带地址
  String brief() => 'readers=${_res.values.fold(0, (n, r) => n + r.serving)} broke=${_res.values.where((r) => r.broke).length} served=$served split=${_split.length} '
      '${_origins.values.map((o) => '[rtt=${o.rtt} turn=${o.turn} lag=${o.lag} pull=${o.pull}${o.mux ? ' mux' : ''} idle=${o.pool.idle} live=${o.live.length} deaths=${o.deaths}]').join(' ')}';

  /// 计时探针（测速工具用；App 里接到诊断的环形记录上，见 diag.dart）：每个关键时刻叫一次
  static void Function(String what)? trace;

  /// 用户的手指 / 鼠标落到了这部片上：列表里带了播放地址的，先把片头取回来
  void intent(String? playPath, {double at = 0}) {
    final b = base();
    if (b == null || playPath == null) return;
    prefetch('$b$playPath', at: at);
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

  /// WMV / ASF（按扩展名认；wrap 给出去的本机地址也带着原来的扩展名）：打开时不让内核数帧估帧率，见 mpv_backend
  static bool isAsf(String url) => const {'wmv', 'asf'}.contains(_ext(url));

  static String _ext(String url) => (RegExp(r'\.(\w{2,4})(?:\?|$)').firstMatch(url)?.group(1) ?? 'bin').toLowerCase();

  /// 播放器该用的地址：能代理就给本机地址，否则原样
  String wrap(String url) {
    if (!_can(url)) return url;
    return 'http://127.0.0.1:${_srv!.port}/$_secret/${base64Url.encode(utf8.encode(url))}/v.${_ext(url)}';
  }

  /// 这个地址是不是 wrap 给出去的（经本机代理放的）。本机上别的地址（比如远程直连在本机的入口）不算
  bool wrapped(String url) => _srv != null && url.startsWith('http://127.0.0.1:${_srv!.port}/$_secret/');

  /// 经代理放的这个地址（wrap 给出去的），眼下数据是不是断着：上游取不到、正拿着播放器的连接等（见 _serve 的 hold），
  /// 或者上游明确说不行（文件没了、没权限）被我们断开了——之后还没有再送出过数据。
  /// 播放器报「播完」时据此分清是真播完还是数据断了（见 mpv_backend 的 _cutShortAt）：真播完的那一刻不会是断着的
  bool broke(String wrapped) {
    final seg = Uri.tryParse(wrapped)?.pathSegments;
    if (seg == null || seg.length < 2) return false;
    try {
      return _res[utf8.decode(base64Url.decode(seg[1]))]?.broke ?? false;
    } catch (_) {
      return false;
    }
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
      await for (final c in up.timeout(Duration(milliseconds: silentMs))) {
        if (!seg.live) break;
        seg.add(seg.len + c.length <= keep ? c : Uint8List.sublistView(Uint8List.fromList(c), 0, keep - seg.len));
        if (seg.len >= keep) break;
      }
    } catch (e) {
      if (e is TimeoutException) _silent();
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
    final o = _origin(u);
    // 分块取用的连接备够（跳转的头一批请求要同时发出去，现建就晚一个来回）；闲着的顺手续上，别让服务器关了。
    // 通道那头不用备：在通道里开一路不用握手
    final far = o != null && o.pull && !o.mux;
    if (far) {
      o.pool.keep = o.conns + 4;
      o.pool.refresh('/health', (ms) => o.sawRtt(ms, _clock.elapsedMilliseconds));
      o.pool.warm(o.conns);
    }
    // 老办法那边：分块取的、通道上的只要备一条（兜底用）；别的片头要分 4 路，备 4 条。顺便量一个来回要多久
    for (var k = 0; k < (conns ?? (far || (o != null && o.mux) ? 1 : _headCuts.length - 1)); k++) {
      () async {
        try {
          final t0 = _clock.elapsedMilliseconds;
          final q = await _hc.openUrl('HEAD', Uri.parse('$origin/health'));
          final r = await _answer(q);
          final t1 = _clock.elapsedMilliseconds;
          await r.drain<void>();
          o?.sawRtt(t1 - t0, t1);
        } catch (_) {}
      }();
    }
  }

  _Res _of(String url) {
    final r = _res.remove(url) ?? _Res();
    _res[url] = r;
    while (_res.length > _keep) {
      final old = _res.remove(_res.keys.first)!;
      for (final b in old.bursts.toList()) {
        b.stop();
      }
      for (final s in old.segs) {
        s.stop();
      }
    }
    return r;
  }

  void _learn(String url, _Res r, HttpClientResponse up) {
    final cr = RegExp(r'/(\d+)$').firstMatch(up.headers.value('content-range') ?? '');
    if (cr != null) {
      final t = int.parse(cr.group(1)!);
      if (r.total != null && r.total != t) return _replaced(url, r);
      r.total = t;
    }
    r.ctype = up.headers.value('content-type') ?? r.ctype;
  }

  /// 服务器上这个文件被换过了（同一个地址，大小不一样了）：手里的旧数据不能和新文件拼在一起，全部作废。
  /// 正在读它的播放请求随之断开（见 _serve），播放器从断的地方重新连过来时读到的就全是新文件的了
  void _replaced(String url, _Res r) {
    if (r.gone) return;
    r.gone = true;
    trace?.call('replaced');
    if (identical(_res[url], r)) _res.remove(url);
    for (final b in r.bursts.toList()) {
      b.stop();
    }
    for (final s in r.segs) {
      s.stop();
    }
  }

  void _trim(_Res r) {
    while (r.bytes > _resCap) {
      // 用完就扔的那些还没读，不能淘汰（它们自己有上限）；取它们的那一轮已经收场 / 作废的除外——没人会来读了
      final i = r.segs.indexWhere((s) => !s.pin && !s.live && (!s.temp || s.of == null || s.of!.over || s.of!.stopped));
      if (i < 0) break;
      r.segs.removeAt(i);
    }
  }

  /// 提前把这个地址开头的一段取回来（重复叫没关系）。at > 0 = 这部片会从第 at 秒续播：续播落点那一段也提前取回来。
  /// 手指按下时叫一次；真正打开时（feed.dart 的 _start）再叫一次——没来得及提前取的，这时候起代理和播放器两头同时走：
  /// 播放器还在读开头，代理已经在取末尾的目录和落点了（省掉播放器自己一步步来要的那一两个来回）
  void prefetch(String url, {double at = 0}) {
    if (!_can(url)) return;
    _lastUse = DateTime.now();
    final r = _of(url);
    _head(url, r);
    if (at > 1) _resume(url, r, at);
  }

  /* —— 续播的落点 ——
   * 续播 = 打开 + 跳到上次看到的地方。片头提前取回来了，打开是现成的；跳过去的那一下还是要现取（一个来回 + 几百 KB）。
   * MKV 可以先算出来：播放器跳到第 at 秒，是按目录（Cues）找到那一秒之前最近的一条，从它指的那一段（Cluster）开始读。
   * 目录在文件开头的（我们服务端把 MP4 拼成的 MKV 都是）片头里就有；在文件末尾的（一般的 MKV）认出格式后本来就会先取回来。
   * 目录一到手就照样查一遍，把落点那一段也提前取回来——点开时两头都是现成的。
   * 算不出来（不是 MKV、没有目录、几秒钟都没等到）就不取，照常现取，没有别的影响。
   * 查法照着播放器内核（mpv 0.40 demux_mkv.c 的 demux_mkv_seek / seek_with_cues）来，两边选的不是同一条就白取了：
   *   · 只看画面那一轨的条目；时间不晚于目标的里面取最晚的（同一时间有几条取头一条），都比目标晚就取最早的；
   *   · 目标 = 要跳到的秒数 + 文件的起点（第一个 Cluster 的时间，播放器把它当第 0 秒）+ 5 毫秒（内核自己加的容差）。
   * 内嵌字幕开着、目录里又带字幕时长的文件，内核会再往前找一段（让跳过去时字幕不缺）——那种情况落点会比这里算的靠前，
   * 这一段只是没全用上 */
  final Set<String> _resuming = {};
  static var _aims = 0;
  Future<void> _resume(String url, _Res r, double at) async {
    final key = '$url@${(at * 1000).round()}';
    if (!_resuming.add(key)) return;
    final mine = r.aim = ++_aims; // 从现在到播放器跳到落点（见 _Res.aim）
    r.aimAt = null;
    var aimed = false, magic = false; // aimed = 知道它要落在片头之外的哪儿了
    try {
      var seenHead = -1, seenTail = -1;
      MkvHead? lay;
      for (var k = 0; k < 600; k++) {
        if (!identical(_res[url], r)) return; // 这部片被挤出去了
        final total = r.total;
        if (total != null) {
          final full = min(headBytes, total), have = r.runEnd(0);
          if (!magic && have >= 4) {
            // 头四个字节就看得出是不是 MKV：不是的当场收手，不用等片头到齐
            magic = true;
            final h = r.prefix(4);
            if (h[0] != 0x1a || h[1] != 0x45 || h[2] != 0xdf || h[3] != 0xa3) return;
          }
          if (lay == null && have > seenHead && (have >= full || have - seenHead >= 32 * 1024 || seenHead < 0)) {
            seenHead = have;
            lay = mkvLayout(r.prefix(have), whole: have >= full);
            if (lay == null && have >= full) return; // 片头都到齐了：不是 MKV
            if (lay != null && lay.cues == null && lay.later == null) return; // 没有目录
          }
          final l = lay;
          int? rel;
          if (l != null && l.cues != null) {
            // 目录在片头里（认出布局时它已经整个到手了）
            rel = _cueLookup(r.prefix(have), l.cues!, l.target(at), l.scale, l.video);
            if (rel == null) return;
          } else if (l != null) {
            // 目录在文件后面（认出格式时已经去取了，见 _sniff）：续播马上要用它，不排在片头后面
            final p = l.seg + l.later!, end = r.runEnd(p);
            if (p >= total) return;
            final tb = r.burstAt(p);
            if (!r.guess.contains((p, total))) r.guess.add((p, total)); // 目录已经在手里的也算预判之内：播放器照样先来读它
            if (tb != null && !tb.rush) {
              tb.rush = true;
              tb.wakeAll();
              _launch(tb);
              _prio(tb.origin);
            }
            if (end > seenTail) {
              seenTail = end;
              rel = _cueLookup(r.run(p, min(end - p, 16 << 20)), 0, l.target(at), l.scale, l.video);
            }
          }
          if (rel != null) {
            final x = l!.seg + rel;
            // 就在片头里 / 紧挨着的不用另取（片头那一路会带到，剩下的片头正是它要的）
            if (x <= headBytes + skipAhead || x >= total) return;
            aimed = true;
            if (r.aim == mine) r.aimAt = x;
            if (!r.guess.contains((x, x + headBytes))) r.guess.add((x, x + headBytes));
            if (r.find(x) != null || r.burstAt(x) != null) return; // 已经在手里、正在取的不用另取
            trace?.call('resume $x');
            // 以前的续播落点不再钉着：只钉最新的一处（同一部片换着位置打开几十次，钉住的会把这部片的缓存占满）
            for (final s in r.segs) {
              if (s.spot) {
                s.spot = false;
                s.pin = false;
              }
            }
            final b = _burst(url, r, x, headBytes, pin: true, rush: true, spot: true);
            if (b == null) {
              _spawn(url, r, x, min(x + headBytes, total), pin: true).spot = true;
            } else {
              _prio(b.origin);
            }
            return;
          }
        }
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    } finally {
      _resuming.remove(key);
      if (!aimed && r.aim == mine) _aimed(r); // 算不出来 / 落点就在片头里：剩下的片头照常取
    }
  }

  /// 看 MKV 开头的布局（见 MkvHead）。null = 不是 MKV，或者这些字节还不够看到第一个 Cluster（多下一些再来问）。
  /// whole = 片头就这么多了，不会再有：目录找到了但后面的 Cluster 没看到的，起点按 0 算
  static MkvHead? mkvLayout(Uint8List h, {bool whole = false}) {
    final e = _Ebml(h);
    var x = e.head();
    if (x == null || x.$1 != 0x1a45dfa3) return null;
    e.p += x.$2;
    x = e.head();
    if (x == null || x.$1 != 0x18538067) return null;
    final m = MkvHead(e.p);
    for (;;) {
      final at = e.p;
      x = e.head();
      if (x == null) return whole && m.cues != null ? m : null;
      if (x.$1 == 0x1f43b675) {
        // 第一个 Cluster：它的时间是这个文件的起点。时间排在最前面；先见到数据块的按 0 算
        for (var n = 0; n < 8; n++) {
          final f = e.head();
          if (f == null) return whole ? m : null;
          if (f.$1 == 0xe7) {
            if (f.$2 > 8 || e.p + f.$2 > h.length) return whole ? m : null;
            m.start = e.uint(f.$2) * m.scale;
            break;
          }
          if (f.$1 == 0xa3 || f.$1 == 0xa0) break;
          e.p += f.$2;
        }
        return m;
      }
      final end = e.p + x.$2;
      if (x.$1 == 0x1c53bb6b) {
        // 目录：要整个在这些字节里才算数（它后面才是第一个 Cluster）
        if (end > h.length) return whole ? (m..cues = at) : null;
        m.cues = at;
      } else if (x.$1 == 0x1549a966) {
        while (e.p < end) {
          final f = e.head();
          if (f == null || e.p + f.$2 > h.length) return null;
          if (f.$1 == 0x2ad7b1) m.scale = e.uint(f.$2);
          e.p += f.$2;
        }
      } else if (x.$1 == 0x1654ae6b) {
        while (e.p < end && m.video == null) {
          final t = e.head();
          if (t == null || e.p + t.$2 > h.length) return null;
          final tEnd = e.p + t.$2;
          if (t.$1 == 0xae) {
            int? num, type;
            while (e.p < tEnd) {
              final f = e.head();
              if (f == null || e.p + f.$2 > tEnd) return null;
              if (f.$1 == 0xd7) num = e.uint(f.$2);
              if (f.$1 == 0x83) type = e.uint(f.$2);
              e.p += f.$2;
            }
            if (type == 1) m.video = num;
          }
          e.p = tEnd;
        }
      } else if (x.$1 == 0x114d9b74) {
        // SeekHead：指向 Cues 的那一条
        while (e.p < end) {
          final sk = e.head();
          if (sk == null || e.p + sk.$2 > h.length) return null;
          final sEnd = e.p + sk.$2;
          if (sk.$1 == 0x4dbb) {
            var isCues = false;
            int? pos;
            while (e.p < sEnd) {
              final f = e.head();
              if (f == null || e.p + f.$2 > sEnd) return null;
              final q = e.p;
              if (f.$1 == 0x53ab) isCues = f.$2 == 4 && h[q] == 0x1c && h[q + 1] == 0x53 && h[q + 2] == 0xbb && h[q + 3] == 0x6b;
              if (f.$1 == 0x53ac) pos = e.uint(f.$2);
              e.p += f.$2;
            }
            if (isCues && pos != null) m.later = pos;
          }
          e.p = sEnd;
        }
      }
      e.p = end;
    }
  }

  /// buf 的 p 处是目录（Cues）的开头：播放器跳到 target（纳秒，见 MkvHead.target）会取哪一条。
  /// 返回它指的位置（离 Segment 起点多远）；null = 目录还没下全，后面可能还有更合适的
  static int? _cueLookup(Uint8List buf, int p, int target, int scale, int? video) {
    final e = _Ebml(buf)..p = p;
    final x = e.head();
    if (x == null || x.$1 != 0x1c53bb6b) return null;
    final end = e.p + x.$2;
    int? best, bestTime;
    var passed = false; // 已经看到比目标晚的一条了：答案定了，后面的不用看（目录是按时间排的）
    while (e.p < end && !passed) {
      final c = e.head();
      if (c == null || e.p + c.$2 > buf.length) break; // 还没下全
      final cEnd = e.p + c.$2;
      if (c.$1 == 0xbb) {
        int? time, pos;
        while (e.p < cEnd) {
          final f = e.head();
          if (f == null || e.p + f.$2 > cEnd) return null;
          final fEnd = e.p + f.$2;
          if (f.$1 == 0xb3) {
            time = e.uint(f.$2);
          } else if (f.$1 == 0xb7) {
            int? track, where;
            while (e.p < fEnd) {
              final g = e.head();
              if (g == null || e.p + g.$2 > fEnd) return null;
              if (g.$1 == 0xf7) track = e.uint(g.$2);
              if (g.$1 == 0xf1) where = e.uint(g.$2);
              e.p += g.$2;
            }
            if (where != null && pos == null && (video == null || track == null || track == video)) pos = where;
          }
          e.p = fEnd;
        }
        if (time != null && pos != null) {
          if (time * scale <= target) {
            if (bestTime == null || time > bestTime) {
              best = pos;
              bestTime = time;
            }
          } else {
            best ??= pos;
            passed = true;
          }
        }
      }
      e.p = cEnd;
    }
    if (best == null || (!passed && e.p < end)) return null;
    return best;
  }

  /// 目录在文件开头的 MKV：播放器跳到第 at 秒时会从文件的哪个位置开始读。null = 这些字节里算不出来
  static int? cueOffset(Uint8List h, double at) {
    final l = mkvLayout(h, whole: true);
    if (l == null || l.cues == null) return null;
    final rel = _cueLookup(h, l.cues!, l.target(at), l.scale, l.video);
    return rel == null ? null : l.seg + rel;
  }

  /// 片头由代理自己去取，不跟着播放器的读法走：播放器读个开头就跳去文件末尾、或者往前跳几百 KB（MKV 的索引）再回来，
  /// 这一路都不断。老办法（不分块取的服务器）：新连接起步慢，所以分 4 路同时取，少等两个来回；
  /// 通道上不分——那里几路共用一个发送窗口，分了反而让最前面的字节只拿到四分之一（实测首帧慢 90ms）
  static const _headCuts = [0, 128 * 1024, 256 * 1024, 512 * 1024, headBytes];
  void _head(String url, _Res r) {
    if (r.find(0) != null || r.burstAt(0) != null) return;
    if (r.sniffed == 0 && _tailExt.contains(_ext(url))) _spawnTail(url, r);
    if (_burst(url, r, 0, headBytes, pin: true) != null) return;
    final u = Uri.tryParse(url);
    if (u != null && mux(u)) {
      _spawn(url, r, 0, headBytes, pin: true);
      return;
    }
    for (var k = 0; k + 1 < _headCuts.length; k++) {
      _spawn(url, r, _headCuts[k], _headCuts[k + 1], pin: true);
    }
  }

  /// 从 from 起的 span 字节手里没有、也没人在取：开一轮分块取。返回 null = 这个地址不这样取（走老办法）
  _Burst? _burst(String url, _Res r, int from, int span, {bool pin = false, bool lead = false, bool rush = false, bool spot = false, int only = 0}) {
    final u = Uri.parse(url);
    final o = _origin(u);
    if (o == null || !o.pull) return null;
    var limit = from + span;
    final total = r.total;
    if (total != null) {
      if (from >= total) return null;
      limit = min(limit, total);
    }
    final target = '${u.path.isEmpty ? '/' : u.path}${u.hasQuery ? '?${u.query}' : ''}';
    final b = _Burst(url, target, r, o, from, limit, pin, _clock.elapsedMilliseconds)
      ..lead = lead
      ..rush = rush
      ..spot = spot;
    if (lead) {
      // 到点还没人来读、也没取完：它开始算「就要用的」了，上人
      Timer(Duration(milliseconds: leadAfterMs + 1), () {
        if (b.over || b.stopped || !b.hasWork) return;
        b.wakeAll();
        _launch(b);
        _prio(o);
      });
    }
    r.bursts.add(b);
    o.live.add(b);
    trace?.call('burst $from-$limit idle=${o.pool.idle} conns=${o.conns} win=${o.window} rtt=${o.rtt} peak=${o.peak}');
    _launch(b, only: only);
    // 用掉的补上：紧跟着的下一轮（认出格式后去取末尾的索引，通常就在几十毫秒之后）、下一次跳转的头一批，都要这么多条现成的。
    // 建连接只是几个小包，不和这一轮抢路，马上补；加密的连接握手费 CPU，晚一点
    if (!o.mux) {
      if (o.uri.scheme == 'https') {
        Timer(const Duration(milliseconds: 300), () {
          if (o.pull) o.pool.warm(o.conns);
        });
      } else {
        o.pool.warm(o.conns);
      }
    }
    return b;
  }

  /* —— MPG 怎么跳转 ——
   * MPG 没有索引，播放内核只能去文件里读时间戳：先按码率估一个位置（落点），读到的时间不对就换个地方再读。两种片子两个样：
   *
   * 码率匀的：落点很准，就落在要找的那一帧里。但它要找的是这一帧的开头：读到的时间比要找的晚（那是下一帧的），就往回退一小步再读——
   * 一步只有十几 KB，一帧却有几十上百 KB，退了还是读到同一个时间戳；每退不动一次，它就去「上一个已知位置」和落点的正中间探一下
   * （折半），再回来接着退，直到退过这一帧的开头。一次跳转是「落点 → 退 → 折半 → 退 → 折半 → …」十来个请求，每个都要等一个来回：
   * 实测往返 60ms 的路上跳一次 1.05 秒，其中 0.96 秒在等这 12 个来回。
   * 路上的数据是排着队到的，先要的先到；所以要紧的是「它下一步等着的那几十 KB 前面别排着别的」：
   *   · 退的那几步要的数据就在落点前面：落点的头三块一发出去，紧挨着它前面的那一小截马上跟上（_gropeLand）；
   *     之后每折半一下，照它退的步子再往前补两步的量。这样退的那几步都不用等；
   *   · 折半探的那几下只读一个时间戳就走：给半个来回的量就够（probe），不照「要从这儿往下放」的阵仗取；
   *   · 退的每一步、折半的每一下都先当它「读一下就走」：手里有的照给，正在往后取的那一轮也让它接着跟（不断流），
   *     但不为它新起一轮、也不往更后面要；它留下来了（过了 gropeLinger 还在）才是真要从这儿往下放，那时候再照常跟着取。
   *     不这样的话，退的每一步都会从落点后面起一轮大的，正好挡在紧跟着的那一下折半前面——试过，折半的每一下从 70ms 变成 150ms；
   *   · 最后要从落点附近往下放，落点后面那几百 KB 迟早要取：落点那一轮停下时在途的照收（_Burst.drain）；每折半一下，
   *     排在它要的那一小段后面再顺带取半个来回的量（等它那一个来回的工夫路本来是空的）。
   *
   * 码率起伏的：按码率估的落点差得远，内核是照读到的时间一下一下估着挪过去的（一挪几百 KB，往前往后都有），挪到位了再退一两小步，
   * 然后就从那儿往下放——不折半。这种片子每一下要的就是「从这儿照常取」：上面那一套在它身上全是白费（落点前面白取一截、
   * 最后留下来的那一步白等一会儿；实测一次跳转慢 50～90ms）。所以它身上只留一样：往回挪过来的落点、现取的退步，
   * 前面紧挨着的两块顺带取了——它接下来多半还要退一小步（实测 5～15KB），那一步手里没有的话得从它那儿另起一轮，
   * 正取着的这一轮白停一下、路上空一个来回（实测往返 60ms 的路上这样一次慢 75ms，往返 200ms 的慢 220ms）。
   *
   * 怎么分：一个文件头一次跳转先当它码率是匀的（当错了只慢二十几毫秒，反过来当错要多等一两个来回）；一次跳转来回挪了几下
   * 却没折半过，往后就照码率起伏的来；什么时候见到它折半完又退回原处，再改回去（gropeWalk）。
   * 怎么认每一下：落点之后、紧挨着已经取回来的那一截的是「退」（这次跳转里还没见它退过，gropeNearMax 以内都算）；
   * 退了一步之后去了老远的是「折半」；别的都当新的落点。认错了只是取法不那么巧，不会给错数据。
   * 打开文件时读开头 / 末尾的那几下（手里现成有）不算跳转，照常给。
   * TS 也没有索引、也是这么找的，但它每探一下都要读完整的一帧（上百 KB），照常取就是对的；这一套不管它。 */
  static const gropeNear = 2 * burstFirst, gropeNearMax = 8 * burstFirst;

  /// 试探的请求过了这么多毫秒还在，就算它留下来了（见 _serve 的 stay）。内核读到时间戳到发下一个请求，实测 0.4～7ms。
  /// 不是常量：单测里的假播放器和代理、假服务器挤在同一个线程上，进程刚起来那一阵整个线程会停几十毫秒，测试里放宽
  static int gropeLinger = 15;

  /// MPG：播放器来要 start 这个位置。返回 true = 先当它读一下就走（见上）
  bool _grope(String url, _Res r, int start) {
    final o = _origin(Uri.parse(url));
    final have = r.find(start) != null || r.burstAt(start) != null;
    if (o == null || !o.pull) {
      if (!have) _burst(url, r, start, headBytes); // 不分块取的服务器（近在眼前的，一个来回不到一毫秒）：照常
      return false;
    }
    final now = _clock.elapsedMilliseconds, at = r.gropeAt;
    // 两下试探之间隔多久还算同一次跳转：两个来回，再加内核自己的工夫
    final fresh = at >= 0 && now - r.gropeSeen < 2 * o.span + 400;
    r.gropeSeen = now;
    if (!fresh) {
      // 上一次跳转过去了。内核估着挪过地方（或者去了老远却没退回来）、没有折半过：这个文件码率是起伏的，往后照那样取
      if (r.gropeReal && r.gropeBisect < 2 && (r.gropeHops > 0 || r.gropeBisect == 1) && r.gropeWalk > 0) r.gropeWalk--;
      r.gropeBisect = 0;
      r.gropeHops = 0;
      r.gropeReal = !have;
    }
    if (fresh && start < at) {
      final step = r.gropeStep;
      if (step == 0 ? at - start <= gropeNearMax : start >= r.gropeLow - max(step, 2 * burstFirst)) {
        // 往回退的一步。步子照最近这一步算（比上回退到的地方又往前了多少）：头一步常常大得多——落点落在一个大帧中间，
        // 它得退过这一帧已经读过的那部分（实测有一步 78KB 的），之后才是它固定的步子（十来 KB）。
        // 照头一步算的话，往后每折半一下都照 78KB 的步子补，下一次跳转落点前面也照它取，白占着路
        if (start < r.gropeDeep) {
          r.gropeStep = r.gropeDeep - start;
          r.gropeDeep = start;
        }
        if (r.gropeBisect == 1) {
          // 折半完又退回来了：这个文件就是「退一步、折半一下」的那一种
          r.gropeBisect = 2;
          r.gropeWalk = 2;
          r.gropeStride = r.gropeStep;
        }
        r.gropeBackstep = true;
        if (have) return r.gropeWalking;
        if (!r.gropeWalking) {
          // 码率起伏的片子：它多半就停在这附近了，照常从这儿取；前面紧挨着的两块顺带取了
          r.gropeLow = max(0, start - gropeNear);
          _gropeLand(url, r, start, r.gropeLow);
          return false;
        }
        // 退到取回来的那一截前面去了：它等着的这一截现在取
        trace?.call('grope back-miss $start');
        _gropeFetch(url, r, start, r.gropeLow > start ? r.gropeLow : min(start + 2 * burstFirst, at));
        r.gropeLow = start;
        return true;
      }
      if (r.gropeBackstep) {
        // 退了一步之后去了老远：折半探的一下（码率起伏的片子里，这是在前两个落点之间折半，多半已经取回来了）
        r.gropeBackstep = false;
        final walk = r.gropeWalking;
        if (have) return walk;
        if (r.gropeBisect == 0) r.gropeBisect = 1;
        if (!walk) {
          // 这个文件先前不是「退一步、折半一下」的那一种，这一下也可能只是估着往回挪了一大步：照常取。
          // 落点不动——真是折半的话，它下一步会退回原处，那时候就认出来了
          _gropeLand(url, r, start, max(0, start - gropeNear));
          return false;
        }
        // 手里没有的：给一小段，排在它后面顺带把落点前面再补两步的量、落点后面再取一截
        trace?.call('grope mid $start');
        final half = max(o.peak ~/ 2, 4 * burstFirst); // 半个来回的量
        _burst(url, r, start, half, rush: true)?.probe = true; // rush：这会儿还没有请求跟着它，也得马上发、发在最前面
        final low = max(max(0, r.gropeDeep - 2 * r.gropeStep - burstFirst), r.gropeLow - 8 * burstFirst);
        if (low < r.gropeLow) {
          _gropeFetch(url, r, low, r.gropeLow);
          r.gropeLow = low;
        }
        final land = r.gropeLand;
        if (land != null) {
          r.gropeHigh = max(max(land.next, r.runEnd(at)), r.gropeHigh); // 落点那一轮（已经停了）要到了哪里
          r.gropeLand = null;
        }
        final high = min(r.gropeHigh + half, at + headBytes);
        if (high > r.gropeHigh) {
          _gropeFetch(url, r, r.gropeHigh, high);
          r.gropeHigh = high;
        }
        return true;
      }
    }
    // 新的落点：上一次跳转顺带取的那几截不用了
    for (final b in r.gropeKeep) {
      b.keep = false;
      if (b.readers == 0 && b.guests == 0) b.leave();
    }
    r.gropeKeep.clear();
    if (r.gropeBisect == 1) {
      r.gropeBisect = 0; // 上一下不是折半（它没退回去）：是估着往回挪了一大步
      r.gropeHops++;
    }
    if (fresh) r.gropeHops++;
    r.gropeAt = r.gropeDeep = start;
    r.gropeHigh = max(start, r.runEnd(start));
    r.gropeStep = 0;
    r.gropeBackstep = false;
    r.gropeLand = null;
    final walk = r.gropeWalking;
    // 前面紧挨着的那一截顺带取多少。「退一步、折半一下」的片子：它两步的量再加一块（还不知道它一步多少就取两块）；
    // 码率起伏的：一次跳转的头一个落点不取（估的落点差得远，用不上），估着挪过来的落点取两块
    final near = walk ? (r.gropeStride > 0 ? (2 * r.gropeStride + burstFirst).clamp(gropeNear, gropeNearMax) : gropeNear) : (fresh ? gropeNear : 0);
    r.gropeLow = max(0, start - near);
    trace?.call('grope at $start');
    if (have) {
      // 手里有（或者正由哪一轮取着）：只把前面那一截补上
      final close = max(r.gropeLow, start - burstFirst);
      _gropeFetch(url, r, close, start);
      _gropeFetch(url, r, r.gropeLow, close);
      return walk;
    }
    // 落点本身照常取（内核估得准的时候就从这儿往下放了）
    final land = r.gropeLand = _gropeLand(url, r, start, r.gropeLow);
    if (walk) land?.drain = true;
    return false;
  }

  /// 从 start 起照常取一轮，顺带把它前面紧挨着的 [low, start) 也取了：这一轮的开头最先发（only：头一下只上三条），
  /// 前面那一截（贴着的一块在先）紧跟着，然后才是这一轮余下的——内核读到落点开头的时间戳就往回退，那时候前面那一截
  /// 得已经在路上了，而且不能排在这一轮那一大批后面。路上没空当的那一刻（上一轮在途的还没收场）谁都发不出去，
  /// 有了空当是按建的先后叫起来的（见 _pump），先后不变。
  /// low = start：前面不取，就是照常的一轮
  _Burst? _gropeLand(String url, _Res r, int start, int low) {
    if (low >= start) return _burst(url, r, start, headBytes);
    final close = max(low, start - burstFirst);
    // rush：这会儿还没有请求跟着它（调用的人随后才跟上），也得现在就发——不然前面那一截抢在它前头
    final b = _burst(url, r, start, headBytes, rush: true, only: 3);
    _gropeFetch(url, r, close, start);
    _gropeFetch(url, r, low, close);
    if (b != null) _launch(b);
    return b;
  }

  /// 落点前后的 [a, e)：定长地取回来，没有播放请求跟着也取完；播放器开着这个文件的时候算「马上要的」
  void _gropeFetch(String url, _Res r, int a, int e) {
    if (e <= a || r.runEnd(a) >= e) return;
    // 这一截正由哪一轮顺着取过来的（内核往前挪了一步，新位置还在落点那一轮的范围里）：不重取。
    // 只剩试探的请求跟着的那一轮（frozen）不算：它多半这就收场
    if (r.bursts.any((x) => !x.over && !x.stopped && !x.frozen && x.from <= a && e <= x.limit)) return;
    // only：一块（burstFirst）一条连接就够，别为这十几 KB 把连接上满（没有现成连接的时候那是一口气现建十几条）
    final b = _burst(url, r, a, e - a, rush: true, only: (e - a + burstFirst - 1) ~/ burstFirst);
    if (b == null) return;
    b.keep = true;
    r.gropeKeep.add(b);
  }

  /// 先当它「读一下就走」的那个请求留下来了：它跟着的那一轮照常跟着往后取
  void _stay(_Burst b) {
    if (!b.probe) return;
    b.probe = false;
    if (b.over || b.stopped) return;
    final total = b.res.total, to = b.from + headBytes;
    b.limit = max(b.limit, total == null ? to : min(to, total));
    b.wakeAll();
    _launch(b);
  }

  /// 哪一路卡住了（别的路在它之后还来过数据，它却半天没动静）：断开它，没取完的那一截由别的连接补。
  /// 大家同时没动静的不算——那是整条路断了，换连接也没用。只在有块在途的时候开着（暂停着的片子不该每秒醒十次）
  void _watch(_Burst b) {
    if (b.watch != null) return;
    final o = b.origin;
    var beat = _clock.elapsedMilliseconds, skipped = false;
    b.watch = Timer.periodic(const Duration(milliseconds: watchMs), (t) {
      if (b.fly.isEmpty || b.over) {
        t.cancel();
        b.watch = null;
        return;
      }
      // 这一下来晚了多少（本该每 watchMs 一下）：晚了就是本机自己卡了一会儿（界面忙、进程被暂停过），不是路上的事。
      // 卡着的时候到的数据还排着队没处理，这时拿「多久没动静」「谁先谁后」下结论会冤枉好连接。
      // 晚一点的：按「本该来的那一刻」算（那之前到的数据都排在这一下前面，已经处理了）；晚得多的：这一下先放过，
      // 下一下再看（那时排着的都处理完了）——不连着放两下，机器一直很忙的时候也照样查
      final clock = _clock.elapsedMilliseconds, lateBy = max(0, clock - beat - watchMs);
      beat = clock;
      if (lateBy > watchLate && !skipped) {
        skipped = true;
        return;
      }
      skipped = false;
      // 多久没动静算卡住：至少 0.4 秒；这台服务器每个请求本来就要准备很久的话，按它最近最久那一次的两倍。
      // 「卡住」是和同一轮别的块比出来的（别的块后来有数据到，它没有）。所有块都没动静的话比不出来——
      // 那多半是这批连接悄悄失效了（应用被挂起过、手机睡过、换过网络：请求发出去石沉大海，也不报错，系统要过好几分钟才认）。
      // 所以另设一个不用比的期限（卡住期限的两倍，至少 1.5 秒）：到了就掐掉重取，备着的同一批连接也不要了
      final now = clock - min(lateBy, watchLate), lim = max(max(4 * o.span, 400), 2 * o.turn), dead = max(2 * lim, 1500);
      final wait = _lostAfter(o);
      var silent = false;
      for (final e in b.fly.entries.toList()) {
        final f = e.value;
        if (now - f.last > lim && b.lastAny - f.last > max(o.rtt, 20)) {
          trace?.call('stall ${f.left}');
          e.key.abort();
        } else if (!o.mux && !f.head && f.over >= 3 && now - f.t0 > wait) {
          trace?.call('lost ${f.a}');
          f.lost = true;
          e.key.abort();
        } else if (now - f.last > dead) {
          trace?.call('dead ${f.left}');
          silent = true;
          e.key.abort();
        }
      }
      if (silent && !o.mux) o.pool.flush();
    });
  }

  /// 一块的响应头到了。比它早发出去、响应头还没到的块各记一笔「被超过」：响应是按请求的先后回来的（路上先进先出）。
  /// 被后面三块超过去、又已经等了两个多来回（见 _lostAfter），这一块的响应（或者它的请求）多半整个丢在路上了——
  /// 等连接自己重传要很久（新连接上的小块尤其久：实测跨洋那一档近一秒，播放器就卡在这一块上），不如换一条连接重取。
  /// 相当于连接自己的「快速重传」，只是在块这一层。通道上不用：那里丢包重传是通道自己的事。
  /// 这里只记数，掐不掐由 _watch 定时来定：本机卡过一下之后，排着队的数据是一条条连接挨个处理的，
  /// 先处理到谁没有准，当场下结论会把「响应头其实已经到了、只是还没轮到处理」的块当成丢了
  void _passed(_Burst b, _Fly by) {
    if (b.origin.mux) return;
    for (final f in b.fly.values) {
      if (!f.head && f.seq < by.seq) f.over++;
    }
  }

  /// 一块发出去多久响应头还没到（又被后面三块超过了）才算丢了。要等够两个来回再多一截：只丢了头一个包的话，
  /// 连接自己一个来回多一点就能补上（后面的包到了对方就知道缺哪个），抢在它前面重取反而白费一条连接；
  /// 整个响应都丢了（路上的队列一下子挤爆）它才要等很久。服务器有时一个请求要准备很久的（网盘卡一下），也等它最近最久的那一次
  int _lostAfter(_Origin o) => max(2 * o.span + max(o.span ~/ 2, 60), o.turn + 40);

  /* —— 同一台服务器上同时有几轮：谁先 ——
   * 路只有一条。播放器正等着的那一轮（有播放请求跟着读）先用；别的——片头剩下的部分（播放器读个开头就跳去别处了）、
   * 提前取的——让路：被等着的那一轮还有块没要的时候，它们不再要新的块，手上的连接马上交出来（那几条的发送窗口是热的，
   * 接手的那一轮不用从十几 KB 重新起步）。被等着的那一轮最后一块一发出去，让着路的就接着要（在途上限是合着算的，
   * 见 _Origin.used），两轮的数据在路上首尾相接，中间不空一个来回。
   * 实测（往返 60ms、20Mbit，索引在文件末尾的 AVI）：片头和索引各取各的时候首帧 1.07 秒，这样排之后见测速记录。
   * 例外：跟着播放器往后取的那一轮只是一时要到了上限（播放器再往后读它还要接着要），要的数据还在路上——
   * 那不算「发完了」，接着让（见 _Burst.starving）；它在途的都到手了、播放器还没往后读，才轮到别的 */
  bool _yields(_Burst b) {
    if (b.frozen) return true;
    if (b.wanted) return false;
    if (b.origin.mux && b.res.aim != 0 && b.res.serving > 0) return true; // 通道上续播还没到位：这个文件别的（片头剩下的部分）先等着，见 _Res.aim
    for (final x in b.origin.live) {
      if (x.wanted && !x.stopped && !x.over && (x.hasWork || x.starving)) return true;
    }
    return false;
  }

  /// 被等着的那一轮没有块要发了 / 收场了 / 没人等了 / 有连接空出来了：让着路的接着取
  void _kick(_Origin o, [_Burst? except]) {
    if (o.live.isEmpty) return;
    for (final y in o.live.toList()) {
      if (y.wanted || y.stopped || y.over || !y.hasWork || identical(y, except)) continue;
      if (y.idle.isNotEmpty) {
        y.wake();
      } else if (y.workers == 0) {
        _launch(y);
      } else {
        _staff(y);
      }
    }
  }

  /// 续播到位了 / 落点算不出来、不用另取 / 播放器去了别处：这个文件等着的那些（见 _Res.aim）照常取
  void _aimed(_Res r) {
    if (r.aim == 0) return;
    r.aim = 0;
    r.aimAt = null;
    for (final b in r.bursts) {
      _kickLater(b.origin);
    }
  }

  /// 播放请求走了（跳转 / 换片）之后的那一下：先别让后台的接着取——播放器的下一个请求多半几毫秒后就到，
  /// 后台的这时候抢着发出去一批，正好挡在它前面。等一小会儿，没有新的再说
  void _kickLater(_Origin o) {
    o.kickTimer ??= Timer(const Duration(milliseconds: 40), () {
      o.kickTimer = null;
      _kick(o);
    });
  }

  /// 谁被等着变了：现在该让路的，歇着的连接都叫起来（它们会交出连接，见 _work）
  void _prio(_Origin o) {
    if (o.live.length < 2) return;
    for (final y in o.live.toList()) {
      if (y.idle.isNotEmpty && _yields(y)) y.wakeAll();
    }
  }

  /// 路上有空当了（到手了一些）/ 有连接空出来了：叫人来领，先紧着被等着的
  void _pump(_Origin o, _Burst b) {
    if (o.live.length < 2) {
      if (b.idle.isNotEmpty) {
        b.wake();
      } else {
        _staff(b);
      }
      return;
    }
    // 被等着的有几轮的话轮着来：上一次发块最早的那一轮先领（都叫醒了也是先醒的把空当占了）
    final all = o.live.toList()..sort((x, y) => x.lastIssue.compareTo(y.lastIssue));
    for (final lead in const [true, false]) {
      for (final x in all) {
        if (x.wanted != lead || x.stopped || x.over) continue;
        if (x.idle.isNotEmpty) {
          x.wake();
        } else {
          _staff(x);
        }
      }
    }
  }

  /// 一轮起头（或者让完路接着干）：头一批同时发出去——现成的空闲连接马上开工，不够的现建。
  /// 通道上先上一条（它一口气要一大块，见 _work），不够了再添
  /// only > 0：这一下最多上这么多条（先把头几块发出去，别的轮的急活插在它后面，余下的随后再上——见 _gropeLand）
  void _launch(_Burst b, {int only = 0}) {
    final o = b.origin;
    if (b.stopped || b.over || !b.hasWork || _yields(b)) return;
    final n = o.mux ? 1 : (only > 0 ? min(o.conns, b.workers + b.dialing + only) : o.conns);
    while (b.workers + b.dialing < n) {
      final c = o.pool.take();
      if (c == null) {
        _dial(b);
        continue;
      }
      final had = b.workers;
      _work(b, c, false);
      // 这条没领到活就走了（没活了）/ 领不到在歇着（路上没空当）：不用再上人，有空当了再添（_pump）
      if (b.workers <= had || b.idle.isNotEmpty) break;
    }
    if (b.workers == 0) _beg(b);
  }

  /// 这一轮取不下去了（服务器一直回错 / 连着几次连上了却什么都没给）：作废，读它的人改走老办法
  void _failed(_Burst b) {
    if (b.stopped) return; // 已经作废过了（它手上别的块随后也会一个个报上来）：只算一次
    final o = b.origin, now = _clock.elapsedMilliseconds;
    if (b.errStatus == 429 || b.errStatus == 503) {
      o.coolUntil = now + 5 * 60 * 1000; // 服务器嫌请求多 / 正忙：这几分钟不分块取，别添乱
    } else if (!o.good && ++o.deaths >= 2) {
      o.coolUntil = now + 10 * 60 * 1000; // 在这台服务器上一次都没成过：先都走老办法，过一阵再试
      o.deaths = 0;
    }
    b.stop();
  }

  /// 给这一轮现建一条连接
  void _dial(_Burst b) {
    final o = b.origin;
    b.dialing++;
    o.pool.dial().then((c) {
      b.dialing--;
      if (c == null) {
        b.fails++;
      } else if (!b.stopped && !b.over && b.hasWork && b.workers < o.conns) {
        _work(b, c, true);
        return;
      } else {
        o.pool.give(c); // 用不上了（等它建好的工夫，别的轮交出来的热连接已经顶上了）：留着备用
      }
      _burstEnd(b);
    });
  }

  /// 有活、路上也有空当，却没有连接来领（都忙着 / 都歇够了走了 / 断了）：添一条
  void _staff(_Burst b) {
    final o = b.origin;
    if (b.stopped || b.over || !b.hasWork) return;
    if (_yields(b)) return;
    if (b.idle.isNotEmpty) {
      b.wake();
      return;
    }
    if (b.workers >= burstConnsMax) return;
    final used = o.used(b);
    if (b.holes.isEmpty && used > 0 && o.room(used, _clock.elapsedMilliseconds) < o.chunk) return;
    // 有现成的就用现成的（哪怕这一轮自己还有连接正在建：别的轮刚交出来的是热的，一口气送得多）。
    // conns 管的是「为这一轮新建几条」；同时在途多少由在途上限管，现成的连接多用几条不碍事
    final c = o.pool.take();
    if (c != null) {
      _work(b, c, false);
      return;
    }
    if (b.workers + b.dialing < o.conns) _dial(b);
    _beg(b);
  }

  /// 同一台服务器上有几轮都被等着（续播：片头和落点；正在放的文件的片头和它末尾的索引）：轮着要，上一次发块最早的先。
  /// 光靠 _pump 按这个顺序叫醒歇着的连接不够——手上正有连接在干活的那一轮，每干完一块顺手就把下一块要了，
  /// 另一轮连一条连接都排不上（实测续播的落点被片头挡了近 200ms）。所以每条连接要下一块之前先问一句轮到谁：
  /// 返回该先要的另一轮（它有块没要，而且接得住：有歇着的连接，或者连接还没上够）；null = 轮到 b 自己
  _Burst? _turn(_Burst b) {
    final o = b.origin;
    if (o.live.length < 2 || o.mux || !b.wanted) return null;
    _Burst? first;
    for (final x in o.live) {
      if (identical(x, b) || x.stopped || x.over || !x.hasWork || x.lastIssue >= b.lastIssue || !x.wanted) continue;
      if (x.idle.isEmpty && (x.begging || x.workers >= o.conns)) continue;
      if (first == null || x.lastIssue < first.lastIssue) first = x;
    }
    return first;
  }

  /// 被等着的这一轮轮到它要数据了，却没有连接可用——现成的都在别的轮手里歇着（路上没空当时它们在等）：
  /// 要一条过来（见 _Burst.shed），不干等现建的（多一个来回，起步还慢）。只在几轮都被等着的时候有用（续播：片头和落点）；
  /// 让路的那些本来就会把连接交出来
  void _beg(_Burst b) {
    final o = b.origin;
    if (b.begging || o.mux || b.workers >= o.conns || !b.wanted) return;
    for (final y in o.live) {
      if (!identical(y, b) && y.workers > 1 && y.shed(b)) {
        b.begging = true;
        return;
      }
    }
  }

  /// 播放器读到 pos 了：这一轮跟着往后取
  void _need(_Burst b, int pos) {
    final o = b.origin;
    // 定长的那几截（见 _grope）不跟着往后取：它们手上只有一条连接，跟着往后取的话起步是一条一条添人的；
    // 读到它们后面去的请求另起一轮（见 _serve）
    if (b.stopped || b.over || b.eof || !o.pull || b.probe || b.keep) return;
    final total = b.res.total, ahead = o.ahead;
    var want = pos + ahead;
    if (total != null && want > total) want = total;
    // 一小步一小步地挪会要出很多碎块：攒够一截再挪（挪到文件末尾的不用攒）
    if (want <= b.limit || (want - b.limit < ahead ~/ 4 && (total == null || want < total))) return;
    b.limit = want;
    _staff(b);
  }

  void _burstEnd(_Burst b) {
    if (b.over || b.workers > 0 || b.dialing > 0) return;
    if (!b.stopped) {
      final work = b.hasWork;
      if (work && _yields(b)) return; // 让着路：等被等着的那一轮把块都发出去了再接着干（_kick）
      if (work && b.fails < 3) {
        // 还有活却没人干：添人。添不上只会是路上别的轮的数据占着（自己没有在途的、也没在让路，却没空当）：
        // 那就等它们到手 / 收场时再接着干（_pump / _kick）
        _staff(b);
        return;
      }
      // 活干完了，但播放器还在读：歇着，等它往后读了再接着取（见 _need）
      final total = b.res.total;
      if (!work && !b.eof && b.readers > 0 && b.origin.pull && (total == null || b.limit < total)) {
        _kick(b.origin);
        return;
      }
      if (work) {
        b.stop(); // 添不上人：这一轮作废，读它的人改走老办法（stop 里会回到这里收场）
        return;
      }
    }
    b.over = true;
    b.watch?.cancel();
    b.watch = null;
    b.res.bursts.remove(b);
    b.origin.live.remove(b);
    trace?.call('burst-end ${b.from} next=${b.next}');
    b.bump();
    if (b.stopped) {
      _kickLater(b.origin);
    } else {
      _kick(b.origin);
    }
  }

  /// 一条连接替一轮分块取干活：领一块、取回来、再领。fresh = 这条连接是为这一轮现建的
  Future<void> _work(_Burst b, RangeConn c, bool fresh) async {
    final r = b.res, o = b.origin;
    b.workers++;
    var now = _clock.elapsedMilliseconds;
    // 这条连接一口气送得了多少。新连接（和歇久了的）头一个来回只送得了十几 KB，之后每个来回翻一倍，所以块也从 12KB 起、
    // 逐块翻倍；刚用过的还开着上回的口子，接着用上回的大小。通道没有这回事（所有路共用一个发送窗口），不限
    // 刚用过的连接口子还开着：上回送了多少，这回至少还送得了那么多；上回送得少（刚起步）的可以翻一倍——
    // 它的口子是每送完一批翻一倍的。但不超过一块的量：一条连接一口气要太多，最前面那几百 KB 就全压在它一条上了
    var size = o.mux
        ? (1 << 40)
        : (now - c.lastAt < 150 && c.lastSize >= burstFirst ? max(c.lastSize, min(2 * c.lastSize, o.chunk)) : burstFirst);
    var active = now;
    try {
      while (!b.stopped && !c.dead) {
        now = _clock.elapsedMilliseconds;
        if (_yields(b)) break; // 让路：连接交出去（见 finally），轮到了再领
        final int a;
        int e;
        var last = false;
        if (b.holes.isNotEmpty) {
          (a, e) = b.holes.removeAt(0);
          final cap = max(min(size, burstMaxChunk), burstFirst);
          if (e - a > cap) {
            b.holes.insert(0, (a + cap, e));
            e = a + cap;
          }
        } else if (b.next < b.limit) {
          // 手里已经有的不重取
          for (var s = r.have(b.next); s != null && b.next < b.limit; s = r.have(b.next)) {
            b.next = min(s.end, b.limit);
          }
          if (b.next >= b.limit) continue;
          a = b.next;
          final cut = min(b.limit, a < b.fixedEnd ? b.fixedEnd : b.limit); // 一块不跨过「定下的那一段」的末尾
          final want = min(size, cut - a);
          if (o.mux && !o.settled && a < b.fixedEnd) {
            // 通道还没热（它的发送窗口从小起步）：定下的那一段一口气要完，由它按自己的节奏送——
            // 这时候拆成几块，几块在通道里轮流送，最前面的字节反而慢
            e = a + want;
          } else {
            o.maybeDrain(now, now - b.born);
            final used = o.used(b), room = o.room(used, now), thr = min(want, o.chunk);
            if (room < thr && used > 0) {
              o.limitedAt = now; // 在途的够多了：等到手一些再要
              if (!await b.rest(active, thr)) break;
              continue;
            }
            // 几轮都被等着的时候轮着要（见 _turn）：该别的轮先，它有歇着的连接就叫起来（这条先歇着），没有就把这条连接交给它
            final t = _turn(b);
            if (t != null) {
              if (t.idle.isEmpty) {
                b.hand.add(t);
                t.begging = true;
                break;
              }
              if (t.wake()) {
                if (!await b.rest(active, thr)) break;
                continue;
              }
            }
            e = a + min(want, max(room, burstFirst));
          }
          b.next = e;
          if (b.hasWork) {
            b.wake(); // 路上还有空当的话，下一条接着领
          } else {
            last = o.live.length > 1;
          }
        } else if (!b.eof && b.readers > 0 && o.pull && (r.total == null || b.limit < r.total!)) {
          if (o.live.length > 1) _kick(o);
          if (!await b.rest(active, 0)) break; // 播放器还没读到这儿：等它往后读
          continue;
        } else {
          break;
        }
        final seg = _Seg(a, e - a, pin: b.pin && a < b.fixedEnd, temp: a >= b.from + _segCap)
          ..of = b
          ..spot = b.spot;
        r.segs.add(seg);
        _trim(r);
        var want = e - a, got = 0, bad = false, err = false, moved = false;
        trace?.call('chunk $a +$want fly=${b.flying} win=${o.window}');
        b.flying += want;
        b.lastIssue = ++_issued;
        final t0 = now;
        final fly = b.fly[c] = _Fly(a, e, t0, b.lastIssue);
        _watch(b);
        if (last) _kick(o); // 这一轮的块都发出去了（这一块已经记在途了）：让着路的可以接着要了
        try {
          final q = c.send(b.target, range: 'bytes=$a-${e - 1}', onHead: (h) {
            final t = _clock.elapsedMilliseconds;
            o.sawRtt(t - t0, t);
            fly.head = true;
            _passed(b, fly);
            // 文件大小和先前知道的不一样：服务器上这个文件被换过了，手里的旧数据不能再和新的拼在一起（见 _replaced）
            final same = r.total == null || h.total == null || h.total == r.total;
            // 只认「正是我要的这一段」：206、从 a 开始、不比要的多。文件比 e 短的话会少给，那就是到文件末尾了
            final ok = same && h.status == 206 && h.start == a && h.length > 0 && h.length <= e - a && h.total != null;
            final n = ok ? h.length : 0;
            if (ok) {
              o.sawTurn(t - t0, t);
              // 路空了一阵才等到这一块（这台服务器上哪一轮都没有数据在来），而这一轮同时有连接被在途上限拦着：
              // 上限定小了，见 _Origin.lag。这一轮的头一批不算（那时候路上可能还排着上一轮没送完的）
              if (b.lastAny > 0 &&
                  t - o.lastData >= max(o.span ~/ 8, 5) &&
                  b.idle.any((w) => w.thr > 0) &&
                  !o.live.any((x) => x.fly.values.any((f) => f.left > 0 && f.left < f.e - f.a))) {
                o.sawLag(t - t0, t);
              }
              o.lastData = t;
            }
            b.flying -= want - n;
            want = n;
            fly.e = a + n;
            fly.left = n;
            fly.last = b.lastAny = t;
            if (ok) {
              r.total = h.total;
              r.ctype = h.ctype ?? r.ctype;
              if (h.total! < b.limit) b.limit = h.total!;
            } else if (!same) {
              moved = true;
            } else if (h.status == 416) {
              // 这一块整个在文件末尾之后
              if (a < b.limit) b.limit = a;
              b.eof = true;
            } else if (h.status == 200 || h.status == 206) {
              bad = true; // 要一段却给了别的：这台服务器不按范围给
            } else {
              err = true;
              b.errStatus = h.status;
            }
            b.bump();
            seg.bump();
            return ok;
          }, onData: (d) {
            final t = _clock.elapsedMilliseconds;
            got += d.length;
            b.flying -= d.length;
            fly.left = want - got;
            fly.last = b.lastAny = o.lastData = t;
            o.note(d.length, t);
            if (seg.live) seg.add(d);
            if (a < 65536 && r.sniffed != 2) _sniff(b.url, r);
            if (a < 4096 && !r.kinded) _kind(r);
            b.bump();
            _pump(o, b);
          });
          await q.done;
        } catch (_) {
          // 连接断了（或者是 stop() 掐的）
        }
        now = _clock.elapsedMilliseconds;
        b.fly.remove(c);
        seg.stop();
        trace?.call('chunk-end $a $got/$want');
        if (seg.len == 0) r.segs.remove(seg);
        if (moved) {
          _replaced(b.url, r);
        } else if (bad) {
          // 这个地址不按范围给：以后都走老办法，这一轮作废
          o.ok = false;
          b.stop();
        } else if (err) {
          // 服务器回了个错（忙 / 文件一时读不了）：这一块放回去重取；连着几次都这样，这一轮作废（读它的人走老办法，错误照实转给播放器）
          if (++b.fails >= 3) {
            _failed(b);
          } else if (!b.stopped && a < b.limit) {
            b.holes
              ..add((a, min(e, b.limit)))
              ..sort((x, y) => x.$1.compareTo(y.$1));
          }
        } else if (got < want) {
          b.flying -= want - got;
          // 备着的连接可能早被对方关了，一用才知道，那不算数；新建的连接上也什么都没取到，才算这一轮出了问题
          // （我们自己认定丢了包、掐掉重取的不算：那是路上的事，不是服务器的）
          if (got == 0 && fresh && c.served == 0 && !fly.lost) b.fails++;
          if (b.fails >= 3) {
            _failed(b);
          } else if (!b.stopped && a + got < b.limit) {
            b.holes
              ..add((a + got, min(a + want, b.limit)))
              ..sort((x, y) => x.$1.compareTo(y.$1));
          }
        } else {
          b.fails = 0;
          o.good = true;
          o.deaths = 0;
          c.lastAt = now;
          c.lastSize = want;
          if (!o.mux) size = min(max(size, 2 * want), max(burstMaxChunk, o.chunk));
          active = now;
        }
        b.bump();
      }
    } finally {
      b.workers--;
      // 有别的轮等着接手这条连接（见 _Burst.shed）：直接给它；没有就还给连接池
      _Burst? to;
      while (b.hand.isNotEmpty && to == null) {
        final x = b.hand.removeAt(0);
        x.begging = false;
        if (!x.stopped && !x.over && x.hasWork && !c.dead && !c.busy) to = x;
      }
      if (to != null) {
        trace?.call('hand ${to.from}');
        _work(to, c, false);
      } else {
        o.pool.give(c); // 断了的、还忙着的它不收
      }
      _staff(b); // 还有活而人手不够了（这条断了）：添一条
      _burstEnd(b);
      // 这条连接空出来了：同一台服务器上别的轮要不要（让路的把热连接交给被等着的；被等着的干完了，后台的接手）
      if (o.live.length > 1 || (o.live.length == 1 && !identical(o.live.first, b))) {
        for (final x in o.live.toList()) {
          if (!identical(x, b) && x.wanted) _staff(x);
        }
        if (b.stopped) {
          _kickLater(o);
        } else {
          _kick(o, b);
        }
      }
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
        _learn(url, r, up);
        seg.bump();
        if (r.gone) throw const HttpException('文件被换过了');
        // 一直不来数据的（连接悄悄死了，见 silentMs）到期作废：这一段停在取到的地方，等着它的播放请求从那儿另找来源接着取。
        // 不设期限的话那个请求会一直等一条死连接——没有哪里会报错，网络好了也回不来
        await for (final c in up.timeout(Duration(milliseconds: silentMs))) {
          if (!seg.live) break; // 没人要了（播放器跳走了 / 这部片被挤出去了）
          seg.add(c);
          if (from == 0) _sniff(url, r);
          if (from == 0 && !r.kinded) _kind(r);
          if (seg.len >= seg.cap) break; // 服务端给多了
        }
        if (from == 0 && seg.live) _sniff(url, r);
      } catch (e) {
        if (e is TimeoutException) _silent();
        if (seg.len == 0) r.segs.remove(seg);
      }
      seg.stop();
    }();
    return seg;
  }

  /// 文件开头到手了：认格式，把播放器接下来马上要去取的那一段并行先取回来
  void _sniff(String url, _Res r) {
    final total = r.total;
    if (r.sniffed == 2 || total == null) return;
    // 每来一块就看一次，直到认出来或者看满 64KB（播放器可能只读十几 KB 就跳走，等不到 64KB）
    final head = r.prefix(65536);
    final all = head.length >= 65536 || head.length >= total;
    if (head.length < 2048 && !all) return;
    final from = tailStart(head, total);
    if (from != null || all) r.sniffed = 2;
    // 紧跟在片头后面的不用另取：片头那 1MB 和它之后的那一路会带到
    if (from == null || from <= headBytes + skipAhead || from >= total || total - from > _tailMax || r.find(from) != null || r.burstAt(from) != null) return;
    // 新连接起步慢（头一个来回只能送十几 KB，逐回合翻倍）：末尾的索引也分块取；不能分块取的地址分 4 路同时取，少等两三个来回
    if (_burst(url, r, from, total - from, pin: true, lead: true) != null) return;
    final n = total - from > 256 * 1024 ? 4 : 1, step = ((total - from) / n).ceil();
    for (var a = from; a < total; a += step) {
      _spawn(url, r, a, min(a + step, total), pin: true);
    }
  }

  /// 看文件开头的字节，返回「播放器打开时会跳去读的那一段」从哪开始（一直到文件末尾）；不需要就返回 null。
  ///   TS / MPG：末尾几百 KB（算时长）；AVI：末尾的索引；MP4 / MOV：排在影片数据后面的索引（moov）；MKV：排在后面的 Cues
  /// 开头到手了：是不是 MPG（见 _grope）。和 _sniff 分开——按扩展名一打开就去取末尾的那些（TS / MPG）不走 _sniff
  void _kind(_Res r) {
    final h = r.prefix(400);
    if (h.length < 400 && (r.total == null || h.length < r.total!)) return;
    r.kinded = true;
    r.gropes = mpegPs(h);
  }

  /// MPG（MPEG 节目流）：开头是 pack 头
  static bool mpegPs(Uint8List h) => h.length >= 4 && h[0] == 0 && h[1] == 0 && h[2] == 1 && h[3] == 0xba;

  /// 没有索引的格式：TS（每 188 字节一个 0x47）、M2TS（192 字节一包，0x47 在第 5 个字节）、MPG
  static bool indexless(Uint8List h) =>
      (h.length > 376 && h[0] == 0x47 && h[188] == 0x47 && h[376] == 0x47) ||
      (h.length > 396 && h[4] == 0x47 && h[196] == 0x47 && h[388] == 0x47) ||
      mpegPs(h);

  static int? tailStart(Uint8List h, int total) {
    if (h.length < 12) return null;
    int u32(int p) => (h[p] << 24) | (h[p + 1] << 16) | (h[p + 2] << 8) | h[p + 3];
    int le32(int p) => h[p] | (h[p + 1] << 8) | (h[p + 2] << 16) | (h[p + 3] << 24);
    String four(int p) => String.fromCharCodes(h, p, p + 4);
    if (indexless(h)) return max(0, total - tailBytes);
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
    final r = _Ebml(h);
    var e = r.head();
    if (e == null || e.$1 != 0x1a45dfa3) return null;
    r.p += e.$2;
    e = r.head();
    if (e == null || e.$1 != 0x18538067) return null;
    final seg = r.p;
    for (;;) {
      e = r.head();
      if (e == null || e.$1 == 0x1f43b675) return null;
      final end = r.p + e.$2;
      if (e.$1 != 0x114d9b74) {
        r.p = end;
        continue;
      }
      // SeekHead：找指向 Cues 的那一条
      while (r.p < end && r.p < h.length) {
        final s = r.head();
        if (s == null) return null;
        final sEnd = r.p + s.$2;
        if (s.$1 == 0x4dbb) {
          var isCues = false;
          int? pos;
          while (r.p < sEnd && r.p < h.length) {
            final f = r.head();
            if (f == null || r.p + f.$2 > h.length) return null;
            final p = r.p;
            if (f.$1 == 0x53ab) isCues = f.$2 == 4 && h[p] == 0x1c && h[p + 1] == 0x53 && h[p + 2] == 0xbb && h[p + 3] == 0x6b;
            if (f.$1 == 0x53ac) pos = r.uint(f.$2);
            r.p += f.$2;
          }
          if (isCues && pos != null) return seg + pos;
        }
        r.p = sEnd;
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
      trace?.call('req ${m.group(1)}');
      // MPG 跳转时本来就是来回跳着试探的（见 _grope），那不是「音画分开存放」
      if (!_of(url).gropes) _noteJump(seg[1], int.parse(m.group(1)!));
      return _serve(q, url, int.parse(m.group(1)!), range != null);
    }
    await _pass(q, url, range);
  }

  Future<void> _serve(HttpRequest q, String url, int start, bool ranged) async {
    final res = q.response, r = _of(url);
    // 要的位置在文件末尾之后（文件多大已经知道）：照规矩回 416
    final known = r.total;
    if (known != null && start > 0 && start >= known) {
      res.statusCode = 416;
      res.headers.set('content-range', 'bytes */$known');
      return res.close();
    }
    HttpClientResponse? up; // 手里没有这一段：现在就去取（顺便知道文件多大）
    // 这个请求跟着的那一轮分块取：它读到哪，那一轮就往后取到哪（见 _need）；它走了、又没有别的请求跟着，那一轮就停
    _Burst? cur;
    var probing = false; // MPG 跳转时的一下试探：先当它读一下就走（见 _grope）——手里有的照给，不为它往后取
    // guest：这个请求是以「试探」的身份跟着 cur 的（见 _Burst.guests）——它要的数据手里现成有，只是顺带跟上正接着往后取的那一轮。
    // 它等着的数据得由那一轮现取的（adopt = false）是正经跟着：不然那一轮一停（只剩试探的跟着就不要新的块），它永远等不到
    var guest = false;
    void follow(_Burst? b, {bool adopt = false}) {
      final old = cur;
      if (identical(old, b)) return;
      final was = guest;
      cur = b;
      guest = b != null && adopt && probing && !b.probe;
      if (b != null) {
        if (guest) {
          b.guests++;
        } else if (++b.readers == 1) {
          b.wakeAll();
          _launch(b); // 它原先要是让着路（连接都交出去了），现在有人等了：马上把人上齐
        }
      }
      if (old != null) {
        was ? old.guests-- : old.readers--;
        if (old.readers == 0 && old.guests == 0) old.leave();
      }
      if (b != null) _prio(b.origin);
    }

    // 续播（见 _Res.aim）：播放器跳到落点了，或者去的是预判之外的地方——这个文件等着的那些不用再等
    if (r.aim != 0 && start >= headBytes) {
      final x = r.aimAt;
      if ((x != null && start >= x && start < x + headBytes) || !r.guess.any((g) => g.$1 <= start && start < g.$2)) _aimed(r);
    }
    // 续播的落点是照着目录预判的（见 _resume）。播放器来要的不是预判的那几段（内核另有算法 / 用户自己跳走了）：
    // 那几段不再算「马上要的」，给它真正要的让路
    if (r.guess.isNotEmpty && start >= headBytes && !r.guess.any((g) => g.$1 <= start && start < g.$2)) {
      r.guess.clear();
      for (final b in r.bursts) {
        b.rush = false;
      }
    }
    // 播放器开着这个文件：它的末尾索引这时候算「马上要的」（见 _Burst.wanted）
    var serving = true;
    if (++r.serving == 1) {
      for (final b in r.bursts.toList()) {
        if (!b.lead && !b.rush) continue;
        b.wakeAll();
        _launch(b);
        _prio(b.origin);
      }
    }
    void detach() {
      follow(null);
      if (!serving) return;
      serving = false;
      if (--r.serving == 0) {
        for (final b in r.bursts.toList()) {
          if (b.lead || b.rush || r.aim != 0) _kickLater(b.origin);
        }
      }
    }

    try {
      if (start == 0) {
        _head(url, r);
      } else if (r.gropes) {
        probing = _grope(url, r, start);
      } else if (r.find(start) == null && r.burstAt(start) == null) {
        _burst(url, r, start, headBytes);
      }
      // 这里的数据正由哪一轮取：跟着它。已经在手里的话，跟上正接着这一段的末尾往后取的那一轮——
      // 原来跟着它的请求马上要走（播放器收到这边的响应就关旧连接），别让它因此停下、把取好的扔了
      final at = r.burstAt(start);
      follow(at ?? (r.have(start) != null ? r.burstNear(r.runEnd(start)) : null), adopt: at == null);
      // 等到知道文件多大：正在取这里的那一路收到响应头就知道了
      while (r.total == null) {
        final b = r.burstAt(start), s = r.find(start);
        if (b != null) {
          await b.changed();
        } else if (s != null && s.live) {
          await s.changed();
        } else {
          break;
        }
      }
      // 还不知道文件多大：只能先问服务端（响应头里要写长度）。已经知道的（跳转）不在这里等——马上把响应头给播放器，
      // 它收到新连接的响应才会关掉旧连接，旧的那一路才能早点停下不再占着路；要的数据随后在下面的循环里取
      if (r.total == null) {
        up = await _open(url, 'bytes=$start-');
        if (up.statusCode != 206) {
          detach();
          return await _relay(q, up);
        }
        _learn(url, r, up);
      }
    } catch (_) {
      detach();
      res.statusCode = 502;
      return res.close();
    }
    final total = r.total!;
    if (start > 0 && start >= total) {
      up?.listen((_) {}).cancel();
      detach();
      res.statusCode = 416;
      res.headers.set('content-range', 'bytes */$total');
      return res.close();
    }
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
      detach();
      return;
    }
    // 关掉「攒小包」：本机回环上一个包能装 64KB，我们给的头几块（十几 KB）都算小包——前一个小包（响应头）对方还没确认时，
    // 后一个会被系统扣住，而对方的确认本身又要拖 40ms 才发。实测有的跳转因此白等 33ms
    try {
      out.setOption(SocketOption.tcpNoDelay, true);
    } catch (_) {}
    var gone = false;
    final leftC = Completer<void>();
    void bye() {
      if (!gone) trace?.call('gone $start');
      gone = true;
      if (!leftC.isCompleted) leftC.complete();
    }

    out.listen((_) {}, onDone: bye, onError: (_) => bye(), cancelOnError: true);
    out.done.then((_) => bye(), onError: (_) => bye());
    final left = leftC.future;
    // 试探的那个请求过了 gropeLinger 还在，就是留下来了（要从这儿往下放）——照常跟着往后取。从哪一刻算起：
    // 手里现成有的（退的那几步），从给出头一个字节算——它要的就在那儿，读到了几毫秒内就走；
    // 现取的（折半探的那一小段、退到手里没有的地方现取的那一截）是陆续到的，从这一截全给完算——到一半就当它留下的话，
    // 会把后面的也要来，挡住它下一步（实测：一截 46KB 的到了一半被当成留下，后面起了一轮 200KB，下一步因此多等 88ms）
    final stayed = Completer<void>();
    Timer? stayT;
    void stay() {
      if (stayed.isCompleted) return;
      probing = false;
      final f = cur;
      if (f != null && !gone) {
        if (guest) {
          guest = false;
          f.guests--;
          if (++f.readers == 1) {
            f.wakeAll();
            _launch(f);
          }
        }
        _stay(f); // 定长的一截（keep）不用管：它不跟着往后取（见 _need），读到它后面去的时候下面另起一轮
      }
      stayed.complete();
    }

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
    // 探针：交给播放器的字节数每过一个档报一次
    var mark = 0;
    void given() {
      const marks = [1, 16384, 65536, 131072, 262144, 524288, 1048576, 2097152, 4194304, 8388608];
      while (mark < marks.length && pos - start >= marks[mark]) {
        trace?.call('out $start +${marks[mark]}');
        mark++;
      }
    }

    // 老办法（不分块取的服务器）：片头快给完时先把「片头之后」的请求发出去，等片头给完响应也到了，中间不断流
    Future<HttpClientResponse>? next;
    var nextAt = -1;
    void dropNext() {
      next?.then((u) => u.listen((_) {}).cancel(), onError: (_) {});
      next = null;
    }

    // region：正在给的这一段是定长的（片头，或者一轮不跟着往后取的分块取）——给到一半时先把它之后的请求发出去
    (int, int)? region = start < headBytes ? (0, headBytes) : null;
    var runEnd = -1; // 手里连着有到哪（没有哪一轮在往后取时才算）
    var dry = 0; // 连着几次另起一轮都没取到数据
    // 上游取不到（网断了、换网络的那几秒、服务器正在重启 / 正忙）：不把这事甩给播放器。它重连几次不成（实测 4 秒）
    // 就当成文件到头了，手里的缓冲放完后报「播完」——片子被记成看完了，接着跳到下一部。
    // 所以拿住它这条连接等着，隔一会儿再试，网络回来就从断的地方接着给，它那边只是多缓冲了一阵；
    // 它自己走了（跳转 / 关掉 / 等久了重连过来——那是另一个请求，照样等着）才算完
    var wait = holdFirst;
    Future<bool> hold() async {
      trace?.call('hold $pos ${wait}ms');
      r.broke = true;
      await Future.any([Future<void>.delayed(Duration(milliseconds: wait)), left]);
      wait = min(wait * 2, holdMax);
      dry = 1; // 再试时只起一轮（不成就接着等）：断着网的时候别一遍遍白建一大批连接
      return !gone && !r.gone;
    }

    try {
      while (pos < total && !gone && !r.gone) {
        final s = up == null ? r.find(pos) : null;
        var b = up == null ? r.burstAt(pos) : null;
        if (b != null) {
          follow(b, adopt: pos > start); // 试探的请求已经拿到过数据了：再往后的算顺带跟着
        } else if (s != null && up == null && next == null && pos >= runEnd && !probing) {
          // 这里的数据手里有，连着有到 runEnd：跟上正接着那里往后取的那一轮；没有的话（提前取好的片头、以前留下的一段）从那里起一轮
          runEnd = r.runEnd(pos);
          final c = cur;
          if (runEnd < total && !(c != null && !c.over && !c.stopped && !c.keep && !c.probe && c.from <= runEnd && runEnd <= c.limit)) {
            // 另起一轮也记在 dry 上：接连起的都没取到数据（网断了）就不再起，走下面「等一等再试」那条路。
            // 不记的话，断网时这里会一圈圈空转（上一轮作废的那一刻，它的块留下的空段还没收走，看着像「手里有」）
            var nb = r.burstNear(runEnd);
            if (nb == null && dry < 2) {
              nb = _burst(url, r, runEnd, headBytes);
              if (nb != null) dry++;
            }
            follow(nb ?? cur);
          }
        }
        final f = cur;
        if (f != null && up == null) {
          if (f.over || f.stopped) {
            follow(null);
          } else {
            if (!probing) _need(f, pos); // 读到这儿了：跟着的那一轮接着往后取
            region = f.origin.pull ? null : (f.from, f.limit);
            if (b == null && s == null) b = r.burstAt(pos); // 刚往后挪过：这里现在归它取了
          }
        }
        final g = region;
        if ((s != null || b != null) && next == null && g != null && pos < g.$2 && pos >= g.$1 + (g.$2 - g.$1) ~/ 2 && g.$2 < total && r.find(g.$2) == null && r.burstAt(g.$2) == null) {
          nextAt = g.$2;
          next = _open(url, 'bytes=$nextAt-')..ignore();
        }
        if (s == null && b != null) {
          await Future.any([b.changed(), left, if (probing) stayed.future]); // 这里的数据那一轮会取回来
          continue;
        }
        if (s != null) {
          if (pos < s.end) {
            final upTo = s.end;
            for (final c in s.read(pos).toList()) {
              await give(c);
            }
            pos = upTo;
            dry = 0;
            wait = holdFirst;
            r.broke = false;
            if (s.temp && !s.live && pos >= s.end) r.segs.remove(s); // 用完就扔的
            if (trace != null) given();
            if (probing && stayT == null && !((cur?.probe ?? false) || (cur?.keep ?? false))) stayT = Timer(Duration(milliseconds: gropeLinger), stay);
          } else {
            await Future.any([s.changed(), if (b != null) b.changed(), left, if (probing) stayed.future]);
          }
          continue;
        }
        // 试探的那一下，该给的给完了：它多半这就走（读到时间戳了）。等一小会儿还在，才接着往下取
        if (probing) {
          stayT ??= Timer(Duration(milliseconds: gropeLinger), stay);
          await Future.any([stayed.future, left]);
          continue;
        }
        // 手里没有，也没人在取。能分块取的再起一轮（上一轮中途作废了 / 留着的那段被淘汰了）
        if (up == null && next == null && dry < 2) {
          dry++;
          final nb = _burst(url, r, pos, headBytes);
          if (nb != null) {
            follow(nb);
            continue;
          }
        }
        // 老办法：一条连接从这里一路取到底，边给播放器边把开头一段留下
        final HttpClientResponse u;
        try {
          if (up == null && next != null && nextAt == pos) {
            up = await next;
            next = null;
          }
          u = up ?? await _open(url, 'bytes=$pos-');
        } catch (e) {
          up = null;
          dropNext();
          // 请求发出去一直没有回音（见 _answer）：那条连接是死的，已经等了够久，换条新的马上重来。
          // 连不上的：等一等再试（见 hold）
          if (e is TimeoutException) {
            r.broke = true; // 数据眼下是断着的（接上了、给了播放器字节才清）
          } else if (!await hold()) {
            break;
          }
          continue;
        }
        up = null;
        if (u.statusCode != 206) {
          u.listen((_) {}).cancel().catchError((_) {});
          // 服务器正忙 / 正在重启：等它。别的（文件没了、没权限、不按范围给）等也没用，断开，让播放器照实知道
          if (u.statusCode >= 500 || u.statusCode == 429) {
            if (!await hold()) break;
            continue;
          }
          r.broke = true;
          throw const HttpException('后面的取不到');
        }
        // 等服务器回应的这一会儿，播放器已经走了：当场断开。不能指望下面的 it.cancel()——一次都没读过的 StreamIterator
        // 取消了等于没取消，它根本没碰过那条连接。播放器来回跳着读的片子（声音和画面隔得远）几秒就这样攒上千条，
        // 系统给的名额用光以后哪一路都取不到数据，一直转圈
        if (gone) {
          u.listen((_) {}).cancel().catchError((_) {});
          break;
        }
        final seg = _Seg(pos, _segCap, own: true);
        r.segs.add(seg);
        _trim(r);
        final it = StreamIterator(u), from = pos;
        try {
          // 等下一段：上游悄悄不来数据了（见 silentMs）按断了算。播放器不读的那阵子（停着、缓冲满了）不在这儿等，不计时
          while (!gone && await Future.any([it.moveNext().timeout(Duration(milliseconds: silentMs)), left.then((_) => false)])) {
            final c = it.current;
            if (seg.live && seg.len < seg.cap) {
              seg.add(c);
            } else if (seg.live) {
              seg.stop();
            }
            await give(c);
            pos += c.length;
            wait = holdFirst;
            r.broke = false;
            if (trace != null) given();
          }
        } catch (e) {
          // 上游这条连接中途断了：下面等一等，从断的地方接着取。是悄悄死掉的（一直不来数据）：闲着的那些也别用了
          if (e is TimeoutException) {
            trace?.call('up-silent');
            r.broke = true;
            _fresh();
          }
        } finally {
          seg.stop();
          it.cancel().catchError((_) {}); // 没读完就取消 = 断开上游这条连接
        }
        // 没给全上游就断了。这一趟有进展的（服务器 / 中间的转发每隔一段就断一次连接的那种）马上接着取；
        // 一个字节都没来的才等一等再试
        if (pos < total && !gone && pos == from && !await hold()) break;
      }
      if (!gone) await out.close().timeout(const Duration(seconds: 5));
    } catch (_) {}
    stayT?.cancel();
    dropNext();
    detach();
    // 一开头就向服务端要来的那一路，播放器没等到用就走了（快速换片 / 连着跳转）：也得放掉。
    // 不放的话它一直占着一条流和它那份收发窗口，攒到十几条，整条直连上别的请求一个字节也收不到，
    // 要等探活超时（4 秒）断开重连才恢复——实测 Windows 上放三四分钟必现一次
    try {
      up?.listen((_) {}).cancel();
    } catch (_) {}
    // 发了一半出错也是直接断开：播放器会从断的地方重连
    out.destroy();
  }

  /// 发出请求、等响应头，最多等 silentMs（见那里）：到时还没有，这条连接是死的——掐掉这个请求，闲着的那些也换掉，报超时
  Future<HttpClientResponse> _answer(HttpClientRequest q) => q.close().timeout(Duration(milliseconds: silentMs), onTimeout: () {
        trace?.call('up-silent');
        q.abort();
        _fresh();
        throw TimeoutException('上游没回应');
      });

  Future<HttpClientResponse> _open(String url, String? range, {bool spare = true}) async {
    trace?.call('up-open $range');
    final q = await _hc.getUrl(Uri.parse(url));
    if (range != null) q.headers.set('range', range);
    final r = await _answer(q);
    trace?.call('up-resp $range ${r.statusCode}');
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
