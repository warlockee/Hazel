// 电脑上把文件移到回收站（Windows 用系统的 SHFileOperation；Linux 用 gio）。Mac 在 macos/Runner/AppDelegate.swift。
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';

/// uris：file:// 地址。返回移走了的那几个（人在系统的框里点了否是空的）；一个都没成是 null
Future<List<String>?> recycle(List<String> uris) async {
  final gone = <String>[];
  var no = false;
  for (final u in uris) {
    final f = File(Uri.parse(u).toFilePath());
    if (!await f.exists()) continue;
    // 正放着的刚关掉，系统可能还要一小会儿才放开这个文件
    for (var i = 0; i < 10; i++) {
      if (Platform.isWindows) {
        final path = f.path;
        final code = await Isolate.run(() => _shell(path));
        // 没有回收站的盘（U 盘、网络盘），系统会另问一句「彻底删除吗」，人点了否
        if (no = code == _aborted) break;
      } else {
        await Process.run('gio', ['trash', f.path]);
      }
      if (!await f.exists()) {
        gone.add(u);
        break;
      }
      await Future.delayed(const Duration(milliseconds: 200));
    }
  }
  return gone.isEmpty && !no ? null : gone;
}

const _aborted = -1;

/// SHFILEOPSTRUCTW（64 位的排法）
final class _Op extends Struct {
  @IntPtr()
  external int hwnd;
  @Uint32()
  external int func;
  external Pointer<Utf16> from;
  external Pointer<Utf16> to;
  @Uint16()
  external int flags;
  @Int32()
  external int aborted;
  external Pointer<Void> map;
  external Pointer<Utf16> title;
}

int _shell(String path) {
  final run = DynamicLibrary.open('shell32.dll').lookupFunction<Int32 Function(Pointer<_Op>), int Function(Pointer<_Op>)>('SHFileOperationW');
  final op = calloc<_Op>(), from = '$path\u0000'.toNativeUtf16(); // 要两个 0 结尾
  try {
    op.ref
      ..func = 3 // 删除
      ..from = from
      // 进回收站 | 不再问 | 不画进度 | 不弹错误 | 进不了回收站时还是要问
      ..flags = 0x0040 | 0x0010 | 0x0004 | 0x0400 | 0x4000;
    final code = run(op);
    return op.ref.aborted != 0 ? _aborted : code;
  } finally {
    calloc.free(op);
    malloc.free(from);
  }
}
