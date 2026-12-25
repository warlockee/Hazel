// 白天 / 黑夜一点就换：主页面右上角的太阳 / 月亮按钮。新的天色从按钮那儿铺开，和 hazel.direct 上一样。
// 做法：换之前先把整个界面拍一张，换好以后把这张旧的盖在上面，中间的洞越开越大。
import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'lang.dart';
import 'scene.dart' show Art, Painting;
import 'store.dart';

class ToneButton extends StatelessWidget {
  const ToneButton({super.key, this.size});
  final double? size;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return IconButton(
      onPressed: () {
        final b = context.findRenderObject() as RenderBox;
        ToneStage.flip(context, b.localToGlobal(b.size.center(Offset.zero)));
      },
      icon: Icon(dark ? Icons.light_mode_outlined : Icons.dark_mode_outlined, size: size),
      tooltip: dark ? L.toDay : L.toNight,
    );
  }
}

/// 包在整个 App 外面，管铺开的那一下
class ToneStage extends StatefulWidget {
  const ToneStage({super.key, required this.child});
  final Widget child;

  static _ToneStageState? _on;
  static Future<void> flip(BuildContext context, Offset from) async {
    final to = !Store.i.dark, s = _on;
    if (s == null || MediaQuery.disableAnimationsOf(context)) return Store.i.setDark(to);
    if (s._busy) return;
    s._busy = true;
    // 另一套画先解好码，不然换过去那一瞬间画的位置是空的
    try {
      await Future.wait([for (final a in Art.values) precacheImage(AssetImage(Painting.asset(a, to)), context)]).timeout(const Duration(milliseconds: 600));
    } catch (_) {}
    await s._run(to, from);
  }

  @override
  State<ToneStage> createState() => _ToneStageState();
}

class _ToneStageState extends State<ToneStage> with SingleTickerProviderStateMixin {
  final _key = GlobalKey();
  late final _t = AnimationController(vsync: this, duration: const Duration(milliseconds: 750));
  ui.Image? _old;
  Offset _from = Offset.zero;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    ToneStage._on = this;
  }

  @override
  void dispose() {
    if (ToneStage._on == this) ToneStage._on = null;
    _t.dispose();
    _old?.dispose();
    super.dispose();
  }

  Future<void> _run(bool dark, Offset from) async {
    try {
      final b = _key.currentContext?.findRenderObject();
      final img = mounted && b is RenderRepaintBoundary ? await b.toImage(pixelRatio: MediaQuery.devicePixelRatioOf(context)) : null;
      if (!mounted) return img?.dispose();
      setState(() {
        _old = img;
        _from = from;
      });
      _t.value = 0;
      Store.i.setDark(dark);
      if (img != null) await _t.forward().orCancel;
    } catch (_) {
      if (Store.i.dark != dark) Store.i.setDark(dark);
    } finally {
      final img = _old;
      if (mounted) setState(() => _old = null);
      if (img != null) WidgetsBinding.instance.addPostFrameCallback((_) => img.dispose());
      _busy = false;
    }
  }

  @override
  Widget build(BuildContext context) => Stack(fit: StackFit.expand, children: [
        RepaintBoundary(key: _key, child: widget.child),
        if (_old != null) IgnorePointer(child: CustomPaint(painter: _Reveal(_old!, _from, CurvedAnimation(parent: _t, curve: Curves.easeInOutCubic)))),
      ]);
}

class _Reveal extends CustomPainter {
  _Reveal(this.old, this.from, this.t) : super(repaint: t);
  final ui.Image old;
  final Offset from;
  final Animation<double> t;

  @override
  void paint(Canvas canvas, Size size) {
    final all = Offset.zero & size;
    final far = Offset(math.max(from.dx, size.width - from.dx), math.max(from.dy, size.height - from.dy)).distance;
    canvas.clipPath(Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(all)
      ..addOval(Rect.fromCircle(center: from, radius: far * t.value)));
    canvas.drawImageRect(old, Offset.zero & Size(old.width.toDouble(), old.height.toDouble()), all, Paint());
  }

  @override
  bool shouldRepaint(_Reveal o) => o.old != old || o.from != from;
}
