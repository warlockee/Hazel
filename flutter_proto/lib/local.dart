// 本机视频页：没连服务器时它就是首屏（main.dart 的 Landing），连着服务器时从「我的」进来。
// - 安卓：列出系统媒体库里的全部视频（要「读取视频」权限），带缩略图、片长、大小、看到哪了；点一行就播
// - 其它平台没有统一的媒体库：一个「打开视频文件」按钮 + 最近播放（桌面；iPhone 上文件的访问权留不住，不列）
// 播放走 openfile.dart，不经服务器。
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'desktop/theme.dart';
import 'logo.dart';
import 'native.dart';
import 'openfile.dart';
import 'store.dart';

class LocalHome extends StatefulWidget {
  const LocalHome({super.key, this.onConnect, this.embedded = false, this.bottomInset = 0});
  /// 作为主界面的一个标签页：没有返回键，底下给标签栏留位置
  final bool embedded;
  final double bottomInset;
  /// 首屏上才有：去输连接码。从「我的」进来时是 null（那时显示返回键）
  final VoidCallback? onConnect;
  @override
  State<LocalHome> createState() => _LocalHomeState();
}

class _LocalHomeState extends State<LocalHome> with WidgetsBindingObserver {
  List<Map>? videos;
  bool denied = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // 从别的应用回来（可能刚拍了 / 下了新视频，或者去设置里给了权限）
  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed && (videos != null || denied)) _load(ask: false);
  }

  Future<void> _load({bool ask = true}) async {
    if (!Platform.isAndroid) return;
    final v = await Native.localVideos(ask: ask);
    if (!mounted) return;
    setState(() {
      denied = v == null;
      if (v != null) videos = v;
    });
  }

  Future<void> _play(String uri) async {
    await OpenFile.open(uri);
    if (mounted) setState(() {}); // 回来后进度条要更新
  }

  @override
  Widget build(BuildContext context) {
    final hint = Theme.of(context).hintColor;
    final recent = isDesktop ? Store.i.locals : const <LocalHist>[];
    final vs = videos;
    return Scaffold(
      appBar: widget.onConnect == null ? AppBar(title: const Text('本机视频'), automaticallyImplyLeading: !widget.embedded) : null,
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: _load,
          child: ListView(padding: EdgeInsets.fromLTRB(16, 12, 16, 32 + widget.bottomInset), children: [
            if (widget.onConnect != null) ...[
              Row(children: [
                const HazelLockup(size: 40),
                const Spacer(),
                FilledButton.tonalIcon(onPressed: widget.onConnect, icon: const Icon(Icons.dns_outlined, size: 18), label: const Text('连接服务器')),
              ]),
              const SizedBox(height: 20),
            ],
            Row(children: [
              if (widget.onConnect != null) const Text('本机视频', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
              const Spacer(),
              TextButton.icon(onPressed: () => OpenFile.prompt(context), icon: const Icon(Icons.folder_open_rounded, size: 18), label: const Text('打开文件或网址')),
            ]),
            const SizedBox(height: 4),
            if (Platform.isAndroid) ...[
              if (denied)
                _empty(hint, '要先允许 Hazel 读取这台设备上的视频，才能把它们列在这里。', '允许读取视频', _load)
              else if (vs == null)
                const Padding(padding: EdgeInsets.only(top: 80), child: Center(child: CircularProgressIndicator()))
              else if (vs.isEmpty)
                _empty(hint, '这台设备上还没有视频。', '打开文件或网址', () => OpenFile.prompt(context))
              else
                for (final v in vs) _Row(key: ValueKey(v['uri']), v: v, onTap: () => _play('${v['uri']}')),
            ] else ...[
              const SizedBox(height: 24),
              Center(
                child: FilledButton.icon(
                  onPressed: OpenFile.pick,
                  style: FilledButton.styleFrom(minimumSize: const Size(240, 52)),
                  icon: const Icon(Icons.play_circle_outline_rounded),
                  label: const Text('打开视频文件…'),
                ),
              ),
              const SizedBox(height: 8),
              Center(child: Text(isDesktop ? '也可以在文件上点右键，用 Hazel 打开' : '也可以在「文件」里选 Hazel 打开', style: TextStyle(color: hint, fontSize: 13))),
              if (recent.isNotEmpty) ...[
                const SizedBox(height: 28),
                const Text('最近播放', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                const SizedBox(height: 4),
                for (final h in recent)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.movie_outlined),
                    title: Text(h.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: h.t > 0 && h.dur > 0 ? Text('看到 ${_clock(h.t)} / ${_clock(h.dur)}') : null,
                    onTap: () => _play(h.uri),
                  ),
              ],
            ],
          ]),
        ),
      ),
    );
  }

  Widget _empty(Color hint, String text, String action, VoidCallback onTap) => Padding(
        padding: const EdgeInsets.only(top: 64),
        child: Column(children: [
          Icon(Icons.video_library_outlined, size: 48, color: hint),
          const SizedBox(height: 12),
          Text(text, textAlign: TextAlign.center, style: TextStyle(color: hint, height: 1.5)),
          const SizedBox(height: 16),
          FilledButton(onPressed: onTap, child: Text(action)),
        ]),
      );
}

String _clock(num sec) {
  final t = sec.round(), h = t ~/ 3600, m = (t % 3600) ~/ 60, s = t % 60;
  String two(int n) => n.toString().padLeft(2, '0');
  return h > 0 ? '$h:${two(m)}:${two(s)}' : '$m:${two(s)}';
}

String _size(num b) => b >= 1 << 30 ? '${(b / (1 << 30)).toStringAsFixed(1)} GB' : '${(b / (1 << 20)).toStringAsFixed(0)} MB';

/// 缩略图按视频 id 记在内存里（最多 300 张），列表来回滚不用重取
final _thumbs = <int, Future<Uint8List?>>{};

class _Row extends StatelessWidget {
  const _Row({super.key, required this.v, required this.onTap});
  final Map v;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final id = (v['id'] as num).toInt();
    final dur = ((v['duration'] as num?) ?? 0) / 1000;
    final at = Store.i.localAt('${v['uri']}');
    if (_thumbs.length > 300) _thumbs.remove(_thumbs.keys.first);
    final thumb = _thumbs.putIfAbsent(id, () => Native.videoThumb(id));
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: SizedBox(
              width: 132,
              height: 74,
              child: Stack(fit: StackFit.expand, children: [
                ColoredBox(color: cs.surfaceContainerHighest),
                FutureBuilder<Uint8List?>(
                  future: thumb,
                  builder: (_, s) => s.data == null
                      ? Icon(Icons.movie_outlined, color: cs.onSurfaceVariant)
                      : Image.memory(s.data!, fit: BoxFit.cover, gaplessPlayback: true),
                ),
                if (dur > 0)
                  Positioned(
                    right: 4,
                    bottom: 5,
                    child: DecoratedBox(
                      decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.65), borderRadius: BorderRadius.circular(4)),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                        child: Text(_clock(dur), style: const TextStyle(color: Colors.white, fontSize: 11)),
                      ),
                    ),
                  ),
                if (at > 0 && dur > 0)
                  Align(alignment: Alignment.bottomCenter, child: LinearProgressIndicator(value: (at / dur).clamp(0.0, 1.0), minHeight: 3, backgroundColor: Colors.black38)),
              ]),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${v['name'] ?? ''}', maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15, height: 1.3)),
              const SizedBox(height: 4),
              Text([_size((v['size'] as num?) ?? 0), if ('${v['folder'] ?? ''}'.isNotEmpty) '${v['folder']}'].join(' · '),
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: Theme.of(context).hintColor, fontSize: 12)),
            ]),
          ),
        ]),
      ),
    );
  }
}
