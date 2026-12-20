// 应用内更新：查 get.hazel.direct/latest.json，有新版就下载、校验大小和 sha256、交给系统安装器。
//   {"android": {version, versionCode, url, sha256, size, notes, minVersionCode}}
// 自动检查：启动后 6 秒一次，之后最多每 6 小时一次；「以后再说」对这个版本 24 小时内不再提示；
// 低于 minVersionCode 时强制更新（没有「以后再说」）。发版脚本：scripts/android/release.mjs
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'native.dart';
import 'lang.dart';

const updateManifest = String.fromEnvironment('HAZEL_UPDATE', defaultValue: 'https://get.hazel.direct/latest.json');

/// 应用商店版（编译时 --dart-define=HAZEL_STORE=true）：商店不允许应用绕过商店自己更新，
/// 所以不查清单、不下载安装包，设置页里只显示版本号。官网直装版不受影响
const storeBuild = bool.fromEnvironment('HAZEL_STORE');

enum UpdateResult { upToDate, shown, skipped, failed }

class Release {
  Release(this.version, this.versionCode, this.url, this.sha256, this.size, this.notes, this.minVersionCode);
  final String version, url, sha256, notes;
  final int versionCode, size, minVersionCode;

  /// 解析清单；字段不对或下载地址不在清单同一站点（https）下，一律当作没有更新。
  static Release? parse(String body, Uri manifest, {String key = 'android'}) {
    final j = jsonDecode(body);
    final a = j is Map ? j[key] : null;
    if (a is! Map) return null;
    final code = a['versionCode'], size = a['size'], sha = a['sha256'], url = a['url'], ver = a['version'];
    if (code is! int || size is! int || sha is! String || url is! String || ver is! String) return null;
    if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(sha)) return null;
    final u = manifest.resolve(url);
    if (u.scheme != 'https' || u.host != manifest.host) return null;
    final min = a['minVersionCode'];
    return Release(ver, code, u.toString(), sha, size, pickNotes(a), min is int ? min : 0);
  }
}

class Updater {
  static DateTime? _lastAuto;
  static bool _open = false;

  /// 自动检查（manual=false）受冷却和「以后再说」限制；设置页的手动检查不受限制
  static Future<UpdateResult> check(BuildContext context, {bool manual = false}) async {
    if (storeBuild || !Platform.isAndroid || _open) return UpdateResult.skipped;
    final now = DateTime.now();
    if (!manual && _lastAuto != null && now.difference(_lastAuto!) < const Duration(hours: 6)) return UpdateResult.skipped;
    if (!manual) _lastAuto = now;
    try {
      final info = await Native.info();
      final cur = (info['versionCode'] as num).toInt();
      _cleanup(info['updateDir'] as String, cur);
      final m = Uri.parse(updateManifest);
      final r = await http.get(m.replace(queryParameters: {'_': '${now.millisecondsSinceEpoch}'}), headers: {'Cache-Control': 'no-cache'}).timeout(const Duration(seconds: 10));
      if (r.statusCode != 200) return UpdateResult.failed;
      final rel = Release.parse(utf8.decode(r.bodyBytes), m);
      if (rel == null || rel.versionCode <= cur) return UpdateResult.upToDate;
      final forced = cur < rel.minVersionCode;
      final p = await SharedPreferences.getInstance();
      if (!manual && !forced && p.getInt('update_snoozed') == rel.versionCode &&
          now.millisecondsSinceEpoch < (p.getInt('update_snoozed_until') ?? 0)) {
        return UpdateResult.skipped;
      }
      if (!context.mounted) return UpdateResult.skipped;
      _open = true;
      final later = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _UpdateDialog(rel: rel, dir: info['updateDir'] as String, forced: forced),
      );
      _open = false;
      if (later == true) {
        await p.setInt('update_snoozed', rel.versionCode);
        await p.setInt('update_snoozed_until', now.add(const Duration(hours: 24)).millisecondsSinceEpoch);
      }
      return UpdateResult.shown;
    } catch (_) {
      _open = false;
      return UpdateResult.failed;
    }
  }

  /// 已经装上的版本（及更旧的）的安装包没用了
  static void _cleanup(String dir, int cur) {
    try {
      for (final e in Directory(dir).listSync()) {
        final m = RegExp(r'-(\d+)\.apk(\.part)?$').firstMatch(e.path);
        if (m != null && int.parse(m.group(1)!) <= cur) e.deleteSync();
      }
    } catch (_) {}
  }
}

class _UpdateDialog extends StatefulWidget {
  const _UpdateDialog({required this.rel, required this.dir, required this.forced});
  final Release rel;
  final String dir;
  final bool forced;
  @override
  State<_UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<_UpdateDialog> {
  double? progress; // null = 还没开始
  String? err;
  String? apk; // 下载并校验好的文件
  http.Client? client;

  Future<void> download() async {
    setState(() {
      progress = 0;
      err = null;
    });
    final rel = widget.rel;
    final f = File('${widget.dir}/Hazel-${rel.versionCode}.apk');
    final part = File('${f.path}.part');
    try {
      // 已经下好过就直接用（校验通过才算）
      if (!(await f.exists() && await _sha(f) == rel.sha256)) {
        client = http.Client();
        final res = await client!.send(http.Request('GET', Uri.parse(rel.url)));
        if (res.statusCode != 200) throw L.updDownloadHttp(res.statusCode);
        final out = part.openWrite();
        final hash = AccumulatorSink<Digest>();
        final hasher = sha256.startChunkedConversion(hash);
        var got = 0;
        await for (final chunk in res.stream) {
          out.add(chunk);
          hasher.add(chunk);
          got += chunk.length;
          if (mounted) setState(() => progress = got / rel.size);
        }
        await out.close();
        hasher.close();
        if (got != rel.size || hash.events.single.toString() != rel.sha256) {
          await part.delete();
          throw L.updBadPackage;
        }
        await part.rename(f.path);
      }
      // 清掉旧的安装包
      for (final e in Directory(widget.dir).listSync()) {
        if (e.path != f.path) e.deleteSync(recursive: true);
      }
      apk = f.path;
      await install();
    } catch (e) {
      if (mounted) setState(() => err = e is String ? e : L.updDownloadErr('$e'));
    } finally {
      client?.close();
      client = null;
    }
  }

  Future<void> install() async {
    final info = await Native.info();
    if (info['canInstall'] != true) {
      _waitPermission();
      if (mounted) setState(() => err = L.updNeedPermission);
      return;
    }
    _permTimer?.cancel();
    await Native.install(apk!);
  }

  /// 去设置里打开「安装未知应用」后，回来自动接着安装
  Timer? _permTimer;
  void _waitPermission() {
    _permTimer?.cancel();
    _permTimer = Timer.periodic(const Duration(milliseconds: 1500), (t) async {
      final info = await Native.info();
      if (info['canInstall'] == true && mounted) {
        t.cancel();
        setState(() => err = null);
        await install();
      }
    });
  }

  static Future<String> _sha(File f) async => (await sha256.bind(f.openRead()).first).toString();

  @override
  void dispose() {
    _permTimer?.cancel();
    client?.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final rel = widget.rel;
    final busy = progress != null && apk == null && err == null;
    return PopScope(
      canPop: !widget.forced,
      child: AlertDialog(
        title: Text(L.updNewVersion(rel.version)),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (rel.notes.isNotEmpty) Text(rel.notes),
          const SizedBox(height: 8),
          Text(L.updSize((rel.size / 1048576).toStringAsFixed(1)), style: const TextStyle(color: Colors.white70, fontSize: 13)),
          if (busy) ...[
            const SizedBox(height: 12),
            LinearProgressIndicator(value: progress),
          ],
          if (err != null) ...[
            const SizedBox(height: 12),
            Text(err!, style: const TextStyle(color: Colors.orangeAccent)),
          ],
        ]),
        actions: [
          if (!widget.forced) TextButton(onPressed: () => Navigator.pop(context, true), child: Text(L.later)),
          if (err != null && err == L.updNeedPermission)
            TextButton(onPressed: Native.openInstallSettings, child: Text(L.openSettings)),
          FilledButton(
            onPressed: busy ? null : (apk != null ? install : download),
            child: Text(apk != null ? L.install : (err != null ? L.retry : L.update)),
          ),
        ],
      ),
    );
  }
}

/// 收集分块哈希的结果（crypto 包只给了 Sink 接口）
class AccumulatorSink<T> implements Sink<T> {
  final events = <T>[];
  @override
  void add(T e) => events.add(e);
  @override
  void close() {}
}
