// 「远端」页在还没进任何服务器时的样子：选一台连过的服务器进去，或者添加一台新的。
// 每台服务器的连接码由那台服务器自己签发；在各台上的收藏 / 历史 / 待播分开存（见 store.dart 的 Conn）。
import 'package:flutter/material.dart';

import 'api.dart';
import 'invite.dart';
import 'profile.dart';
import 'store.dart';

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
        title: const Text('给这台服务器起个名字'),
        content: TextField(
          controller: ctl,
          autofocus: true,
          maxLength: 20,
          decoration: InputDecoration(hintText: serverLabel(c.server), helperText: '只在这台设备上显示；留空就显示地址', border: const OutlineInputBorder()),
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctl.text), child: const Text('保存')),
        ],
      ),
    );
    if (v != null) Store.i.rename(c, v);
  }

  Future<void> _forget(BuildContext context, Conn c) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('退出 ${c.label}？'),
        content: const Text('这台设备在它上面的连接、收藏和观看记录都会删掉。以后要再连，得重新输入连接码。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('退出并移除')),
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
      appBar: AppBar(title: const Text('远端'), automaticallyImplyLeading: false, actions: [IconButton(onPressed: () => SettingsPage.open(), icon: const Icon(Icons.settings_outlined), tooltip: '设置')]),
      body: ListenableBuilder(
        listenable: Store.i,
        builder: (context, _) {
          final conns = Store.i.conns;
          return ListView(padding: EdgeInsets.fromLTRB(16, 4, 16, 32 + bottomInset), children: [
            Text(conns.isEmpty ? '还没有连过服务器。点管理员发来的邀请链接会自动连上，也可以手动添加。' : '选一台服务器进去。每台服务器有自己的连接码，由那台服务器的管理员发给你。',
                style: TextStyle(color: hint, height: 1.5)),
            const SizedBox(height: 12),
            for (final c in conns)
              Card(
                child: ListTile(
                  key: ValueKey('conn ${c.server}'),
                  leading: const Icon(Icons.dns_outlined),
                  title: Text(c.label, style: const TextStyle(fontWeight: FontWeight.w600)),
                  subtitle: Text([
                    if (c.alias.isNotEmpty) serverLabel(c.server),
                    if (c.token.isEmpty) '要重新输入连接码' else ...[if (c.name.isNotEmpty) c.name, if (c.isAdmin) '管理员'],
                  ].join(' · ')),
                  trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                    IconButton(onPressed: () => _rename(context, c), icon: const Icon(Icons.edit_outlined), tooltip: '起名字'),
                    IconButton(onPressed: () => _forget(context, c), icon: const Icon(Icons.logout_rounded), tooltip: '退出并移除'),
                  ]),
                  onTap: () => c.token.isEmpty ? onAdd(c.server) : Store.i.enter(c),
                ),
              ),
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerLeft,
              child: FilledButton.tonalIcon(onPressed: onAdd, icon: const Icon(Icons.add_rounded), label: const Text('添加服务器')),
            ),
          ]);
        },
      ),
    );
  }
}
