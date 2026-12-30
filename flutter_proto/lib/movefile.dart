// 给一个真文件改名（电脑上的，和 iPhone 上 Hazel 文件夹里的），旁边跟着它的字幕一起改——
// 播放时字幕是按名字认的（片名.srt、片名.zh.ass），只改视频就对不上了。
import 'dart:io';

/// 这个文件夹里已经有叫这个名字的了
class NameTaken implements Exception {}

const _subs = {'srt', 'ass', 'ssa', 'vtt', 'sub', 'idx', 'sup', 'smi', 'lrc'};
String _base(String n) => n.contains('.') ? n.substring(0, n.lastIndexOf('.')) : n;

/// 安卓的存储卡上只改大小写不起作用（回说成了，名字没变）：借一个别的名字过一下；第二步没成就改回去
Future<File> _move(File from, File to) async {
  if (!Platform.isAndroid || from.path.toLowerCase() != to.path.toLowerCase()) return from.rename(to.path);
  final mid = await from.rename('${to.path}~');
  try {
    return await mid.rename(to.path);
  } catch (_) {
    await mid.rename(from.path);
    rethrow;
  }
}

/// 返回改好以后的文件
Future<File> moveFile(File from, String name, {required Iterable<String> videos}) async {
  final dir = from.parent, old = from.uri.pathSegments.last;
  File at(String n) => File('${dir.path}${Platform.pathSeparator}$n');
  // 只改大小写时，不分大小写的盘上「新名字」就是它自己
  Future<bool> free(File f, File self) async => !await f.exists() || await FileSystemEntity.identical(f.path, self.path);
  if (!await free(at(name), from)) throw NameTaken();
  final subs = <(File, String)>[];
  try {
    final names = [await for (final e in dir.list(followLinks: false)) if (e is File) e.uri.pathSegments.last];
    final films = {for (final n in names) if (n != old && videos.contains(n.split('.').last.toLowerCase())) _base(n)};
    final base = _base(old);
    for (final n in names) {
      if (!n.startsWith('$base.') || !_subs.contains(n.split('.').last.toLowerCase())) continue;
      // 也是别的片子的字幕（同名不同格式、或者名字更长的那部）：不动
      if (films.any((f) => f.length >= base.length && n.startsWith('$f.'))) continue;
      subs.add((at(n), '${_base(name)}${n.substring(base.length)}'));
    }
  } catch (_) {} // 文件夹列不出来：只改视频
  final to = await _move(from, at(name));
  for (final (f, n) in subs) {
    try {
      if (await free(at(n), f)) await _move(f, at(n));
    } catch (_) {}
  }
  return to;
}
