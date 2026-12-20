// 开源许可页里 Flutter 自己看不见的那部分。
// Dart 包的许可 Flutter 会自动收；App 里另带的原生库（播放内核 libmpv 里的 mpv、FFmpeg 等，网络内核里的 Go 模块）不在其中，
// 它们的许可文本在 assets/licenses/（scripts/licenses.py 按编译脚本里的版本从各库源码里原样取的），这里登记进许可页。
// 目录里有什么就列什么：每个文件第一行是条目名，其余是正文。
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

const _dir = 'assets/licenses/';

/// 要在 WidgetsFlutterBinding.ensureInitialized() 之前调：许可页把最先登记的那一条（00-hazel.txt，App 自己的说明）排在最前面。
void registerNativeLicenses() => LicenseRegistry.addLicense(nativeLicenses);

Stream<LicenseEntry> nativeLicenses() async* {
  final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
  for (final path in manifest.listAssets().where((p) => p.startsWith(_dir)).toList()..sort()) {
    final text = await rootBundle.loadString(path);
    final cut = text.indexOf('\n');
    yield LicenseEntryWithLineBreaks([text.substring(0, cut).trim()], text.substring(cut + 1).trim());
  }
}
