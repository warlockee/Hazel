// 给本机的视频改名：本机视频页里选中一部、电脑上卡片的「…」、播放页的「更多」（电脑还有 F2），出来的都是这一个框。
// 改的是主名，扩展名留在框的右边，改不到（改掉了系统就认不出是视频）。
// iPhone 的「照片」不让别的 App 改文件名：名字只记在 Hazel 里（Store.names），框里照实写明；清空就变回原来的。
// 真正动手的在 Native.renameVideo。
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'api.dart';
import 'delete.dart';
import 'feed.dart';
import 'lang.dart';
import 'movefile.dart' show NameTaken;
import 'native.dart';
import 'store.dart';

/// 片名.mkv → (片名, .mkv)；没有扩展名、或者点后面不像扩展名的（第 2.5 集、2025），整个都算名字
(String, String) splitName(String name) {
  final m = RegExp(r'^(.+)(\.(?=[0-9]*[A-Za-z])[A-Za-z0-9]{1,5})$').firstMatch(name);
  return m == null ? (name, '') : (m[1]!, m[2]!);
}

abstract final class LocalNames {
  static final _done = StreamController<({String from, String to, String name})>.broadcast();
  /// 刚改好名字的一部：原来的地址、现在的地址（安卓和「照片」里的不变）、现在的名字
  static Stream<({String from, String to, String name})> get done => _done.stream;

  /// iPhone 上从别的 App 的文件夹里打开的（file:）：系统只借给我们这一个文件，改不了名
  static bool can(Film f) => LocalVideos.canDelete(f) && !(Platform.isIOS && f.localUri!.startsWith('file:'));

  /// name：现在显示的名字。slot：正放着的就是它
  static Future<void> rename(BuildContext context, String uri, String name, {Slot? slot}) {
    final photo = uri.startsWith('ph:'), alias = photo ? Store.i.names[uri] : null;
    final (base, ext) = alias != null ? (alias, '') : splitName(name);
    return showDialog<void>(
      context: context,
      builder: (_) => _RenameBox(base: base, ext: photo ? '' : ext, photo: photo, named: alias != null, save: (n) => photo ? _alias(uri, n, slot) : _file(uri, n, slot)),
    );
  }

  static void _tell(String from, String to, String name, Slot? slot) {
    final f = slot?.film;
    if (f != null) {
      f
        ..localUri = to
        ..title = name;
    }
    Store.i.renameLocal(from, to, name);
    _done.add((from: from, to: to, name: name));
  }

  static Future<String?> _alias(String uri, String name, Slot? slot) async {
    Store.i.setName(uri, name);
    _tell(uri, uri, name.isNotEmpty ? name : '${(await Native.videoCard({'uri': uri}, thumb: false))['name'] ?? L.video}', slot);
    return null;
  }

  /// 成了是 null；在系统的框里点了取消是空的；没成是一句为什么
  static Future<String?> _file(String uri, String name, Slot? slot) async {
    final playing = slot?.ctl?.value.isPlaying == true;
    // 安卓的系统会盖上来问一句
    final paused = playing && Platform.isAndroid;
    if (paused) await slot!.pause();
    var closed = false;
    Future<String?> go() async {
      try {
        final r = await Native.renameVideo(uri, name);
        if (r == null) return '';
        _tell(uri, r.$1, r.$2, slot);
        return null;
      } on NameTaken {
        return L.renameTaken;
      } catch (_) {
        // Windows 上正放着的文件可能不让动：关掉再来一次，改好了从原处接着放
        if (!Platform.isWindows || slot == null || closed) return L.renameFailed;
        closed = true;
        await slot.letGo();
        return go();
      }
    }

    final why = await go();
    if (closed) slot!.retry();
    if (playing && (paused || closed)) unawaited(slot!.play());
    return why;
  }
}

class _RenameBox extends StatefulWidget {
  const _RenameBox({required this.base, required this.ext, required this.photo, required this.named, required this.save});
  final String base, ext;
  /// 「照片」里的；named：已经起过名字（可以清空）
  final bool photo, named;
  final Future<String?> Function(String name) save;
  @override
  State<_RenameBox> createState() => _RenameBoxState();
}

class _RenameBoxState extends State<_RenameBox> {
  late final ctl = TextEditingController(text: widget.base)..selection = TextSelection(baseOffset: 0, extentOffset: widget.base.length);
  bool busy = false;
  /// 上回保存没成的原因；一改字就清掉
  String? failed;

  @override
  void dispose() {
    ctl.dispose();
    super.dispose();
  }

  String get next => ctl.text.trim();
  String? get wrong {
    if (widget.photo || next == widget.base) return null;
    if (RegExp(r'[\\/:*?"<>|]').hasMatch(next)) return L.renameBadChars;
    if (next.startsWith('.')) return L.renameDot; // 前面带点的，系统当成隐藏文件，列表里就没了
    return null;
  }

  bool get ok => !busy && next != widget.base && (next.isNotEmpty || widget.named) && wrong == null;

  Future<void> save() async {
    if (!ok) return;
    setState(() {
      busy = true;
      failed = null;
    });
    final why = await widget.save(widget.photo ? next : '$next${widget.ext}');
    if (!mounted) return;
    if (why == null) return Navigator.pop(context);
    setState(() {
      busy = false;
      failed = why.isEmpty ? null : why;
    });
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(L.renameVideo),
        content: SizedBox(
          width: 400,
          child: TextField(
            controller: ctl,
            autofocus: true,
            minLines: 1,
            maxLines: 3,
            keyboardType: TextInputType.text,
            textInputAction: TextInputAction.done,
            inputFormatters: [FilteringTextInputFormatter.singleLineFormatter],
            onChanged: (_) => setState(() => failed = null),
            onEditingComplete: save, // 没存成的话焦点留在框里
            decoration: InputDecoration(
              border: const OutlineInputBorder(),
              suffixText: widget.ext.isEmpty ? null : widget.ext,
              helperText: widget.photo ? (widget.named ? L.renamePhotoAgain : L.renamePhoto) : null,
              helperMaxLines: 4,
              errorText: failed ?? wrong,
              errorMaxLines: 3,
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(L.cancel)),
          FilledButton(onPressed: ok ? save : null, child: Text(L.save)),
        ],
      );
}
