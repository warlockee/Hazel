// 本机视频的缩略图，系统给不了的（电脑上全部；手机上 mkv 这类系统读不了的格式）自己取：
// 用播放内核打开、跳到一成处、解一帧，缩成 640 宽存在本机，下次直接用。
// 一次只取一部；正放着片就等它放完——不和播放抢。
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show compute, visibleForTesting;
import 'package:image/image.dart' as img;
import 'package:media_kit/media_kit.dart';
import 'package:path_provider/path_provider.dart';

import 'awake.dart';

abstract final class Thumbs {
  static const width = 640;
  static Future<void> _line = Future.value();
  static Directory? _dir;

  /// uri：file:// 或 content://；stamp：大小、日期这些——文件换过了就重新取；key：存的时候认哪个地址（iPhone 上真路径每次更新都会变）。取不出来是 null
  static Future<Uint8List?> of(String uri, String stamp, {String? key}) async {
    try {
      final d = _dir ??= await Directory('${(await getApplicationSupportDirectory()).path}/thumbs').create(recursive: true);
      final f = File('${d.path}/${sha1.convert(utf8.encode('${key ?? uri}|$stamp'))}.jpg');
      if (await f.exists()) return await f.readAsBytes();
      final mine = Completer<void>(), before = _line;
      _line = mine.future;
      try {
        await before;
        while (Awake.playing) {
          await Future<void>.delayed(const Duration(seconds: 1));
        }
        final jpg = await _grab(uri).timeout(const Duration(seconds: 20));
        if (jpg != null) await f.writeAsBytes(jpg, flush: true);
        return jpg;
      } finally {
        mine.complete();
      }
    } catch (_) {
      return null;
    }
  }

  static Future<Uint8List?> _grab(String uri) async {
    final p = Player(configuration: const PlayerConfiguration(vo: 'null', bufferSize: 16 * 1024 * 1024));
    try {
      final np = p.platform as NativePlayer;
      for (final e in const {'ao': 'null', 'aid': 'no', 'sid': 'no', 'vid': 'auto', 'hwdec': 'no', 'hr-seek': 'no', 'start': '10%', 'cache': 'no', 'cache-on-disk': 'no', 'vd-lavc-threads': '4', 'sub-auto': 'no', 'audio-file-auto': 'no'}.entries) {
        await np.setProperty(e.key, e.value);
      }
      await p.open(Media(uri), play: false);
      for (var i = 0; i < 80; i++) {
        final raw = await p.screenshot(format: null);
        if (raw != null) {
          int n(String s) => int.tryParse(s) ?? 0;
          final w = n(await np.getProperty('video-params/dw')), h = n(await np.getProperty('video-params/dh')), turn = n(await np.getProperty('video-params/rotate'));
          return await compute(shrink, (raw, w, h, turn));
        }
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      return null;
    } finally {
      await p.dispose();
    }
  }

  /// 内核给的是整幅的 BGRx，每行可能多几个字节补齐；turn：画面要顺时针转几度（竖着拍的）。
  /// 不用显卡缩：App 刚起来、窗口还没画出来的时候显卡那条路会报错
  @visibleForTesting
  static Uint8List? shrink((Uint8List, int, int, int) x) {
    final (raw, w, h, turn) = x;
    if (w < 1 || h < 1 || raw.length % h != 0 || raw.length ~/ h < w * 4) return null;
    final row = raw.length ~/ h, q = (turn ~/ 90) % 4, side = q.isOdd;
    final fw = side ? h : w, fh = side ? w : h; // 转正以后多大
    final tw = math.min(fw, width), th = math.max(1, (fh * tw / fw).round());
    final out = img.Image(width: tw, height: th);
    for (var y = 0; y < th; y++) {
      final y0 = y * fh ~/ th, y1 = math.max(y0 + 1, (y + 1) * fh ~/ th);
      for (var x = 0; x < tw; x++) {
        final x0 = x * fw ~/ tw, x1 = math.max(x0 + 1, (x + 1) * fw ~/ tw);
        var b = 0, g = 0, r = 0, n = 0;
        for (var v = y0; v < y1; v++) {
          for (var u = x0; u < x1; u++) {
            final (sx, sy) = switch (q) { 1 => (v, h - 1 - u), 2 => (w - 1 - u, h - 1 - v), 3 => (w - 1 - v, u), _ => (u, v) };
            final i = sy * row + sx * 4;
            b += raw[i];
            g += raw[i + 1];
            r += raw[i + 2];
            n++;
          }
        }
        out.setPixelRgb(x, y, r ~/ n, g ~/ n, b ~/ n);
      }
    }
    return img.encodeJpg(out, quality: 84);
  }
}
