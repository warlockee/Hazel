// 播放诊断：把打开、跳转、划片、前后台这几件事的经过记下来，发到自己的服务器（<server>/k/<会话>/diag/report，和崩溃报告同一个口子）。
//   · iPhone / iPad：没有真机可测，也拿不到系统的崩溃记录，所以一直发（攒一分钟一次）；
//   · 安卓、Windows、Mac：平时只留在内存里，真出了事（跳转很久、打不开、放着放着不动了）才连同出事前后的经过一起发。
// 只发到用户登录的那台服务器；没登录就不发。商店版不自动上报（隐私政策里写明的）。
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'api.dart';
import 'native.dart';
import 'netproxy.dart';
import 'sharelink.dart';
import 'store.dart';
import 'update.dart' show storeBuild;

class Diag {
  static final _lines = <String>[];
  static final _t0 = DateTime.now();
  static Timer? _timer;
  static bool _sending = false;

  /// 记不记（测试里自己打开）；是不是一直发
  static bool on = !storeBuild && (Platform.isIOS || Platform.isAndroid || Platform.isWindows || Platform.isMacOS);
  static final bool _always = Platform.isIOS;

  /// 发给谁（测试里换掉）
  static Api? Function() server = () => Store.i.api;

  /// 多久算「很久」：一次跳转、打开一部片
  static const slowSeekMs = 2500, slowOpenMs = 4000;

  /// 出了事马上发，但隔不到这么久的攒到下一次：断着网的时候每秒都在出事，服务器只留最近的一批，别拿一次断网把它挤满
  static const _gap = Duration(minutes: 2);
  static DateTime _sentAt = DateTime(0);
  static bool _due = false; // 有出了事、还没发的

  /// 本机代理最近做了什么（每个请求什么时候发的、多久有回音）：卡住的时候看它就知道是在等谁
  static const _netKeep = 120;
  static final _net = <(int, String)>[];

  /// 分块取的一块块（每秒几十块）只记到手的，连着的并成一行：几块、多少 KB、最后一块什么时候到的
  static int _runN = 0, _runKb = 0;
  static void _onNet(String w) {
    if (w.startsWith('chunk ')) return;
    final now = _now, m = _chunkEnd.firstMatch(w);
    if (m == null) {
      _runN = 0;
      _net.add((now, w));
    } else {
      final more = _runN > 0 && _net.isNotEmpty;
      if (!more) _runN = _runKb = 0;
      _runN++;
      _runKb += int.parse(m.group(2)!) ~/ 1024;
      final at = more ? _net.removeLast().$1 : now;
      // 一行最多管一秒：中间断过流看得出来
      _net.add((at, 'got $_runN blocks ${_runKb}KB in ${now - at}ms, last at ${m.group(1)}'));
      if (now - at >= 1000) _runN = 0;
    }
    if (_net.length > 2 * _netKeep) _net.removeRange(0, _net.length - _netKeep);
  }

  static final _chunkEnd = RegExp(r'^chunk-end (\d+) (\d+)/');

  static void init() {
    if (!on) return;
    Native.diagLog = add;
    MediaProxy.trace = _onNet;
    // 上次没来得及发出去的（应用被系统杀掉 / 崩溃 / 等烦了自己关掉的，之前的最后几行最有用），和原生那边记下的崩溃现场
    try {
      final f = File(_file);
      if (f.existsSync()) {
        for (final l in f.readAsLinesSync()) {
          if (l.isNotEmpty) _lines.add(l.startsWith('prev| ') ? l : 'prev| $l');
        }
      }
      if (_lines.isNotEmpty) _due = true;
      if (_always) f.writeAsStringSync('');
      final c = File('${Directory.systemTemp.path}/hazel-crash.txt');
      if (_always && c.existsSync() && c.lengthSync() > 0) {
        final when = c.lastModifiedSync().toUtc().toIso8601String();
        final all = c.readAsStringSync().split('\n');
        for (final l in all.skip(all.length > 160 ? all.length - 160 : 0)) {
          if (l.isNotEmpty) _lines.add('CRASH $when| $l');
        }
        c.writeAsStringSync('');
      }
    } catch (_) {}
    add('start ${Platform.operatingSystemVersion}');
  }

  static String get _file => '${Directory.systemTemp.path}/hazel-diag.txt';
  static int get _now => DateTime.now().difference(_t0).inMilliseconds;
  static String _sec(int ms) => (ms / 1000).toStringAsFixed(2);

  static void add(String line) {
    if (!on) return;
    final l = '${_sec(_now)} ${hideKeys(line)}';
    _lines.add(l);
    if (_lines.length > 400) _lines.removeRange(0, _lines.length - 400);
    if (_always) {
      try {
        File(_file).writeAsStringSync('$l\n', mode: FileMode.append);
      } catch (_) {}
      // 要进后台了：马上发，过会儿可能就没机会了
      if (line.startsWith('lifecycle paused') || line.startsWith('lifecycle hidden')) return unawaited(_flush());
    }
    if (_always && (line.contains('error') || line.contains('failed'))) return _urgent();
    if (_always || _due) _timer ??= Timer(const Duration(seconds: 60), _flush);
  }

  /// 出事了（卡住、跳转很久）：把本机代理这阵子的经过也附上，马上发
  static void trouble(String line) {
    if (!on) return;
    add(line);
    final now = _now;
    add('proxy ${MediaProxy.i.brief()}');
    if (_net.isNotEmpty) {
      // 只要最近十五秒的；时间写成「多少秒之前」
      final near = _net.where((e) => now - e.$1 < 15000).toList();
      add('net ${near.skip(near.length > _netKeep ? near.length - _netKeep : 0).map((e) => '-${_sec(now - e.$1)} ${e.$2}').join(' | ')}');
      _net.clear(); // 下一次出事只附新的
    }
    _urgent();
  }

  static void _urgent() {
    _due = true;
    // 先落盘：人等烦了把应用关掉，下次打开还能补发
    if (!_always) _save();
    final wait = _gap - DateTime.now().difference(_sentAt);
    if (_always || wait <= Duration.zero) {
      unawaited(_flush());
    } else {
      _timer?.cancel();
      _timer = Timer(wait, _flush);
    }
  }

  static void _save() {
    try {
      File(_file).writeAsStringSync(_lines.map((l) => '$l\n').join());
    } catch (_) {}
  }

  static Future<void> _flush() async {
    _timer?.cancel();
    _timer = null;
    if (_sending || _lines.isEmpty) return;
    final api = server();
    // 还没登录：留着，等登录以后再记下一笔时一起发
    if (api == null) return;
    _sending = true;
    final batch = List.of(_lines), trouble = _due;
    _due = false;
    var ok = false;
    try {
      final app = await Native.info();
      ok = await api.diagReport({'app': app['versionName'], 'os': Platform.operatingSystem, 'osVersion': Platform.operatingSystemVersion, 'model': app['model'], if (trouble) 'trouble': true, 'events': batch});
    } catch (_) {}
    _sentAt = DateTime.now();
    if (ok) {
      final sent = batch.toSet();
      _lines.removeWhere(sent.contains); // 发的这会儿又记了新的、挤掉了旧的：按内容去掉，不按条数
      _always || _due ? _save() : _drop();
    } else {
      _due = _due || trouble;
    }
    _sending = false;
    if (_lines.isNotEmpty && (_always || _due)) _timer ??= Timer(_always ? const Duration(seconds: 60) : _gap, _flush);
  }

  static void _drop() {
    try {
      final f = File(_file);
      if (f.existsSync()) f.deleteSync();
    } catch (_) {}
  }

  @visibleForTesting
  static void reset() {
    _timer?.cancel();
    _timer = null;
    _lines.clear();
    _net.clear();
    _due = _sending = false;
    _sentAt = DateTime(0);
    _drop();
  }
}
