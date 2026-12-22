// 没有片子可看的时候（第一次打开、没给权限、没连服务器）：一幅画、一句话、一个按钮。画和 hazel.direct 首页是同一幅，
// 浅色是晨光，深色是月夜。只用在这些空着的地方——有片子的页面和播放页都不放。
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'brand.dart';

class Painting extends StatelessWidget {
  const Painting({super.key, this.alignment = const Alignment(0.35, 0.2)});
  final Alignment alignment;
  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: Image.asset(
          Theme.of(context).brightness == Brightness.dark ? 'assets/art/night.webp' : 'assets/art/day.webp',
          fit: BoxFit.cover, alignment: alignment, gaplessPlayback: true,
        ),
      );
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
    if (!art) return Padding(padding: EdgeInsets.fromLTRB(8, MediaQuery.sizeOf(context).height * 0.2, 8, 0), child: words(TextAlign.center, 26));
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
