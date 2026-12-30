// 打开 App 先看到的一整幅画。点一下（往上推、按键也行）画就卷上去，收成「本机」页顶上那一条，列表从下面跟上来。
//  - 只在冷启动、而且离上回用过了几个小时才自己出来；从文件、分享链接、邀请打开的直接办事，不出
//  - 在「本机」页最顶上往下拉、或者点一下页头的画，能把整幅画再请回来
//  - 画还是页头那一幅：竖屏用往上接了天空的竖版（树、长椅那一块和横幅是同样的像素），收的时候镜头从树拉开成全景
// 画的摆法全在 CoverPlan 里，是纯算术，test/cover_test.dart 逐项验。
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'brand.dart';
import 'desktop/smoke.dart';
import 'lang.dart';
import 'openfile.dart';
import 'scene.dart';
import 'store.dart';
import 'ui.dart';

/// 竖版画里，哪一块是横幅的哪一块（都按各自宽高的比例）
abstract final class CoverArt {
  static const wide = Size(1510, 850), tall = Size(1290, 2796);
  static const inWide = Rect.fromLTRB(0.449, 0, 1, 1), inTall = Rect.fromLTRB(0, 0.528, 1, 1);

  /// 太阳 / 月亮在两张画里的位置不一样：圆心（各按宽高的比例）、半径（按宽的比例）
  static const orbTall = (Offset(0.3967, 0.2992), 0.1168), orbWide = (Offset(0.2836, 0.2712), 0.0642);

  /// 收的时候两张画里的都先抹掉（hush：一小块没有太阳的天），另放一个（orb）从这边滑到那边——不然半路上天上挂着两个月亮
  static String part(String name, bool dark) => 'assets/cover/$name-${dark ? 'night' : 'day'}.webp';
  static String wideAsset(bool dark) => 'assets/cover/wide-${dark ? 'night' : 'day'}.webp';
  static String tallAsset(bool dark) => 'assets/cover/tall-${dark ? 'night' : 'day'}.webp';
}

Rect _cover(Size art, Size box, Alignment at) {
  final k = math.max(box.width / art.width, box.height / art.height), s = art * k;
  return Rect.fromLTWH((box.width - s.width) * (at.x + 1) / 2, (box.height - s.height) * (at.y + 1) / 2, s.width, s.height);
}

/// 收到一半的时候各样东西在哪。t：1 = 整幅，0 = 收成页头
class CoverPlan {
  CoverPlan({required this.area, required this.header, this.scrolled = 0})
      : portrait = area.width < area.height * 0.9,
        end = _cover(CoverArt.wide, Size(area.width, header > 0 ? header : area.width * 0.5), Art.tree.at).shift(Offset(0, header > 0 ? -scrolled : -area.width * 0.5)) {
    if (portrait) {
      tallFrom = _cover(CoverArt.tall, area, Alignment.bottomCenter);
      final known = Rect.fromLTRB(
        tallFrom!.left + tallFrom!.width * CoverArt.inTall.left, tallFrom!.top + tallFrom!.height * CoverArt.inTall.top,
        tallFrom!.left + tallFrom!.width * CoverArt.inTall.right, tallFrom!.top + tallFrom!.height * CoverArt.inTall.bottom,
      );
      final w = known.width / CoverArt.inWide.width, h = known.height / CoverArt.inWide.height;
      start = Rect.fromLTWH(known.left - w * CoverArt.inWide.left, known.top - h * CoverArt.inWide.top, w, h);
    } else {
      start = _cover(CoverArt.wide, area, const Alignment(0.35, 0.2));
    }
  }

  final Size area;
  /// 页头那条画有多高；0 = 这一页眼下没有页头（还没给权限），整幅画直接卷出屏幕
  final double header, scrolled;
  final bool portrait;
  final Rect end;
  late final Rect start;
  Rect? tallFrom;

  double get landing => math.max(0, header - scrolled);
  /// 手指要走多远
  double get travel => area.height - landing;
  /// 画的下沿
  double bottom(double t) => landing + travel * t;
  /// 底下那一页要往下让多少
  double shift(double t) => bottom(t) - landing;
  Rect wide(double t) => Rect.lerp(end, start, t)!;
  static Rect _disc(Rect art, (Offset, double) orb, double k) => Rect.fromCircle(center: art.topLeft + Offset(orb.$1.dx * art.width, orb.$1.dy * art.height), radius: orb.$2 * art.width * k);
  /// 滑着的那个太阳 / 月亮（素材里圆盘的半径占边长的 0.4）
  Rect orb(double t) => Rect.lerp(_disc(wide(0), CoverArt.orbWide, 1.25), _disc(tall(1)!, CoverArt.orbTall, 1.25), t)!;
  /// 抹掉用的那块天，边长是半径的 3.2 倍
  Rect hushTall(double t) => _disc(tall(t)!, CoverArt.orbTall, 1.6);
  /// 同上，相对横幅自己的左上角
  Rect hushWide(double t) => _disc(Offset.zero & wide(t).size, CoverArt.orbWide, 1.6);

  /// 竖版跟着横幅的上沿走：露在横幅上面的永远是接出来的那片天
  Rect? tall(double t) => tallFrom?.shift(Offset(0, wide(t).top - start.top));
}

class OpeningArt {
  static final _on = <_CoverStageState>[];
  static bool _asked = false;
  /// 隔了多久再打开才出
  static const rest = Duration(hours: 3);

  /// 这次启动出不出。只问一次：从服务器退回来、换语言重建都不再出
  static bool _first() {
    if (_asked) return false;
    _asked = true;
    return !smoke && Store.i.coverOn && DateTime.now().millisecondsSinceEpoch - Store.i.lastUsed >= rest.inMilliseconds;
  }

  /// 返回键：画铺着就先收起来
  static bool back() {
    final s = _on.where((s) => s.mounted && s._t.value > 0).firstOrNull;
    s?._settle(false);
    return s != null;
  }

  /// 点页头的画
  static void show(BuildContext context) => context.findAncestorStateOfType<_CoverStageState>()?._raise();

  /// 有正事要办（打开文件、收到邀请）：立刻让开，这次启动也不再出
  static void skip() {
    _asked = true;
    for (final s in _on) {
      s._t.value = 0;
    }
  }

  @visibleForTesting
  static void reset() => _asked = false;

  /// 第一帧就要有画：开机画面多留一小会儿，等画解好码再放行；超过 [most] 不等了
  static Future<void> ready(Size physical, {Duration most = const Duration(milliseconds: 500)}) async {
    if (_asked || smoke || !Store.i.coverOn || DateTime.now().millisecondsSinceEpoch - Store.i.lastUsed < rest.inMilliseconds) return;
    final dark = Store.i.dark, portrait = physical.width < physical.height * 0.9;
    final done = Completer<void>();
    final s = (portrait ? AssetImage(CoverArt.tallAsset(dark)) as ImageProvider : wideImage(dark, physical.width)).resolve(ImageConfiguration.empty);
    final l = ImageStreamListener((_, _) => done.isCompleted ? null : done.complete(), onError: (_, _) => done.isCompleted ? null : done.complete());
    s.addListener(l);
    await done.future.timeout(most, onTimeout: () {});
    // 监听留到画真正上了屏再撤，不然缓存可能先把它清掉
    Timer(const Duration(seconds: 3), () => s.removeListener(l));
  }
}

/// 横幅按屏幕解到够用的大小：手机上不必把 2880 宽的整张摊在内存里。页头（scene.dart 的 Painting）用的也是它，收到底时才严丝合缝
ImageProvider wideImage(bool dark, double physicalWidth) => ResizeImage(AssetImage(CoverArt.wideAsset(dark)), width: physicalWidth <= 1500 ? 1600 : 2880);

/// 包在主界面的几页外面。[here]：眼下在不在「本机」页；[bar]：底部标签栏，画铺满时沉到屏幕外
class CoverStage extends StatefulWidget {
  const CoverStage({super.key, required this.here, required this.child, this.bar});
  final bool here;
  final Widget child;
  final Widget? bar;

  /// 「本机」页告诉这里：列表滚到哪了、有没有页头、怎么重新读列表
  static CoverLink? linkOf(BuildContext context) => context.findAncestorStateOfType<_CoverStageState>()?.link;

  @override
  State<CoverStage> createState() => _CoverStageState();
}

class CoverLink {
  final scroll = ScrollController();
  bool header = true;
  /// 正在挑要删的：先别拉
  bool busy = false;
  /// 页头除了画以外的东西（渐变、标题、按钮）：收的时候跟着画的下沿一起走，到底时和真的页头重合
  Widget? chrome;
  Future<void> Function()? refresh;
}

class _CoverStageState extends State<CoverStage> with SingleTickerProviderStateMixin {
  final link = CoverLink();
  late final _t = AnimationController(vsync: this, value: widget.here && OpeningArt._first() ? 1 : 0);
  Size _area = Size.zero;
  /// 请回来的那一刻列表滚过了多少：画从页头眼下的位置长出来
  double _scrolled = 0;

  // 从列表顶上往下拉
  int? _finger;
  Offset _down = Offset.zero;
  bool _pulling = false;
  final _speed = VelocityTracker.withKind(PointerDeviceKind.touch);

  @override
  void initState() {
    super.initState();
    OpeningArt._on.add(this);
    HardwareKeyboard.instance.addHandler(_key);
    // 现在就记下：等第一次用到才算，画已经拉开了，会以为一直开着，那一层就不重画（整屏空白）
    _was = _t.value > 0;
    _t.addListener(_moved);
  }

  @override
  void dispose() {
    OpeningArt._on.remove(this);
    HardwareKeyboard.instance.removeHandler(_key);
    _t.dispose();
    link.scroll.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(CoverStage old) {
    super.didUpdateWidget(old);
    if (!widget.here) _t.value = 0;
  }

  bool _was = false;
  void _moved() {
    // 完全盖住 / 完全收起的那一刻，底下那页能不能点、要不要念给读屏的人听跟着变
    final open = _t.value > 0;
    if (open != _was) setState(() => _was = open);
  }

  double get _header => link.header && _area != Size.zero ? SceneHeader.heightOf(MediaQuery.sizeOf(context), MediaQuery.paddingOf(context).top) : 0;
  CoverPlan get _plan => CoverPlan(area: _area, header: _header, scrolled: _scrolled);

  bool get _still => MediaQuery.disableAnimationsOf(context);

  void _settle(bool open, {double speed = 0}) {
    if (!open && _t.value == 1) _scrolled = 0;
    if (_still) {
      _t.value = open ? 1 : 0;
    } else {
      // 走得远用得久一点；甩得快就跟着手快
      final far = (open ? 1 - _t.value : _t.value).clamp(0.0, 1.0);
      final ms = speed.abs() > 900 ? 300 : 260 + 340 * far;
      _t.animateTo(open ? 1 : 0, duration: Duration(milliseconds: ms.round()), curve: speed.abs() > 900 ? Curves.easeOutCubic : Curves.easeInOutCubic);
    }
    if (open) _t.value == 1 ? _top() : _whenDone(_top);
  }

  void _whenDone(VoidCallback f) {
    void l(AnimationStatus s) {
      if (s == AnimationStatus.forward || s == AnimationStatus.reverse) return;
      _t.removeStatusListener(l);
      if (mounted && _t.value == 1) f();
    }
    _t.addStatusListener(l);
  }

  /// 盖严了再把列表放回最上面，收下来时正好对上
  void _top() {
    _scrolled = 0;
    if (link.scroll.hasClients) link.scroll.jumpTo(0);
  }

  void _raise() {
    if (_t.value > 0 || !link.header || link.busy) return;
    _scrolled = link.scroll.hasClients ? math.max(0, link.scroll.offset) : 0;
    HapticFeedback.selectionClick();
    _warm().whenComplete(() {
      if (mounted && _t.value == 0) _settle(true);
    });
  }

  /// 铺满要用的那张先解好，不然刚拉开那几帧天空是空的
  Future<void> _warm() async {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final portrait = _area.width < _area.height * 0.9;
    try {
      await precacheImage(portrait ? AssetImage(CoverArt.tallAsset(dark)) : wideImage(dark, _physical(context)), context).timeout(const Duration(milliseconds: 400));
    } catch (_) {}
  }

  bool _key(KeyEvent e) {
    if (_t.value == 0 || e is! KeyDownEvent || pageDepth.value > 0 || navKey.currentState?.canPop() == true) return false;
    final k = e.logicalKey;
    if (HardwareKeyboard.instance.isMetaPressed || HardwareKeyboard.instance.isControlPressed || HardwareKeyboard.instance.isAltPressed) return false;
    if (![LogicalKeyboardKey.escape, LogicalKeyboardKey.enter, LogicalKeyboardKey.space, LogicalKeyboardKey.arrowDown, LogicalKeyboardKey.arrowUp, LogicalKeyboardKey.pageDown, LogicalKeyboardKey.select].contains(k)) return false;
    _settle(false);
    return true;
  }

  /* ── 往下拉 ── */
  void _onDown(PointerDownEvent e) {
    if (_finger != null || e.kind == PointerDeviceKind.mouse || !widget.here || _t.value > 0 || !link.header || link.busy) return;
    if (!link.scroll.hasClients || link.scroll.offset > 0) return;
    _finger = e.pointer;
    _down = e.position;
    _pulling = false;
    unawaited(_warm());
  }

  void _onMove(PointerMoveEvent e) {
    if (e.pointer != _finger) return;
    final d = e.position - _down;
    if (!_pulling) {
      if (d.dx.abs() > 14 && d.dx.abs() > d.dy.abs() || d.dy < -6) return _finger = null; // 横着划、往上滚，不是在拉
      if (d.dy < 14) return;
      _pulling = true;
      _down = e.position;
      _scrolled = 0;
      if (link.scroll.hasClients) link.scroll.jumpTo(0); // 列表放手，从这儿起画跟着手指走
      return;
    }
    _speed.addPosition(e.timeStamp, e.position);
    if (link.scroll.hasClients && link.scroll.offset != 0) link.scroll.jumpTo(0);
    _t.value = (d.dy / _plan.travel).clamp(0.0, 1.0);
  }

  void _onUp(PointerEvent e) {
    if (e.pointer != _finger) return;
    _finger = null;
    if (!_pulling) return;
    _pulling = false;
    link.refresh?.call(); // 往下拉一直是「重新读一遍」，拉多拉少都读
    final v = _speed.getVelocity().pixelsPerSecond.dy;
    _settle(e is! PointerCancelEvent && (v > 700 || (v > -300 && _t.value > 0.28)), speed: v);
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        // 安卓底下那条三个键的导航栏又高又不透明：画收在它上头，不然最底下那截被它挡掉，箭头跟着抬高、正好压在长椅上
        final nav = MediaQuery.viewPaddingOf(context).bottom, bar = nav >= 40 ? nav : 0.0;
        _area = Size(box.maxWidth, box.maxHeight - bar);
        final open = _t.value > 0;
        return Listener(
          onPointerDown: _onDown,
          onPointerMove: _onMove,
          onPointerUp: _onUp,
          onPointerCancel: _onUp,
          child: ClipRect(
            child: Stack(fit: StackFit.expand, children: [
              AnimatedBuilder(
                animation: _t,
                builder: (_, child) => Transform.translate(offset: Offset(0, _t.value == 0 ? 0 : _plan.shift(_t.value)), child: child),
                child: IgnorePointer(ignoring: open, child: ExcludeSemantics(excluding: open, child: RepaintBoundary(child: widget.child))),
              ),
              if (widget.bar != null)
                Positioned(
                  left: 0, right: 0, bottom: 0,
                  child: AnimatedBuilder(
                    animation: _t,
                    builder: (_, child) => FractionalTranslation(translation: Offset(0, Curves.easeIn.transform(_t.value)), child: child),
                    child: ExcludeSemantics(excluding: open, child: widget.bar!),
                  ),
                ),
              if (open && bar > 0) Positioned(left: 0, right: 0, bottom: 0, height: bar, child: FadeTransition(opacity: _t, child: ColoredBox(color: Theme.of(context).scaffoldBackgroundColor))),
              if (open) _Sheet(t: _t, plan: () => _plan, chrome: link.chrome, onClose: ([v = 0]) => _settle(false, speed: v), onDrag: (dy) => _t.value = (_t.value + dy / _plan.travel).clamp(0.0, 1.0), onDrop: (v) => _settle(v > 500 || (v > -400 && _t.value > 0.82), speed: v)),
            ]),
          ),
        );
      });
}

class _Sheet extends StatelessWidget {
  const _Sheet({required this.t, required this.chrome, required this.plan, required this.onClose, required this.onDrag, required this.onDrop});
  final Animation<double> t;
  final CoverPlan Function() plan;
  final Widget? chrome;
  final void Function([double speed]) onClose;
  final void Function(double dy) onDrag, onDrop;

  /// 没看完的上一部
  static LocalHist? get _last {
    final h = Store.i.locals.firstOrNull;
    return h != null && h.title.isNotEmpty && resumeFrom(h.t, h.dur) > 0 ? h : null;
  }

  @override
  Widget build(BuildContext context) {
    final th = Theme.of(context), dark = th.brightness == Brightness.dark, bg = th.scaffoldBackgroundColor, on = th.colorScheme.onSurface;
    final pad = MediaQuery.paddingOf(context), last = _last;
    final tallImg = Image(image: AssetImage(CoverArt.tallAsset(dark)), fit: BoxFit.fill, gaplessPlayback: true, filterQuality: FilterQuality.medium);
    final wideImg = Image(image: wideImage(dark, _physical(context)), fit: BoxFit.fill, gaplessPlayback: true, filterQuality: FilterQuality.medium);
    Widget part(String name) => Image(image: AssetImage(CoverArt.part(name, dark)), fit: BoxFit.fill, gaplessPlayback: true, filterQuality: FilterQuality.medium);
    final orb = part('orb'), hushTall = part('hush-tall'), hushWide = part('hush-wide');
    final p0 = plan(), big = p0.portrait ? math.min(p0.area.width * 0.17, 104.0) : math.min(p0.area.height * 0.12, 104.0);
    final words = Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(L.coverName, style: Brand.title(big, on).copyWith(height: 1.1)),
      const SizedBox(height: 10),
      Text(L.coverLine, style: Brand.title(math.max(18, big * 0.27), on.withValues(alpha: 0.86))),
      if (last != null) ...[
        SizedBox(height: math.max(14, big * 0.24)),
        ConstrainedBox(
          constraints: BoxConstraints(maxWidth: math.min(p0.area.width * 0.74, 440)),
          child: FilledButton.icon(
            style: FilledButton.styleFrom(backgroundColor: bg.withValues(alpha: 0.82), foregroundColor: on, iconColor: on, padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12), shape: const StadiumBorder()),
            onPressed: () {
              onClose();
              OpenFile.open(last.uri);
            },
            icon: const Icon(Icons.play_arrow_rounded),
            label: Text(L.coverResume(last.title), maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
        ),
      ],
    ]);
    final foot = Icon(Icons.keyboard_arrow_up_rounded, size: 30, color: (dark ? Brand.paper : Brand.ink).withValues(alpha: 0.8));
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
      child: Semantics(
        button: true,
        label: L.coverOpen,
        onTap: onClose,
        child: Listener(
          onPointerSignal: (e) => e is PointerScrollEvent && e.scrollDelta.dy > 0 ? onClose() : null,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            excludeFromSemantics: true,
            onTap: onClose,
            onVerticalDragUpdate: (d) => onDrag(d.delta.dy),
            onVerticalDragEnd: (d) => onDrop(d.primaryVelocity ?? 0),
            child: AnimatedBuilder(
              animation: t,
              builder: (context, _) {
                final p = plan(), v = t.value, bottom = p.bottom(v), wide = p.wide(v), tall = p.tall(v);
                final say = ((v - 0.8) / 0.2).clamp(0.0, 1.0);
                return Stack(children: [
                  Positioned(
                    left: 0, right: 0, top: 0, height: math.max(0, bottom),
                    child: ClipRect(
                      child: Stack(clipBehavior: Clip.none, children: [
                        if (tall != null) Positioned.fromRect(rect: tall, child: tallImg),
                        // 铺满时这几样看不见，但一直留着：图先解好，一收就有
                        if (tall == null)
                          Positioned.fromRect(rect: wide, child: wideImg)
                        else ...[
                          Positioned.fromRect(rect: p.hushTall(v), child: Opacity(opacity: v < 1 ? 1 : 0, child: hushTall)),
                          Positioned.fromRect(
                            rect: wide,
                            child: Opacity(opacity: v < 1 ? 1 : 0, child: _SoftTop(soft: 0.3 * (wide.top / (p.area.height * 0.16)).clamp(0.0, 1.0), child: Stack(fit: StackFit.expand, children: [wideImg, Positioned.fromRect(rect: p.hushWide(v), child: hushWide)]))),
                          ),
                          Positioned.fromRect(rect: p.orb(v), child: Opacity(opacity: v < 1 ? 1 : 0, child: orb)),
                        ],
                        if (chrome != null && p.header > 0)
                          Positioned(left: 0, right: 0, top: p.shift(v) - p.scrolled, height: p.header, child: IgnorePointer(child: ExcludeSemantics(child: Opacity(opacity: math.pow(1 - v, 2).toDouble(), child: chrome)))),
                      ]),
                    ),
                  ),
                  if (say > 0) ...[
                    // 月亮和树冠之间那片安静的天；横着的在月亮底下、湖面上头
                    Positioned(left: pad.left + p.area.width * 0.07, right: 24, top: tall != null ? math.max(pad.top + 28 - p.shift(1) + p.shift(v), tall.top + tall.height * 0.402) : wide.top + wide.height * 0.45, child: Opacity(opacity: say, child: words)),
                    Positioned(left: 24, right: 24, bottom: math.max(pad.bottom, 10) + 2 + (p.area.height - bottom), child: Opacity(opacity: say, child: foot)),
                  ],
                ]);
              },
            ),
          ),
        ),
      ),
    );
  }
}

double _physical(BuildContext context) => MediaQuery.sizeOf(context).width * MediaQuery.devicePixelRatioOf(context);

/// 横幅的上沿化开，和后面竖版的天接上；收到底时上沿已经在屏幕外，不用化了
class _SoftTop extends StatelessWidget {
  const _SoftTop({required this.soft, required this.child});
  /// 化开的那一段占多高；上沿快出屏幕时收窄到零
  final double soft;
  final Widget child;
  @override
  Widget build(BuildContext context) => soft <= 0 ? child : ShaderMask(
        blendMode: BlendMode.dstIn,
        shaderCallback: (r) => LinearGradient(
          begin: Alignment.topCenter, end: Alignment.bottomCenter, stops: [0, soft * 0.5, soft],
          colors: const [Colors.transparent, Color(0x80000000), Colors.black],
        ).createShader(r),
        child: child,
      );
}
