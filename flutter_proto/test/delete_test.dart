// 从本机删视频：边看边删（删完接着放下一部，最后一部删完就回去）；没点头不删；列表里挑几部一起删。
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hazel/api.dart';
import 'package:hazel/delete.dart';
import 'package:hazel/desktop/theme.dart';
import 'package:hazel/feed.dart';
import 'package:hazel/lang.dart';
import 'package:hazel/local.dart';
import 'package:hazel/native.dart';
import 'package:hazel/store.dart';
import 'package:hazel/ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

import 'slot_test.dart' show FakeApi, FakePlayers;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final a = Film.local('file:///v/a.mkv', 'a.mkv'), b = Film.local('file:///v/b.mkv', 'b.mkv');
  final done = <List<String>>[];
  final desk = isDesktop, real = Native.deleteVideos;

  setUp(() async {
    done.clear();
    SharedPreferences.setMockInitialValues({});
    await Store.i.load();
    Store.i.seenGestureHint();
    VideoPlayerPlatform.instance = FakePlayers();
    // 系统不问的那一种：先问，点了头才删
    Native.deleteVideos = (uris, ask) async {
      if (!await ask()) return const [];
      done.add(uris);
      return uris;
    };
  });
  tearDown(() {
    isDesktop = desk;
    Native.deleteVideos = real;
    Native.hasLibrary = false;
  });

  Future<void> settle(WidgetTester t, [int rounds = 12]) async {
    for (var i = 0; i < rounds; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await t.pump(const Duration(milliseconds: 60));
    }
  }

  Future<void> open(WidgetTester t, List<Film> films, Size size) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(navigatorKey: navKey, home: const Text('列表')));
    navKey.currentState!.push(MaterialPageRoute<void>(builder: (_) => PlayerPage(api: FakeApi(), films: films, index: 0, title: '')));
    await settle(t);
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await settle(t, 3);
    await t.pump(const Duration(seconds: 5));
  }

  for (final (name, phone, size) in [('手机', true, const Size(390, 844)), ('电脑', false, const Size(1200, 800))]) {
    testWidgets('$name：边看边删，取消不删；删了接着放下一部，最后一部删完回到列表', (t) async {
      isDesktop = !phone;
      Store.i.saveLocal(a.localUri!, a.title, 60, 600);
      await open(t, [a, b], size);
      expect(find.text('a.mkv'), findsWidgets);

      await t.tap(find.text(L.delete));
      await settle(t);
      expect(find.text(L.deleteOneTitle), findsOneWidget);
      await t.tap(find.text(L.cancel));
      await settle(t);
      expect(done, isEmpty);
      expect(find.text('a.mkv'), findsWidgets, reason: '没点头，还是这部');

      await t.tap(find.text(L.delete));
      await settle(t);
      await t.tap(find.widgetWithText(FilledButton, L.delete));
      await settle(t);
      expect(done, [[a.localUri]]);
      expect(find.text('a.mkv'), findsNothing);
      expect(find.text('b.mkv'), findsWidgets, reason: '下一部接上来');
      expect(Store.i.locals.map((l) => l.uri), isNot(contains(a.localUri)), reason: '「最近播放」里也没了，播放器收尾时也没再记回去');

      if (phone) {
        await t.tap(find.text(L.delete));
      } else {
        await t.sendKeyEvent(LogicalKeyboardKey.delete);
      }
      await settle(t);
      await t.tap(find.widgetWithText(FilledButton, L.delete));
      await settle(t);
      expect(find.text('列表'), findsOneWidget, reason: '没有下一部了：回去');
      expect(t.takeException(), isNull);
      await close(t);
      expect(Store.i.locals, isEmpty);
    });
  }

  test('网址、分享来的没有删除', () {
    expect(LocalVideos.canDelete(a), isTrue);
    expect(LocalVideos.canDelete(Film.local('https://x.example/a.mp4', 'a')), isFalse);
    expect(LocalVideos.canDelete(Film(id: 3, title: '片库里的')), isFalse);
  });

  testWidgets('列表里长按挑几部一起删；返回键先退出挑选', (t) async {
    isDesktop = false;
    Native.hasLibrary = true;
    t.view.physicalSize = const Size(390, 844);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final m = t.binding.defaultBinaryMessenger;
    const ch = MethodChannel('hazel/native');
    m.setMockMethodCallHandler(ch, (c) async => c.method == 'localVideos'
        ? [for (var i = 1; i <= 4; i++) {'id': i, 'uri': 'content://media/$i', 'name': '片$i.mp4', 'duration': 60000, 'size': 1 << 20, 'folder': 'Movies'}]
        : c.method == 'videoCard' ? <String, Object>{} : null);
    addTearDown(() => m.setMockMethodCallHandler(ch, null));
    await t.pumpWidget(MaterialApp(navigatorKey: navKey, home: const LocalHome()));
    await settle(t);
    await t.longPress(find.text('片1.mp4'));
    await settle(t, 3);
    await t.tap(find.text('片3.mp4'));
    await settle(t, 3);
    expect(find.textContaining(L.selectedVideos(2)), findsOneWidget);
    expect(find.textContaining('2 MB'), findsOneWidget);

    await t.binding.handlePopRoute();
    await settle(t, 3);
    expect(find.textContaining(L.selectedVideos(2)), findsNothing);
    expect(find.byType(LocalHome), findsOneWidget);

    await t.tap(find.text(L.selectVideos));
    await settle(t, 3);
    await t.tap(find.text('片1.mp4'));
    await t.tap(find.text('片3.mp4'));
    await settle(t, 3);
    await t.tap(find.widgetWithText(FilledButton, L.delete));
    await settle(t);
    expect(find.text(L.deleteManyTitle(2)), findsOneWidget);
    await t.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text(L.delete)));
    await settle(t);
    expect(done, [['content://media/1', 'content://media/3']]);
    expect(find.text('片1.mp4'), findsNothing);
    expect(find.text('片2.mp4'), findsOneWidget);
    expect(find.text(L.selectVideos), findsOneWidget, reason: '删完回到平常的样子');
    await close(t);
  });
}
