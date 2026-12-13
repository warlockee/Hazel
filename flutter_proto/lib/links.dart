// 深度链接：点邀请页的「在 App 里打开」（hazel://connect?s=…&c=…）把 App 唤起来，直接连那台服务器。
// 安卓 / iOS / macOS 由系统转交；Windows 由安装程序在注册表登记协议，已开着时 main.cpp 把链接转给那个窗口。
// 同一条路也送来「用 Hazel 打开」的视频文件 / 网址（见 openfile.dart）。
import 'dart:async';
import 'dart:io';

import 'package:app_links/app_links.dart';
import 'package:flutter/material.dart';

import 'invite.dart';
import 'native.dart';
import 'openfile.dart';
import 'store.dart';
import 'ui.dart';

class Links {
  static StreamSubscription<String>? _sub;

  static void init() {
    if (!(Platform.isAndroid || Platform.isIOS || Platform.isMacOS || Platform.isWindows)) return;
    // uriLinkStream 也会送出冷启动时的那条链接
    // 要原样的字符串：Windows 送来的 file:C:\… 不是合法的 URI
    _sub ??= AppLinks().stringLinkStream.listen(handle, onError: (_) {});
    // macOS 上 app_links 不转交文件、安卓上不转交「分享」，走自己的原生通道
    Native.listenOpenFiles(handle);
  }

  static Future<void> handle(String link) async {
    if (OpenFile.isFile(link)) return OpenFile.open(link);
    final inv = Invite.parse(link);
    if (inv == null) return OpenFile.isUrl(link) ? OpenFile.open(link) : null;
    final st = Store.i;
    if (st.api == null) return st.offerInvite(inv);
    final target = inv.server ?? st.server;
    final ctx = navKey.currentContext;
    if (ctx == null) return;
    final same = target == st.server;
    final ok = await showDialog<bool>(
      context: ctx,
      builder: (c) => AlertDialog(
        title: Text(same ? '换一个连接码？' : '连接到 ${serverLabel(target)}？'),
        content: Text(same
            ? '收到一个新的连接码。会断开当前连接，用新的码重新连接。收藏和观看记录保留在本机。'
            : '收到一个邀请。会从现在连着的 ${serverLabel(st.server)} 换到这台服务器；原来那台留在「远端」的列表里，随时可以换回去。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('连接')),
        ],
      ),
    );
    if (ok != true) return;
    navKey.currentState?.popUntil((r) => r.isFirst);
    same ? st.signOut() : st.leave();
    st.offerInvite(inv);
  }
}
