// 「片库」页（首页左上角进入）：两个标签
// - 片库：搜索（停手 350ms 后搜）+ 分类筛选 + 无限列表；点一行直接播放，右边 ⊕ 加入待播（再点移出）
// - 队列：待播队列，点一行播放，右边 × 移出、按住 ≡ 拖动排序，清空要点两次
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'api.dart';
import 'brand.dart';
import 'store.dart';
import 'ui.dart';
import 'lang.dart';

class LibraryPage extends StatefulWidget {
  const LibraryPage({super.key, required this.api, required this.currentId, required this.onPlay, this.initialTab = 0, this.onClose, this.sheet = false});
  final Api api;
  final int? currentId;
  final void Function(Film f) onPlay;
  final int initialTab;
  /// 桌面版：嵌在首页右侧当抽屉用（不是单独一页）；点 × 调这个
  final VoidCallback? onClose;
  /// 手机版：盖在远端播放页上面的一整层（不是单独一页，所以关掉再打开还在原来的位置）；返回箭头调 onClose
  final bool sheet;
  @override
  State<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends State<LibraryPage> {
  final q = TextEditingController();
  Timer? debounce;
  List<({String name, int count})> cats = [];
  String? cat; // null = 全部
  final items = <Film>[];
  int page = 0, pages = 1;
  bool loading = false;
  String? err;
  int gen = 0;
  late final confirm = ConfirmTap(const Duration(seconds: 9), () => mounted ? setState(() {}) : null);
  final scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    widget.api.categories().then((c) => mounted ? setState(() => cats = c) : null, onError: (_) {});
    _reset();
    scroll.addListener(() {
      if (scroll.position.pixels > scroll.position.maxScrollExtent - 600) _load();
    });
  }

  @override
  void dispose() {
    debounce?.cancel();
    confirm.dispose();
    scroll.dispose();
    q.dispose();
    super.dispose();
  }

  void _reset() {
    gen++;
    items.clear();
    page = 0;
    pages = 1;
    err = null;
    loading = false;
    _load();
  }

  Future<void> _load() async {
    if (loading || page >= pages) return;
    loading = true;
    final g = gen;
    final text = q.text.trim();
    try {
      final p = text.isNotEmpty
          ? await widget.api.search(text, page + 1, size: 30)
          : cat != null
              ? await widget.api.category(cat!, page + 1)
              : await widget.api.videos(page + 1);
      if (g != gen || !mounted) return;
      setState(() {
        page++;
        pages = p.pages;
        items.addAll(p.items.where((f) => !items.any((x) => x.id == f.id)));
      });
    } catch (e) {
      if (g == gen && mounted) setState(() => err = '$e');
    } finally {
      if (g == gen) loading = false;
    }
  }

  void play(Film f) {
    if (widget.onClose == null) Navigator.pop(context);
    widget.onPlay(f);
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      initialIndex: widget.initialTab,
      child: Scaffold(
        backgroundColor: widget.onClose == null || widget.sheet ? null : Colors.transparent,
        appBar: AppBar(
          title: Text(L.library),
          automaticallyImplyLeading: widget.onClose == null,
          leading: widget.sheet ? BackButton(onPressed: widget.onClose) : null,
          backgroundColor: widget.onClose == null || widget.sheet ? null : Colors.transparent,
          actions: [
            if (widget.onClose != null && !widget.sheet) IconButton(tooltip: L.collapseQ, onPressed: widget.onClose, icon: const Icon(Icons.close_rounded)),
          ],
          bottom: TabBar(tabs: [
            Tab(text: L.library),
            ListenableBuilder(listenable: Store.i, builder: (_, _) => Tab(text: '${L.queueTab} ${Store.i.queue.isEmpty ? '' : Store.i.queue.length}')),
          ]),
        ),
        body: TabBarView(children: [_library(), _queue()]),
      ),
    );
  }

  Widget _library() => Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
          child: TextField(
            controller: q,
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(
              hintText: L.searchHint,
              prefixIcon: const Icon(Icons.search_rounded),
              isDense: true,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(Brand.r2)),
              suffixIcon: q.text.isEmpty
                  ? null
                  : IconButton(
                      onPressed: () {
                        q.clear();
                        setState(_reset);
                      },
                      icon: const Icon(Icons.close_rounded)),
            ),
            onChanged: (_) {
              debounce?.cancel();
              debounce = Timer(const Duration(milliseconds: 350), () => setState(_reset));
            },
          ),
        ),
        if (cats.isNotEmpty)
          SizedBox(
            height: 44,
            child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 8), children: [
              for (final c in [null, ...cats])
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                  child: ChoiceChip(
                    label: Text(c == null ? L.all : '${c.name} ${c.count}'),
                    showCheckmark: false,
                    selectedColor: Theme.of(context).colorScheme.primary,
                    labelStyle: TextStyle(color: cat == c?.name ? Theme.of(context).colorScheme.onPrimary : null, fontWeight: cat == c?.name ? FontWeight.w600 : null),
                    selected: cat == c?.name,
                    onSelected: (_) => setState(() {
                      cat = c?.name;
                      _reset();
                    }),
                  ),
                ),
            ]),
          ),
        Expanded(
          child: ListenableBuilder(
            listenable: Store.i,
            builder: (context, _) {
              if (items.isEmpty) {
                return Center(
                  child: err != null
                      ? Column(mainAxisSize: MainAxisSize.min, children: [Text(err!), TextButton(onPressed: () => setState(_reset), child: Text(L.retry))])
                      : loading || page == 0
                          ? const CircularProgressIndicator()
                          : Text(L.notFound),
                );
              }
              // 手机 / 平板整页的片库：画面为主的卡片；桌面侧栏那种窄条还是一行一部
              if (widget.sheet || widget.onClose == null) return _grid();
              return ListView.builder(
                controller: scroll,
                itemCount: items.length + 1,
                itemBuilder: (_, i) {
                  if (i == items.length) {
                    return Padding(
                      padding: const EdgeInsets.all(16),
                      child: Center(child: page < pages ? const CircularProgressIndicator() : Text(L.totalCount(items.length), style: const TextStyle(color: Colors.grey))),
                    );
                  }
                  final f = items[i];
                  final playing = f.id == widget.currentId;
                  final queued = Store.i.inQueue(f.id);
                  return _Row(
                    film: f,
                    badge: playing ? L.nowPlaying : null,
                    // 正在播的那部：手机上点它就是回到播放画面（收起片库）
                    onTap: playing && !widget.sheet ? null : () => play(f),
                    trailing: playing
                        ? null
                        : IconButton(
                            tooltip: queued ? L.removeFromQueue : L.addToQueue,
                            onPressed: () {
                              if (queued) {
                                Store.i.dequeue(f.id);
                                toast(L.removedFromQueue);
                              } else {
                                Store.i.enqueue(f);
                                toast(L.addedToQueueNth(Store.i.queue.length));
                              }
                            },
                            icon: Icon(queued ? Icons.playlist_add_check_rounded : Icons.add_circle_outline_rounded,
                                color: queued ? Theme.of(context).colorScheme.primary : null),
                          ),
                  );
                },
              );
            },
          ),
        ),
      ]);

  void _toggleQueue(Film f) {
    if (Store.i.inQueue(f.id)) {
      Store.i.dequeue(f.id);
      toast(L.removedFromQueue);
    } else {
      Store.i.enqueue(f);
      toast(L.addedToQueueNth(Store.i.queue.length));
    }
  }

  /// 卡片式的片库：正在放的那部放大在最上面，其余按屏宽排两列或更多
  Widget _grid() => LayoutBuilder(builder: (context, box) {
        const pad = 16.0, gap = 12.0;
        final cols = math.max(2, ((box.maxWidth - pad * 2 + gap) / (200 + gap)).floor());
        final cw = (box.maxWidth - pad * 2 - gap * (cols - 1)) / cols;
        final now = q.text.trim().isEmpty ? items.where((f) => f.id == widget.currentId).firstOrNull : null;
        final rest = now == null ? items : items.where((f) => f.id != now.id).toList();
        return CustomScrollView(controller: scroll, slivers: [
          if (now != null)
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(pad, 12, pad, 4),
              sliver: SliverToBoxAdapter(child: _NowCard(film: now, height: math.min(220, (box.maxWidth - pad * 2) * 0.52), onTap: widget.sheet ? () => play(now) : null)),
            ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(pad, 14, pad, 0),
            sliver: SliverGrid.builder(
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: cols, crossAxisSpacing: gap, mainAxisSpacing: 14, mainAxisExtent: cw * 0.625 + 62),
              itemCount: rest.length,
              itemBuilder: (_, i) {
                final f = rest[i];
                final playing = f.id == widget.currentId;
                return _Card(
                  film: f,
                  badge: playing ? L.nowPlaying : null,
                  queued: Store.i.inQueue(f.id),
                  onTap: playing && !widget.sheet ? null : () => play(f),
                  onQueue: playing ? null : () => _toggleQueue(f),
                );
              },
            ),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + MediaQuery.paddingOf(context).bottom),
              child: Center(child: page < pages ? const CircularProgressIndicator() : Text(L.totalCount(items.length), style: const TextStyle(color: Colors.grey))),
            ),
          ),
        ]);
      });

  Widget _queue() => ListenableBuilder(
        listenable: Store.i,
        builder: (context, _) {
          final qs = Store.i.queue;
          if (qs.isEmpty) {
            return Center(child: Text(L.queueEmpty, textAlign: TextAlign.center, style: TextStyle(color: Colors.grey, height: 1.6)));
          }
          return Column(children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 8, 0),
              child: Row(children: [
                Text(L.queueSummary(qs.length), style: const TextStyle(color: Colors.grey, fontSize: 12)),
                const Spacer(),
                TextButton(
                  onPressed: () {
                    if (confirm.tap('clear')) Store.i.clearQueue();
                  },
                  child: Text(confirm.armed == 'clear' ? L.tapAgainClear : L.clear),
                ),
              ]),
            ),
            Expanded(
              child: ReorderableListView.builder(
                buildDefaultDragHandles: false,
                itemCount: qs.length,
                onReorder: Store.i.moveQueue,
                itemBuilder: (_, i) {
                  final f = qs[i];
                  return _Row(
                    key: ValueKey(f.id),
                    film: f,
                    index: i + 1,
                    onTap: () => play(f),
                    trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                      IconButton(tooltip: L.removeFromQueue, onPressed: () => Store.i.dequeue(f.id), icon: const Icon(Icons.close_rounded)),
                      ReorderableDragStartListener(
                        index: i,
                        child: const Padding(padding: EdgeInsets.fromLTRB(4, 12, 12, 12), child: Icon(Icons.drag_handle_rounded)),
                      ),
                    ]),
                  );
                },
              ),
            ),
          ]);
        },
      );
}

class _Row extends StatelessWidget {
  const _Row({super.key, required this.film, this.onTap, this.trailing, this.badge, this.index});
  final Film film;
  final VoidCallback? onTap;
  final Widget? trailing;
  final String? badge;
  final int? index;
  @override
  Widget build(BuildContext context) => PrefetchOn(film: film, child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
          child: Row(children: [
            if (index != null) SizedBox(width: 24, child: Text('$index', style: const TextStyle(color: Colors.grey))),
            ClipRRect(
              borderRadius: BorderRadius.circular(Brand.r2),
              child: SizedBox(width: 112, height: 70, child: Stack(fit: StackFit.expand, children: [
                Cover(film.cover, width: 112),
                if (badge != null)
                  Align(alignment: Alignment.bottomCenter, child: Container(width: double.infinity, color: Colors.black54, padding: const EdgeInsets.symmetric(vertical: 2), child: Text(badge!, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 11)))),
              ])),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(film.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14)),
                if (film.meta.isNotEmpty) Text(film.meta, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.grey, fontSize: 12)),
              ]),
            ),
            ?trailing,
          ]),
        ),
      ));
}

/// 片库卡片：画面在上，片名和片长在下；右上角加 / 移出待播
class _Card extends StatelessWidget {
  const _Card({required this.film, required this.queued, this.onTap, this.onQueue, this.badge});
  final Film film;
  final bool queued;
  final VoidCallback? onTap, onQueue;
  final String? badge;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return PrefetchOn(
      film: film,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(Brand.r2),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          AspectRatio(
            aspectRatio: 16 / 10,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(Brand.r2),
              child: Stack(fit: StackFit.expand, children: [
                Cover(film.cover, width: 240),
                if (badge != null) Align(alignment: Alignment.topLeft, child: _Badge(badge!)),
                if (onQueue != null)
                  Align(
                    alignment: Alignment.topRight,
                    child: IconButton(
                      tooltip: queued ? L.removeFromQueue : L.addToQueue,
                      onPressed: onQueue,
                      style: IconButton.styleFrom(backgroundColor: Brand.night.withValues(alpha: 0.55), minimumSize: const Size(34, 34), padding: EdgeInsets.zero, tapTargetSize: MaterialTapTargetSize.padded),
                      icon: Icon(queued ? Icons.playlist_add_check_rounded : Icons.add_rounded, size: 20, color: queued ? Brand.kernel : Brand.paper),
                    ),
                  ),
              ]),
            ),
          ),
          const SizedBox(height: 8),
          Text(film.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500)),
          if (film.meta.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 2), child: Text(film.meta, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12))),
        ]),
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.all(10),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(color: Brand.night.withValues(alpha: 0.72), borderRadius: BorderRadius.circular(Brand.r1)),
        child: Text(text, style: const TextStyle(color: Brand.kernel, fontSize: 12, fontWeight: FontWeight.w600)),
      );
}

/// 正在放的那部：一张宽卡片，放在片库最上面
class _NowCard extends StatelessWidget {
  const _NowCard({required this.film, required this.height, this.onTap});
  final Film film;
  final double height;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(Brand.r2),
        child: SizedBox(
          height: height,
          child: Stack(fit: StackFit.expand, children: [
            Cover(film.cover, width: 480),
            const DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment(0, -0.1), end: Alignment.bottomCenter, colors: [Color(0x0016110D), Color(0xEB16110D)]))),
            Align(alignment: Alignment.topLeft, child: _Badge(L.nowPlaying)),
            Positioned(
              left: 14,
              right: 14,
              bottom: 12,
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Text(film.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Brand.paper, fontSize: 20, fontWeight: FontWeight.w700)),
                if (film.meta.isNotEmpty) Text(film.meta, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Brand.paper, fontSize: 12)),
              ]),
            ),
            if (onTap != null) Material(type: MaterialType.transparency, child: InkWell(onTap: onTap)),
          ]),
        ),
      );
}
