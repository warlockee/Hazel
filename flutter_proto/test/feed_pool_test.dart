// 上下划切片：相邻的片子要是现成的——下一部提前备好，上一部划走时不拆，划回来不重新打开。
// 假的播放器后端和服务器借用 slot_test.dart 里的。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hazel/api.dart';
import 'package:hazel/feed.dart';
import 'package:hazel/store.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

import 'slot_test.dart' show FakeApi, FakePlayers;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final api = FakeApi();
  final films = [for (var i = 1; i <= 4; i++) Film(id: i, title: '片 $i', playPath: '/media/vfile/$i/f.mkv', playDuration: 600)];

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Store.i.load();
    Store.i.signedIn(api, {'nickname': 't'});
  });

  testWidgets('往下划：下一部已经备好，不现开；上一部留着，划回来也不重新打开；再往前的才拆', (t) async {
    final fake = FakePlayers();
    VideoPlayerPlatform.instance = fake;
    final ctl = FeedController();
    Future<void> settle([int rounds = 4]) async {
      for (var i = 0; i < rounds; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
        await t.pump(const Duration(milliseconds: 50));
      }
    }

    /// 停稳：过了备下一部的那个时间
    Future<void> dwell() async {
      final had = fake.opens.length;
      await t.pump(Duration(milliseconds: FeedViewTiming.nextMs + 50));
      for (var i = 0; i < 20 && fake.opens.length == had; i++) {
        await settle(1);
      }
      await settle();
    }

    int opensOf(int film) => fake.opens.where((o) => o.url.contains('/vfile/$film/') || o.url.contains(Uri.encodeComponent('/vfile/$film/')) || _b64Has(o.url, '/vfile/$film/')).length;

    await t.pumpWidget(MaterialApp(home: Scaffold(body: FeedView(api: api, films: films, active: true, controller: ctl))));
    for (var i = 0; i < 20 && fake.opens.isEmpty; i++) {
      await settle(1);
    }
    expect(opensOf(1), 1, reason: '当前这部马上开');
    expect(opensOf(2), 0, reason: '下一部要停稳了才备');
    await dwell();
    expect(opensOf(2), 1, reason: '停稳 0.6 秒：下一部备好了');

    ctl.jumpToIndex(1);
    await settle();
    expect(opensOf(2), 1, reason: '划到下一部：用的是备好的那个，没有现开');
    expect(fake.gone, isEmpty, reason: '上一部留着，没拆');
    await dwell();
    expect(opensOf(3), 1, reason: '再下一部也备上了');

    ctl.jumpToIndex(0);
    await settle();
    expect(opensOf(1), 1, reason: '划回上一部：还是原来那个播放器，没有重新打开');

    ctl.jumpToIndex(1);
    await settle();
    await dwell();
    expect(fake.gone, isNot(contains(fake.opens.first.id)), reason: '第 1 部这时还留着');
    ctl.jumpToIndex(2);
    await settle();
    await t.pump(const Duration(milliseconds: 100));
    expect(fake.gone, contains(fake.opens.first.id), reason: '隔了一部的（第 1 部）才拆，手里最多三个播放器');

    await t.pumpWidget(const SizedBox());
    await settle();
    await t.pump(const Duration(seconds: 3));
  });

  testWidgets('放完自动切到下一部以后往回划：回得去，从头重放，不会马上又被切走', (t) async {
    final fake = FakePlayers();
    VideoPlayerPlatform.instance = fake;
    final ctl = FeedController();
    final seen = <int>[];
    Future<void> settle([int rounds = 4]) async {
      for (var i = 0; i < rounds; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
        await t.pump(const Duration(milliseconds: 100));
      }
    }

    await t.pumpWidget(MaterialApp(home: Scaffold(body: FeedView(api: api, films: films, active: true, controller: ctl, autoNext: true, onIndex: (i, _) => seen.add(i)))));
    await settle(8);
    final first = fake.opens.first.id;

    for (final wait in [0, 12]) {
      // 第 1 部放完：自动切到第 2 部
      seen.clear();
      fake.pos[first] = const Duration(seconds: 600);
      fake.events[first]!.add(VideoEvent(eventType: VideoEventType.completed));
      await settle(10);
      expect(seen, [1], reason: '前提：放完自动切到了下一部');
      await settle(wait);

      // 马上划回来 / 停一会儿再划回来：之后播放器随便有点动静（这里是缓冲），都得留在第 1 部
      ctl.jumpToIndex(0);
      await settle(1);
      fake.events[first]!.add(VideoEvent(eventType: VideoEventType.bufferingStart));
      await settle(1);
      fake.events[first]!.add(VideoEvent(eventType: VideoEventType.bufferingEnd));
      await settle(10);
      expect(seen, [1, 0], reason: '等了 $wait 轮再划回去：应该停在第 1 部');
      expect(fake.pos[first], Duration.zero, reason: '从头重放');
    }

    await t.pumpWidget(const SizedBox());
    await settle();
    await t.pump(const Duration(seconds: 3));
  });
}

bool _b64Has(String url, String part) {
  for (final seg in Uri.parse(url).pathSegments) {
    try {
      if (String.fromCharCodes(Uri.parse('data:;base64,$seg').data!.contentAsBytes()).contains(part)) return true;
    } catch (_) {}
  }
  return false;
}
