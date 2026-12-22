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
}

List<Art> tester(WidgetTester t) => [for (final p in t.widgetList<Painting>(find.byType(Painting))) p.art];
