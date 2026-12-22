// 字幕：服务端生成（ffmpeg 抽音频 → whisper 识别 → 翻译成中文），也会读视频旁边的同名 .srt。
// 客户端只负责：查状态 / 发起 / 取消 / 删除、轮询进度、按播放时间显示。接口都在 <server>/k/<会话>/sub/…
import 'dart:async';

import 'package:flutter/material.dart';

import 'api.dart';
import 'brand.dart';
import 'desktop/theme.dart';
import 'store.dart';
import 'ui.dart';
import 'lang.dart';

List<(String, String)> get subLangs => [
  ('auto', L.langAuto), ('ja', L.langJa), ('es', L.langEs), ('en', L.langEn), ('ko', L.langKo),
  ('fr', L.langFr), ('de', L.langDe), ('ru', L.langRu), ('pt', L.langPt), ('it', L.langIt),
];
String langName(String? c) => subLangs.where((l) => l.$1 == c).firstOrNull?.$2 ?? (c ?? '');
Map<String, String> get _stageName => {'queued': L.stageQueued, 'extract': L.stageExtract, 'transcribe': L.stageTranscribe, 'translate': L.stageTranslate};

class Cue {
  Cue(this.s, this.e, this.t, this.z);
  final double s, e;
  final String t;
  final String? z;
}

/// 一部片（一集）的字幕状态。只给当前这一屏建；离开就 dispose。
class Subs extends ChangeNotifier {
  Subs(this.api, this.id, this.ep, {this.onToast}) {
    _init();
  }
  final Api api;
  final int id, ep;
  final void Function(String)? onToast;

  /// 每台服务器查一次：null = 不支持字幕（接口失败），整个字幕入口隐藏
  static final _caps = <String, Future<Map?>>{};
  Map? caps;
  Map status = const {'state': 'idle'};
  List<Cue> cues = const [];
  String language = '';
  bool translated = false;
  Timer? _poll;
  bool _disposed = false;

  String get state => '${status['state'] ?? 'idle'}';
  bool get ready => state == 'done' && cues.isNotEmpty;
  bool get busy => state == 'queued' || state == 'running';

  Future<void> _init() async {
    caps = await _caps.putIfAbsent(api.server, () async {
      try {
        return await api.keyedGet('/sub/capabilities', timeout: const Duration(seconds: 10)) as Map;
      } catch (_) {
        _caps.remove(api.server); // 下次再试
        return null;
      }
    });
    if (_disposed || caps == null) return;
    notifyListeners();
    await _refresh(first: true);
  }

  Future<void> _refresh({bool first = false}) async {
    try {
      final s = await api.keyedGet('/sub/$id/$ep/status') as Map;
      if (_disposed) return;
      final was = state;
      status = s;
      if (state == 'done' && (was != 'done' || cues.isEmpty)) {
        await _loadCues();
        if (!first && was != 'done') onToast?.call(cues.isEmpty ? L.subNoSpeech : L.subReady);
      }
      _poll?.cancel();
      if (busy) _poll = Timer(const Duration(milliseconds: 1500), _refresh);
      if (!_disposed) notifyListeners();
    } catch (_) {
      if (busy && !_disposed) _poll = Timer(const Duration(seconds: 3), _refresh);
    }
  }

  Future<void> _loadCues() async {
    final d = await api.keyedGet('/sub/$id/$ep/cues.json?v=${Uri.encodeQueryComponent('${status['version'] ?? ''}')}') as Map;
    language = '${d['language'] ?? status['language'] ?? ''}';
    translated = d['translated'] == true;
    cues = [
      for (final c in (d['cues'] as List? ?? const []))
        Cue((c['s'] as num).toDouble(), (c['e'] as num).toDouble(), '${c['t'] ?? ''}', c['z'] as String?)
    ];
  }

  Future<void> start(String lang, {bool force = false}) async {
    status = await api.keyedGet('/sub/$id/$ep/start?lang=$lang${force ? '&force=1' : ''}') as Map;
    if (force) cues = const [];
    notifyListeners();
    _poll?.cancel();
    _poll = Timer(const Duration(milliseconds: 800), _refresh);
  }

  Future<void> cancel() async {
    await api.keyedGet('/sub/$id/$ep/cancel');
    await _refresh();
  }

  Future<void> remove() async {
    await api.keyedGet('/sub/$id/$ep/remove');
    cues = const [];
    await _refresh();
  }

  /// 当前时刻该显示哪一条（二分 + 往回看 3 条，相邻字幕可能重叠）
  Cue? at(double t) {
    var lo = 0, hi = cues.length - 1, found = -1;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      if (cues[mid].s <= t) {
        found = mid;
        lo = mid + 1;
      } else {
        hi = mid - 1;
      }
    }
    for (var i = found; i >= 0 && i > found - 3; i--) {
      if (t >= cues[i].s && t <= cues[i].e + 0.15) return cues[i];
    }
    return null;
  }

  @override
  void dispose() {
    _disposed = true;
    _poll?.cancel();
    super.dispose();
  }
}

/// 这条字幕在当前模式下显示什么：主行 + 副行（仅双语）
(String, String?) cueLines(Cue c, SubMode m, bool translated) {
  if (m == SubMode.off) return ('', null);
  final z = c.z;
  if (!translated || z == null || z.isEmpty) return (c.t, null);
  return switch (m) { SubMode.orig => (c.t, null), SubMode.zh => (z, null), _ => (z, c.t) };
}

class SubtitleText extends StatelessWidget {
  const SubtitleText({super.key, required this.cue, required this.mode, required this.translated, required this.big});
  final Cue? cue;
  final SubMode mode;
  final bool translated, big;

  static const _shadow = [Shadow(blurRadius: 4), Shadow(blurRadius: 8), Shadow(offset: Offset(0, 1), blurRadius: 2)];

  @override
  Widget build(BuildContext context) {
    final c = cue;
    if (c == null || mode == SubMode.off) return const SizedBox.shrink();
    final (main, sub) = cueLines(c, mode, translated);
    if (main.isEmpty) return const SizedBox.shrink();
    // 按长边算：横过来全屏时字不会比竖屏还小
    final sz = MediaQuery.sizeOf(context);
    final size = ((sz.height > sz.width ? sz.height : sz.width) * 0.027).clamp(15.0, big ? 30.0 : 24.0);
    return IgnorePointer(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(main, textAlign: TextAlign.center, style: TextStyle(color: Colors.white, fontSize: size, fontWeight: FontWeight.w600, height: 1.3, shadows: _shadow)),
          if (sub != null && sub.isNotEmpty)
            Text(sub, textAlign: TextAlign.center, style: TextStyle(color: Colors.white.withValues(alpha: 0.8), fontSize: size * 0.72, height: 1.3, shadows: _shadow)),
        ]),
      ),
    );
  }
}

/// 字幕菜单（底部弹出）：已生成 → 选显示模式 / 重新生成 / 删除；生成中 → 进度、取消；没有 → 选语言、生成
String subModeName(SubMode m) => switch (m) { SubMode.off => L.off, SubMode.both => L.subBoth, SubMode.zh => L.subChinese, SubMode.orig => L.subOriginal };

Future<void> showSubtitleMenu(BuildContext context, Subs subs) => showModalBottomSheet(
      context: context,
      constraints: isDesktop ? const BoxConstraints(maxWidth: 520) : null,
      backgroundColor: Brand.wood,
      isScrollControlled: true,
      builder: (_) => Theme(data: darkTheme, child: _SubMenu(subs: subs)),
    );

class _SubMenu extends StatefulWidget {
  const _SubMenu({required this.subs});
  final Subs subs;
  @override
  State<_SubMenu> createState() => _SubMenuState();
}

class _SubMenuState extends State<_SubMenu> {
  String lang = 'auto';
  bool regen = false, acting = false;
  String? err;

  Future<void> act(Future<void> Function() f) async {
    setState(() {
      acting = true;
      err = null;
    });
    try {
      await f();
    } catch (e) {
      err = '$e';
    }
    if (mounted) setState(() => acting = false);
  }

  Widget chip(String label, bool on, VoidCallback? tap) => Padding(
        padding: const EdgeInsets.only(right: 8, bottom: 8),
        child: ChoiceChip(label: Text(label), selected: on, onSelected: tap == null ? null : (_) => tap()),
      );

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([widget.subs, Store.i]),
      builder: (context, _) {
        final s = widget.subs, st = Store.i;
        final caps = s.caps ?? const {};
        final List<Widget> body;
        if (s.busy) {
          final p = ((s.status['progress'] as num?) ?? 0).toDouble();
          final q = (s.status['queued'] as num?)?.toInt() ?? 0;
          body = [
            Text('${_stageName['${s.status['stage'] ?? 'queued'}'] ?? s.status['message'] ?? ''}'
                '${s.state == 'queued' && q > 1 ? L.subAhead(q - 1) : ''}'),
            const SizedBox(height: 10),
            LinearProgressIndicator(value: s.state == 'queued' ? null : p.clamp(0, 1)),
            const SizedBox(height: 8),
            Text('${s.status['language'] != null && '${s.status['language']}'.isNotEmpty ? L.subDetected(langName('${s.status['language']}')) : ''}${L.subKeepWatching}',
                style: const TextStyle(color: Colors.white54, fontSize: 12)),
            const SizedBox(height: 8),
            Align(alignment: Alignment.centerRight, child: TextButton(onPressed: acting ? null : () => act(s.cancel), child: Text(L.subCancel))),
          ];
        } else if (s.state == 'done' && !regen) {
          body = [
            Wrap(children: [
              for (final (m, label) in [(SubMode.off, L.off), (SubMode.zh, L.subChinese), (SubMode.orig, L.subOriginal), (SubMode.both, L.subBoth)])
                chip(label, st.subMode == m, (!s.translated && (m == SubMode.zh || m == SubMode.both)) ? null : () {
                  st.setSubMode(m);
                  Navigator.pop(context);
                }),
            ]),
            Text('${caps['asr'] == true && s.language.isNotEmpty ? L.subDetected(langName(s.language)) : ''}${L.subLines(s.cues.length)}${s.translated ? '' : ' ${L.subOrigOnly}'}',
                style: const TextStyle(color: Colors.white54, fontSize: 12)),
            const SizedBox(height: 8),
            Row(mainAxisAlignment: MainAxisAlignment.end, children: [
              if (caps['asr'] == true) TextButton(onPressed: () => setState(() => regen = true), child: Text(L.subRegenEllipsis)),
              TextButton(onPressed: acting ? null : () => act(s.remove), child: Text(L.subDelete)),
            ]),
          ];
        } else if (caps['asr'] != true) {
          body = [
            Text(L.subUnavailable, style: const TextStyle(color: Colors.white70)),
            const SizedBox(height: 6),
            Text(L.subSrtTip, style: TextStyle(color: Colors.white54, fontSize: 12)),
          ];
        } else {
          body = [
            if (s.state == 'error') Text(L.subLastFailed('${s.status['message'] ?? ''}'), style: const TextStyle(color: Colors.orangeAccent)),
            Text(L.subWhichLang, style: TextStyle(color: Colors.white70)),
            const SizedBox(height: 8),
            Wrap(children: [for (final (c, n) in subLangs) chip(n, lang == c, () => setState(() => lang = c))]),
            if (lang == 'auto')
              Text(L.subLangTip, style: TextStyle(color: Colors.white54, fontSize: 12)),
            const SizedBox(height: 8),
            Row(mainAxisAlignment: MainAxisAlignment.end, children: [
              if (regen) TextButton(onPressed: () => setState(() => regen = false), child: Text(L.back)),
              FilledButton(
                onPressed: acting ? null : () => act(() async {
                  await s.start(lang, force: s.state == 'done');
                  regen = false;
                }),
                child: Text(regen ? L.subRegen : L.subGenerate),
              ),
            ]),
          ];
        }
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(L.subtitles, style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
              const SizedBox(height: 12),
              ...body,
              if (err != null) Text(err!, style: const TextStyle(color: Colors.orangeAccent)),
            ]),
          ),
        );
      },
    );
  }
}
