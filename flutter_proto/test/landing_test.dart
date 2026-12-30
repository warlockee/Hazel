// 没进任何服务器时的那一页（「远端」标签）：选一台进去、给连接码失效的那台重新输码、添加一台。
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hazel/cover.dart';
import 'package:hazel/lang.dart';
import 'package:hazel/main.dart';
import 'package:hazel/store.dart';
import 'package:hazel/ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  String shownServer(WidgetTester t) => t.widget<Text>(find.byKey(const Key('server'))).data!;

  testWidgets('「添加服务器」：输码页上的地址是空的，等人填——不带出上一回连的那台；连接码失效的那台重新输码时，带的是它自己的地址', (t) async {
    t.view.physicalSize = const Size(1200, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    // 连过两台：上一回连的是 a（令牌还在），b 的连接码失效了
    SharedPreferences.setMockInitialValues({
      'state_v1': jsonEncode({
        'server': 'https://a.example',
        'token': 'ta',
        'name': '甲',
        'conns': [
          {'server': 'https://a.example', 'token': 'ta', 'name': '甲'},
          {'server': 'https://b.example', 'token': '', 'name': '乙'},
        ],
      }),
    });
    await Store.i.load();
    expect(Store.i.server, 'https://a.example', reason: '前提：上一回连的是 a');
    Store.i.wantRemote = true; // 停在「远端」那一页
    await t.pumpWidget(const MaterialApp(home: Landing()));
    await t.pump(const Duration(milliseconds: 100));

    await t.tap(find.text(L.addServer));
    await t.pump(const Duration(milliseconds: 100));
    expect(shownServer(t), L.noServerYet, reason: '新添一台，地址栏里却已经有地址了');
    expect(find.text(L.fillIn), findsOneWidget);
    expect(find.textContaining('a.example'), findsNothing, reason: '带出了上一回连的那台');
    // 地址还没填就点「连接」：提示先填地址，不拿连接码去连别的服务器
    await t.enterText(find.byKey(const Key('code')), 'ABCD2345EFGH');
    await t.tap(find.text(L.connect));
    await t.pump(const Duration(milliseconds: 100));
    expect(find.text(L.enterServerFirst), findsOneWidget);

    // 退回去，点连接码失效的那台：输码页带的是它的地址
    await t.tap(find.text(L.skipToLocal));
    await t.pump(const Duration(milliseconds: 100));
    Store.i.wantRemote = true;
    await t.pumpWidget(const SizedBox());
    await t.pumpWidget(const MaterialApp(home: Landing()));
    await t.pump(const Duration(milliseconds: 100));
    await t.tap(find.byKey(const ValueKey('conn https://b.example')));
    await t.pump(const Duration(milliseconds: 100));
    expect(shownServer(t), 'b.example');
    expect(find.text(L.change), findsOneWidget);

    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('系统返回键：在别的标签页上按，回到「本机」；在「本机」按，提示再按一次退出', (t) async {
    t.view.physicalSize = const Size(400, 860);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    SharedPreferences.setMockInitialValues({});
    await Store.i.load();
    Store.i.wantRemote = false;
    OpeningArt.skip(); // 开场画铺着的时候，头一下是收它
    await t.pumpWidget(MaterialApp(navigatorKey: navKey, home: const Landing()));
    await t.pump(const Duration(milliseconds: 100));
    int tab() => t.widget<IndexedStack>(find.byType(IndexedStack).first).index!;
    Future<void> back() async {
      await t.binding.handlePopRoute();
      await t.pump(const Duration(milliseconds: 20));
      await t.pump(const Duration(milliseconds: 20));
    }

    expect(tab(), 3);
    await t.tap(find.text(L.tabServers));
    await t.pump(const Duration(milliseconds: 100));
    expect(tab(), 0);
    await back();
    expect(tab(), 3, reason: '返回键没反应：底下那一页把它当成自己用掉了');
    await back();
    expect(find.text(L.backAgain), findsOneWidget);

    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 5));
  });
}
