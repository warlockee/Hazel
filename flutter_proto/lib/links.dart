// 深度链接：点邀请页的「在 App 里打开」（hazel://connect?s=…&c=…）把 App 唤起来，直接连那台服务器。
// 安卓 / iOS / macOS 由系统转交；Windows 由安装程序在注册表登记协议，已开着时 main.cpp 把链接转给那个窗口。
// 分享链接（hazel://play#…，安卓上还有 https://hazel.direct/s/#…）也走这里，见 sharelink.dart。
// 同一条路也送来「用 Hazel 打开」的视频文件 / 网址（见 openfile.dart）。
import 'dart:async';
import 'dart:io';

import 'package:app_links/app_links.dart';
import 'package:flutter/material.dart';

import 'cover.dart';
import 'invite.dart';
import 'native.dart';
import 'openfile.dart';
import 'store.dart';
import 'ui.dart';
import 'lang.dart';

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
    OpeningArt.skip(); // 带着事来的，不看画
    if (OpenFile.isFile(link)) return OpenFile.open(link);
    // 分享链接：直接放那一部，登没登录都一样，正连着的服务器不动
    if (OpenFile.tryShare(link)) return;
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
        title: Text(same ? L.newCodeTitle : L.connectToQ(serverLabel(target))),
        content: Text(same
            ? L.newCodeBody
            : L.inviteSwitchBody(st.labelOf(st.server))),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(L.cancel)),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(L.connect)),
        ],
      ),
    );
    if (ok != true) return;
    navKey.currentState?.popUntil((r) => r.isFirst);
    same ? st.signOut() : st.leave();
    st.offerInvite(inv);
  }
}
