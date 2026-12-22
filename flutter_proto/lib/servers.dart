// 「远端」页在还没进任何服务器时的样子：选一台连过的服务器进去，或者添加一台新的。
// 每台服务器的连接码由那台服务器自己签发；在各台上的收藏 / 历史 / 待播分开存（见 store.dart 的 Conn）。
import 'package:flutter/material.dart';

import 'api.dart';
import 'invite.dart';
import 'profile.dart';
import 'scene.dart';
import 'store.dart';
import 'lang.dart';

class ServerChooser extends StatelessWidget {
  const ServerChooser({super.key, required this.onAdd, this.bottomInset = 0});
  /// 去输码页；带地址 = 给这台重新输连接码
  final void Function([String? server]) onAdd;
  final double bottomInset;

  Future<void> _rename(BuildContext context, Conn c) async {
    final ctl = TextEditingController(text: c.alias);
    final v = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(L.nameServerTitle),
        content: TextField(
          controller: ctl,
          autofocus: true,
          maxLength: 20,
          decoration: InputDecoration(hintText: serverLabel(c.server), helperText: L.nameServerHelp, border: const OutlineInputBorder()),
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(L.cancel)),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctl.text), child: Text(L.save)),
        ],
      ),
    );
    if (v != null) Store.i.rename(c, v);
  }

  Future<void> _forget(BuildContext context, Conn c) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(L.signOutOf(c.label)),
        content: Text(L.removeServerBody),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(L.cancel)),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(L.signOutAndRemove)),
        ],
      ),
    );
    if (ok != true) return;
    // 顺手让服务端把这台设备的会话作废；连不上也照样移除
    if (c.token.isNotEmpty) Api(c.server, c.token).logout().catchError((_) {});
    Store.i.forget(c);
  }

  @override
  Widget build(BuildContext context) {
    final hint = Theme.of(context).hintColor;
    return Scaffold(
      appBar: AppBar(title: Text(L.tabServers), automaticallyImplyLeading: false, actions: [IconButton(onPressed: () => SettingsPage.open(), icon: const Icon(Icons.settings_outlined), tooltip: L.settings)]),
      body: ListenableBuilder(
        listenable: Store.i,
        builder: (context, _) {
          final conns = Store.i.conns;
          return ListView(padding: EdgeInsets.fromLTRB(16, 4, 16, 32 + bottomInset), children: [
            if (conns.isEmpty) ...[
              const SizedBox(height: 8),
              QuietScene(title: L.serversEmptyTitle, body: L.serversEmpty, action: FilledButton.icon(onPressed: onAdd, icon: const Icon(Icons.add_rounded), label: Text(L.addServer))),
            ] else
              Text(L.serversPick, style: TextStyle(color: hint, height: 1.5)),
            const SizedBox(height: 12),
            for (final c in conns)
              Card(
                child: ListTile(
                  key: ValueKey('conn ${c.server}'),
                  leading: const Icon(Icons.dns_outlined),
                  title: Text(c.label, style: const TextStyle(fontWeight: FontWeight.w600)),
                  subtitle: Text([
                    if (c.alias.isNotEmpty) serverLabel(c.server),
                    if (c.token.isEmpty) L.needCodeAgain else ...[if (c.name.isNotEmpty) c.name, if (c.isAdmin) L.admin],
                  ].join(' · ')),
                  trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                    IconButton(onPressed: () => _rename(context, c), icon: const Icon(Icons.edit_outlined), tooltip: L.rename),
                    IconButton(onPressed: () => _forget(context, c), icon: const Icon(Icons.logout_rounded), tooltip: L.signOutAndRemove),
                  ]),
                  onTap: () => c.token.isEmpty ? onAdd(c.server) : Store.i.enter(c),
                ),
              ),
            const SizedBox(height: 12),
            if (conns.isNotEmpty) Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(onPressed: onAdd, icon: const Icon(Icons.add_rounded), label: Text(L.addServer)),
            ),
          ]);
        },
      ),
    );
  }
}
