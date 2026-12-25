import 'package:flutter_test/flutter_test.dart';
import 'package:hazel/api.dart';
import 'package:hazel/openfile.dart';

void main() {
  test('Windows 命令行来的路径变成 file:// 地址', () {
    expect(OpenFile.normalize(r'file:C:\片 库\a b.mkv', windows: true), 'file:///C:/%E7%89%87%20%E5%BA%93/a%20b.mkv');
    expect(OpenFile.normalize(r'file:\\nas\share\a.ts', windows: true), 'file://nas/share/a.ts');
    expect(Uri.parse(OpenFile.normalize(r'file:C:\片 库\a b.mkv', windows: true)).toFilePath(windows: true), r'C:\片 库\a b.mkv');
  });
  test('其它地址原样', () {
    expect(OpenFile.normalize(' content://media/external/video/media/12 '), 'content://media/external/video/media/12');
    expect(OpenFile.normalize('file:///sdcard/a.mkv'), 'file:///sdcard/a.mkv');
    expect(OpenFile.normalize('https://example.com/a.mp4'), 'https://example.com/a.mp4');
  });
  test('认得出是文件还是网址', () {
    expect(OpenFile.isFile('content://x/1'), true);
    expect(OpenFile.isFile(r'file:C:\a.mkv'), true);
    expect(OpenFile.isFile('hazel://connect?c=ABCD'), false);
    expect(OpenFile.isUrl('HTTPS://example.com/a.mp4'), true);
    // iPhone：「照片」里的、Hazel 文件夹里的，打开时才换成真地址
    expect([for (final l in ['ph://A/L0/001', 'doc:///a.mkv', 'file:///a.mkv']) (OpenFile.isFile(l), OpenFile.isHeld(l))], [(true, true), (true, true), (true, false)]);
  });
  test('本地片源的 id 是负数，不会和片库里的撞', () {
    final f = Film.local('file:///a.mkv', 'a.mkv');
    expect(f.id < 0, true);
    expect(f.local, true);
  });
}
