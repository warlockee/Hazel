// 分享一部片：问服务器要一条链接，交给系统的分享面板（手机）或者复制 / 扫码（电脑）。
// 对方在浏览器里点开就看，不用装 App；只看得到这一部。规则都在服务端（nas-backend/shares.mjs）。
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'api.dart';
import 'brand.dart';
import 'desktop/theme.dart';
import 'lang.dart';
import 'native.dart';
import 'ui.dart';

class Share {
  static final _on = <String, bool>{};

  /// 这台服务器能不能分享（要新版服务端，而且开着远程访问）。没问过之前算不能
  static bool on(Api api) => _on[api.server] ?? false;

  static Future<void> ask(Api api, VoidCallback changed) async {
    if (_on[api.server] == true) return;
    try {
      final on = ((await api.keyedGet('/share/caps', timeout: const Duration(seconds: 10))) as Map)['on'] == true;
      if (_on[api.server] == on) return;
      _on[api.server] = on;
      changed();
    } catch (_) {} // 旧版服务端没有这个接口：不显示按钮，下次打开再问
  }

  @visibleForTesting
  static void set(Api api, bool v) => _on[api.server] = v;
}

String _clock(Duration d) {
  final h = d.inHours, m = d.inMinutes % 60, s = '${d.inSeconds % 60}'.padLeft(2, '0');
  return h > 0 ? '$h:${'$m'.padLeft(2, '0')}:$s' : '$m:$s';
}

Future<void> showShareSheet(BuildContext context, Api api, Film film, {int ep = 1, Duration at = Duration.zero}) => showModalBottomSheet<void>(
      context: context,
      constraints: isDesktop ? const BoxConstraints(maxWidth: 520) : null,
      backgroundColor: Brand.wood,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => Theme(data: darkTheme, child: _ShareSheet(api, film, ep, at)),
    );

class _ShareSheet extends StatefulWidget {
  const _ShareSheet(this.api, this.film, this.ep, this.at);
  final Api api;
  final Film film;
  final int ep;
  final Duration at;
  @override
  State<_ShareSheet> createState() => _ShareSheetState();
}

class _ShareSheetState extends State<_ShareSheet> {
  int days = 7;
  bool fromHere = false, busy = false;
  String? link, err;

  Future<void> _make() async {
    setState(() {
      busy = true;
      err = null;
    });
    try {
      final at = fromHere ? '&at=${widget.at.inSeconds}' : '';
      final d = await widget.api.keyedGet('/share/new?video=${widget.film.id}&ep=${widget.ep}&days=$days$at') as Map;
      if (!mounted) return;
      final l = '${d['link']}';
      if ((Platform.isAndroid || Platform.isIOS) && await Native.share(L.shareText(widget.film.title), l)) {
        if (mounted) Navigator.pop(context);
        return;
      }
      if (mounted) setState(() => link = l);
    } catch (e) {
      if (mounted) setState(() => err = '$e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void _copy() {
    Clipboard.setData(ClipboardData(text: link!));
    toast(L.shareCopied);
  }

  @override
  Widget build(BuildContext context) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(widget.film.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: Brand.film(Brand.paper)),
            const SizedBox(height: 6),
            Text(L.shareHow, style: const TextStyle(color: Colors.white60, fontSize: 13, height: 1.5)),
            const SizedBox(height: 18),
            if (link == null) ...[
              Text(L.shareDays, style: const TextStyle(fontSize: 13)),
              const SizedBox(height: 8),
              SegmentedButton<int>(
                showSelectedIcon: false,
                segments: [for (final d in const [1, 7, 30]) ButtonSegment(value: d, label: Text(L.nDays(d)))],
                selected: {days},
                onSelectionChanged: (s) => setState(() => days = s.first),
              ),
              if (widget.at.inSeconds >= 30)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(L.shareFrom(_clock(widget.at)), style: const TextStyle(fontSize: 14)),
                  value: fromHere,
                  onChanged: (v) => setState(() => fromHere = v),
                )
              else
                const SizedBox(height: 16),
              if (err != null) Padding(padding: const EdgeInsets.only(bottom: 10), child: Text(err!, style: const TextStyle(color: Brand.kernel, fontSize: 13))),
              FilledButton.icon(
                onPressed: busy ? null : _make,
                icon: busy ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.ios_share_rounded, size: 20),
                label: Text(isDesktop ? L.shareMake : L.shareSend),
              ),
            ] else ...[
              Center(child: Container(color: Colors.white, padding: const EdgeInsets.all(10), child: QrImageView(data: link!, size: 180, backgroundColor: Colors.white, key: const Key('share-qr')))),
              const SizedBox(height: 14),
              SelectableText(link!, maxLines: 2, style: const TextStyle(fontSize: 12, color: Colors.white60)),
              const SizedBox(height: 14),
              FilledButton.icon(onPressed: _copy, icon: const Icon(Icons.copy_rounded, size: 18), label: Text(L.shareCopy)),
            ],
          ]),
        ),
      );
}
