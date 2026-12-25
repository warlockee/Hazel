// 屏幕常亮：正在放片、或者开着全屏赏画的时候，不让系统自动熄屏。谁要谁登记，都不要了才放开。
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

abstract final class Awake {
  static final _by = <Object, bool>{};
  static bool _on = false;

  /// film：是在放片（闲时挂画要让开）
  static void hold(Object who, bool on, {bool film = false}) {
    if (on) {
      _by[who] = film;
    } else {
      _by.remove(who);
    }
    if (_by.isNotEmpty == _on) return;
    _on = _by.isNotEmpty;
    unawaited(toggle(_on).catchError((_) {}));
  }

  static bool get playing => _by.values.contains(true);

  @visibleForTesting
  static Future<void> Function(bool on) toggle = (on) => WakelockPlus.toggle(enable: on);
}
