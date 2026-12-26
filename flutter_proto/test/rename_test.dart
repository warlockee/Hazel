// 本机视频改名：改的是真文件、字幕跟着走、看到哪不丢；「照片」里的只在 Hazel 里显示；重名、取消、不能用的符号。
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hazel/api.dart';
import 'package:hazel/desktop/theme.dart';
import 'package:hazel/feed.dart';
import 'package:hazel/lang.dart';
import 'package:hazel/local.dart';
import 'package:hazel/movefile.dart';
import 'package:hazel/native.dart';
import 'package:hazel/openfile.dart' show videoExts;
import 'package:hazel/rename.dart';
import 'package:hazel/store.dart';
import 'package:hazel/ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

import 'slot_test.dart' show FakeApi, FakePlayers;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final desk = isDesktop, real = Native.renameVideo;
  late FakePlayers players;
  final asked = <(String, String)>[];

  setUp(() async {
    asked.clear();
    SharedPreferences.setMockInitialValues({});
    await Store.i.load();
    Store.i.names.clear();
    Store.i.seenGestureHint();
    VideoPlayerPlatform.instance = players = FakePlayers();
  });
  tearDown(() {
    isDesktop = desk;
    Native.renameVideo = real;
    Native.hasLibrary = false;
  });

  Future<void> settle(WidgetTester t, [int rounds = 12]) async {
    for (var i = 0; i < rounds; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await t.pump(const Duration(milliseconds: 60));
    }
  }

  void size(WidgetTester t, Size s) {
    t.view.physicalSize = s;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await settle(t, 3);
    await t.pump(const Duration(seconds: 5));
  }

  final field = find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField));
  bool canSave(WidgetTester t) => t.widget<FilledButton>(find.widgetWithText(FilledButton, L.save)).onPressed != null;

  test('扩展名分得开', () {
    expect(splitName('湖边 第二天.mp4'), ('湖边 第二天', '.mp4'));
    expect(splitName('A.B.2025.mkv'), ('A.B.2025', '.mkv'));
    expect(splitName('旅行.3gp'), ('旅行', '.3gp'));
    expect(splitName('旅行 2025.12'), ('旅行 2025.12', ''));
    expect(splitName('.mkv'), ('.mkv', ''));
  });

  group('真文件', () {
    late Directory d;
    setUp(() => d = Directory.systemTemp.createTempSync('hazel-rename'));
    tearDown(() => d.deleteSync(recursive: true));
    void put(List<String> n) => [for (final x in n) File('${d.path}/$x').writeAsStringSync(x)];
    List<String> ls() => [for (final e in d.listSync()) e.uri.pathSegments.last]..sort();

    test('旁边的字幕跟着走，别的片子的不动', () async {
      put(['片.mkv', '片.srt', '片.zh.ass', '片.2.mkv', '片.2.srt', '片.txt', '片头.srt']);
      final to = await moveFile(File('${d.path}/片.mkv'), '新 名字?#%.mkv'.replaceAll('?', ''), videos: videoExts);
      expect(to.readAsStringSync(), '片.mkv');
      expect(ls(), ['新 名字#%.mkv', '新 名字#%.srt', '新 名字#%.zh.ass', '片.2.mkv', '片.2.srt', '片.txt', '片头.srt']..sort());
      expect(File(Uri.parse(to.uri.toString()).toFilePath()).existsSync(), isTrue, reason: '地址里的 # % 转得回来');
    });

    test('有同名的不覆盖；两部片共用一份字幕的，字幕留在原处', () async {
      put(['a.mkv', 'a.mp4', 'a.srt', 'b.mkv']);
      await expectLater(moveFile(File('${d.path}/a.mkv'), 'b.mkv', videos: videoExts), throwsA(isA<NameTaken>()));
      expect(File('${d.path}/b.mkv').readAsStringSync(), 'b.mkv');
      await moveFile(File('${d.path}/a.mkv'), 'c.mkv', videos: videoExts);
      expect(ls(), ['a.mp4', 'a.srt', 'b.mkv', 'c.mkv']);
    });

    test('不见了的文件报错', () => expectLater(moveFile(File('${d.path}/没有.mkv'), 'c.mkv', videos: videoExts), throwsA(isA<FileSystemException>())));
  });

  for (final (name, phone, box) in [('手机', true, const Size(390, 844)), ('电脑', false, const Size(1200, 800))]) {
    testWidgets('$name：边看边改，不重新打开，看到哪记在新名字上', (t) async {
      isDesktop = !phone;
      size(t, box);
      Native.renameVideo = (uri, n) async {
        asked.add((uri, n));
        if (n == '占了.mkv') throw NameTaken();
        if (n == '取消.mkv') return null;
        return ('file:///v/new.mkv', n);
      };
      final f = Film.local('file:///v/old.mkv', 'old.mkv');
      Store.i.saveLocal(f.localUri!, f.title, 60, 600);
      await t.pumpWidget(MaterialApp(navigatorKey: navKey, home: const Text('列表')));
      navKey.currentState!.push(MaterialPageRoute<void>(builder: (_) => PlayerPage(api: FakeApi(), films: [f], index: 0, title: '')));
      await settle(t);
      final opens = players.opens.length;

      if (phone) {
        await t.tap(find.text(L.more));
        await settle(t);
        await t.tap(find.text(L.renameVideo));
      } else {
        await t.sendKeyEvent(LogicalKeyboardKey.f2);
      }
      await settle(t);
      expect(t.widget<TextField>(field).controller!.text, 'old');
      expect(canSave(t), isFalse, reason: '没改');
      for (final bad in ['a/b', 'a?', '.a', '  ']) {
        await t.enterText(field, bad);
        await t.pump();
        expect(canSave(t), isFalse, reason: bad);
      }
      for (final (n, says) in [('占了', L.renameTaken), ('取消', null)]) {
        await t.enterText(field, n);
        await t.testTextInput.receiveAction(TextInputAction.done);
        await settle(t, 3);
        expect(find.byType(AlertDialog), findsOneWidget);
        if (says != null) expect(find.text(says), findsOneWidget);
      }
      await t.enterText(field, ' 新名字 ');
      await t.testTextInput.receiveAction(TextInputAction.done);
      await settle(t);
      expect(asked.last, ('file:///v/old.mkv', '新名字.mkv'));
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('新名字.mkv'), findsWidgets);
      expect(find.text('old.mkv'), findsNothing);
      expect(players.opens.length, opens, reason: '照样放着，没重新打开');
      await close(t);
      expect(Store.i.locals.map((l) => (l.uri, l.title)), [('file:///v/new.mkv', '新名字.mkv')]);
    });
  }

  testWidgets('列表：只挑一部才能改；「照片」里的只在 Hazel 里显示，清空就变回来', (t) async {
    isDesktop = false;
    Native.hasLibrary = true;
    size(t, const Size(390, 844));
    final m = t.binding.defaultBinaryMessenger;
    const ch = MethodChannel('hazel/native');
    m.setMockMethodCallHandler(ch, (c) async => c.method == 'localVideos'
        ? [for (var i = 1; i <= 3; i++) {'id': i, 'uri': 'ph://$i', 'duration': 60000}]
        : c.method == 'videoCard' ? <String, Object>{'name': 'IMG_${'${(c.arguments as Map)['uri']}'.split('/').last}.MOV', 'size': 1 << 20} : null);
    addTearDown(() => m.setMockMethodCallHandler(ch, null));
    Native.renameVideo = (_, _) => fail('「照片」里的不该去改文件');
    await t.pumpWidget(MaterialApp(navigatorKey: navKey, home: const LocalHome()));
    await settle(t);
    Finder button() => find.widgetWithText(TextButton, L.renameVideo);
    await t.longPress(find.text('IMG_1.MOV'));
    await settle(t, 3);
    await t.tap(find.text('IMG_2.MOV'));
    await settle(t, 3);
    expect(t.widget<TextButton>(button()).onPressed, isNull);
    await t.tap(find.text('IMG_2.MOV'));
    await settle(t, 3);
    await t.tap(button());
    await settle(t);
    expect(find.text(L.renamePhoto), findsOneWidget);
    await t.enterText(field, 'v1.5 外婆?');
    await t.pump();
    await t.tap(find.text(L.save));
    await settle(t);
    expect(find.text('v1.5 外婆?'), findsOneWidget);
    expect(find.text(L.selectVideos), findsOneWidget, reason: '改完回到平常的样子');
    expect(Store.i.names, {'ph://1': 'v1.5 外婆?'});

    await t.longPress(find.text('v1.5 外婆?'));
    await settle(t, 3);
    await t.tap(button());
    await settle(t);
    expect(t.widget<TextField>(field).controller!.text, 'v1.5 外婆?');
    await t.enterText(field, '');
    await t.pump();
    await t.tap(find.text(L.save));
    await settle(t);
    expect(find.text('IMG_1.MOV'), findsOneWidget);
    expect(Store.i.names, isEmpty);
    await close(t);
  });

  testWidgets('字调到两倍大、屏幕又窄，底下那条也放得下', (t) async {
    isDesktop = false;
    Native.hasLibrary = true;
    size(t, const Size(340, 740));
    t.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    final m = t.binding.defaultBinaryMessenger;
    const ch = MethodChannel('hazel/native');
    m.setMockMethodCallHandler(ch, (c) async => c.method == 'localVideos' ? [{'id': 1, 'uri': 'content://media/1', 'name': 'a.mp4', 'duration': 60000, 'size': 1 << 31}] : c.method == 'videoCard' ? <String, Object>{} : null);
    addTearDown(() => m.setMockMethodCallHandler(ch, null));
    await t.pumpWidget(MaterialApp(navigatorKey: navKey, home: const LocalHome()));
    await settle(t);
    await t.longPress(find.text('a.mp4'));
    await settle(t, 3);
    expect(t.takeException(), isNull);
    expect(t.getRect(find.widgetWithText(FilledButton, L.delete)).right, lessThanOrEqualTo(330));
    await close(t);
  });
}
