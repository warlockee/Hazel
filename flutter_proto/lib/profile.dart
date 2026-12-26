// 「我的」页：设备卡片、收藏 / 观看历史（各最多 12 个）、设置入口、设备管理（管理员）、断开连接。
// 设置页：外观、启动时静音、本地数据、清理缓存、服务器连接、检查更新、关于。
// 设备管理：列出 / 新建（显示连接码）/ 查看连接码 / 吊销（点两次）。
import 'tunnel.dart';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'api.dart';
import 'invite.dart';
import 'desktop/state.dart';
import 'desktop/theme.dart';
import 'desktop/update.dart';
import 'feed.dart';
import 'gallery.dart';
import 'native.dart';
import 'local.dart';
import 'scene.dart';
import 'store.dart';
import 'ui.dart';
import 'update.dart';
import 'lang.dart';

class ProfilePage extends StatefulWidget {
  const ProfilePage({super.key, required this.api, required this.onSignOut});
  final Api api;
  final VoidCallback onSignOut;
  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  bool showHistory = false;
  final cache = <int, Film>{};
  final failed = <int>{};

  Future<void> _fetch(List<int> ids) async {
    for (final id in ids) {
      if (cache.containsKey(id) || failed.contains(id)) continue;
      try {
        final f = await widget.api.detail(id);
        if (mounted) setState(() => cache[id] = f);
      } catch (_) {
        failed.add(id);
      }
    }
  }

  Future<void> _disconnect() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(L.disconnectTitle),
        content: Text(L.disconnectBody),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(L.cancel)),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(L.disconnect)),
        ],
      ),
    );
    if (ok == true) widget.onSignOut();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
        listenable: Store.i,
        builder: (context, _) {
          final st = Store.i;
          final hist = st.history.take(12).toList();
          final ids = showHistory ? [for (final h in hist) h.id] : st.favs.take(12).toList();
          WidgetsBinding.instance.addPostFrameCallback((_) => _fetch(ids));
          final films = [for (final id in ids) if (cache[id] != null) cache[id]!];
          return ScenePage(art: Art.blossom, title: L.tabMe, bottom: 120, actions: [
              IconButton(onPressed: () => pushPage(SettingsPage(api: widget.api, onSignOut: widget.onSignOut)), icon: const Icon(Icons.settings_outlined), tooltip: L.settings),
          ], children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(children: [
                  Row(children: [
                  CircleAvatar(radius: 26, child: Text(st.name.isEmpty ? '?' : st.name.characters.first, style: const TextStyle(fontSize: 22))),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(st.name.isEmpty ? L.thisDevice : st.name, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
                      const SizedBox(height: 2),
                      Text('${L.connectedTo(st.labelOf(st.server))}${st.isAdmin ? ' · ${L.admin}' : ''}', style: TextStyle(color: Theme.of(context).hintColor, fontSize: 13)),
                    ]),
                  ),
                  ]),
                  // 按钮单独一行：英文比中文长，和名字挤在一行会把名字挤成好几行
                  Align(alignment: Alignment.centerRight, child: Wrap(alignment: WrapAlignment.end, children: [
                    TextButton(onPressed: Store.i.leave, child: Text(L.switchServer)),
                    TextButton(onPressed: _disconnect, child: Text(L.disconnect)),
                  ])),
                ]),
              ),
            ),
            if (st.isAdmin)
              ListTile(
                leading: const Icon(Icons.devices_other_rounded),
                title: Text(L.devices),
                subtitle: Text(L.devicesSub),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => pushPage(DevicesPage(api: widget.api)),
              ),
            ListTile(
              leading: const Icon(Icons.folder_open_rounded),
              title: Text(L.localVideos),
              subtitle: Text(L.localVideosSub),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => pushPage(const LocalHome()),
            ),
            const SizedBox(height: 8),
            Wrap(alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center, children: [
              SegmentedButton<bool>(
                segments: [
                  ButtonSegment(value: false, label: Text('${L.myFavorites} ${st.favs.length}')),
                  ButtonSegment(value: true, label: Text('${L.watchHistory} ${st.history.length}')),
                ],
                selected: {showHistory},
                onSelectionChanged: (s) => setState(() => showHistory = s.first),
              ),
              if (showHistory && st.history.isNotEmpty)
                TextButton(
                  onPressed: () async {
                    final ok = await showDialog<bool>(
                      context: context,
                      builder: (ctx) => AlertDialog(
                        title: Text(L.clearHistoryTitle),
                        content: Text(L.clearHistoryBody),
                        actions: [
                          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(L.cancel)),
                          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(L.clear)),
                        ],
                      ),
                    );
                    if (ok == true) st.clearHistory();
                  },
                  child: Text(L.clear),
                ),
            ]),
            const SizedBox(height: 12),
            if (ids.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 40),
                child: Center(child: Text(showHistory ? L.historyEmpty : L.favsEmpty, textAlign: TextAlign.center, style: const TextStyle(color: Colors.grey, height: 1.6))),
              )
            else
              GridView.count(
                // 桌面窗口宽：每格大约 200px 宽，列数跟着变
                crossAxisCount: isDesktop ? math.max(3, (MediaQuery.sizeOf(context).width - 300) ~/ 200) : math.max(3, columnCount(context, least: 200, gap: 8)),
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                mainAxisSpacing: 10,
                crossAxisSpacing: 8,
                childAspectRatio: 0.82,
                children: [
                  for (var i = 0; i < films.length; i++)
                    FilmTile(
                      film: films[i],
                      badge: showHistory ? _histBadge(st.histOf(films[i].id)) : null,
                      onTap: () {
                        final h = st.histOf(films[i].id);
                        pushPage(PlayerPage(
                          api: widget.api,
                          films: films,
                          index: i,
                          title: showHistory ? L.watchHistory : L.myFavorites,
                          startTime: h != null && !h.finished ? h.t : null,
                        ));
                      },
                    ),
                ],
              ),
          ]);
        },
      );
  }

  String? _histBadge(Hist? h) {
    if (h == null) return null;
    if (h.finished) return L.watched;
    if (h.t < 3) return null;
    return L.watchedTo(fmtSec(h.t));
  }
}

/* ───────────── 设置 ───────────── */

class SettingsPage extends StatefulWidget {
  /// 没进服务器时也能打开（本机 / 远端页右上角）：那时 api 为空，只显示和服务器无关的几项
  const SettingsPage({super.key, this.api, this.onSignOut});
  final Api? api;
  final VoidCallback? onSignOut;

  /// 从「本机」「远端」页右上角打开：进着服务器就带上它（设置里有连接、设备管理那几项）
  static void open() {
    final api = Store.i.api;
    pushPage(SettingsPage(
      api: api,
      onSignOut: api == null
          ? null
          : () async {
              navKey.currentState?.popUntil((r) => r.isFirst);
              await api.logout();
              Store.i.signOut();
            },
    ));
  }
  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  String version = '';
  bool checking = false;

  @override
  void initState() {
    super.initState();
    Native.info().then((i) => mounted ? setState(() => version = '${i['versionName']}') : null);
  }

  String _langName(String v) => v == 'zh' ? '中文' : (v == 'en' ? 'English' : L.langSystem);

  String _idle(int n) => n == 0 ? L.idleArtOff : L.idleArtAfter(n);

  Widget _section(String t) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 20, 16, 6),
        child: Text(t, style: TextStyle(color: Theme.of(context).colorScheme.primary, fontSize: 13, fontWeight: FontWeight.w600)),
      );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(L.settings)),
      body: ListenableBuilder(
        listenable: Store.i,
        builder: (context, _) {
          final st = Store.i;
          final host = Uri.tryParse(st.server)?.host ?? st.server;
          // 宽窗口里收成居中的一栏：不然字在最左、开关在最右，眼睛对不上
          final side = math.max(0.0, (MediaQuery.sizeOf(context).width - (isDesktop && widget.api != null ? 236 : 0) - 760) / 2);
          return ListView(padding: EdgeInsets.fromLTRB(side, 0, side, 24 + MediaQuery.paddingOf(context).bottom), children: [
            _section(L.secAppearance),
            SwitchListTile(title: Text(L.darkMode), subtitle: Text(L.darkModeSub), value: st.dark, onChanged: st.setDark),
            ListTile(title: Text(L.gallery), subtitle: Text(L.artStart), trailing: const Icon(Icons.chevron_right_rounded), onTap: GalleryPage.open),
            SwitchListTile(title: Text(L.coverSetting), subtitle: Text(L.coverSettingSub), value: st.coverOn, onChanged: st.setCoverOn),
            ListTile(
              title: Text(L.idleArt),
              subtitle: Text(_idle(st.idleArt)),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => showDialog(
                context: context,
                builder: (ctx) => SimpleDialog(title: Text(L.idleArt), children: [
                  for (final v in IdleArt.choices)
                    ListTile(
                      title: Text(_idle(v)),
                      trailing: st.idleArt == v ? const Icon(Icons.check_rounded) : null,
                      onTap: () {
                        Navigator.pop(ctx);
                        st.setIdleArt(v);
                      },
                    ),
                ]),
              ),
            ),
            ListTile(
              title: Text(L.language),
              subtitle: Text(_langName(st.lang)),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => showDialog(
                context: context,
                builder: (ctx) => SimpleDialog(title: Text(L.language), children: [
                  for (final v in const ['', 'zh', 'en'])
                    ListTile(
                      title: Text(_langName(v)),
                      trailing: st.lang == v ? const Icon(Icons.check_rounded) : null,
                      onTap: () {
                        Navigator.pop(ctx);
                        st.setLang(v);
                      },
                    ),
                ]),
              ),
            ),
            _section(L.secPlayback),
            SwitchListTile(
              title: Text(L.muteOnStart),
              subtitle: Text(st.muteOnStartup ? L.muteOnStartOn : L.muteOnStartOff),
              value: st.muteOnStartup,
              onChanged: st.setMuteOnStartup,
            ),
            SwitchListTile(
              title: Text(L.showStats),
              subtitle: Text(L.showStatsSub),
              value: st.showStats,
              onChanged: st.setShowStats,
            ),
            _section(L.secLocalData),
            if (widget.api != null) ListTile(title: Text(L.favsAndHistory), trailing: const Icon(Icons.chevron_right_rounded), onTap: () {
                Navigator.pop(context);
                deskGoTab?.call(2);
              }, subtitle: Text(L.dataSummary(st.favs.length, st.history.length, st.queue.length))),
            ListTile(
              title: Text(L.clearCache),
              subtitle: Text(L.clearCacheSub),
              onTap: () {
                PaintingBinding.instance.imageCache
                  ..clear()
                  ..clearLiveImages();
                toast(L.cacheCleared);
              },
            ),
            if (widget.api != null && st.isAdmin) ...[
              _section(L.secManage),
              ListTile(
                title: Text(L.devices),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => pushPage(DevicesPage(api: widget.api!)),
              ),
            ],
            if (widget.api != null) ...[
              _section(L.secConnection),
              ListTile(
                title: Text(L.server),
                subtitle: Text(Tunnel.uses(st.server) ? '${Tunnel.isDirect(st.server) ? serverLabel(st.server) : host}\n${Tunnel.describe(st.server, zh: isZh)}' : host),
                isThreeLine: Tunnel.uses(st.server),
                trailing: TextButton(onPressed: () => _changeCode(context), child: Text(L.changeCode)),
              ),
            ],
            _section(L.secOther),
            ListTile(
              title: Text(storeBuild ? L.currentVersion(version) : L.checkUpdates),
              subtitle: storeBuild ? null : Text(L.currentVersion(version)),
              trailing: checking ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)) : null,
              onTap: checking || storeBuild
                  ? null
                  : () async {
                      setState(() => checking = true);
                      final r = isDesktop ? await DeskUpdater.check(context, manual: true) : await Updater.check(context, manual: true);
                      if (mounted) setState(() => checking = false);
                      if (r == UpdateResult.upToDate) toast(L.upToDate(version), d: const Duration(seconds: 3));
                      if (r == UpdateResult.failed) toast(L.updCheckFailed, d: const Duration(seconds: 3));
                      if (r == UpdateResult.skipped) toast(L.updChecking, d: const Duration(seconds: 3));
                    },
            ),
            ListTile(
              title: Text(L.about),
              subtitle: Text(L.aboutLine(isDesktop ? (Platform.isMacOS ? 'macOS' : (Platform.isWindows ? 'Windows' : 'Linux')) : (Platform.isIOS ? (Native.tablet ? 'iPad' : 'iPhone') : L.android), version)),
              onTap: widget.api == null
                  ? null
                  : () {
                      Clipboard.setData(ClipboardData(text: st.server));
                      toast(L.serverCopied);
                    },
            ),
            // 播放内核（mpv、FFmpeg）是 LGPL 的：用到了它、按什么许可、源码在哪，要让人找得到
            ListTile(
              title: Text(L.licenses),
              subtitle: Text(L.licensesLine),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => showLicensePage(context: context, applicationName: L.brandName, applicationVersion: version),
            ),
          ]);
        },
      ),
    );
  }

  Future<void> _changeCode(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(L.changeCodeTitle),
        content: Text(L.changeCodeBody),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(L.cancel)),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(L.changeCodeConfirm)),
        ],
      ),
    );
    if (ok == true) widget.onSignOut?.call();
  }
}

/* ───────────── 设备管理（管理员） ───────────── */

class DevicesPage extends StatefulWidget {
  const DevicesPage({super.key, required this.api});
  final Api api;
  @override
  State<DevicesPage> createState() => _DevicesPageState();
}

class _DevicesPageState extends State<DevicesPage> {
  List<Map>? devices;
  Map? net;
  String? self, err;
  late final confirm = ConfirmTap(const Duration(seconds: 6), () => mounted ? setState(() {}) : null);

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    confirm.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    widget.api.netStatus().then((n) => mounted ? setState(() => net = n) : null);
    try {
      final d = await widget.api.devices();
      if (!mounted) return;
      setState(() {
        devices = [for (final x in d['devices'] as List) x as Map];
        self = '${d['self'] ?? ''}';
        err = null;
      });
    } catch (e) {
      if (mounted) setState(() => err = '$e');
    }
  }

  /// 邀请：二维码（手机相机扫）+ 链接（发给对方 / 电脑版粘贴）+ 连接码（手填）
  Future<void> _showCode(String title, Map d) {
    final server = widget.api.server;
    // 服务器给的链接里带着它的指纹和局域网地址提示（远程直连用）；服务器地址仍用这台设备连它的那个
    final sl = Invite.parse('${d['link'] ?? ''}');
    final link = Invite.link(server, '${d['code']}', fp: sl?.fp ?? Tunnel.fpFor(server), hints: sl?.hints ?? const []);
    final host = Uri.tryParse(server)?.host ?? '';
    final local = host == 'localhost' || host.startsWith('127.') || host == '::1';
    return showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(L.inviteHow('${d['name']}'), style: const TextStyle(fontSize: 13)),
            const SizedBox(height: 12),
            Center(
              child: Container(
                color: Colors.white,
                padding: const EdgeInsets.all(10),
                child: QrImageView(data: link, size: 200, backgroundColor: Colors.white, key: const Key('invite-qr')),
              ),
            ),
            if (local) ...[
              const SizedBox(height: 8),
              Text(L.localhostWarn,
                  style: TextStyle(fontSize: 12, color: Colors.orangeAccent)),
            ],
            const SizedBox(height: 12),
            Text('${L.server} ${serverLabel(server)}', style: const TextStyle(color: Colors.grey, fontSize: 13)),
            const SizedBox(height: 4),
            SelectableText('${d['code']}', style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w600, letterSpacing: 1.5, fontFeatures: [FontFeature.tabularFigures()])),
            const SizedBox(height: 8),
            Text(L.inviteKeyWarn, style: TextStyle(fontSize: 12, color: Colors.grey)),
          ]),
        ),
        actions: [
          TextButton(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: '${d['code']}'));
              toast(L.codeCopied);
            },
            child: Text(L.copyCode),
          ),
          TextButton(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: link));
              toast(L.inviteCopied);
            },
            child: Text(L.copyInvite),
          ),
          FilledButton(onPressed: () => Navigator.pop(ctx), child: Text(L.ok)),
        ],
      ),
    );
  }

  Future<void> _create() async {
    final name = TextEditingController();
    var admin = false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: Text(L.inviteNewDevice),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: name, autofocus: true, decoration: InputDecoration(labelText: L.deviceNameHint)),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: admin,
              onChanged: (v) => set(() => admin = v ?? false),
              title: Text(L.admin),
              subtitle: Text(L.adminSub),
            ),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(L.cancel)),
            FilledButton(
                onPressed: () => name.text.trim().isEmpty ? toast(L.deviceNameFirst) : Navigator.pop(ctx, true),
                child: Text(L.createInvite)),
          ],
        ),
      ),
    );
    if (ok != true) return;
    try {
      final d = await widget.api.createDevice(name.text.trim(), admin);
      await _load();
      if (mounted) await _showCode(L.inviteCreated, d);
    } catch (e) {
      toast('$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final ds = devices;
    return Scaffold(
      appBar: AppBar(title: Text(L.devices)),
      floatingActionButton: FloatingActionButton.extended(onPressed: _create, icon: const Icon(Icons.add_rounded), label: Text(L.inviteDevice)),
      body: ds == null
          ? Center(child: err == null ? const CircularProgressIndicator() : Column(mainAxisSize: MainAxisSize.min, children: [Text(err!), TextButton(onPressed: _load, child: Text(L.retry))]))
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(padding: const EdgeInsets.only(bottom: 96), children: [
                if (net != null) RemoteStatusCard(net!),
                for (final d in ds)
                  ListTile(
                    leading: Icon(d['admin'] == true ? Icons.admin_panel_settings_outlined : Icons.smartphone_rounded),
                    title: Text('${d['name']}${d['id'] == self ? L.thisDeviceMark : ''}'),
                    subtitle: Text('${d['admin'] == true ? '${L.admin} · ' : ''}${L.codeEnding('${d['last4'] ?? ''}')} · ${'${d['created'] ?? ''}'.split('T').first}'),
                    trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                      TextButton(
                        onPressed: () async {
                          try {
                            final c = await widget.api.deviceCode('${d['id']}');
                            if (mounted) await _showCode(L.accessCode, c);
                          } catch (e) {
                            toast('$e');
                          }
                        },
                        child: Text(L.invite),
                      ),
                      if (d['id'] != self)
                        TextButton(
                          onPressed: () async {
                            if (!confirm.tap(d['id'] as Object)) return;
                            try {
                              await widget.api.revokeDevice('${d['id']}');
                              toast(L.revoked('${d['name']}'));
                              await _load();
                            } catch (e) {
                              toast('$e');
                            }
                          },
                          style: TextButton.styleFrom(foregroundColor: Colors.redAccent),
                          child: Text(confirm.armed == d['id'] ? L.tapAgainRevoke : L.revoke),
                        ),
                    ]),
                  ),
              ]),
            ),
    );
  }
}

/// 管理员看的“远程访问”状态：开没开、现在能不能从外面连进来、连不上时该怎么办。
class RemoteStatusCard extends StatelessWidget {
  const RemoteStatusCard(this.net, {super.key});
  final Map net;

  /// 状态归成几类：ready / hard / noudp / offline / off
  static String kind(Map n) {
    if (n['enabled'] != true) return 'off';
    if (n['online'] != true) return 'offline';
    if (n['mapped'] == true) return 'ready';
    return switch ('${n['nat'] ?? ''}') { 'hard' => 'hard', 'blocked' => 'noudp', _ => 'ready' };
  }

  @override
  Widget build(BuildContext context) {
    final k = kind(net);
    final good = k == 'ready', off = k == 'off';
    final text = switch (k) {
      'ready' => L.remoteReady,
      'hard' => L.remoteHard,
      'noudp' => L.remoteNoUdp,
      'offline' => L.remoteOffline,
      _ => L.remoteOff,
    };
    final fp = '${net['fp'] ?? ''}';
    return Card(
      key: Key('remote-$k'),
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(good ? Icons.public_rounded : (off ? Icons.public_off_rounded : Icons.warning_amber_rounded),
              color: good ? Colors.green : (off ? Colors.grey : Colors.orangeAccent)),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(L.remoteTitle, style: const TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 4),
              Text(text, style: const TextStyle(fontSize: 13)),
              if (!off && fp.length >= 8) ...[
                const SizedBox(height: 6),
                Text('${L.remoteId(fp.substring(0, 8), '${net['port'] ?? ''}')}${net['mapped'] == true ? ' · ${L.remoteMapped}' : ''}',
                    style: const TextStyle(fontSize: 12, color: Colors.grey)),
              ],
            ]),
          ),
        ]),
      ),
    );
  }
}
