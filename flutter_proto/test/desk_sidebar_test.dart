// 电脑上没连服务器时：和连着的时候一样靠左边的侧边栏换标签，底下没有标签栏；手机上还是底部标签栏。
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hazel/cover.dart';
import 'package:hazel/desktop/shell.dart';
import 'package:hazel/desktop/state.dart';
import 'package:hazel/desktop/theme.dart';
import 'package:hazel/invite.dart';
import 'package:hazel/lang.dart';
import 'package:hazel/local.dart';
import 'package:hazel/main.dart';
import 'package:hazel/profile.dart';
import 'package:hazel/servers.dart';
import 'package:hazel/store.dart';
import 'package:hazel/ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'state_v1': jsonEncode({'server': 'https://a.example', 'token': null, 'conns': [{'server': 'https://a.example', 'token': '', 'name': '甲'}]}),
    });
    Store.i
      ..gateNotice = null
      ..pendingInvite = null
      ..wantRemote = false;
    await Store.i.load();
    OpeningArt.skip(); // 开场画另有 cover_test 验
    deskRail.value = Rail.full;
    deskFull.value = deskTheater.value = false;
  });

  Future<void> open(WidgetTester t, {Size size = const Size(1200, 780), bool desk = true}) async {
    final was = isDesktop;
    isDesktop = desk;
    addTearDown(() => isDesktop = was);
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(navigatorKey: navKey, theme: desk ? buildDeskTheme(true) : buildTheme(true), home: const Gate()));
    await t.pump(const Duration(milliseconds: 300));
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 1));
  }

  Future<void> key(WidgetTester t, LogicalKeyboardKey k) async {
    await t.sendKeyEvent(k);
    await t.pump(const Duration(milliseconds: 100));
  }

  Future<void> tap(WidgetTester t, Finder f) async {
    await t.tap(f);
    await t.pump(const Duration(milliseconds: 100));
  }

  /// 侧边栏里的一项：标题栏以下、最左边 236 里
  Finder item(String label) => find.byWidgetPredicate((w) => w is Text && w.data == label).hitTestable(at: Alignment.centerLeft);
  double left(WidgetTester t) => t.getRect(find.byType(Landing)).left;

  testWidgets('侧边栏换标签；数字键和斜杠也行；没有账号和「切换服务器」', (t) async {
    await open(t);
    expect(left(t), 236);
    expect(find.byType(LocalHome).hitTestable(), findsOneWidget);
    expect(t.getRect(find.byType(LocalHome)).bottom, 768, reason: '右下留 12，底下没有标签栏');
    expect(find.text(L.switchServer), findsNothing);
    await tap(t, item(L.tabServers).first);
    expect(find.byType(ServerChooser).hitTestable(), findsOneWidget);
    await key(t, LogicalKeyboardKey.digit3);
    expect(find.text(L.outsideMe).hitTestable(), findsOneWidget);
    await key(t, LogicalKeyboardKey.slash);
    expect(find.text(L.outsideSearch).hitTestable(), findsOneWidget);
    await key(t, LogicalKeyboardKey.digit1);
    expect(find.byType(ServerChooser).hitTestable(), findsOneWidget);
    await tap(t, find.text(L.settings));
    await t.pump(const Duration(milliseconds: 500));
    expect(find.byType(SettingsPage), findsOneWidget);
    expect(t.getRect(find.byType(SettingsPage)).left, 236);
    await tap(t, find.text(L.tabLocal).first);
    await t.pump(const Duration(milliseconds: 500));
    expect(find.byType(SettingsPage), findsNothing);
    expect(find.byType(LocalHome).hitTestable(), findsOneWidget);
    await close(t);
  });

  testWidgets('侧边栏三档：完整 → 图标 → 隐藏；Ctrl+B 收起再回来；全屏时都不见，影院模式收成图标', (t) async {
    await open(t);
    final button = find.byIcon(Icons.view_sidebar_outlined);
    await tap(t, button);
    expect(left(t), 72);
    await tap(t, button);
    expect(left(t), 12);
    await tap(t, button);
    expect(left(t), 236);
    for (final x in [12.0, 236.0]) {
      await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await t.sendKeyEvent(LogicalKeyboardKey.keyB);
      await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await t.pump(const Duration(milliseconds: 100));
      expect(left(t), x);
    }
    deskTheater.value = true;
    await t.pump();
    expect(left(t), 72);
    deskFull.value = true;
    await t.pump();
    expect(t.getRect(find.byType(Landing)), const Rect.fromLTWH(0, 0, 1200, 780));
    expect(find.byType(DeskTitleBar), findsNothing);
    deskFull.value = deskTheater.value = false;
    await t.pump();
    expect(left(t), 236);
    await close(t);
  });

  testWidgets('输码页：从「添加服务器」进去，侧边栏点得走；退回来停在原处', (t) async {
    await open(t);
    await key(t, LogicalKeyboardKey.digit1);
    await tap(t, find.text(L.addServer));
    expect(find.byType(LoginPage), findsOneWidget);
    FocusManager.instance.primaryFocus?.unfocus();
    await t.pump();
    await key(t, LogicalKeyboardKey.digit3);
    expect(find.byType(LoginPage), findsOneWidget, reason: '敲的是连接码，不换标签');
    await tap(t, find.text(L.skipToLocal));
    expect(find.byType(ServerChooser).hitTestable(), findsOneWidget);
    await tap(t, find.text(L.addServer));
    await tap(t, item(L.tabLocal).first);
    expect(find.byType(LoginPage), findsNothing);
    expect(find.byType(LocalHome).hitTestable(), findsOneWidget);
    await close(t);
  });

  testWidgets('连接码失效退回来：输码页写着原因，点侧边栏就放下', (t) async {
    Store.i.gateNotice = L.errCodeExpired;
    await open(t);
    expect(find.text(L.errCodeExpired), findsOneWidget);
    await tap(t, find.text(L.tabServers));
    expect(find.byType(LoginPage), findsNothing);
    expect(find.byType(ServerChooser).hitTestable(), findsOneWidget);
    expect(Store.i.gateNotice, null);
    await close(t);
  });

  testWidgets('邀请链接带进来：到输码页；换个深浅色、收侧边栏，那一页都还在', (t) async {
    await open(t);
    Store.i.offerInvite(Invite.parse('https://b.example/i#ABCD2345EFGH') ?? Invite.parse('ABCD-2345-EFGH')!);
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));
    expect(find.byType(LoginPage), findsOneWidget);
    expect(Store.i.pendingInvite, null, reason: '前提：已经被输码页取走');
    Store.i.changed();
    cycleRail();
    await t.pump(const Duration(milliseconds: 100));
    expect(find.byType(LoginPage), findsOneWidget);
    await close(t);
  });

  testWidgets('进服务器、再退出来：两种外壳的侧边栏都管用，互相不踩', (t) async {
    await open(t);
    Store.i.enter(Store.i.conns.first..token = 'ta');
    await t.pump(const Duration(milliseconds: 300));
    expect(find.byType(DeskShell), findsOneWidget);
    expect(find.text(L.home), findsOneWidget);
    expect(find.text(L.switchServer), findsOneWidget);
    expect([deskGoTab, pageNavKey], everyElement(isNotNull), reason: '旧外壳拆的时候别把新外壳登记的清了');
    await key(t, LogicalKeyboardKey.digit3);
    expect(find.byType(ProfilePage).hitTestable(), findsOneWidget);
    await tap(t, find.text(L.tabLocal).first);
    expect(find.byType(LocalHome).hitTestable(), findsOneWidget);
    await tap(t, find.text(L.switchServer));
    await t.pump(const Duration(milliseconds: 300));
    expect(find.byType(DeskOutside), findsOneWidget);
    expect(find.byType(ServerChooser).hitTestable(), findsOneWidget, reason: '退出来停在「远端」');
    expect([deskGoTab, pageNavKey], everyElement(isNotNull));
    await key(t, LogicalKeyboardKey.digit3);
    expect(find.text(L.outsideMe).hitTestable(), findsOneWidget);
    await close(t);
    await t.pump(const Duration(seconds: 30));
  });

  testWidgets('手机上还是底部四个标签，没有侧边栏和标题栏', (t) async {
    await open(t, size: const Size(400, 860), desk: false);
    expect(find.byType(DeskTitleBar), findsNothing);
    expect(left(t), 0);
    for (final (label, x) in [(L.tabLocal, 50.0), (L.tabServers, 150.0), (L.search, 250.0), (L.tabMe, 350.0)]) {
      final tab = find.text(label).hitTestable().last, at = t.getCenter(tab);
      expect(at.dy, greaterThan(800));
      expect(at.dx, moreOrLessEquals(x, epsilon: 2));
    }
    await tap(t, find.text(L.tabServers).hitTestable().last);
    expect(find.byType(ServerChooser).hitTestable(), findsOneWidget);
    await close(t);
  });
}
