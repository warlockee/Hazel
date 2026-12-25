// App 里的画（和 hazel.direct 上的是同几幅，浅色是白天、深色是夜里）。两处用：
//  - ScenePage：四个主页面（本机、远端、搜索、我的）顶上各一幅，不管有没有片子都在；往上滑就跟着收走
//  - QuietScene：没有片子可看的时候（第一次打开、没给权限、没连服务器），一幅大画、一句话、一个按钮
// 播放页不放画。
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'brand.dart';
import 'desktop/theme.dart' show isDesktop;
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
  static String asset(Art a, bool dark) => 'assets/art/${a.name}-${dark ? 'night' : 'day'}.webp';
  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: Image.asset(
          asset(art, Theme.of(context).brightness == Brightness.dark),
          fit: BoxFit.cover, alignment: art.at, gaplessPlayback: true,
        ),
      );
}

/// 一幅画，下沿化进页面底色里，标题压在上面，右上角放按钮
class SceneHeader extends StatelessWidget {
  const SceneHeader({super.key, required this.art, required this.title, this.actions = const [], this.back = false, this.height});
  final Art art;
  final String title;
  final List<Widget> actions;
  final bool back;
  final double? height;

  @override
  Widget build(BuildContext context) {
    final th = Theme.of(context), bg = th.scaffoldBackgroundColor, dark = th.brightness == Brightness.dark;
    final pad = MediaQuery.paddingOf(context), top = pad.top;
    // 画上的按钮垫一层底色，画再花也看得清
    Widget on(Widget b) => IconButtonTheme(
          data: IconButtonThemeData(style: IconButton.styleFrom(backgroundColor: bg.withValues(alpha: 0.62), foregroundColor: th.colorScheme.onSurface)),
          child: b,
        );
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
      child: SizedBox(
        height: top + (height ?? (isDesktop ? 220 : 196)),
        child: Stack(fit: StackFit.expand, children: [
          Painting(art: art),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, stops: const [0, 0.22, 0.45, 0.8, 1], colors: [bg.withValues(alpha: isDesktop ? 0 : 0.6), bg.withValues(alpha: 0), bg.withValues(alpha: 0), bg.withValues(alpha: 0.72), bg]),
            ),
          ),
          Positioned(left: 16 + pad.left, right: 16 + pad.right, bottom: 6, child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: Brand.title(isDesktop ? 36 : 34, th.colorScheme.onSurface))),
          if (back) Positioned(left: 8 + pad.left, top: top + 6, child: on(const BackButton())),
          Positioned(right: 8 + pad.right, top: top + 6, child: on(Row(mainAxisSize: MainAxisSize.min, spacing: 6, children: actions))),
        ]),
      ),
    );
  }
}

/// 顶上一幅画的整页列表。空着、要放大画（QuietScene）的时候 header 给 false，换成普通标题栏，免得一页两幅
class ScenePage extends StatelessWidget {
  const ScenePage({super.key, required this.art, required this.title, required this.children, this.actions = const [], this.back = false, this.bottom = 32, this.header = true, this.onRefresh});
  final Art art;
  final String title;
  final List<Widget> children, actions;
  final bool back, header;
  final double bottom;
  final Future<void> Function()? onRefresh;

  @override
  Widget build(BuildContext context) {
    // 电脑版的昼夜按钮在标题栏里
    final actions = [if (!isDesktop) const ToneButton(), ...this.actions];
    final pad = MediaQuery.paddingOf(context);
    final list = CustomScrollView(physics: const AlwaysScrollableScrollPhysics(), slivers: [
      if (header) SliverToBoxAdapter(child: SceneHeader(art: art, title: title, actions: actions, back: back)),
      SliverPadding(
        padding: EdgeInsets.fromLTRB(16 + pad.left, 8, 16 + pad.right, bottom + pad.bottom),
        sliver: SliverList.list(children: children),
      ),
    ]);
    return Scaffold(
      appBar: header ? null : AppBar(title: Text(title), automaticallyImplyLeading: back, actions: actions),
      body: onRefresh == null ? list : RefreshIndicator(onRefresh: onRefresh!, child: list),
    );
  }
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
            Text(title, textAlign: align, style: Brand.title(size, cs.onSurface).copyWith(height: 1.3)),
            if (body.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 10), child: Text(body, textAlign: align, style: TextStyle(color: cs.onSurfaceVariant, height: 1.65))),
            if (action != null) Padding(padding: const EdgeInsets.only(top: 22), child: action),
            if (note.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 12), child: Text(note, textAlign: align, style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13))),
          ],
        );
    if (!art) return Padding(padding: EdgeInsets.fromLTRB(8, MediaQuery.sizeOf(context).height * 0.08, 8, 0), child: words(TextAlign.center, 26));
    return LayoutBuilder(builder: (context, box) {
      final painting = ClipRRect(borderRadius: BorderRadius.circular(Brand.r2), child: const Painting());
      // 宽窗口（桌面、平板横着）：字在左、画在右，和网站首屏一样；窄的上下排
      if (box.maxWidth >= 720) {
        return Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1180),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 28),
              child: Row(children: [
                Expanded(flex: 38, child: words(TextAlign.start, 38)),
                const SizedBox(width: 48),
                Expanded(flex: 58, child: AspectRatio(aspectRatio: 16 / 10, child: painting)),
              ]),
            ),
          ),
        );
      }
      return Column(children: [
        SizedBox(height: math.min(box.maxWidth * 0.68, MediaQuery.sizeOf(context).height * 0.34), width: double.infinity, child: painting),
        const SizedBox(height: 26),
        Padding(padding: const EdgeInsets.symmetric(horizontal: 8), child: words(TextAlign.center, 26)),
      ]);
    });
  }
}
