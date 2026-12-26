// 原生通道 "hazel/native" 的 Dart 封装（实现见 android/app/src/main/kotlin/com/aimesh/player/MainActivity.kt；
// iOS 的见 ios/Runner/AppDelegate.swift，转屏和震动用 Flutter 自带的；
// macOS 只有「打开方式」送来的文件和打开网页，见 macos/Runner/AppDelegate.swift）。
import 'dart:async';
import 'dart:io';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'desktop/recycle.dart';
import 'movefile.dart';
import 'openfile.dart' show videoExts;
import 'thumbs.dart';

const _ch = MethodChannel('hazel/native');

class Native {
  static bool get android => Platform.isAndroid;

  static final _physical = StreamController<String>.broadcast();
  /// 手机实际朝向（landscape / portrait）变化；界面锁着方向，靠它决定要不要自动进出全屏
  static Stream<String> get physical {
    _listen();
    return _physical.stream;
  }

  /// 安卓 / iPhone：现在是不是画中画小窗
  static final pipOn = ValueNotifier<bool>(false);
  static final _pipToggle = StreamController<void>.broadcast();
  /// 小窗上的「播放 / 暂停」被点了
  static Stream<void> get pipToggle {
    _listen();
    return _pipToggle.stream;
  }

  /// 安卓：告诉系统现在离开应用时要不要缩成小窗（armed：当前屏上有片可放；playing：正在放）和画面比例
  /// 小窗上的快进 / 快退（秒，负数是退）
  static final _pipSkip = StreamController<double>.broadcast();
  static Stream<double> get pipSkip => _pipSkip.stream;

  /// iPhone / iPad：播放本来就要顿一下的时刻（拖进度）。原生那边借这个机会把出图换回显卡（见 HGPip.naturalBreak）
  static void pipBreak() {
    if (!Platform.isIOS) return;
    _ch.invokeMethod('pipBreak').catchError((_) {});
  }

  /// iPhone / iPad：发热、耗电的几个数（iosdiag 每分钟记一笔）：cpu 用掉的秒数、up 开机多久、heat 0～3（系统说的热不热）、cpuDraw 是不是在用 CPU 画
  static Future<Map> vitals() async {
    try {
      return await _ch.invokeMethod<Map>('vitals') ?? const {};
    } catch (_) {
      return const {};
    }
  }

  /// iPhone / iPad：小窗的进度条要知道放到哪了、片子多长、几倍速（暂停是 0）
  static Future<void> pipTime(double pos, double dur, double rate) async {
    if (!Platform.isIOS) return;
    try {
      await _ch.invokeMethod('pipTime', {'pos': pos, 'dur': dur, 'rate': rate});
    } catch (_) {}
  }

  static Future<void> setPip({required bool armed, required bool playing, int w = 16, int h = 9}) async {
    if (!android && !Platform.isIOS) return;
    _listen();
    try {
      await _ch.invokeMethod('setPip', {'armed': armed, 'playing': playing, 'w': w, 'h': h});
    } catch (_) {}
  }

  /// 手机：打开系统的分享面板。只送出链接本身——前面带了字，对方（或自己）复制出来贴进地址栏，浏览器就不认；片名只写在面板上。成了返回 true
  static Future<bool> share(String title, String url) async {
    try {
      return await _ch.invokeMethod('share', {'title': title, 'url': url}) == true;
    } catch (_) {
      return false;
    }
  }

  /// 用系统的浏览器打开一个 https 网页。成了返回 true（测试里换掉）
  static Future<bool> Function(String url) openUrl = _openUrl;
  static Future<bool> _openUrl(String url) async {
    if (!url.startsWith('https://')) return false;
    try {
      // Windows 没有自己的原生通道：交给系统的网址处理程序（不经 cmd，网址里的符号不会被它解释）
      if (Platform.isWindows) return (await Process.run('rundll32.exe', ['url.dll,FileProtocolHandler', url])).exitCode == 0;
      if (Platform.isLinux) return (await Process.run('xdg-open', [url])).exitCode == 0;
      return await _ch.invokeMethod('openUrl', {'url': url}) == true;
    } catch (_) {
      return false;
    }
  }

  /// 原生那边想记一笔的（iPhone / iPad 的诊断记录，见 iosdiag.dart）
  static void Function(String line)? diagLog;

  static bool _listening = false;
  static void _listen() {
    if (_listening) return;
    _listening = true;
    _ch.setMethodCallHandler((call) async {
      if (call.method == 'physical') _physical.add('${call.arguments}');
      if (call.method == 'openFile') onOpenFile?.call('${call.arguments}');
      if (call.method == 'pip') pipOn.value = call.arguments == true;
      if (call.method == 'pipToggle') _pipToggle.add(null);
      if (call.method == 'pipSkip') _pipSkip.add((call.arguments as num).toDouble());
      if (call.method == 'cloudFetch') onCloudFetch?.call();
      if (call.method == 'log') diagLog?.call('${call.arguments}');
    });
  }

  /// macOS：访达里「用 Hazel 打开」送来的文件（file:// 地址）；安卓：别的应用「分享」过来的视频（content:// 地址）。先取走启动时攒下的，之后来的随到随送
  static void Function(String uri)? onOpenFile;
  static Future<void> listenOpenFiles(void Function(String uri) f) async {
    if (!Platform.isMacOS && !Platform.isAndroid) return;
    onOpenFile = f;
    _listen();
    try {
      for (final u in (await _ch.invokeMethod<List>('takeOpened')) ?? const []) {
        f('$u');
      }
    } catch (_) {}
  }

  static Future<Map<String, dynamic>> info() async {
    if (android) return Map<String, dynamic>.from(await _ch.invokeMethod('getInfo'));
    final p = await PackageInfo.fromPlatform();
    return {
      'versionCode': int.tryParse(p.buildNumber) ?? 0,
      'versionName': p.version,
      'model': Platform.operatingSystemVersion,
      'sdk': 0,
      'abi': Platform.version.split('"').last.trim(),
    };
  }

  /// 安卓：content:// 地址对应的文件名
  static Future<String?> displayName(String uri) async {
    try {
      return await _ch.invokeMethod<String>('displayName', {'uri': uri});
    } catch (_) {
      return null;
    }
  }

  /// 手机上有没有能列出来的视频库：安卓的媒体库、iPhone / iPad 的「照片」
  static bool hasLibrary = android || Platform.isIOS;

  /// iPhone / iPad：只给了一部分照片的权限（列表里只有选过的那几部）
  static bool partial = false;

  /// iPhone / iPad：没给「照片」权限，列表里只有放进 Hazel 文件夹的
  static bool photosOff = false;

  /// 手机里的全部视频（新的在前）：{id, uri, duration 毫秒}，安卓还有 {name, size, folder}，iPhone 有 {date 毫秒}（名字和大小见 videoCard）。
  /// iPhone 上最前面是 Hazel 自己文件夹里的（doc:///…），exts 是认哪些扩展名。
  /// 没有权限时 ask=true 会弹系统的授权框；用户不给就返回 null
  static Future<List<Map>?> localVideos({bool ask = true, List<String> exts = const []}) async {
    try {
      final r = await _ch.invokeMethod('localVideos', {'ask': ask, 'exts': exts});
      photosOff = r is Map && r['denied'] == true;
      partial = r is Map && r['partial'] == true;
      final l = r is Map ? r['videos'] : r;
      return l is List && !(photosOff && l.isEmpty) ? [for (final v in l) v as Map] : null;
    } catch (_) {
      return null;
    }
  }

  /// 从本机删掉这几个视频，返回真的删掉了的地址（在系统的框里点了取消是空的）；删不了是 null。
  /// 有系统不会问的（见各平台），ask 会被调用一次：返回 false 就不删。测试里换掉
  static Future<List<String>?> Function(List<String> uris, Future<bool> Function() ask) deleteVideos = _deleteVideos;
  static Future<List<String>?> _deleteVideos(List<String> uris, Future<bool> Function() ask) async {
    try {
      if (Platform.isWindows || Platform.isLinux) return await ask() ? await recycle(uris) : const [];
      var r = await _ch.invokeMethod('deleteVideos', {'uris': uris, 'sure': false});
      if (r == 'ask') r = await ask() ? await _ch.invokeMethod('deleteVideos', {'uris': uris, 'sure': true}) : const [];
      return [for (final u in r as List) '$u'];
    } catch (_) {
      return null;
    }
  }

  /// 给一个视频改名（name 带扩展名），返回现在的地址和名字；在系统的框里点了取消是 null。
  /// 有同名的抛 NameTaken，改不了抛别的。测试里换掉
  static Future<(String, String)?> Function(String uri, String name) renameVideo = _renameVideo;
  static Future<(String, String)?> _renameVideo(String uri, String name) async {
    if (android && !uri.startsWith('file:')) {
      final r = await _ch.invokeMethod<Map>('renameVideo', {'uri': uri, 'name': name});
      if (r?['taken'] == true) throw NameTaken();
      return r == null ? null : ('${r['uri']}', '${r['name']}');
    }
    final doc = uri.startsWith('doc:');
    final at = doc ? await videoFile(uri, net: false) : uri;
    final to = await moveFile(File(Uri.parse(at!).toFilePath()), name, videos: videoExts);
    return (doc ? '${await _ch.invokeMethod('docUri', {'path': to.path})}' : to.uri.toString(), name);
  }

  /// 列表里的一行要现取的：thumb 缩略图（JPEG）；iPhone 上还有 name、size，自己文件夹里的还有 duration
  static Future<Map> videoCard(Map v, {bool thumb = true}) async {
    try {
      final uri = '${v['uri']}';
      if (!hasLibrary) {
        // 电脑：只有真文件才有
        final f = uri.startsWith('file:') ? File(Uri.parse(uri).toFilePath()) : null, s = await f?.stat();
        if (s == null || s.type == FileSystemEntityType.notFound) return const {};
        return {'size': s.size, 'thumb': await Thumbs.of(uri, '${s.size} ${s.modified.millisecondsSinceEpoch}')};
      }
      if (android) return {'thumb': await _ch.invokeMethod<Uint8List>('videoThumb', {'id': v['id']}) ?? await Thumbs.of(uri, '${v['size']}')};
      final r = await _ch.invokeMethod<Map>('videoCard', {'uri': uri, 'thumb': thumb}) ?? const {};
      if (!thumb || r['thumb'] != null || !uri.startsWith('doc:')) return r;
      final f = await videoFile(uri, net: false);
      return f == null ? r : {...r, 'thumb': await Thumbs.of(f, '${v['size']}', key: uri)};
    } catch (_) {
      return const {};
    }
  }

  /// iPhone / iPad：只给了一部分照片权限时，再挑几部
  static Future<void> moreVideos() async {
    try {
      await _ch.invokeMethod('moreVideos');
    } catch (_) {}
  }

  /// iPhone / iPad：「照片」里的一部（ph://…）、Hazel 文件夹里的一部（doc:///…）换成能直接打开的文件地址。
  /// 只存在 iCloud 的：net 为真才去下载（等它下完），否则返回 'cloud'。读不了是 null
  static Future<String?> videoFile(String uri, {required bool net}) {
    _listen();
    return _ch.invokeMethod<String>('videoFile', {'uri': uri, 'net': net});
  }

  /// iPhone / iPad：开始从 iCloud 下载了
  static void Function()? onCloudFetch;

  /// 手机：系统文件选择器里挑一个视频，返回能打开的地址（安卓 content://，iPhone file:// 或 doc:///）；取消了是 null。
  /// iPhone 上 exts 是哪些扩展名可以选；选了还在网盘里的，等它下完才回来（等得久会叫一声 onCloudFetch）
  static Future<String?> pickVideo([List<String> exts = const []]) {
    if (Platform.isIOS) _listen();
    return _ch.invokeMethod<String>('pickVideo', {'exts': exts});
  }

  /// 安卓：系统文件选择器里挑一个字幕文件，抄到缓存目录（文字类的转成 UTF-8），返回路径；取消了是 null
  static Future<String?> pickSubtitle() => _ch.invokeMethod<String>('pickSubtitle');

  static Future<void> install(String path) => _ch.invokeMethod('install', {'path': path});
  static Future<void> openInstallSettings() => _ch.invokeMethod('openInstallSettings');

  static Future<Map<String, dynamic>?> exitInfo() async =>
      android ? Map<String, dynamic>.from(await _ch.invokeMethod('exitInfo')) : null;
  static Future<void> ackExitInfo(int newest) => _ch.invokeMethod('ackExitInfo', {'newest': newest});

  /// 平板（最窄的一边够 600）：整个界面跟着机器转，不锁方向；手机的界面锁竖屏，只有全屏播放横过来
  static final bool tablet = () {
    if (!android && !Platform.isIOS) return false;
    final v = PlatformDispatcher.instance.views.firstOrNull;
    return v != null && v.display.size.shortestSide / v.display.devicePixelRatio >= 600;
  }();

  /// landscape / portrait / auto
  static Future<void> orientation(String mode) async {
    if (tablet) mode = 'auto';
    if (Platform.isIOS) {
      // 引擎会自己调 requestGeometryUpdate 转过去
      return SystemChrome.setPreferredOrientations(switch (mode) {
        'landscape' => [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight],
        // 倒着拿也算竖屏：iPad 没有上下之分（iPhone 的清单里没有「倒竖屏」，系统不会转过去）
        'portrait' => [DeviceOrientation.portraitUp, DeviceOrientation.portraitDown],
        _ => DeviceOrientation.values,
      });
    }
    return _quiet('orientation', {'mode': mode});
  }

  static Future<void> vibrate([int ms = 20]) async {
    if (Platform.isIOS) return HapticFeedback.lightImpact();
    return _quiet('vibrate', {'ms': ms});
  }

  /// 锦上添花的调用（震动、转屏）：失败了也不影响使用，别抛出去
  static Future<void> _quiet(String method, Map args) async {
    if (!android) return;
    try {
      await _ch.invokeMethod(method, args);
    } catch (_) {}
  }
}
