// 安卓：比屏幕还大的片只画到屏幕那么大
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
// ignore: implementation_imports
import 'package:media_kit_video/src/video_controller/android_video_controller/real.dart';

void main() {
  test('比屏幕大的等比缩到屏幕长边，其余原样', () {
    const fit = AndroidVideoController.fitScreen;
    expect(fit(3840, 2160, 2400), const Size(2400, 1350));
    expect(fit(2160, 3840, 2400), const Size(1350, 2400));
    expect(fit(3840, 1606, 2400), const Size(2400, 1004));
    expect(fit(1920, 1080, 2400), const Size(1920, 1080));
    expect(fit(2400, 1350, 2400), const Size(2400, 1350));
    expect(fit(3840, 2160, 0), const Size(3840, 2160));
    expect(fit(0, 0, 2400), const Size(0, 0));
  });
}
