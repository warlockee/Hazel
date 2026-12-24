// 上下划的顺序：后一部可能已经露出来了，除非人自己动了队列 / 点了片，后面的片不许换位置。
import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hazel/api.dart';
import 'package:hazel/desktop/theme.dart' show isDesktop;
import 'package:hazel/feed.dart';
import 'package:hazel/feedorder.dart';
import 'package:hazel/home.dart';
import 'package:hazel/store.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

import 'slot_test.dart' show FakeApi, FakePlayers;

Film film(int i) => Film(id: i, title: '片 $i', playPath: '/media/vfile/$i/f.mkv', playDuration: 600);
List<Film> films(int a, int b) => [for (var i = a; i <= b; i++) film(i)];
List<int> ids(List<Film> l) => [for (final f in l) f.id];

/// 每页 8 部，第 2 页要等测试放行才到
class PagedApi extends FakeApi {
  final second = Completer<void>();
  var asked2 = 0;
  @override
  Future<Paged> videos(int page, {int size = 30, int? seed}) async {
    if (page == 2) {
      asked2++;
      await second.future;
    }
    return Paged(films(page * 8 - 7, page * 8), 2);
  }

  @override
  Future<Map> libraryStatus() async => {'version': 1, 'count': 16};
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('规则', () {
    late FeedOrder o;
    setUp(() => o = FeedOrder()
      ..start(films(1, 6))
      ..recompose(const []));

    test('补一页只接在最后，重复的不再加', () {
      o.moveTo(1);
      expect(o.append(films(5, 9)), 3);
      expect(ids(o.shown), [1, 2, 3, 4, 5, 6, 7, 8, 9]);
    });

    test('往回划再往下划还是原来那几部，中间补片、加队列都不丢', () {
      for (var i = 1; i <= 4; i++) {
        o.moveTo(i);
      }
      o
        ..moveTo(3)
        ..moveTo(2);
      expect(o.recompose(const []), isFalse, reason: '什么都没变，不许动');
      o.append(films(7, 8));
      expect(ids(o.shown), [1, 2, 3, 4, 5, 6, 7, 8]);
      o.recompose([film(20)]);
      expect(ids(o.shown), [1, 2, 3, 20, 4, 5, 6, 7, 8], reason: '人加的待播排在紧后面，其余顺序不变');
      o.moveTo(3);
      expect(o.recompose(const []), isFalse, reason: '放到它、出队：后面不动');
    });

    test('片库删了片：只拿掉删掉的，当前和前面的、队列里的不动', () {
      o
        ..moveTo(1)
        ..recompose([film(20)])
        ..prune({3, 5, 6}, [film(20)]);
      expect(ids(o.shown), [1, 2, 20, 3, 5, 6]);
    });

    test('随便划、随便补片：已有的片相对顺序永远不变', () {
      final r = Random(7);
      var next = 7;
      for (var n = 0; n < 2000; n++) {
        final before = ids(o.shown);
        switch (r.nextInt(4)) {
          case 0:
            o.append(films(next, next += r.nextInt(3)));
            next++;
          case 1:
            if (o.cur > 0) o.moveTo(o.cur - 1);
          case 2:
            if (o.cur + 1 < o.shown.length) o.moveTo(o.cur + 1);
          case 3:
            o.recompose(const []);
        }
        expect(ids(o.shown).take(before.length), before);
      }
    });
  });

  testWidgets('手机首页：正划到一半时下一页到了，露出来的那部和后面的顺序都不变', (t) async {
    isDesktop = false;
    addTearDown(() => isDesktop = true);
    t.view.physicalSize = const Size(400, 800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    SharedPreferences.setMockInitialValues({});
    await Store.i.load();
    final api = PagedApi();
    Store.i.signedIn(api, {'nickname': 't'});
    VideoPlayerPlatform.instance = FakePlayers();
    Future<void> settle([int n = 8]) async {
      for (var i = 0; i < n; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await t.pump(const Duration(milliseconds: 60));
      }
    }

    await t.pumpWidget(MaterialApp(home: Scaffold(body: HomePage(api: api, active: true, bottomInset: 0, onSearch: () {}, controller: HomeController()))));
    await settle();
    List<int> now() => ids(t.widget<FeedView>(find.byType(FeedView)).films);
    int page() => t.widget<PageView>(find.byType(PageView)).controller!.page!.round();
    Future<void> swipe(double dy) async {
      await t.fling(find.byType(PageView), Offset(0, dy), 1500);
      await settle(10);
    }

    expect(now(), [1, 2, 3, 4, 5, 6, 7, 8]);
    for (var i = 0; i < 5; i++) {
      await swipe(-300);
    }
    expect(page(), 5);
    expect(api.asked2, 1, reason: '前提：快到头了，去要下一页了');

    // 往回划一部，再往下划到一半（第 6 部露出来了），这时下一页到货
    await swipe(300);
    expect(page(), 4);
    final g = await t.startGesture(t.getCenter(find.byType(PageView)));
    await g.moveBy(const Offset(0, -30));
    await g.moveBy(const Offset(0, -120));
    await t.pump();
    expect(find.byKey(const ValueKey(6)), findsOneWidget, reason: '前提：下一部已经露出来了');
    api.second.complete();
    await settle();
    expect(now(), [for (var i = 1; i <= 16; i++) i]);
    expect(find.byKey(const ValueKey(6)), findsOneWidget);
    await g.up();
    await settle();

    await t.pumpWidget(const SizedBox());
    await settle();
    await t.pump(const Duration(seconds: 5));
  });
}
