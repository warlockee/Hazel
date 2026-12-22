// 本机视频页：主界面的第一个标签，打开 App 先看到它（main.dart 的 Landing / Shell）；「我的」里也有入口。
// - 安卓：列出系统媒体库里的全部视频（要「读取视频」权限），带缩略图、片长、大小、看到哪了；点一行就播
// - 其它平台没有统一的媒体库：一个「打开视频文件」按钮 + 最近播放（桌面；iPhone 上文件的访问权留不住，不列）
// 播放走 openfile.dart，不经服务器。
import 'dart:io';
import 'dart:typed_data';

import 'api.dart' show Film;
import 'brand.dart';
import 'package:flutter/material.dart';

import 'desktop/theme.dart';
import 'native.dart';
import 'openfile.dart';
import 'scene.dart';
import 'profile.dart';
import 'store.dart';
import 'lang.dart';

class LocalHome extends StatefulWidget {
  const LocalHome({super.key, this.embedded = false, this.bottomInset = 0});
  /// 作为主界面的一个标签页：没有返回键，底下给标签栏留位置
  final bool embedded;
  final double bottomInset;
  @override
  State<LocalHome> createState() => _LocalHomeState();
}

class _LocalHomeState extends State<LocalHome> with WidgetsBindingObserver {
  List<Map>? videos;
  bool denied = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // 不一打开就弹系统的权限框：先说明要它做什么，点了「允许」才问
    _load(ask: false);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // 从别的应用回来（可能刚拍了 / 下了新视频，或者去设置里给了权限）
  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed && (videos != null || denied)) _load(ask: false);
  }

  Future<void> _load({bool ask = true}) async {
    if (!Platform.isAndroid) return;
    final v = await Native.localVideos(ask: ask);
    if (!mounted) return;
    setState(() {
      denied = v == null;
      if (v != null) videos = v;
    });
  }

  /// 接在后面的一部：列表里排在最后那部之后、还没排进播放页的第一部（到底了从头找）
  Film? _next(List<String> shown) {
    final vs = videos;
    if (vs == null || vs.isEmpty) return null;
    final at = vs.indexWhere((v) => '${v['uri']}' == shown.last);
    for (var k = 1; k <= vs.length; k++) {
      final v = vs[(at + k) % vs.length];
      if (!shown.contains('${v['uri']}')) return Film.local('${v['uri']}', '${v['name'] ?? L.video}');
    }
    return null;
  }

  Future<void> _play(String uri, {bool fromList = false}) async {
    await OpenFile.open(uri, next: fromList ? _next : null);
    if (mounted) setState(() {}); // 回来后进度条要更新
  }

  @override
  Widget build(BuildContext context) {
    final recent = isDesktop ? Store.i.locals : const <LocalHist>[];
    final vs = videos;
    return ScenePage(
          art: Art.tree,
          title: L.localVideos,
          back: !widget.embedded,
          // 空着的时候下面有一幅大的
          header: Platform.isAndroid ? !denied && (vs == null || vs.isNotEmpty) : recent.isNotEmpty,
          actions: [if (widget.embedded) IconButton(onPressed: () => SettingsPage.open(), icon: const Icon(Icons.settings_outlined), tooltip: L.settings)],
          bottom: 32 + widget.bottomInset,
          onRefresh: () => _load(ask: false),
          children: [
            Row(children: [
              const Spacer(),
              TextButton.icon(onPressed: () => OpenFile.prompt(context), icon: const Icon(Icons.folder_open_rounded, size: 18), label: Text(L.openFileOrUrl)),
            ]),
            const SizedBox(height: 4),
            if (Platform.isAndroid) ...[
              if (denied)
                _empty(L.localPermTitle, L.localPermBody, L.allowVideos, _load)
              else if (vs == null)
                const Padding(padding: EdgeInsets.only(top: 80), child: Center(child: CircularProgressIndicator()))
              else if (vs.isEmpty)
                _empty(L.localEmpty, '', L.openFileOrUrl, () => OpenFile.prompt(context))
              else
                for (final v in vs) _Row(key: ValueKey(v['uri']), v: v, onTap: () => _play('${v['uri']}', fromList: true)),
            ] else ...[
              // 有最近播放的：列表优先，不放画
              if (recent.isEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: QuietScene(
                    title: L.localStart,
                    note: isDesktop ? L.openWithDesktop : L.openWithMobile,
                    action: FilledButton.icon(onPressed: OpenFile.pick, icon: const Icon(Icons.play_circle_outline_rounded), label: Text(L.openVideoFile)),
                  ),
                )
              else
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Align(alignment: Alignment.centerLeft, child: FilledButton.icon(onPressed: OpenFile.pick, icon: const Icon(Icons.play_circle_outline_rounded), label: Text(L.openVideoFile))),
                ),
              if (recent.isNotEmpty) ...[
                const SizedBox(height: 28),
                Text(L.recentlyPlayed, style: Brand.title(20, Theme.of(context).colorScheme.onSurface)),
                const SizedBox(height: 4),
                for (final h in recent)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.movie_outlined),
                    title: Text(h.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: h.t > 0 && h.dur > 0 ? Text('${L.watchedTo(_clock(h.t))} / ${_clock(h.dur)}') : null,
                    onTap: () => _play(h.uri),
                  ),
              ],
            ],
          ],
    );
  }

  Widget _empty(String title, String body, String action, VoidCallback onTap) => Padding(
        padding: const EdgeInsets.only(top: 8),
        child: QuietScene(title: title, body: body, action: FilledButton(onPressed: onTap, child: Text(action))),
      );
}

String _clock(num sec) {
  final t = sec.round(), h = t ~/ 3600, m = (t % 3600) ~/ 60, s = t % 60;
  String two(int n) => n.toString().padLeft(2, '0');
  return h > 0 ? '$h:${two(m)}:${two(s)}' : '$m:${two(s)}';
}

String _size(num b) => b >= 1 << 30 ? '${(b / (1 << 30)).toStringAsFixed(1)} GB' : '${(b / (1 << 20)).toStringAsFixed(0)} MB';

/// 缩略图按视频 id 记在内存里（最多 300 张），列表来回滚不用重取
final _thumbs = <int, Future<Uint8List?>>{};

class _Row extends StatelessWidget {
  const _Row({super.key, required this.v, required this.onTap});
  final Map v;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final id = (v['id'] as num).toInt();
    final dur = ((v['duration'] as num?) ?? 0) / 1000;
    final at = Store.i.localAt('${v['uri']}');
    if (_thumbs.length > 300) _thumbs.remove(_thumbs.keys.first);
    final thumb = _thumbs.putIfAbsent(id, () => Native.videoThumb(id));
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(Brand.r2),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(Brand.r2),
            child: SizedBox(
              width: 132,
              height: 74,
              child: Stack(fit: StackFit.expand, children: [
                ColoredBox(color: cs.surfaceContainerHighest),
                FutureBuilder<Uint8List?>(
                  future: thumb,
                  builder: (_, s) => s.data == null
                      ? Icon(Icons.movie_outlined, color: cs.onSurfaceVariant)
                      : Image.memory(s.data!, fit: BoxFit.cover, gaplessPlayback: true),
                ),
                if (dur > 0)
                  Positioned(
                    right: 4,
                    bottom: 5,
                    child: DecoratedBox(
                      decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.65), borderRadius: BorderRadius.circular(Brand.r1)),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                        child: Text(_clock(dur), style: const TextStyle(color: Colors.white, fontSize: 11)),
                      ),
                    ),
                  ),
                if (at > 0 && dur > 0)
                  Align(alignment: Alignment.bottomCenter, child: LinearProgressIndicator(value: (at / dur).clamp(0.0, 1.0), minHeight: 3, backgroundColor: Colors.black38)),
              ]),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${v['name'] ?? ''}', maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15, height: 1.3)),
              const SizedBox(height: 4),
              Text([_size((v['size'] as num?) ?? 0), if ('${v['folder'] ?? ''}'.isNotEmpty) '${v['folder']}'].join(' · '),
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: Theme.of(context).hintColor, fontSize: 12)),
            ]),
          ),
        ]),
      ),
    );
  }
}
