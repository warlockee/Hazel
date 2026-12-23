// iPhone / iPad 上的诊断记录：这两个平台没有真机可测，也拿不到系统的崩溃记录，
// 所以把播放、前后台、画中画这几件事的经过记下来，发到自己的服务器（<server>/k/<会话>/diag/report，和崩溃报告同一个口子）。
// 只在 iOS 上记；只发到用户登录的那台服务器。
import 'dart:async';
import 'dart:io';

import 'native.dart';
import 'sharelink.dart';
import 'store.dart';

class IosDiag {
  static final _lines = <String>[];
  static final _t0 = DateTime.now();
  static Timer? _timer;
  static bool _sending = false;

  static void init() {
    if (!Platform.isIOS) return;
    Native.diagLog = add;
    // 上次没来得及发出去的（应用被系统杀掉 / 崩溃之前的最后几行最有用），和原生那边记下的崩溃现场
    try {
      final f = File(_file);
      if (f.existsSync()) {
        for (final l in f.readAsLinesSync()) {
          if (l.isNotEmpty) _lines.add('prev| $l');
        }
      }
      f.writeAsStringSync('');
      final c = File('${Directory.systemTemp.path}/hazel-crash.txt');
      if (c.existsSync() && c.lengthSync() > 0) {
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

  static String get _file => '${Directory.systemTemp.path}/hazel-iosdiag.txt';

  static void add(String line) {
    if (!Platform.isIOS) return;
    final ms = DateTime.now().difference(_t0).inMilliseconds;
    final l = '${(ms / 1000).toStringAsFixed(2)} ${hideKeys(line)}';
    _lines.add(l);
    try {
      File(_file).writeAsStringSync('$l\n', mode: FileMode.append);
    } catch (_) {}
    // 要进后台了：马上发，过会儿可能就没机会了
    if (line.startsWith('lifecycle paused') || line.startsWith('lifecycle hidden')) unawaited(_flush());
    if (_lines.length > 400) _lines.removeRange(0, _lines.length - 400);
    // 平时攒一分钟发一次（服务器只留最近 200 份报告，发太勤会把别的设备的崩溃报告挤掉）；出了事的那几种马上发
    if (line.startsWith('STALL') || line.contains('error') || line.contains('failed')) {
      unawaited(_flush());
      return;
    }
    _timer ??= Timer(const Duration(seconds: 60), _flush);
  }

  static Future<void> _flush() async {
    _timer?.cancel();
    _timer = null;
    final api = Store.i.api;
    if (_sending || _lines.isEmpty) return;
    if (api == null) {
      // 还没登录上：过会儿再试，别把开头那几行丢了
      _timer = Timer(const Duration(seconds: 4), _flush);
      return;
    }
    _sending = true;
    final batch = List.of(_lines);
    try {
      final app = await Native.info();
      final ok = await api.diagReport({'app': app['versionName'], 'os': 'ios', 'osVersion': Platform.operatingSystemVersion, 'model': app['model'], 'events': batch});
      if (ok) {
        _lines.removeRange(0, batch.length.clamp(0, _lines.length));
        try {
          File(_file).writeAsStringSync(_lines.map((l) => '$l\n').join(), flush: true);
        } catch (_) {}
      }
    } catch (_) {}
    _sending = false;
    if (_lines.isNotEmpty) _timer ??= Timer(const Duration(seconds: 60), _flush);
  }
}
