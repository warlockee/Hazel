// 测速用：把 App 里的本机代理（lib/netproxy.dart）单独跑起来。
//   dart compile exe tool/proxy_cli.dart -o proxy_cli；proxy_cli <播放地址> [--prefetch [--resume=秒] | --cold] [--open-at=秒] [--ffmpeg7] [--trace] [--no-burst] [--near=毫秒]
// 输出一行「URL <本机地址>」；带 --prefetch 时先把片头取回来（--resume：连同续播落点那一段），取完再输出一行「READY」。
// --open-at=秒：这次打开是续播（没提前取）。App 打开播放器的同时会把续播位置告诉代理，这里在播放器头一个请求到的那一刻告诉它。
import 'dart:io';
import 'package:hazel/netproxy.dart';

Future<void> main(List<String> a) async {
  final p = MediaProxy.i;
  // --ffmpeg7：播放器是 FFmpeg 7 以上（算时长只读末尾 50KB），和 mpv_backend 里的判断对应
  if (a.contains('--ffmpeg7')) MediaProxy.tailBytes = 64 * 1024;
  // --trace：把每个关键时刻（请求到达、上游响应、交出去多少字节）连同毫秒时间打到标准错误
  if (a.contains('--trace')) {
    MediaProxy.trace = (w) => stderr.writeln('TRACE ${DateTime.now().microsecondsSinceEpoch / 1000} $w');
  }
  // --no-burst：不分块取（所有地址都照老办法一路取），对比试验用
  if (a.contains('--no-burst')) MediaProxy.pull = false;
  // --slack=N：在途上限的余量（毫秒），调参试验用；--near=N：一个来回不到 N 毫秒的服务器不分块取（0 = 再近也分块取，试验用）
  for (final x in a) {
    if (x.startsWith('--slack=')) MediaProxy.slackMs = int.parse(x.substring(8));
    if (x.startsWith('--near=')) MediaProxy.nearRtt = int.parse(x.substring(7));
  }
  // --open-at=秒：播放器头一个请求到的时候，把续播位置告诉代理（和 App 的 feed.dart 里打开时那一下对应）
  final openAt = a.where((x) => x.startsWith('--open-at=')).map((x) => double.parse(x.substring(10))).firstOrNull ?? 0;
  if (openAt > 0) {
    final inner = MediaProxy.trace;
    var told = false;
    MediaProxy.trace = (w) {
      inner?.call(w);
      if (!told && w.startsWith('req ')) {
        told = true;
        p.prefetch(a[0], at: openAt);
      }
    };
  }
  await p.start();
  // --cold：第一次连这台服务器（播一个陌生地址的文件），连接没有热过
  if (!a.contains('--cold')) p.warm(a[0]);
  stdout.writeln('URL ${p.wrap(a[0])}');
  if (a.contains('--prefetch')) {
    // --resume=秒：这部片上次看到这里（手指按下时 App 会把这个位置一起告诉代理）
    final at = a.where((x) => x.startsWith('--resume=')).map((x) => double.parse(x.substring(9))).firstOrNull ?? 0;
    p.prefetch(a[0], at: at);
    await Future<void>.delayed(Duration(milliseconds: at > 0 ? 3000 : 1500));
  } else if (!a.contains('--cold')) {
    // 连接先热好（App 里连着服务端浏览片库时本来就是热的）
    await Future<void>.delayed(const Duration(milliseconds: 500));
  }
  stdout.writeln('READY');
  await stdout.flush();
}
