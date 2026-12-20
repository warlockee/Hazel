// 桌面版播放页：画面上叠着好几层（控制条、右侧一列、片名和它下面的「详情」），互相压着的地方点不点得到。
// 每条对应一个真出过的问题。假的播放器后端和服务器借用 slot_test.dart 里的。
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hazel/api.dart';
import 'package:hazel/desktop/player.dart';
import 'package:hazel/feed.dart';
import 'package:hazel/lang.dart';
import 'package:hazel/store.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

import 'slot_test.dart' show FakeApi, FakePlayers;

/// 数一数播放器被暂停了几次（点到画面上 = 暂停）
class CountingPlayers extends FakePlayers {
  var pauses = 0;
  @override
  Future<void> pause(int playerId) async => pauses++;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final api = FakeApi();
  final film = Film(id: 7, title: '片名', tags: const ['电影'], playPath: '/media/vfile/7/f.mkv', playDuration: 600);

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Store.i.load();
    Store.i.signedIn(api, {'nickname': 't'});
  });

  /// 真的异步（打开播放器要走本机代理）和界面的帧轮着推
  Future<void> settle(WidgetTester t, [int rounds = 3]) async {
    for (var i = 0; i < rounds; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
      await t.pump(const Duration(milliseconds: 50));
    }
  }

  Future<CountingPlayers> open(WidgetTester t, Size window) async {
    t.view.physicalSize = window;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final fake = CountingPlayers();
    VideoPlayerPlatform.instance = fake;
    await t.pumpWidget(MaterialApp(home: Scaffold(body: FeedView(api: api, films: [film], active: true))));
    for (var i = 0; i < 20 && fake.opens.isEmpty; i++) {
      await settle(t, 1);
    }
    await settle(t);
    expect(fake.opens, hasLength(1), reason: '前提：播放器打开了');
    expect(find.text(film.title), findsOneWidget, reason: '前提：片名在画面上');
    return fake;
  }

  /// 收场：把页面拆掉，等各处的定时器走完
  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await settle(t);
    await t.pump(const Duration(seconds: 1));
  }

  bool sheetOpen() => find.byType(DraggableScrollableSheet).evaluate().isNotEmpty;

  testWidgets('片名下面的「详情 ›」点得到——它就在底部控制条往上淡出的那一截底下，那一截不该接鼠标', (t) async {
    await open(t, const Size(1280, 800));
    final link = find.textContaining(L.detailsMore);
    expect(link, findsOneWidget);
    await t.tap(link, warnIfMissed: false);
    await settle(t);
    expect(sheetOpen(), isTrue, reason: '点了「详情 ›」没反应');
    await close(t);
  });

  testWidgets('窗口矮的时候，右侧一列最下面的「详情」也点得到——那一列不伸到控制条底下去', (t) async {
    await open(t, const Size(900, 400));
    final item = find.text(L.details);
    expect(item, findsOneWidget);
    await t.tap(item, warnIfMissed: false);
    await settle(t);
    expect(sheetOpen(), isTrue, reason: '点了右侧的「详情」没反应');
    await close(t);
  });

  testWidgets('放着的时候跳转：内核报的「缓冲中」一闪就过，画面中间不留转圈；真在等数据才转，数据一来当场收', (t) async {
    final fake = await open(t, const Size(1280, 800));
    final id = fake.opens.single.id;
    void buffering(bool on) => fake.events[id]!.add(VideoEvent(eventType: on ? VideoEventType.bufferingStart : VideoEventType.bufferingEnd));
    final spinner = find.byType(CircularProgressIndicator);
    expect(spinner, findsNothing, reason: '前提：放起来了，没在转圈');
    // 点进度条中间：内核先报「缓冲中」，跳转的命令回来（这时界面会重画一次），几十毫秒后画面出来、「缓冲中」收掉
    buffering(true);
    await t.pump(const Duration(milliseconds: 10));
    await t.tapAt(const Offset(640, 800 - 61));
    await t.pump(const Duration(milliseconds: 10));
    expect(fake.pos[id]!.inSeconds, inInclusiveRange(250, 350), reason: '前提：点进度条跳过去了');
    buffering(false);
    await t.pump(const Duration(milliseconds: 20));
    expect(spinner, findsNothing, reason: '画面已经在放了，转圈还挂着');
    await t.pump(const Duration(seconds: 1));
    expect(spinner, findsNothing);
    // 真在等数据（比如网络慢）：过一小会儿转起来；数据到了当场收
    buffering(true);
    await t.pump(const Duration(milliseconds: 100));
    expect(spinner, findsNothing, reason: '刚停住就转圈了：一闪就过的不该转');
    await t.pump(const Duration(milliseconds: 400));
    expect(spinner, findsOneWidget, reason: '等了半秒还没转圈');
    buffering(false);
    await t.pump(const Duration(milliseconds: 20));
    expect(spinner, findsNothing, reason: '数据到了，转圈没收');
    await close(t);
  });

  testWidgets('触控板两指往右滑 = 快进，不管系统的「自然滚动」开没开（关了的时候系统报上来的位移是反的）', (t) async {
    final fake = await open(t, const Size(1280, 800));
    final id = fake.opens.single.id;
    addTearDown(() => naturalScroll = true);
    Future<void> swipe(Offset reported) async {
      final g = TestPointer(9, PointerDeviceKind.trackpad);
      await t.sendEventToBinding(g.panZoomStart(const Offset(640, 300)));
      await t.sendEventToBinding(g.panZoomUpdate(const Offset(640, 300), pan: reported));
      await t.sendEventToBinding(g.panZoomEnd());
      await t.pump(const Duration(milliseconds: 300));   // 隔开，算新的一次手势
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 250)));
    }

    fake.pos[id] = const Duration(seconds: 100);
    naturalScroll = true;
    await swipe(const Offset(60, 0));    // 手指往右，系统照实报
    final a = fake.pos[id]!.inSeconds;
    expect(a, greaterThan(100), reason: '自然滚动开着：往右滑没快进');
    naturalScroll = false;
    await swipe(const Offset(-60, 0));   // 手指还是往右，系统报的是反的
    expect(fake.pos[id]!.inSeconds, greaterThan(a), reason: '自然滚动关了：往右滑成了快退');
    expect(fingerMove(const Offset(0, 10)), const Offset(0, -10), reason: '上下也一起跟手指');
    await close(t);
  });

  testWidgets('点在控制条上按钮之间的空当不会暂停；点画面才暂停', (t) async {
    final fake = await open(t, const Size(1280, 800));
    final n = fake.pauses;
    // 时间和右边那几个按钮之间的空当（控制条那一排在离底边 8～48 的地方）
    await t.tapAt(const Offset(640, 800 - 28));
    await settle(t, 1);
    expect(fake.pauses, n, reason: '点在控制条的空当上，漏到下面的画面去了');
    // 进度条上面那一截淡出的底色现在不接鼠标了：那儿没有别的东西时点下去算点画面
    await t.tapAt(const Offset(640, 400));
    await settle(t, 1);
    expect(fake.pauses, n + 1, reason: '点画面没暂停——那上面的检查就说明不了什么');
    await close(t);
  });
}
