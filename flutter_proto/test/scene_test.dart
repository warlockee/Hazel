// 老用户（连着服务器、有收藏、有最近播放）升级后，四个主页面顶上都要有画——1.9.38 只在空页面放，用着的人一次也看不到。
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hazel/api.dart';
import 'package:hazel/desktop/theme.dart';
import 'package:hazel/local.dart';
import 'package:hazel/profile.dart';
import 'package:hazel/scene.dart';
import 'package:hazel/search.dart';
import 'package:hazel/servers.dart';
import 'package:hazel/store.dart';
import 'package:hazel/ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final api = Api('https://a.example', 'ta');
  final focus = FocusNode();
  final pages = <String, (Art, Widget)>{
    'local': (Art.tree, const LocalHome(embedded: true)),
    'servers': (Art.boats, ServerChooser(onAdd: ([_]) {})),
    'search': (Art.cafe, SearchPage(api: api, focus: focus)),
    'me': (Art.blossom, ProfilePage(api: api, onSignOut: () {})),
  };
  for (final (device, size, desk) in [('手机', const Size(390, 844), false), ('桌面', const Size(1200, 760), true)]) {
    for (final dark in [true, false]) {
      testWidgets('$device ${dark ? '深色' : '浅色'}：用着的状态下，四个主页面各有一幅画，标题在画上', (t) async {
        t.view.physicalSize = size; t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
        SharedPreferences.setMockInitialValues({
          'state_v1': jsonEncode({
            'server': 'https://a.example', 'token': 'ta', 'name': '甲', 'favs': [1, 2],
            'conns': [{'server': 'https://a.example', 'token': 'ta', 'name': '甲'}],
            'locals': [{'u': '/v/a.mkv', 'n': 'a.mkv', 't': 10, 'd': 100}],
          }),
        });
        await Store.i.load();
        for (final MapEntry(key: name, value: (art, page)) in pages.entries) {
          await t.pumpWidget(MaterialApp(theme: desk ? buildDeskTheme(dark) : buildTheme(dark), home: KeyedSubtree(key: ValueKey(name), child: page)));
          await t.pump(const Duration(milliseconds: 100));
          expect(tester(t), [art], reason: '$name 页');
          expect(find.descendant(of: find.byType(SceneHeader), matching: find.byType(Text)), findsOneWidget, reason: name);
          expect(t.takeException(), isNull, reason: name);
        }
        await t.pumpWidget(const SizedBox());
        await t.pump(const Duration(seconds: 10));
      });
    }
  }

  // 画高写死的时候，13 寸 iPad 横着只露出不到三分之一；手机上的高度不能跟着变
  test('画跟着屏幕长高：平板横竖都露出大半幅，手机不变，下面总留一半以上给内容', () {
    double shown(Size s, double top) => SceneHeader.heightOf(s, top) / (s.width * 9 / 16);
    expect(SceneHeader.heightOf(const Size(393, 852), 59), (isDesktop ? 220 : 196) + 59);
    final desk = isDesktop; addTearDown(() => isDesktop = desk); isDesktop = false; // 电脑上矮一点，把「最近播放」露出来
    for (final s in const [Size(1376, 1032), Size(1210, 834), Size(1133, 744), Size(1032, 1376), Size(834, 1210), Size(1280, 800)]) {
      expect(shown(s, 24), greaterThan(0.48), reason: '$s');
      expect(SceneHeader.heightOf(s, 24), lessThan(s.height * 0.5), reason: '$s');
    }
  });

  testWidgets('宽屏上列表并排放，手机上还是一行一条', (t) async {
    addTearDown(t.view.reset); t.view.devicePixelRatio = 1;
    for (final (size, n) in const [(Size(393, 852), 1), (Size(744, 1133), 2), (Size(1376, 1032), 5)]) {
      t.view.physicalSize = size;
      await t.pumpWidget(MaterialApp(home: Builder(builder: (c) => ListView(padding: const EdgeInsets.all(16), children: columns(c, least: 230, [for (var i = 0; i < 7; i++) SizedBox(height: 50, child: Text('$i'))])))));
      final y = t.getTopLeft(find.text('0')).dy;
      expect([for (var i = 0; i < 7; i++) if (t.getTopLeft(find.text('$i')).dy == y) i].length, n, reason: '$size');
      expect(find.text('6'), findsOneWidget);
    }
  });
}

List<Art> tester(WidgetTester t) => [for (final p in t.widgetList<Painting>(find.byType(Painting))) p.art];
