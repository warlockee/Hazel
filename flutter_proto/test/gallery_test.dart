// 光阴集：三十幅画的小图都在，全屏里能换画、换光线、退出；闲着才挂画，放着片不挂；放片时屏幕不熄。
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hazel/awake.dart';
import 'package:hazel/gallery.dart';
import 'package:hazel/lang.dart';
import 'package:hazel/store.dart';
import 'package:hazel/ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final awake = <bool>[];
  setUp(() async {
    awake.clear();
    Awake.toggle = (on) async => awake.add(on);
    SharedPreferences.setMockInitialValues({});
    await Store.i.load();
  });
  Future<void> app(WidgetTester t, {Size size = const Size(1200, 780)}) async {
    t.view.physicalSize = size; t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pumpWidget(MaterialApp(navigatorKey: navKey, builder: (_, c) => IdleArt(child: c!), home: const GalleryPage()));
  }
  Future<void> settle(WidgetTester t) async { for (var i = 0; i < 6; i++) { await t.pump(const Duration(milliseconds: 300)); } }

  test('三十幅画，日夜两张小图都在', () {
    expect(paintings, hasLength(30));
    for (var i = 0; i < 30; i++) {
      for (final n in [true, false]) { expect(File(thumbOf(i, n)).existsSync(), isTrue, reason: thumbOf(i, n)); }
    }
  });

  testWidgets('点一幅全屏看，左右换画、上下换光线，退出后屏幕照常熄', (t) async {
    for (final size in const [Size(1200, 780), Size(390, 844), Size(1032, 1376)]) {
      await app(t, size: size);
      await t.tap(find.text(paintingName(1)));
      await settle(t);
      expect(find.byType(GalleryStage), findsOneWidget);
      expect(awake.last, isTrue);
      final s = find.byType(GalleryStage);
      expect(find.textContaining(paintingName(1)), findsWidgets);
      await t.fling(s, const Offset(-300, 0), 1000); await settle(t);
      expect(Store.i.artAt, 2);
      await t.sendKeyEvent(LogicalKeyboardKey.arrowLeft); await settle(t);
      expect(Store.i.artAt, 1);
      String shown() => t.widgetList<Image>(find.descendant(of: s, matching: find.byType(Image))).map((i) => (i.image as AssetImage).assetName).last;
      final before = shown();
      await t.fling(s, const Offset(0, -300), 1000); await settle(t);
      expect(shown(), isNot(before));
      expect(shown().substring(0, 17), before.substring(0, 17));
      await t.pump(const Duration(minutes: 1)); await settle(t);
      expect(Store.i.artAt, 2, reason: '没人碰，自己往下换');
      expect(t.takeException(), isNull);
      await t.sendKeyEvent(LogicalKeyboardKey.escape); await settle(t);
      expect(find.byType(GalleryStage), findsNothing);
      expect(awake.last, isFalse);
      expect(pageDepth.value, 0);
    }
  });

  testWidgets('大图取到了就盖上去，不停在小图上', (t) async {
    final d = Directory.systemTemp.createTempSync('hz-gallery');
    addTearDown(() { PaintingFiles.dir = null; PaintingFiles.ready.clear(); d.deleteSync(recursive: true); });
    PaintingFiles.dir = d;
    for (final n in ['day', 'night']) { File('assets/gallery/05-$n.webp').copySync('${d.path}/05-$n.webp'); }
    await app(t);
    await t.tap(find.text(paintingName(4)));
    for (var i = 0; i < 10; i++) { await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30))); await t.pump(const Duration(milliseconds: 100)); }
    final shown = t.widgetList<Image>(find.descendant(of: find.byType(GalleryStage), matching: find.byType(Image))).map((i) => i.image);
    expect(shown.any((p) => p is FileImage || p is ResizeImage && p.imageProvider is FileImage), isTrue);
    await t.sendKeyEvent(LogicalKeyboardKey.escape); await settle(t);
  });

  testWidgets('默认整幅都在、一点不裁；点「铺满全屏」才裁边，再点回来', (t) async {
    for (final size in const [Size(1200, 780), Size(844, 390), Size(390, 844), Size(1376, 1032), Size(1194, 834)]) {
      await app(t, size: size);
      await t.tap(find.text(paintingName(0)));
      await settle(t);
      Image pic() => t.widget<Image>(find.descendant(of: find.byType(GalleryStage), matching: find.byType(Image)).last);
      Rect at() => t.getRect(find.descendant(of: find.byType(GalleryStage), matching: find.byType(Image)).last);
      expect(pic().fit, BoxFit.contain, reason: '$size');
      expect(at().height, closeTo([size.height, size.width * 9 / 16].reduce((a, b) => a < b ? a : b), 1), reason: '$size 画没有尽量大');
      expect(at().top, greaterThanOrEqualTo(-0.01));
      expect(at().bottom, lessThanOrEqualTo(size.height + 0.01));
      final name = find.descendant(of: find.byType(GalleryStage), matching: find.text(paintingName(0)));
      if (name.evaluate().isNotEmpty) {
        final r = t.getRect(name), bar = t.getRect(find.byTooltip(L.artFill));
        expect(r.top, greaterThan(at().bottom), reason: '$size 名字压到画上');
        expect(r.bottom, lessThan(bar.top), reason: '$size 名字和按钮叠在一起');
      }
      await t.tap(find.byTooltip(L.artFill));
      await settle(t);
      expect(pic().fit, BoxFit.cover);
      expect(at(), Offset.zero & size);
      await t.tap(find.byTooltip(L.artWhole));
      await settle(t);
      expect(pic().fit, BoxFit.contain);
      expect(t.takeException(), isNull);
      await t.sendKeyEvent(LogicalKeyboardKey.escape); await settle(t);
    }
  });

  testWidgets('闲够了才挂画，碰一下就收；放着片、关掉了都不挂', (t) async {
    await app(t);
    await t.pump(const Duration(minutes: 4));
    await t.tapAt(const Offset(5, 5)); await t.pump();
    await t.pump(const Duration(minutes: 4)); await settle(t);
    expect(find.byType(GalleryStage), findsNothing, reason: '中间碰过，重新数');
    await t.pump(const Duration(minutes: 1)); await settle(t);
    expect(find.byType(GalleryStage), findsOneWidget);
    expect(awake, isEmpty, reason: '自动挂的不拦着熄屏');
    await t.tapAt(const Offset(600, 400)); await settle(t);
    expect(find.byType(GalleryStage), findsNothing);

    Awake.hold('film', true, film: true);
    await t.pump(const Duration(minutes: 20)); await settle(t);
    expect(find.byType(GalleryStage), findsNothing, reason: '放着片');
    Awake.hold('film', false);
    Store.i.setIdleArt(0);
    await t.pump(const Duration(minutes: 20)); await settle(t);
    expect(find.byType(GalleryStage), findsNothing, reason: '关掉了');
    await t.pumpWidget(const SizedBox()); await t.pump(const Duration(seconds: 10));
  });

  test('几个播放器同时放，全停了才放开屏幕', () {
    Awake.hold('a', true, film: true); Awake.hold('b', true, film: true); Awake.hold('a', false);
    expect(awake, [true]);
    expect(Awake.playing, isTrue);
    Awake.hold('b', false);
    expect(awake, [true, false]);
  });
}
