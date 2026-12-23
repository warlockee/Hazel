// 桌面版播放页：画面上叠着好几层（控制条、右侧一列、片名），互相压着的地方点不点得到。
// 每条对应一个真出过的问题。假的播放器后端和服务器借用 slot_test.dart 里的。
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hazel/api.dart';
import 'package:hazel/desktop/player.dart';
import 'package:hazel/desktop/state.dart';
import 'package:hazel/details.dart';
import 'package:hazel/feed.dart';
import 'package:hazel/lang.dart';
import 'package:hazel/store.dart';
import 'package:hazel/share.dart';
import 'package:hazel/subtitles.dart';
import 'package:hazel/ui.dart';
import 'package:media_kit/media_kit.dart' show SubtitleTrack;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player/video_player.dart' show VideoPlayer;
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

import 'slot_test.dart' show FakeApi, FakePlayers;

/// 数一数播放器被暂停了几次（点到画面上 = 暂停）
class CountingPlayers extends FakePlayers {
  var pauses = 0;
  @override
  Future<void> pause(int playerId) async => pauses++;
}

/// 相关推荐只有一部
class _RelApi extends FakeApi {
  _RelApi(this.other);
  final Film other;
  @override
  Future<List<Film>> related(int id) async => id == other.id ? [] : [other];
  @override
  Future<Film> detail(int id) async => throw 'x';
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

  Future<CountingPlayers> open(WidgetTester t, Size window, [Film? which]) async {
    final f = which ?? film;
    t.view.physicalSize = window;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final fake = CountingPlayers();
    VideoPlayerPlatform.instance = fake;
    await t.pumpWidget(MaterialApp(home: Scaffold(body: FeedView(api: api, films: [f], active: true))));
    for (var i = 0; i < 20 && fake.opens.isEmpty; i++) {
      await settle(t, 1);
    }
    await settle(t);
    expect(fake.opens, hasLength(1), reason: '前提：播放器打开了');
    expect(find.text(f.title), findsOneWidget, reason: '前提：片名在画面上');
    return fake;
  }

  /// 收场：把页面拆掉，等各处的定时器走完
  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await settle(t);
    await t.pump(const Duration(seconds: 1));
  }

  bool sheetOpen() => find.byType(DetailsPanel).evaluate().isNotEmpty;

  testWidgets('右侧一列：收藏、相关、AB 循环、更多，从上到下就这四个；窗口矮的时候也都点得到（不伸到控制条底下去）', (t) async {
    for (final window in const [Size(1280, 800), Size(900, 400)]) {
      await open(t, window);
      final y = [for (final l in [L.favorite, L.related, L.abLoop, L.more]) t.getCenter(find.text(l)).dy];
      expect(y, [...y]..sort(), reason: '顺序不对');
      expect(find.text(L.subtitles), findsNothing, reason: '字幕在「更多」里');

      // AB 循环：按一下设 A，按钮上的字跟着变
      await t.tap(find.text(L.abLoop), warnIfMissed: false);
      await settle(t);
      expect(find.text(L.abSetB), findsOneWidget, reason: '点了「AB 循环」没反应');

      await t.tap(find.text(L.more), warnIfMissed: false);
      await settle(t, 8);
      expect(find.text(L.lockControls), findsOneWidget, reason: '点了「更多」没反应');
      await t.tapAt(const Offset(5, 5));
      await settle(t, 8);

      await t.tap(find.text(L.related), warnIfMissed: false);
      await settle(t);
      expect(sheetOpen(), isTrue, reason: '点了「相关」没反应');
      await close(t);
    }
  });

  testWidgets('服务器支持分享：多一个「分享」，排在「相关」后面；窗口矮也点得到，点了选有效期、生成链接', (t) async {
    Share.set(api, true);
    addTearDown(() => Share.set(api, false));
    for (final window in const [Size(1280, 800), Size(900, 400)]) {
      await open(t, window);
      final y = [for (final l in [L.favorite, L.related, L.share, L.abLoop, L.more]) t.getCenter(find.text(l)).dy];
      expect(y, [...y]..sort(), reason: '顺序不对');
      expect(t.takeException(), isNull);
      await t.tap(find.text(L.share), warnIfMissed: false);
      await settle(t, 8);
      expect(find.text(L.nDays(7)), findsOneWidget);
      expect(find.text(L.shareMake), findsOneWidget);
      await close(t);
    }
  });

  testWidgets('「更多」里：字幕排第一，写着现在的模式；点了打开字幕菜单', (t) async {
    final subs = Subs(api, 7, 0);
    await settle(t);
    subs.caps = const {}; // 服务器支持字幕
    final slot = Slot(api, film);
    await t.pumpWidget(MaterialApp(home: Builder(builder: (c) => TextButton(onPressed: () => showMoreMenu(c, slot, subs, onLock: () {}, onLandscape: () {}), child: const Text('开')))));
    await t.tap(find.text('开'));
    await settle(t, 8);
    final y = [for (final l in [L.subtitles, L.lockControls, L.landscape]) t.getCenter(find.text(l)).dy];
    expect(y, [...y]..sort());
    await t.tap(find.text(L.subtitles));
    await settle(t, 8);
    expect(find.text(L.lockControls), findsNothing, reason: '「更多」该收起来了');
    expect(find.byType(BottomSheet), findsOneWidget, reason: '字幕菜单没打开');
    await close(t);
  });

  testWidgets('控件显示着的时候，字幕在片名上面，不叠在一起；片名两行也一样', (t) async {
    for (final title in ['片名', '很长的片名' * 40]) {
      await open(t, const Size(1280, 800), Film(id: 7, title: title, tags: const ['电影'], playPath: '/media/vfile/7/f.mkv', playDuration: 600));
      final slot = t.state<DeskFeedState>(find.byType(FeedView)).slot!;
      slot.subTracks = [SubtitleTrack('1', null, null)];
      slot.preferEmb = true;
      slot.embSub.value = '一句字幕';
      // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
      slot.notifyListeners();
      await settle(t);
      expect(t.getRect(find.text('一句字幕')).bottom, lessThanOrEqualTo(t.getRect(find.text(title)).top));
      await close(t);
    }
  });

  testWidgets('边看边挑：详情从右边推出来，画面让到左边、不停；点推荐就地换片，面板留着；Esc 收起，片库抽屉放回来', (t) async {
    t.view.physicalSize = const Size(1280, 800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final fake = CountingPlayers();
    VideoPlayerPlatform.instance = fake;
    deskDrawer.value = true;
    final picked = <Film>[];
    final other = Film(id: 8, title: '另一部', playPath: '/media/vfile/8/f.mkv', playDuration: 600);
    var films = [film];
    final ctl = FeedController();
    late StateSetter set;
    await t.pumpWidget(MaterialApp(home: Scaffold(body: StatefulBuilder(builder: (_, s) {
      set = s;
      return FeedView(api: _RelApi(other), films: films, active: true, controller: ctl, onPick: picked.add);
    }))));
    for (var i = 0; i < 20 && fake.opens.isEmpty; i++) {
      await settle(t, 1);
    }
    await settle(t);
    final wide = t.getSize(find.byType(VideoPlayer)).width, n = fake.pauses;
    await t.tap(find.text(L.related));
    await settle(t, 8);
    final panel = t.getRect(find.byType(DetailsPanel)), video = t.getRect(find.byType(VideoPlayer));
    expect(video.right, lessThanOrEqualTo(panel.left), reason: '面板盖住了画面');
    expect(video.width, lessThan(wide));
    expect(fake.pauses, n, reason: '打开详情把片子停了');
    expect(deskDrawer.value, isFalse, reason: '片库抽屉和面板占同一个位置');
    await t.tap(find.text('另一部'));
    expect(picked.single.id, 8);
    // 外面照约定插到后面、翻过去
    set(() => films = [film, other]);
    await t.pump();
    ctl.jumpToIndex(1);
    await settle(t, 8);
    expect(t.widget<DetailsPanel>(find.byType(DetailsPanel)).film.id, 8, reason: '面板跟着换成新的这部');
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(t, 8);
    expect(sheetOpen(), isFalse);
    expect(deskDrawer.value, isTrue, reason: '关掉以后片库抽屉没放回来');
    await close(t);
  });

  testWidgets('窗口不宽也不盖画面：面板收窄，画面让到左边，底下的按钮放得下', (t) async {
    for (final w in const [698.0, 640.0, 900.0]) {
      await open(t, Size(w, 656));
      await t.tap(find.text(L.related));
      await settle(t, 8);
      final panel = t.getRect(find.byType(DetailsPanel)), video = t.getRect(find.byType(VideoPlayer));
      expect(video.right, lessThanOrEqualTo(panel.left), reason: '窗口 $w：面板盖住了画面');
      expect(t.takeException(), isNull, reason: '窗口 $w：有东西放不下');
      final m = await t.createGesture(kind: PointerDeviceKind.mouse);
      await m.addPointer(location: Offset.zero);
      await m.moveTo(t.getCenter(find.byWidgetPredicate((x) => x is Icon && [Icons.volume_up_rounded, Icons.volume_off_rounded, Icons.volume_down_rounded].contains(x.icon))));
      await settle(t, 8);
      expect(t.takeException(), isNull, reason: '窗口 $w：音量条滑出来以后放不下');
      await m.removePointer();
      await close(t);
    }
  });

  testWidgets('竖屏的面板：不放当前这部的封面；按住往下拖、列表在顶上再往下拉，都是在收它', (t) async {
    t.view.physicalSize = const Size(390, 560);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final cur = Film(id: 7, title: '片名', cover: 'http://media.test/7.jpg'), other = Film(id: 8, title: '另一部', cover: 'http://media.test/8.jpg');
    var dy = 0.0, ends = 0;
    await t.pumpWidget(MaterialApp(home: Scaffold(body: DetailsPanel(api: _RelApi(other), film: cur, onPick: (_) {}, onClose: () {}, onDrag: (d) => dy += d, onDragEnd: (_) => ends++))));
    await settle(t);
    expect([for (final c in t.widgetList<Cover>(find.byType(Cover))) c.url], [other.cover], reason: '正在放的就在旁边，不用再放它的封面');
    await t.drag(find.text('片名'), const Offset(0, 120));
    await settle(t);
    expect(dy, greaterThan(80));
    expect(ends, 1);
    dy = 0;
    await t.drag(find.text('另一部'), const Offset(0, 120));
    await settle(t);
    expect(dy, greaterThan(60), reason: '列表在顶上往下拉，面板没跟着走');
    expect(ends, 2);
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
