// 冒烟测试用（桌面：.github/workflows/desktop.yml、scripts/desktop/build-mac.sh；iOS 模拟器：scripts/ios/）：只有设置了下面的环境变量才生效，平时什么都不做。
//   HAZEL_SMOKE_SERVER  测试服务器地址（scripts/android/test-server.mjs --quick）
//   HAZEL_SMOKE_CODE    连接码；没登录时自动登录
//   HAZEL_SMOKE_OPEN    打开这条分享链接，放起来后写一行「open ok <秒数>」（从启动到画面真的往前走了 2 秒）；不用登录，也不用上面两个。
//                       填 1：自己不打开，只等系统转来的那条（测「点链接唤起 App」用）
//   HAZEL_SMOKE_OUT     视频真的放起来（过了 3 秒）后往这个文件写一行，CI 据此判断能放
// iOS 上 Platform.environment 是空的，所以也认编译时的 --dart-define（同名，只有 SERVER 和 CODE）；
// 这时报告写到应用自己的 tmp/hazel-smoke.txt（scripts/ios/sim-smoke.sh 从模拟器的应用目录里读）。
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import '../api.dart';
import '../lang.dart';
import '../links.dart';
import '../sharelink.dart';
import '../store.dart';
import '../tunnel.dart';

final _env = Platform.environment;
String _get(String k, String fallback) => (_env[k] ?? '').isNotEmpty ? _env[k]! : fallback;
final _server = _get('HAZEL_SMOKE_SERVER', const String.fromEnvironment('HAZEL_SMOKE_SERVER'));
final bool smoke = _server.isNotEmpty;
final _open = _get('HAZEL_SMOKE_OPEN', '');
/// 播放页要不要每秒报一次放到哪了（见 smokePlaying）
final bool smokeWatch = smoke || _open.isNotEmpty;
/// 流畅度实测（desktop/bench.dart）要几部片：环境变量 HAZEL_BENCH，或者编译时的 --dart-define（iPhone / iPad 上只能这样给）
final int benchFilms = int.tryParse(_env['HAZEL_BENCH'] ?? '') ?? const int.fromEnvironment('HAZEL_BENCH');
/// 实测时指定第一部放哪部片（HAZEL_BENCH_FILM=<片的 id>）：查某一部片的毛病用
final int benchFilm = int.tryParse(_env['HAZEL_BENCH_FILM'] ?? '') ?? const int.fromEnvironment('HAZEL_BENCH_FILM');

/// HAZEL_SWIPE_AUTO=<几下>：不用人划，隔 5 秒自己划到下一部
final int swipeAuto = int.tryParse(_get('HAZEL_SWIPE_AUTO', const String.fromEnvironment('HAZEL_SWIPE_AUTO'))) ?? 0;
/// 划片流畅度实测：每划到一部片，把头两秒里每一帧出现的时刻记下来（desktop/bench.dart 的 probeSwipe）；填 1 开
final bool swipeProbe = _get('HAZEL_SWIPE', const String.fromEnvironment('HAZEL_SWIPE')) == '1';

/// 实测时关掉「音画分开存放的文件另开一路读声音」（HAZEL_BENCH_NOSPLIT=1）：量改之前是什么样
final bool benchNoSplit = _env['HAZEL_BENCH_NOSPLIT'] == '1';
final _out = _get('HAZEL_SMOKE_OUT', smokeWatch || swipeProbe || benchFilms > 0 ? '${Directory.systemTemp.path}/hazel-smoke.txt' : '');

Future<void> smokeLogin() async {
  // 已经连着测试服务器就不用再登录；连着别的服务器要换成测试服务器
  if (!smoke || (Store.i.api != null && Store.i.server == _server)) return;
  try {
    final a = Api(_server);
    await a.login(_get('HAZEL_SMOKE_CODE', const String.fromEnvironment('HAZEL_SMOKE_CODE')));
    Store.i.signedIn(a, await a.me());
    // 网络核心（远程直连）有没有随包带上、能不能加载：打包脚本据此把关
    smokeReport(Tunnel.available ? 'net ok ${Tunnel.deviceFingerprint().length}' : 'net missing');
  } catch (e) {
    smokeReport('login failed: $e');
  }
}

final _openClock = Stopwatch();
/// 界面出来以后调：打开 HAZEL_SMOKE_OPEN 给的分享链接（和系统转来的走同一条路）
void smokeOpen() {
  if (_open.isEmpty) return;
  _openClock.start();
  if (_open != '1') Links.handle(_open);
}

bool _played = false, _opened = false;
double? _openedAt;
void smokePlaying(Film film, double pos) {
  if (film is ShareFilm) {
    if (_open.isEmpty || _opened) return;
    // 续播的一上来就不在 0 秒：看它有没有往前走
    if (pos - (_openedAt ??= pos) < 2) return;
    _opened = true;
    smokeReport('open ok ${(_openClock.elapsedMilliseconds / 1000).toStringAsFixed(1)}');
    return;
  }
  if (!smoke || _played || pos < 3) return;
  _played = true;
  smokeReport('playing "${film.title}" at ${pos.toStringAsFixed(1)}s');
  if (Platform.isWindows || Platform.isMacOS) _smokeShare();
}

/* ── 分享：像人一样去点「分享 → 生成链接 → 复制链接」，再看剪贴板里是不是只有一条能用的链接 ── */
Offset? _spot(String text) {
  Offset? at;
  void visit(Element e) {
    final w = e.widget;
    if (w is Text && w.data == text) {
      final r = e.findRenderObject();
      if (r is RenderBox && r.attached && r.hasSize) at = r.localToGlobal(r.size.center(Offset.zero));
    }
    e.visitChildren(visit);
  }

  WidgetsBinding.instance.rootElement?.visitChildren(visit);
  return at;
}

Future<void> _press(String text) async {
  final g = GestureBinding.instance, view = WidgetsBinding.instance.platformDispatcher.views.first.viewId;
  for (var i = 0; i < 60; i++) {
    final at = _spot(text);
    if (at != null) {
      g.handlePointerEvent(PointerHoverEvent(viewId: view, position: at, kind: PointerDeviceKind.mouse, device: 77)); // 控件平时会自己藏起来，鼠标动一下才出来
      await Future<void>.delayed(const Duration(milliseconds: 400));
      final p = _spot(text) ?? at;
      g.handlePointerEvent(PointerDownEvent(viewId: view, pointer: 9001, position: p, kind: PointerDeviceKind.mouse, device: 77));
      await Future<void>.delayed(const Duration(milliseconds: 60));
      g.handlePointerEvent(PointerUpEvent(viewId: view, pointer: 9001, position: p, kind: PointerDeviceKind.mouse, device: 77));
      return;
    }
    await Future<void>.delayed(const Duration(milliseconds: 250));
  }
  throw '找不到「$text」';
}

Future<void> _smokeShare() async {
  try {
    await _press(L.share);
    await _press(L.shareMake);
    var got = '';
    if (Platform.isMacOS) { // 那台 Mac 是人日常在用的，不动他的剪贴板：看面板上显示的链接
      for (var i = 0; i < 40 && got.isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 250));
        void visit(Element e) {
          final w = e.widget;
          if (w is SelectableText && (w.data ?? '').startsWith('http')) got = w.data!;
          e.visitChildren(visit);
        }

        WidgetsBinding.instance.rootElement?.visitChildren(visit);
      }
    } else {
      await Clipboard.setData(const ClipboardData(text: ''));
      await _press(L.shareCopy);
      await Future<void>.delayed(const Duration(milliseconds: 500));
      got = (await Clipboard.getData('text/plain'))?.text ?? '';
    }
    await _shoot();
    smokeReport(RegExp(r'^https://hazel\.direct/s/#[a-z2-7]{10}[0-9A-Za-z]{16}$').hasMatch(got) ? 'share ok ${got.length}' : 'share bad: ${got.length} 个字符');
  } catch (e) {
    smokeReport('share failed: $e');
  }
}

/// 把弹出来的那张面板拍下来，放在报告旁边
Future<void> _shoot() async {
  RenderRepaintBoundary? pic;
  void visit(Element e) {
    final r = e.renderObject;
    if (e.widget is RepaintBoundary && r is RenderRepaintBoundary && r.hasSize && r.size.width > 300 && e.findAncestorWidgetOfExactType<BottomSheet>() == null) pic = r;
    e.visitChildren(visit);
  }

  WidgetsBinding.instance.rootElement?.visitChildren(visit);
  if (pic == null || _out.isEmpty) return;
  try {
    final b = await (await pic!.toImage()).toByteData(format: ui.ImageByteFormat.png);
    File('$_out.share.png').writeAsBytesSync(b!.buffer.asUint8List());
  } catch (_) {}
}

IOSink? _later;
void smokeReport(String line) {
  if (_out.isEmpty) return;
  // 量划片时不当场写盘：Windows 上写一行要 25 毫秒以上，自己就把画面顿住了
  if (swipeProbe) return (_later ??= File(_out).openWrite(mode: FileMode.append)).writeln(hideKeys(line));
  try {
    File(_out).writeAsStringSync('${hideKeys(line)}\n', mode: FileMode.append, flush: true);
  } catch (_) {}
}
