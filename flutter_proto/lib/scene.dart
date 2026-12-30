// App 里的画（和 hazel.direct 上的是同几幅，浅色是白天、深色是夜里）。两处用：
//  - ScenePage：四个主页面（本机、远端、搜索、我的）顶上各一幅，不管有没有片子都在；往上滑就跟着收走
//  - QuietScene：没有片子可看的时候（第一次打开、没给权限、没连服务器），一幅大画、一句话、一个按钮
// 播放页不放画。
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'brand.dart';
import 'cover.dart';
import 'desktop/theme.dart' show isDesktop;
import 'gallery.dart';
import 'tone.dart';

/// 湖边的树 · 渔船 · 露天咖啡座 · 杏花。at：裁成横条时留哪一段
enum Art {
  tree(Alignment(0.35, -0.55)),
  boats(Alignment(-0.9, 0.35)),
  cafe(Alignment(-0.3, 0.1)),
  blossom(Alignment(0.6, -0.2));

  const Art(this.at);
  final Alignment at;
}

class Painting extends StatelessWidget {
  const Painting({super.key, this.art = Art.tree});
  final Art art;
  /// 湖边的树也是打开 App 时那一整幅（cover.dart），用同一张
  static ImageProvider image(Art a, bool dark, BuildContext context) => a == Art.tree
      ? wideImage(dark, MediaQuery.sizeOf(context).width * MediaQuery.devicePixelRatioOf(context))
      : AssetImage('assets/art/${a.name}-${dark ? 'night' : 'day'}.webp');
  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: Image(image: image(art, Theme.of(context).brightness == Brightness.dark, context), fit: BoxFit.cover, alignment: art.at, gaplessPlayback: true),
      );
}

/// 一幅画，下沿化进页面底色里，标题压在上面，右上角放按钮
class SceneHeader extends StatelessWidget {
  const SceneHeader({super.key, required this.art, required this.title, this.actions = const [], this.back = false, this.room, this.painting = true, this.onTap});
  final Art art;
  final String title;
  final List<Widget> actions;
  final bool back;
  /// 这一页眼下有多高（键盘弹出来会变矮）；不给就是整个屏幕
  final double? room;
  /// 不要画，只要压在画上的那些（cover.dart 收画的时候用）
  final bool painting;
  /// 点画
  final VoidCallback? onTap;

  /// 画有多高。手机上是一条固定的高度，刚好露出整幅；iPad、平板横着和电脑大窗口按宽度长高，
  /// 不然 16:9 的画只剩一条缝。最多占屏幕的四成多，下面的内容还看得见
  static double heightOf(Size screen, double top) => math.max(top + (isDesktop ? 220 : 196), math.min(screen.width * 0.5, screen.height * (isDesktop ? 0.36 : 0.44)));

  @override
  Widget build(BuildContext context) {
    final th = Theme.of(context), bg = th.scaffoldBackgroundColor, dark = th.brightness == Brightness.dark;
    final pad = MediaQuery.paddingOf(context), top = pad.top, screen = MediaQuery.sizeOf(context);
    final h = heightOf(Size(screen.width, room ?? screen.height), top), size = h > 320 ? 46.0 : (isDesktop ? 36.0 : 34.0);
    // 上下两道渐变按标题和状态栏的大小算，画长高了也只盖住那两条，中间整片留给画
    double up(double px) => 1 - px * size / 34 / h;
    // 画上的按钮垫一层底色，画再花也看得清
    Widget on(Widget b) => IconButtonTheme(
          data: IconButtonThemeData(style: IconButton.styleFrom(backgroundColor: bg.withValues(alpha: 0.62), foregroundColor: th.colorScheme.onSurface)),
          child: b,
        );
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
      child: SizedBox(
        height: h,
        child: Stack(fit: StackFit.expand, clipBehavior: Clip.none, children: [
          if (painting) GestureDetector(onTap: onTap, child: Painting(art: art)),
          IgnorePointer(child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, stops: [0, math.min(56 / h, 0.22), math.max(up(140), 0.45), up(51), 1], colors: [bg.withValues(alpha: isDesktop ? 0 : 0.6), bg.withValues(alpha: 0), bg.withValues(alpha: 0), bg.withValues(alpha: 0.72), bg]),
            ),
          )),
          // 画的高度常带小数，最底下那一行像素画盖满了、渐变只盖了一部分，会漏出一条花花绿绿的细线：用底色压住（底下探出去一点）
          Positioned(left: 0, right: 0, bottom: -1, height: 2, child: IgnorePointer(child: ColoredBox(color: bg))),
          Positioned(left: 16 + pad.left, right: 16 + pad.right, bottom: 6, child: IgnorePointer(child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: Brand.title(size, th.colorScheme.onSurface)))),
          if (back) Positioned(left: 8 + pad.left, top: top + 6, child: on(const BackButton())),
          Positioned(right: 8 + pad.right, top: top + 6, child: on(Row(mainAxisSize: MainAxisSize.min, spacing: 6, children: actions))),
        ]),
      ),
    );
  }
}

/// 顶上一幅画的整页列表。空着、要放大画（QuietScene）的时候 header 给 false，换成普通标题栏，免得一页两幅
class ScenePage extends StatelessWidget {
  const ScenePage({super.key, required this.art, required this.title, required this.children, this.actions = const [], this.back = false, this.bottom = 32, this.header = true, this.onRefresh, this.cover});
  final Art art;
  final String title;
  final List<Widget> children, actions;
  final bool back, header;
  final double bottom;
  final Future<void> Function()? onRefresh;
  /// 这一页的画能拉成一整幅（cover.dart）：往下拉由它接管，列表的位置也给它
  final CoverLink? cover;

  @override
  Widget build(BuildContext context) {
    // 电脑版的画廊和昼夜按钮在标题栏里
    final actions = [if (!isDesktop) ...const [GalleryButton(), ToneButton()], ...this.actions];
    final pad = MediaQuery.paddingOf(context);
    final cover = this.cover;
    cover
      ?..header = header
      ..chrome = header ? SceneHeader(art: art, title: title, actions: actions, back: back, painting: false) : null
      ..refresh = onRefresh;
    final list = CustomScrollView(controller: cover?.scroll, physics: const AlwaysScrollableScrollPhysics(), slivers: [
      if (header) SliverToBoxAdapter(child: SceneHeader(art: art, title: title, actions: actions, back: back, onTap: cover == null ? null : () => OpeningArt.show(context))),
      SliverPadding(
        padding: EdgeInsets.fromLTRB(16 + pad.left, 8, 16 + pad.right, bottom + pad.bottom),
        sliver: SliverList.list(children: children),
      ),
    ]);
    return Scaffold(
      appBar: header ? null : AppBar(title: Text(title), automaticallyImplyLeading: back, actions: actions),
      body: onRefresh == null || cover != null && header ? list : RefreshIndicator(onRefresh: onRefresh!, child: list),
    );
  }
}

/// 一行一条的列表，屏幕宽了（iPad、平板、电脑）就并排放几列，别让右边空着。
/// 一排是一个子项，列表照样滚到哪儿建到哪儿。least：一格最窄多宽
List<Widget> columns(BuildContext context, List<Widget> items, {required double least, double gap = 16}) {
  final n = columnCount(context, least: least, gap: gap);
  if (n < 2) return items;
  return [
    for (var i = 0; i < items.length; i += n)
      Row(crossAxisAlignment: CrossAxisAlignment.start, spacing: gap, children: [
        for (var j = i; j < i + n; j++) Expanded(child: j < items.length ? items[j] : const SizedBox()),
      ]),
  ];
}

int columnCount(BuildContext context, {required double least, double gap = 16}) {
  final w = MediaQuery.sizeOf(context).width - MediaQuery.paddingOf(context).horizontal - 32;
  return w < 568 ? 1 : math.max(1, (w + gap) ~/ (least + gap));
}

/// 大标题：两行的先看能不能在逗号那儿断；不能就在行数不变的前提下把每行收窄到差不多长，免得最后一行只剩一两个字（「就开 / 始看」）
class Balanced extends StatelessWidget {
  const Balanced(this.text, {super.key, required this.style, this.align = TextAlign.start});
  final String text;
  final TextStyle style;
  final TextAlign align;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final p = TextPainter(text: TextSpan(text: text, style: style), textDirection: TextDirection.ltr, textScaler: MediaQuery.textScalerOf(context))..layout(maxWidth: box.maxWidth);
        final lines = p.computeLineMetrics().length;
        var w = box.maxWidth;
        final cut = text.indexOf('，') + 1;
        if (lines == 2 && cut > 0) {
          final two = '${text.substring(0, cut)}\n${text.substring(cut)}';
          p.text = TextSpan(text: two, style: style);
          p.layout(maxWidth: w);
          if (p.computeLineMetrics().length == 2) {
            p.dispose();
            return Text(two, textAlign: align, style: style, semanticsLabel: text);
          }
          p.text = TextSpan(text: text, style: style);
        }
        if (lines > 1 && w.isFinite) {
          for (var lo = w / lines, hi = w, i = 0; i < 9; i++) {
            final mid = (lo + hi) / 2;
            p.layout(maxWidth: mid);
            p.computeLineMetrics().length > lines ? lo = mid : hi = w = mid;
          }
        }
        p.dispose();
        return SizedBox(width: lines > 1 ? w : null, child: Text(text, textAlign: align, style: style));
      });
}

class QuietScene extends StatelessWidget {
  const QuietScene({super.key, required this.title, this.body = '', this.action, this.note = '', this.art = true});
  final String title, body, note;
  final Widget? action;
  /// 不放画，只留字：几个标签来回切都是同一幅画会腻，画只放在「本机」和「远端」
  final bool art;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    Widget words(TextAlign align, double size) => Column(
          crossAxisAlignment: align == TextAlign.start ? CrossAxisAlignment.start : CrossAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: [
            Balanced(title, align: align, style: Brand.title(size, cs.onSurface).copyWith(height: 1.3)),
            if (body.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 10), child: Text(body, textAlign: align, style: TextStyle(color: cs.onSurfaceVariant, height: 1.65))),
            if (action != null) Padding(padding: const EdgeInsets.only(top: 22), child: action),
            if (note.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 12), child: Text(note, textAlign: align, style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13))),
          ],
        );
    if (!art) return Padding(padding: EdgeInsets.fromLTRB(8, MediaQuery.sizeOf(context).height * 0.08, 8, 0), child: words(TextAlign.center, 26));
    return LayoutBuilder(builder: (context, box) {
      final painting = ClipRRect(borderRadius: BorderRadius.circular(Brand.r2), child: const Painting());
      final screen = MediaQuery.sizeOf(context);
      // 宽窗口（桌面、平板横着）：字在左、画在右，和网站首屏一样；窄的、竖着的上下排
      if (box.maxWidth >= 720 && screen.width > screen.height) {
        // 画占掉大半个屏幕，整块在剩下的地方居中，免得字和画都挤在上半截
        final w = (math.min(box.maxWidth, 1480) - 56 - 48) * 0.66, h = math.min(w * 0.75, screen.height * 0.6);
        return Container(
          alignment: Alignment.center,
          constraints: BoxConstraints(minHeight: screen.height * 0.68),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1480),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 28),
              child: Row(children: [
                Expanded(flex: 34, child: words(TextAlign.start, 38)),
                const SizedBox(width: 48),
                Expanded(flex: 66, child: SizedBox(height: h, child: painting)),
              ]),
            ),
          ),
        );
      }
      return Column(children: [
        SizedBox(height: math.min(box.maxWidth * 0.68, screen.height * (box.maxWidth >= 600 ? 0.44 : 0.34)), width: double.infinity, child: painting),
        const SizedBox(height: 26),
        Padding(padding: const EdgeInsets.symmetric(horizontal: 8), child: words(TextAlign.center, 26)),
      ]);
    });
  }
}
