// 详情面板：片名、收藏、简介、相关推荐。边看边挑用的——竖屏从下面推上来（画面让到上面），横屏和桌面从右边推出来（画面让到左边），
// 画面始终完整、一直在放，所以这里不放当前这部的封面。放在哪、怎么让，由播放页（feed.dart / desktop/player.dart）管。
import 'package:flutter/material.dart';

import 'api.dart';
import 'brand.dart';
import 'lang.dart';
import 'store.dart';
import 'ui.dart';

class DetailsPanel extends StatefulWidget {
  const DetailsPanel({super.key, required this.api, required this.film, required this.onPick, required this.onClose, this.onDrag, this.onDragEnd, this.padding = EdgeInsets.zero});
  final Api api;
  final Film film;
  final void Function(Film f) onPick;
  final VoidCallback onClose;
  /// 竖屏：按住往下拖（正数）把面板收回去；松手时的速度（往下为正）
  final void Function(double dy)? onDrag;
  final void Function(double velocity)? onDragEnd;
  /// 底栏、刘海占的地方
  final EdgeInsets padding;
  @override
  State<DetailsPanel> createState() => _DetailsPanelState();
}

class _DetailsPanelState extends State<DetailsPanel> {
  final scroll = ScrollController();
  Film? full;
  List<Film>? related;
  bool more = false, _pulling = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(DetailsPanel old) {
    super.didUpdateWidget(old);
    if (old.film.id == widget.film.id) return;
    // 换了片：新的推荐到了再换掉旧的，中间不闪
    full = null;
    more = false;
    _load();
  }

  @override
  void dispose() {
    scroll.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final id = widget.film.id;
    bool here() => mounted && widget.film.id == id;
    widget.api.detail(id).then((d) => here() ? setState(() => full = d) : null, onError: (_) {});
    List<Film> r;
    try {
      r = await widget.api.related(id);
    } catch (_) {
      r = const [];
    }
    if (!here()) return;
    setState(() => related = r);
    if (scroll.hasClients) scroll.jumpTo(0);
  }

  /// 列表已经在顶上还往下拉：拖的是面板
  bool _onScroll(ScrollNotification n) {
    if (widget.onDrag == null || n.metrics.axis != Axis.vertical) return false;
    if (n is OverscrollNotification && n.dragDetails != null && n.overscroll < 0) {
      _pulling = true;
      widget.onDrag!(-n.overscroll);
    } else if (n is ScrollEndNotification && _pulling) {
      _pulling = false;
      widget.onDragEnd?.call(n.dragDetails?.primaryVelocity ?? 0);
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final f = full ?? widget.film, st = Store.i, pull = widget.onDrag != null, p = widget.padding;
    final meta = [if (f.duration.isNotEmpty) f.duration, if (f.score != null && f.score != 0) L.rating('${f.score}'), ...f.tags].join(' · ');
    return Theme(
      data: darkTheme,
      child: Material(
        color: Brand.wood,
        clipBehavior: Clip.antiAlias,
        borderRadius: pull ? const BorderRadius.vertical(top: Radius.circular(Brand.r3)) : null,
        child: Column(children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onVerticalDragUpdate: pull ? (d) => widget.onDrag!(d.delta.dy) : null,
            onVerticalDragEnd: pull ? (d) => widget.onDragEnd?.call(d.primaryVelocity ?? 0) : null,
            child: Padding(
              padding: EdgeInsets.fromLTRB(16, p.top + (pull ? 8 : 12), 4 + p.right, 4),
              child: Column(children: [
                if (pull) Container(width: 36, height: 4, margin: const EdgeInsets.only(right: 12, bottom: 6), decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(2))),
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      const SizedBox(height: 6),
                      Text(f.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: Brand.title(22, Colors.white)),
                      if (meta.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: Text(meta, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white60, fontSize: 12))),
                    ]),
                  ),
                  IconButton(onPressed: widget.onClose, icon: const Icon(Icons.close_rounded, color: Colors.white70), tooltip: MaterialLocalizations.of(context).closeButtonTooltip),
                ]),
              ]),
            ),
          ),
          Expanded(
            child: NotificationListener<ScrollNotification>(
              onNotification: _onScroll,
              child: ListenableBuilder(
                listenable: st,
                builder: (context, _) => CustomScrollView(
                  controller: scroll,
                  physics: const AlwaysScrollableScrollPhysics(parent: ClampingScrollPhysics()),
                  slivers: [
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(16, 6, 16 + p.right, 10),
                      sliver: SliverList.list(children: [
                        Wrap(spacing: 8, runSpacing: 4, children: [
                          OutlinedButton.icon(
                            onPressed: () => st.toggleFav(f.id),
                            icon: Icon(st.isFav(f.id) ? Icons.star_rounded : Icons.star_border_rounded, color: st.isFav(f.id) ? Brand.kernel : null),
                            label: Text(st.isFav(f.id) ? L.favorited : L.favorite),
                          ),
                          OutlinedButton.icon(
                            onPressed: () => st.inQueue(f.id) ? st.dequeue(f.id) : st.enqueue(f),
                            icon: const Icon(Icons.playlist_add_rounded),
                            label: Text(st.inQueue(f.id) ? L.inQueue : L.addToQueue),
                          ),
                        ]),
                        // 简介先收成两行，把地方留给推荐；点一下展开
                        if (f.description.isNotEmpty)
                          GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () => setState(() => more = !more),
                            child: Padding(
                              padding: const EdgeInsets.only(top: 10),
                              child: Text(f.description, maxLines: more ? null : 2, overflow: more ? null : TextOverflow.ellipsis, style: const TextStyle(color: Colors.white70, height: 1.5)),
                            ),
                          ),
                        const SizedBox(height: 14),
                        Text(L.relatedFilms, style: Brand.title(19, Colors.white)),
                        if (related == null)
                          const Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator()))
                        else if (related!.isEmpty)
                          Padding(padding: const EdgeInsets.only(top: 8), child: Text(L.noRelated, style: const TextStyle(color: Colors.white54))),
                      ]),
                    ),
                    if (related?.isNotEmpty ?? false)
                      SliverPadding(
                        padding: EdgeInsets.fromLTRB(16, 0, 16 + p.right, 20 + p.bottom),
                        sliver: SliverLayoutBuilder(builder: (context, box) {
                          const gap = 10.0;
                          final n = (box.crossAxisExtent / 220).ceil().clamp(2, 6), w = (box.crossAxisExtent - gap * (n - 1)) / n;
                          return SliverGrid.builder(
                            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: n, crossAxisSpacing: gap, mainAxisSpacing: 14,
                              // 封面 + 两行片名（跟着系统字号变高）
                              mainAxisExtent: w * 10 / 16 + 6 + MediaQuery.textScalerOf(context).scale(13) * 1.3 * 2 + 4,
                            ),
                            itemCount: related!.length,
                            itemBuilder: (_, i) => FilmTile(film: related![i], onTap: () => widget.onPick(related![i])),
                          );
                        }),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ]),
      ),
    );
  }
}
