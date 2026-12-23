// 分享链接在 App 里直接放：认链接、签名、问地址的每一步、从外面点进来。牵线服务和那台服务器是假的（一个本机 http 服务器）。
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hazel/api.dart';
import 'package:hazel/desktop/player.dart';
import 'package:hazel/feed.dart';
import 'package:hazel/invite.dart';
import 'package:hazel/lang.dart';
import 'package:hazel/links.dart';
import 'package:hazel/main.dart';
import 'package:hazel/native.dart';
import 'package:hazel/openfile.dart';
import 'package:hazel/search.dart';
import 'package:hazel/share.dart';
import 'package:hazel/sharelink.dart';
import 'package:hazel/store.dart';
import 'package:hazel/ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player/video_player.dart' show VideoPlayer;
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

import 'slot_test.dart' show FakeApi, FakePlayers;

const code = 'srv234567aAb3ZAbCdEf012345', secret = 'AbCdEf012345';
const link = 'https://hazel.direct/s/#$code';
final fp = ('srv234567a' * 6).substring(0, 52), device = 'a' * 52;

/// 牵线服务（/web）和分享的人那台服务器（/k/…），一个端口都管
class FakeShare {
  late HttpServer srv;
  final asked = <String>[]; // 路径 + 参数
  final langs = <String?>[];
  Map who = {}; // 收到的 who
  String? err; // 牵线服务回的错
  bool forge = false; // 回话的签名是假的
  String answerFp = fp;
  Map open = {'state': 'ok', 'title': '那部片', 'by': '小明', 'from': 0, 'expires': 1};
  Map play = {'kind': 'file', 'url': '/k/s-Ab3Z-$secret/media/vfile/1/f.mkv', 'duration': 600};
  int guest = 200;

  String get base => 'http://127.0.0.1:${srv.port}';
  Future<void> start() async {
    srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    srv.listen((q) async {
      asked.add('${q.uri}');
      langs.add(q.headers.value('accept-language'));
      final Object? out;
      if (q.uri.path == '/web') {
        who = jsonDecode(await utf8.decodeStream(q)) as Map;
        final hints = ['203.0.113.7:17681', '192.168.1.5:17681'];
        out = err != null
            ? {'err': err}
            : {'fp': answerFp, 'hints': hints, 'mac': forge ? '0' * 64 : ShareLink.parse(link)!.answerMac('${who['mac']}', answerFp, hints)};
      } else if (q.uri.path.endsWith('/open')) {
        q.response.statusCode = guest;
        out = {'status': 1, 'data': open};
      } else if (q.uri.path.endsWith('/play')) {
        q.response.statusCode = guest;
        out = play.containsKey('msg') ? {'status': 0, ...play} : {'status': 1, 'data': play};
      } else {
        q.response.statusCode = 404;
        out = null;
      }
      q.response.write(jsonEncode(out));
      await q.response.close();
    });
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null; // 测试框架默认把 http 都拦成 400
  final share = ShareLink.parse(link)!;

  group('认链接', () {
    test('各种写法都认，规整成同一条', () {
      for (final s in [
        link,
        'http://hazel.direct/s#$code',
        'https://www.hazel.direct/s/#$code',
        'https://get.hazel.direct/s/?lang=en#$code',
        'hazel.direct/s/#$code',
        'HTTPS://Hazel.Direct/s/#$code',
        '《片名》 $link',
        '看这个$link，今晚一起',
        '$link\n第二行',
        'https://hazel.direct/s/%23$code',
        'hazel://play#$code',
        'hazel://play/#$code',
        'https://hazel.direct/s/web#$code',
        'https://get.hazel.direct/s/web/?lang=en#$code',
      ]) {
        expect(ShareLink.parse(s)?.uri, link, reason: s);
        expect(ShareLink.broken(s), isFalse, reason: s);
      }
      expect((share.fp10, share.id, share.secret), ('srv234567a', 'Ab3Z', secret));
    });
    test('不是分享链接的不认；缺了一截的说得出来', () {
      for (final s in [
        null, '', code, 'https://nothazel.direct/s/#$code', 'https://my-hazel.direct/s/#$code', 'https://hazel.direct.evil.com/s/#$code',
        'https://hazel.direct/s/library#srv234567a', 'https://hazel.direct/s/webx#$code', 'https://get.hazel.direct/join#s=x&c=ABCDEFGH2345', 'hazel://connect?c=ABCDEFGH2345', 'https://example.com/a.mp4',
      ]) {
        expect(ShareLink.parse(s), isNull, reason: '$s');
        expect(ShareLink.broken(s), isFalse, reason: '$s');
      }
      for (final s in ['https://hazel.direct/s/', 'https://hazel.direct/s/#srv23', '${link}9', link.substring(0, link.length - 1), 'https://hazel.direct/s/#SRV234567A${code.substring(10)}', 'hazel://play#x']) {
        expect(ShareLink.parse(s), isNull, reason: s);
        expect(ShareLink.broken(s), isTrue, reason: s);
      }
      expect(Invite.parse(link), isNull);
      expect(Invite.parse('hazel://play#$code'), isNull);
    });
  });

  // 固定的一组数，服务端那边（net/cmd/hazel-net/web/who.go）可以拿去对。期望值是另用 Python 的 hmac 算的
  test('签名对得上固定的一组数', () {
    const sid = '000102030405060708090a0b0c0d0e0f';
    final m = share.whoMac(sid, device);
    expect(m, '49adf76f4bd520efa5b09b51b099ff7296e43c16a259992c748758a5ae038c6b');
    expect(share.answerMac(m, fp, ['203.0.113.7:17681', '192.168.1.5:17681']), '0a1e237f85c9b4e549379184d29dfd265562b974dc42b8fce32b8e79d64bf897');
    expect(share.answerMac(m, fp, []), '4749bf67d78a0583309bec81b21286de9591541d3b20ddd4cc01b972f33d5969');
    expect(ShareLink.guestId(device), '6c1b3dc7a706b9dc81352a6716b9c666');
  });

  test('安卓只接 /s 和 /s/：/s/web 要留给浏览器', () {
    final m = File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
    final f = RegExp(r'<intent-filter android:autoVerify="true">([\s\S]*?)</intent-filter>').allMatches(m).single[1]!;
    expect([for (final x in RegExp(r'android:path\w*="([^"]*)"').allMatches(f)) x[0]], ['android:path="/s"', 'android:path="/s/"']);
  });

  test('日志里抹掉密钥：链接、地址里的 /k/…、本机代理编进去的地址', () {
    final proxied = 'http://127.0.0.1:4567/${'x' * 24}/${base64Url.encode(utf8.encode('http://127.0.0.1:1/k/s-Ab3Z-$secret/media/vfile/1/f.mkv'))}/v.mkv';
    for (final s in ['open $link', share.webUri, 'hazel://play#$code', 'http://127.0.0.1:1/k/s-Ab3Z-$secret/media/file/1/1.mp4', 's-Ab3Z-$secret', '看 HAZEL.direct/s?lang=zh#$code']) {
      expect(hideKeys(s), isNot(contains(secret)), reason: s);
    }
    expect(hideKeys('Failed to open $proxied.'), 'Failed to open http://127.0.0.1:4567/${'x' * 24}/…/v.mkv.');
    expect(hideKeys('cut short at 12.0 of 600.0'), 'cut short at 12.0 of 600.0');
  });

  test('每种错误都有自己的话', () {
    final said = {
      'signal': L.shareWhySignal, 'offline': L.shareWhyOffline, 'old': L.shareWhyOld, 'bad': L.shareWhyOld, 'expired': L.shareWhyExpired, 'denied': L.shareWhyDenied,
      'busy': L.shareWhyBusy, 'slow': L.shareWhySlow, 'unreachable': L.shareWhyUnreachable, 'full': L.shareWhyFull, 'gone': L.shareWhyGone, '没见过的': L.shareWhyOther,
    };
    for (final e in said.entries) {
      expect(ShareError.of(e.key).msg, e.value, reason: e.key);
    }
    expect(ShareError.of('full', by: '小明').msg, contains('小明'));
    expect([for (final w in said.keys) if (ShareError.of(w).again) w], ['signal', 'offline', 'busy', 'unreachable'], reason: '只有这些过一会儿可能就好了');
  });

  late FakeShare far;
  late List<(String, List<String>)> learned;
  Future<void> setFar() async {
    far = FakeShare();
    await far.start();
    learned = [];
    ShareLink.signal = far.base;
    ShareLink.device = () => device;
    ShareLink.baseFor = (f, h) {
      learned.add((f, h));
      return far.base;
    };
  }

  Future<String> whyOf(Future<Object?> f) async {
    try {
      await f;
      return 'ok';
    } on ShareError catch (e) {
      return e.why;
    }
  }

  group('问地址', () {
    setUp(setFar);
    tearDown(() => far.srv.close(force: true));

    test('一路顺利：先问指纹，再同时问片名和播放地址', () async {
      far.open['from'] = 90;
      final r = await share.resolve();
      expect(r, (url: '${far.base}/k/s-Ab3Z-$secret/media/vfile/1/f.mkv', duration: 600.0, title: '那部片', from: 90.0));
      expect(far.who['who'], 1);
      expect((far.who['id'], far.who['device']), ('s:Ab3Z', device));
      expect(far.who['sid'], matches(RegExp(r'^[0-9a-f]{32}$')));
      expect(far.who['mac'], share.whoMac('${far.who['sid']}', device));
      expect(jsonEncode(far.who), isNot(contains(secret)), reason: '密钥不能给牵线服务');
      expect(learned.single.$1, fp);
      expect(learned.single.$2, ['203.0.113.7:17681', '192.168.1.5:17681']);
      final g = ShareLink.guestId(device);
      expect(far.asked.first, '/web?s=srv234567a');
      expect(far.asked.skip(1).toSet(), {'/k/s-Ab3Z-$secret/share/guest/open?g=$g', '/k/s-Ab3Z-$secret/share/guest/play?g=$g&raw=1'});
      expect(far.langs.skip(1).toSet(), {appLocale.languageCode});
    });

    test('回话的签名不对、指纹对不上：当链接无效，密钥哪儿也不发', () async {
      far.forge = true;
      expect(await whyOf(share.resolve()), 'denied');
      far.forge = false;
      far.answerFp = 'b' * 52; // 签名是对的，指纹不是链接里那台
      expect(await whyOf(share.resolve()), 'denied');
      expect(learned, isEmpty);
      expect(far.asked.where((a) => a.startsWith('/k/')), isEmpty);
    });

    test('牵线服务说的错、分享的状态、服务器自己说的话，都原样带回来', () async {
      for (final e in ['expired', 'denied', 'offline', 'old', 'slow']) {
        far.err = e;
        expect(await whyOf(share.resolve()), e);
      }
      far.err = null;
      for (final s in ['expired', 'full', 'gone']) {
        far.open['state'] = s;
        expect(await whyOf(share.resolve()), s);
      }
      far.open['state'] = 'ok';
      far.play = {'msg': '无法读取视频信息'};
      await expectLater(share.resolve(), throwsA(isA<ShareError>().having((e) => e.msg, 'msg', '无法读取视频信息')));
      far.guest = 403;
      expect(await whyOf(share.resolve()), 'expired');
    });

    test('播放地址不是那台服务器自己的：不放', () async {
      far.play = {'kind': 'file', 'url': '@evil.example/x.mkv', 'duration': 1};
      expect(await whyOf(share.resolve()), 'other');
    });

    test('连不上：牵线服务没回应 / 服务器连不过去 / 没带网络核心', () async {
      ShareLink.baseFor = (_, _) => 'http://127.0.0.1:9';
      expect(await whyOf(share.resolve()), 'unreachable');
      ShareLink.signal = 'http://127.0.0.1:9';
      expect(await whyOf(share.resolve()), 'signal');
      ShareLink.device = () => '';
      expect(await whyOf(share.resolve()), 'app');
    });
  });

  group('播放', () {
    late FakePlayers fake;
    final slots = <Slot>[];
    setUpAll(() async {
      SharedPreferences.setMockInitialValues({});
      await Store.i.load();
    });
    setUp(() async {
      await setFar();
      Store.i.locals = [];
      VideoPlayerPlatform.instance = fake = FakePlayers();
    });
    tearDown(() async {
      for (final s in slots) {
        s.dispose();
      }
      slots.clear();
      Slot.retryMs = 5000;
      await far.srv.close(force: true);
    });

    Future<void> until(bool Function() ok) async {
      for (var i = 0; i < 100 && !ok(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(ok(), isTrue);
    }

    Slot slot(ShareFilm f) {
      final s = Slot(FakeApi(), f);
      slots.add(s);
      s.setActive(true);
      return s;
    }

    test('没看过：从分享的人指定的地方放；看过：接着自己上次的放。记的是链接和真片名', () async {
      far.open['from'] = 590; // 离片尾很近也照样
      final a = slot(ShareFilm(share, '占位'));
      await until(() => a.ready);
      expect(fake.opens.single.at, closeTo(590, 0.01));
      expect(fake.opens.single.url, '${far.base}/k/s-Ab3Z-$secret/media/vfile/1/f.mkv');
      expect(a.film.title, '那部片');
      Store.i.saveLocal(link, '那部片', 120, 600);
      final b = slot(ShareFilm(share, '占位'));
      await until(() => b.ready);
      expect(fake.opens.last.at, closeTo(120, 0.01));
      expect((Store.i.locals.single.uri, Store.i.locals.single.title), (link, '那部片'));
      expect(Store.i.history, isEmpty);
    });

    test('重开时重新问地址（本机入口的端口会变），从断的地方接', () async {
      final s = slot(ShareFilm(share, ''));
      await until(() => s.ready);
      s.ctl!.value = s.ctl!.value.copyWith(position: const Duration(seconds: 200));
      far.play = {...far.play, 'url': '/k/s-Ab3Z-$secret/media/vfile/1/new.mkv'};
      fake.cut(fake.opens.last.id, 200);
      await until(() => fake.opens.length == 2 && s.ready);
      expect(fake.opens.last.url, endsWith('/new.mkv'));
      expect(fake.opens.last.at, closeTo(200, 0.01));
    });

    test('看着看着断了：是分享被停掉的，说出原因，不一直挂着「网络断了」；真断网的接着等', () async {
      Slot.netWaitMs = 30;
      final probe = Slot.brokeProbe;
      Slot.brokeProbe = (_) => true;
      addTearDown(() {
        Slot.netWaitMs = 1000;
        Slot.brokeProbe = probe;
      });
      for (final (err, stopped) in [('offline', false), ('expired', true)]) {
        far.err = null;
        final s = slot(ShareFilm(share, ''));
        await until(() => s.ready);
        final n = far.asked.length;
        far.err = err;
        s.ctl!.value = s.ctl!.value.copyWith(position: const Duration(seconds: 50), isBuffering: true);
        await until(() => s.netWait || s.error != null);
        await until(() => far.asked.length > n);
        await Future<void>.delayed(const Duration(milliseconds: 150));
        expect((s.error, s.netWait), stopped ? (L.shareWhyExpired, false) : (null, true));
        expect(far.asked.length, n + (stopped ? 2 : 1), reason: '等着的时候不能一直问');
      }
    });

    test('到期的说清楚、不自己反复试；服务器不在线的过几秒自己再试', () async {
      Slot.retryMs = 40;
      far.err = 'expired';
      final a = slot(ShareFilm(share, ''));
      await until(() => a.error != null);
      expect(a.error, L.shareWhyExpired);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(far.asked, hasLength(1));
      far.err = 'offline';
      a.retry();
      await until(() => a.error != null);
      expect(a.error, L.shareWhyOffline);
      far.err = null;
      await until(() => a.ready);
      expect(a.error, isNull);
    });
  });

  group('从外面点进来', () {
    late FakePlayers fake;
    setUp(() => VideoPlayerPlatform.instance = fake = FakePlayers());

    Future<void> settle(WidgetTester t, bool Function() ok) async {
      for (var i = 0; i < 60 && !ok(); i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await t.pump(const Duration(milliseconds: 50));
      }
      expect(ok(), isTrue);
    }

    Future<void> home(WidgetTester t, Map state) async {
      t.view.physicalSize = const Size(1200, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      SharedPreferences.setMockInitialValues({'state_v1': jsonEncode(state)});
      await t.runAsync(() async {
        await setFar();
        await Store.i.load();
      });
      await t.pumpWidget(MaterialApp(navigatorKey: navKey, home: const Landing()));
      await t.pump(const Duration(milliseconds: 100));
    }

    Future<void> done(WidgetTester t) async {
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 6));
      await t.runAsync(() => far.srv.close(force: true));
    }

    testWidgets('还没登录、一台服务器都没连过：点链接直接放起来，片名显示出来；服务器列表和登录都没动', (t) async {
      await home(t, {});
      unawaited(Links.handle('hazel://play#$code'));
      await settle(t, () => fake.opens.isNotEmpty);
      await settle(t, () => find.text('那部片').evaluate().isNotEmpty);
      expect(fake.opens.single.url, contains('/media/vfile/1/f.mkv'));
      expect((Store.i.conns.length, Store.i.token, Store.i.server, Store.i.pendingInvite), (0, null, '', null));
      expect(Store.i.locals.single.uri, link);
      // 正放着时同一条链接又来一次（浏览器里再点了一下）：不重开
      unawaited(Links.handle(link));
      await t.pump(const Duration(milliseconds: 100));
      expect(fake.opens, hasLength(1));
      await done(t);
    });

    testWidgets('连着别的服务器时：放的是分享的那部，正连着的不动、不退出', (t) async {
      await home(t, {});
      Store.i.signedIn(FakeApi(), {'nickname': 't'});
      unawaited(Links.handle(link));
      await settle(t, () => fake.opens.isNotEmpty);
      expect((Store.i.server, Store.i.token), ('http://media.test', 'tok'));
      expect(Store.i.conns, hasLength(1));
      await done(t);
    });

    testWidgets('再放一次看过的分享（片名已经知道，不会因为换片名重画）：播放器晚到也要有画面', (t) async {
      await home(t, {});
      Store.i.saveLocal(link, '那部片', 120, 600);
      unawaited(Links.handle(link));
      await settle(t, () => find.byType(FeedView).evaluate().isNotEmpty);
      expect(t.state<DeskFeedState>(find.byType(FeedView)).slot?.ctl, isNull, reason: '前提：页面先搭好，播放器还没有');
      await settle(t, () => t.state<DeskFeedState>(find.byType(FeedView)).slot?.ready == true);
      await t.pump(const Duration(milliseconds: 100));
      expect(find.byType(VideoPlayer), findsOneWidget);
      expect(find.byIcon(Icons.play_arrow_rounded), findsNothing, reason: '正放着，中间却盖着个「播放」');
      await done(t);
    });

    for (final size in [const Size(1200, 900), const Size(420, 860)]) {
      testWidgets('分享的片子（窗口 ${size.width.round()} 宽）：收藏、相关、分享这些片库里才有的都不出现，连着能分享的服务器也一样；「更多」里能去网页一起看——先停下，切回来也不自己接着放', (t) async {
        await home(t, {});
        t.view.physicalSize = size;
        final api = FakeApi();
        Store.i.signedIn(api, {'nickname': 't'});
        Share.set(api, true);
        addTearDown(() => Share.set(api, false));
        final open0 = Native.openUrl;
        addTearDown(() => Native.openUrl = open0);
        final opened = <String>[];
        var works = true;
        unawaited(Links.handle(link));
        await settle(t, () => fake.opens.isNotEmpty && t.state<DeskFeedState>(find.byType(FeedView)).slot?.ready == true);
        final s = t.state<DeskFeedState>(find.byType(FeedView)).slot!;
        s.play();
        await t.pump(const Duration(milliseconds: 100));
        for (final x in [L.favorite, L.related, L.share]) {
          expect(find.text(x), findsNothing, reason: x);
        }
        Native.openUrl = (u) async {
          opened.add(u);
          expect(s.ctl!.value.isPlaying, isFalse, reason: '打开网页的时候这边还在放');
          return works;
        };
        Future<void> go() async {
          await t.tap(find.text(L.more));
          await t.pump();
          await t.pump(const Duration(milliseconds: 400));
          await t.tap(find.text(L.watchTogetherWeb));
          await t.pump();
          await t.pump(const Duration(milliseconds: 400));
        }

        expect(s.ctl!.value.isPlaying, isTrue, reason: '前提：正放着');
        await go();
        expect(opened, ['https://hazel.direct/s/web#$code']);
        expect(find.text(L.openBrowserFailed), findsNothing);
        s.setActive(false); // 离开应用、再切回来
        s.setActive(true);
        expect(s.ctl!.value.isPlaying, isFalse, reason: '切回来自己又放起来了');
        await s.play();
        expect(s.ctl!.value.isPlaying, isTrue, reason: '人点了播放要能放');
        works = false;
        await go();
        expect(find.text(L.openBrowserFailed), findsOneWidget);
        await done(t);
      });
    }

    testWidgets('「更多」里的「在网页里一起看」只有分享的片子有，片库里的、本机的都没有', (t) async {
      await home(t, {});
      for (final f in [Film(id: 7, title: '片', playPath: '/media/vfile/7/f.mkv', playDuration: 600), Film.local('https://example.com/a.mp4', 'a')]) {
        late Slot s;
        await t.runAsync(() async {
          s = Slot(FakeApi(), f);
          await Future<void>.delayed(const Duration(milliseconds: 60));
        });
        expect(s.ready, isTrue);
        unawaited(showMoreMenu(navKey.currentContext!, s, null, onLock: () {}));
        await t.pump();
        await t.pump(const Duration(milliseconds: 400));
        expect(find.text(L.lockControls), findsOneWidget);
        expect(find.text(L.watchTogetherWeb), findsNothing);
        navKey.currentState!.pop();
        await t.pump(const Duration(milliseconds: 400));
        s.dispose();
      }
      await done(t);
    });

    testWidgets('放不了：说清原因；再点一次同一条链接会重新来', (t) async {
      await home(t, {});
      far.err = 'expired';
      unawaited(Links.handle(link));
      await settle(t, () => find.text(L.shareWhyExpired).evaluate().isNotEmpty);
      expect(find.text(L.retry), findsOneWidget);
      far.err = null;
      unawaited(Links.handle(link));
      await settle(t, () => fake.opens.isNotEmpty);
      expect(find.text(L.shareWhyExpired), findsNothing);
      await done(t);
    });

    testWidgets('链接缺了一截：说一声，不拿它当视频网址去放', (t) async {
      await home(t, {});
      unawaited(Links.handle('https://hazel.direct/s/#srv23'));
      await t.pump(const Duration(milliseconds: 100));
      await t.pump(const Duration(milliseconds: 100));
      expect(find.text(L.shareWhyDenied), findsOneWidget);
      expect(far.asked, isEmpty);
      expect(fake.opens, isEmpty);
      await done(t);
    });

    testWidgets('输连接码的那一页：分享链接粘进输入框、或者点「粘贴」，都是去放那部片', (t) async {
      await home(t, {});
      await t.pumpWidget(MaterialApp(navigatorKey: navKey, home: const LoginPage(server: '')));
      await t.pump();
      await t.enterText(find.byKey(const Key('code')), '《片名》 $link');
      await settle(t, () => fake.opens.isNotEmpty);
      expect(navKey.currentState!.canPop(), isTrue);
      navKey.currentState!.pop();
      await t.pump(const Duration(seconds: 1));
      await t.pump(const Duration(seconds: 1));
      expect(t.widget<TextField>(find.byKey(const Key('code'))).controller!.text, isEmpty, reason: '链接留在了连接码的格子里');
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (c) async => c.method == 'Clipboard.getData' ? {'text': link} : null);
      await t.tap(find.byIcon(Icons.content_paste_rounded));
      await settle(t, () => fake.opens.length == 2);
      await done(t);
    });

    testWidgets('「打开文件或网址」和搜索框里粘分享链接也行；不拿去搜、不进搜索记录', (t) async {
      await home(t, {});
      unawaited(OpenFile.prompt(navKey.currentContext!));
      await t.pump(const Duration(milliseconds: 400));
      await t.enterText(find.byType(TextField).last, 'hazel.direct/s/#$code');
      await t.tap(find.text(L.play));
      await settle(t, () => fake.opens.isNotEmpty);
      final focus = FocusNode();
      addTearDown(focus.dispose);
      await t.pumpWidget(const SizedBox());
      await t.pumpWidget(MaterialApp(navigatorKey: navKey, home: SearchPage(api: FakeApi(), focus: focus)));
      await t.pump();
      await t.enterText(find.byType(TextField), '看这个 $link');
      await t.testTextInput.receiveAction(TextInputAction.search);
      await settle(t, () => fake.opens.length == 2);
      expect(Store.i.searchHist, isEmpty);
      await t.pump(const Duration(seconds: 20)); // 搜索页一打开就去问分类，那个请求 20 秒的超时还挂着：有时来不及回，测试就因为它算失败
      await done(t);
    });
  });
}
