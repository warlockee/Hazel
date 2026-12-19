import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hazel/netproxy.dart';

/// 假的服务端：一个 3MB 的文件，第 i 个字节是 (i * 31 + i ~/ 977) % 251；记下每个请求的 Range
void main() {
  const size = 3 * 1024 * 1024 + 123;
  final data = Uint8List.fromList(List.generate(size, (i) => (i * 31 + i ~/ 977) % 251));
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

  test('地址里的口令不对不给', () async {
    final bad = MediaProxy.i.wrap(url).replaceFirstMapped(RegExp(r'(:\d+/)[^/]+'), (m) => '${m[1]}nope');
    expect((await get(bad)).$1, 404);
  });
}
