// 播放页一路播放器（Slot）在出错、断流时怎么重开：用假的播放器后端，照真后端的样子报事件。
// 这些情况在真机上很难稳定复现（要掐准断网的时机），所以写成测试；每条都对应一个真出过的问题。
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hazel/api.dart';
import 'package:hazel/desktop/mpv_backend.dart' show openAt;
import 'package:hazel/feed.dart';
import 'package:hazel/store.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

/// 假后端：记下每次打开（哪个地址、从第几秒起——和真后端一样从 openAt 里取走），事件由测试来发
class FakePlayers extends VideoPlayerPlatform {
  final opens = <({int id, String url, double? at})>[];
  final events = <int, StreamController<VideoEvent>>{};
  final pos = <int, Duration>{};
  final gone = <int>{};
  var _next = 1;

  /// 打开后一直不报「好了」（代理没了、连接半死时就是这样）
  var hang = false;

  @override
  Future<void> init() async {}

  @override
  Future<int?> createWithOptions(VideoCreationOptions options) async {
    final id = _next++;
    final url = options.dataSource.uri!;
    final at = openAt.remove(url);
    opens.add((id: id, url: url, at: at));
    final ev = events[id] = StreamController<VideoEvent>();
    pos[id] = Duration(milliseconds: ((at ?? 0) * 1000).round());
    if (!hang) {
      scheduleMicrotask(() => ev.add(VideoEvent(eventType: VideoEventType.initialized, duration: const Duration(seconds: 600), size: const Size(1920, 1080))));
    }
    return id;
  }

  @override
  Stream<VideoEvent> videoEventsFor(int playerId) => events[playerId]!.stream;
  @override
  Future<void> dispose(int playerId) async => gone.add(playerId);
  @override
  Future<void> play(int playerId) async {}
  @override
  Future<void> pause(int playerId) async {}
  @override
  Future<void> setVolume(int playerId, double volume) async {}
  @override
  Future<void> setLooping(int playerId, bool looping) async {}
  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {}
  @override
  Future<void> seekTo(int playerId, Duration position) async => pos[playerId] = position;
  @override
  Future<Duration> getPosition(int playerId) async => pos[playerId] ?? Duration.zero;
  @override
  Future<void> setMixWithOthers(bool mixWithOthers) async {}
  @override
  Future<void> setAllowBackgroundPlayback(bool allowBackgroundPlayback) async {}
  @override
  Future<void> setPreventsDisplaySleepDuringVideoPlayback(int playerId, bool preventsDisplaySleepDuringVideoPlayback) async {}
  @override
  Widget buildView(int playerId) => const SizedBox();

  /// 数据中途断了、内核当成播完（真后端的 _cutShortAt 报成这样）
  void cut(int id, double at) => events[id]!.addError(PlatformException(code: 'cut', message: 'cut short at ${at.toStringAsFixed(1)} of 600.0'));

  /// 别的播放出错
  void fail(int id, String msg) => events[id]!.addError(PlatformException(code: 'error', message: msg));
}

/// 「重新问服务器要播放地址」那条路（断流重开不成时会走）：不真去连，回同一个地址，记下问过几次
class FakeApi extends Api {
  FakeApi() : super('http://media.test', 'tok');
  var asked = 0;
  @override
  Future<PlayInfo> play(int id, {int ep = 1}) async {
    asked++;
    return PlayInfo('$keyed/media/vfile/$id/f.mkv', 600);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakePlayers fake;
  final api = FakeApi();
  var nextFilm = 100;
  final slots = <Slot>[];
  void syncAll() {
    for (final s in slots) {
      s.syncVolume();
    }
  }

  Future<void> settle([int ms = 40]) => Future<void>.delayed(Duration(milliseconds: ms));

  /// 像播放页那样开一路：是当前这部（会记观看历史、会自动放）
  Future<Slot> open({double? startTime}) async {
    final id = nextFilm++;
    final s = Slot(api, Film(id: id, title: 'f$id', playPath: '/media/vfile/$id/f.mkv', playDuration: 600), startTime: startTime);
    slots.add(s);
    s.setActive(true);
    await settle();
    expect(s.ready, isTrue, reason: '前提：打开了');
    s.setActive(true);
    return s;
  }

  /// 播放器放到了第 t 秒（真后端是定时报位置；这里直接改，效果一样）
  void at(Slot s, double t) {
    final d = Duration(milliseconds: (t * 1000).round());
    fake.pos[fake.opens.last.id] = d;
    s.ctl!.value = s.ctl!.value.copyWith(position: d);
  }

  double? hist(Slot s) => Store.i.histOf(s.film.id)?.t;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Store.i.load();
    Store.i.signedIn(api, {'nickname': 't'});
    // 音量不是默认的满格：出错的那一刻控制器的状态会整个重置（音量回到满格），播放页同步音量时它就会再通知一遍——
    // 「记历史引起重入」就是这么来的。真机上静音 / 调过音量的人都在这个条件里
    Store.i.setVolume(0.5);
    // 播放页的做法：片库 / 历史一有变化，所有播放器同步一遍音量
    Store.i.addListener(syncAll);
  });

  final probe0 = Slot.brokeProbe;

  /// 画面停住等数据 / 又放起来了
  void buffering(Slot s, bool on) => s.ctl!.value = s.ctl!.value.copyWith(isBuffering: on);

  setUp(() {
    fake = FakePlayers();
    VideoPlayerPlatform.instance = fake;
    openAt.clear();
  });

  tearDown(() {
    for (final s in slots) {
      s.dispose();
    }
    slots.clear();
    Slot.openTimeoutMs = 20000;
    Slot.retryMs = 5000;
    Slot.netWaitMs = 1000;
    Slot.waitShowMs = 300;
    Slot.brokeProbe = probe0;
  });

  test('画面停住等数据：停了一小会儿才转圈，数据一来当场收起，两头都通知界面；一闪就过的（本机文件跳转只停几十毫秒）不转圈、也不惊动界面', () async {
    Slot.waitShowMs = 60;
    final s = await open();
    var told = 0;
    s.addListener(() => told++);
    at(s, 100);
    told = 0;
    // 跳转：内核报「缓冲中」，二十毫秒后画面就出来了
    buffering(s, true);
    await settle(20);
    buffering(s, false);
    await settle(100);
    expect(s.waiting, isFalse, reason: '一闪就过的也转圈了');
    expect(told, 0, reason: '没转圈，不该通知界面重画');
    // 真在等数据
    buffering(s, true);
    await settle(30);
    expect(s.waiting, isFalse, reason: '还没到时候就转圈了');
    await settle(60);
    expect(s.waiting, isTrue);
    expect(told, 1, reason: '转圈该出来了，却没通知界面');
    // 数据来了：当场收起并通知。以前这一下没人通知——桌面版的画面区只听这里的，转圈就一直挂着，画面明明已经在放
    buffering(s, false);
    expect(s.waiting, isFalse);
    expect(told, 2, reason: '转圈该收了，却没通知界面');
  });

  test('转着圈的时候出错 / 重新打开：转圈当场收起，不带到新开的那一回', () async {
    Slot.waitShowMs = 20;
    Slot.retryMs = 100000;
    final s = await open();
    at(s, 100);
    buffering(s, true);
    await settle(50);
    expect(s.waiting, isTrue, reason: '前提：转着圈');
    fake.fail(fake.opens.last.id, 'boom');
    await settle();
    expect(s.error, isNotNull, reason: '前提：出错了');
    expect(s.waiting, isFalse);
    s.retry();
    await settle();
    expect(s.ready, isTrue, reason: '前提：重开好了');
    await settle(60);
    expect(s.waiting, isFalse, reason: '上一回的转圈带到了新开的这一回');
  });

  test('放到一半数据断了（内核当成播完）：不记成看完，马上从断的地方重开——只重开一次，不把同一回断流数成两回', () async {
    final s = await open();
    expect(fake.opens.single.at, isNull, reason: '没看过的片子从头放');
    at(s, 332.6);
    fake.cut(fake.opens.last.id, 332.6);
    await settle();
    expect(fake.opens, hasLength(2), reason: '应该立刻重开（等定时重试的话这里还是 1）');
    expect(fake.opens.last.at, closeTo(332.6, 0.01));
    expect(s.error, isNull);
    expect(s.ready, isTrue);
    expect(s.ended, isFalse);
    expect(hist(s), closeTo(332.6, 0.01), reason: '观看历史停在断的地方，不是片尾');
    expect(fake.gone, contains(fake.opens.first.id), reason: '旧的播放器放掉了');
  });

  test('重开时网还没好（内核放了两秒手里留着的片头又报断）：续播点不被冲掉；提示出错；之后再开还是从原来断的地方', () async {
    final s = await open();
    at(s, 332.6);
    fake.cut(fake.opens.last.id, 332.6);
    await settle();
    expect(fake.opens, hasLength(2));
    // 这一回没接上：位置是片头的 2.3 秒。这时候人划走又划回来（各记一次观看历史）
    at(s, 2.3);
    s.setActive(false);
    expect(hist(s), closeTo(332.6, 0.01), reason: '没从续播点放起来之前，播放器报的位置不作数');
    s.setActive(true);
    expect(hist(s), closeTo(332.6, 0.01));
    fake.cut(fake.opens.last.id, 2.3);
    await settle();
    expect(s.error, isNotNull, reason: '提示连不上，等定时重试 / 人来点');
    expect(fake.opens, hasLength(2), reason: '不马上再开');
    expect(hist(s), closeTo(332.6, 0.01));
    final asked = api.asked;
    s.retry();
    await settle();
    expect(fake.opens, hasLength(3));
    expect(api.asked, asked + 1, reason: '重开没接上之后，下一回重新问服务器要地址');
    expect(fake.opens.last.at, closeTo(332.6, 0.01));
    // 这回接上了，放过去了：位置重新跟着播放器走
    at(s, 340);
    s.setActive(false);
    expect(hist(s), closeTo(340, 0.01));
  });

  test('重开一直接不上：自己试三回就停，不会没完没了地放两秒片头', () async {
    Slot.retryMs = 60;
    final s = await open();
    at(s, 200);
    fake.cut(fake.opens.last.id, 200);
    await settle();
    expect(fake.opens, hasLength(2));
    // 每一回重开都「打开成功」、放两秒片头、又报断
    for (var k = 0; k < 8; k++) {
      final n = fake.opens.length;
      at(s, 2.3);
      fake.cut(fake.opens.last.id, 2.3);
      await settle(250);
      expect(s.error ?? (fake.opens.length > n ? 'reopened' : null), isNotNull);
      if (fake.opens.length == n) break; // 这一回它没有再自己试
    }
    expect(fake.opens, hasLength(2 + 3), reason: '头一回重开 + 三回定时重试，然后等人来点');
    expect(s.error, isNotNull);
    expect(hist(s), closeTo(200, 0.01));
    // 人点了重试、这回接上了：之后再出事，又从头数
    s.retry();
    await settle();
    expect(fake.opens.last.at, closeTo(200, 0.01));
    at(s, 201);
    expect(s.error, isNull);
  });

  test('同一处连着断：头一回马上重开；第二回提示出错（还会自己再试一次）；续播点一直在', () async {
    final s = await open();
    at(s, 120);
    fake.cut(fake.opens.last.id, 120);
    await settle();
    expect(fake.opens, hasLength(2));
    // 重开接上了，但放到这儿又断（文件在服务器上就坏在这里 / 这一段一直取不到）
    at(s, 120.2);
    fake.cut(fake.opens.last.id, 120.2);
    await settle();
    expect(s.error, isNotNull);
    expect(fake.opens, hasLength(2), reason: '第二回不马上重开');
    expect(hist(s), closeTo(120.2, 0.01));
  });

  test('断过的地方放过去以后，再在那附近断（人倒回去重看）算头一回：照样马上重开', () async {
    final s = await open();
    at(s, 120);
    fake.cut(fake.opens.last.id, 120);
    await settle();
    at(s, 121); // 接上了
    at(s, 300); // 放过去很久了
    await s.seekTo(100); // 倒回去重看那一段
    at(s, 100.5);
    at(s, 119.5);
    fake.cut(fake.opens.last.id, 120.5);
    await settle();
    expect(fake.opens, hasLength(3), reason: '被当成「同一处又断了」，没有马上重开');
    expect(fake.opens.last.at, closeTo(120.5, 0.01));
    expect(s.error, isNull);
  });

  test('断流恢复后又看了很久，再出一次别的错：从出错前看到的地方重开，不是退回旧的断点', () async {
    final s = await open();
    at(s, 100);
    fake.cut(fake.opens.last.id, 100);
    await settle();
    expect(fake.opens.last.at, closeTo(100, 0.01));
    at(s, 100.8);
    at(s, 480);
    fake.fail(fake.opens.last.id, 'tcp: Connection refused');
    await settle();
    expect(s.error, isNotNull);
    s.retry();
    await settle();
    expect(fake.opens, hasLength(3));
    expect(fake.opens.last.at, closeTo(480, 0.01));
    expect(hist(s), closeTo(480, 0.01));
  });

  test('从历史里点进来接着看（带着起点），看了很久后出错：从出错前看到的地方重开，不是退回点进来时的位置', () async {
    final s = await open(startTime: 30);
    expect(fake.opens.single.at, closeTo(30, 0.01));
    at(s, 31);
    at(s, 480);
    fake.fail(fake.opens.last.id, 'tcp: Connection refused');
    await settle();
    s.retry();
    await settle();
    expect(fake.opens, hasLength(2));
    expect(fake.opens.last.at, closeTo(480, 0.01));
  });

  test('快到结尾时出错：重开还是从那儿接，不从头放', () async {
    final s = await open();
    at(s, 590);
    fake.fail(fake.opens.last.id, 'decoder gave up');
    await settle();
    s.retry();
    await settle();
    expect(fake.opens, hasLength(2));
    expect(fake.opens.last.at, closeTo(590, 0.01));
  });

  test('重试赶上了前一回还没开完（前一回一直没回应）：新的一回放起来以后，旧的那回到点「超时」不会把新的关掉', () async {
    Slot.openTimeoutMs = 600;
    fake.hang = true;
    final id = nextFilm++;
    final s = Slot(api, Film(id: id, title: 'f$id', playPath: '/media/vfile/$id/f.mkv', playDuration: 600));
    slots.add(s);
    s.setActive(true);
    await settle();
    expect(s.ready, isFalse, reason: '前提：头一回卡着');
    fake.hang = false;
    s.retry();
    await settle();
    expect(s.ready, isTrue);
    final live = fake.opens.last.id;
    await settle(1500); // 旧的那回早该超时了
    expect(s.ready, isTrue);
    expect(s.error, isNull);
    expect(fake.gone, isNot(contains(live)), reason: '正放着的播放器被旧的那回关掉了');
    expect(fake.opens, hasLength(2), reason: '旧的那回又另开了一个');
  });

  test('断网时画面停住：连着两次看到「这一路断着」才提示「网络断了，恢复后自动接着放」；数据回来、画面又动了，提示收起', () async {
    var broke = true;
    final asked = <String>[];
    Slot.netWaitMs = 40;
    Slot.brokeProbe = (u) {
      asked.add(u);
      return broke;
    };
    final s = await open();
    var told = 0;
    s.addListener(() => told++);
    at(s, 100);
    buffering(s, true);
    await settle(55);
    expect(s.netWait, isFalse, reason: '只看到一次就提示了：一两秒就接上的不该闪一下');
    await settle(60);
    expect(s.netWait, isTrue);
    expect(told, greaterThan(0), reason: '提示出来了却没通知界面');
    expect(asked.toSet(), {fake.opens.last.url}, reason: '问的不是正在放的这个地址');
    // 数据回来了，还在缓冲（没出画面）：先收起
    broke = false;
    await settle(60);
    expect(s.netWait, isFalse);
    // 又断了、又提示；然后画面动了：当场收起，不等下一次定时
    broke = true;
    await settle(110);
    expect(s.netWait, isTrue);
    buffering(s, false);
    expect(s.netWait, isFalse);
    final n = asked.length;
    await settle(120);
    expect(asked, hasLength(n), reason: '画面在动的时候不该还在定时查');
  });

  test('画面停住只是因为网慢（数据没断）：不提示', () async {
    Slot.netWaitMs = 40;
    Slot.brokeProbe = (_) => false;
    final s = await open();
    at(s, 100);
    buffering(s, true);
    await settle(200);
    expect(s.netWait, isFalse);
  });

  test('提示着「网络断了」的时候内核放弃了（报断流）：提示收起，走重开那条路', () async {
    Slot.netWaitMs = 40;
    Slot.brokeProbe = (_) => true;
    final s = await open();
    at(s, 100);
    buffering(s, true);
    await settle(110);
    expect(s.netWait, isTrue, reason: '前提：提示着');
    fake.cut(fake.opens.last.id, 100);
    await settle();
    expect(s.netWait, isFalse);
    expect(fake.opens, hasLength(2));
    expect(fake.opens.last.at, closeTo(100, 0.01));
  });

  test('提示着「网络断了」的时候出了别的错：报错通知到界面的那一刻提示已经收起，定时查也停了', () async {
    var probes = 0;
    Slot.netWaitMs = 40;
    Slot.retryMs = 60000;
    Slot.brokeProbe = (_) {
      probes++;
      return true;
    };
    final s = await open();
    at(s, 100);
    buffering(s, true);
    await settle(110);
    expect(s.netWait, isTrue, reason: '前提：提示着');
    bool? seen; // 报错通知到界面的那一刻，提示还在不在
    s.addListener(() {
      if (s.error != null) seen ??= s.netWait;
    });
    fake.fail(fake.opens.last.id, 'decoder gave up');
    await settle(5);
    expect(s.error, isNotNull);
    expect(seen, isFalse);
    final n = probes;
    await settle(150);
    expect(probes, n, reason: '已经报错了，不该还在定时查网络');
  });

  test('提示着「网络断了」的时候重新打开（代理重启了 / 定时重试到了）：提示当场收起，不带到新开的那一回', () async {
    Slot.netWaitMs = 40;
    Slot.brokeProbe = (_) => true;
    final s = await open();
    at(s, 100);
    buffering(s, true);
    await settle(110);
    expect(s.netWait, isTrue, reason: '前提：提示着');
    s.retry();
    expect(s.netWait, isFalse);
    await settle();
    expect(s.ready, isTrue);
    expect(fake.opens.last.at, closeTo(100, 0.01));
  });
}
