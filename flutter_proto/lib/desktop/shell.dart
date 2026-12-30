// 桌面版外壳（照旧版桌面端 src/components/DesktopChrome.tsx + App.tsx 的样子）：
// 标题栏（44px：字标、侧边栏开关、拖动区、深浅色、搜索；Windows/Linux 自带最小化/最大化/关闭，macOS 用系统红绿灯）
// + 侧边栏（236px 完整 / 72px 图标 / 隐藏）+ 主区域（右、下留 12px，圆角 13；叠加的页面在里面从右滑入）。
// 全局快捷键：/ 搜索 · 1/2/3 首页（没连服务器时是远端）/搜索/我的 · Esc 关掉最上面的页面 · Ctrl/Cmd+B 侧边栏
import '../local.dart';
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:screen_retriever/screen_retriever.dart';
import 'package:window_manager/window_manager.dart';

import '../brand.dart';
import '../logo.dart';
import '../api.dart';
import '../cover.dart';
import '../crash.dart';
import '../feed.dart';
import '../home.dart';
import '../profile.dart';
import '../search.dart';
import '../store.dart';
import '../gallery.dart';
import '../tone.dart';
import '../ui.dart';
import 'crashlog.dart';
import 'mpv_backend.dart';
import 'state.dart';
import 'theme.dart';
import 'update.dart';
import '../lang.dart';

String get osName => Platform.isMacOS ? 'macOS' : (Platform.isWindows ? 'Windows' : 'Linux');

/// 两种外壳（连着服务器的 DeskShell、没连的 DeskOutside）共用的骨架：标题栏 + 侧边栏 + 主区域里的子导航，和全局快捷键。
/// 设置、画廊、播放页都开在子导航里——直接压在最外层的话会盖住标题栏，返回键和标题正好落在 Mac 的红绿灯底下，窗口也拖不动
mixin _DeskFrame<T extends StatefulWidget> on State<T>, WindowListener {
  final pages = GlobalKey<NavigatorState>();
  String version = '';

  /// 眼下选中的标签（0 首页 / 远端 · 1 搜索 · 2 我的 · 3 本机），[tabs] 在它变了的时候通知
  int get tab;
  Listenable get tabs;
  void select(int t);
  /// 连着服务器没有：侧边栏第一项是「首页」还是「远端」，底下有没有账号
  bool get online;
  /// 数字键、斜杠眼下能不能换标签
  bool get hotTabs => true;
  Widget settings();
  /// 子导航的第一页：几个标签
  Widget home();

  @override
  void initState() {
    super.initState();
    pageNavKey = pages;
    deskGoTab = goTab;
    windowManager.addListener(this);
    addKeyHandler(_onKey);
    DeskUpdater.currentVersion().then((v) => mounted ? setState(() => version = v) : null, onError: (_) {});
  }

  @override
  void dispose() {
    windowManager.removeListener(this);
    removeKeyHandler(_onKey);
    // 进出服务器时新外壳先建好、旧的后拆：已经换成新的了就别清
    if (pageNavKey == pages) pageNavKey = null;
    if (deskGoTab == goTab) deskGoTab = null;
    super.dispose();
  }

  // 用系统的方式（macOS 绿灯、Esc 等）退出了全屏：界面跟上
  @override
  void onWindowLeaveFullScreen() => deskFull.value = false;
  @override
  void onWindowEnterFullScreen() => deskFull.value = true;

  void goTab(int t) {
    pages.currentState?.popUntil((r) => r.isFirst);
    leaveTyping(); // 搜索框的焦点不带到别的标签页去
    select(t);
  }

  void openSettings() {
    pages.currentState?.popUntil((r) => r.isFirst);
    pushPage(settings());
  }

  bool _onKey(KeyEvent e) {
    final k = e.logicalKey;
    if (ctrlOrCmd && k == LogicalKeyboardKey.keyB) {
      toggleRailHidden();
      return true;
    }
    final dialog = navKey.currentState?.canPop() == true; // 上面开着弹窗：Esc 是关弹窗，别的键也不归这里
    if (k == LogicalKeyboardKey.escape) {
      if (typing) {
        leaveTyping();
        return true;
      }
      if (deskFull.value) {
        setFullscreen(false);
        return true;
      }
      final nav = pages.currentState;
      if (nav == null || !nav.canPop() || dialog) return false;
      nav.maybePop();
      return true;
    }
    if (typing || ctrlOrCmd || dialog || !hotTabs) return false;
    if (k == LogicalKeyboardKey.slash) {
      goTab(1);
      return true;
    }
    for (final (key, t) in [(LogicalKeyboardKey.digit1, 0), (LogicalKeyboardKey.digit2, 1), (LogicalKeyboardKey.digit3, 2)]) {
      if (k == key) {
        goTab(t);
        return true;
      }
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final t = Tok.of(context);
    return Scaffold(
      backgroundColor: t.canvas,
      body: AnimatedBuilder(
        animation: Listenable.merge([deskFull, deskRail, deskTheater, tabs]),
        builder: (context, _) {
          final full = deskFull.value;
          final rail = full ? Rail.hidden : (deskTheater.value && deskRail.value == Rail.full ? Rail.compact : deskRail.value);
          return Column(children: [
            if (!full) DeskTitleBar(onSearch: () => goTab(1)),
            Expanded(
              child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                if (rail != Rail.hidden)
                  _Sidebar(
                    compact: rail == Rail.compact,
                    online: online,
                    tab: tab,
                    version: version,
                    onTab: goTab,
                    onSettings: openSettings,
                  ),
                Expanded(
                  child: Padding(
                    padding: full ? EdgeInsets.zero : EdgeInsets.fromLTRB(rail == Rail.hidden ? 12 : 0, 0, 12, 12),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(full ? 0 : Brand.r3),
                      child: ColoredBox(
                        color: t.bg,
                        child: Navigator(key: pages, onGenerateRoute: (_) => PageRouteBuilder(pageBuilder: (_, _, _) => home())),
                      ),
                    ),
                  ),
                ),
              ]),
            ),
          ]);
        },
      ),
    );
  }
}

class DeskShell extends StatefulWidget {
  const DeskShell({super.key, required this.api});
  final Api api;
  @override
  State<DeskShell> createState() => _DeskShellState();
}

class _DeskShellState extends State<DeskShell> with WindowListener, _DeskFrame<DeskShell> {
  final tabN = ValueNotifier<int>(0);
  final controller = HomeController();
  final searchFocus = FocusNode();

  @override
  int get tab => tabN.value;
  @override
  Listenable get tabs => tabN;
  @override
  bool get online => true;

  @override
  void initState() {
    super.initState();
    playInHome = (f) {
      pages.currentState?.popUntil((r) => r.isFirst);
      tabN.value = 0;
      controller.playNow(f);
    };
    widget.api.me().then((u) {
      Store.i.name = '${u['nickname'] ?? u['username'] ?? Store.i.name}';
      Store.i.isAdmin = u['is_admin'] == true;
      Store.i.changed();
    }, onError: (_) {});
    Timer(const Duration(seconds: 4), CrashReport.sendOnce);
    Timer(const Duration(seconds: 8), () {
      final ctx = navKey.currentContext;
      if (ctx != null && mounted) DeskUpdater.check(ctx);
    });
  }

  @override
  void dispose() {
    searchFocus.dispose();
    playInHome = null;
    super.dispose();
  }

  @override
  void select(int t) {
    tabN.value = t;
    if (t == 1) WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? searchFocus.requestFocus() : null);
  }

  @override
  Widget settings() => SettingsPage(api: widget.api, onSignOut: _signOut);

  @override
  Widget home() => AnimatedBuilder(
        animation: Listenable.merge([tabN, pageDepth]),
        builder: (_, _) => CoverStage(here: tab == 3, child: IndexedStack(index: tab, children: [
          HomePage(api: widget.api, active: tab == 0 && pageDepth.value == 0, bottomInset: 0, onSearch: () => goTab(1), controller: controller),
          SearchPage(api: widget.api, focus: searchFocus),
          ProfilePage(api: widget.api, onSignOut: _signOut),
          const LocalHome(embedded: true),
        ])),
      );

  Future<void> _signOut() async {
    pages.currentState?.popUntil((r) => r.isFirst);
    await widget.api.logout();
    Store.i.signOut();
  }
}

/// 没进服务器时停在哪个标签、是不是正在输连接码：手机上归底部标签栏管，电脑上归侧边栏管
class OutsideNav extends ChangeNotifier {
  // 刚从一台服务器退出来（切换 / 断开）：停在「远端」让人接着选
  int tab = Store.i.wantRemote ? 0 : 3;
  /// 自己点「添加服务器」进的输码页；点了邀请链接、连接码失效被退回来的那两种看 Store
  bool connect = false;

  bool get login => connect || Store.i.pendingInvite != null || Store.i.gateNotice != null;

  void go(int t) {
    tab = t;
    notifyListeners();
  }

  void openLogin() {
    connect = true;
    notifyListeners();
  }

  void closeLogin() {
    connect = false;
    Store.i.gateNotice = null;
    notifyListeners();
  }
}

/// 没连服务器时的外壳，[page] 是里面那几页（main.dart 的 Landing）
class DeskOutside extends StatefulWidget {
  const DeskOutside({super.key, required this.page});
  final Widget Function(OutsideNav nav) page;
  @override
  State<DeskOutside> createState() => _DeskOutsideState();
}

class _DeskOutsideState extends State<DeskOutside> with WindowListener, _DeskFrame<DeskOutside> {
  final nav = OutsideNav();

  /// 输码也是「远端」的事
  @override
  int get tab => nav.login ? 0 : nav.tab;
  @override
  late final Listenable tabs = Listenable.merge([nav, Store.i]);
  @override
  bool get online => false;
  // 输码页上焦点不在框里时敲的数字多半是连接码，别把人带走
  @override
  bool get hotTabs => !nav.login;

  @override
  void dispose() {
    super.dispose();
    nav.dispose();
  }

  @override
  void select(int t) {
    if (nav.login) nav.closeLogin();
    nav.go(t);
  }

  @override
  Widget settings() => const SettingsPage();
  @override
  Widget home() => widget.page(nav);
}

/* ───────────── 标题栏 ───────────── */

class DeskTitleBar extends StatelessWidget {
  const DeskTitleBar({super.key, required this.onSearch});
  final VoidCallback onSearch;
  @override
  Widget build(BuildContext context) {
    final t = Tok.of(context);
    final mac = Platform.isMacOS;
    return SizedBox(
      height: 44,
      child: Row(children: [
        SizedBox(width: mac ? 84 : 14),
        // 标志 + 字标
        _drag(Row(mainAxisSize: MainAxisSize.min, children: [
          HazelMark(size: 24, play: t.bg),
          const SizedBox(width: 4),
          Text('Hazel', style: Brand.title(20, t.on)),
        ])),
        const SizedBox(width: 10),
        _barBtn(context, Icons.view_sidebar_outlined, L.sidebarTip, cycleRail),
        Expanded(child: _drag(const SizedBox.expand())),
        IconButtonTheme(
          data: IconButtonThemeData(style: IconButton.styleFrom(foregroundColor: t.mut, padding: const EdgeInsets.all(7), minimumSize: const Size(32, 32), tapTargetSize: MaterialTapTargetSize.shrinkWrap)),
          child: const Row(mainAxisSize: MainAxisSize.min, children: [GalleryButton(size: 18), ToneButton(size: 18)]),
        ),
        _barBtn(context, Icons.search_rounded, L.searchTip, onSearch),
        if (!mac) ...[
          const SizedBox(width: 6),
          _winBtn(context, Icons.remove_rounded, () => windowManager.minimize()),
          _winBtn(context, Icons.crop_square_rounded, () async {
            if (await windowManager.isMaximized()) {
              windowManager.unmaximize();
            } else {
              windowManager.maximize();
            }
          }, size: 15),
          _winBtn(context, Icons.close_rounded, () => windowManager.close(), close: true),
        ] else
          const SizedBox(width: 10),
      ]),
    );
  }

  /// 拖动窗口；双击最大化 / 还原
  Widget _drag(Widget child) => GestureDetector(
        behavior: HitTestBehavior.translucent,
        onPanStart: (_) => windowManager.startDragging(),
        onDoubleTap: () async {
          if (await windowManager.isMaximized()) {
            windowManager.unmaximize();
          } else {
            windowManager.maximize();
          }
        },
        child: child,
      );

  Widget _barBtn(BuildContext context, IconData icon, String tip, VoidCallback onTap) => Tooltip(
        message: tip,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(Brand.r2),
          child: Padding(padding: const EdgeInsets.all(7), child: Icon(icon, size: 18, color: Tok.of(context).mut)),
        ),
      );

  Widget _winBtn(BuildContext context, IconData icon, VoidCallback onTap, {double size = 18, bool close = false}) => _HoverBox(
        hoverColor: close ? const Color(0xFFC42B1C) : Tok.of(context).s3,
        onTap: onTap,
        builder: (h) => SizedBox(width: 46, height: 44, child: Icon(icon, size: size, color: h && close ? Colors.white : Tok.of(context).mut)),
      );
}

class _HoverBox extends StatefulWidget {
  const _HoverBox({required this.hoverColor, required this.onTap, required this.builder});
  final Color hoverColor;
  final VoidCallback onTap;
  final Widget Function(bool hover) builder;
  @override
  State<_HoverBox> createState() => _HoverBoxState();
}

class _HoverBoxState extends State<_HoverBox> {
  bool h = false;
  @override
  Widget build(BuildContext context) => MouseRegion(
        onEnter: (_) => setState(() => h = true),
        onExit: (_) => setState(() => h = false),
        child: GestureDetector(onTap: widget.onTap, child: ColoredBox(color: h ? widget.hoverColor : Colors.transparent, child: widget.builder(h))),
      );
}

/* ───────────── 侧边栏 ───────────── */

class _Sidebar extends StatelessWidget {
  const _Sidebar({required this.compact, required this.online, required this.tab, required this.version, required this.onTab, required this.onSettings});
  final bool compact, online;
  final int tab;
  final String version;
  final void Function(int) onTab;
  final VoidCallback onSettings;

  @override
  Widget build(BuildContext context) {
    final t = Tok.of(context);
    return SizedBox(
      width: compact ? 72 : 236,
      child: Padding(
        padding: EdgeInsets.fromLTRB(compact ? 10 : 12, 4, compact ? 10 : 12, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          // 搜索入口
          InkWell(
            onTap: () => onTab(1),
            borderRadius: BorderRadius.circular(Brand.r2),
            child: Container(
              height: 38,
              padding: EdgeInsets.symmetric(horizontal: compact ? 0 : 12),
              decoration: BoxDecoration(color: t.s2, borderRadius: BorderRadius.circular(Brand.r2), border: Border.all(color: t.line)),
              child: compact
                  ? Icon(Icons.search_rounded, size: 18, color: t.dim)
                  : Row(children: [
                      Icon(Icons.search_rounded, size: 18, color: t.dim),
                      const SizedBox(width: 8),
                      Expanded(child: Text(L.searchPrompt, style: TextStyle(color: t.dim, fontSize: 13))),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                        decoration: BoxDecoration(border: Border.all(color: t.s4), borderRadius: BorderRadius.circular(Brand.r1)),
                        child: Text('/', style: TextStyle(color: t.dim, fontSize: 11)),
                      ),
                    ]),
            ),
          ),
          const SizedBox(height: 12),
          // 几项的位置进没进服务器都一样
          online
              ? _item(context, Icons.home_outlined, Icons.home_rounded, L.home, tab == 0, () => onTab(0))
              : _item(context, Icons.cloud_outlined, Icons.cloud_rounded, L.tabServers, tab == 0, () => onTab(0)),
          _item(context, Icons.computer_outlined, Icons.computer_rounded, L.tabLocal, tab == 3, () => onTab(3)),
          _item(context, Icons.person_outline_rounded, Icons.person_rounded, L.tabMe, tab == 2, () => onTab(2)),
          _item(context, Icons.settings_outlined, Icons.settings_rounded, L.settings, false, onSettings),
          const Spacer(),
          if (online) ...[
            // 回到服务器列表（连接留着）：换一台、添加、改名都在那
            ListenableBuilder(listenable: Store.i, builder: (_, _) => _item(context, Icons.swap_horiz_rounded, Icons.swap_horiz_rounded, L.switchServer, false, Store.i.leave)),
            ListenableBuilder(listenable: Store.i, builder: (_, _) => _account(context)),
          ],
          if (!compact)
            Padding(
              padding: const EdgeInsets.only(top: 8, left: 6),
              child: Text('${L.brandName} · $osName ${version.isEmpty ? '' : version}', style: TextStyle(color: t.dim, fontSize: 11)),
            ),
        ]),
      ),
    );
  }

  Widget _item(BuildContext context, IconData icon, IconData on, String label, bool sel, VoidCallback tap) {
    final t = Tok.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Material(
        color: sel ? t.s2 : Colors.transparent,
        borderRadius: BorderRadius.circular(Brand.r2),
        child: InkWell(
          onTap: tap,
          borderRadius: BorderRadius.circular(Brand.r2),
          hoverColor: t.s2,
          child: SizedBox(
            height: 40,
            child: Row(children: [
              Container(width: 3, height: 16, decoration: BoxDecoration(color: sel ? t.primary : Colors.transparent, borderRadius: BorderRadius.circular(2))),
              SizedBox(width: compact ? 0 : 9),
              Expanded(
                child: compact
                    ? Tooltip(message: label, child: Icon(sel ? on : icon, size: 20, color: sel ? t.on : t.mut))
                    : Row(children: [
                        Icon(sel ? on : icon, size: 20, color: sel ? t.on : t.mut),
                        const SizedBox(width: 12),
                        Expanded(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: sel ? t.on : t.mut, fontSize: 14, fontWeight: sel ? FontWeight.w600 : FontWeight.normal))),
                      ]),
              ),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _account(BuildContext context) {
    final t = Tok.of(context);
    final st = Store.i;
    final name = st.name.isEmpty ? L.connected : st.name;
    final avatar = CircleAvatar(
      radius: 15,
      backgroundColor: t.primary.withValues(alpha: 0.25),
      child: Text(name.characters.first, style: TextStyle(color: t.on, fontSize: 13)),
    );
    return InkWell(
      onTap: () => onTab(2),
      borderRadius: BorderRadius.circular(Brand.r2),
      child: Padding(
        padding: const EdgeInsets.all(6),
        child: compact
            ? Center(child: avatar)
            : Row(children: [
                avatar,
                const SizedBox(width: 10),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: t.on, fontSize: 13)),
                    Text('${st.labelOf(st.server)}${st.isAdmin ? ' · ${L.admin}' : ''}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: t.dim, fontSize: 11)),
                  ]),
                ),
              ]),
      ),
    );
  }
}

/// 启动时：窗口 1200×780（最小 900×620），隐藏系统标题栏（macOS 保留红绿灯），视频后端换成 mpv
Future<void> deskInit() async {
  installDeskCrashLog();
  MediaKitVideoPlayer.registerWith();
  await windowManager.ensureInitialized();
  await loadRail();
  // 默认 1200×780；屏幕（去掉任务栏 / Dock）放不下时缩到能放下，免得标题栏跑到屏幕外面
  var size = const Size(1200, 780), min = const Size(900, 620);
  try {
    final d = await screenRetriever.getPrimaryDisplay();
    final v = d.visibleSize ?? d.size;
    size = Size(math.min(size.width, v.width * 0.94), math.min(size.height, v.height * 0.94));
    min = Size(math.min(min.width, size.width), math.min(min.height, size.height));
  } catch (_) {}
  final opts = WindowOptions(
    size: size,
    minimumSize: min,
    center: true,
    title: appName,
    backgroundColor: Brand.night,
    titleBarStyle: TitleBarStyle.hidden,
    windowButtonVisibility: true,
  );
  // 不能 await：Linux 上窗口要等第一帧才显示，而第一帧要等 runApp
  unawaited(windowManager.waitUntilReadyToShow(opts, () async {
    await windowManager.show();
    await windowManager.focus();
  }));
}
