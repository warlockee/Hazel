// 播放流畅度实测（只有设了 HAZEL_BENCH=<几部片> 才生效，结果一行行写进 HAZEL_SMOKE_OUT）：
// 照人的用法走一遍——换到下一部、看开头几秒、拖几次进度——量每一步花了多久、卡了多久、丢了几帧。
//   start  换片：ready=能放了  move=画面真的走起来了  stall=随后 5 秒里不走的时间  drop=丢帧（出图 / 解码 / 迟到）
//   seek   拖进度：done=内核说跳完了  move=画面走起来了  stall=随后 2 秒里不走的时间
//   cold   连着快切两部（后一部来不及预先备好）时的 start
//   resume 续播：最后回到最早看的那一部（它的播放器早放掉了，要重新打开），看是不是一打开就在上次看到的地方
import 'dart:async';
import 'dart:ui' show FramePhase, FrameTiming;

import 'package:flutter/scheduler.dart';

import '../feed.dart' show Slot;
import '../iosdiag.dart';
import '../netproxy.dart';
import '../store.dart';
import 'mpv_ask.dart';
import 'smoke.dart';

bool _running = false;

var _swipes = 0;
var _timings = <FrameTiming>[];
var _timingOn = false;

/// 划到一部片之后头两秒的逐帧记录（HAZEL_SWIPE=1 才开）。内核的 time-pos 就是刚上屏那一帧的时间，每 3 毫秒看一眼，变了就是换了一帧。
///   first  从划到这一部、到画面换到第二帧（真的动起来）花了多久
///   gaps   相邻两帧隔得比正常（帧间隔 + 25 毫秒）久的：「第几毫秒 隔了多久」。看的人觉得顿一下的就是它
///   late   这两秒里画面一共比该走的慢了多少（走了多少秒实际时间 - 走了多少秒片子）
///   busy   界面线程自己被占住超过 40 毫秒的：「第几毫秒 多久」（画面要它转手才上得了屏，它停画面也停）
///   ui     界面自己超过 24 毫秒才画完的帧：「第几毫秒 花了多久」；poll 是这个探针自己被界面线程卡住最久的一次
Future<void> probeSwipe(Slot? Function() slot, bool Function() alive) async {
  final id = ++_swipes, sw = Stopwatch()..start(), s = slot();
  if (s == null) return;
  if (!_timingOn) {
    _timingOn = true;
    SchedulerBinding.instance.addTimingsCallback((t) => _timings.addAll(t));
  }
  _timings = [];
  final wall0 = DateTime.now().microsecondsSinceEpoch, warm = s.ready;
  final at = <int>[], pts = <double>[], av = <String>[], busy = <String>[];
  var last = -1.0, poll = 0, prev = 0, lastAv = 0;
  while (sw.elapsedMilliseconds < 8000 && alive() && id == _swipes && slot() == s) {
    final now = sw.elapsedMilliseconds;
    if (now - prev > poll) poll = now - prev;
    if (now - prev > 40) busy.add('$prev:${now - prev}');
    prev = now;
    if (at.length > 1 && now - at[1] > 2500) break;
    if (s.ready) {
      final p = double.tryParse(await s.prop('time-pos')) ?? -1;
      if (p >= 0 && p != last) {
        at.add(sw.elapsedMilliseconds);
        pts.add(p);
        last = p;
      }
      if (at.length > 1 && now - lastAv >= 100 && av.length < 24) {
        lastAv = now;
        av.add('$now:${((double.tryParse(await s.prop('avsync')) ?? 0) * 1000).round()}');
      }
    }
    await Future.delayed(const Duration(milliseconds: 3));
  }
  if (id != _swipes) return smokeReport('swipe #$id film=${s.film.id} cut short');
  if (at.length < 3) return smokeReport('swipe #$id film=${s.film.id} warm=$warm no frames');
  final fps = double.tryParse(await s.prop('container-fps')) ?? 25, step = 1000 / (fps > 0 ? fps : 25);
  final gaps = <String>[];
  var worst = 0;
  for (var i = 1; i < at.length; i++) {
    final g = at[i] - at[i - 1];
    if (i > 1 && g > worst) worst = g;
    if (i > 1 && g > step + 25) gaps.add('${at[i - 1] - at[1]}:$g');
  }
  await Future.delayed(const Duration(milliseconds: 1100)); // 帧的耗时攒一秒才报一次
  final ui = [
    for (final t in _timings)
      if (t.totalSpan.inMilliseconds > 24) '${(t.timestampInMicroseconds(FramePhase.rasterFinishWallTime) - wall0) ~/ 1000 - at[1]}:${t.buildDuration.inMilliseconds}+${t.rasterDuration.inMilliseconds}'
  ];
  smokeReport('swipe #$id film=${s.film.id} warm=$warm first=${at[1]}ms worst=${worst}ms late=${((at.last - at[1]) - (pts.last - pts[1]) * 1000).round()}ms '
      'gaps=[${gaps.join(' ')}] ui=[${ui.join(' ')}] poll=${poll}ms busy=[${busy.join(' ')}] drop=${await s.prop('frame-drop-count')} av=[${av.join(' ')}] '
      'v=${await s.prop('video-codec')}|${await s.prop('width')}|${fps.toStringAsFixed(1)} hw=${await s.prop('hwdec-current')} ao=${await s.prop('current-ao')}');
}

/// 隔 5 秒划一下（HAZEL_SWIPE_AUTO），等第一部放起来 6 秒后开始
Future<void> autoSwipe(Slot? Function() slot, void Function() next, bool Function() alive) async {
  if (swipeAuto <= 0) return;
  while (alive() && slot()?.ready != true) {
    await Future.delayed(const Duration(milliseconds: 200));
  }
  if (slot()?.ctl?.value.isPlaying != true) slot()?.play(); // 桌面版启动后第一部是停着的
  await Future.delayed(const Duration(seconds: 6));
  for (var i = 0; i < swipeAuto && alive(); i++) {
    next();
    await Future.delayed(const Duration(seconds: 5));
  }
  smokeReport('swipe end');
}

/// 真机上的简版（iPhone / iPad，见 iosdiag.dart）：头一秒半里画面最久停了多久、停在第几毫秒，界面线程最久被占住多久。盯画面在后台线程上做。
/// 这期间拖过进度的记成 swipe+seek：那里面的停顿是拖动本身，不算划片的
Future<void> swipeDiag(Slot? Function() slot, bool Function() alive) async {
  final id = ++_swipes, s = slot(), np = s?.core, warm = s?.ready ?? false;
  if (s == null || np == null || !warm) return; // 现开的那种本来就要等，不算顿
  final sw = Stopwatch()..start();
  var prev = 0, busy = 0, busyAt = 0;
  final tick = Timer.periodic(const Duration(milliseconds: 10), (_) {
    final now = sw.elapsedMilliseconds;
    if (now - prev > busy) (busy, busyAt) = (now - prev, prev);
    prev = now;
  });
  final seeks = seekCount, r = await watchFrames(np, 1500), seeked = seekCount != seeks;
  tick.cancel();
  if (r == null || r.frames < 3 || id != _swipes || !alive() || slot() != s) return;
  IosDiag.add('swipe${seeked ? '+seek' : ''} first=${r.first}ms worst=${r.worst}ms@${r.at} frames=${r.frames} ui=${busy}ms@${busyAt - r.first} fps=${await ask(np, 'container-fps')} av=${await ask(np, 'avsync')} ${await ask(np, 'width')}x${await ask(np, 'height')}');
}

Future<void> runBench({required Slot? Function() slot, required void Function() next, void Function()? prev, required bool Function() alive}) async {
  if (benchFilms <= 0 || _running) return;
  _running = true;
  double n(String s) => double.tryParse(s) ?? -1;
  Future<double> pos(Slot s) async => n(await s.prop('time-pos'));
  Future<List<int>> drops(Slot s) async =>
      [for (final k in const ['frame-drop-count', 'decoder-frame-drop-count', 'vo-delayed-frame-count']) n(await s.prop(k)).round()];

  /// 接下来 ms 毫秒里画面不走的时间（每 100 毫秒看一次）、最长的一段、缓冲见底的次数
  Future<String> watch(Slot s, int ms) async {
    var last = await pos(s), stall = 0, run = 0, worst = 0, cache = 0;
    final d0 = await drops(s);
    var dPrev = d0[0];
    final when = <String>[];
    final sw = Stopwatch()..start();
    var at = 0;
    while (sw.elapsedMilliseconds < ms && alive()) {
      at += 100;
      final wait = at - sw.elapsedMilliseconds;
      if (wait > 0) await Future.delayed(Duration(milliseconds: wait));
      final dn = n(await s.prop('frame-drop-count')).round();
      if (dn > dPrev) when.add('$at:${dn - dPrev}');
      dPrev = dn;
      final p = await pos(s);
      if ((p - last).abs() < 0.03) {
        stall += 100;
        run += 100;
        if (run > worst) worst = run;
        if (await s.prop('paused-for-cache') == 'yes') cache++;
      } else {
        run = 0;
      }
      last = p;
    }
    final d1 = await drops(s);
    return 'stall=${stall}ms worst=${worst}ms cachehit=$cache drop=${d1[0] - d0[0]}/${d1[1] - d0[1]}/${d1[2] - d0[2]}${when.isEmpty ? '' : ' dropAt=${when.join(',')}'}';
  }

  /// 从现在起到画面比 from 多走了 0.25 秒，花了多久（最多等 20 秒）
  Future<int> untilMoving(Slot s, Stopwatch sw, {double? from}) async {
    double? base = from;
    while (sw.elapsedMilliseconds < 20000 && alive()) {
      if (s.ready) {
        final p = await pos(s);
        if (p >= 0) {
          base ??= p;
          if (p - base >= 0.25) return sw.elapsedMilliseconds;
          if (p < base) base = p;
        }
      }
      await Future.delayed(const Duration(milliseconds: 16));
    }
    return -1;
  }

  Future<void> start(String tag, Stopwatch sw, int id) async {
    Slot? s;
    while ((s = slot()) == null || s!.film.id != id) {
      if (sw.elapsedMilliseconds > 20000 || !alive()) return smokeReport('bench $tag film=$id never became current');
      await Future.delayed(const Duration(milliseconds: 8));
    }
    var ready = -1;
    while (sw.elapsedMilliseconds < 20000 && alive()) {
      if (s.ready) {
        ready = sw.elapsedMilliseconds;
        break;
      }
      await Future.delayed(const Duration(milliseconds: 8));
    }
    final move = await untilMoving(s, sw);
    final w = await watch(s, 6000);
    smokeReport('bench $tag film=$id ready=${ready}ms move=${move}ms $w '
        'v=${await s.prop('video-codec')}|${await s.prop('width')}x${await s.prop('height')}|${await s.prop('container-fps')}fps hw=${await s.prop('hwdec-current')} '
        'fmt=${await s.prop('file-format')} dur=${s.duration.round()}');
  }

  // 等第一部放起来
  final t0 = Stopwatch()..start();
  while (t0.elapsedMilliseconds < 60000 && !(slot()?.ready ?? false)) {
    await Future.delayed(const Duration(milliseconds: 100));
  }
  // 桌面版启动后第一部是停着的（等人按播放）：替人按一下
  final first = slot();
  if (first != null && first.ctl?.value.isPlaying != true) {
    smokeReport('bench first film was paused, pressing play');
    first.play();
  }
  await Future.delayed(const Duration(seconds: 4));
  smokeReport('bench begin films=$benchFilms');
  int? firstId;
  for (var i = 0; i < benchFilms && alive(); i++) {
    final cur = slot();
    if (cur == null) break;
    firstId ??= cur.film.id;
    // 拖进度：先远后近，来回跳
    final dur = cur.duration;
    if (dur > 30) {
      for (final f in const [0.5, 0.2, 0.8, 0.35, 0.65, 0.66]) {
        final req0 = MediaProxy.served;
        final sw = Stopwatch()..start();
        final target = dur * f;
        await cur.seekTo(target);
        var done = -1;
        while (sw.elapsedMilliseconds < 20000 && alive()) {
          if (await cur.prop('seeking') != 'yes') {
            done = sw.elapsedMilliseconds;
            break;
          }
          await Future.delayed(const Duration(milliseconds: 8));
        }
        final landed = await pos(cur);
        final move = await untilMoving(cur, sw, from: landed);
        final w = await watch(cur, 2000);
        smokeReport('bench seek film=${cur.film.id} to=${(f * 100).round()}% done=${done}ms move=${move}ms req=${MediaProxy.served - req0} $w');
      }
    }
    // 停够久，让下一部预先备好，再换
    await Future.delayed(const Duration(seconds: 4));
    final sw = Stopwatch()..start();
    final before = cur.film.id;
    next();
    await Future.delayed(const Duration(milliseconds: 30));
    final nx = slot();
    if (nx == null || nx.film.id == before) break;
    await start('start', sw, nx.film.id);
  }
  // 快切：连着换两部，后一部没来得及预先备好
  for (var i = 0; i < 4 && alive(); i++) {
    next();
    await Future.delayed(const Duration(milliseconds: 350));
    final sw = Stopwatch()..start();
    final before = slot()?.film.id;
    next();
    await Future.delayed(const Duration(milliseconds: 30));
    final nx = slot();
    if (nx == null || nx.film.id == before) break;
    await start('cold', sw, nx.film.id);
  }
  // 续播：一部一部退回最早看的那一部
  if (prev != null && firstId != null && alive()) {
    final h = Store.i.histOf(firstId);
    final want = h == null ? 0.0 : resumeFrom(h.t, h.dur);
    for (var k = 0; k < 40 && alive() && slot()?.film.id != firstId; k++) {
      prev();
      await Future.delayed(const Duration(milliseconds: 500));
    }
    final s = slot();
    if (s == null || s.film.id != firstId) {
      smokeReport('bench resume never got back to film=$firstId');
    } else {
      final sw = Stopwatch()..start();
      while (!s.ready && sw.elapsedMilliseconds < 20000 && alive()) {
        await Future.delayed(const Duration(milliseconds: 8));
      }
      final at = await pos(s);
      // 落在目标之前最近的关键帧上（最多早一个关键帧间隔），等的这一会儿又往前放了一点
      final ok = want > 0 && at >= want - 12 && at <= want + 3;
      smokeReport('bench resume film=$firstId want=${want.toStringAsFixed(1)} at=${at.toStringAsFixed(1)} ready=${sw.elapsedMilliseconds}ms shown=${s.position.toStringAsFixed(1)} ${ok ? 'ok' : 'MISS'}');
    }
  }
  smokeReport('bench end');
}
