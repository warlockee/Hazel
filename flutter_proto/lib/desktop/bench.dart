// 播放流畅度实测（只有设了 HAZEL_BENCH=<几部片> 才生效，结果一行行写进 HAZEL_SMOKE_OUT）：
// 照人的用法走一遍——换到下一部、看开头几秒、拖几次进度——量每一步花了多久、卡了多久、丢了几帧。
//   start  换片：ready=能放了  move=画面真的走起来了  stall=随后 5 秒里不走的时间  drop=丢帧（出图 / 解码 / 迟到）
//   seek   拖进度：done=内核说跳完了  move=画面走起来了  stall=随后 2 秒里不走的时间
//   cold   连着快切两部（后一部来不及预先备好）时的 start
//   resume 续播：最后回到最早看的那一部（它的播放器早放掉了，要重新打开），看是不是一打开就在上次看到的地方
import 'dart:async';

import '../feed.dart' show Slot;
import '../netproxy.dart';
import '../store.dart';
import 'smoke.dart';

bool _running = false;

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
