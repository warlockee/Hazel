// 打开 App 先看到的一整幅画：什么时候出、怎么收、怎么请回来；收到底必须和「本机」页的页头严丝合缝。
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hazel/cover.dart';
import 'package:hazel/desktop/theme.dart';
import 'package:hazel/lang.dart';
import 'package:hazel/links.dart';
import 'package:hazel/main.dart';
import 'package:hazel/scene.dart';
import 'package:hazel/store.dart';
import 'package:hazel/ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> open(WidgetTester t, {Size size = const Size(390, 844), Duration away = const Duration(hours: 9), bool on = true, double seen = 40}) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  SharedPreferences.setMockInitialValues({
    'state_v1': jsonEncode({
      'coverOn': on, 'artSeen': true,
      'lastUsed': DateTime.now().subtract(away).millisecondsSinceEpoch,
      'locals': [for (var i = 0; i < 30; i++) {'u': 'file:///v/$i.mkv', 'n': '第 $i 部', 't': seen, 'd': 100}],
    }),
  });
  await Store.i.load();
  OpeningArt.reset();
  await t.pumpWidget(MaterialApp(theme: buildTheme(true), home: const Landing()));
  await t.pump(const Duration(milliseconds: 100));
}

Future<void> close(WidgetTester t) async {
  await t.pumpWidget(const SizedBox());
  await t.pump(const Duration(seconds: 10));
}

/// 画铺着的时候，封面上那句话看得见
final line = find.text(L.coverLine);
double headerTop(WidgetTester t) => t.getTopLeft(find.byType(SceneHeader).first).dy;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('摆法', () {
    for (final (name, area, header) in const [
      ('手机', Size(390, 844), 243.0), ('小手机', Size(360, 640), 220.0), ('iPad 竖', Size(1032, 1376), 516.0), ('iPad 横', Size(1376, 1032), 454.0), ('电脑', Size(1200, 716), 257.0), ('没有页头', Size(390, 844), 0.0),
    ]) {
      test('$name：每一刻画都盖满，不露缝；收到底正好是页头那条', () {
        final p = CoverPlan(area: area, header: header);
        for (var i = 0; i <= 100; i++) {
          final t = i / 100, b = p.bottom(t), wide = p.wide(t), tall = p.tall(t);
          if (b <= 0) continue;
          expect(wide.right, greaterThanOrEqualTo(area.width - 0.01), reason: 't=$t 右边露了');
          final low = [wide.bottom, ?tall?.bottom].reduce((a, b) => a > b ? a : b), high = [wide.top, ?tall?.top].reduce((a, b) => a < b ? a : b);
          expect(low, greaterThanOrEqualTo(b - 0.01), reason: 't=$t 下边露了');
          expect(high, lessThanOrEqualTo(0.01), reason: 't=$t 上边露了');
          if (tall == null || t < 0.02) expect(wide.left, lessThanOrEqualTo(0.01), reason: 't=$t 左边露了');
          if (tall != null) expect(tall.left <= 0.01 && tall.right >= area.width - 0.01, isTrue, reason: 't=$t 竖版没盖满宽');
        }
        expect(p.bottom(1), area.height);
        expect(p.bottom(0), header);
        // 页头里的画：同样的裁法
        if (header > 0) expect(p.wide(0).top <= 0 && p.wide(0).bottom >= header, isTrue);
      });
    }
  });

  testWidgets('隔了几小时再打开：先是一整幅画；点一下收起来，列表归位，标签栏能点', (t) async {
    await open(t);
    expect(line, findsOneWidget);
    expect(headerTop(t), greaterThan(400), reason: '底下那页应该让到屏幕下方');
    await t.tapAt(const Offset(200, 300));
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    expect(headerTop(t), inExclusiveRange(1, 600), reason: '收到一半');
    await t.pump(const Duration(milliseconds: 600));
    await t.pump();
    expect(line, findsNothing);
    expect(headerTop(t), 0);
    await t.tap(find.text(L.tabServers));
    await t.pump(const Duration(milliseconds: 100));
    expect(find.text(L.addServer), findsOneWidget);
    await close(t);
  });

  testWidgets('刚用过、关掉了开场画、带着链接来的：都不出', (t) async {
    await open(t, away: const Duration(minutes: 40));
    expect(line, findsNothing);
    await close(t);
    await open(t, on: false);
    expect(line, findsNothing);
    await close(t);
    await open(t);
    expect(line, findsOneWidget);
    Links.handle('hazel://nothing');
    await t.pump();
    await t.pump();
    expect(line, findsNothing);
    await close(t);
  });

  testWidgets('一次启动只出一回：主界面重建了也不再出', (t) async {
    await open(t);
    await t.pumpWidget(const SizedBox());
    await t.pumpWidget(MaterialApp(theme: buildTheme(true), home: const Landing()));
    await t.pump(const Duration(milliseconds: 100));
    expect(line, findsNothing);
    await close(t);
  });

  testWidgets('画跟着手指：往上推一半多就收，推一点点就弹回去', (t) async {
    await open(t);
    await t.timedDragFrom(const Offset(200, 600), const Offset(0, -60), const Duration(milliseconds: 600));
    await t.pumpAndSettle(const Duration(milliseconds: 50), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 3));
    expect(line, findsOneWidget, reason: '推一点点');
    await t.timedDragFrom(const Offset(200, 700), const Offset(0, -350), const Duration(milliseconds: 600));
    await t.pump(const Duration(milliseconds: 700));
    await t.pump();
    expect(line, findsNothing);
    await close(t);
  });

  testWidgets('最顶上往下拉把画请回来；拉一点点松手就回去；列表滚下去了就只是滚动', (t) async {
    final desk = isDesktop;
    isDesktop = true; // 有最近播放的列表才有得滚
    addTearDown(() => isDesktop = desk);
    await open(t, away: Duration.zero);
    expect(headerTop(t), 0);
    await t.timedDragFrom(const Offset(200, 300), const Offset(0, 90), const Duration(milliseconds: 500));
    await t.pump(const Duration(milliseconds: 700));
    await t.pump();
    expect(line, findsNothing);
    expect(headerTop(t), 0);
    await t.timedDragFrom(const Offset(200, 300), const Offset(0, 400), const Duration(milliseconds: 500));
    await t.pump(const Duration(milliseconds: 700));
    await t.pump();
    expect(line, findsOneWidget);
    expect(headerTop(t), greaterThan(400));
    await t.tapAt(const Offset(200, 300));
    await t.pump();
    await t.pump(const Duration(milliseconds: 700));
    await t.pump();
    // 往下滚一截，再往回拉：不该出画
    await t.timedDragFrom(const Offset(200, 600), const Offset(0, -400), const Duration(milliseconds: 500));
    await t.pump(const Duration(seconds: 2));
    await t.timedDragFrom(const Offset(200, 300), const Offset(0, 200), const Duration(milliseconds: 500));
    await t.pump(const Duration(seconds: 1));
    expect(line, findsNothing);
    await close(t);
  });

  testWidgets('打开后头一回往下拉，画就要出来（不能是一片空白）', (t) async {
    await open(t, away: Duration.zero);
    await t.timedDragFrom(const Offset(200, 300), const Offset(0, 400), const Duration(milliseconds: 500));
    await t.pump(const Duration(milliseconds: 700));
    await t.pump();
    expect(line, findsOneWidget);
    await close(t);
  });

  testWidgets('点页头的画也能请回来；键盘能收', (t) async {
    final desk = isDesktop;
    isDesktop = true;
    addTearDown(() => isDesktop = desk);
    await open(t, size: const Size(1200, 716), away: Duration.zero);
    await t.tapAt(const Offset(500, 120));
    await t.pump(const Duration(milliseconds: 500));
    await t.pump(const Duration(milliseconds: 700));
    await t.pump();
    expect(line, findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.space);
    await t.pump();
    await t.pump(const Duration(milliseconds: 700));
    await t.pump();
    expect(line, findsNothing);
    await close(t);
  });

  testWidgets('有没看完的，画上有「继续看」；看完了的没有', (t) async {
    await open(t);
    expect(find.text(L.coverResume('第 0 部')), findsOneWidget);
    await close(t);
    await open(t, seen: 0);
    expect(line, findsOneWidget);
    expect(find.text(L.coverResume('第 0 部')), findsNothing);
    await close(t);
  });
}
