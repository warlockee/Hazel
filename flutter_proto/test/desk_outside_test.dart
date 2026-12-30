// 电脑版没连服务器时：开出来的页面不能盖住标题栏（Mac 的红绿灯在那儿）；画框按钮偶尔跳一下；大标题断行匀称；字距归零。
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hazel/awake.dart';
import 'package:hazel/desktop/shell.dart';
import 'package:hazel/desktop/theme.dart';
import 'package:hazel/gallery.dart';
import 'package:hazel/lang.dart';
import 'package:hazel/main.dart';
import 'package:hazel/profile.dart';
import 'package:hazel/scene.dart';
import 'package:hazel/store.dart';
import 'package:hazel/ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() async {
    Awake.toggle = (_) async {};
    SharedPreferences.setMockInitialValues({});
    await Store.i.load();
    Store.i.artSeen = false;
  });

  Future<void> open(WidgetTester t) async {
    t.view.physicalSize = const Size(1200, 780);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(navigatorKey: navKey, theme: buildDeskTheme(true), home: DeskOutside(page: (nav) => Landing(nav: nav))));
    await t.pump(const Duration(milliseconds: 300));
  }

  testWidgets('设置、画廊都开在标题栏下面，返回键点得到，Esc 也能回来', (t) async {
    await open(t);
    for (final go in [SettingsPage.open, () => GalleryPage.open()]) {
      go();
      await t.pumpAndSettle(const Duration(milliseconds: 100));
      expect(find.byType(DeskTitleBar).hitTestable(), findsWidgets);
      final bar = t.getRect(find.byType(DeskTitleBar)), back = t.getRect(find.byType(BackButton)), title = t.getRect(find.descendant(of: find.byType(AppBar).last, matching: find.byType(Text)).first);
      expect(back.top, greaterThanOrEqualTo(bar.bottom));
      expect(title.top, greaterThanOrEqualTo(bar.bottom));
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle(const Duration(milliseconds: 100));
      expect(find.byType(BackButton), findsNothing);
    }
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('画框 5 秒跳一次，打开过就少跳；放着片不跳', (t) async {
    await open(t);
    final b = find.descendant(of: find.byType(GalleryButton), matching: find.byType(Icon));
    final rest = t.getCenter(b);
    Future<double> highest() async {
      var top = 0.0;
      for (var i = 0; i < 24; i++) {
        await t.pump(const Duration(milliseconds: 50));
        top = top > rest.dy - t.getCenter(b).dy ? top : rest.dy - t.getCenter(b).dy;
      }
      return top;
    }
    await t.pump(GalleryButton.first - const Duration(milliseconds: 300));
    expect(await highest(), greaterThan(5));
    expect(t.getCenter(b), rest, reason: '跳完回到原处');
    Awake.hold('film', true, film: true);
    await t.pump(GalleryButton.often - const Duration(milliseconds: 1100));
    expect(await highest(), 0);
    Awake.hold('film', false);
    Store.i.seenArt();
    await t.pump(GalleryButton.often); // 这一次还是按原来的钟点
    await t.pump(const Duration(seconds: 2));
    await t.pump(GalleryButton.often);
    expect(await highest(), 0, reason: '打开过了，不再每 45 秒跳');
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('大标题不留孤零零的一两个字；行数不变', (t) async {
    await t.pumpWidget(MaterialApp(home: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 95), child: const Balanced('一二三四五六七八九十甲', style: TextStyle(fontSize: 10, height: 1))))));
    final r = t.getSize(find.byType(Text));
    expect(r.height, 20);
    expect(r.width, lessThan(70));
  });

  testWidgets('正文没有多余的字距', (t) async {
    for (final th in [buildDeskTheme(true), buildTheme(false)]) {
      late TextTheme w;
      await t.pumpWidget(MaterialApp(theme: th, home: Builder(builder: (c) { w = Theme.of(c).textTheme; return const SizedBox(); })));
      await t.pumpAndSettle();
      expect([w.bodyLarge, w.bodyMedium, w.titleMedium, w.labelLarge, w.labelSmall].map((s) => s!.letterSpacing), everyElement(0));
    }
    expect(L.settings, isNotEmpty);
  });
}
