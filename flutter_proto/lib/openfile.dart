// 直接播一个文件或网址，不经服务端（没连服务器也能用）：
// - 系统的「打开方式」/ 默认播放器：安卓由 intent 送来 content:// 或 file://；Windows 由安装程序登记的文件关联
//   以 `Hazel.exe "file:<路径>"` 启动（已经开着时 app_links 把这个参数转给那个窗口）。两者都从 links.dart 进到这里
// - App 里的「打开文件或网址」：手机用系统的文件选择器（原生通道），桌面用 file_selector
// - 别人分享来的链接（sharelink.dart）：点开、或者粘在任何一个能粘的地方
// 播放页就是平常那个（手势、全屏、倍速都一样），只是没有收藏 / 待播 / 详情 / 服务端字幕；看到哪了记在本机。
import 'dart:io';

import 'package:file_selector_platform_interface/file_selector_platform_interface.dart' as fs;
import 'package:flutter/material.dart';

import 'api.dart';
import 'desktop/theme.dart';
import 'feed.dart';
import 'native.dart';
import 'rename.dart';
import 'sharelink.dart';
import 'store.dart';
import 'ui.dart';
import 'lang.dart';

const videoExts = ['mkv', 'mp4', 'm4v', 'mov', 'avi', 'wmv', 'flv', 'webm', 'ts', 'm2ts', 'mts', 'mpg', 'mpeg', 'vob', '3gp', 'rmvb', 'rm', 'asf', 'ogv'];

class OpenFile {
  static final _page = GlobalKey<_LocalPageState>();

  static bool _is(String link, String schemes) => RegExp('^($schemes):', caseSensitive: false).hasMatch(link);
  /// iPhone / iPad 上打开时才换成文件地址的（见 Slot._start）。ph：「照片」里的一部；doc：Hazel 自己文件夹里的一部
  static bool isHeld(String link) => _is(link, 'ph|doc');
  static bool isFile(String link) => _is(link, 'content|file|ph|doc');
  static bool isUrl(String link) => _is(link, 'https?');

  /// Windows 命令行来的 file:C:\目录\片.mkv（不是合法的 URI）→ file:///C:/目录/片.mkv；其它原样
  static String normalize(String link, {bool? windows}) {
    final uri = link.trim();
    if (!_is(uri, 'file') || uri.startsWith('file://')) return uri;
    return Uri.file(uri.substring(5), windows: windows ?? Platform.isWindows).toString();
  }

  /// link：content://…、file://…、http(s)://…，或 Windows 命令行来的 file:C:\目录\片.mkv
  /// next：本机视频列表点进来的——给出已经排进播放页的那几部（地址），返回接下来的一部备选（没有就 null）。
  /// 播放页每放到一部才问一次下一部，不用把整个列表带进来
  static Future<void> open(String link, {Film? Function(List<String> shown)? next}) async {
    final share = isFile(link) ? null : ShareLink.parse(link);
    final uri = share?.uri ?? normalize(link);
    // 片名要连上才知道：看过的先用上次记下的
    final film = share != null
        ? ShareFilm(share, Store.i.locals.where((l) => l.uri == uri).firstOrNull?.title ?? L.sharedFilm)
        : Film.local(uri, await _title(uri));
    // 首页的信息流默认静音；自己点开的文件当然要有声音
    if (Store.i.muted) Store.i.setMuted(false);
    await _shown();
    final cur = _page.currentState;
    if (cur != null) return cur.show(film, next);
    final page = _LocalPage(key: _page, film: film, next: next);
    await pushPage(page);
  }

  /// 冷启动时链接可能比第一帧界面先到：等界面出来
  static Future<void> _shown() async {
    for (var i = 0; i < 100 && navKey.currentState == null; i++) {
      await Future.delayed(const Duration(milliseconds: 50));
    }
  }

  /// 粘来 / 点来的是分享链接就放起来，返回 true；链接缺了一截的说一声，也算处理过了
  static bool tryShare(String? text) {
    if (ShareLink.broken(text)) {
      _shown().then((_) => toast(L.shareWhyDenied, d: const Duration(seconds: 4)));
      return true;
    }
    if (ShareLink.parse(text) == null) return false;
    open(text!);
    return true;
  }

  static Future<String> _title(String uri) async {
    if (Platform.isAndroid && uri.startsWith('content:')) {
      final n = await Native.displayName(uri);
      if (n != null && n.isNotEmpty) return n;
    }
    if (uri.startsWith('ph:')) return Store.i.names[uri] ?? '${(await Native.videoCard({'uri': uri}, thumb: false))['name'] ?? L.video}';
    final u = Uri.tryParse(uri);
    final last = u == null ? '' : u.pathSegments.where((s) => s.isNotEmpty).lastOrNull ?? '';
    return last.isNotEmpty ? last : (u?.host.isNotEmpty == true ? u!.host : L.video);
  }

  /// 选一个本机的视频文件来播
  static Future<void> pick() async {
    try {
      if (!isDesktop) {
        Native.onCloudFetch = () => toast(L.cloudFetching, d: const Duration(seconds: 4));
        final uri = await Native.pickVideo(videoExts);
        if (uri != null) await open(uri);
        return;
      }
      final f = await fs.FileSelectorPlatform.instance.openFile(acceptedTypeGroups: [
        fs.XTypeGroup(label: L.video, extensions: videoExts, uniformTypeIdentifiers: ['public.movie', 'public.audiovisual-content']),
        fs.XTypeGroup(label: L.allFiles),
      ]);
      if (f != null) await open(Uri.file(f.path).toString());
    } catch (e) {
      toast(L.pickerFailed);
    }
  }

  /// 「打开文件或网址」对话框
  static Future<void> prompt(BuildContext context) async {
    final ctl = TextEditingController();
    final r = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(L.openFileOrUrl),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          TextField(
            controller: ctl,
            keyboardType: TextInputType.url,
            autocorrect: false,
            decoration: InputDecoration(hintText: L.urlHint, border: OutlineInputBorder()),
            onSubmitted: (v) => Navigator.pop(c, v),
          ),
          if (Platform.isIOS) Padding(padding: const EdgeInsets.only(top: 14), child: Text(L.filesHint, style: TextStyle(color: Theme.of(c).hintColor, fontSize: 13, height: 1.45))),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, ''), child: Text(L.chooseLocalFile)),
          TextButton(onPressed: () => Navigator.pop(c), child: Text(L.cancel)),
          FilledButton(onPressed: () => Navigator.pop(c, ctl.text), child: Text(L.play)),
        ],
      ),
    );
    if (r == null) return;
    final url = r.trim();
    if (url.isEmpty) return pick();
    if (tryShare(url)) return;
    if (!isUrl(url)) return toast(L.urlMustHttp);
    await open(url);
  }
}

/// 放一个本地文件的页面；已经开着时又来一个文件，就地换成新的
class _LocalPage extends StatefulWidget {
  const _LocalPage({super.key, required this.film, this.next});
  final Film film;
  final Film? Function(List<String> shown)? next;
  @override
  State<_LocalPage> createState() => _LocalPageState();
}

class _LocalPageState extends State<_LocalPage> {
  late Film film = widget.film;
  late Film? Function(List<String> shown)? next = widget.next;
  late final shown = <String>[film.localUri!];
  /// 换一次加一：同一条分享链接再点一次（上回没打开）也要重新来
  int gen = 0;
  late final _named = LocalNames.done.listen((r) {
    final at = shown.indexOf(r.from);
    if (at >= 0) shown[at] = r.to;
  });

  @override
  void initState() {
    super.initState();
    _named;
  }

  @override
  void dispose() {
    _named.cancel();
    super.dispose();
  }

  void show(Film f, Film? Function(List<String> shown)? n) {
    final cur = film;
    if (cur is ShareFilm && cur.localUri == f.localUri && !cur.failed) return; // 正放着的就是它
    setState(() {
      film = f;
      if (f is ShareFilm) gen++;
      next = n;
      shown
        ..clear()
        ..add(f.localUri!);
    });
  }

  Future<List<Film>> _more() async {
    final f = next?.call(shown);
    if (f == null) return const [];
    shown.add(f.localUri!);
    return [f];
  }

  @override
  Widget build(BuildContext context) {
    final f = film;
    return f is ShareFilm ? ListenableBuilder(listenable: f.name, builder: (_, _) => _player()) : _player();
  }

  Widget _player() =>
      PlayerPage(key: ValueKey((film.id, gen)), api: Store.i.api ?? Api(''), films: [film], index: 0, title: film.title, loadMore: next == null ? null : _more);
}
