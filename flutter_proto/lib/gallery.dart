// 光阴集：三十幅画，各有晨光和月夜。三处看得到：
//  - GalleryPage：一页小图（主页面右上角的画框按钮、设置 › 外观）
//  - GalleryStage：全屏赏画。默认整幅挂在墙上、一点不裁，点「铺满全屏」才裁边。左右划换画，上下划换昼夜，点一下显示 / 收起按钮，没人碰就自己往下换
//  - IdleArt：闲着没人碰，自动挂上一幅，碰一下就回来
// 小图随安装包带着，大图（4K，3840×2160，一张两三 MB）用到才从 get.hazel.direct 取，取过的存在本机；没网就先看小图。
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import 'awake.dart';
import 'brand.dart';
import 'desktop/state.dart';
import 'desktop/theme.dart' show isDesktop;
import 'lang.dart';
import 'native.dart';
import 'store.dart';
import 'ui.dart';

const paintings = <(String zh, String en)>[
  ('星月夜', 'The Starry Night'),
  ('罗讷河上的星夜', 'Starry Night Over the Rhône'),
  ('露天咖啡座', 'Café Terrace'),
  ('向日葵', 'Sunflowers'),
  ('鸢尾花', 'Irises'),
  ('圣玛丽海滩上的渔船', 'Fishing Boats at Saintes-Maries'),
  ('麦田与柏树', 'Wheat Field with Cypresses'),
  ('橄榄树与阿尔皮耶山', 'Olive Trees with the Alpilles'),
  ('黄房子', 'The Yellow House'),
  ('夜间咖啡馆', 'The Night Café'),
  ('奥维尔教堂', 'The Church at Auvers'),
  ('树根', 'Tree Roots'),
  ('杏花', 'Almond Blossom'),
  ('罂粟花与蝴蝶', 'Poppies and Butterflies'),
  ('粉玫瑰', 'Roses'),
  ('麦田群鸦', 'Wheatfield with Crows'),
  ('雨中的麦田', 'Rain'),
  ('科德维尔的茅屋', 'Thatched Cottages at Cordeville'),
  ('柏树与星空下的路', 'Road with Cypress and Star'),
  ('阿尔勒的卧室', 'The Bedroom'),
  ('播种者', 'The Sower'),
  ('梵高的椅子', 'Van Gogh’s Chair'),
  ('圣玛丽海景', 'Seascape at Saintes-Maries'),
  ('朗格卢瓦桥', 'The Langlois Bridge'),
  ('桑树', 'The Mulberry Tree'),
  ('收获', 'The Harvest'),
  ('阿尔勒医院的庭院', 'Garden of the Hospital in Arles'),
  ('红葡萄园', 'The Red Vineyard'),
  ('高更的扶手椅', 'Gauguin’s Chair'),
  ('盛开的栗树枝', 'Blossoming Chestnut Branches'),
];
String paintingName(int i) => isZh ? paintings[i].$1 : paintings[i].$2;
String _file(int i, bool night) => '${'${i + 1}'.padLeft(2, '0')}-${night ? 'night' : 'day'}.webp';
String thumbOf(int i, bool night) => 'assets/gallery/${_file(i, night)}';

/// 大图：存在本机的直接给；没有就取一份存下来。取不到给 null，画面停在小图上
abstract final class PaintingFiles {
  static const _from = 'https://get.hazel.direct/gallery/4k/';
  /// 存在哪儿；测试里换掉
  static Directory? dir;
  static final _busy = <String, Future<File?>>{};
  static final ready = <String, File>{};

  static Future<File?> get(int i, bool night) {
    final name = _file(i, night), have = ready[name];
    if (have != null) return Future.value(have);
    // 花括号不能省：写成 => 会把这个 Future 自己返回去，等于等自己，永远等不到（1.9.58 的大图就这样一直没显示出来）
    return _busy[name] ??= _get(name).whenComplete(() {
      _busy.remove(name);
    });
  }

  static File? now(int i, bool night) => ready[_file(i, night)];

  static Future<File?> _get(String name) async {
    try {
      final d = dir ??= await Directory('${(await getApplicationSupportDirectory()).path}/gallery4k').create(recursive: true);
      final f = File('${d.path}/$name');
      if (!await f.exists()) {
        final r = await http.get(Uri.parse('$_from$name')).timeout(const Duration(seconds: 90));
        final b = r.bodyBytes;
        // 有的网络会拿登录页顶替：不是 WebP 的不要
        if (r.statusCode != 200 || b.length < 1000 || String.fromCharCodes(b, 8, 12) != 'WEBP') return null;
        final part = File('${f.path}.part');
        await part.writeAsBytes(b, flush: true);
        await part.rename(f.path);
      }
      return ready[name] = f;
    } catch (_) {
      return null;
    }
  }
}

/// 一幅画：先垫小图，大图到了盖上去。大图按屏幕实际要的大小解（4K 整张解开要 32 MB，手机竖着只用得上一小半）
class _Canvas extends StatefulWidget {
  const _Canvas({super.key, required this.i, required this.night, required this.fill});
  final int i;
  final bool night;
  /// 铺满、裁边；否则整幅都在
  final bool fill;
  @override
  State<_Canvas> createState() => _CanvasState();
}

class _CanvasState extends State<_Canvas> {
  late File? file = PaintingFiles.now(widget.i, widget.night);

  @override
  void initState() {
    super.initState();
    if (file == null) PaintingFiles.get(widget.i, widget.night).then((f) => mounted && f != null ? setState(() => file = f) : null);
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final fit = widget.fill ? BoxFit.cover : BoxFit.contain;
        final across = widget.fill ? math.max(box.maxWidth, box.maxHeight * 16 / 9) : math.min(box.maxWidth, box.maxHeight * 16 / 9);
        final px = (across * MediaQuery.devicePixelRatioOf(context)).ceil();
        return Semantics(
        image: true,
        label: paintingName(widget.i),
        child: Stack(fit: StackFit.expand, children: [
          Image.asset(thumbOf(widget.i, widget.night), fit: fit, excludeFromSemantics: true),
          if (file != null)
            Image.file(
              file!, fit: fit, excludeFromSemantics: true, filterQuality: FilterQuality.medium, gaplessPlayback: true,
              cacheWidth: px < 3840 ? px : null,
              frameBuilder: (_, child, frame, sync) => sync ? child : AnimatedOpacity(opacity: frame == null ? 0 : 1, duration: const Duration(milliseconds: 300), child: child),
              errorBuilder: (_, _, _) => const SizedBox(),
            ),
        ]),
        );
      });
}

/* ───────────── 全屏赏画 ───────────── */

class GalleryStage extends StatefulWidget {
  const GalleryStage({super.key, required this.start, this.idle = false});
  final int start;
  /// 闲着自动挂上来的：碰一下就收，不改窗口、不拦着熄屏
  final bool idle;

  static bool open = false;
  static Future<void> show({int? start, bool idle = false}) async {
    final nav = navKey.currentState;
    if (open || nav == null) return;
    open = true;
    pageDepth.value++; // 底下的信息流停一停
    // 自己开的全屏自己收；本来就全屏的不动它
    final full = isDesktop && !idle && !deskFull.value;
    if (full) unawaited(setFullscreen(true));
    if (!isDesktop) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      if (!idle) Native.orientation('auto');
    }
    if (!idle) Awake.hold(GalleryStage, true);
    try {
      await nav.push(PageRouteBuilder<void>(
        transitionDuration: Duration(milliseconds: idle ? 1200 : 400),
        reverseTransitionDuration: const Duration(milliseconds: 250),
        transitionsBuilder: (_, a, _, child) => FadeTransition(opacity: a, child: child),
        pageBuilder: (_, _, _) => GalleryStage(start: start ?? Store.i.artAt % paintings.length, idle: idle),
      ));
    } finally {
      Awake.hold(GalleryStage, false);
      if (!isDesktop) {
        SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
        if (!idle) Native.orientation('portrait');
      }
      if (full) unawaited(setFullscreen(false));
      pageDepth.value--;
      open = false;
    }
  }

  @override
  State<GalleryStage> createState() => _GalleryStageState();
}

class _GalleryStageState extends State<GalleryStage> {
  late int i = widget.start;
  late bool night = Store.i.dark;
  late bool tools = !widget.idle;
  /// 铺满全屏（裁边）；默认整幅都在
  bool fill = false;
  Timer? _hide, _next;

  @override
  void initState() {
    super.initState();
    addKeyHandler(_onKey);
    _turned();
    if (tools) WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _wake() : null);
  }

  @override
  void dispose() {
    removeKeyHandler(_onKey);
    _hide?.cancel();
    _next?.cancel();
    super.dispose();
  }

  void _turned() {
    Store.i.artAt = i;
    _next?.cancel();
    _next = Timer(const Duration(minutes: 1), () => _step(1));
    // 前后两幅和这一幅的另一种光线先取回来
    PaintingFiles.get(i, night).then((_) {
      if (!mounted) return;
      PaintingFiles.get((i + 1) % paintings.length, night);
      PaintingFiles.get(i, !night);
    });
  }

  void _wake() {
    if (!tools) setState(() => tools = true);
    _hide?.cancel();
    if (MediaQuery.accessibleNavigationOf(context)) return; // 开着读屏：按钮一直在，不然找不到
    _hide = Timer(const Duration(milliseconds: 2800), () => mounted ? setState(() => tools = false) : null);
  }

  void _step(int by) {
    if (!mounted) return;
    setState(() => i = (i + by) % paintings.length);
    _turned();
  }

  void _light() {
    setState(() => night = !night);
    _turned();
  }

  void _tap() {
    if (widget.idle) return _close();
    if (!tools) return _wake();
    _hide?.cancel();
    setState(() => tools = false);
  }

  void _close() {
    if (mounted && ModalRoute.of(context)?.isCurrent == true) Navigator.of(context).pop();
  }

  bool _onKey(KeyEvent e) {
    if (ctrlOrCmd) return false;
    final k = e.logicalKey;
    if (k == LogicalKeyboardKey.arrowRight) {
      _step(1);
    } else if (k == LogicalKeyboardKey.arrowLeft) {
      _step(-1);
    } else if (k == LogicalKeyboardKey.arrowUp || k == LogicalKeyboardKey.arrowDown || k == LogicalKeyboardKey.keyD) {
      _light();
    } else if (k == LogicalKeyboardKey.keyF) {
      _fit();
    } else if (k == LogicalKeyboardKey.escape || widget.idle) {
      _close();
    } else {
      return isDesktop; // 电脑上别的键也别传到底下的页面去；手机上放行，音量键要管用
    }
    return true;
  }

  void _fit() => setState(() => fill = !fill);

  @override
  Widget build(BuildContext context) {
    final wall = night ? Brand.night : Brand.paperHi, ink = night ? Brand.paper : Brand.ink;
    // 整幅：画尽量大。上下空得够多（竖屏、iPad）就略靠上挂，名字写在画底下；空得不多就居中，名字和按钮一起出来
    final screen = MediaQuery.sizeOf(context), tall = math.min(screen.height, screen.width * 9 / 16), room = (screen.height - tall) / 2;
    final sign = !fill && room >= 107, top = fill ? 0.0 : sign ? room * 0.6 : room;
    final calm = MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 700);
    final art = AnimatedSwitcher(
      duration: calm,
      layoutBuilder: (now, old) => Stack(fit: StackFit.expand, children: [...old, ?now]),
      child: _Canvas(key: ValueKey((i, night)), i: i, night: night, fill: fill),
    );
    Widget button(IconData icon, String tip, VoidCallback f) => IconButton(
          onPressed: () {
            f();
            if (mounted) _wake();
          },
          icon: Icon(icon), color: Colors.white, tooltip: tip,
        );
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: MouseRegion(
        cursor: tools ? MouseCursor.defer : SystemMouseCursors.none,
        onHover: (e) => e.delta.distance > 1 ? _wake() : null,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _tap,
          onHorizontalDragEnd: (d) => (d.primaryVelocity ?? 0).abs() > 120 ? _step(d.primaryVelocity! < 0 ? 1 : -1) : null,
          onVerticalDragEnd: (d) => (d.primaryVelocity ?? 0).abs() > 120 ? _light() : null,
          child: Material(
            color: wall,
            child: Stack(fit: StackFit.expand, children: [
              AnimatedContainer(duration: calm, color: wall),
              Positioned(left: 0, right: 0, top: top, height: fill ? screen.height : tall, child: art),
              if (sign)
                Positioned(
                  left: 24, right: 24, top: top + tall + 16,
                  child: Text(paintingName(i), textAlign: TextAlign.center, maxLines: 1, overflow: TextOverflow.ellipsis, style: Brand.title(22, ink)),
                ),
              IgnorePointer(
                ignoring: !tools,
                child: AnimatedOpacity(
                  opacity: tools ? 1 : 0,
                  duration: const Duration(milliseconds: 300),
                  child: Stack(children: [
                    if (!sign)
                      Positioned(
                        left: 0, right: 0, top: 0,
                        child: Container(
                          padding: EdgeInsets.fromLTRB(28, 24 + MediaQuery.paddingOf(context).top, 28, 56),
                          decoration: const BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0x99000000), Color(0x00000000)])),
                          child: Text('${paintingName(i)} · ${night ? L.artNight : L.artDay}', textAlign: TextAlign.center, style: Brand.title(24, Colors.white)),
                        ),
                      ),
                    Positioned(
                      left: 0, right: 0, bottom: 26 + MediaQuery.paddingOf(context).bottom,
                      child: Center(
                        child: DecoratedBox(
                          decoration: BoxDecoration(color: const Color(0xB816110D), borderRadius: BorderRadius.circular(40), border: Border.all(color: Colors.white12)),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            child: Row(mainAxisSize: MainAxisSize.min, children: [
                              button(Icons.chevron_left_rounded, L.artPrev, () => _step(-1)),
                              button(Icons.chevron_right_rounded, L.artNext, () => _step(1)),
                              button(night ? Icons.light_mode_outlined : Icons.dark_mode_outlined, night ? L.artToDay : L.artToNight, _light),
                              button(fill ? Icons.fullscreen_exit_rounded : Icons.fullscreen_rounded, fill ? L.artWhole : L.artFill, _fit),
                              button(Icons.close_rounded, L.artClose, _close),
                            ]),
                          ),
                        ),
                      ),
                    ),
                  ]),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

/* ───────────── 一页小图 ───────────── */

/// 右上角的画框。偶尔自己跳一下，让人知道有它：没打开过光阴集的，来了 5 秒跳一次、之后每 45 秒一次；
/// 打开过的，每 5 分钟才一次。放着片、开着别的页面、系统设了「减弱动态效果」都不跳
class GalleryButton extends StatefulWidget {
  const GalleryButton({super.key, this.size});
  final double? size;
  static const first = Duration(seconds: 5), often = Duration(seconds: 45), rarely = Duration(minutes: 5);
  @override
  State<GalleryButton> createState() => _GalleryButtonState();
}

class _GalleryButtonState extends State<GalleryButton> with SingleTickerProviderStateMixin {
  late final hop = AnimationController(vsync: this, duration: const Duration(milliseconds: 1100));
  Timer? _next;

  // 起跳、落地、再小跳一下
  static final _up = TweenSequence<double>([
    for (final (a, b, c, w) in const [(0.0, 1.0, Curves.easeOutQuad, 22.0), (1.0, 0.0, Curves.easeInQuad, 20.0), (0.0, 0.45, Curves.easeOutQuad, 15.0), (0.45, 0.0, Curves.easeInQuad, 14.0), (0.0, 0.0, Curves.linear, 29.0)])
      TweenSequenceItem(tween: Tween(begin: a, end: b).chain(CurveTween(curve: c)), weight: w),
  ]);
  // 挂着的画被碰了一下：左右晃两下停住
  static double _tilt(double t) => math.sin(t * math.pi * 4) * 0.16 * (1 - t);

  @override
  void initState() {
    super.initState();
    _wait(Store.i.artSeen ? GalleryButton.rarely : GalleryButton.first);
  }

  @override
  void dispose() {
    _next?.cancel();
    hop.dispose();
    super.dispose();
  }

  void _wait(Duration d) => _next = Timer(d, () {
        if (!mounted) return;
        final here = Visibility.of(context) && ModalRoute.of(context)?.isCurrent != false && pageDepth.value == 0;
        final life = WidgetsBinding.instance.lifecycleState;
        if (here && !Awake.playing && !MediaQuery.disableAnimationsOf(context) && (life == null || life == AppLifecycleState.resumed)) hop.forward(from: 0);
        _wait(Store.i.artSeen ? GalleryButton.rarely : GalleryButton.often);
      });

  @override
  Widget build(BuildContext context) => IconButton(
        onPressed: GalleryPage.open,
        tooltip: L.gallery,
        icon: AnimatedBuilder(
          animation: hop,
          child: Icon(Icons.filter_frames_outlined, size: widget.size),
          builder: (_, child) => hop.isAnimating
              ? Transform.translate(offset: Offset(0, -_up.evaluate(hop) * (widget.size ?? 24) * 0.42), child: Transform.rotate(angle: _tilt(hop.value), child: child))
              : child!,
        ),
      );
}

class GalleryPage extends StatelessWidget {
  const GalleryPage({super.key});
  static bool _open = false;
  static Future<void> open() async {
    if (_open) return;
    _open = true;
    Store.i.seenArt();
    try {
      await pushPage(const GalleryPage());
    } finally {
      _open = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final th = Theme.of(context), night = th.brightness == Brightness.dark, pad = MediaQuery.paddingOf(context);
    return Scaffold(
      appBar: AppBar(title: Text(L.gallery), actions: [
        IconButton(onPressed: () => GalleryStage.show(), icon: const Icon(Icons.fullscreen_rounded), tooltip: L.artStart),
        const SizedBox(width: 4),
      ]),
      body: CustomScrollView(slivers: [
        SliverPadding(
          padding: EdgeInsets.fromLTRB(16 + pad.left, 4, 16 + pad.right, 16),
          sliver: SliverToBoxAdapter(child: Text(isDesktop ? L.gallerySubDesktop : L.gallerySub, style: TextStyle(color: th.colorScheme.onSurfaceVariant, height: 1.6))),
        ),
        SliverPadding(
          padding: EdgeInsets.symmetric(horizontal: 16 + (pad.left > pad.right ? pad.left : pad.right)),
          sliver: SliverGrid.builder(
            gridDelegate: const _Frames(),
            itemCount: paintings.length,
            itemBuilder: (_, i) => InkWell(
              onTap: () => GalleryStage.show(start: i),
              borderRadius: BorderRadius.circular(Brand.r2),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                AspectRatio(
                  aspectRatio: 16 / 9,
                  child: ClipRRect(borderRadius: BorderRadius.circular(Brand.r2), child: Image.asset(thumbOf(i, night), fit: BoxFit.cover, gaplessPlayback: true, excludeFromSemantics: true)),
                ),
                const SizedBox(height: 7),
                Text(paintingName(i), maxLines: 1, overflow: TextOverflow.ellipsis, style: Brand.title(15, th.colorScheme.onSurface)),
              ]),
            ),
          ),
        ),
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.fromLTRB(16, 20, 16, 28 + pad.bottom),
            child: Text(L.galleryCredit, textAlign: TextAlign.center, style: TextStyle(color: th.hintColor, fontSize: 12)),
          ),
        ),
      ]),
    );
  }
}

/// 手机两列，宽屏每格至少 260
class _Frames extends SliverGridDelegate {
  const _Frames();
  @override
  SliverGridLayout getLayout(SliverConstraints c) {
    const gap = 14.0;
    final w = c.crossAxisExtent, n = w < 560 ? 2 : (w + gap) ~/ (260 + gap), cell = (w - gap * (n - 1)) / n;
    return SliverGridRegularTileLayout(
      crossAxisCount: n, mainAxisStride: cell * 9 / 16 + 34 + gap, crossAxisStride: cell + gap,
      childMainAxisExtent: cell * 9 / 16 + 34, childCrossAxisExtent: cell, reverseCrossAxis: axisDirectionIsReversed(c.crossAxisDirection),
    );
  }

  @override
  bool shouldRelayout(_Frames o) => false;
}

/* ───────────── 闲时挂画 ───────────── */

/// 包在 App 外面，数多久没人碰了。放着片、开着弹窗、正在打字、窗口不在前面的时候都不挂
class IdleArt extends StatefulWidget {
  const IdleArt({super.key, required this.child});
  final Widget child;
  static const choices = [0, 1, 5, 15];
  @override
  State<IdleArt> createState() => _IdleArtState();
}

class _IdleArtState extends State<IdleArt> with WidgetsBindingObserver {
  static const _every = Duration(seconds: 10);
  Duration _still = Duration.zero;
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    HardwareKeyboard.instance.addHandler(_key);
    _tick = Timer.periodic(_every, (_) => _look());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    HardwareKeyboard.instance.removeHandler(_key);
    _tick?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) => _touch();

  void _touch() => _still = Duration.zero;

  bool _key(KeyEvent _) {
    _touch();
    return false;
  }

  void _look() {
    final min = Store.i.idleArt;
    if (min == 0 || Awake.playing || typing || GalleryStage.open || Native.pipOn.value || WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) return _touch();
    _still += _every;
    if (_still < Duration(minutes: min)) return;
    if (navKey.currentState?.canPop() != false) return;
    GalleryStage.show(start: (Store.i.artAt + 1) % paintings.length, idle: true);
  }

  @override
  Widget build(BuildContext context) => Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (_) => _touch(),
        onPointerMove: (_) => _touch(),
        onPointerHover: (_) => _touch(),
        onPointerSignal: (_) => _touch(),
        child: widget.child,
      );
}
