// 缩略图：每行补齐的字节不算进画面；竖着拍的转正；大小不对的不要。
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hazel/thumbs.dart';
import 'package:image/image.dart' as img;

void main() {
  // 1280×720，左上角四分之一是红的，其余蓝；每行多 64 字节
  const w = 1280, h = 720, row = w * 4 + 64;
  final raw = Uint8List(row * h);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      raw[y * row + x * 4 + (x < w / 2 && y < h / 2 ? 2 : 0)] = 255;
    }
  }
  bool red(img.Image i, double x, double y) { final p = i.getPixel((x * i.width).toInt(), (y * i.height).toInt()); return p.r > 200 && p.b < 60; }

  test('四个方向', () {
    for (final (turn, size, x, y) in const [(0, (640, 360), .25, .25), (90, (640, 1138), .75, .25), (180, (640, 360), .75, .75), (270, (640, 1138), .25, .75)]) {
      final i = img.decodeJpg(Thumbs.shrink((raw, w, h, turn))!)!;
      expect((i.width, i.height), size, reason: '$turn');
      for (final (a, b) in const [(.25, .25), (.75, .25), (.25, .75), (.75, .75)]) {
        expect(red(i, a, b), (a, b) == (x, y), reason: '$turn $a $b');
      }
    }
  });
  test('对不上的不要', () {
    expect(Thumbs.shrink((raw, 0, 0, 0)), isNull);
    expect(Thumbs.shrink((raw, 1920, 720, 0)), isNull);
  });
}
