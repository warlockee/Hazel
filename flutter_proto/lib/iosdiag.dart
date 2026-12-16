// iPhone / iPad 上的诊断记录：这两个平台没有真机可测，也拿不到系统的崩溃记录，
// 所以把播放、前后台、画中画这几件事的经过记下来，发到自己的服务器（<server>/k/<会话>/diag/report，和崩溃报告同一个口子）。
// 只在 iOS 上记；只发到用户登录的那台服务器。
import 'dart:async';
import 'dart:io';

import 'native.dart';
import 'store.dart';

class IosDiag {
  static final _lines = <String>[];
  static final _t0 = DateTime.now();
  static Timer? _timer;
  static bool _sending = false;

  static void init() {
    if (!Platform.isIOS) return;
    Native.diagLog = add;
    add('start ${Platform.operatingSystemVersion}');
  }

  static void add(String line) {
    if (!Platform.isIOS) return;
    final ms = DateTime.now().difference(_t0).inMilliseconds;
    _lines.add('${(ms / 1000).toStringAsFixed(2)} $line');
    if (_lines.length > 400) _lines.removeRange(0, _lines.length - 400);
    // 攒 4 秒发一次
    _timer ??= Timer(const Duration(seconds: 4), _flush);
  }

  static Future<void> _flush() async {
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
      if (ok) _lines.removeRange(0, batch.length.clamp(0, _lines.length));
    } catch (_) {}
    _sending = false;
    if (_lines.isNotEmpty) _timer ??= Timer(const Duration(seconds: 4), _flush);
  }
}
