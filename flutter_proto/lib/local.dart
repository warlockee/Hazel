// 本机视频页：主界面的第一个标签，打开 App 先看到它（main.dart 的 Landing / Shell）；「我的」里也有入口。
// - 手机：列出安卓媒体库 / iPhone「照片」和 Hazel 文件夹里的全部视频（要权限），带缩略图、片长、大小、看到哪了；点一行就播，长按（或点「选择」）挑几部删，只挑一部还能改名
// - 桌面没有统一的媒体库：一个「打开视频文件」按钮 + 最近播放
// 播放走 openfile.dart，不经服务器。
import 'dart:async';
import 'dart:io' show Platform;
import 'dart:math' as math;
import 'dart:typed_data';

import 'api.dart' show Film;
import 'brand.dart';
import 'cover.dart';
import 'package:flutter/material.dart';

import 'delete.dart';
import 'desktop/theme.dart';
import 'feed.dart' show backConsumedAt;
import 'native.dart';
import 'openfile.dart';
import 'scene.dart';
import 'profile.dart';
import 'rename.dart';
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
  /// 正在挑的：挑中的地址；null 是平常的样子
  Set<String>? picked;
  StreamSubscription<Set<String>>? _gone;
  late final _renamed = LocalNames.done.listen(_named);
  late final _cover = CoverStage.linkOf(context);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _gone = LocalVideos.gone.listen((g) => mounted ? setState(() {
          videos?.removeWhere((v) => g.contains('${v['uri']}'));
          _cards.removeWhere((k, _) => g.contains(k));
        }) : null);
    _renamed;
    // 不一打开就弹系统的权限框：先说明要它做什么，点了「允许」才问
    _load(ask: false);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _gone?.cancel();
    _renamed.cancel();
    super.dispose();
  }

  // 从别的应用回来（可能刚拍了 / 下了新视频，或者去设置里给了权限）
  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed && (videos != null || denied)) _load(ask: false);
  }

  Future<void> _load({bool ask = true}) async {
    if (!Native.hasLibrary) return;
    final v = await Native.localVideos(ask: ask, exts: videoExts);
    if (!mounted) return;
    setState(() {
      denied = v == null;
      if (v != null) videos = [...v];
      picked?.retainAll([for (final v in videos ?? const <Map>[]) '${v['uri']}']);
    });
  }

  /// 接在后面的一部：列表里排在最后那部之后、还没排进播放页的第一部（到底了从头找）
  Film? _next(List<String> shown) {
    final vs = videos;
    if (vs == null || vs.isEmpty) return null;
    final at = vs.indexWhere((v) => '${v['uri']}' == shown.last);
    for (var k = 1; k <= vs.length; k++) {
      final v = vs[(at + k) % vs.length];
      if (!shown.contains('${v['uri']}')) return Film.local('${v['uri']}', _name(v));
    }
    return null;
  }

  void _toggle(String uri) => setState(() {
        final p = picked ??= {};
        if (!p.remove(uri)) p.add(uri);
      });

  Future<void> _deletePicked() async {
    final p = picked!;
    final gone = await LocalVideos.delete(context, {for (final v in videos!) if (p.contains('${v['uri']}')) '${v['uri']}': _name(v)});
    if (mounted && gone.isNotEmpty) setState(() => picked = null);
  }

  /// 名字改好了（在这儿改的，或者边看边改的）：那一行换成新的，图不用重取
  void _named(({String from, String to, String name}) r) {
    if (!mounted) return;
    final card = _cards.remove(r.from);
    if (card != null) _cards[r.to] = card.then((m) => {...m, 'name': r.name});
    final rows = [for (final v in videos ?? const <Map>[]) if ('${v['uri']}' == r.from) v];
    // 从「打开文件」选来的，地址和列表里的不是同一个，对不上：重新读一遍
    if (rows.isEmpty && videos != null) unawaited(_load(ask: false));
    setState(() {
      for (final v in rows) {
        v..['uri'] = r.to..['name'] = r.name;
      }
      if (picked?.contains(r.from) == true) picked = null;
    });
  }

  Future<void> _pickMore() async {
    await Native.moreVideos();
    await _load(ask: false);
  }

  Future<void> _play(String uri, {bool fromList = false}) async {
    await OpenFile.open(uri, next: fromList ? _next : null);
    if (mounted) setState(() {}); // 回来后进度条要更新
  }

  @override
  Widget build(BuildContext context) {
    final recent = isDesktop ? Store.i.locals : const <LocalHist>[];
    final vs = videos;
    // 切到别的标签去了就先放下（不然那边的返回键会被这里接走）
    final sel = vs == null || vs.isEmpty || !Visibility.of(context) ? null : picked;
    final page = ScenePage(
          art: Art.tree,
          title: L.localVideos,
          back: !widget.embedded,
          // 空着的时候下面有一幅大的
          header: Native.hasLibrary ? !denied && (vs == null || vs.isNotEmpty) : recent.isNotEmpty,
          actions: [if (widget.embedded) IconButton(onPressed: () => SettingsPage.open(), icon: const Icon(Icons.settings_outlined), tooltip: L.settings)],
          bottom: 32 + widget.bottomInset + (sel == null ? 0 : 76),
          onRefresh: () => _load(ask: false),
          cover: (widget.embedded ? _cover : null)?..busy = sel != null,
          children: [
            // 一行放不下（字调得很大）就各占一行
            OverflowBar(alignment: vs != null && vs.isNotEmpty || recent.isNotEmpty ? MainAxisAlignment.spaceBetween : MainAxisAlignment.end, overflowAlignment: OverflowBarAlignment.end, children: [
              if (vs != null && vs.isNotEmpty)
                TextButton.icon(
                  onPressed: () => setState(() => picked = sel == null ? {} : null),
                  icon: Icon(sel == null ? Icons.checklist_rounded : Icons.close_rounded, size: 18),
                  label: Text(sel == null ? L.selectVideos : L.cancel),
                ),
              if (recent.isNotEmpty) FilledButton.icon(onPressed: OpenFile.pick, icon: const Icon(Icons.play_circle_outline_rounded), label: Text(L.openVideoFile)),
              TextButton.icon(onPressed: () => OpenFile.prompt(context), icon: const Icon(Icons.folder_open_rounded, size: 18), label: Text(L.openFileOrUrl)),
            ]),
            const SizedBox(height: 4),
            if (Native.hasLibrary) ...[
              if (denied)
                _empty(L.localPermTitle, L.localPermBody, L.allowVideos, _load)
              else if (vs == null)
                const Padding(padding: EdgeInsets.only(top: 80), child: Center(child: CircularProgressIndicator()))
              else if (vs.isEmpty && Native.partial)
                _empty(L.localEmpty, L.localPartial, L.localPickMore, _pickMore)
              else if (vs.isEmpty)
                _empty(L.localEmpty, '', L.openFileOrUrl, () => OpenFile.prompt(context))
              else ...[
                if (Native.partial)
                  Row(children: [
                    Expanded(child: Text(L.localPartial, style: TextStyle(color: Theme.of(context).hintColor, fontSize: 13))),
                    TextButton(onPressed: _pickMore, child: Text(L.localPickMore)),
                  ]),
                if (Native.photosOff)
                  Row(children: [
                    Expanded(child: Text(L.localPhotosOff, style: TextStyle(color: Theme.of(context).hintColor, fontSize: 13))),
                    TextButton(onPressed: _load, child: Text(L.allowVideos)),
                  ]),
                ...columns(context, least: 230, [
                  for (final v in vs) _Row(key: ValueKey(v['uri']), v: v, tile: columnCount(context, least: 230) > 1, 
                    picked: sel?.contains('${v['uri']}'),
                    onTap: () => sel == null ? _play('${v['uri']}', fromList: true) : _toggle('${v['uri']}'),
                    onLongPress: sel == null ? () => _toggle('${v['uri']}') : null),
                ]),
              ],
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
                ),
              if (recent.isNotEmpty) ...[
                const SizedBox(height: 14),
                Text(L.recentlyPlayed, style: Brand.title(20, Theme.of(context).colorScheme.onSurface)),
                const SizedBox(height: 4),
                ...columns(context, least: 230, [for (final h in recent)
                  _Row(
                    key: ValueKey(h.uri),
                    v: {'uri': h.uri, 'name': h.title, 'duration': h.dur * 1000, 'folder': _where(h.uri)},
                    tile: columnCount(context, least: 230) > 1,
                    onTap: () => _play(h.uri),
                    more: PopupMenuButton<bool?>(
                      tooltip: L.more,
                      padding: EdgeInsets.zero,
                      icon: Icon(Icons.more_horiz_rounded, size: 20, color: Theme.of(context).hintColor),
                      onSelected: (del) => del == null ? null : del ? LocalVideos.delete(context, {h.uri: h.title}) : setState(() => Store.i.forgetLocals({h.uri})),
                      itemBuilder: (_) => [
                        if (h.uri.startsWith('file:')) PopupMenuItem(onTap: () => LocalNames.rename(context, h.uri, h.title), child: Text(L.renameVideo)),
                        PopupMenuItem(value: false, child: Text(L.removeFromList)),
                        if (h.uri.startsWith('file:')) PopupMenuItem(value: true, child: Text(Platform.isMacOS ? L.moveToTrash : L.moveToBin)),
                      ],
                    ),
                  ),
                ]),
              ],
            ],
          ],
    );
    return PopScope(
      canPop: sel == null,
      onPopInvokedWithResult: (did, _) {
        // 这一页一直留在底下：在别的标签页上按返回，它也会收到一声。没在挑东西就不关它的事——
        // 别记成「这一下已经用掉了」，不然外壳就不理这次返回了
        if (did || sel == null) return;
        setState(() => picked = null);
        backConsumedAt = DateTime.now();
      },
      child: Stack(children: [page, if (sel != null) _pickBar(sel, vs!)]),
    );
  }

  /// 挑的时候底下的一条：挑了几部、共多大，全选，重命名（只挑了一部才能点），删除
  Widget _pickBar(Set<String> sel, List<Map> vs) {
    final cs = Theme.of(context).colorScheme;
    final one = sel.length == 1 ? vs.where((v) => '${v['uri']}' == sel.first).firstOrNull : null;
    final tight = TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 8), minimumSize: const Size(44, 40));
    final size = [for (final v in vs) if (sel.contains('${v['uri']}')) (v['size'] as num?) ?? 0].fold<num>(0, (a, b) => a + b);
    return Positioned(
      left: 12, right: 12, bottom: 12 + widget.bottomInset + MediaQuery.paddingOf(context).bottom,
      child: Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: math.min(520, MediaQuery.sizeOf(context).width - 24)),
          child: Material(
            color: cs.surfaceContainerHighest,
            elevation: 3,
            borderRadius: BorderRadius.circular(Brand.r3),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
              // 字调得很大、屏幕又窄：右边几个按钮一起缩一点，别挤出去
              child: LayoutBuilder(builder: (context, box) => Row(children: [
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  Text(L.selectedVideos(sel.length), maxLines: 1, overflow: TextOverflow.ellipsis),
                  if (size > 0) Text(_size(size), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: Theme.of(context).hintColor, fontSize: 12)),
                ])),
                ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: math.max(0, box.maxWidth - 72)),
                  child: FittedBox(fit: BoxFit.scaleDown, child: Row(children: [
                    TextButton(style: tight, onPressed: () => setState(() => picked = {for (final v in vs) '${v['uri']}'}), child: Text(L.selectAll)),
                    TextButton(style: tight, onPressed: one == null ? null : () => LocalNames.rename(context, '${one['uri']}', _name(one)), child: Text(L.renameVideo)),
                    const SizedBox(width: 6),
                    FilledButton.icon(onPressed: sel.isEmpty ? null : _deletePicked, icon: const Icon(Icons.delete_outline_rounded, size: 18), label: Text(L.delete)),
                  ])),
                ),
              ])),
            ),
          ),
        ),
      ),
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

/// iPhone 上的名字滚到那一行才有；还没有的先写拍摄 / 存入的日期
String _name(Map v) {
  final n = Store.i.names['${v['uri']}'] ?? '${v['name'] ?? ''}';
  if (n.isNotEmpty) return n;
  final ms = (v['date'] as num?)?.toInt() ?? 0;
  if (ms <= 0) return L.video;
  return _day(ms);
}

String _day(int ms) {
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  String two(int n) => n.toString().padLeft(2, '0');
  return '${d.year}-${two(d.month)}-${two(d.day)} ${two(d.hour)}:${two(d.minute)}';
}

/// 电脑上的一部在哪个文件夹；网址写主机名
String _where(String uri) {
  final u = Uri.tryParse(uri);
  if (u == null) return '';
  if (u.host.isNotEmpty) return u.host;
  final s = [for (final p in u.pathSegments) if (p.isNotEmpty) p];
  return s.length > 1 ? s[s.length - 2] : '';
}

/// 缩略图（iPhone 上连名字、大小）按视频记在内存里（最多 300 部），列表来回滚不用重取
final _cards = <String, Future<Map>>{};

class _Row extends StatelessWidget {
  const _Row({super.key, required this.v, required this.onTap, this.onLongPress, this.picked, this.more, this.tile = false});
  final Map v;
  /// 宽屏上是一张卡片（图在上、字在下），手机上是一行（图在左）
  final bool tile;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  /// 正在挑：挑没挑中；null 是没在挑
  final bool? picked;
  /// 右下角的「…」
  final Widget? more;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final at = Store.i.localAt('${v['uri']}');
    if (_cards.length > 300) _cards.remove(_cards.keys.first);
    final card = _cards.putIfAbsent('${v['uri']}', () => Native.videoCard(v));
    return FutureBuilder<Map>(future: card, builder: (context, s) {
      final thumb = s.data?['thumb'] as Uint8List?;
      for (final k in const ['name', 'size', 'duration']) {
        if (s.data?[k] != null) v[k] = s.data![k];
      }
      final dur = ((v['duration'] as num?) ?? 0) / 1000;
      final date = (v['date'] as num?)?.toInt() ?? 0, size = (v['size'] as num?) ?? 0;
      final picture = ClipRRect(
            borderRadius: BorderRadius.circular(Brand.r2),
            child: AspectRatio(
              aspectRatio: 16 / 9,
              child: Stack(fit: StackFit.expand, children: [
                ColoredBox(color: cs.surfaceContainerHighest),
                thumb == null ? Icon(Icons.movie_outlined, color: cs.onSurfaceVariant) : Image.memory(thumb, fit: BoxFit.cover, gaplessPlayback: true),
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
                if (picked != null)
                  ColoredBox(
                    color: picked! ? Colors.black45 : Colors.transparent,
                    child: Align(
                      alignment: Alignment.topLeft,
                      child: Padding(
                        padding: const EdgeInsets.all(5),
                        child: Icon(picked! ? Icons.check_circle_rounded : Icons.circle_outlined, size: 24, color: picked! ? Brand.kernel : Colors.white, shadows: const [Shadow(blurRadius: 5, color: Colors.black87)]),
                      ),
                    ),
                  ),
                if (at > 0 && dur > 0)
                  Align(alignment: Alignment.bottomCenter, child: LinearProgressIndicator(value: (at / dur).clamp(0.0, 1.0), minHeight: 3, backgroundColor: Colors.black38)),
              ]),
            ),
          );
      final words = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(_name(v), maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15, height: 1.3)),
              const SizedBox(height: 4),
              Text([if (size > 0) _size(size), if ('${v['folder'] ?? ''}'.isNotEmpty) '${v['folder']}', if (date > 0) _day(date).substring(0, 10)].join(' · '),
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: Theme.of(context).hintColor, fontSize: 12)),
      ]);
      return Semantics(selected: picked, child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        borderRadius: BorderRadius.circular(Brand.r2),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: tile
              ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [picture, const SizedBox(height: 8), if (more == null) words else Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: words), SizedBox(width: 32, height: 28, child: more)])])
              : Row(children: [SizedBox(width: 132, child: picture), const SizedBox(width: 12), Expanded(child: words), ?more]),
        ),
      ));
    });
  }
}
