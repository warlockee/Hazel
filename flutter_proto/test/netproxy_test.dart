import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hazel/netproxy.dart';
import 'package:hazel/rangepool.dart';

/// 假的服务端：一个 3MB 的文件，第 i 个字节是 (i * 31 + i ~/ 977) % 251；记下每个请求的 Range
void main() {
  test('WMV / ASF 按扩展名认：原地址、带查询串的、经本机代理包过的都算；别的格式不算', () {
    expect(MediaProxy.isAsf('http://nas.example/films/a.wmv'), isTrue);
    expect(MediaProxy.isAsf('http://nas.example/films/a.ASF?t=1'), isTrue);
    expect(MediaProxy.isAsf('http://127.0.0.1:4000/secret/aHR0cA==/v.wmv'), isTrue);
    expect(MediaProxy.isAsf('http://nas.example/films/a.wmv.mp4'), isFalse);
    expect(MediaProxy.isAsf('http://nas.example/films/a.mkv'), isFalse);
  });

  const size = 3 * 1024 * 1024 + 123;
  final data = Uint8List.fromList(List.generate(size, (i) => (i * 31 + i ~/ 977) % 251));

  // —— 拼 MKV 用的小工具 ——
  List<int> u(int v, int n) => [for (var k = n - 1; k >= 0; k--) (v >> (8 * k)) & 255];
  List<int> el(List<int> id, List<int> body) => [...id, 0x10, ...u(body.length, 3), ...body]; // 长度写成 4 字节的

  /// 目录（Cues）：每条是（毫秒, 轨, 离 Segment 起点多远）
  List<int> cuesEl(List<(int, int, int)> cues) => el([0x1c, 0x53, 0xbb, 0x6b], [
        for (final (ms, track, off) in cues) ...el([0xbb], [...el([0xb3], u(ms, 6)), ...el([0xb7], [...el([0xf7], [track]), ...el([0xf1], u(off, 6))])]),
      ]);

  /// 拼一个 MKV 的开头：文件头、Info（时间单位 1 毫秒）、两条轨（1 画面、2 声音）、目录，后面跟一个 Cluster 的头
  /// （它的时间 = start 毫秒，就是这个文件的起点）。返回 (字节, Segment 内容的起点)。cuesFirst = false：Cluster 排在目录前面；
  /// cuesAt（文件里的绝对位置）：目录不在开头，开头只有一条指向它的 SeekHead（一般的 MKV 都是这样，目录在文件末尾）
  (Uint8List, int) mkvHead(List<(int, int, int)> cues, {bool cuesFirst = true, int? cuesAt, int start = 0}) {
    final ebml = el([0x1a, 0x45, 0xdf, 0xa3], el([0x42, 0x82], 'matroska'.codeUnits));
    final info = el([0x15, 0x49, 0xa9, 0x66], el([0x2a, 0xd7, 0xb1], u(1000000, 3)));
    final tracks = el([0x16, 0x54, 0xae, 0x6b], [
      ...el([0xae], [...el([0xd7], [1]), ...el([0x83], [1])]),
      ...el([0xae], [...el([0xd7], [2]), ...el([0x83], [2])]),
    ]);
    final cluster = el([0x1f, 0x43, 0xb6, 0x75], [0xe7, 0x82, (start >> 8) & 255, start & 255]);
    final head = [...ebml, 0x18, 0x53, 0x80, 0x67, 0x01, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff];
    final seek = cuesAt == null ? <int>[] : el([0x11, 0x4d, 0x9b, 0x74], el([0x4d, 0xbb], [...el([0x53, 0xab], [0x1c, 0x53, 0xbb, 0x6b]), ...el([0x53, 0xac], u(cuesAt - head.length, 6))]));
    final c = cuesEl(cues);
    return (Uint8List.fromList([...head, ...seek, ...info, ...tracks, ...(cuesAt != null ? cluster : (cuesFirst ? [...c, ...cluster] : [...cluster, ...c]))]), head.length);
  }

  test('MKV 目录在开头：算得出播放器跳到某一秒会从哪读（和播放器内核选的是同一条）', () {
    final (h, seg) = mkvHead([(0, 1, 4000), (2000, 1, 500000), (2100, 2, 510000), (4000, 1, 900000), (6000, 1, 1300000)]);
    expect(MediaProxy.cueOffset(h, 4.5), seg + 900000); // 那一秒之前最近的一条
    expect(MediaProxy.cueOffset(h, 4.0), seg + 900000);
    expect(MediaProxy.cueOffset(h, 3.996), seg + 900000, reason: '差不到 5 毫秒的算到了（内核自己加的容差）');
    expect(MediaProxy.cueOffset(h, 3.99), seg + 500000);
    expect(MediaProxy.cueOffset(h, 2.5), seg + 500000, reason: '声音那一轨的目录不看');
    expect(MediaProxy.cueOffset(h, 0.5), seg + 4000);
    expect(MediaProxy.cueOffset(h, 100), seg + 1300000, reason: '比最后一条还晚：取最后一条');
    // 目录还没下全：后面可能还有更合适的，先不下结论；要找的那一条已经定了（后面一条比它晚）就可以
    final cut = Uint8List.sublistView(h, 0, h.length - 40);
    expect(MediaProxy.cueOffset(cut, 100), isNull);
    expect(MediaProxy.cueOffset(cut, 2.5), seg + 500000);
    expect(MediaProxy.mkvLayout(cut), isNull, reason: '片头还在下：等看到第一个 Cluster（文件的起点）再下结论');
    // 不是 MKV / 目录不在开头：算不出来
    expect(MediaProxy.cueOffset(Uint8List.fromList(List.filled(4096, 7)), 10), isNull);
    expect(MediaProxy.cueOffset(mkvHead([(0, 1, 4000), (2000, 1, 500000)], cuesFirst: false).$1, 1), isNull);
    // 时间单位不是 1 毫秒的（这里改成 1 微秒：目录里的 4000 就是 4 毫秒）
    final us = Uint8List.fromList(h);
    final at = () {
      for (var k = 0; k + 3 < us.length; k++) {
        if (us[k] == 0x2a && us[k + 1] == 0xd7 && us[k + 2] == 0xb1) return k + 7;
      }
      return -1;
    }();
    us.setRange(at, at + 3, [0x00, 0x03, 0xe8]);
    expect(MediaProxy.cueOffset(us, 0), seg + 900000, reason: '目标 0 秒 + 5 毫秒容差：4 毫秒那一条');
    // 文件不是从 0 开始的（第一个 Cluster 在 5 秒）：播放器的第 0 秒 = 文件里的第 5 秒
    final (h2, seg2) = mkvHead([(5000, 1, 4000), (7000, 1, 500000), (9000, 1, 900000)], start: 5000);
    expect(MediaProxy.mkvLayout(h2)!.start, 5000 * 1000000);
    expect(MediaProxy.cueOffset(h2, 1.0), seg2 + 4000);
    expect(MediaProxy.cueOffset(h2, 2.5), seg2 + 500000);
    expect(MediaProxy.cueOffset(h2, 4.0), seg2 + 900000);
    // 同一时间有两条：取头一条
    final (h3, seg3) = mkvHead([(0, 1, 4000), (2000, 1, 500000), (2000, 1, 600000), (4000, 1, 900000)]);
    expect(MediaProxy.cueOffset(h3, 3), seg3 + 500000);
    // 目录在文件末尾的：布局里记着它在哪
    final (h4, seg4) = mkvHead(const [], cuesAt: 15500000, start: 40);
    final l4 = MediaProxy.mkvLayout(h4)!;
    expect((l4.cues, l4.later, l4.start, l4.video, l4.seg), (null, 15500000 - seg4, 40 * 1000000, 1, seg4));
  });
  late HttpServer up;
  final ranges = <String>[];
  late String url;

  setUpAll(() async {
    up = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    up.listen((q) async {
      final res = q.response;
      if (q.uri.path == '/health') return res.close();
      final r = q.headers.value('range');
      ranges.add(r ?? '-');
      final m = RegExp(r'bytes=(\d+)-(\d*)').firstMatch(r ?? '');
      final a = m == null ? 0 : int.parse(m.group(1)!), b = m == null || m.group(2)!.isEmpty ? size - 1 : int.parse(m.group(2)!).clamp(0, size - 1);
      res.statusCode = m == null ? 200 : 206;
      res.headers
        ..contentType = ContentType('video', 'x-matroska')
        ..contentLength = b - a + 1;
      if (m != null) res.headers.set('content-range', 'bytes $a-$b/$size');
      res.add(Uint8List.sublistView(data, a, b + 1));
      await res.close();
    });
    url = 'http://127.0.0.1:${up.port}/media/vfile/1/1.mp4';
    await MediaProxy.i.start();
  });
  tearDownAll(() => up.close(force: true));
  // 这一层的测试测的是老办法（一条连接一路取到底）：把分块取关掉；按普通服务器算（片头分 4 路取）
  setUp(() {
    MediaProxy.pull = false;
    MediaProxy.i.mux = (_) => false;
  });
  tearDown(() {
    MediaProxy.pull = true;
    MediaProxy.i.mux = (u) => u.host == '127.0.0.1';
  });

  Future<(int, Uint8List, HttpHeaders)> get(String u, [String? range]) async {
    final c = HttpClient();
    final q = await c.getUrl(Uri.parse(u));
    if (range != null) q.headers.set('range', range);
    final r = await q.close();
    final b = BytesBuilder();
    await r.forEach(b.add);
    c.close();
    return (r.statusCode, b.toBytes(), r.headers);
  }

  test('HLS 和代理没开时不改地址', () {
    expect(MediaProxy.i.wrap('http://x/a/index.m3u8'), 'http://x/a/index.m3u8');
    expect(MediaProxy.i.wrap(url), startsWith('http://127.0.0.1:'));
    expect(MediaProxy.i.wrap(url), endsWith('/v.mp4'));
  });

  test('没提前取：原样转给服务端', () async {
    ranges.clear();
    final (code, body, hdr) = await get(MediaProxy.i.wrap(url), 'bytes=1000-');
    expect(code, 206);
    expect(hdr.value('content-range'), 'bytes 1000-${size - 1}/$size');
    expect(body, Uint8List.sublistView(data, 1000));
    expect(ranges, ['bytes=1000-']);
    final (c2, b2, _) = await get(MediaProxy.i.wrap(url), 'bytes=5-99');
    expect(c2, 206);
    expect(b2, Uint8List.sublistView(data, 5, 100));
  });

  test('提前取过片头：开头从本机给，后面接着从服务端取，字节一个不差', () async {
    ranges.clear();
    final u2 = '$url?b';
    MediaProxy.i.prefetch(u2);
    MediaProxy.i.prefetch(u2);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    // 片头分 4 路同时取（同时发的，谁先到服务端不一定）
    expect(ranges, unorderedEquals(['bytes=0-131071', 'bytes=131072-262143', 'bytes=262144-524287', 'bytes=524288-1048575']));
    final (code, body, hdr) = await get(MediaProxy.i.wrap(u2), 'bytes=0-');
    expect(code, 206);
    expect(hdr.contentLength, size);
    expect(hdr.value('content-range'), 'bytes 0-${size - 1}/$size');
    expect(body, data);
    expect(ranges.length, 5);
    expect(ranges.sublist(0, 4), unorderedEquals(['bytes=0-131071', 'bytes=131072-262143', 'bytes=262144-524287', 'bytes=524288-1048575']));
    expect(ranges.last, 'bytes=${MediaProxy.headBytes}-');
    // 下过的留着：从片头中间开始、不带 Range、跳到后面，都不用再问服务端
    ranges.clear();
    expect((await get(MediaProxy.i.wrap(u2), 'bytes=500000-')).$2, Uint8List.sublistView(data, 500000));
    final (c3, b3, _) = await get(MediaProxy.i.wrap(u2));
    expect(c3, 200);
    expect(b3, data);
    expect((await get(MediaProxy.i.wrap(u2), 'bytes=2000000-')).$2, Uint8List.sublistView(data, 2000000));
    expect(ranges, isEmpty);
  });

  test('播放器读了开头、跳到末尾、又回到开头（TS / MPG 打开时就这样）：开头不重下', () async {
    final u4 = '$url?d';
    ranges.clear();
    // 读 200KB 就断开
    final c = HttpClient();
    final r = await (await c.getUrl(Uri.parse(MediaProxy.i.wrap(u4)))).close();
    var got = 0;
    await for (final b in r) {
      got += b.length;
      if (got >= 200000) break;
    }
    c.close(force: true);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect((await get(MediaProxy.i.wrap(u4), 'bytes=${size - 1000}-')).$2, Uint8List.sublistView(data, size - 1000));
    final n = ranges.length;
    expect((await get(MediaProxy.i.wrap(u4), 'bytes=0-')).$2, data);
    // 回到开头：已经有的那一截从本机给，只向服务端要没有的部分
    expect(ranges.length, lessThanOrEqualTo(n + 1));
    expect(ranges.where((x) => x.startsWith('bytes=0-')).length, 1);
  });

  test('认格式：播放器接下来会去读哪一段', () {
    const total = 500000000;
    Uint8List buf(void Function(Uint8List) f) {
      final b = Uint8List(70000);
      f(b);
      return b;
    }

    void put(Uint8List b, int p, String s) => b.setRange(p, p + s.length, s.codeUnits);
    void be32(Uint8List b, int p, int v) => b.buffer.asByteData().setUint32(p, v);
    // TS：末尾一段（算时长）
    expect(MediaProxy.tailStart(buf((b) { for (var i = 0; i < b.length; i += 188) { b[i] = 0x47; } }), total), total - MediaProxy.tailBytes);
    // MPG
    expect(MediaProxy.tailStart(buf((b) => be32(b, 0, 0x1ba)), total), total - MediaProxy.tailBytes);
    // AVI：movi 后面的索引
    expect(MediaProxy.tailStart(buf((b) { put(b, 0, 'RIFF'); put(b, 8, 'AVI '); put(b, 12, 'LIST'); b.buffer.asByteData().setUint32(16, 100, Endian.little); put(b, 20, 'hdrl'); put(b, 120, 'LIST'); b.buffer.asByteData().setUint32(124, 400000000, Endian.little); put(b, 128, 'movi'); }), total), 128 + 400000000);
    // MP4：索引在影片数据后面 → 去取；索引在前面 → 不用
    expect(MediaProxy.tailStart(buf((b) { be32(b, 0, 32); put(b, 4, 'ftyp'); be32(b, 32, 8); put(b, 36, 'free'); be32(b, 40, 499000000); put(b, 44, 'mdat'); }), total), 40 + 499000000);
    expect(MediaProxy.tailStart(buf((b) { be32(b, 0, 32); put(b, 4, 'ftyp'); be32(b, 32, 60000); put(b, 36, 'moov'); }), total), isNull);
    // MKV：SeekHead 里指向 Cues 的位置
    expect(MediaProxy.tailStart(buf((b) {
      b.setAll(0, [0x1a, 0x45, 0xdf, 0xa3, 0x84, 0x42, 0x82, 0x81, 0x00, 0x18, 0x53, 0x80, 0x67, 0x01, 0, 0, 0, 0x1d, 0xcd, 0x65, 0x00,
        0x11, 0x4d, 0x9b, 0x74, 0x8d, 0x4d, 0xbb, 0x8b, 0x53, 0xab, 0x84, 0x1c, 0x53, 0xbb, 0x6b, 0x53, 0xac, 0x83, 0x12, 0x34, 0x56]);
    }), total), 21 + 0x123456);
    expect(MediaProxy.tailStart(Uint8List(70000), total), isNull);
  });

  test('索引在末尾的 MP4：一看到开头就并行去取末尾，播放器来要时已经在本机', () async {
    // 假服务端的内容不是 MP4；这里另起一个：ftyp + mdat + 「moov」
    const n = 6 * 1024 * 1024;
    final f = Uint8List(n);
    for (var i = 0; i < n; i++) {
      f[i] = (i * 7) % 253;
    }
    final bd = f.buffer.asByteData();
    bd.setUint32(0, 32);
    f.setRange(4, 8, 'ftyp'.codeUnits);
    bd.setUint32(32, n - 32 - 300000);
    f.setRange(36, 40, 'mdat'.codeUnits);
    final got = <String>[];
    final srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    srv.listen((q) async {
      final res = q.response;
      if (q.uri.path == '/health') return res.close();
      final m = RegExp(r'bytes=(\d+)-(\d*)').firstMatch(q.headers.value('range') ?? '')!;
      got.add(m.group(0)!);
      final a = int.parse(m.group(1)!), b = m.group(2)!.isEmpty ? n - 1 : int.parse(m.group(2)!);
      res.statusCode = 206;
      res.headers
        ..contentLength = b - a + 1
        ..set('content-range', 'bytes $a-$b/$n');
      // 慢慢给，像外网
      for (var p = a; p <= b; p += 65536) {
        res.add(Uint8List.sublistView(f, p, (p + 65536).clamp(0, b + 1)));
        await res.flush().catchError((_) {});
        await Future<void>.delayed(const Duration(milliseconds: 2));
      }
      await res.close().catchError((_) {});
    });
    final u = 'http://127.0.0.1:${srv.port}/a.mp4';
    final c = HttpClient();
    final r = await (await c.getUrl(Uri.parse(MediaProxy.i.wrap(u)))).close();
    var read = 0;
    await for (final b in r) {
      read += b.length;
      if (read >= 100000) break;
    }
    c.close(force: true);
    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect(got.where((x) => x.startsWith('bytes=${n - 300000}-')).length, 1); // 分 4 路取
    expect(got.where((x) => x.endsWith('-${n - 1}')).length, 1);
    final before = got.length;
    expect((await get(MediaProxy.i.wrap(u), 'bytes=${n - 300000}-')).$2, Uint8List.sublistView(f, n - 300000));
    expect(got.length, before);
    // 然后播放器回到开头接着读：手里有的先给，后面的向服务端要，一个字节不差
    expect((await get(MediaProxy.i.wrap(u), 'bytes=48-')).$2, Uint8List.sublistView(f, 48));
    await srv.close(force: true);
  });

  test('播放器中途断开（跳转）：代理马上放掉和服务端的那条连接，不让它在后台继续占带宽', () async {
    var sent = 0, closed = false;
    final srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    srv.listen((q) async {
      final res = q.response;
      if (q.uri.path == '/health') return res.close();
      const n = 200 * 1024 * 1024;
      res.statusCode = 206;
      res.headers
        ..contentLength = n
        ..set('content-range', 'bytes 0-${n - 1}/$n');
      final chunk = Uint8List(65536);
      try {
        while (sent < n) {
          res.add(chunk);
          await res.flush();
          sent += chunk.length;
        }
      } catch (_) {}
      closed = true;
    });
    final c = HttpClient();
    final r = await (await c.getUrl(Uri.parse(MediaProxy.i.wrap('http://127.0.0.1:${srv.port}/big.bin')))).close();
    var read = 0;
    await for (final b in r) {
      read += b.length;
      if (read >= 300000) break;
    }
    c.close(force: true);
    await Future<void>.delayed(const Duration(milliseconds: 500));
    final at = sent;
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect(closed, isTrue);
    expect(sent, at);
    await srv.close(force: true);
  });

  test('片头还在路上就来要：等它到了再给，不乱', () async {
    final u3 = '$url?c';
    MediaProxy.i.prefetch(u3);
    expect((await get(MediaProxy.i.wrap(u3), 'bytes=0-')).$2, data);
  });

  // ── 抢着取：很多条连接同时取，小块起步、逐块翻倍。上面那些测试里服务端在本机地址上，默认照老办法走；这一组把它打开 ──
  group('分块取', () {
    late HttpServer srv;
    late String base;
    final got = <String>[];
    var delayMs = 0, live = 0, peak = 0, dropAt = -1, stallAt = -1, ignoreRange = false, failNext = 0;
    var healthMs = 0; // 探活请求多久回（= 假装的「一个来回」）
    var refuseBlocks = false; // 有头有尾的请求一律回 503（服务器嫌请求多）
    // 大文件（16MB）：地址里带 /big/ 的给它。离落点 4MB 以外的数据是「用完就扔」的，3MB 的小文件测不到
    const bigSize = 16 * 1024 * 1024 + 77;
    final big = Uint8List(bigSize);
    for (var k = 0; k < bigSize; k++) {
      big[k] = (k * 17 + k ~/ 1009) % 253;
    }
    // 索引排在影片数据后面的 MP4（地址里带 /mp4/ 的给它）：开头是 ftyp 盒子，接着的 mdat 盒子一直到 tailFrom，之后算「末尾的索引」
    const tailFrom = 14 * 1024 * 1024;
    final mp4 = Uint8List.fromList(big);
    mp4.setRange(0, 8, [0, 0, 0, 24, ...'ftyp'.codeUnits]);
    mp4.setRange(24, 32, [((tailFrom - 24) >> 24) & 255, ((tailFrom - 24) >> 16) & 255, ((tailFrom - 24) >> 8) & 255, (tailFrom - 24) & 255, ...'mdat'.codeUnits]);
    // 目录在开头的 MKV（地址里带 /mkv/ 的给它）：第 0 / 30 / 60 / 90 秒各一条目录，指向文件里 4096 / 5MB / 9MB / 13MB 的位置
    const cueAt60 = 9000000;
    final mkv = Uint8List.fromList(big);
    {
      final (probe, seg) = mkvHead([(0, 1, 0)]);
      assert(probe.length < 4096);
      final (h, _) = mkvHead([(0, 1, 4096 - seg), (30000, 1, 5000000 - seg), (60000, 1, cueAt60 - seg), (90000, 1, 13000000 - seg)]);
      mkv.setRange(0, h.length, h);
    }
    // 一般的 MKV（地址里带 /mkve/ 的给它）：目录在文件末尾（15.5MB 处），开头只有指向它的 SeekHead
    const cuesAtEnd = 15500000;
    final mkve = Uint8List.fromList(big);
    {
      final (h, seg) = mkvHead(const [], cuesAt: cuesAtEnd);
      mkve.setRange(0, h.length, h);
      final c = cuesEl([(0, 1, 4096 - seg), (30000, 1, 5000000 - seg), (60000, 1, cueAt60 - seg), (90000, 1, 13000000 - seg)]);
      mkve.setRange(cuesAtEnd, cuesAtEnd + c.length, c);
    }
    // 没有索引的格式（地址里带 /ps/ 的给它）：开头是 MPEG-PS 的 pack 头，播放内核跳转时只能在文件里一处处试探着读时间戳
    final ps = Uint8List.fromList(big);
    ps.setRange(0, 4, [0, 0, 1, 0xBA]);
    // TS（地址里带 /tsf/ 的给它）：每 188 字节一个 0x47
    final tsf = Uint8List.fromList(big);
    for (final k in [0, 188, 376]) {
      tsf[k] = 0x47;
    }
    // 每个请求到的时刻（毫秒）和路径，和 got 一一对应
    final clock = Stopwatch()..start();
    final at = <int>[], paths = <String>[];
    // rate > 0：所有请求合起来限速，每 10ms 放 rate 字节，一小片一小片地给（像一条窄路）；out / most = 已经要了还没给出去的字节、它的最大值。
    // 等着的响应排队轮流给（queue）：真的窄路是先进先出的，后发的响应不会越过先发的——谁醒得早谁抢的话，
    // 某一块的响应头会被饿上一百多毫秒，那不是路上会有的事
    var rate = 0, tokens = 0, out = 0, most = 0;
    var rateOpen = false; // 限速连「从这里一直到底」的请求也算上（默认只限有头有尾的那种）
    final queue = <Completer<void>>[];
    Timer? tick;
    final stalled = <Socket>[];
    Future<void> Function(int a)? before;
    var swapped = false; // 地址里带 /swap/ 的那个文件被换过了（内容、大小都变了）
    var missing = false; // 文件没了：一律回 404
    setUp(() async {
      swapped = false;
      missing = false;
      // 失败时把代理「掐掉重取」的记录一起打出来（卡住 / 丢了 / 没回音）：这几条规则误伤的话，多半就是某项失败的原因
      MediaProxy.trace = (l) {
        if (l.startsWith('stall ') || l.startsWith('lost ') || l.startsWith('dead ')) printOnFailure('${clock.elapsedMilliseconds} $l');
      };
      rate = 0;
      rateOpen = false;
      tokens = 0;
      out = 0;
      most = 0;
      queue.clear();
      // MPG 跳转里「读一下就走」的请求（见 MediaProxy._grope）：真播放器 0.4～7ms 就走；这里的假播放器和代理、假服务器挤在一个线程上，
      // 进程刚起来那一阵整个线程会停几十毫秒（实测头一条用例里停过 57ms）——放宽，测的是规则不是这个数
      MediaProxy.gropeLinger = 150;
      tick = Timer.periodic(const Duration(milliseconds: 10), (_) {
        if (rate <= 0) return;
        tokens = (tokens + rate).clamp(0, 2 * rate);
        for (var left = tokens; left > 0 && queue.isNotEmpty; left -= 8192) {
          queue.removeAt(0).complete();
        }
      });
      MediaProxy.pull = true;
      MediaProxy.i.mux = (_) => false;
      got.clear();
      at.clear();
      paths.clear();
      delayMs = 0;
      live = 0;
      peak = 0;
      dropAt = -1;
      stallAt = -1;
      ignoreRange = false;
      failNext = 0;
      healthMs = 0;
      refuseBlocks = false;
      before = null;
      srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      srv.listen((q) async {
        final res = q.response;
        if (q.uri.path == '/health') {
          if (healthMs > 0) await Future<void>.delayed(Duration(milliseconds: healthMs));
          return res.close();
        }
        final r = q.headers.value('range');
        got.add(r ?? '-');
        at.add(clock.elapsedMilliseconds);
        paths.add(q.uri.path);
        final path = q.uri.path;
        final file = path.contains('/swap/')
            ? (swapped ? big : data)
            : path.contains('/ps/')
                ? ps
                : path.contains('/tsf/')
                    ? tsf
                    : path.contains('/big/') ? big : (path.contains('/mp4/') ? mp4 : (path.contains('/mkv/') ? mkv : (path.contains('/mkve/') ? mkve : data)));
        final n = file.length;
        if (refuseBlocks && RegExp(r'-\d+$').hasMatch(r ?? '')) {
          if (delayMs > 0) await Future<void>.delayed(Duration(milliseconds: delayMs));
          res.statusCode = 503;
          return res.close();
        }
        if (failNext > 0) {
          failNext--;
          res.statusCode = 503;
          return res.close();
        }
        if (missing) {
          res.statusCode = 404;
          return res.close();
        }
        final m = ignoreRange ? null : RegExp(r'bytes=(\d+)-(\d*)').firstMatch(r ?? '');
        final a = m == null ? 0 : int.parse(m.group(1)!);
        if (a >= n) {
          res.statusCode = 416;
          res.headers.set('content-range', 'bytes */$n');
          return res.close();
        }
        final b = m == null || m.group(2)!.isEmpty ? n - 1 : int.parse(m.group(2)!).clamp(0, n - 1);
        res.statusCode = m == null ? 200 : 206;
        res.headers
          ..contentType = ContentType('video', 'x-matroska')
          ..contentLength = b - a + 1;
        if (m != null) res.headers.set('content-range', 'bytes $a-$b/$n');
        live++;
        if (live > peak) peak = live;
        try {
          if (before != null) await before!(a);
          if (delayMs > 0) await Future<void>.delayed(Duration(milliseconds: delayMs));
          if (a == dropAt) {
            // 给一半就断
            dropAt = -1;
            final sock = await res.detachSocket();
            sock.add(Uint8List.sublistView(file, a, a + (b - a + 1) ~/ 2));
            await sock.flush();
            sock.destroy();
            return;
          }
          if (a == stallAt) {
            // 给一半就再也不动了（连接还开着）
            stallAt = -1;
            final sock = await res.detachSocket();
            sock.add(Uint8List.sublistView(file, a, a + (b - a + 1) ~/ 2));
            await sock.flush();
            stalled.add(sock);
            return;
          }
          if (rate > 0 && m != null && (rateOpen || m.group(2)!.isNotEmpty)) {
            out += b - a + 1;
            if (out > most) most = out;
            for (var o = a; o <= b;) {
              if (tokens <= 0) {
                final turn = Completer<void>();
                queue.add(turn);
                await turn.future;
                continue;
              }
              var t = b + 1 - o;
              if (t > tokens) t = tokens;
              if (t > 8192) t = 8192;
              tokens -= t;
              res.add(Uint8List.sublistView(file, o, o + t));
              await res.flush();
              o += t;
              out -= t;
            }
            await res.close();
            return;
          }
          res.add(Uint8List.sublistView(file, a, b + 1));
          await res.close();
        } catch (_) {
        } finally {
          live--;
        }
      });
      base = 'http://127.0.0.1:${srv.port}/media/vfile/1';
    });
    tearDown(() async {
      tick?.cancel();
      MediaProxy.trace = null;
      MediaProxy.gropeLinger = 15;
      RangePool.staleMs = 60000;
      MediaProxy.silentMs = 20000;
      for (final x in stalled) {
        x.destroy();
      }
      stalled.clear();
      await srv.close(force: true);
    });

    /// 有头有尾的那些请求（一块一块的）
    List<(int, int)> blocks(Iterable<String> rs) =>
        rs.map((x) => RegExp(r'bytes=(\d+)-(\d+)$').firstMatch(x)).whereType<RegExpMatch>().map((m) => (int.parse(m.group(1)!), int.parse(m.group(2)!) + 1)).toList()..sort((x, y) => x.$1.compareTo(y.$1));

    /// 这些请求合起来把 [from, to) 不重不漏地盖住
    void covers(Iterable<String> rs, int from, int to) {
      final l = blocks(rs);
      var at = from;
      for (final (a, b) in l) {
        expect(a, at, reason: '在 $at 处应该接上，实际请求 $l');
        at = b;
      }
      expect(at, to);
    }

    // delayMs = 20：这台假服务器每个请求要 20ms 才回，算「离得远」的——分块取会跟着播放器一直取下去

    test('跳转（离得远的服务器）：从落点起一块一块取，跟着播放器一直取到文件末尾，没有哪一条连接一路取到底；字节一个不差', () async {
      delayMs = 20;
      final u = '$base/a.mkv';
      final (code, body, hdr) = await get(MediaProxy.i.wrap(u), 'bytes=1500000-');
      expect(code, 206);
      expect(hdr.value('content-range'), 'bytes 1500000-${size - 1}/$size');
      expect(body, Uint8List.sublistView(data, 1500000));
      expect(got.where((x) => x.endsWith('-')), isEmpty);
      covers(got, 1500000, size);
      // 头一批是小块，一条连接一块，同时发出去
      final first = got.take(MediaProxy.burstConns).map((x) => RegExp(r'(\d+)-(\d+)').firstMatch(x)!).map((m) => int.parse(m.group(2)!) - int.parse(m.group(1)!) + 1);
      expect(first, everyElement(MediaProxy.burstFirst));
      expect(peak, greaterThanOrEqualTo(MediaProxy.burstConns));
      // 取过的留着：再读这一段不用问服务端
      got.clear();
      expect((await get(MediaProxy.i.wrap(u), 'bytes=1600000-')).$2, Uint8List.sublistView(data, 1600000));
      expect(got, isEmpty);
    });

    test('跳转（离得近的服务器）：只有落点起的 1MB 分块取，后面一条连接一路取到底', () async {
      final u = '$base/a2.mkv';
      expect((await get(MediaProxy.i.wrap(u), 'bytes=1500000-')).$2, Uint8List.sublistView(data, 1500000));
      covers(got.where((x) => !x.endsWith('-')), 1500000, 1500000 + MediaProxy.headBytes);
      expect(got.where((x) => x.endsWith('-')), ['bytes=${1500000 + MediaProxy.headBytes}-']);
      // 这之后知道它离得近了：再跳转就全走老办法
      got.clear();
      expect((await get(MediaProxy.i.wrap('$base/a3.mkv'), 'bytes=700000-')).$2, Uint8List.sublistView(data, 700000));
      expect(got, ['bytes=700000-']);
    });

    test('打开：片头也是分块取；提前取过的话播放器来要时已经在本机，后面的从片头末尾接着分块取', () async {
      delayMs = 20;
      final u = '$base/b.mkv';
      MediaProxy.i.prefetch(u);
      MediaProxy.i.prefetch(u);
      await Future<void>.delayed(const Duration(milliseconds: 500));
      covers(got, 0, MediaProxy.headBytes);
      got.clear();
      final (code, body, _) = await get(MediaProxy.i.wrap(u), 'bytes=0-');
      expect(code, 206);
      expect(body, data);
      covers(got, MediaProxy.headBytes, size);
    });

    test('落点离文件末尾不到 1MB：取到末尾为止，不多要', () async {
      delayMs = 20;
      final u = '$base/c.mkv';
      final from = size - 300000;
      expect((await get(MediaProxy.i.wrap(u), 'bytes=$from-')).$2, Uint8List.sublistView(data, from));
      covers(got.where((x) => !x.endsWith('-') && int.parse(RegExp(r'bytes=(\d+)').firstMatch(x)!.group(1)!) < size), from, size);
      expect(got.where((x) => x.endsWith('-')), isEmpty);
    });

    test('有一条连接取到一半断了：没取完的那一截由别的连接补上，播放器拿到的还是一个字节不差', () async {
      delayMs = 20;
      dropAt = 2000000 + MediaProxy.burstFirst * 2; // 第三块
      final u = '$base/d.mkv';
      expect((await get(MediaProxy.i.wrap(u), 'bytes=2000000-')).$2, Uint8List.sublistView(data, 2000000));
    });

    test('有一条连接卡住不动了（没断，就是不来数据）：别的路都到了它还没动静，就换一条连接补上', () async {
      delayMs = 20;
      stallAt = 800000 + MediaProxy.burstFirst;
      final u = '$base/d2.mkv';
      final t = Stopwatch()..start();
      expect((await get(MediaProxy.i.wrap(u), 'bytes=800000-')).$2, Uint8List.sublistView(data, 800000));
      expect(t.elapsedMilliseconds, lessThan(3000));
    });

    test('服务器偶尔回个错（忙）：那一块重取，播放器不受影响', () async {
      delayMs = 20;
      final u = '$base/d3.mkv';
      before = (a) async {
        if (a == 900000 + 3 * MediaProxy.burstFirst && failNext == 0 && !got.contains('x')) {
          got.add('x');
          failNext = 2;
        }
      };
      expect((await get(MediaProxy.i.wrap(u), 'bytes=900000-')).$2, Uint8List.sublistView(data, 900000));
    });

    test('服务器不按范围给（要一段却给了整个文件）：这一轮作废，照老办法取，以后也不再这样取', () async {
      ignoreRange = true;
      final u = '$base/e.mkv';
      final (code, body, _) = await get(MediaProxy.i.wrap(u), 'bytes=0-');
      expect(code, 200);
      expect(body, data);
      ignoreRange = false;
      got.clear();
      expect((await get(MediaProxy.i.wrap('$base/f.mkv'), 'bytes=1000000-')).$2, Uint8List.sublistView(data, 1000000));
      expect(got, ['bytes=1000000-']);
    });

    test('播放器跳走了：不再发新的块', () async {
      delayMs = 20;
      // 头一批 8 块照常给，之后的先压着不回：这时候播放器走了
      final gate = Completer<void>();
      before = (a) => a >= 1200000 + MediaProxy.burstConns * MediaProxy.burstFirst ? gate.future : Future.value();
      final u = '$base/g.mkv';
      final c = HttpClient();
      final q = await c.getUrl(Uri.parse(MediaProxy.i.wrap(u)));
      q.headers.set('range', 'bytes=1200000-');
      final r = await q.close();
      var read = 0;
      await for (final b in r) {
        read += b.length;
        if (read >= 50000) break;
      }
      c.close(force: true);
      await Future<void>.delayed(const Duration(milliseconds: 150));
      final n = got.length;
      // 头一批 8 块，加上它们到手后腾出的空当里又发的（在途上限管着，备用连接也会用上）
      expect(n, lessThanOrEqualTo(3 * MediaProxy.burstConns));
      gate.complete();
      await Future<void>.delayed(const Duration(milliseconds: 250));
      expect(got.length, n, reason: '走了以后不该再发新的块');
    });

    test('往前跳一点（还在正取着的范围里）：新请求接着用这一轮，不另起炉灶；旧请求走了这一轮也不停', () async {
      delayMs = 20;
      rate = 30000; // 整体限速（约 3MB/s），让这一轮取得慢一点，好在半路上跳
      final u = '$base/g2.mkv';
      final c = HttpClient();
      final q = await c.getUrl(Uri.parse(MediaProxy.i.wrap(u)));
      q.headers.set('range', 'bytes=300000-');
      final r = await q.close();
      var read = 0;
      final sub = r.listen((b) => read += b.length);
      while (read < 100000) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      // 新请求先到（播放器是先连新的、再关旧的），落在正取着的范围里
      final f = get(MediaProxy.i.wrap(u), 'bytes=${300000 + 150000}-');
      await Future<void>.delayed(const Duration(milliseconds: 30));
      await sub.cancel();
      c.close(force: true);
      expect((await f).$2, Uint8List.sublistView(data, 450000));
      covers(got, 300000, size);
    });

    test('在途上限：这条路一个来回送不了多少时，不会越要越多把路堵上；也不会饿着', () async {
      delayMs = 20;
      // 假服务端整体限速：每 10ms 放 25KB（所有请求合计，约 2.5MB/s）。不设上限的话，8 条连接每块翻倍，很快就同时压着两 MB
      rate = 25000;
      final u = '$base/h.mkv';
      final c = HttpClient();
      final q = await c.getUrl(Uri.parse(MediaProxy.i.wrap(u)));
      q.headers.set('range', 'bytes=500000-');
      final r = await q.close();
      var read = 0;
      final b = BytesBuilder();
      final t = Stopwatch()..start();
      await for (final x in r) {
        b.add(x);
        read += x.length;
        if (read >= 1800000) break;
      }
      final took = t.elapsedMilliseconds;
      c.close(force: true);
      expect(Uint8List.sublistView(b.toBytes(), 0, 1800000), Uint8List.sublistView(data, 500000, 2300000));
      // 这条路一个来回（20 多毫秒）送 50 多 KB；在途的最多是它的几倍，而不是越滚越大（不设上限会到 2MB）
      expect(most, lessThanOrEqualTo(400 * 1024), reason: '同时在途 $most 字节');
      // 1.8MB 按 2.5MB/s 是 0.72 秒；给足余量（机器忙的时候定时器不准），但不能慢成几分之一
      expect(took, lessThan(2500), reason: '用了 $took ms');
      // 没有碎块：除了头一批（每条连接 12KB 起步）和收尾，一块至少有十几 KB
      final small = blocks(got).where((x) => x.$2 - x.$1 < MediaProxy.burstFirst).length;
      expect(small, lessThanOrEqualTo(2), reason: '${blocks(got).map((x) => x.$2 - x.$1).toList()}');
    });

    test('通道（一条连接上跑很多路）：头一块一口气要完落点起的 1MB，不拆成很多路；后面接着它的尾巴一块块要', () async {
      MediaProxy.i.mux = (_) => true;
      delayMs = 20;
      final u = '$base/m.mkv';
      expect((await get(MediaProxy.i.wrap(u), 'bytes=1000000-')).$2, Uint8List.sublistView(data, 1000000));
      expect(got.first, 'bytes=1000000-${1000000 + MediaProxy.headBytes - 1}');
      expect(got.where((x) => x.endsWith('-')), isEmpty);
      covers(got, 1000000, size);
    });

    test('通道，离得近（局域网里的直连）：照老办法，而且片头不分 4 路', () async {
      MediaProxy.i.mux = (_) => true;
      MediaProxy.i.warm('$base/n.mkv', force: true);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      got.clear();
      expect((await get(MediaProxy.i.wrap('$base/n.mkv'), 'bytes=0-')).$2, data);
      expect(got, ['bytes=0-${MediaProxy.headBytes - 1}', 'bytes=${MediaProxy.headBytes}-']);
    });

    test('服务器每个请求都要准备很久才开始给（盘慢 / 文件在网盘上）：认出来，不会因此只用上这条路的几成', () async {
      healthMs = 20; // 探活 20ms 就回，取数据的请求却要 300ms 才开始给
      delayMs = 300;
      rate = 25000; // 这条路本身 2.5MB/s
      final u = '$base/big/s.mkv';
      MediaProxy.i.warm(u, force: true);
      await Future<void>.delayed(const Duration(milliseconds: 150));
      final c = HttpClient();
      final q = await c.getUrl(Uri.parse(MediaProxy.i.wrap(u)));
      q.headers.set('range', 'bytes=200000-');
      final r = await q.close();
      var read = 0, at1 = -1;
      final t = Stopwatch()..start();
      await for (final x in r) {
        read += x.length;
        if (at1 < 0 && read >= 3000000) at1 = t.elapsedMilliseconds;
        if (read >= 6000000) break;
      }
      final took = t.elapsedMilliseconds - at1;
      c.close(force: true);
      // 这 3MB 按 2.5MB/s 是 1.2 秒。在途上限要是按「20ms 一个来回」定，要的那点数据早送完了、下一批还在服务器那头准备，
      // 路有一大半时间空着：实测要 3 秒以上
      expect(took, lessThan(2000), reason: '3MB 用了 $took ms');
    });

    test('服务器每个请求都要半秒才回：还没轮到来数据的块不会被当成「卡住了」掐掉重取', () async {
      healthMs = 20;
      delayMs = 500;
      rate = 25000;
      final u = '$base/s2.mkv';
      MediaProxy.i.warm(u, force: true);
      await Future<void>.delayed(const Duration(milliseconds: 150));
      final c = HttpClient();
      final q = await c.getUrl(Uri.parse(MediaProxy.i.wrap(u)));
      q.headers.set('range', 'bytes=300000-');
      final r = await q.close();
      final b = BytesBuilder();
      await for (final x in r) {
        b.add(x);
        if (b.length >= 500000) break;
      }
      c.close(force: true);
      expect(Uint8List.sublistView(b.toBytes(), 0, 500000), Uint8List.sublistView(data, 300000, 800000));
      final starts = blocks(got).map((x) => x.$1).toList();
      expect(starts.toSet().length, starts.length, reason: '同一块要了不止一次：$starts');
    });

    test('服务器嫌请求多（一块一块的请求回 503）：这一次改走老办法照样放，之后几分钟不再这样取', () async {
      refuseBlocks = true;
      delayMs = 20;
      final u = '$base/r.mkv';
      expect((await get(MediaProxy.i.wrap(u), 'bytes=700000-')).$2, Uint8List.sublistView(data, 700000));
      expect(got.last, 'bytes=700000-');
      got.clear();
      expect((await get(MediaProxy.i.wrap('$base/r2.mkv'), 'bytes=900000-')).$2, Uint8List.sublistView(data, 900000));
      expect(got, ['bytes=900000-']);
    });

    test('播放器读得慢（缓冲满了以后细水长流）：始终是同一轮跟着它往后取，不另起新的；读过的大段数据不留，再要就重取', () async {
      delayMs = 20;
      final started = <String>[];
      MediaProxy.trace = (w) {
        if (w.startsWith('burst ')) started.add(w);
      };
      addTearDown(() => MediaProxy.trace = null);
      final u = '$base/big/t.mkv';
      final c = HttpClient();
      final q = await c.getUrl(Uri.parse(MediaProxy.i.wrap(u)));
      q.headers.set('range', 'bytes=1000000-');
      final r = await q.close();
      final b = BytesBuilder();
      await for (final x in r) {
        b.add(x);
        await Future<void>.delayed(const Duration(milliseconds: 2)); // 每 2ms 才读一块：比服务端给得慢
      }
      c.close();
      expect(b.length, bigSize - 1000000);
      expect(b.toBytes(), Uint8List.sublistView(big, 1000000));
      expect(started.length, 1, reason: '$started');
      expect(got.where((x) => x.endsWith('-')), isEmpty);
      covers(got, 1000000, bigSize);
      // 落点起 4MB 以内的留着（回头再看用得上）：从 3MB 处再读，手里有的不用问服务端，往后取是从留着的那一段的末尾（5MB 以后）接着的
      got.clear();
      final c2 = HttpClient();
      final q2 = await c2.getUrl(Uri.parse(MediaProxy.i.wrap(u)));
      q2.headers.set('range', 'bytes=3000000-');
      final r2 = await q2.close();
      final b2 = BytesBuilder();
      await for (final x in r2) {
        b2.add(x);
        if (b2.length >= 500000) break;
      }
      c2.close(force: true);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(Uint8List.sublistView(b2.toBytes(), 0, 500000), Uint8List.sublistView(big, 3000000, 3500000));
      expect(blocks(got).first.$1, greaterThanOrEqualTo(1000000 + 4 * 1024 * 1024), reason: '${blocks(got)}');
      // 更后面的读过就扔了：再要就得重取
      got.clear();
      final (_, tail, _) = await get(MediaProxy.i.wrap(u), 'bytes=${bigSize - 2000000}-');
      expect(tail, Uint8List.sublistView(big, bigSize - 2000000));
      expect(blocks(got).first.$1, bigSize - 2000000);
    });

    test('往前跳一小段，落在已经取回来、播放器还没读到的地方：直接用手里的，原来那一轮接着往后取，不另起一轮', () async {
      delayMs = 20;
      rate = 60000; // 6MB/s：让「取在前面」的量有限
      final started = <String>[], log = <String>[];
      final clock = Stopwatch()..start();
      MediaProxy.trace = (w) {
        if (w.startsWith('burst ')) started.add(w);
        if (!w.startsWith('chunk') && !w.startsWith('out ')) log.add('${clock.elapsedMilliseconds} $w');
      };
      addTearDown(() => MediaProxy.trace = null);
      final u = '$base/big/j.mkv';
      // 第一个请求：读 4.5MB 就停下不读了（连接还开着）。代理那头会一直给到系统的缓冲区满，然后停在「比它读到的地方多取一截」
      final lu = Uri.parse(MediaProxy.i.wrap(u));
      final s1 = await Socket.connect('127.0.0.1', lu.port);
      // 收的缓冲区定小：不然本机回环上系统会把缓冲区越开越大，它「不读了」代理那头也能把十几 MB 全塞进去，等于没停
      s1.setRawOption(RawSocketOption.fromInt(RawSocketOption.levelSocket, Platform.isLinux || Platform.isAndroid ? 8 : 0x1002, 32768)); // SO_RCVBUF
      s1.write('GET ${lu.path} HTTP/1.1\r\nHost: 127.0.0.1\r\nRange: bytes=1000000-\r\n\r\n');
      var read1 = 0;
      late StreamSubscription<Uint8List> sub1;
      final paused = Completer<void>();
      sub1 = s1.listen((x) {
        read1 += x.length;
        if (read1 >= 4500000 && !paused.isCompleted) {
          sub1.pause();
          paused.complete();
        }
      });
      await paused.future;
      // 等它停稳：连着 0.4 秒没有新请求
      for (var n = -1; n != got.length;) {
        n = got.length;
        await Future<void>.delayed(const Duration(milliseconds: 400));
      }
      final hi = blocks(got).last.$2, x = hi - 300000, n0 = got.length;
      expect(x, greaterThan(1000000 + 4500000));
      expect(hi, lessThan(bigSize - 2000000), reason: '前提：第一个请求停在半路（没把整个文件取完）');
      // 第二个请求落在已经取好的地方；它的响应到了以后旧的那个才走（播放器就是这个顺序）
      final f = get(MediaProxy.i.wrap(u), 'bytes=$x-');
      await Future<void>.delayed(const Duration(milliseconds: 60));
      await sub1.cancel();
      s1.destroy();
      expect((await f).$2, Uint8List.sublistView(big, x));
      expect(started.length, 1, reason: 'x=$x hi=$hi\n${log.join('\n')}');
      final later = blocks(got.skip(n0));
      expect(later.first.$1, hi, reason: '已经取好的 [$x, $hi) 不该重取：$later');
    });

    // —— 同一台服务器上同时有几轮：谁先 ——

    /// 第 k 个请求是不是「一块」，是的话返回它的 [起, 止)
    (int, int)? blockAt(int k) {
      final m = RegExp(r'bytes=(\d+)-(\d+)$').firstMatch(got[k]);
      return m == null ? null : (int.parse(m.group(1)!), int.parse(m.group(2)!) + 1);
    }

    /// 路径里带 part、落在 [from, to) 里的那些块请求（原样的 range 串）
    List<String> rangesIn(String part, int from, int to) => [
          for (var k = 0; k < got.length; k++)
            if (paths[k].contains(part) && blockAt(k) != null && blockAt(k)!.$1 >= from && blockAt(k)!.$1 < to) got[k],
        ];

    /// 这些块连起来从 from 盖到了哪
    int reach(List<String> rs, int from) {
      var at = from;
      for (final (a, b) in blocks(rs)) {
        if (a > at) break;
        if (b > at) at = b;
      }
      return at;
    }

    test('播放器读个开头就跳去别处：片头剩下的部分让路，那边不取了再接着取——最后取全，没有哪一块取两遍', () async {
      delayMs = 20;
      rate = 30000; // 约 3MB/s 的窄路
      final u = '$base/big/j.mkv';
      final c = HttpClient();
      final q1 = await c.getUrl(Uri.parse(MediaProxy.i.wrap(u)));
      q1.headers.set('range', 'bytes=0-');
      final r1 = await q1.close();
      var read1 = 0;
      final sub1 = r1.listen((b) => read1 += b.length);
      while (read1 < 30000) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      // 跳到 8MB（新请求先到，旧的随后关），在那边一直读
      final q2 = await c.getUrl(Uri.parse(MediaProxy.i.wrap(u)));
      q2.headers.set('range', 'bytes=8000000-');
      final r2 = await q2.close();
      var read2 = 0;
      final sub2 = r2.listen((b) => read2 += b.length);
      await sub1.cancel();
      // 片头手上那几块收完要一会儿
      await Future<void>.delayed(const Duration(milliseconds: 150));
      List<String> head() => rangesIn('/big/', 0, MediaProxy.headBytes);
      final n1 = head().length, was = read2;
      expect(reach(head(), 0), lessThan(MediaProxy.headBytes), reason: '前提：跳走的时候片头还没取完');
      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect(read2 - was, greaterThan(300000), reason: '前提：那边一直在全速读');
      expect(head().length, n1, reason: '那边还在全速取，片头不该再发新的块：${blocks(head())}');
      // 那边不读了：片头接着取完
      await sub2.cancel();
      for (var k = 0; k < 150 && reach(head(), 0) < MediaProxy.headBytes; k++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      c.close(force: true);
      covers(head(), 0, MediaProxy.headBytes);
    });

    test('索引在文件末尾的片子（AVI、没整理过的 MP4）：播放器读个开头就去读末尾，路先紧着末尾；末尾的块发完了片头接着取', () async {
      delayMs = 20;
      rate = 30000;
      final u = '$base/mp4/t.mp4';
      final c = HttpClient();
      final q1 = await c.getUrl(Uri.parse(MediaProxy.i.wrap(u)));
      q1.headers.set('range', 'bytes=0-');
      final r1 = await q1.close();
      var read1 = 0;
      final sub1 = r1.listen((b) => read1 += b.length);
      List<String> tail() => rangesIn('/mp4/', tailFrom, bigSize);
      List<String> head() => rangesIn('/mp4/', 0, MediaProxy.headBytes);
      while (read1 < 16000) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      // 播放器读完开头，去读末尾
      final jump = clock.elapsedMilliseconds;
      final f = get(MediaProxy.i.wrap(u), 'bytes=$tailFrom-');
      await Future<void>.delayed(const Duration(milliseconds: 10));
      await sub1.cancel();
      expect((await f).$2, Uint8List.sublistView(mp4, tailFrom));
      // 末尾最后一块是什么时候发的；从跳过去（留 100ms 让片头手上的块收完）到那时候，片头不该发新的块
      var last = 0;
      final between = <(int, int)>[];
      for (var k = 0; k < got.length; k++) {
        final b = blockAt(k);
        if (b != null && paths[k].contains('/mp4/') && b.$1 >= tailFrom && at[k] > last) last = at[k];
      }
      for (var k = 0; k < got.length; k++) {
        final b = blockAt(k);
        // 末尾最后一块发出去的同时片头就接着发了，两个请求到的先后差不出一两毫秒：留 5ms
        if (b != null && paths[k].contains('/mp4/') && b.$1 < MediaProxy.headBytes && at[k] > jump + 100 && at[k] < last - 5) between.add(b);
      }
      expect(last - jump, greaterThan(250), reason: '前提：末尾要取一阵子');
      expect(between, isEmpty, reason: '末尾还有块没发的时候，片头不该再发新的块');
      // 末尾不重不漏；片头随后也取全了
      covers(tail(), tailFrom, bigSize);
      for (var k = 0; k < 150 && reach(head(), 0) < MediaProxy.headBytes; k++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      c.close(force: true);
      covers(head(), 0, MediaProxy.headBytes);
    });

    test('播放器一直全速读着片头（MKV：末尾的索引头一次跳转才用）：末尾的索引照样取回来，不用等片头那边闲下来', () async {
      delayMs = 20;
      rate = 30000;
      final u = '$base/mp4/k.mp4';
      final c = HttpClient();
      final q1 = await c.getUrl(Uri.parse(MediaProxy.i.wrap(u)));
      q1.headers.set('range', 'bytes=0-');
      final r1 = await q1.close();
      var read1 = 0;
      final sub1 = r1.listen((b) => read1 += b.length);
      List<String> tail() => rangesIn('/mp4/', tailFrom, bigSize);
      // 等到末尾取全，或者播放器自己都快读到末尾了
      while (reach(tail(), tailFrom) < bigSize && read1 < 12 * 1024 * 1024) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      final was = read1;
      await sub1.cancel();
      c.close(force: true);
      expect(reach(tail(), tailFrom), bigSize, reason: '末尾的索引没取回来');
      expect(was, lessThan(9 * 1024 * 1024), reason: '末尾取全的时候播放器已经读了 $was 字节：是等片头闲下来才取的');
      covers(tail(), tailFrom, bigSize);
    });

    test('提前取别的片子的片头：正在放的那一路全速取着的时候不抢，那边不取了再取', () async {
      delayMs = 20;
      rate = 30000;
      final ua = '$base/big/pa.mkv', ub = '$base/big/pb.mkv';
      final c = HttpClient();
      final q1 = await c.getUrl(Uri.parse(MediaProxy.i.wrap(ua)));
      q1.headers.set('range', 'bytes=2000000-');
      final r1 = await q1.close();
      var read1 = 0;
      final sub1 = r1.listen((b) => read1 += b.length);
      while (read1 < 200000) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      MediaProxy.i.prefetch(ub);
      final was = read1;
      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect(read1 - was, greaterThan(150000), reason: '前提：正在放的那一路一直在读（路宽 3MB/s；机器很忙的时候读得慢一些）');
      // 包括正在放的那一路一时要到了上限的时候（某一块晚到，后面的先到了交不出去，取在前面的量顶到头）：
      // 它要的数据还在路上、播放器正等着，提前取的照样不该发块
      expect(rangesIn('pb.mkv', 0, bigSize), isEmpty, reason: '正在放的那一路还在全速取，提前取的不该发块');
      await sub1.cancel();
      List<String> head() => rangesIn('pb.mkv', 0, MediaProxy.headBytes);
      for (var k = 0; k < 150 && reach(head(), 0) < MediaProxy.headBytes; k++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      c.close(force: true);
      covers(head(), 0, MediaProxy.headBytes);
    });

    test('正在放的那一路有一块迟迟不到（后面的先到了，取在前面的量顶到上限）：它等的数据还在路上，提前取的不插进来', () async {
      delayMs = 20;
      rate = 30000;
      final ua = '$base/big/ha.mkv', ub = '$base/big/hb.mkv';
      // 正在放的那个文件 2.6MB 之后的头一块压住不给（重取的也压住），直到放行
      final gate = Completer<void>();
      int? held;
      before = (a) async {
        if (gate.isCompleted) return;
        if (held == null && a >= 2600000) held = a;
        if (a == held) await gate.future;
      };
      addTearDown(() {
        if (!gate.isCompleted) gate.complete();
      });
      final c = HttpClient();
      final q1 = await c.getUrl(Uri.parse(MediaProxy.i.wrap(ua)));
      q1.headers.set('range', 'bytes=2000000-');
      final r1 = await q1.close();
      var read1 = 0;
      final sub1 = r1.listen((b) => read1 += b.length);
      // 正在放的那一路要到的最远处
      int far() => blocks(rangesIn('ha.mkv', 0, bigSize)).fold<int>(0, (m, x) => x.$2 > m ? x.$2 : m);
      // 等到那一块被压住、后面的块要到头为止（最远处 150ms 没再往前）
      var last = -1, still = 0;
      for (var k = 0; k < 400 && still < 15; k++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
        final f = far();
        still = held != null && f == last ? still + 1 : 0;
        last = f;
      }
      expect(held, isNotNull);
      expect(still, 15, reason: '前提：正在放的那一路要到上限、停下来等播放器');
      expect(last - held!, greaterThan(500000), reason: '前提：压住的那一块后面已经要了一大截');
      final stuck = read1;
      MediaProxy.i.prefetch(ub);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(far(), last, reason: '前提：这段时间正在放的那一路没有新的块可要');
      expect(rangesIn('hb.mkv', 0, bigSize), isEmpty, reason: '播放器正等着路上那一块，提前取的不该往路上加数据');
      // 放行：播放器接着读；它不读了，提前取的才取
      gate.complete();
      for (var k = 0; k < 300 && read1 < stuck + 600000; k++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(read1, greaterThanOrEqualTo(stuck + 600000), reason: '放行以后播放器应该接着读下去');
      await sub1.cancel();
      List<String> head() => rangesIn('hb.mkv', 0, MediaProxy.headBytes);
      for (var k = 0; k < 150 && reach(head(), 0) < MediaProxy.headBytes; k++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      c.close(force: true);
      covers(head(), 0, MediaProxy.headBytes);
    });

    test('续播的落点（离得远的服务器）：提前取片头时把上次看到的那一段也取回来，点开后跳过去是现成的', () async {
      delayMs = 20;
      final u = '$base/mkv/r.mkv';
      MediaProxy.i.prefetch(u, at: 61.5);
      List<String> spot() => rangesIn('/mkv/', cueAt60, cueAt60 + MediaProxy.headBytes);
      for (var k = 0; k < 150 && reach(spot(), cueAt60) < cueAt60 + MediaProxy.headBytes; k++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      covers(spot(), cueAt60, cueAt60 + MediaProxy.headBytes);
      await Future<void>.delayed(const Duration(milliseconds: 100)); // 等最后几块到手
      final n = got.length;
      // 播放器打开后跳到第 61.5 秒：从目录里第 60 秒那一条指的位置读
      final c = HttpClient();
      final q = await c.getUrl(Uri.parse(MediaProxy.i.wrap(u)));
      q.headers.set('range', 'bytes=$cueAt60-');
      final r = await q.close();
      final b = BytesBuilder();
      await for (final x in r) {
        b.add(x);
        if (b.length >= 600000) break;
      }
      c.close(force: true);
      expect(Uint8List.sublistView(b.toBytes(), 0, 600000), Uint8List.sublistView(mkv, cueAt60, cueAt60 + 600000));
      expect(blocks(got.skip(n)).where((x) => x.$1 < cueAt60 + MediaProxy.headBytes), isEmpty, reason: '落点那 1MB 已经在手里，不该再取');
      // 再叫一次（手指又按了一下）不重复取
      MediaProxy.i.prefetch(u, at: 61.5);
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(blocks(got.skip(n)).where((x) => x.$1 < cueAt60 + MediaProxy.headBytes), isEmpty);
    });

    test('续播的落点（目录在文件末尾的 MKV）：先把末尾的目录取回来，再照着它取落点那一段', () async {
      delayMs = 20;
      final u = '$base/mkve/e.mkv';
      MediaProxy.i.prefetch(u, at: 61.5);
      List<String> spot() => rangesIn('/mkve/', cueAt60, cueAt60 + MediaProxy.headBytes);
      List<String> tail() => rangesIn('/mkve/', cuesAtEnd, bigSize);
      // 落点那一段不用等末尾全取完：目录（末尾那一段的开头几百字节）一到手就开始取，两路谁先取完不一定
      for (var k = 0; k < 200 && (reach(spot(), cueAt60) < cueAt60 + MediaProxy.headBytes || reach(tail(), cuesAtEnd) < bigSize); k++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      covers(tail(), cuesAtEnd, bigSize);
      covers(spot(), cueAt60, cueAt60 + MediaProxy.headBytes);
    });

    test('续播的落点（局域网里的服务器）：照样提前取，一路取回来', () async {
      final u = '$base/mkv/n.mkv';
      MediaProxy.i.prefetch(u, at: 61.5);
      List<String> spot() => rangesIn('/mkv/', cueAt60, cueAt60 + MediaProxy.headBytes);
      for (var k = 0; k < 150 && reach(spot(), cueAt60) < cueAt60 + MediaProxy.headBytes; k++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      covers(spot(), cueAt60, cueAt60 + MediaProxy.headBytes);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      final n = got.length;
      final (st, body, _) = await get(MediaProxy.i.wrap(u), 'bytes=$cueAt60-${cueAt60 + 299999}');
      expect(st, 206);
      expect(body, Uint8List.sublistView(mkv, cueAt60, cueAt60 + 300000));
      // 上次没看过的（at = 0）、落点就在片头里的：不另取
      got.clear();
      at.clear();
      paths.clear();
      MediaProxy.i.prefetch('$base/mkv/z.mkv');
      MediaProxy.i.prefetch('$base/mkv/y.mkv', at: 10);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(blocks(got).where((x) => x.$1 >= MediaProxy.headBytes), isEmpty, reason: '不该有片头以外的请求：$got（之前 $n 个）');
    });

    /// 像播放器那样：从 from 开始读，读够 n 个字节就断开
    Future<Uint8List> readSome(String u, int from, int n) async {
      final c = HttpClient();
      try {
        final q = await c.getUrl(Uri.parse(MediaProxy.i.wrap(u)));
        q.headers.set('range', 'bytes=$from-');
        final r = await q.close();
        final b = BytesBuilder();
        await for (final x in r) {
          b.add(x);
          if (b.length >= n) break;
        }
        return Uint8List.sublistView(b.toBytes(), 0, n);
      } finally {
        c.close(force: true);
      }
    }

    test('续播，没来得及提前取：打开的同时把续播位置告诉代理——落点那一段不等播放器来要，也不排在片头后面，两路轮着取', () async {
      delayMs = 20;
      rate = 30000;
      final u = '$base/mkv/open.mkv';
      // App 打开播放器之前先告诉代理（feed.dart 的 _start），播放器随后从头读、一直读着
      MediaProxy.i.prefetch(u, at: 61.5);
      final c = HttpClient();
      addTearDown(() => c.close(force: true));
      final q = await c.getUrl(Uri.parse(MediaProxy.i.wrap(u)));
      final r = await q.close();
      final b = BytesBuilder();
      final sub = r.listen(b.add);
      List<String> head() => rangesIn('open.mkv', 0, MediaProxy.headBytes);
      List<String> spot() => rangesIn('open.mkv', cueAt60, cueAt60 + MediaProxy.headBytes);
      for (var k = 0; k < 400 && reach(head(), 0) < MediaProxy.headBytes; k++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(reach(head(), 0), greaterThanOrEqualTo(MediaProxy.headBytes), reason: '前提：片头那 1MB 的块都要出去了');
      // 这时候落点那一段应该已经要了一大截：播放器还在读片头，它没被挡在后面
      final s = reach(spot(), cueAt60) - cueAt60;
      expect(s, greaterThan(200000), reason: '片头的块要完时，落点那一段才要了 $s 字节——被片头挡住了');
      for (var k = 0; k < 300 && b.length < 600000; k++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      await sub.cancel();
      expect(Uint8List.sublistView(b.toBytes(), 0, 600000), Uint8List.sublistView(mkv, 0, 600000));
      // 播放器读完开头跳到落点：字节一个不差
      expect(await readSome(u, cueAt60, 400000), Uint8List.sublistView(mkv, cueAt60, cueAt60 + 400000));
    });

    test('续播的落点是预判的：播放器实际去了别处（内核另有算法 / 用户自己拖走了），预判的那一段马上让路', () async {
      delayMs = 20;
      rate = 30000;
      final u = '$base/mkv/miss.mkv';
      MediaProxy.i.prefetch(u, at: 61.5);
      final c = HttpClient();
      addTearDown(() => c.close(force: true));
      final q = await c.getUrl(Uri.parse(MediaProxy.i.wrap(u)));
      final r = await q.close();
      final sub = r.listen((_) {});
      List<int> spotAfter(int n) => [
            for (var k = n; k < got.length; k++)
              if (paths[k].contains('miss.mkv') && blockAt(k) != null && blockAt(k)!.$1 >= cueAt60 && blockAt(k)!.$1 < cueAt60 + MediaProxy.headBytes) blockAt(k)!.$1,
          ];
      for (var k = 0; k < 400 && spotAfter(0).length < 3; k++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(spotAfter(0).length, greaterThanOrEqualTo(3), reason: '前提：落点那一段已经开始取了');
      // 播放器没去第 60 秒那里，去了 5MB 处（第 30 秒那一条）
      final q2 = await c.getUrl(Uri.parse(MediaProxy.i.wrap(u)));
      q2.headers.set('range', 'bytes=5000000-');
      final r2 = await q2.close();
      var read2 = 0;
      final sub2 = r2.listen((x) => read2 += x.length);
      await sub.cancel();
      await Future<void>.delayed(const Duration(milliseconds: 100)); // 转过来的那一下已经发出去的不算
      final n = got.length, seen = read2;
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(read2, greaterThan(seen + 200000), reason: '前提：播放器在新位置一直读着');
      expect(reach(rangesIn('miss.mkv', cueAt60, cueAt60 + MediaProxy.headBytes), cueAt60), lessThan(cueAt60 + MediaProxy.headBytes), reason: '前提：预判的那 1MB 还没取完');
      expect(spotAfter(n), isEmpty, reason: '播放器在别处读着，预判错了的那一段不该再往路上要数据');
      await sub2.cancel();
    });

    test('续播，远程直连的通道上，目录在文件末尾的 MKV：播放器读完开头去读目录、再跳到落点——这期间片头剩下的那部分不取（它和落点挤同一条通道）；到位以后照常补上', () async {
      MediaProxy.i.mux = (_) => true;
      delayMs = 20;
      rate = 30000; // 约 3MB/s：播放器跳走的时候片头肯定还没取完
      const spotAt = 5000000; // 第 30 秒那一条目录指的位置
      final u = '$base/mkve/aim.mkv';
      final log = <String>[];
      MediaProxy.trace = (w) {
        if (!w.startsWith('out ')) log.add('${clock.elapsedMilliseconds} $w');
      };
      addTearDown(() => MediaProxy.trace = null);
      MediaProxy.i.prefetch(u, at: 31.5);
      final c = HttpClient();
      addTearDown(() => c.close(force: true));
      // 播放器从头读
      final r1 = await (await c.getUrl(Uri.parse(MediaProxy.i.wrap(u)))).close();
      var read1 = 0;
      final sub1 = r1.listen((b) => read1 += b.length);
      for (var k = 0; k < 400 && read1 < 150000; k++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(read1, greaterThanOrEqualTo(150000));
      // 代理每 10ms 看一次到手的片头、认出目录在哪（见 _resume）。真播放器读完开头要几百毫秒；这里等一下，别抢在它认出来之前就走
      //（机器很忙的时候，「数据到了」和「播放器走了」会挤在同一个 10ms 里——那样它只是照老办法取，不算错，但这里要验的就是新办法）
      await Future<void>.delayed(const Duration(milliseconds: 60));
      List<String> head() => rangesIn('aim.mkv', 0, MediaProxy.headBytes);
      expect(head(), ['bytes=0-${MediaProxy.headBytes - 1}'], reason: '前提：通道上片头是一口气要的一整块');
      // 读完开头去读末尾的目录（新请求先到，旧的随后关——播放器内核就是这个顺序）
      final q2 = await c.getUrl(Uri.parse(MediaProxy.i.wrap(u)));
      q2.headers.set('range', 'bytes=$cuesAtEnd-');
      final r2 = await q2.close();
      var read2 = 0, done2 = false;
      final sub2 = r2.listen((b) => read2 += b.length, onDone: () => done2 = true);
      await sub1.cancel();
      for (var k = 0; k < 400 && read2 < 4096; k++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(read2, greaterThanOrEqualTo(4096), reason: '前提：目录读到了');
      // 目录后面还有 1MB 多（这个假文件的末尾很长）：放慢，读目录的请求在下面这一段里就一直开着——片子开着、还没跳到落点。
      // 不然机器一忙，这个请求自己读到底结束了，没人开着这个文件，片头剩下的那部分当然就接着取了（那是对的，但不是这里要看的）
      rate = 5000;
      for (var k = 0; k < 200 && rangesIn('aim.mkv', spotAt, spotAt + MediaProxy.headBytes).isEmpty; k++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(rangesIn('aim.mkv', spotAt, spotAt + MediaProxy.headBytes), isNotEmpty, reason: '前提：目录到手，落点那一段已经去取了');
      await Future<void>.delayed(const Duration(milliseconds: 150)); // 片头剩下的那部分要是没等着，这会儿早发出去了
      expect(done2, isFalse, reason: '前提：读目录的那个请求还开着');
      expect(head(), hasLength(1), reason: '播放器还没跳到落点，片头剩下的那部分就又发出去了——和落点抢同一条通道：${head()}\n${log.join('\n')}');
      rate = 30000;
      // 跳到落点，读 400KB 就停下不读了（连接还开着：片子还开着，只是不往下读）
      final lu = Uri.parse(MediaProxy.i.wrap(u));
      final s3 = await Socket.connect('127.0.0.1', lu.port);
      addTearDown(s3.destroy);
      // 收的缓冲区定小：不然本机回环上它「不读了」代理那头也能把剩下的十来 MB 全塞进去，等于读到底了
      s3.setRawOption(RawSocketOption.fromInt(RawSocketOption.levelSocket, Platform.isLinux || Platform.isAndroid ? 8 : 0x1002, 32768)); // SO_RCVBUF
      s3.write('GET ${lu.path} HTTP/1.1\r\nHost: 127.0.0.1\r\nRange: bytes=$spotAt-\r\n\r\n');
      var read3 = 0;
      late StreamSubscription<Uint8List> sub3;
      final paused = Completer<void>();
      sub3 = s3.listen((x) {
        read3 += x.length;
        if (read3 >= 400000 && !paused.isCompleted) {
          sub3.pause();
          paused.complete();
        }
      });
      await sub2.cancel();
      await paused.future;
      rate = 60000; // 后面不看先后了，快一点（6MB/s；再快的话「取在前面」的量跟着变大，落点那一路会一口气取到文件末尾）
      // 播放器到位了、不往下读了（请求还开着）：片头剩下的那部分这时候补上——不用等它把片子关掉。
      // 落点那一路要先取到「比它读到的地方多一截」才歇，等的时间不一定，所以等到补上为止（最多 8 秒）
      List<String> rest() => head().skip(1).toList();
      bool filled() => rest().isNotEmpty && reach(rest(), blocks(rest()).first.$1) >= MediaProxy.headBytes;
      for (var k = 0; k < 400 && !filled(); k++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(rest(), isNotEmpty, reason: '播放器已经跳到落点了，片头剩下的那部分一直没补\n${log.join('\n')}');
      expect(reach(rest(), blocks(rest()).first.$1), MediaProxy.headBytes, reason: '${blocks(rest())}');
      expect(blocks(rest()).first.$1, lessThan(700000), reason: '前提：跳走时片头还差一大截');
      expect(blocks(rangesIn('aim.mkv', spotAt, cuesAtEnd)).last.$2, lessThan(cuesAtEnd - 2000000), reason: '前提：补上的时候落点那一路停在半路（播放器的请求还开着，没读到底）');
      await sub3.cancel();
      s3.destroy();
      // 取回来的东西一个字节不差
      expect(await readSome(u, 0, MediaProxy.headBytes), Uint8List.sublistView(mkve, 0, MediaProxy.headBytes));
      expect(await readSome(u, spotAt, 400000), Uint8List.sublistView(mkve, spotAt, spotAt + 400000));
    });

    test('一块的响应在路上丢了（后面的块都回来了，它一个字节没到）：不等连接自己重传，马上换一条连接重取', () async {
      delayMs = 20;
      final u = '$base/big/lost.mkv';
      final lines = <String>[];
      MediaProxy.trace = lines.add;
      // 400KB 之后头一块的响应压住不给（只压头一次，重取的照常回）
      int? held;
      var heldAt = 0, againAt = 0;
      final gate = Completer<void>();
      addTearDown(() {
        if (!gate.isCompleted) gate.complete();
      });
      before = (a) async {
        if (held == null && a >= 400000) {
          held = a;
          heldAt = clock.elapsedMilliseconds;
          await gate.future;
        } else if (a == held && againAt == 0) {
          againAt = clock.elapsedMilliseconds;
        }
      };
      expect(await readSome(u, 0, 1200000), Uint8List.sublistView(big, 0, 1200000));
      expect(held, isNotNull);
      expect(lines.where((l) => l == 'lost $held'), isNotEmpty, reason: '应该认出这一块丢了：${lines.where((l) => l.startsWith('lost') || l.startsWith('stall')).toList()}');
      expect(againAt - heldAt, lessThan(350), reason: '重取应该在一两个来回之内（等「卡住」的期限要 400ms 以上）');
    });

    group('连接悄悄失效', () {
      // 中间加一层转发（像路由器）：能让「已经连上的那些连接」突然全部失效——数据不再往两头送，连接也不断开
      late ServerSocket front;
      late String fbase;
      final kills = <void Function()>[];
      // 断网：已有的连接全断开（cuts），新的也连不上（down）
      final cuts = <void Function()>[];
      var down = false;
      setUp(() async {
        kills.clear();
        cuts.clear();
        down = false;
        front = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
        front.listen((cli) async {
          if (down) return cli.destroy();
          // 刚连进来、往服务器那头还没连上的也算在内：断网时一样要断（不然它会漏网，成了断网期间唯一能用的连接）
          var cut = false;
          Socket? to;
          cuts.add(() {
            cut = true;
            cli.destroy();
            to?.destroy();
          });
          cli.done.catchError((_) {});
          final up = to = await Socket.connect(InternetAddress.loopbackIPv4, srv.port);
          up.done.catchError((_) {});
          if (cut || down) {
            cli.destroy();
            up.destroy();
            return;
          }
          var dead = false;
          kills.add(() => dead = true);
          cli.listen((d) {
            if (!dead) up.add(d);
          }, onDone: up.destroy, onError: (_) => up.destroy());
          up.listen((d) {
            if (!dead) cli.add(d);
          }, onDone: cli.destroy, onError: (_) => cli.destroy());
        });
        fbase = 'http://127.0.0.1:${front.port}/media/vfile/1';
      });
      tearDown(() => front.close());

      /// 像播放器那样从 from 一直读（不断开），读到的字节数随时能看；done 完成 = 这条连接结束了（读完 / 被断开）
      Future<({BytesBuilder got, Future<void> done, void Function() close})> reader(String u, int from) async {
        final c = HttpClient();
        final q = await c.getUrl(Uri.parse(MediaProxy.i.wrap(u)));
        q.headers.set('range', 'bytes=$from-');
        final r = await q.close();
        expect(r.statusCode, 206);
        final b = BytesBuilder(), done = Completer<void>();
        r.listen(b.add, onDone: () => done.isCompleted ? null : done.complete(), onError: (_) => done.isCompleted ? null : done.complete(), cancelOnError: true);
        addTearDown(() => c.close(force: true));
        return (got: b, done: done.future, close: () => c.close(force: true));
      }

      for (final far in [true, false]) {
        test('放着放着网断了几秒（${far ? '远处的服务器，分块取' : '近处的服务器，一条连接取到底'}）：播放器的连接不断，网络回来从断的地方接着给，字节一个不差', () async {
          delayMs = far ? 20 : 0;
          MediaProxy.pull = far;
          final u = '$fbase/big/cut${far ? 1 : 0}.mkv';
          final lines = <String>[];
          MediaProxy.trace = lines.add;
          rate = 30000; // 3MB/s：断的时候肯定还没取完
          rateOpen = true;
          final rd = await reader(u, 2000000);
          for (var k = 0; k < 300 && rd.got.length < 400000; k++) {
            await Future<void>.delayed(const Duration(milliseconds: 10));
          }
          expect(rd.got.length, greaterThanOrEqualTo(400000), reason: '前提：正常放着');
          expect(MediaProxy.i.broke(MediaProxy.i.wrap(u)), isFalse, reason: '正常放着的时候不算断着');
          // 断网 1.5 秒
          down = true;
          for (final c in cuts.toList()) {
            c();
          }
          var ended = false;
          unawaited(rd.done.then((_) => ended = true));
          await Future<void>.delayed(const Duration(milliseconds: 600));
          final stuck = rd.got.length;
          await Future<void>.delayed(const Duration(milliseconds: 900));
          expect(ended, isFalse, reason: '网断了：播放器的连接不该被断开（断开几次它就当成文件到头了）');
          expect(rd.got.length, stuck, reason: '前提：这段时间确实什么都取不到');
          expect(lines.where((l) => l.startsWith('hold ')), isNotEmpty, reason: '前提：走到了「拿住连接等着」');
          // 播放器这时候要是报「播完」（它自己放弃了这一路数据），靠这个知道不是真播完
          expect(MediaProxy.i.broke(MediaProxy.i.wrap(u)), isTrue, reason: '网断着：得说得出「数据是断着的」');
          // 网络回来
          down = false;
          for (var k = 0; k < 500 && rd.got.length < stuck + 1500000 && !ended; k++) {
            await Future<void>.delayed(const Duration(milliseconds: 10));
          }
          final all = rd.got.toBytes();
          // 接着给了一大截；或者剩下的一口气给完了（近处的服务器不限速），那就得是给全了
          expect(all.length, ended ? bigSize - 2000000 : greaterThanOrEqualTo(stuck + 1500000), reason: '网络回来 5 秒了还没接着给（结束了 = $ended）');
          expect(all, Uint8List.sublistView(big, 2000000, 2000000 + all.length), reason: '断点前后接得上，字节一个不差');
          expect(MediaProxy.i.broke(MediaProxy.i.wrap(u)), isFalse, reason: '接上了就不算断着了');
          rd.close();
        });
      }

      test('服务器正在重启（连得上，一律回 503）：照样等着，好了接着给', () async {
        delayMs = 0;
        MediaProxy.pull = false;
        final u = '$fbase/big/busy.mkv';
        rate = 30000;
        rateOpen = true;
        final rd = await reader(u, 3000000);
        for (var k = 0; k < 300 && rd.got.length < 300000; k++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        failNext = 1000000;
        for (final c in cuts.toList()) {
          c();
        }
        var ended = false;
        unawaited(rd.done.then((_) => ended = true));
        await Future<void>.delayed(const Duration(milliseconds: 1200));
        final stuck = rd.got.length;
        expect(ended, isFalse, reason: '服务器一时回 503：不该把播放器的连接断开');
        expect(MediaProxy.i.broke(MediaProxy.i.wrap(u)), isTrue);
        failNext = 0;
        for (var k = 0; k < 500 && rd.got.length < stuck + 1000000 && !ended; k++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        final all = rd.got.toBytes();
        expect(all.length, ended ? bigSize - 3000000 : greaterThanOrEqualTo(stuck + 1000000));
        expect(all, Uint8List.sublistView(big, 3000000, 3000000 + all.length));
        expect(MediaProxy.i.broke(MediaProxy.i.wrap(u)), isFalse);
        rd.close();
      });

      test('文件没了（404）：等也没用，断开，让播放器照实知道', () async {
        delayMs = 0;
        MediaProxy.pull = false;
        final u = '$fbase/big/gone404.mkv';
        rate = 30000;
        rateOpen = true;
        final rd = await reader(u, 3000000);
        for (var k = 0; k < 300 && rd.got.length < 300000; k++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        missing = true;
        for (final c in cuts.toList()) {
          c();
        }
        await rd.done.timeout(const Duration(seconds: 3), onTimeout: () => fail('文件没了还一直拿着播放器的连接'));
        expect(rd.got.length, lessThan(bigSize - 3000000));
        expect(MediaProxy.i.broke(MediaProxy.i.wrap(u)), isTrue, reason: '被我们断开的：播放器随后报「播完」时得知道不是真播完');
      });

      test('文件没了，播放器换个位置再来要（连接都好好的，服务器直接回 404）：断开，并且说得出「数据是断着的」', () async {
        delayMs = 0;
        MediaProxy.pull = false;
        final u = '$fbase/big/gone404b.mkv';
        rate = 30000;
        rateOpen = true;
        final a = await reader(u, 3000000);
        for (var k = 0; k < 300 && a.got.length < 300000; k++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        expect(a.got.length, greaterThanOrEqualTo(300000), reason: '前提：正常放着');
        a.close();
        await Future<void>.delayed(const Duration(milliseconds: 100));
        missing = true;
        expect(MediaProxy.i.broke(MediaProxy.i.wrap(u)), isFalse);
        final b = await reader(u, 9000000);
        await b.done.timeout(const Duration(seconds: 3), onTimeout: () => fail('文件没了还一直拿着播放器的连接'));
        expect(b.got.length, 0);
        expect(MediaProxy.i.broke(MediaProxy.i.wrap(u)), isTrue, reason: '播放器随后报「播完」时得知道不是真播完');
      });

      test('近处的服务器，取到一半连接悄悄死了（不断开、也不再来数据）：代理自己发现，重连后从断的地方接着给', () async {
        delayMs = 0;
        MediaProxy.pull = false;
        MediaProxy.silentMs = 300;
        final u = '$fbase/big/silent.mkv';
        final lines = <String>[];
        MediaProxy.trace = lines.add;
        rate = 30000; // 3MB/s：出事的时候肯定还没取完
        rateOpen = true;
        final rd = await reader(u, 2000000);
        for (var k = 0; k < 300 && rd.got.length < 400000; k++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        expect(rd.got.length, greaterThanOrEqualTo(400000), reason: '前提：正常放着');
        var ended = false;
        unawaited(rd.done.then((_) => ended = true));
        final mark = lines.length;
        for (final k in kills.toList()) {
          k();
        }
        // 路上的那一点给完之后就没有了
        await Future<void>.delayed(const Duration(milliseconds: 150));
        final stuck = rd.got.length;
        for (var k = 0; k < 300 && rd.got.length < stuck + 1000000 && !ended; k++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        expect(ended, isFalse, reason: '播放器的连接不该被断开');
        expect(rd.got.length, greaterThanOrEqualTo(stuck + 1000000), reason: '3 秒了还没接上：没发现上游这条连接已经死了');
        expect(lines.skip(mark).where((l) => l.startsWith('up-open ')), hasLength(1), reason: '重连一次，从断的地方接着取');
        final all = rd.got.toBytes();
        expect(all, Uint8List.sublistView(big, 2000000, 2000000 + all.length), reason: '断点前后接得上，字节一个不差');
        rd.close();
      });

      test('近处的服务器，提前取片头的那几路取到一半悄悄死了：播放器来读不会一直干等一条死连接——到了期限那几路作废，换新连接从断的地方接着给', () async {
        delayMs = 0;
        MediaProxy.pull = false;
        MediaProxy.silentMs = 300;
        final u = '$fbase/big/silent-head.mkv';
        final lines = <String>[];
        MediaProxy.trace = lines.add;
        rate = 2000; // 几路加起来 200KB/s：出事的时候片头肯定还没取完
        MediaProxy.i.prefetch(u);
        for (var k = 0; k < 200 && rangesIn('/big/silent-head', 0, MediaProxy.headBytes).isEmpty; k++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        expect(rangesIn('/big/silent-head', 0, MediaProxy.headBytes), isNotEmpty, reason: '前提：片头在提前取');
        await Future<void>.delayed(const Duration(milliseconds: 150)); // 取回来一点
        for (final k in kills.toList()) {
          k();
        }
        rate = 0;
        final rd = await reader(u, 0);
        var ended = false;
        unawaited(rd.done.then((_) => ended = true));
        const want = MediaProxy.headBytes + 500000;
        for (var k = 0; k < 300 && rd.got.length < want && !ended; k++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        expect(ended, isFalse, reason: '播放器的连接不该被断开');
        expect(rd.got.length, greaterThanOrEqualTo(want), reason: '3 秒了还停在 ${rd.got.length}：还在等那几条已经死了的连接');
        expect(lines.where((l) => l == 'up-silent'), isNotEmpty);
        final all = rd.got.toBytes();
        expect(all, Uint8List.sublistView(big, 0, all.length), reason: '死连接上取到的那一点和后来接上的对得上，字节一个不差');
        rd.close();
      });

      test('近处的服务器，闲着的连接悄悄死了：请求发出去没有回音——代理自己发现，换一条连接重来', () async {
        delayMs = 0;
        MediaProxy.pull = false;
        MediaProxy.silentMs = 300;
        final u = '$fbase/big/silent2.mkv';
        // 先放一小段再走：认识了这个文件，手里留下闲着备用的连接
        final a = await reader(u, 3000000);
        for (var k = 0; k < 300 && a.got.length < 100000; k++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        expect(a.got.length, greaterThanOrEqualTo(100000), reason: '前提：正常放着');
        a.close();
        await Future<void>.delayed(const Duration(milliseconds: 150));
        for (final k in kills.toList()) {
          k();
        }
        final lines = <String>[];
        MediaProxy.trace = lines.add;
        final sw = Stopwatch()..start();
        // 从手里没有的地方要（刚才那一段从 3000000 往后已经留了不少）
        final b = await reader(u, 2000000).timeout(const Duration(seconds: 4), onTimeout: () => fail('4 秒了还没回应：请求没有回音时一直傻等 $lines'));
        for (var k = 0; k < 300 && b.got.length < 200000; k++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        expect(b.got.length, greaterThanOrEqualTo(200000), reason: '3 秒了还没给数据 $lines');
        expect(lines.where((l) => l.startsWith('up-silent')), isNotEmpty, reason: '前提：第一回确实没有回音（用上了那条死连接）');
        expect(sw.elapsedMilliseconds, lessThan(3000));
        final all = b.got.toBytes();
        expect(all, Uint8List.sublistView(big, 2000000, 2000000 + all.length));
        b.close();
      });

      /// 等这个文件片头那 1MB 取完、最后一块也回来了：连接都闲着
      Future<void> settled(String part) async {
        List<String> head() => rangesIn(part, 0, MediaProxy.headBytes);
        for (var k = 0; k < 300 && reach(head(), 0) < MediaProxy.headBytes; k++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        expect(reach(head(), 0), greaterThanOrEqualTo(MediaProxy.headBytes), reason: '前提：片头取完了');
        for (var k = 0; k < 100 && live > 0; k++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }

      test('应用被挂起过 / 换过网络（请求发出去没有任何回音，也不报错）：过了期限掐掉、换新连接重取，不会一直卡着', () async {
        delayMs = 20;
        final u = '$fbase/big/dead.mkv';
        // 先正常读一段，等片头那 1MB 取完：用过的连接都闲下来、回到连接池里
        expect(await readSome(u, 0, 300000), Uint8List.sublistView(big, 0, 300000));
        await settled('dead.mkv');
        for (final k in kills.toList()) {
          k();
        }
        final lines = <String>[];
        MediaProxy.trace = lines.add;
        final sw = Stopwatch()..start();
        expect(await readSome(u, 8000000, 300000), Uint8List.sublistView(big, 8000000, 8300000));
        expect(sw.elapsedMilliseconds, lessThan(4000), reason: '应该在期限（约 1.5 秒）后很快恢复');
        // 池子里的连接够这一轮用：全是失效的，谁也比不出谁慢，到「没回音」的期限一起掐（dead）；
        // 不够用、另建了新的：新连接上的块先回来，失效连接上的那几块被当成丢了的（lost），更早就重取了
        final cut = lines.where((l) => l.startsWith('dead ') || l.startsWith('lost ')).toList();
        expect(cut, isNotEmpty, reason: '前提：这次用到的确实是失效的连接（${lines.where((l) => !l.startsWith('chunk ') && !l.startsWith('out ')).take(30).toList()}）');
        expect(got.where((x) => x.endsWith('-')), isEmpty, reason: '换了新连接接着分块取，不用退回老办法');
      });

      test('闲了很久没续过的连接（应用被挂起过）不再拿来用：直接建新的，一下都不用等', () async {
        delayMs = 20;
        RangePool.staleMs = 150;
        final u = '$fbase/big/stale.mkv';
        expect(await readSome(u, 0, 300000), Uint8List.sublistView(big, 0, 300000));
        await settled('stale.mkv');
        await Future<void>.delayed(const Duration(milliseconds: 300));
        for (final k in kills.toList()) {
          k();
        }
        final lines = <String>[];
        MediaProxy.trace = lines.add;
        final sw = Stopwatch()..start();
        expect(await readSome(u, 8000000, 300000), Uint8List.sublistView(big, 8000000, 8300000));
        expect(sw.elapsedMilliseconds, lessThan(1000));
        expect(lines.where((l) => l.startsWith('dead ') || l.startsWith('stall ')), isEmpty);
      });
    });

    test('服务器上的文件被换过了（同一个地址，大小变了）：手里旧的那些作废，再打开读到的全是新文件', () async {
      delayMs = 20;
      final u = '$base/swap/s.mkv';
      expect(await readSome(u, 0, 200000), Uint8List.sublistView(data, 0, 200000));
      await Future<void>.delayed(const Duration(milliseconds: 200)); // 片头那 1MB 取完
      swapped = true;
      // 播放器接着往后读（还按旧文件的大小）：取回来的是新文件的，对不上——这个请求断掉，不把新旧拼在一起给它
      final c = HttpClient();
      addTearDown(() => c.close(force: true));
      final q = await c.getUrl(Uri.parse(MediaProxy.i.wrap(u)));
      q.headers.set('range', 'bytes=2000000-');
      final r = await q.close();
      var n = 0;
      try {
        await for (final x in r) {
          n += x.length;
        }
      } catch (_) {}
      expect(n, lessThan(size - 2000000), reason: '旧文件剩下的那一段不该被（用新文件的数据）凑齐');
      // 重新打开：从头到尾都是新文件
      final c2 = HttpClient();
      addTearDown(() => c2.close(force: true));
      final q2 = await c2.getUrl(Uri.parse(MediaProxy.i.wrap(u)));
      q2.headers.set('range', 'bytes=0-');
      final r2 = await q2.close();
      expect(r2.headers.value('content-range'), 'bytes 0-${bigSize - 1}/$bigSize');
      final b = BytesBuilder();
      await for (final x in r2) {
        b.add(x);
        if (b.length >= 1500000) break;
      }
      expect(Uint8List.sublistView(b.toBytes(), 0, 1500000), Uint8List.sublistView(big, 0, 1500000));
    });

    test('要的位置在文件末尾之后（文件多大已经知道）：回 416', () async {
      delayMs = 20;
      final u = '$base/e416.mkv';
      expect(await readSome(u, 0, 100000), Uint8List.sublistView(data, 0, 100000));
      final n = got.length;
      final (code, _, hdr) = await get(MediaProxy.i.wrap(u), 'bytes=$size-');
      expect(code, 416);
      expect(hdr.value('content-range'), 'bytes */$size');
      // 文件多大已经知道了：当场就回，不用为这个再去问一次服务器
      expect([
        for (var k = n; k < got.length; k++)
          if (paths[k].contains('e416.mkv') && got[k].startsWith('bytes=$size')) got[k],
      ], isEmpty);
    });

    // —— 没有索引的格式（MPG / TS）——
    // 播放内核跳转时没有目录可查：先按码率估一个位置（落点）读时间戳，读到的比要找的晚，就往回退一点再读；
    // 每退不动一次，去很前面的正中间探一下（折半），再回来接着退……最后在退到的那个请求上接着往下放（见 MediaProxy._grope）

    /// 像播放器那样开一个「从 pos 到结尾」的请求，边收边记。atLeast(n) = 等它收到 n 字节（5 秒收不到算失败）；close = 播放器跳走了。
    /// 用裸连接、不用 HttpClient：播放器跳走是直接断开，代理马上就知道；HttpClient 取消一个没读完的响应，实测要拖 16～40ms 才真断开，
    /// 比「过了这么久还在就算留下来了」的那十几毫秒（MediaProxy.gropeLinger）还长——那样的话，读一下就走的试探在这里全成了留下来的，
    /// 测的就不是播放器真跑起来的那条路了
    Future<({BytesBuilder bytes, Future<void> Function(int) atLeast, Future<void> Function() close})> tap(String u, int pos) async {
      final uri = Uri.parse(MediaProxy.i.wrap(u));
      final sock = await Socket.connect(uri.host, uri.port);
      sock.setOption(SocketOption.tcpNoDelay, true);
      sock.add('GET ${uri.path} HTTP/1.1\r\nHost: ${uri.host}:${uri.port}\r\nRange: bytes=$pos-\r\n\r\n'.codeUnits);
      final bytes = BytesBuilder(copy: false);
      final head = <int>[];
      final headed = Completer<String>();
      final waits = <(int, Completer<void>)>[];
      sock.listen((d) {
        if (headed.isCompleted) {
          bytes.add(d);
        } else {
          // 响应头到空行为止，后面的就是数据
          head.addAll(d);
          for (var i = 0; i + 3 < head.length; i++) {
            if (head[i] == 13 && head[i + 1] == 10 && head[i + 2] == 13 && head[i + 3] == 10) {
              if (head.length > i + 4) bytes.add(Uint8List.fromList(head.sublist(i + 4)));
              headed.complete(String.fromCharCodes(head, 0, i));
              break;
            }
          }
        }
        waits.removeWhere((w) {
          if (bytes.length < w.$1) return false;
          w.$2.complete();
          return true;
        });
      }, onError: (_) {}, cancelOnError: true);
      final h = await headed.future.timeout(const Duration(seconds: 5));
      expect(h.startsWith('HTTP/1.1 206'), isTrue, reason: h);
      // 数据一到就接着往下走（不是隔几毫秒看一眼）：内核读到时间戳到发下一个请求只有一两毫秒
      Future<void> atLeast(int n) async {
        if (bytes.length >= n) return;
        final w = Completer<void>();
        waits.add((n, w));
        await w.future.timeout(const Duration(seconds: 5), onTimeout: () => fail('从 $pos 起要 $n 字节，5 秒只来了 ${bytes.length}'));
      }

      return (
        bytes: bytes,
        atLeast: atLeast,
        close: () async => sock.destroy(),
      );
    }

    /// 收到的字节和文件里从 pos 起的一样
    void same(BytesBuilder got, int pos, [Uint8List? file]) {
      final bytes = got.toBytes(), ps_ = file ?? ps;
      // 自己逐个比：一次收到好几 MB，交给 expect 去比两个大列表要好几秒
      var bad = -1;
      for (var k = 0; k < bytes.length && bad < 0; k++) {
        if (bytes[k] != ps_[pos + k]) bad = k;
      }
      expect(bad, -1, reason: '从 $pos 起收到的 ${bytes.length} 字节里，第 $bad 个不对');
    }

    /// n 号请求之前发出去的那些块，从 from 连着盖到了哪
    int askedBefore(int n, int from) => reach([
          for (var k = 0; k < n; k++)
            if (paths[k].contains('/ps/') && blockAt(k) != null) got[k],
        ], from);

    /// 等到 ok() 成立（最多 1 秒）：顺带取的那几截是随后才发出去的——路上没空当的那一刻要等前面的到手一些，
    /// 紧跟着就断言会早上几毫秒。等不到也不在这里报错，由后面的断言照实报
    Future<void> asked(bool Function() ok) async {
      for (var k = 0; k < 100 && !ok(); k++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    }

    /// 落点那一下，落点附近（前面顺带取的那一截、落点起的 1MB）各块是按什么先后发出去的：各块的起点
    List<int> issuedAround(List<String> log, int land) {
      final at = log.indexOf('grope at $land');
      final out = <int>[];
      for (final l in at < 0 ? const <String>[] : log.skip(at)) {
        final m = RegExp(r'^chunk (\d+) \+').firstMatch(l);
        if (m == null) continue;
        final a = int.parse(m.group(1)!);
        if (a >= land - MediaProxy.gropeNearMax && a < land + MediaProxy.headBytes) out.add(a);
      }
      return out;
    }

    /// 这会儿还在路上的块（发出去了、还没收场）：起点 → 大小
    Map<int, int> flying(List<String> log) {
      final open = <int, int>{};
      for (final l in log) {
        final c = RegExp(r'^chunk (\d+) \+(\d+)').firstMatch(l);
        if (c != null) {
          open[int.parse(c.group(1)!)] = int.parse(c.group(2)!);
          continue;
        }
        final e = RegExp(r'^chunk-end (\d+) ').firstMatch(l);
        if (e != null) open.remove(int.parse(e.group(1)!));
      }
      return open;
    }

    /// 落点后面 span 字节里没收完就断了的块（代理探针里的 chunk-end 起点 收到/要的）
    List<String> cutAfter(List<String> log, int land, [int span = MediaProxy.headBytes]) => log.where((l) {
          final m = RegExp(r'^chunk-end (\d+) (\d+)/(\d+)').firstMatch(l);
          if (m == null) return false;
          final a = int.parse(m.group(1)!);
          return a >= land && a < land + span && m.group(2) != m.group(3);
        }).toList();

    /// 内核跳转的那一串请求：落点 → 退 → 折半 → 退 → 折半 → 退（留下来往下放）。返回最后那个请求从哪起、收到的字节
    Future<void> seekLikeLavf(String u, {required bool far}) async {
      final log = <String>[];
      MediaProxy.trace = log.add;
      // 放了一会儿
      final play = await tap(u, 0);
      await play.atLeast(200000);
      const land = 8000000, step = 10000, mid1 = 4000000, mid2 = 6000000;
      // 落点：读到时间戳就走
      final p0 = await tap(u, land);
      await play.close();
      await p0.atLeast(20000);
      // 退第一步：要的那一截应该在落点时就顺带要了，这时候不用再发请求
      var n = got.length;
      final walk = log.length;
      final b1 = await tap(u, land - step);
      await p0.close();
      await b1.atLeast(15000);
      if (far) {
        expect(askedBefore(n, land - step), greaterThanOrEqualTo(land), reason: '落点前面那一小截没有提前要：$log');
        expect(blocks(got.skip(n)).where((x) => x.$1 < land && x.$2 > land - step), isEmpty, reason: '退的这一步又去要了一遍');
      }
      // 折半第一下：去很前面读个时间戳就走
      final m1 = await tap(u, mid1);
      await b1.close();
      await m1.atLeast(15000);
      // 退第二步
      n = got.length;
      final b2 = await tap(u, land - 2 * step);
      await m1.close();
      await b2.atLeast(15000);
      if (far) expect(askedBefore(n, land - 2 * step), greaterThanOrEqualTo(land), reason: '$log');
      // 折半第二下
      final m2 = await tap(u, mid2);
      await b2.close();
      await m2.atLeast(15000);
      if (far) {
        // 退的那几步、折半的那几下都只是读一下就走：这期间没有哪一下被当成「要从这儿往下放」而从落点后面另起一轮大的
        // （那一轮会排在它下一步要的数据前面）
        final big = log.skip(walk).where((l) {
          final m = RegExp(r'^burst (\d+)-(\d+)').firstMatch(l);
          return m != null && int.parse(m.group(1)!) >= land && int.parse(m.group(2)!) - int.parse(m.group(1)!) >= MediaProxy.headBytes;
        }).toList();
        expect(big, isEmpty, reason: '${log.skip(walk).where((l) => !l.startsWith("chunk") && !l.startsWith("out ")).toList()}');
        // 落点那一轮停下的时候（内核走开去试探了），它在途的块一块都没掐、全收完了：内核最后还回到落点附近往下放，
        // 掐掉的会在落点后面留个窟窿，等它留下来才现取
        expect(cutAfter(log, land), isEmpty, reason: '落点后面有块被掐了');
      }
      // 退第三步：这一截是折半第一下的时候照它退的步子补取的。它留下来了（找到了）——从这儿一路往下放
      n = got.length;
      final b3 = await tap(u, land - 3 * step);
      await m2.close();
      await b3.atLeast(1500000);
      if (far) {
        expect(askedBefore(n, land - 3 * step), greaterThanOrEqualTo(land), reason: '$log');
        // 认对了：一个落点、两下折半，退的三步没有被当成新的落点，也没有哪一步退到了没取的地方
        expect(log.where((l) => l.startsWith('grope ')).toList(), ['grope at $land', 'grope mid $mid1', 'grope mid $mid2'], reason: '$log');
        // 折半探的那两下定下的只是一小段（照常跳转的话是落点起的 1MB）
        for (final m in [mid1, mid2]) {
          final line = log.firstWhere((l) => l.startsWith('burst $m-'));
          final to = int.parse(RegExp('^burst $m-(\\d+)').firstMatch(line)!.group(1)!);
          expect(to - m, lessThanOrEqualTo(MediaProxy.headBytes ~/ 2), reason: line);
        }
      }
      await b3.close();
      for (final (t, at) in [(play, 0), (p0, land), (b1, land - step), (m1, mid1), (b2, land - 2 * step), (m2, mid2), (b3, land - 3 * step)]) {
        same(t.bytes, at);
      }
      // 离得近的服务器不走这一套
      if (!far) expect(log.where((l) => l.startsWith('grope ')), isEmpty);
    }

    test('MPG 跳转（码率匀的片子）：内核往回退的那几步用的是落点时、折半时顺带取回来的，不再各等一个来回；折半探的那几下只取一小段；最后留下来的那个请求接着往下放，字节一个不差', () async {
      delayMs = 20;
      rate = 30000; // 约 3MB/s 的窄路
      await seekLikeLavf('$base/ps/v.mpg', far: true);
    });

    test('MPG 跳转，不分块取的时候（近在眼前的服务器 / 分块取关着）：不走这一套，同样一串请求字节一个不差', () async {
      MediaProxy.pull = false;
      await seekLikeLavf('$base/ps/near.mpg', far: false);
    });

    test('MPG 跳转：内核往前挪一步，落在落点那一轮还没取到的地方——那一轮接着取过去，不会因为「先当它读一下就走」而再也等不到；之后退一步留下来，一路往下放', () async {
      delayMs = 20;
      rate = 30000;
      final u = '$base/ps/w.mpg';
      final play = await tap(u, 0);
      await play.atLeast(200000);
      const land = 8000000, ahead = land + 400000;
      final p0 = await tap(u, land);
      await play.close();
      await p0.atLeast(20000);
      // 往前 40 万字节：在落点那一轮定下的 1MB 里，但还没取到
      final f = await tap(u, ahead);
      await p0.close();
      await f.atLeast(60000);
      final b = await tap(u, ahead - 30000);
      await f.close();
      await b.atLeast(1500000);
      await b.close();
      same(p0.bytes, land);
      same(f.bytes, ahead);
      same(b.bytes, ahead - 30000);
    });

    test('MPG 跳转（码率起伏的片子）：内核是估着挪过去的、不折半——见过一次以后，落点前面不再白取，退的一步照常从那儿取；挪过来的落点和现取的退步，前面紧挨着的两块顺带取了，接着的一小步不用再等', () async {
      delayMs = 20;
      rate = 30000;
      final u = '$base/ps/vbr.mpg';
      final log = <String>[];
      MediaProxy.trace = log.add;
      final play = await tap(u, 0);
      await play.atLeast(200000);
      // 第一次跳转：落点估早了，往前挪 30 万字节（在落点那一轮定下的 1MB 里），再退一小步，留下
      const l1 = 8000000, l2 = l1 + 300000;
      final a1 = await tap(u, l1);
      await play.close();
      await a1.atLeast(20000);
      final a2 = await tap(u, l2);
      await a1.close();
      await a2.atLeast(20000);
      final a3 = await tap(u, l2 - 6000);
      await a2.close();
      await a3.atLeast(600000);
      // 隔一阵：下一个请求算另一次跳转。留下来的这个请求先关掉——开着的话它这大半秒一路往后取好几 MB，会取到后面要用的位置上去
      await a3.close();
      await Future<void>.delayed(const Duration(milliseconds: 700));
      // 第二次跳转：落点前面不取了
      const l3 = 3000000, s1 = l3 - 51000, s2 = s1 - 9000;
      var n = got.length;
      final b1 = await tap(u, l3);
      await b1.atLeast(20000);
      expect(blocks(got.skip(n)).where((x) => x.$1 < l3 && x.$2 > l3 - 200000), isEmpty, reason: '码率起伏的片子，落点前面不该取：${got.skip(n).toList()}');
      // 退一大步（5 万字节，手里没有）：照常从那儿起一轮，前面紧挨着的两块顺带取
      n = got.length;
      final b2 = await tap(u, s1);
      await b1.close();
      await b2.atLeast(20000);
      expect(blocks(got.skip(n)).any((x) => x.$1 == s1), isTrue, reason: '${blocks(got.skip(n))}');
      await asked(() => reach(got.skip(n).toList(), s1 - MediaProxy.gropeNear) >= s1);
      expect(reach(got.skip(n).toList(), s1 - MediaProxy.gropeNear), greaterThanOrEqualTo(s1), reason: '前面紧挨着的两块没顺带取：${blocks(got.skip(n))}');
      expect(blocks(got.skip(n)).where((x) => x.$1 < s1 - MediaProxy.gropeNear && x.$2 > s1 - 200000), isEmpty, reason: '前面取多了：${blocks(got.skip(n))}');
      // 再退一小步：就在刚才顺带取的那一块里，不用再发请求；它留下来，一路往下放
      n = got.length;
      final b3 = await tap(u, s2);
      await b2.close();
      await b3.atLeast(1500000);
      expect(blocks(got.skip(n)).where((x) => x.$1 <= s2 && x.$2 > s2), isEmpty, reason: '这一小步又去要了一遍');
      await b3.close();
      await Future<void>.delayed(const Duration(milliseconds: 700));
      // 第三次跳转：落点估晚了，往回挪了 40 万字节——挪过来的这个落点，前面紧挨着的两块顺带取；再退一步（比一块大）不用等
      const l4 = 14500000, l5 = l4 - 400000; // 离前两次跳转读过的地方都远
      final d1 = await tap(u, l4);
      await d1.atLeast(20000);
      n = got.length;
      final d2 = await tap(u, l5);
      await d1.close();
      await d2.atLeast(20000);
      await asked(() => reach(got.skip(n).toList(), l5 - MediaProxy.gropeNear) >= l5);
      expect(reach(got.skip(n).toList(), l5 - MediaProxy.gropeNear), greaterThanOrEqualTo(l5), reason: '${blocks(got.skip(n))}');
      n = got.length;
      final d3 = await tap(u, l5 - 15000);
      await d2.close();
      await d3.atLeast(600000);
      expect(blocks(got.skip(n)).where((x) => x.$1 <= l5 - 15000 && x.$2 > l5 - 15000), isEmpty);
      // 从头到尾没有折半、也没有「先当它读一下就走」而现取的那种小截
      expect(log.where((l) => l.startsWith('grope mid') || l.startsWith('grope back-miss')), isEmpty, reason: '$log');
      await d3.close();
      for (final (t, at) in [(a1, l1), (a2, l2), (a3, l2 - 6000), (b1, l3), (b2, s1), (b3, s2), (d1, l4), (d2, l5), (d3, l5 - 15000)]) {
        same(t.bytes, at);
      }
    });

    test('MPG 跳转（码率匀的片子）：见过它一步退多少以后，下一次跳转落点前面就取两步的量再加一块', () async {
      delayMs = 20;
      rate = 30000;
      final u = '$base/ps/cbr.mpg';
      final play = await tap(u, 0);
      await play.atLeast(200000);
      const land = 8000000, step = 10000;
      // 落点 → 退 → 折半 → 退（认出来了）→ 留下
      final p0 = await tap(u, land);
      await play.close();
      await p0.atLeast(20000);
      final b1 = await tap(u, land - step);
      await p0.close();
      await b1.atLeast(15000);
      final m1 = await tap(u, 4000000);
      await b1.close();
      await m1.atLeast(15000);
      final b2 = await tap(u, land - 2 * step);
      await m1.close();
      await b2.atLeast(600000);
      await Future<void>.delayed(const Duration(milliseconds: 700));
      const next = 6000000; // 在上一次落点前面：留下来的那个请求一路往后取，取不到这儿来
      final n = got.length;
      final q0 = await tap(u, next);
      await b2.close();
      await q0.atLeast(20000);
      await asked(() => reach(got.skip(n).toList(), next - 2 * step - MediaProxy.burstFirst) >= next);
      expect(reach(got.skip(n).toList(), next - 2 * step - MediaProxy.burstFirst), greaterThanOrEqualTo(next), reason: '${blocks(got.skip(n))}');
      expect(blocks(got.skip(n)).where((x) => x.$1 < next - 2 * step - MediaProxy.burstFirst && x.$2 > next - 200000), isEmpty, reason: '取多了：${blocks(got.skip(n))}');
      await q0.close();
      same(b2.bytes, land - 2 * step);
      same(q0.bytes, next);
    });

    test('MPG 跳转（码率匀的片子）：退到手里没有的地方现取的那一截，还在陆续到的时候不当它留下来了', () async {
      delayMs = 20;
      rate = 30000;
      final u = '$base/ps/slow.mpg';
      final log = <String>[];
      MediaProxy.trace = log.add;
      final play = await tap(u, 0);
      await play.atLeast(200000);
      const land = 8000000, big = 78000, s1 = land - big;
      final p0 = await tap(u, land);
      await play.close();
      await p0.atLeast(20000);
      // 头一步退了 78KB（落点落在一个大帧中间）：手里没有，现取。路窄（0.15MB/s），这一截要三百多毫秒才到齐——远超过
      // 「还在就算留下」的那一百多毫秒（见 setUp）。它读完这一截、再过一小会儿就走：这期间不该当它留下来了、
      // 从落点后面再起一轮（那一轮会挡在它下一步前面）
      rate = 1500;
      final k = log.length;
      final b1 = await tap(u, s1);
      await p0.close();
      await b1.atLeast(big);
      await Future<void>.delayed(const Duration(milliseconds: 20)); // 手里现成的那些（落点后面取回来的）这会儿都给完了
      await b1.close();
      await Future<void>.delayed(const Duration(milliseconds: 60));
      int from(String l) => int.parse(RegExp(r'^burst (\d+)-').firstMatch(l)!.group(1)!);
      expect(log.skip(k).where((l) => l.startsWith('burst ') && from(l) >= land).toList(), isEmpty, reason: '现取的那一截到了一半就被当成留下来了：${log.skip(k).toList()}');
      expect(log.skip(k).where((l) => l.startsWith('grope back-miss')).length, 1, reason: '${log.skip(k).toList()}');
      same(b1.bytes, s1);
    });

    test('MPG 跳转（码率匀的片子）：头一步退得特别多——步子照之后那几步算，折半时往前补的、下一次跳转落点前面取的都不照头一步', () async {
      delayMs = 20;
      rate = 30000;
      final u = '$base/ps/big.mpg';
      final play = await tap(u, 0);
      await play.atLeast(200000);
      const land = 8000000, big = 78000, step = 10000, s1 = land - big, s2 = s1 - step, s3 = s2 - step;
      // 落点 → 退一大步（7.8 万字节）→ 再退一步（它固定的步子，1 万）→ 折半 → 再退一步（认出来了）→ 留下
      final p0 = await tap(u, land);
      await play.close();
      await p0.atLeast(20000);
      final b1 = await tap(u, s1);
      await p0.close();
      await b1.atLeast(15000);
      final b2 = await tap(u, s2);
      await b1.close();
      await b2.atLeast(step);
      var n = got.length;
      final m1 = await tap(u, 4000000);
      await b2.close();
      await m1.atLeast(15000);
      final b3 = await tap(u, s3);
      await m1.close();
      await b3.atLeast(600000);
      // 折半那一下顺带往前补的：两步的量再加一块，步子是最近那一步的
      await asked(() => reach(got.skip(n).toList(), s2 - 2 * step - MediaProxy.burstFirst) >= s2);
      expect(reach(got.skip(n).toList(), s2 - 2 * step - MediaProxy.burstFirst), greaterThanOrEqualTo(s2), reason: '${blocks(got.skip(n))}');
      expect(blocks(got.skip(n)).where((x) => x.$1 < s2 - 2 * step - MediaProxy.burstFirst && x.$2 > s2 - 300000), isEmpty, reason: '折半时往前补多了：${blocks(got.skip(n))}');
      await Future<void>.delayed(const Duration(milliseconds: 700));
      // 下一次跳转：落点前面也是照那个步子取
      const next = 6000000; // 在上一次落点前面：留下来的那个请求一路往后取，取不到这儿来
      n = got.length;
      final q0 = await tap(u, next);
      await b3.close();
      await q0.atLeast(20000);
      await asked(() => reach(got.skip(n).toList(), next - 2 * step - MediaProxy.burstFirst) >= next);
      expect(reach(got.skip(n).toList(), next - 2 * step - MediaProxy.burstFirst), greaterThanOrEqualTo(next), reason: '${blocks(got.skip(n))}');
      expect(blocks(got.skip(n)).where((x) => x.$1 < next - 2 * step - MediaProxy.burstFirst && x.$2 > next - 200000), isEmpty, reason: '落点前面取多了：${blocks(got.skip(n))}');
      await q0.close();
      for (final (t, at) in [(p0, land), (b1, s1), (b2, s2), (m1, 4000000), (b3, s3), (q0, next)]) {
        same(t.bytes, at);
      }
    });

    test('MPG 跳转（码率匀的片子）：落点前面顺带取的那两截紧跟在落点开头的几块后面发，不排在落点那一大批后面', () async {
      delayMs = 20;
      rate = 30000;
      final u = '$base/ps/order.mpg';
      final log = <String>[];
      MediaProxy.trace = log.add;
      final play = await tap(u, 0);
      await play.atLeast(200000);
      // 播放器先停了手上的请求、歇了一会儿才跳（路上空了，连接也都凉了）：落点那一轮一建好就能发，一条连接一块 12KB
      await play.close();
      await asked(() => log.contains('gone 0'));
      await Future<void>.delayed(const Duration(milliseconds: 400));
      const land = 8000000;
      final p0 = await tap(u, land);
      await p0.atLeast(20000);
      final order = issuedAround(log, land);
      // 内核读到落点开头的时间戳就往回退：那时候前面那两截得已经在路上、而且排在前头——先要的先到，
      // 排在落点那十几块后面的话，退的那一步要多等它们全送完
      expect(order.take(1), [land], reason: '落点附近发块的先后：$order');
      expect(order.take(5), containsAll([land - MediaProxy.burstFirst, land - MediaProxy.gropeNear]), reason: '落点附近发块的先后：$order');
      await p0.close();
      same(p0.bytes, land);
    });

    test('MPG 跳转（码率匀的片子）：内核在落点上读了一阵才往回退——落点那一轮还在路上的大块不掐，照收', () async {
      delayMs = 20;
      rate = 60000; // 约 6MB/s：块涨得到近百 KB
      final u = '$base/ps/drain.mpg';
      final log = <String>[];
      MediaProxy.trace = log.add;
      final play = await tap(u, 0);
      await play.atLeast(200000);
      const land = 8000000, step = 10000, mid = 4000000, far = land + 1500000;
      // 落点后面 1.5MB 往后的块，服务器先压着不回：它们发出去了就一直在路上，一个字节没到
      final gate = Completer<void>();
      before = (a) => a >= far ? gate.future : Future.value();
      // 落点落在一个大帧里，内核一路读了下去：等到那一段里有一块 80KB 以上的发出去了（连接热了，块就大了）
      final p0 = await tap(u, land);
      await play.close();
      bool big() => flying(log).entries.any((x) => x.key >= far && x.value >= 80000);
      await asked(big);
      expect(big(), isTrue, reason: '落点那一轮没有 80KB 以上的块在路上：要测的情形没出现 ${flying(log)}');
      // 往回退、去折半：落点那一轮这才停下（退的那一步是顺带跟着它的）。平常一轮停下时，还差 64KB 以上的块是掐掉的
      final b1 = await tap(u, land - step);
      await p0.close();
      await b1.atLeast(step);
      final m1 = await tap(u, mid);
      await b1.close();
      await asked(() => log.contains('gone ${land - step}'));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      gate.complete();
      await m1.atLeast(15000);
      final b2 = await tap(u, land - 2 * step);
      await m1.close();
      await b2.atLeast(2300000);
      // 一块都没掐：内核最后还回到落点附近往下放，掐掉的会在落点后面留个窟窿，等它留下来才现取（实测那样多等 190ms）
      expect(cutAfter(log, land, 3000000), isEmpty, reason: '落点后面有块被掐了');
      await b2.close();
      for (final (t, at) in [(b1, land - step), (m1, mid), (b2, land - 2 * step)]) {
        same(t.bytes, at);
      }
    });

    test('MPG 跳转（码率起伏的片子）：退的一小步落在还在路上的那一截上、留下来了——那一截取完就收场，后面的另起一轮取，不由它接着往后取', () async {
      delayMs = 20;
      rate = 30000;
      final u = '$base/ps/vkeep.mpg';
      final log = <String>[];
      MediaProxy.trace = log.add;
      final play = await tap(u, 0);
      await play.atLeast(200000);
      // 第一次跳转：往前挪了一下、退一小步、留下——认出它是码率起伏的
      const l1 = 8000000, l2 = l1 + 300000;
      final a1 = await tap(u, l1);
      await play.close();
      await a1.atLeast(20000);
      final a2 = await tap(u, l2);
      await a1.close();
      await a2.atLeast(20000);
      final a3 = await tap(u, l2 - 6000);
      await a2.close();
      await a3.atLeast(600000);
      await a3.close();
      await Future<void>.delayed(const Duration(milliseconds: 700));
      // 第二次跳转：落点；退一大步（手里没有：照常从那儿起一轮，前面紧挨着的两块顺带取）
      const l3 = 3000000, s1 = l3 - 51000, s2 = s1 - 9000, close = s1 - MediaProxy.burstFirst;
      final b1 = await tap(u, l3);
      await b1.atLeast(20000);
      // 贴着的那一块，服务器先压着不回：它一直在路上
      final gate = Completer<void>();
      before = (a) => a == close ? gate.future : Future.value();
      final b2 = await tap(u, s1);
      await b1.close();
      await b2.atLeast(1000);
      // 读到时间戳就再退一小步，落在贴着的那一块里——它还在路上。留下来，一路往下放
      expect(log.any((l) => l.startsWith('chunk $close +')), isTrue, reason: '贴着的那一块没发出去');
      expect(log.any((l) => l.startsWith('burst-end $close ')), isFalse, reason: '那一块已经到齐了：要测的情形没出现');
      final n = log.length;
      final b3 = await tap(u, s2);
      await b2.close();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      gate.complete();
      await b3.atLeast(600000);
      // 那一块是定长的：取完就收场。它手上只有一条连接，由它跟着播放器往后取的话是一条一条添人的，起步慢；
      // 后面的由另起的一轮（一上来就把连接上齐）取
      expect(log, contains('burst-end $close next=$s1'), reason: '${log.skip(n).where((l) => l.startsWith('burst')).toList()}');
      await b3.close();
      for (final (t, at) in [(b1, l3), (b2, s1), (b3, s2)]) {
        same(t.bytes, at);
      }
    });

    test('TS 跳转不走 MPG 那一套：它每探一下都要读完整的一帧，照常取', () async {
      delayMs = 20;
      rate = 30000;
      final u = '$base/tsf/v.ts';
      final log = <String>[];
      MediaProxy.trace = log.add;
      final play = await tap(u, 0);
      await play.atLeast(200000);
      const land = 8000000;
      var n = got.length;
      final p0 = await tap(u, land);
      await play.close();
      await p0.atLeast(20000);
      expect(blocks(got.skip(n)).where((x) => x.$1 < land && x.$2 > land - 200000), isEmpty, reason: '落点前面不该取');
      final b1 = await tap(u, land - 10000);
      await p0.close();
      await b1.atLeast(15000);
      n = got.length;
      final m1 = await tap(u, 4000000);
      await b1.close();
      await m1.atLeast(15000);
      // 照常取：从那儿起的是定下 1MB 的一轮，不是只给一小段
      final line = log.firstWhere((l) => l.startsWith('burst 4000000-'));
      expect(int.parse(RegExp(r'^burst 4000000-(\d+)').firstMatch(line)!.group(1)!) - 4000000, MediaProxy.headBytes, reason: line);
      final b2 = await tap(u, land - 20000);
      await m1.close();
      await b2.atLeast(600000);
      expect(log.where((l) => l.startsWith('grope ')), isEmpty, reason: '$log');
      await b2.close();
      for (final (t, at) in [(p0, land), (b1, land - 10000), (m1, 4000000), (b2, land - 20000)]) {
        same(t.bytes, at, tsf);
      }
    });
  });

  test('服务器报错时没说正文多长（分块传输）：状态码照样报上来，这条连接随后不再用', () async {
    final s = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(s.close);
    s.listen((c) {
      c.listen((_) {
        // 响应头先到，正文晚一点才来：头一到这条连接就得作废——等正文来了再发现，这中间它可能已经被拿去发下一个请求了
        c.add('HTTP/1.1 503 Service Unavailable\r\nTransfer-Encoding: chunked\r\n\r\n'.codeUnits);
        Timer(const Duration(milliseconds: 300), () {
          try {
            c.add('4\r\nbusy\r\n0\r\n\r\n'.codeUnits);
          } catch (_) {}
        });
      }, onError: (_) {});
      c.done.catchError((_) {});
    });
    final c = await RangeConn.dial(Uri.parse('http://127.0.0.1:${s.port}'));
    int? status;
    final q = c.send('/x', range: 'bytes=0-9', onHead: (h) {
      status = h.status;
      return false;
    });
    await q.done.then((_) {}, onError: (_) {});
    expect(status, 503);
    expect(c.dead, isTrue);
  });

  test('播放器连着跳、服务器还没回应它就走了：上游的连接一条不剩地放掉', () async {
    // 声音和画面隔得远的片子，播放器会在两处之间来回跳着读，一秒几十上百次。放不掉的话几秒就攒上千条，
    // 把系统给的名额用光，之后哪一路都取不到数据
    const big = 200 << 20;
    final s = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => s.close(force: true));
    var asked = 0;
    final block = Uint8List(64 << 10);
    s.listen((q) async {
      asked++;
      await Future<void>.delayed(const Duration(milliseconds: 60)); // 盘上找一下
      final a = int.parse(RegExp(r'bytes=(\d+)-').firstMatch(q.headers.value('range') ?? 'bytes=0-')!.group(1)!);
      final m = RegExp(r'bytes=\d+-(\d+)').firstMatch(q.headers.value('range') ?? '');
      final b = m == null ? big - 1 : int.parse(m.group(1)!);
      q.response
        ..statusCode = 206
        ..contentLength = b - a + 1
        ..headers.set('content-range', 'bytes $a-$b/$big');
      try {
        for (var o = a; o <= b; o += block.length) {
          q.response.add(b - o + 1 >= block.length ? block : Uint8List.sublistView(block, 0, b - o + 1));
          await q.response.flush();
        }
        await q.response.close();
      } catch (_) {}
    });
    final local = Uri.parse(MediaProxy.i.wrap('http://127.0.0.1:${s.port}/media/file/9/1.mp4'));
    Future<Socket> ask(int at) async {
      final c = await Socket.connect(local.host, local.port);
      c.done.catchError((_) {});
      c.add('GET ${local.path} HTTP/1.1\r\nHost: x\r\nRange: bytes=$at-\r\n\r\n'.codeUnits);
      return c;
    }

    final first = await ask(0);
    final got = Completer<void>();
    first.listen((_) => got.isCompleted ? null : got.complete(), onError: (_) {});
    await got.future; // 文件多大知道了
    for (var i = 0; i < 40; i++) {
      final c = await ask(20000000 + i * 3000000);
      c.listen((_) {}, onError: (_) {});
      await Future<void>.delayed(const Duration(milliseconds: 15));
      c.destroy();
    }
    first.destroy();
    await Future<void>.delayed(const Duration(seconds: 2));
    expect(asked, greaterThan(20), reason: '前提：这些请求真发到了服务器');
    expect(s.connectionsInfo().active, lessThanOrEqualTo(1), reason: '人都走了，服务器那头不该还有没送完的');
  });

  test('地址里的口令不对不给', () async {
    final bad = MediaProxy.i.wrap(url).replaceFirstMapped(RegExp(r'(:\d+/)[^/]+'), (m) => '${m[1]}nope');
    expect((await get(bad)).$1, 404);
  });
}
