// 测速用：把 App 里的本机代理（lib/netproxy.dart）单独跑起来。
//   dart compile exe tool/proxy_cli.dart -o proxy_cli；proxy_cli <播放地址> [--prefetch]
// 输出一行「URL <本机地址>」；带 --prefetch 时先把片头取回来，取完再输出一行「READY」。
import 'dart:io';
import 'package:hazel/netproxy.dart';

Future<void> main(List<String> a) async {
  final p = MediaProxy.i;
  await p.start();
  p.warm(a[0]);
  stdout.writeln('URL ${p.wrap(a[0])}');
  if (a.contains('--prefetch')) {
    p.prefetch(a[0]);
    await Future<void>.delayed(const Duration(milliseconds: 1500));
    stdout.writeln('READY');
  } else {
    // 连接先热好（App 里连着服务端浏览片库时本来就是热的）
    await Future<void>.delayed(const Duration(milliseconds: 500));
    stdout.writeln('READY');
  }
  await stdout.flush();
}
