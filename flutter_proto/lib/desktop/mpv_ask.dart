// 和播放内核说话，但不让界面线程等。
//
// media_kit 的 getProperty / setProperty 是当场等回音的：内核手上正忙（开解码器、开声音输出、按新尺寸重建画面输出）的话，要等它忙完——
// 几十到几百毫秒。界面线程这么一等，界面不动，正在放的画面也跟着停（画面要它转手才上得了屏）。而下一部总是在正放着的时候准备的，
// 所以放片期间一律用这里的：tell 发出去就走；ask / untilLanded 到后台线程上去等。
import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:media_kit/media_kit.dart';
// ignore: implementation_imports
import 'package:media_kit/src/player/native/core/native_library.dart';

typedef _GetC = Pointer<Utf8> Function(Pointer<Void>, Pointer<Utf8>);
typedef _FreeC = Void Function(Pointer<Void>);

class _Core {
  _Core(String lib, int at) : ctx = Pointer.fromAddress(at) {
    final l = DynamicLibrary.open(lib);
    _get = l.lookupFunction<_GetC, _GetC>('mpv_get_property_string');
    _free = l.lookupFunction<_FreeC, void Function(Pointer<Void>)>('mpv_free');
  }
  final Pointer<Void> ctx;
  late final _GetC _get;
  late final void Function(Pointer<Void>) _free;
  String get(String k) {
    final n = k.toNativeUtf8(), v = _get(ctx, n);
    calloc.free(n);
    if (v == nullptr) return '';
    final s = v.toDartString();
    _free(v.cast());
    return s;
  }
}

/// 还在后台问着的：播放器要销毁得等它们问完（见 settle），不然问到一半对象没了会崩
final _open = Expando<Set<Future<void>>>();

// 单独一个函数：送到后台线程的闭包会把同一层里被捕获的变量全带上，混进发不过去的（Future）就报错
Future<T> _spawn<T>(T Function(String lib, int at) job, String lib, int at) => Isolate.run(() => job(lib, at));

Future<T> _with<T>(NativePlayer np, T Function(String lib, int at) job) async {
  final at = await np.handle;
  if (np.disposed) throw StateError('disposed');
  final r = _spawn(job, NativeLibrary.path, at);
  final set = _open[np] ??= {}, mark = r.then<void>((_) {}, onError: (_) {});
  set.add(mark);
  unawaited(mark.then((_) => set.remove(mark)));
  return r;
}

/// 等后台问着的都问完；销毁播放器之前叫
Future<void> settle(NativePlayer np) => Future.wait([...?_open[np]]);

/// 问一个属性；拿不到是空串
Future<String> ask(NativePlayer np, String k) => _with(np, _askJob(k)).catchError((_) => '');
String Function(String, int) _askJob(String k) => (lib, at) => _Core(lib, at).get(k);

/// 设一个值
Future<void> tell(NativePlayer np, String k, String v) => np.command(['set', k, v]);

/// 等打开 / 跳转落定（新位置的画面出来了），最多等 ms 毫秒
Future<void> untilLanded(NativePlayer np, int ms) => _with(np, _landJob(ms)).catchError((_) {});
void Function(String, int) _landJob(int ms) => (lib, at) {
      final c = _Core(lib, at), sw = Stopwatch()..start();
      while (sw.elapsedMilliseconds < ms && c.get('seeking') == 'yes') {
        sleep(const Duration(milliseconds: 8));
      }
    };

/// 一共跳转过几回（拖进度、快进快退）。盯画面时跳转过，停的那一下就是跳转本身，不是顿
var seekCount = 0;

/// 盯着画面走 ms 毫秒（从第二帧算起）：第二帧多久出来的、之后最久停了多久、停在第几毫秒、一共几帧
Future<({int first, int worst, int at, int frames})?> watchFrames(NativePlayer np, int ms) => _with(np, _watchJob(ms)).then<({int first, int worst, int at, int frames})?>((v) => v).catchError((_) => null);
({int first, int worst, int at, int frames}) Function(String, int) _watchJob(int ms) => (lib, at) {
      final c = _Core(lib, at), sw = Stopwatch()..start();
      var last = '', n = 0, t = 0, begin = 0, worst = 0, where = 0;
      while (n < 2 ? sw.elapsedMilliseconds < 2 * ms : sw.elapsedMilliseconds - begin < ms) {
        final p = c.get('time-pos'), now = sw.elapsedMilliseconds;
        if (p.isNotEmpty && p != last) {
          last = p;
          n++;
          if (n == 2) begin = now;
          if (n > 2 && now - t > worst) (worst, where) = (now - t, t - begin);
          t = now;
        }
        sleep(const Duration(milliseconds: 6));
      }
      return (first: begin, worst: worst, at: where, frames: n);
    };
