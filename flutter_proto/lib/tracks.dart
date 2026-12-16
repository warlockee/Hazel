// 文件里自带的音轨和字幕：选哪一条。和「字幕」菜单（服务端生成的字幕）是两回事。
import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart' show SubtitleTrack;

import 'brand.dart';
import 'desktop/theme.dart';
import 'feed.dart' show Slot;
import 'lang.dart';
import 'subtitles.dart' show Cue, SubtitleText;
import 'store.dart' show SubMode;
import 'ui.dart';

String _lang(String? c) {
  if (c == null || c.isEmpty || c == 'und') return '';
  try {
    return const {
          'chi': '中文', 'zho': '中文', 'zh': '中文', 'eng': 'English', 'en': 'English', 'jpn': '日本語', 'ja': '日本語', 'kor': '한국어', 'ko': '한국어',
          'fre': 'Français', 'fra': 'Français', 'ger': 'Deutsch', 'deu': 'Deutsch', 'spa': 'Español', 'rus': 'Русский', 'ita': 'Italiano', 'por': 'Português',
        }[c.toLowerCase()] ??
        c;
  } catch (_) {
    return c;
  }
}

String _label(int n, String? title, String? lang, List<String?> extra) {
  final parts = <String>[
    if (title != null && title.isNotEmpty) title,
    if (_lang(lang).isNotEmpty) _lang(lang),
    for (final e in extra) if (e != null && e.isNotEmpty) e,
  ];
  return parts.isEmpty ? '#$n' : parts.join(' · ');
}

Future<void> showTrackMenu(BuildContext context, Slot slot) => showModalBottomSheet(
      context: context,
      constraints: isDesktop ? const BoxConstraints(maxWidth: 520) : null,
      backgroundColor: Brand.wood,
      isScrollControlled: true,
      builder: (_) => Theme(data: darkTheme, child: _TrackMenu(slot: slot)),
    );

class _TrackMenu extends StatelessWidget {
  const _TrackMenu({required this.slot});
  final Slot slot;

  Widget _row(String text, bool on, VoidCallback tap) => ListTile(
        dense: true,
        title: Text(text, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: on ? Brand.kernel : Colors.white, fontWeight: on ? FontWeight.w600 : FontWeight.w400)),
        trailing: on ? const Icon(Icons.check_rounded, color: Brand.kernel, size: 20) : null,
        onTap: tap,
      );

  Widget _head(String t) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
        child: Text(t, style: const TextStyle(color: Colors.white54, fontSize: 12, fontWeight: FontWeight.w600)),
      );

  @override
  Widget build(BuildContext context) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.7),
          child: ListenableBuilder(
            listenable: slot,
            builder: (_, _) => ListView(shrinkWrap: true, padding: const EdgeInsets.only(bottom: 12), children: [
              if (slot.audioTracks.length > 1) ...[
                _head(L.audioTracks),
                for (final (i, t) in slot.audioTracks.indexed)
                  _row(
                    _label(i + 1, t.title, t.language, [t.codec?.toUpperCase(), if (t.channels?.startsWith('unknown') != true) t.channels, if (t.isDefault == true) L.trackDefault]),
                    t.id == slot.aid,
                    () => slot.setAudioTrack(t.id),
                  ),
              ],
              if (slot.subTracks.isNotEmpty) ...[
                _head(L.embeddedSubs),
                _row(L.trackOff, slot.sid == 'no' || slot.sid.isEmpty, () => slot.setSubTrack('no')),
                for (final (i, SubtitleTrack t) in slot.subTracks.indexed)
                  _row(
                    _label(i + 1, t.title, t.language, [if (Slot.isBitmapSub(t)) L.trackImageSub, if (t.isDefault == true) L.trackDefault]),
                    t.id == slot.sid,
                    () => slot.setSubTrack(t.id),
                  ),
              ],
            ]),
          ),
        ),
      );
}

/// 内嵌字幕当前这一句
class EmbeddedSubLine extends StatelessWidget {
  const EmbeddedSubLine({super.key, required this.slot, required this.big});
  final Slot slot;
  final bool big;
  @override
  Widget build(BuildContext context) => ValueListenableBuilder<String>(
        valueListenable: slot.embSub,
        builder: (_, t, _) => t.isEmpty ? const SizedBox.shrink() : SubtitleText(cue: Cue(0, 0, t, null), mode: SubMode.orig, translated: false, big: big),
      );
}
