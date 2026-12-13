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
    expect(ranges, ['bytes=0-${MediaProxy.headBytes - 1}']);
    final (code, body, hdr) = await get(MediaProxy.i.wrap(u2), 'bytes=0-');
    expect(code, 206);
    expect(hdr.contentLength, size);
    expect(hdr.value('content-range'), 'bytes 0-${size - 1}/$size');
    expect(body, data);
    expect(ranges, ['bytes=0-${MediaProxy.headBytes - 1}', 'bytes=${MediaProxy.headBytes}-']);
    // 从片头中间开始、不带 Range、跳到片头之后
    expect((await get(MediaProxy.i.wrap(u2), 'bytes=500000-')).$2, Uint8List.sublistView(data, 500000));
    final (c3, b3, _) = await get(MediaProxy.i.wrap(u2));
    expect(c3, 200);
    expect(b3, data);
    ranges.clear();
    expect((await get(MediaProxy.i.wrap(u2), 'bytes=2000000-')).$2, Uint8List.sublistView(data, 2000000));
    expect(ranges, ['bytes=2000000-']);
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
