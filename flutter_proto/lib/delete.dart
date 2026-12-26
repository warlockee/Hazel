// 从本机删视频：本机视频页里选几部删，或者边看边删（播放页上的「删除」，删完接着放下一部）。
// 问不问、删到哪儿，各平台不一样：
// - 安卓 11 起、iPhone 的「照片」：系统自己弹框问（iPhone 删了的进「最近删除」，留 30 天）
// - 安卓 10 及以前、iPhone 上 Hazel 文件夹里的：系统不问，我们问；删了找不回来
// - 电脑：我们问；进回收站 / 废纸篓
// 真正动手的在 Native.deleteVideos。
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import 'api.dart';
import 'desktop/theme.dart' show isDesktop;
import 'feed.dart';
import 'lang.dart';
import 'native.dart';
import 'openfile.dart';
import 'sharelink.dart';
import 'store.dart';
import 'ui.dart';

abstract final class LocalVideos {
  static final _gone = StreamController<Set<String>>.broadcast();
  /// 刚从本机删掉的几部（地址）：列表照着拿掉
  static Stream<Set<String>> get gone => _gone.stream;

  /// 电脑上只有 file:// 的是真文件
  static bool canDelete(Film f) => f is! ShareFilm && f.localUri != null && (isDesktop ? f.localUri!.startsWith('file:') : OpenFile.isFile(f.localUri!));

  /// films：地址 → 名字。返回真的删掉了的。ready：人点了头、动手之前要做的
  static Future<Set<String>> delete(BuildContext context, Map<String, String> films, {Future<void> Function()? ready}) async {
    final r = await Native.deleteVideos([...films.keys], () async {
      if (!context.mounted || !await _ask(context, films.values.toList())) return false;
      await ready?.call();
      return true;
    });
    if (r == null) {
      toast(L.deleteFailed);
      return const {};
    }
    final gone = r.toSet();
    if (gone.isEmpty) return gone;
    Store.i.names.removeWhere((k, _) => gone.contains(k));
    Store.i.forgetLocals(gone);
    _gone.add(gone);
    toast(L.deleted);
    return gone;
  }

  /// 删正放着的这部：先停下来问，没删就接着放
  static Future<bool> deletePlaying(BuildContext context, Slot s) async {
    final playing = s.ctl?.value.isPlaying == true, uri = s.film.localUri!;
    var closed = false;
    await s.pause();
    if (!context.mounted) return false;
    final gone = await delete(context, {uri: s.film.title}, ready: () async {
      if (!Platform.isWindows) return;
      closed = true;
      await s.letGo();
    });
    if (gone.contains(uri)) {
      s.gone = true;
      return true;
    }
    if (closed) s.retry();
    if (playing) unawaited(s.play());
    return false;
  }

  static Future<bool> _ask(BuildContext context, List<String> names) async =>
      await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(names.length == 1 ? L.deleteOneTitle : L.deleteManyTitle(names.length)),
          content: Text([if (names.length == 1) names.first, isDesktop ? (Platform.isMacOS ? L.deleteToTrash : L.deleteToBin) : L.deleteForever].join('\n\n')),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: Text(L.cancel)),
            FilledButton(autofocus: true, onPressed: () => Navigator.pop(c, true), child: Text(L.delete)),
          ],
        ),
      ) ??
      false;
}
