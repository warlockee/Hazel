// 桌面版播放器：FeedView 在桌面上的实现（参数、回调和安卓版一样，首页 / 播放页的逻辑共用）。
// 桌面播放页：
// - 一次一部，画面居中留黑边；右侧一列：上一部 / 序号 / 下一部、收藏、相关、AB 循环、更多
// - 底部控制条：进度条（悬停变粗）、播放、上一部、下一部、时间；右边字幕、倍速、音量、锁定、影院、全屏
// - 鼠标 2.8 秒不动、正在播放时，控件淡出（光标也藏起来）；暂停时一直显示
// - 单击画面 = 播放 / 暂停；滚轮：横向每 80px 快进 / 快退 5 秒，纵向调音量（触控板同理）
// - 快捷键：空格 播放/暂停 · ←/→ 5 秒（Shift 15 秒）· ↑/↓ 音量 5%（Shift 1%）· PageUp/PageDown 上一部/下一部
//   Delete 把正放着的本机文件移到回收站（先问一声）
//   F 全屏 · Esc 退出全屏 · T 影院 · M 静音 · S 收藏 · V 字幕（关→双语→中文→原文）
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:video_player/video_player.dart';

import '../brand.dart';
import '../api.dart';
import '../delete.dart';
import '../details.dart';
import '../feed.dart';
import '../picked.dart';
import '../share.dart';
import '../store.dart';
import '../subtitles.dart';
import '../tracks.dart';
import '../ui.dart';
import 'bench.dart';
import 'smoke.dart';
import 'state.dart';
import 'theme.dart';
import '../rename.dart';
import '../lang.dart';

class DeskFeedState extends State<FeedView> with WidgetsBindingObserver {
  final slots = <int, Slot>{};
  late int index = widget.initialIndex.clamp(0, widget.films.isEmpty ? 0 : widget.films.length - 1);
  int _firstId = -1;
  Timer? _nextTimer, _warmTimer;
  bool _appVisible = true;
  double speed = 1;
  bool locked = false;

  /// 边看边挑：详情面板在右边推出来，画面让到左边。和片库抽屉占同一个位置，开这个就先收起那个，关掉再放回来
  bool details = false, _drawerWas = false;
  /// 面板平时 380 宽；窗口窄就收窄一些（最窄 280），尽量给画面留 560
  static double _panelW(double w) => (w - 560).clamp(280.0, 380.0);
  void toggleDetails() {
    if (details) return closeDetails();
    if (current == null || current!.local) return;
    _drawerWas = deskDrawer.value;
    deskDrawer.value = false;
    setState(() => details = true);
  }

  void closeDetails({bool restore = true}) {
    if (!details) return;
    setState(() => details = false);
    if (restore && _drawerWas) deskDrawer.value = true;
  }

  void _onDrawer() {
    if (deskDrawer.value) closeDetails(restore: false);
  }

  Film? get current => index < widget.films.length ? widget.films[index] : null;
  Slot? get slot => current == null ? null : slots[current!.id];
  bool get _live => widget.active && _appVisible;

  @override
  void initState() {
    super.initState();
    _firstId = current?.id ?? -1;
    WidgetsBinding.instance.addObserver(this);
    widget.controller?.attach(jump: _jumpTo, jumpIndex: _jumpToIndex);
    Store.i.addListener(_onStore);
    addKeyHandler(_onKey);
    deskDrawer.addListener(_onDrawer);
    WidgetsBinding.instance.addPostFrameCallback((_) => _sync());
    unawaited(runBench(slot: () => slot, next: next, alive: () => mounted));
    if (swipeProbe) unawaited(autoSwipe(() => slot, next, () => mounted));
    if (smokeWatch) {
      _smokeTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        final s = slot;
        if (s != null && s.ready && s.ctl?.value.isPlaying == true) smokePlaying(s.film, s.position);
      });
    }
  }

  Timer? _smokeTimer;

  @override
  void didUpdateWidget(FeedView old) {
    super.didUpdateWidget(old);
    widget.controller?.attach(jump: _jumpTo, jumpIndex: _jumpToIndex);
    // 列表变了：按 id 保住当前这部（和安卓版同样的规则）
    final cur = old.films.length > index ? old.films[index].id : null;
    if (cur != null && (index >= widget.films.length || widget.films[index].id != cur)) {
      final ni = widget.films.indexWhere((f) => f.id == cur);
      index = ni >= 0 ? ni : index.clamp(0, widget.films.isEmpty ? 0 : widget.films.length - 1);
    }
    if (old.active != widget.active || !identical(old.films, widget.films)) _sync();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    Store.i.removeListener(_onStore);
    removeKeyHandler(_onKey);
    deskDrawer.removeListener(_onDrawer);
    if (details && _drawerWas) WidgetsBinding.instance.addPostFrameCallback((_) => deskDrawer.value = true);
    _nextTimer?.cancel();
    _warmTimer?.cancel();
    _smokeTimer?.cancel();
    for (final s in slots.values) {
      s.removeListener(_onSlot);
      s.dispose();
    }
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    // 桌面上窗口失焦（inactive）还在看，只有最小化 / 隐藏（hidden、paused）才算离开
    final vis = s != AppLifecycleState.hidden && s != AppLifecycleState.paused;
    if (vis == _appVisible) return;
    _appVisible = vis;
    _sync();
  }

  void _onStore() {
    for (final s in slots.values) {
      s.syncVolume();
    }
  }

  void _jumpTo(int id, {bool animate = false}) => _jumpToIndex(widget.films.indexWhere((f) => f.id == id));

  void _jumpToIndex(int i, {bool animate = false}) {
    if (i < 0 || i >= widget.films.length) return;
    leaveTyping(); // 从片库 / 搜索结果里点了一部片：接下来的按键是给播放器的
    if (i == index) {
      slot?.play();
      return;
    }
    _go(i);
  }

  void _go(int i) {
    if (i < 0 || i >= widget.films.length || i == index) return;
    setState(() => index = i);
    widget.onIndex?.call(i, widget.films[i]);
    if (i >= widget.films.length - 3) widget.onNeedMore?.call();
    _sync();
    if (swipeProbe) unawaited(probeSwipe(() => slot, () => mounted));
  }

  void lock() => setState(() => locked = true);
  void unlock() => setState(() => locked = false);
  void prev() => _go(index - 1);
  void next() => _go(index + 1);

  /// 保留上一部 + 当前 + 下一部，和手机版一样（见 feed.dart 的 _sync）：下一部停稳 0.6 秒建，上一部划走不拆，相邻两部的数据先取
  void _sync() {
    if (!mounted) return;
    final cur = current;
    final keep = <int>{if (cur != null) cur.id};
    final nx = index + 1 < widget.films.length ? widget.films[index + 1] : null;
    final pv = index > 0 ? widget.films[index - 1] : null;
    if (nx != null && slots.containsKey(nx.id)) keep.add(nx.id);
    if (pv != null && slots.containsKey(pv.id)) keep.add(pv.id);
    final gone = [for (final e in slots.entries) if (!keep.contains(e.key)) e.value];
    slots.removeWhere((k, _) => !keep.contains(k));
    if (cur != null && !slots.containsKey(cur.id)) {
      final first = cur.id == _firstId;
      slots[cur.id] = Slot(widget.api, cur, startPaused: first && widget.startPaused, startTime: first ? widget.startTime : null)
        ..addListener(_onSlot);
      _firstId = -1;
    }
    for (final s in gone) {
      s.removeListener(_onSlot);
      s.setActive(false);
    }
    if (gone.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        for (final s in gone) {
          s.dispose();
        }
      });
    }
    if (cur?.id != _shownId) {
      _shownId = cur?.id;
      if (cur != null) slots[cur.id]?.rewindIfEnded();
    }
    for (final e in slots.entries) {
      e.value.setActive(_live && e.key == cur?.id);
    }
    _nextTimer?.cancel();
    if (nx != null && !slots.containsKey(nx.id)) {
      _nextTimer = Timer(Duration(milliseconds: nx.localUri != null || nx.playPath != null ? FeedViewTiming.nextMs : FeedViewTiming.nextAskMs), () {
        if (!mounted || current?.id != cur?.id || slots.containsKey(nx.id)) return;
        slots[nx.id] = Slot(widget.api, nx)..addListener(_onSlot);
      });
    }
    _warmTimer?.cancel();
    _warmTimer = Timer(Duration(milliseconds: FeedViewTiming.warmMs), () {
      if (!mounted || current?.id != cur?.id) return;
      for (final f in [nx, pv]) {
        if (f == null) continue;
        slots.containsKey(f.id) ? slots[f.id]!.rewindIfEnded() : Slot.warm(widget.api, f);
      }
    });
    setState(() {});
  }

  /// 屏幕上是哪一部：换过来的要是以前放完过的，从头放（见 feed.dart 的 _back）
  int? _shownId;
  bool _endHandled = false;
  double _appliedSpeed = 1;
  void _onSlot() {
    final s = slot;
    if (s == null) return;
    // 倍速跨片保留：新的一部准备好就套上
    if (s.ready && s.ctl != null && s.ctl!.value.playbackSpeed != speed && _appliedSpeed != speed) {
      s.ctl!.setPlaybackSpeed(speed);
    }
    if (s.ended && !_endHandled) {
      _endHandled = true;
      if (widget.onEnded?.call(index) == true) return;
      if (widget.autoNext && index + 1 < widget.films.length) {
        next();
        return;
      }
      toast(L.endedDesktop);
    } else if (!s.ended) {
      _endHandled = false;
    }
  }

  void setSpeed(double v) {
    setState(() => speed = v);
    for (final s in slots.values) {
      s.ctl?.setPlaybackSpeed(v);
    }
    _appliedSpeed = v;
  }

  /* ── 键盘 ── */
  final flash = ValueNotifier<String?>(null);
  Timer? _flashTimer;
  void showFlash(String s) {
    flash.value = s;
    _flashTimer?.cancel();
    _flashTimer = Timer(const Duration(seconds: 1), () => flash.value = null);
  }

  void seekBy(double d, {bool repeat = false}) {
    final s = slot;
    if (s == null || !s.ready) return;
    showFlash('${d < 0 ? '«' : '»'} ${fmtSec(s.stepBy(d, repeat: repeat))}');
  }

  void volumeBy(double d) {
    final v = ((Store.i.muted ? 0.0 : Store.i.volume) + d).clamp(0.0, 1.0);
    Store.i.setVolume(v);
    showFlash(L.volumePct((v * 100).round()));
  }

  void togglePlay() {
    final s = slot;
    if (s == null || !s.ready) return;
    if (s.ended || s.ctl?.value.isPlaying != true) {
      s.play();
    } else {
      s.pause();
    }
  }

  void toggleFav() {
    final f = current;
    if (f == null || f.local) return;
    Store.i.toggleFav(f.id);
    toast(Store.i.isFav(f.id) ? L.favorited : L.unfavorited);
  }

  void cycleSubs() {
    const order = [SubMode.off, SubMode.both, SubMode.zh, SubMode.orig];
    final m = order[(order.indexOf(Store.i.subMode) + 1) % order.length];
    Store.i.setSubMode(m);
    showFlash(L.subtitlesIs(subModeName(m)));
  }

  bool get canDelete => widget.onGone != null && current != null && LocalVideos.canDelete(current!);
  bool _deleting = false;
  Future<void> delete() async {
    final s = slot;
    if (s == null || !canDelete || _deleting) return;
    _deleting = true;
    try {
      if (await LocalVideos.deletePlaying(context, s) && mounted) widget.onGone!(s.film);
    } finally {
      _deleting = false;
    }
  }

  bool get canRename => slot != null && current != null && LocalNames.can(current!);
  Future<void> rename() async {
    await LocalNames.rename(context, current!.localUri!, current!.title, slot: slot);
    if (mounted) setState(() {});
  }

  bool _onKey(KeyEvent e) {
    if (!widget.active || typing || ctrlOrCmd) return false;
    final k = e.logicalKey;
    final repeat = e is KeyRepeatEvent;
    if (k == LogicalKeyboardKey.escape) {
      if (details) {
        closeDetails();
        return true;
      }
      if (deskFull.value) {
        setFullscreen(false);
        return true;
      }
      return false;
    }
    if (locked) {
      // 锁定时只认解锁以外的按键都不处理（吞掉，免得误触）
      return k == LogicalKeyboardKey.space || k == LogicalKeyboardKey.arrowLeft || k == LogicalKeyboardKey.arrowRight;
    }
    if (k == LogicalKeyboardKey.space && !repeat) {
      togglePlay();
    } else if (k == LogicalKeyboardKey.arrowLeft) {
      seekBy(shift ? -15 : -5, repeat: repeat);
    } else if (k == LogicalKeyboardKey.arrowRight) {
      seekBy(shift ? 15 : 5, repeat: repeat);
    } else if (k == LogicalKeyboardKey.arrowUp) {
      volumeBy(shift ? 0.01 : 0.05);
    } else if (k == LogicalKeyboardKey.arrowDown) {
      volumeBy(shift ? -0.01 : -0.05);
    } else if (k == LogicalKeyboardKey.pageUp && !repeat) {
      prev();
    } else if (k == LogicalKeyboardKey.pageDown && !repeat) {
      next();
    } else if (k == LogicalKeyboardKey.keyF && !repeat) {
      setFullscreen(!deskFull.value);
    } else if (k == LogicalKeyboardKey.keyT && !repeat) {
      deskTheater.value = !deskTheater.value;
    } else if (k == LogicalKeyboardKey.keyM && !repeat) {
      Store.i.setMuted(!Store.i.muted);
      showFlash(Store.i.muted ? L.mute : L.volumePct((Store.i.volume * 100).round()));
    } else if (k == LogicalKeyboardKey.keyS && !repeat) {
      toggleFav();
    } else if (k == LogicalKeyboardKey.keyV && !repeat) {
      cycleSubs();
    } else if ((k == LogicalKeyboardKey.delete || Platform.isMacOS && k == LogicalKeyboardKey.backspace) && !repeat && canDelete) {
      delete();
    } else if (k == LogicalKeyboardKey.f2 && !repeat && canRename) {
      rename();
    } else {
      return false;
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final f = current;
    if (f == null) return const ColoredBox(color: Tok.video);
    final s = slots[f.id];
    // 点到画面上：焦点要是还留在某个输入框里（搜过片、筛过片库），就让出来——
    // 不然方向键、空格这些快捷键一直被当成「正在打字」，快进快退和调音量都没反应
    return Listener(
      onPointerDown: (_) => leaveTyping(),
      child: ColoredBox(
      color: Colors.black,
      child: LayoutBuilder(builder: (context, box) {
        // 画面让到左边，不被盖住；窗口实在太窄（画面剩不到 360）才盖在上面
        final panelW = _panelW(box.maxWidth), push = details && box.maxWidth - panelW >= 360;
        const ms = Duration(milliseconds: 220);
        return Stack(children: [
        AnimatedPositioned(duration: ms, curve: Curves.easeOutCubic, left: 0, top: 0, bottom: 0, right: push ? panelW : 0, child: Stack(fit: StackFit.expand, children: [
        if (s != null) _Stage(key: ValueKey('stage${f.id}'), feed: this, film: f, slot: s) else const Center(child: CircularProgressIndicator()),
        if (widget.header != null && !locked) widget.header!(context, index),
        ])),
        AnimatedPositioned(
          duration: ms, curve: Curves.easeOutCubic, top: 0, bottom: 0, width: panelW, right: details ? 0 : -panelW,
          child: details && !f.local ? DetailsPanel(api: widget.api, film: f, onPick: (x) => widget.onPick?.call(x), onClose: closeDetails) : const ColoredBox(color: Brand.wood),
        ),
        ]);
      }),
      ),
    );
  }
}

/// 一部片的舞台：画面 + 所有覆盖层（每部片一个，换片时整个重建）
class _Stage extends StatefulWidget {
  const _Stage({super.key, required this.feed, required this.film, required this.slot});
  final DeskFeedState feed;
  final Film film;
  final Slot slot;
  @override
  State<_Stage> createState() => _StageState();
}

class _StageState extends State<_Stage> {
  Subs? subs;
  bool shown = true;
  Timer? _hide;
  DeskFeedState get feed => widget.feed;
  Slot get s => widget.slot;

  @override
  void initState() {
    super.initState();
    if (!widget.film.local) subs = Subs(feed.widget.api, widget.film.id, s.ep, onToast: toast);
    if (!widget.film.local) Share.ask(feed.widget.api, () { if (mounted) setState(() {}); });
    _poke();
  }

  @override
  void dispose() {
    _hide?.cancel();
    subs?.dispose();
    super.dispose();
  }

  /// 鼠标动了：显示控件，2.8 秒后（还在播放的话）藏起来
  void _poke() {
    if (!shown) setState(() => shown = true);
    _hide?.cancel();
    _hide = Timer(const Duration(milliseconds: 2800), () {
      if (mounted && s.ctl?.value.isPlaying == true && !_overControls) setState(() => shown = false);
    });
  }

  bool _overControls = false;

  /* ── 滚轮 / 触控板：一次手势锁定一个方向；间隔 220ms 以上算新手势。d：往右 = 快进，往下 = 音量减 ── */
  DateTime _lastWheel = DateTime(0);
  Axis? _axis;
  double _acc = 0;

  void _wheel(Offset d) {
    if (feed.locked || ctrlOrCmd) return;
    final now = DateTime.now();
    if (now.difference(_lastWheel).inMilliseconds > 220) {
      _axis = null;
      _acc = 0;
    }
    _lastWheel = now;
    _axis ??= d.dx.abs() > d.dy.abs() ? Axis.horizontal : Axis.vertical;
    if (_axis == Axis.horizontal) {
      _acc += d.dx;
      while (_acc.abs() >= 80) {
        feed.seekBy(_acc > 0 ? 5 : -5);
        _acc -= _acc.sign * 80;
      }
    } else {
      feed.volumeBy(-d.dy * 0.0025);
    }
    _poke();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([s, Store.i, ?subs]),
      builder: (context, _) {
        // 每次重画都现取：播放器往往是这一页搭好以后才有的（分享的片子要先问地址），重开时还会换一个。在外面取一次就一直拿着空的那个——有声音、没画面
        final c = s.ctl;
        final playing = c?.value.isPlaying == true;
        final vis = (shown || !playing) && !feed.locked;
        return MouseRegion(
          cursor: vis || feed.locked ? MouseCursor.defer : SystemMouseCursors.none,
          onHover: (_) => _poke(),
          child: Listener(
            onPointerSignal: (e) {
              if (e is PointerScrollEvent) {
                GestureBinding.instance.pointerSignalResolver.register(e, (ev) => _wheel((ev as PointerScrollEvent).scrollDelta));
              }
            },
            // 触控板两指：手指往右 = 快进，往上 = 音量加——跟手指走，不跟系统的「自然滚动」开关走
            onPointerPanZoomUpdate: (e) => _wheel(fingerMove(e.panDelta) * 2),
            child: Stack(fit: StackFit.expand, children: [
              // 画面
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: feed.locked ? null : feed.togglePlay,
                child: Padding(
                  padding: EdgeInsets.all(deskFull.value ? 0 : 0),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(deskFull.value ? 0 : Brand.r3),
                    child: ColoredBox(
                      color: deskFull.value ? Colors.black : Tok.video,
                      child: Stack(fit: StackFit.expand, children: [
                        if (!s.ready) Cover(widget.film.cover, fit: BoxFit.contain, width: 960),
                        if (s.ready && c != null)
                          Center(child: AspectRatio(aspectRatio: c.value.aspectRatio > 0 ? c.value.aspectRatio : 16 / 9, child: VideoPlayer(c))),
                      ]),
                    ),
                  ),
                ),
              ),
              // 状态
              if (s.error != null)
                Center(child: _ErrorBox(msg: s.error!, onRetry: s.retry))
              else if (s.ready && s.netWait)
                const IgnorePointer(child: Center(child: NetWaitHint()))
              else if (!s.ready || s.waiting)
                const IgnorePointer(child: Center(child: CircularProgressIndicator(color: Colors.white70)))
              else if (!playing)
                IgnorePointer(child: Center(child: Icon(s.ended ? Icons.replay_rounded : Icons.play_arrow_rounded, size: 76, color: Colors.white70))),
              // 字幕
              if (s.subTracks.isNotEmpty && (s.preferEmb || !(subs?.ready == true && Store.i.subMode != SubMode.off)))
                _subLine(vis, EmbeddedSubLine(slot: s, big: true))
              else if (subs?.ready == true && c != null)
                _subLine(
                  vis,
                  Picked(
                    of: c,
                    pick: (VideoPlayerValue v) => subs!.at(v.position.inMilliseconds / 1000),
                    builder: (_, v) => SubtitleText(
                      cue: subs!.at(v.position.inMilliseconds / 1000),
                      mode: Store.i.subMode,
                      translated: subs!.translated,
                      big: true,
                    ),
                  ),
                ),
              // 提示（快进、音量）
              ValueListenableBuilder<String?>(
                valueListenable: feed.flash,
                builder: (_, t, _) => t == null
                    ? const SizedBox.shrink()
                    : IgnorePointer(
                        child: Align(
                          alignment: const Alignment(0, -0.55),
                          child: _bubble(t),
                        ),
                      ),
              ),
              // 右侧一列。上下各让出底部控制条那么高（还是居中）；窗口矮到放不下就整列缩小——伸到控制条底下的那几个会点不到
              _fade(
                vis,
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: _Controls.height),
                  child: Align(alignment: Alignment.centerRight, child: FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerRight, child: _rail(context))),
                ),
              ),
              // 左下：标题
              _fade(vis, Positioned(left: _infoLeft, right: _infoRight, bottom: _infoBottom, child: _info(context))),
              // 底部控制条
              _fade(
                vis,
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: _Controls(feed: feed, slot: s, subs: subs, onHover: (on) => _overControls = on),
                ),
              ),
              if (feed.locked)
                Positioned(
                  right: 16,
                  top: 0,
                  bottom: 0,
                  child: Center(
                    child: _roundBtn(Icons.lock_rounded, L.unlock, () {
                      feed.unlock();
                      _poke();
                    }),
                  ),
                ),
            ]),
          ),
        );
      },
    );
  }

  Widget _fade(bool on, Widget child) {
    // 淡出后仍能点（旧版是透明度 0 的控件照样可点进度条）；Positioned 要在最外层
    if (child is Positioned) {
      return Positioned(
        left: child.left,
        right: child.right,
        top: child.top,
        bottom: child.bottom,
        child: AnimatedOpacity(opacity: on ? 1 : 0, duration: const Duration(milliseconds: 280), child: IgnorePointer(ignoring: feed.locked, child: child.child)),
      );
    }
    return AnimatedOpacity(opacity: on ? 1 : 0, duration: const Duration(milliseconds: 280), child: IgnorePointer(ignoring: !on, child: child));
  }

  /// 字幕那一行。控件显示着的时候让到片名上面去（片名可能一行也可能两行，照实量）：原来固定抬高一点，片名一长就叠在一起
  Widget _subLine(bool vis, Widget child) => Positioned.fill(
        child: IgnorePointer(
          child: LayoutBuilder(builder: (context, box) {
            var bottom = 40.0;
            if (vis) {
              final scale = MediaQuery.textScalerOf(context);
              final title = TextPainter(
                text: TextSpan(text: widget.film.title, style: DefaultTextStyle.of(context).style.merge(Brand.film(Colors.white))),
                maxLines: 2, textDirection: TextDirection.ltr, textScaler: scale,
              )..layout(maxWidth: math.max(0, box.maxWidth - _infoLeft - _infoRight));
              bottom = _infoBottom + title.height + (widget.film.category.isEmpty ? 0 : 4 + scale.scale(13) * 1.5) + 8;
              title.dispose();
            }
            return Align(alignment: Alignment.bottomCenter, child: Padding(padding: EdgeInsets.fromLTRB(64, 0, 64, bottom), child: child));
          }),
        ),
      );

  /// 左下角片名那一块的位置
  static const _infoLeft = 20.0, _infoRight = 120.0, _infoBottom = 72.0;

  Widget _rail(BuildContext context) {
    final f = widget.film;
    final fav = Store.i.isFav(f.id);
    final n = feed.widget.films.length;
    return Padding(
      padding: const EdgeInsets.only(right: 14),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        _roundBtn(Icons.keyboard_arrow_up_rounded, L.prevTip, feed.index > 0 ? feed.prev : null),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Text('${(feed.index + 1).toString().padLeft(2, '0')} / ${n.toString().padLeft(2, '0')}',
              style: const TextStyle(color: Colors.white70, fontSize: 12, fontFeatures: [FontFeature.tabularFigures()])),
        ),
        _roundBtn(Icons.keyboard_arrow_down_rounded, L.nextTip, feed.index + 1 < n ? feed.next : null),
        const SizedBox(height: 18),
        // 和手机上一样的几个、一样的顺序
        if (!f.local) ...[
        _railItem(fav ? Icons.star_rounded : Icons.star_border_rounded, fav ? L.favorited : L.favorite, feed.toggleFav, color: fav ? Brand.kernel : null),
        _railItem(Icons.grid_view_rounded, L.related, feed.toggleDetails, color: feed.details ? Brand.kernel : null),
        if (Share.on(feed.widget.api)) _railItem(Icons.ios_share_rounded, L.share, () => showShareSheet(context, feed.widget.api, f, ep: s.ep, at: s.ctl?.value.position ?? Duration.zero)),
        ],
        _railItem(Icons.repeat_rounded, s.loopLabel, () => toast(s.cycleLoop()), color: s.loopA != null ? Brand.kernel : null),
        if (feed.canDelete) _railItem(Icons.delete_outline_rounded, L.delete, feed.delete),
        _railItem(Icons.more_horiz_rounded, L.more, () => showMoreMenu(context, s, subs, onLock: feed.lock, onRename: feed.canRename ? feed.rename : null)),
      ]),
    );
  }

  Widget _railItem(IconData icon, String label, VoidCallback onTap, {Color? color}) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(Brand.r3),
          child: SizedBox(
            width: 56,
            child: Column(children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.35), shape: BoxShape.circle),
                child: Icon(icon, color: color ?? Colors.white, size: 24),
              ),
              const SizedBox(height: 4),
              Text(label, style: const TextStyle(color: Colors.white, fontSize: 11, shadows: _shadow)),
            ]),
          ),
        ),
      );

  Widget _info(BuildContext context) {
    final f = widget.film;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      Text(f.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: Brand.film(Colors.white).copyWith(shadows: _shadow)),
      if (!f.local && f.category.isNotEmpty) ...[
        const SizedBox(height: 4),
        Text(f.category, style: const TextStyle(color: Colors.white70, fontSize: 13, shadows: _shadow)),
      ],
    ]);
  }
}

const _shadow = [Shadow(blurRadius: 6, color: Colors.black54)];

Widget _bubble(String t) => DecoratedBox(
      decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.6), borderRadius: BorderRadius.circular(Brand.r2)),
      child: Padding(padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8), child: Text(t, style: const TextStyle(color: Colors.white, fontSize: 15))),
    );

Widget _roundBtn(IconData icon, String tip, VoidCallback? onTap) => Tooltip(
      message: tip,
      child: Material(
        color: Colors.black.withValues(alpha: 0.35),
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: SizedBox(width: 40, height: 40, child: Icon(icon, color: onTap == null ? Colors.white30 : Colors.white)),
        ),
      ),
    );

class _ErrorBox extends StatelessWidget {
  const _ErrorBox({required this.msg, required this.onRetry});
  final String msg;
  final VoidCallback onRetry;
  @override
  Widget build(BuildContext context) => DecoratedBox(
        decoration: BoxDecoration(color: const Color(0xE6221A14), borderRadius: BorderRadius.circular(Brand.r2)),
        child: Container(
          constraints: const BoxConstraints(maxWidth: 360),
          padding: const EdgeInsets.fromLTRB(22, 16, 22, 8),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(L.videoUnavailable, style: TextStyle(color: Colors.white, fontSize: 15)),
            if (msg != L.videoUnavailable) Padding(padding: const EdgeInsets.only(top: 4), child: Text(msg, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white60, fontSize: 12))),
            TextButton(onPressed: onRetry, child: Text(L.retry)),
          ]),
        ),
      );
}

/* ───────────── 底部控制条 ───────────── */

class _Controls extends StatelessWidget {
  const _Controls({required this.feed, required this.slot, required this.subs, required this.onHover});
  final DeskFeedState feed;
  final Slot slot;
  final Subs? subs;
  /// 鼠标进了 / 出了控件那一块（停在上面时控件不自动藏）
  final ValueChanged<bool> onHover;

  /// 底色往上淡出去的那一截有多高；整条有多高（淡出 + 进度条 18 + 间隔 4 + 一排按钮 40 + 底边 8）
  static const fade = 28.0, height = fade + 18 + 4 + 40 + 8;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) => _build(context, box.maxWidth < 600, box.maxWidth < 480));

  /// narrow：播放区很窄时只留最常用的按钮，免得一行放不下；tiny：再窄，字幕和音轨也不放（右边「更多」里有）
  Widget _build(BuildContext context, bool narrow, bool tiny) {
    final c = slot.ctl;
    return Stack(children: [
      // 底色只是好看，不接鼠标：往上淡出去的那一截盖着别的东西，不能挡住点击
      const Positioned.fill(
        child: IgnorePointer(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(begin: Alignment.bottomCenter, end: Alignment.topCenter, colors: [Color(0xB3000000), Color(0x00000000)]),
            ),
          ),
        ),
      ),
      Padding(
        padding: const EdgeInsets.only(top: fade),
        // 控件这一块整块接鼠标（MouseRegion 默认就是）：点在按钮之间的空当上不会漏到下面的画面去（那是暂停 / 播放）
        child: MouseRegion(
          onEnter: (_) => onHover(true),
          onExit: (_) => onHover(false),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              _SeekBar(slot: slot),
              const SizedBox(height: 4),
              Row(children: [
                _btn(c?.value.isPlaying == true ? Icons.pause_rounded : Icons.play_arrow_rounded, c?.value.isPlaying == true ? L.pauseTip : L.playTip, feed.togglePlay, size: 28),
                _btn(Icons.skip_previous_rounded, L.prevTip, feed.index > 0 ? feed.prev : null),
                _btn(Icons.skip_next_rounded, L.nextTip, feed.index + 1 < feed.widget.films.length ? feed.next : null),
                const SizedBox(width: 8),
                Expanded(
                  child: c == null
                      ? const SizedBox.shrink()
                      : Picked(
                          of: c,
                          pick: (VideoPlayerValue v) => (v.position.inSeconds, slot.duration),
                          builder: (_, v) => Text('${fmtDur(v.position)} / ${fmtSec(slot.duration)}',
                              maxLines: 1, overflow: TextOverflow.fade, softWrap: false,
                              style: const TextStyle(color: Colors.white, fontSize: 13, fontFeatures: [FontFeature.tabularFigures()])),
                        ),
                ),
                if (slot.showTracks && !tiny) _btn(Icons.multitrack_audio_rounded, L.tracks, () => showTrackMenu(context, slot)),
                if (subs?.caps != null && !tiny)
                  _btn(Icons.subtitles_rounded, L.subtitlesTip, () => showSubtitleMenu(context, subs!),
                      color: Store.i.subMode != SubMode.off && subs?.ready == true ? Brand.kernel : null),
                if (!narrow) _SpeedMenu(feed: feed),
                _Volume(bar: tiny ? 44 : 84),
                if (!narrow) _btn(Icons.lock_outline_rounded, L.lockTip, feed.lock),
                if (!deskFull.value && !narrow)
                  ValueListenableBuilder<bool>(
                    valueListenable: deskTheater,
                    builder: (_, t, _) => _btn(t ? Icons.fit_screen_rounded : Icons.crop_7_5_rounded, t ? L.theaterExitTip : L.theaterTip, () => deskTheater.value = !t),
                  ),
                _btn(deskFull.value ? Icons.fullscreen_exit_rounded : Icons.fullscreen_rounded, deskFull.value ? L.fullExitTip : L.fullTip,
                    () => setFullscreen(!deskFull.value)),
              ]),
            ]),
          ),
        ),
      ),
    ]);
  }
}

Widget _btn(IconData icon, String tip, VoidCallback? onTap, {double size = 24, Color? color}) => Tooltip(
      message: tip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(Brand.r2),
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: Icon(icon, size: size, color: onTap == null ? Colors.white30 : (color ?? Colors.white)),
        ),
      ),
    );

class _SpeedMenu extends StatelessWidget {
  const _SpeedMenu({required this.feed});
  final DeskFeedState feed;
  @override
  Widget build(BuildContext context) => PopupMenuButton<double>(
        tooltip: L.speed,
        initialValue: feed.speed,
        onSelected: feed.setSpeed,
        position: PopupMenuPosition.over,
        itemBuilder: (_) => [
          for (final v in const [0.5, 0.75, 1.0, 1.25, 1.5, 2.0]) PopupMenuItem(value: v, height: 36, child: Text(v == 1 ? L.normal : '${v}x')),
        ],
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          child: Text(feed.speed == 1 ? L.speed : '${feed.speed}x', style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600)),
        ),
      );
}

/// 静音按钮；鼠标移上去时右边滑出音量条
class _Volume extends StatefulWidget {
  const _Volume({required this.bar});
  /// 音量条滑出来多宽
  final double bar;
  @override
  State<_Volume> createState() => _VolumeState();
}

class _VolumeState extends State<_Volume> {
  bool open = false;
  @override
  Widget build(BuildContext context) {
    final st = Store.i;
    final v = st.muted ? 0.0 : st.volume;
    return MouseRegion(
      onEnter: (_) => setState(() => open = true),
      onExit: (_) => setState(() => open = false),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        _btn(v == 0 ? Icons.volume_off_rounded : (v < 0.5 ? Icons.volume_down_rounded : Icons.volume_up_rounded), st.muted ? L.unmuteTip : L.muteTip,
            () => st.setMuted(!st.muted)),
        AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          width: open ? widget.bar : 0,
          child: open
              ? SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    trackHeight: 3,
                    thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
                    overlayShape: SliderComponentShape.noOverlay,
                    activeTrackColor: Colors.white,
                    inactiveTrackColor: Colors.white30,
                    thumbColor: Colors.white,
                  ),
                  child: Slider(value: v, onChanged: st.setVolume),
                )
              : null,
        ),
      ]),
    );
  }
}

/// 进度条：平时 2px，鼠标移上去 4px；显示已缓冲；悬停显示时间；点 / 拖都能跳
class _SeekBar extends StatefulWidget {
  const _SeekBar({required this.slot});
  final Slot slot;
  @override
  State<_SeekBar> createState() => _SeekBarState();
}

class _SeekBarState extends State<_SeekBar> {
  bool hover = false;
  double? hoverX, dragFrac;
  int _seq = 0;

  /// 跳到 f（0～1）。跳转发出去以后、新位置的画面出来之前，进度条一直停在目标处：
  /// 原来一松手就改回显示「当前位置」，而当前位置这时还是旧的，进度条会先弹回原处再跳过去，看着像卡了一下
  Future<void> _go(double f, double dur) async {
    final my = ++_seq;
    setState(() => dragFrac = f);
    await widget.slot.seekTo(f * dur);
    await Future.delayed(const Duration(milliseconds: 250)); // 内核报上来的位置还可能晚一拍
    if (mounted && my == _seq) setState(() => dragFrac = null);
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.slot.ctl;
    return LayoutBuilder(builder: (context, box) {
      final w = box.maxWidth;
      double frac(double x) => (x / w).clamp(0.0, 1.0);
      final dur = widget.slot.duration;
      return MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => hover = true),
        onExit: (_) => setState(() {
          hover = false;
          hoverX = null;
        }),
        onHover: (e) => setState(() => hoverX = e.localPosition.dx),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: (d) => _go(frac(d.localPosition.dx), dur),
          onHorizontalDragStart: (d) => setState(() {
            _seq++;
            dragFrac = frac(d.localPosition.dx);
          }),
          onHorizontalDragUpdate: (d) => setState(() => dragFrac = frac(d.localPosition.dx)),
          onHorizontalDragEnd: (_) {
            final f = dragFrac;
            if (f != null) _go(f, dur);
          },
          child: SizedBox(
            height: 18,
            child: c == null
                ? null
                : Picked(
                    of: c,
                    pick: (VideoPlayerValue v) {
                      int px(Duration d) => dur > 0 ? (d.inMilliseconds / 1000 / dur * w).round() : 0;
                      return (px(v.position), v.buffered.isEmpty ? 0 : px(v.buffered.last.end));
                    },
                    builder: (_, v) {
                      final played = dragFrac ?? (dur > 0 ? (v.position.inMilliseconds / 1000 / dur).clamp(0.0, 1.0) : 0.0);
                      var buf = 0.0;
                      for (final r in v.buffered) {
                        if (dur > 0) buf = (r.end.inMilliseconds / 1000 / dur).clamp(buf, 1.0);
                      }
                      final h = hover || dragFrac != null ? 4.0 : 2.0;
                      return Stack(clipBehavior: Clip.none, alignment: Alignment.centerLeft, children: [
                        Container(height: h, decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(2))),
                        Container(width: w * buf, height: h, decoration: BoxDecoration(color: Colors.white38, borderRadius: BorderRadius.circular(2))),
                        Container(width: w * played, height: h, decoration: BoxDecoration(color: Tok.seek, borderRadius: BorderRadius.circular(2))),
                        // A / B 点的记号
                        if (dur > 0)
                          for (final t in [widget.slot.loopA, widget.slot.loopB].whereType<double>())
                            Positioned(left: w * (t / dur).clamp(0.0, 1.0) - 1.5, child: Container(width: 3, height: 12, decoration: BoxDecoration(color: Brand.kernel, borderRadius: BorderRadius.circular(2)))),
                        if (hover || dragFrac != null)
                          Positioned(left: w * played - 6, child: Container(width: 12, height: 12, decoration: const BoxDecoration(color: Tok.seek, shape: BoxShape.circle))),
                        if ((hoverX != null || dragFrac != null) && dur > 0)
                          Positioned(
                            left: ((dragFrac != null ? dragFrac! * w : hoverX!) - 28).clamp(0.0, w - 56),
                            bottom: 14,
                            child: IgnorePointer(child: _bubbleSmall(fmtSec((dragFrac ?? frac(hoverX!)) * dur))),
                          ),
                      ]);
                    },
                  ),
          ),
        ),
      );
    });
  }
}

Widget _bubbleSmall(String t) => Container(
      width: 56,
      alignment: Alignment.center,
      padding: const EdgeInsets.symmetric(vertical: 3),
      decoration: BoxDecoration(color: Colors.black87, borderRadius: BorderRadius.circular(Brand.r1)),
      child: Text(t, style: const TextStyle(color: Colors.white, fontSize: 11)),
    );

/* ── 触控板两指滑动的方向 ──
   macOS 报上来的位移已经按「自然滚动」开关处理过：开着（默认）是手指往哪儿就是哪儿，关了两个方向都反过来。
   以前没管这个开关：关了的人手指往右滑成了快退。开关读系统设置（启动时读一次，读不到按默认的开着算）。 */
bool naturalScroll = true;

Future<void> loadScrollDirection() async {
  if (!Platform.isMacOS) return;
  try {
    final r = await Process.run('/usr/bin/defaults', ['read', '-g', 'com.apple.swipescrolldirection']);
    if (r.exitCode == 0) naturalScroll = (r.stdout as String).trim() != '0';
  } catch (_) {}
}

/// 系统报的两指位移 → 手指实际的位移（往右、往下为正）
Offset fingerMove(Offset panDelta) => naturalScroll ? panDelta : -panDelta;
