// 自己管连接的 HTTP/1.1「按范围取」客户端（只用 Dart 自己的库，测速工具要把它和 netproxy.dart 一起编成命令行程序）。
//
// 为什么不用 dart:io 的 HttpClient：打开一部片、跳转之后的头几百 KB 是要抢时间的。新连接起步慢——头一个来回只能送
// 十几 KB，之后每个来回翻一倍——唯一的办法是同时用很多条连接，把这几百 KB 切成小块按顺序分下去，谁空了谁接着领下一块
// （见 netproxy.dart 的 _Burst）。这要求知道每条连接此刻是闲是忙、是现成的还是要新建，HttpClient 不给这些。
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

/// 响应头里我们用得着的那几样
class RangeHead {
  RangeHead(this.status, this.length, this.start, this.total, this.ctype);
  final int status;
  final int length; // 这次响应的正文多长
  final int? start; // 正文从文件的哪里开始（Content-Range 里的第一个数）
  final int? total; // 整个文件多大（Content-Range 里「/」后面那个数）
  final String? ctype;
}

/// 发出去的一个请求：head 在响应头到了时完成，done 在正文收完时完成；连接中途断了两个都报错
class RangeReq {
  RangeReq(this.head, this.done);
  final Future<RangeHead> head;
  final Future<void> done;
}

/// 一条连接。同一时刻只跑一个请求，用完还回连接池接着用
class RangeConn {
  RangeConn._(this._sock, this._host) {
    _sock.listen(_onData, onError: (_) => _end(), onDone: _end, cancelOnError: true);
    _sock.done.then((_) {}, onError: (_) {}); // 写的那一半出错（对方断了）：读的那一半会报，这里不要再冒成没处理的异常
  }

  final Socket _sock;
  final String _host;
  bool dead = false, busy = false;

  /// 这条连接上已经跑完过几个请求（0 = 刚建的，对方的发送窗口还是起步大小）
  int served = 0;

  /// 上一块是什么时候取完的、多大（用它的人记的，用的是那边自己的钟）：刚用过的连接，对方的发送窗口还开着那么大
  int lastAt = -1000000, lastSize = 0;

  /// 什么时候建的（连接池的钟）；什么时候闲下来的（墙上的钟，毫秒——应用被挂起、手机睡着的那段时间也要算进去）
  int born = 0, idleAt = 0;

  /// 空闲着的时候被对方关了
  void Function()? onIdleClose;

  Uint8List? _pending; // 还没收全的响应头
  Completer<RangeHead>? _head;
  Completer<void>? _done;
  void Function(Uint8List)? _sink;
  bool Function(RangeHead)? _onHead;
  int _left = -1; // 正文还剩多少没到；-1 = 响应头还没收全
  bool _keep = true, _noBody = false, _unframed = false;

  static final String _ua = () {
    final c = HttpClient();
    final ua = c.userAgent ?? 'Dart (dart:io)';
    c.close();
    return ua;
  }();

  static Future<RangeConn> dial(Uri origin, {Duration timeout = const Duration(seconds: 10)}) async {
    final tls = origin.scheme == 'https';
    final port = origin.hasPort ? origin.port : (tls ? 443 : 80);
    final raw = await Socket.connect(origin.host, port, timeout: timeout);
    Socket s = raw;
    if (tls) {
      // 握手也要有个头（上面的 timeout 只管连上）：对方连上了却不回话的话，这条会一直挂着，等它的那一轮也收不了场。
      // 只说 http/1.1：这里的请求是一条连接一个，自己排
      try {
        s = await SecureSocket.secure(raw, host: origin.host, supportedProtocols: const ['http/1.1']).timeout(timeout);
      } catch (_) {
        raw.destroy();
        rethrow;
      }
    }
    try {
      s.setOption(SocketOption.tcpNoDelay, true);
    } catch (_) {}
    final h = origin.host.contains(':') ? '[${origin.host}]' : origin.host;
    return RangeConn._(s, origin.hasPort ? '$h:${origin.port}' : h);
  }

  /// 发一个请求。target 是请求行里的路径（带查询串）。响应头一到先叫 onHead（正文的第一块可能和它在同一个包里，
  /// 所以要不要这份正文得当场说）：返回 false = 不是我要的，正文不用给我（小的悄悄读掉，连接留着；大的直接断开）。
  /// 要的话正文每到一块叫一次 onData
  RangeReq send(String target, {String method = 'GET', String? range, bool Function(RangeHead)? onHead, void Function(Uint8List)? onData}) {
    if (busy || dead) throw StateError('这条连接现在不能发请求');
    busy = true;
    final head = _head = Completer<RangeHead>(), done = _done = Completer<void>();
    // 没人等的时候出错不算「没处理的异常」；等着的人照样收得到
    head.future.ignore();
    done.future.ignore();
    _sink = onData;
    _onHead = onHead;
    _noBody = method == 'HEAD';
    _pending = null;
    _left = -1;
    final b = StringBuffer()
      ..write('$method $target HTTP/1.1\r\n')
      ..write('Host: $_host\r\n')
      ..write('User-Agent: $_ua\r\n')
      ..write('Accept: */*\r\n')
      ..write('Accept-Encoding: identity\r\n')
      ..write('Connection: keep-alive\r\n');
    if (range != null) b.write('Range: $range\r\n');
    b.write('\r\n');
    try {
      _sock.add(latin1.encode(b.toString()));
    } catch (_) {
      _end();
    }
    return RangeReq(head.future, done.future);
  }

  /// 不要了：HTTP/1.1 里取消一个发到一半的响应只有断开这一个办法
  void abort() => _end();

  void _onData(Uint8List d) {
    if (!busy) return _end(); // 没在等响应却来了数据：对不上了，这条不要了
    var o = 0;
    if (_left < 0) {
      final p = _pending;
      if (p != null) {
        d = Uint8List(p.length + d.length)
          ..setRange(0, p.length, p)
          ..setRange(p.length, p.length + d.length, d);
      }
      final e = _headEnd(d);
      if (e < 0) {
        if (d.length > 65536) return _end(); // 响应头不该这么长
        _pending = d;
        return;
      }
      _pending = null;
      final RangeHead h;
      try {
        h = _parse(latin1.decode(Uint8List.sublistView(d, 0, e)));
      } catch (_) {
        return _end();
      }
      o = e + 4;
      _left = _noBody || h.status == 204 || h.status == 304 ? 0 : h.length;
      var want = true;
      final oh = _onHead;
      if (oh != null) {
        try {
          want = oh(h);
        } catch (_) {
          want = false;
        }
      }
      _head?.complete(h);
      if (_unframed) return _end(); // 正文没法按长度收：状态码已经报给用的人了，这条连接不要了
      if (!want) {
        if (_left > 65536) return _end();
        _sink = null;
      }
    }
    if (_left > 0 && o < d.length) {
      final n = min(_left, d.length - o);
      _left -= n;
      final sink = _sink;
      if (sink != null) sink(o == 0 && n == d.length ? d : Uint8List.sublistView(d, o, o + n));
      o += n;
    }
    if (_left == 0) {
      if (o < d.length) _keep = false; // 比说好的多：这条连接后面的内容不能信了
      final done = _done;
      _head = null;
      _done = null;
      _sink = null;
      _onHead = null;
      busy = false;
      served++;
      if (!_keep) {
        dead = true;
        _sock.destroy();
      }
      done?.complete();
    }
  }

  static int _headEnd(Uint8List d) {
    for (var i = 0; i + 3 < d.length; i++) {
      if (d[i] == 13 && d[i + 1] == 10 && d[i + 2] == 13 && d[i + 3] == 10) return i;
    }
    return -1;
  }

  RangeHead _parse(String text) {
    final lines = text.split('\r\n');
    final st = RegExp(r'^HTTP/1\.([01]) (\d{3})').firstMatch(lines.first);
    if (st == null) throw const FormatException('不是 HTTP/1.x 的响应');
    final h = <String, String>{};
    for (final l in lines.skip(1)) {
      final c = l.indexOf(':');
      if (c > 0) h[l.substring(0, c).trim().toLowerCase()] = l.substring(c + 1).trim();
    }
    // 只认「说清楚了正文多长」的响应。分块传输的 / 没说长度的，按范围取文件不会遇到，服务器报错时倒可能这样回
    // （404、416、正忙）：状态码照样报给用的人——它要据此决定是到文件末尾了、还是这台服务器先别这样取了——
    // 正文没法按长度收，报完这条连接就关掉（见 _onData）
    final len = int.tryParse(h['content-length'] ?? '');
    final status = int.parse(st.group(2)!);
    final bodyless = _noBody || status == 204 || status == 304;
    _unframed = !bodyless && (h.containsKey('transfer-encoding') || len == null || len < 0);
    final conn = (h['connection'] ?? '').toLowerCase();
    _keep = st.group(1) == '1' ? !conn.contains('close') : conn.contains('keep-alive');
    final cr = RegExp(r'^bytes (\d+)-\d+/(\d+)$').firstMatch(h['content-range'] ?? '');
    return RangeHead(status, _unframed || len == null || len < 0 ? 0 : len, cr == null ? null : int.parse(cr.group(1)!), cr == null ? null : int.parse(cr.group(2)!), h['content-type']);
  }

  void _end() {
    if (dead) return;
    dead = true;
    try {
      _sock.destroy();
    } catch (_) {}
    final head = _head, done = _done, wasBusy = busy;
    _head = null;
    _done = null;
    _sink = null;
    _onHead = null;
    busy = false;
    const gone = SocketException('连接断了');
    if (head != null && !head.isCompleted) head.completeError(gone);
    if (done != null && !done.isCompleted) done.completeError(gone);
    if (!wasBusy) onIdleClose?.call();
  }
}

/// 和一台服务器之间的一组连接
class RangePool {
  RangePool(this.origin);
  final Uri origin;
  final List<RangeConn> _idle = [];
  bool _closed = false;
  static final Stopwatch _clock = Stopwatch()..start();

  /// 空闲的最多留几条
  int keep = 12;

  /// 预先备着的连接老是没等到用就被对方关了（有的服务器空闲几秒就关）：不再预备，用的时候现建
  bool lazy = false;
  int _warmed = 0, _wasted = 0, _spare = 0, _refreshing = 0;

  /// 闲了这么久（毫秒）还没续过的连接不再用：平时每二十几秒续一次（见 refresh），闲到这个数说明续的那一下没轮上——
  /// 应用被挂起过、手机睡过、网络换过。这种连接对方或者路上的路由器多半已经忘了，请求发过去石沉大海，也不报错
  static int staleMs = 60000;

  int get idle => _idle.length;

  /// 现成的空闲连接；没有就是 null。后还回来的先用：它那一路的发送窗口最可能还开着
  RangeConn? take() {
    final now = DateTime.now().millisecondsSinceEpoch;
    while (_idle.isNotEmpty) {
      final c = _idle.removeLast();
      c.onIdleClose = null;
      if (c.dead) continue;
      final age = now - c.idleAt;
      if (age < 0 || age > staleMs) {
        c.abort();
        continue;
      }
      return c;
    }
    return null;
  }

  /// 手上空闲的都不要了（刚发现这台服务器的连接悄悄失效了：同一批的多半也一样）
  void flush() {
    for (final c in _idle.toList()) {
      c.onIdleClose = null;
      c.abort();
    }
    _idle.clear();
  }

  /// front：排到最后才用的位置（刚续过的：对方的发送窗口早关小了，不如刚用过的热）
  void give(RangeConn c, {bool front = false}) {
    if (c.dead || c.busy) return;
    if (_closed) return c.abort();
    c.idleAt = DateTime.now().millisecondsSinceEpoch;
    c.onIdleClose = () {
      _idle.remove(c);
      // 建好不到 20 秒、一次没用上就被对方关了：这台服务器留不住空闲连接
      if (c.served == 0 && _clock.elapsedMilliseconds - c.born < 20000) _wasted++;
    };
    if (front) {
      _idle.insert(0, c);
    } else {
      _idle.add(c);
    }
    // 留太多没有用：最久没用的关掉
    while (_idle.length > keep) {
      final old = _idle.removeAt(0);
      old.onIdleClose = null;
      old.abort();
    }
  }

  /// 新建一条；建不起来是 null
  Future<RangeConn?> dial() async {
    try {
      final c = await RangeConn.dial(origin);
      c.born = _clock.elapsedMilliseconds;
      return c;
    } catch (_) {
      return null;
    }
  }

  /// 备够 n 条空闲连接（为备用正在建的、正在续的也算；别人现建现用的那些不算——它们建好就被用掉了）
  void warm(int n) {
    if (_warmed >= 8 && _wasted * 2 > _warmed) lazy = true;
    if (lazy || _closed) return;
    for (var k = _idle.length + _spare + _refreshing; k < n; k++) {
      _warmed++;
      _spare++;
      dial().then((c) {
        _spare--;
        if (c != null) give(c);
      });
    }
  }

  /// 闲了一阵的连接续一下（发一个不带正文的请求）：服务器空闲久了会关连接，续上就一直能用，不用隔一会儿重建一批。
  /// 顺便量一个来回要多久（毫秒），量到了叫 onRtt
  void refresh(String target, void Function(int ms) onRtt) {
    final now = _clock.elapsedMilliseconds, wall = DateTime.now().millisecondsSinceEpoch;
    for (final c in _idle.toList()) {
      final age = wall - c.idleAt;
      if (c.dead || (age >= 0 && age < 15000)) continue;
      _idle.remove(c);
      c.onIdleClose = null;
      if (age < 0 || age > staleMs) {
        c.abort(); // 太久没续过：多半已经失效，不试了（试一次要白等几秒）
        continue;
      }
      _refreshing++;
      var open = true;
      void end() {
        if (!open) return;
        open = false;
        _refreshing--;
      }

      try {
        final q = c.send(target, method: 'HEAD', onHead: (_) {
          onRtt(_clock.elapsedMilliseconds - now);
          return true;
        });
        final t = Timer(const Duration(seconds: 5), c.abort); // 几秒都没回话：这条已经失效了
        q.done.then((_) {
          t.cancel();
          end();
          give(c, front: true);
        }, onError: (_) {
          t.cancel();
          end();
        });
      } catch (_) {
        end();
      }
    }
  }

  void close() {
    _closed = true;
    for (final c in _idle.toList()) {
      c.abort();
    }
    _idle.clear();
  }
}
