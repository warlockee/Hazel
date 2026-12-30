// 榛子 Hazel（Flutter）：安卓 / iPhone / Windows / macOS 一套代码。
// 外壳：输码登录 → 三个标签（首页信息流 / 搜索 / 我的）；返回键链；启动后的崩溃上报和更新检查。
// 各部分：api.dart 接口 · store.dart 本地状态与旧版迁移 · feed.dart 信息流与播放器 · home.dart 首页 ·
// library.dart 片库与队列 · search.dart 搜索 · profile.dart 我的 / 设置 / 设备管理 · subtitles.dart 字幕 ·
// update.dart 应用内更新 · crash.dart 崩溃上报 · native.dart 原生通道
import 'tunnel.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'brand.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'api.dart';
import 'crash.dart';
import 'desktop/mpv_backend.dart';
import 'desktop/player.dart' show loadScrollDirection;
import 'desktop/shell.dart';
import 'desktop/smoke.dart';
import 'desktop/theme.dart';
import 'feed.dart';
import 'diag.dart';
import 'licenses.dart';
import 'home.dart';
import 'invite.dart';
import 'links.dart';
import 'logo.dart';
import 'native.dart';
import 'openfile.dart';
import 'netproxy.dart';
import 'local.dart';
import 'profile.dart';
import 'search.dart';
import 'scene.dart';
import 'servers.dart';
import 'sharelink.dart';
import 'store.dart';
import 'gallery.dart';
import 'tone.dart';
import 'cover.dart';
import 'ui.dart';
import 'update.dart';
import 'l10n/app_localizations.dart';
import 'lang.dart';

Future<void> main() async {
  registerNativeLicenses();
  unawaited(loadScrollDirection());
  WidgetsFlutterBinding.ensureInitialized();
  if (isDesktop) {
    await deskInit();
  } else {
    // 手机也用 mpv（和桌面同一个后端）：MKV / HEVC / AV1 / DTS / 内嵌字幕都在本机解码
    MediaKitVideoPlayer.registerWith();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  }
  await Tunnel.init();
  Diag.init();
  await Store.i.load();
  await smokeLogin();
  // 播放器和服务端之间的本机代理：连接常热、提前取片头（见 netproxy.dart）。起不来就算了，播放照旧直连
  MediaProxy.i.base = () => Store.i.api?.keyed;
  MediaProxy.i.foreground = () => WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
  unawaited(MediaProxy.i.start().then((_) { final s = Store.i.api?.base; if (s != null) MediaProxy.i.warm(s); }, onError: (_) {}));
  Api.onAuthLost = () => Store.i.signOut(notice: L.errCodeExpired);
  if (!isDesktop) Native.orientation('portrait');
  final view = WidgetsBinding.instance.platformDispatcher.implicitView;
  if (view != null) await OpeningArt.ready(view.physicalSize);
  runApp(const App());
  Links.init();
  smokeOpen();
}

class App extends StatefulWidget {
  const App({super.key});
  @override
  State<App> createState() => _AppState();
}

class _AppState extends State<App> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.hidden || s == AppLifecycleState.detached) Store.i.leaveNow();
  }

  // 系统语言变了（设置里选的是「跟随系统」时才有影响）
  @override
  void didChangeLocales(List<Locale>? locales) => applyLang(Store.i.lang);

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Store.i,
    builder: (_, _) => MaterialApp(
      title: appName,
      navigatorKey: navKey,
      debugShowCheckedModeBanner: false,
      locale: appLocale,
      // 界面组件用的是 flutter/material，它自己的文案（返回、关闭…）要配 flutter_localizations 里的这几个；
      // 生成的 AppLocalizations.localizationsDelegates 配的是 material_ui 包的，对不上
      localizationsDelegates: const [AppLocalizations.delegate, GlobalMaterialLocalizations.delegate, GlobalCupertinoLocalizations.delegate, GlobalWidgetsLocalizations.delegate],
      supportedLocales: AppLocalizations.supportedLocales,
      theme: isDesktop ? buildDeskTheme(Store.i.dark) : buildTheme(Store.i.dark),
      themeAnimationDuration: Duration.zero, // 换昼夜的过渡自己做（tone.dart）
      home: const Gate(),
      // 安卓画中画：小窗里只留画面，盖住其余界面（iPhone / iPad 的小窗是系统单独画的，应用里不用盖——盖了回来时会闪一下）
      builder: (_, child) => ValueListenableBuilder<bool>(
        valueListenable: Native.pipOn,
        builder: (_, on, _) => Stack(children: [if (child != null) IdleArt(child: ToneStage(child: child)), if (on && Native.android) const Positioned.fill(child: PipVideo())]),
      ),
    ),
  );
}

/// 有会话就进主界面，没有就输码
class Gate extends StatelessWidget {
  const Gate({super.key});
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Store.i,
    builder: (_, _) {
      final api = Store.i.api;
      if (isDesktop) {
        return api == null
            ? DeskOutside(page: (nav) => Landing(nav: nav))
            : DeskShell(key: ValueKey(api.token), api: api);
      }
      return api == null ? const Landing() : Shell(key: ValueKey(api.token), api: api);
    },
  );
}

/* ───────────── 没进任何服务器时：「本机」和「远端」两页，远端那页选一台服务器进去（或者添加一台） ───────────── */

class Landing extends StatefulWidget {
  const Landing({super.key, this.nav});
  /// 电脑上由外壳的侧边栏换标签，底下没有标签栏；手机上不给，自己管
  final OutsideNav? nav;
  @override
  State<Landing> createState() => _LandingState();
}

class _LandingState extends State<Landing> {
  late final nav = widget.nav ?? OutsideNav();
  /// 输码页要连哪台：连过的那台（连接码失效了，重新输）；空 = 新添一台，地址由邀请链接带进来或者用户自己填。
  /// 以前新添时带出的是上一回连的那台：想换一台的人看到的还是老地址，只输连接码就连错了地方
  String? connectTo = '';
  final _exit = _BackToExit();

  @override
  void initState() {
    super.initState();
    nav; // 先记下停在哪一页，再清
    _hold();
    Store.i.wantRemote = false;
    Store.i.addListener(_changed);
    nav.addListener(_changed);
  }

  @override
  void dispose() {
    Store.i.removeListener(_changed);
    nav.removeListener(_changed);
    if (widget.nav == null) nav.dispose();
    super.dispose();
  }

  void _changed() {
    if (!mounted) return;
    _hold();
    setState(() {});
  }

  /// 邀请被输码页取走之后 pendingInvite 就空了。电脑上标题栏、侧边栏还都点得到，换个深浅色也会重画到这里：
  /// 记住人还在输码，别把那一页（和上面报的错）弄没了
  void _hold() {
    if (widget.nav == null || Store.i.pendingInvite == null) return;
    connectTo = null;
    nav.connect = true;
  }

  @override
  Widget build(BuildContext context) {
    // 点了邀请链接、或者连接码失效被退回来：直接到输码页
    if (nav.login) return LoginPage(server: nav.connect ? connectTo : null, onBack: nav.closeLogin);
    final tab = nav.tab, desk = widget.nav != null, barH = desk ? 0.0 : 60.0;
    // 返回键和进了服务器之后一样：先回「本机」，在本机再按一次才退出
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (did, _) async {
        if (did) return;
        // 本机视频页正在挑要删的：这一下是退出挑选
        await Future<void>.delayed(Duration.zero);
        if (backJustConsumed || !mounted || OpeningArt.back()) return;
        if (tab != 3) {
          nav.go(3);
        } else {
          _exit.press();
        }
      },
      child: Scaffold(
      body: CoverStage(
        here: tab == 3,
        bar: desk ? null : _TabBar(tab: tab, onTab: nav.go, height: barH, overVideo: false),
        // 页面序号和进了服务器之后一样（0 远端 · 1 搜索 · 2 我的 · 3 本机），底部四个标签的位置不变
        child: IndexedStack(index: tab, children: [
          ServerChooser(
            bottomInset: barH,
            onAdd: ([server]) {
              connectTo = server ?? '';
              nav.openLogin();
            },
          ),
          _Outside(art: Art.cafe, title: L.search, text: L.outsideSearch, onRemote: () => nav.go(0)),
          _Outside(art: Art.blossom, title: L.tabMe, text: L.outsideMe, onRemote: () => nav.go(0)),
          LocalHome(embedded: true, bottomInset: barH),
        ]),
      ),
      ),
    );
  }
}

/// 在首页按返回：第一次提示，3.5 秒内再按一次才退出
class _BackToExit {
  DateTime? _at;
  void press() {
    final now = DateTime.now();
    if (_at != null && now.difference(_at!) < const Duration(milliseconds: 3500)) {
      SystemNavigator.pop();
    } else {
      _at = now;
      toast(L.backAgain);
    }
  }
}

/// 没进服务器时的「搜索」「我的」：说明要先选服务器，给一个过去的按钮
class _Outside extends StatelessWidget {
  const _Outside({required this.art, required this.title, required this.text, required this.onRemote});
  final Art art;
  final String title, text;
  final VoidCallback onRemote;

  @override
  Widget build(BuildContext context) {
    return ScenePage(
      art: art, title: title, bottom: 120,
      actions: [IconButton(onPressed: () => SettingsPage.open(), icon: const Icon(Icons.settings_outlined), tooltip: L.settings)],
      children: [QuietScene(art: false, title: L.pickServerFirst, body: text, action: FilledButton(onPressed: onRemote, child: Text(L.goToServers)))],
    );
  }
}

/* ───────────── 输入连接码 ───────────── */

class LoginPage extends StatefulWidget {
  const LoginPage({super.key, this.server, this.onBack});
  /// 要连哪台；没给 = 上一回连的那台（连接码失效被退回来、点了只带连接码的邀请链接）
  final String? server;
  /// 回到本机视频
  final VoidCallback? onBack;
  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final ctl = TextEditingController();
  String? err;
  bool busy = false;
  /// 要连的服务器：外面指定的，否则是上次连的；邀请链接里带了就换成链接里的。新添一台、或者从没连过时是空的，要用户填
  late String server = widget.server ?? Store.i.server;

  @override
  void initState() {
    super.initState();
    err = Store.i.gateNotice;
    Store.i.addListener(_takeInvite);
    WidgetsBinding.instance.addPostFrameCallback((_) => _takeInvite());
  }

  @override
  void dispose() {
    Store.i.removeListener(_takeInvite);
    ctl.dispose();
    super.dispose();
  }

  /// 从外面（点了邀请链接）送进来的邀请：填好直接连
  void _takeInvite() {
    final inv = Store.i.pendingInvite;
    if (inv == null || !mounted) return;
    Store.i.pendingInvite = null;
    _apply(inv);
    submit();
  }

  /// 最近一次填进来的邀请：里面可能带着服务器指纹和地址提示，登录时交给网络核心
  Invite? _inv;

  void _apply(Invite inv) {
    _inv = inv;
    setState(() {
      if (inv.server != null) server = inv.server!;
      ctl.text = inv.formatted;
      err = null;
    });
  }

  static String _fmt(String raw) {
    final b = StringBuffer();
    for (var i = 0; i < raw.length && i < 12; i++) {
      if (i == 4 || i == 8) b.write('-');
      b.write(raw[i]);
    }
    return b.toString();
  }

  Future<void> submit() async {
    final code = Invite.normCode(ctl.text);
    if (busy) return;
    if (server.isEmpty) {
      setState(() => err = L.enterServerFirst);
      return;
    }
    if (code.length != 12) {
      setState(() => err = L.codeFormat);
      return;
    }
    setState(() {
      busy = true;
      err = null;
    });
    final inv = _inv;
    if (inv != null && inv.server == server && inv.code == code) Tunnel.learn(server, fp: inv.fp, hints: inv.hints);
    final a = Api(server);
    try {
      await a.login(_fmt(code));
      Map user = const {};
      try {
        user = await a.me();
      } catch (_) {}
      Store.i.signedIn(a, user);
    } catch (e) {
      if (mounted) setState(() => err = '$e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> paste() async {
    final d = await Clipboard.getData('text/plain');
    if (OpenFile.tryShare(d?.text)) return; // 剪贴板里是别人分享的片子
    final inv = Invite.parse(d?.text);
    if (inv == null) {
      toast(L.clipboardEmpty);
      return;
    }
    _apply(inv);
    submit();
  }

  Future<void> _editServer() async {
    final c = TextEditingController(text: server);
    final v = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(L.serverAddress),
        content: TextField(
          controller: c,
          autofocus: true,
          keyboardType: TextInputType.url,
          autocorrect: false,
          decoration: InputDecoration(hintText: L.serverAddrHint, helperText: L.serverAddrHelp, helperMaxLines: 3),
          onSubmitted: (t) => Navigator.pop(ctx, t),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(L.cancel)),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text), child: Text(L.ok)),
        ],
      ),
    );
    if (v == null || OpenFile.tryShare(v)) return;
    final n = Invite.normServer(v);
    if (n == null) {
      toast(L.addrMustHttp);
      return;
    }
    setState(() {
      server = n;
      err = null;
    });
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: widget.onBack == null,
    onPopInvokedWithResult: (did, _) => did ? null : widget.onBack?.call(),
    child: Scaffold(
    body: SafeArea(
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Align(alignment: Alignment.centerLeft, child: HazelLockup(size: 60)),
                const SizedBox(height: 20),
                Text(L.loginIntro, style: TextStyle(color: Theme.of(context).hintColor, height: 1.5)),
                const SizedBox(height: 16),
                Row(children: [
                  Icon(Icons.dns_outlined, size: 18, color: Theme.of(context).hintColor),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(server.isEmpty ? L.noServerYet : serverLabel(server),
                        key: const Key('server'), overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
                  ),
                  TextButton(onPressed: busy ? null : _editServer, child: Text(server.isEmpty ? L.fillIn : L.change)),
                ]),
                const SizedBox(height: 8),
                TextField(
                  key: const Key('code'),
                  controller: ctl,
                  autofocus: true,
                  textCapitalization: TextCapitalization.characters,
                  textInputAction: TextInputAction.go,
                  autocorrect: false,
                  enableSuggestions: false,
                  style: const TextStyle(fontSize: 20, letterSpacing: 1.5),
                  inputFormatters: [
                    TextInputFormatter.withFunction((o, n) {
                      // 粘进来的是分享链接：去放那部片，输入框不动
                      if (n.text.contains('/') && ShareLink.parse(n.text) != null) {
                        scheduleMicrotask(() => OpenFile.tryShare(n.text));
                        return o;
                      }
                      // 直接把整条邀请链接粘进输入框：取出服务器地址和码
                      final inv = n.text.contains('://') ? Invite.parse(n.text) : null;
                      if (inv?.server != null) scheduleMicrotask(() => mounted ? setState(() => server = inv!.server!) : null);
                      final t = _fmt(inv?.code ?? Invite.normCode(n.text));
                      return TextEditingValue(
                        text: t,
                        selection: TextSelection.collapsed(offset: t.length),
                      );
                    }),
                  ],
                  onChanged: (_) {
                    if (err != null) setState(() => err = null);
                  },
                  onSubmitted: (_) => submit(),
                  decoration: InputDecoration(
                    border: const OutlineInputBorder(),
                    labelText: L.accessCode,
                    hintText: 'XXXX-XXXX-XXXX',
                    errorText: err,
                    errorMaxLines: 3,
                    suffixIcon: IconButton(onPressed: paste, icon: const Icon(Icons.content_paste_rounded), tooltip: L.pasteInvite),
                  ),
                ),
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: busy ? null : submit,
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                  child: Text(busy ? L.connecting : L.connect),
                ),
                const SizedBox(height: 8),
                if (widget.onBack != null) TextButton(onPressed: widget.onBack, child: Text(L.skipToLocal)),
              ],
            ),
          ),
        ),
      ),
    ),
    ),
  );
}

/* ───────────── 主界面：三个标签 ───────────── */

class Shell extends StatefulWidget {
  const Shell({super.key, required this.api});
  final Api api;
  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  /// 打开 App 先看到的页：本机视频（3）。冒烟测试要片库自己播起来，从片库（0）开始
  static final int _start = smoke || benchFilms > 0 ? 0 : 3;
  // 刚选了 / 刚连上一台服务器：直接到「远端」
  int tab = Store.i.wantRemote ? 0 : _start;
  final home = HomeController();
  final searchFocus = FocusNode();
  final _exit = _BackToExit();
  Timer? _updTimer;

  @override
  void initState() {
    super.initState();
    Store.i.wantRemote = false;
    playInHome = (f) {
      navKey.currentState?.popUntil((r) => r.isFirst);
      setState(() => tab = 0);
      home.playNow(f);
    };
    // 每次启动：刷新名字 / 管理员身份；4 秒后发崩溃报告；6 秒后查更新（之后每 6 小时）
    widget.api.me().then((u) {
      Store.i.name = '${u['nickname'] ?? u['username'] ?? Store.i.name}';
      Store.i.isAdmin = u['is_admin'] == true;
      Store.i.changed();
    }, onError: (_) {});
    Timer(const Duration(seconds: 4), CrashReport.sendOnce);
    Timer(const Duration(seconds: 6), _checkUpdate);
    _updTimer = Timer.periodic(const Duration(hours: 6), (_) => _checkUpdate());
  }

  void _checkUpdate() {
    final ctx = navKey.currentContext;
    if (ctx != null && mounted) Updater.check(ctx);
  }

  @override
  void dispose() {
    _updTimer?.cancel();
    searchFocus.dispose();
    playInHome = null;
    super.dispose();
  }

  void _goSearch() {
    setState(() => tab = 1);
    WidgetsBinding.instance.addPostFrameCallback((_) => searchFocus.requestFocus());
  }

  Future<void> _signOut() async {
    navKey.currentState?.popUntil((r) => r.isFirst);
    await widget.api.logout();
    Store.i.signOut();
  }

  @override
  Widget build(BuildContext context) {
    const barH = 60.0;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (did, _) async {
        if (did) return;
        // 播放页先处理（退出全屏等）；它没用掉才轮到这里
        await Future<void>.delayed(Duration.zero);
        if (backJustConsumed || OpeningArt.back()) return;
        // 返回键：先回首页；在首页再按一次（3.5 秒内）退出
        if (tab == 1 && (searchBack?.call() ?? false)) return;
        // 远端：片库开着就收起；刚从片库挑了片在播，就回到片库原来的位置
        if (tab == 0 && home.back()) return;
        if (tab != _start) {
          setState(() => tab = _start);
          return;
        }
        _exit.press();
      },
      child: ValueListenableBuilder<bool>(
        valueListenable: fullscreenOn,
        builder: (context, full, _) => Scaffold(
          backgroundColor: Colors.black,
          resizeToAvoidBottomInset: false,
          body: CoverStage(
            here: tab == 3,
            bar: full ? null : ValueListenableBuilder<bool>(
              valueListenable: remoteLibOpen,
              builder: (_, lib, _) => _TabBar(tab: tab, onTab: (t) => setState(() => tab = t), height: barH, overVideo: tab == 0 && !lib),
            ),
            child: ValueListenableBuilder<int>(
                valueListenable: pageDepth,
                builder: (_, depth, _) => IndexedStack(
                  index: tab,
                  children: [
                    HomePage(api: widget.api, active: tab == 0 && depth == 0, bottomInset: barH, onSearch: _goSearch, controller: home),
                    SearchPage(api: widget.api, focus: searchFocus),
                    ProfilePage(api: widget.api, onSignOut: _signOut),
                    const LocalHome(embedded: true, bottomInset: barH),
                  ],
                ),
              ),
          ),
        ),
      ),
    );
  }
}

/// 底部标签栏：首页压在视频上时是半透明深色
class _TabBar extends StatelessWidget {
  const _TabBar({required this.tab, required this.onTab, required this.height, required this.overVideo});
  final int tab;
  final void Function(int) onTab;
  final double height;
  final bool overVideo;

  // (页面序号, 图标…)：「本机」排在最前面，也是打开 App 时先看到的那页；「远端」= 服务器上的片子
  static (int, IconData, IconData, String) get _local => (3, Icons.smartphone_rounded, Icons.smartphone_rounded, L.tabLocal);
  static (int, IconData, IconData, String) get _remote => (0, Icons.cloud_outlined, Icons.cloud_rounded, L.tabServers);
  /// 四个标签的位置不管进没进服务器都一样
  static List<(int, IconData, IconData, String)> get items => [_local, _remote, (1, Icons.search_rounded, Icons.search_rounded, L.search), (2, Icons.person_outline_rounded, Icons.person_rounded, L.tabMe)];

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final bg = overVideo ? Brand.night.withValues(alpha: 0.55) : cs.surfaceContainer;
    final fg = overVideo ? Brand.paper : cs.onSurface;
    // 当前标签用品牌色（深色里是「仁」，浅色里是深壳）
    final onColor = overVideo ? Brand.kernel : cs.brightness == Brightness.dark ? Brand.kernel : cs.primary;

    return DecoratedBox(
      decoration: BoxDecoration(
        color: bg,
        border: Border(top: BorderSide(color: overVideo ? Colors.white12 : cs.outlineVariant, width: 0.5)),
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: height,
          child: Row(
            children: [
              for (final (i, off, on, label) in items)
                Expanded(
                  child: InkWell(
                    onTap: () => onTab(i),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(tab == i ? on : off, color: tab == i ? onColor : fg.withValues(alpha: 0.6)),
                        const SizedBox(height: 2),
                        Text(
                          label,
                          style: TextStyle(
                            fontSize: 11,
                            color: tab == i ? onColor : fg.withValues(alpha: 0.6),
                            fontWeight: tab == i ? FontWeight.w600 : FontWeight.normal,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
