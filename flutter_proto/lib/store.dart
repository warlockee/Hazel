// 本地状态：登录、收藏、观看历史、搜索历史、待播队列、设置。存在 SharedPreferences（一个 JSON），改动后合并写入。
import 'dart:async';
import 'dart:io';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'desktop/mpv_backend.dart' show playStatsOn;
import 'invite.dart';

class Hist {
  Hist(this.id, this.ep, this.t, this.dur, this.at);
  final int id, ep;
  final double t, dur;
  final int at;
  bool get finished => dur > 0 && t >= dur - 3;
  Map<String, dynamic> toJson() => {'id': id, 'ep': ep, 't': t, 'dur': dur, 'at': at};
  static Hist? fromJson(dynamic j) {
    if (j is! Map || j['id'] is! num) return null;
    return Hist((j['id'] as num).toInt(), (j['ep'] as num?)?.toInt() ?? 1, (j['t'] as num?)?.toDouble() ?? 0,
        (j['dur'] as num?)?.toDouble() ?? 0, (j['at'] as num?)?.toInt() ?? 0);
  }
}

class LocalHist {
  LocalHist(this.uri, this.title, this.t, this.dur);
  final String uri, title;
  final double t, dur;
}

/// 字幕显示：关 / 中文 / 原文 / 双语
enum SubMode { off, zh, orig, both }

class Store extends ChangeNotifier {
  Store._();
  static final Store i = Store._();

  late SharedPreferences _p;

  // 登录
  String server = defaultServer;
  String? token;
  String name = '';
  bool isAdmin = false;
  /// 会话失效后回到输码页时显示的提示
  String? gateNotice;
  /// 点邀请链接打开 App 时带进来的邀请，输码页拿去直接连（不存盘）
  Invite? pendingInvite;

  // 本地数据
  List<int> favs = [];
  List<Hist> history = [];
  List<String> searchHist = [];
  List<Film> queue = [];
  /// 直接打开过的文件 / 网址（最近的在前，最多 50 个）：名字、看到哪了
  List<LocalHist> locals = [];

  // 设置
  bool muted = true;
  /// 音量（桌面版有音量条；安卓一直是 1）
  double volume = 0.7;
  bool muteOnStartup = true;
  /// 播放页上显示起播 / 跳转耗时和解码方式（排查「慢」用）
  bool showStats = false;
  SubMode subMode = SubMode.zh;
  bool dark = true;

  Api? get api => token == null ? null : Api(server, token);

  /// 播放器实际音量
  double get playVolume => muted ? 0 : (Platform.isAndroid ? 1 : volume);

  Future<void> load() async {
    _p = await SharedPreferences.getInstance();
    final raw = _p.getString('state_v1');
    if (raw != null) {
      try {
        _fromJson(jsonDecode(raw) as Map);
      } catch (_) {}
    }
    if (muteOnStartup) muted = true;
  }

  void _fromJson(Map j) {
    server = (j['server'] as String?) ?? defaultServer;
    token = j['token'] as String?;
    name = (j['name'] as String?) ?? '';
    isAdmin = j['isAdmin'] == true;
    _libFromJson(j);
    dark = j['dark'] != false;
  }

  /// 收藏 / 历史 / 队列 / 设置：新旧版字段名相同，旧版 localStorage 里的那份可以直接读
  void _libFromJson(Map j) {
    favs = [for (final f in (j['favs'] as List? ?? const [])) if (f is num) f.toInt()];
    history = [for (final h in (j['history'] as List? ?? const [])) ?Hist.fromJson(h)];
    searchHist = [for (final s in (j['searchHist'] as List? ?? const [])) if (s is String) s];
    queue = [
      for (final q in (j['queue'] as List? ?? const []))
        if (q is Map && q['id'] is num) _queueItem(q)
    ];
    locals = [for (final l in (j['locals'] as List? ?? const [])) if (l is Map && l['u'] is String) LocalHist('${l['u']}', '${l['n'] ?? ''}', (l['t'] as num?)?.toDouble() ?? 0, (l['d'] as num?)?.toDouble() ?? 0)];
    muted = j['muted'] != false;
    volume = ((j['volume'] as num?)?.toDouble() ?? 0.7).clamp(0.0, 1.0);
    muteOnStartup = j['muteOnStartup'] != false;
    showStats = j['showStats'] == true;
    playStatsOn = showStats;
    subMode = SubMode.values.firstWhere((m) => m.name == j['subMode'], orElse: () => SubMode.zh);
  }

  /// 队列条目：新版存完整 Film；旧版是 {id,title,cover,meta}，meta =「片长 · 标签 · 标签」
  static Film _queueItem(Map q) {
    if (q.containsKey('tags')) return Film.fromJson(q);
    final parts = '${q['meta'] ?? ''}'.split(' · ').where((s) => s.isNotEmpty).toList();
    final hasDur = parts.isNotEmpty && RegExp(r'^\d+:\d\d').hasMatch(parts.first);
    return Film(
      id: (q['id'] as num).toInt(),
      title: '${q['title'] ?? ''}',
      cover: '${q['cover'] ?? ''}',
      duration: hasDur ? parts.first : '',
      tags: hasDur ? parts.sublist(1) : parts,
    );
  }

  Map<String, dynamic> _toJson() => {
        'server': server,
        'token': token,
        'name': name,
        'isAdmin': isAdmin,
        'favs': favs,
        'history': [for (final h in history) h.toJson()],
        'searchHist': searchHist,
        'queue': [for (final q in queue) q.toJson()],
        'locals': [for (final l in locals) {'u': l.uri, 'n': l.title, 't': l.t, 'd': l.dur}],
        'muted': muted,
        'volume': volume,
        'muteOnStartup': muteOnStartup,
        'showStats': showStats,
        'subMode': subMode.name,
        'dark': dark,
      };

  Timer? _saveTimer;
  void changed({bool now = false}) {
    notifyListeners();
    _saveTimer?.cancel();
    if (now) {
      _p.setString('state_v1', jsonEncode(_toJson()));
    } else {
      _saveTimer = Timer(const Duration(milliseconds: 400), () => _p.setString('state_v1', jsonEncode(_toJson())));
    }
  }

  /* ── 登录 ── */
  void signedIn(Api a, Map user) {
    server = a.server;
    token = a.token;
    name = '${user['nickname'] ?? user['username'] ?? ''}';
    isAdmin = user['is_admin'] == true;
    gateNotice = null;
    changed(now: true);
  }

  /// 收到邀请（深度链接）：没登录就交给输码页；已经登录的由调用方先确认、退出再交
  void offerInvite(Invite inv) {
    pendingInvite = inv;
    notifyListeners();
  }

  void signOut({String? notice}) {
    if (token == null) return;
    token = null;
    isAdmin = false;
    gateNotice = notice;
    changed(now: true);
  }

  /* ── 收藏 ── */
  bool isFav(int id) => favs.contains(id);
  void toggleFav(int id) {
    isFav(id) ? favs.remove(id) : favs.insert(0, id);
    changed();
  }

  /* ── 观看历史：最多 80 条，最近的在前；换集时进度清零 ── */
  Hist? histOf(int id) => history.where((h) => h.id == id).firstOrNull;
  void addHistory(int id, int ep, double t, double dur) {
    final old = histOf(id);
    history.removeWhere((h) => h.id == id);
    final keepT = old != null && old.ep != ep && t == 0 ? 0.0 : t;
    history.insert(0, Hist(id, ep, keepT, dur > 0 ? dur : (old?.dur ?? 0), DateTime.now().millisecondsSinceEpoch));
    if (history.length > 80) history = history.sublist(0, 80);
    changed();
  }

  double localAt(String uri) => locals.where((l) => l.uri == uri).firstOrNull?.t ?? 0;

  /// 直接打开的文件：记住位置；快看完了就忘掉（下次从头放）
  void saveLocal(String uri, String title, double t, double dur) {
    locals.removeWhere((l) => l.uri == uri);
    final keep = t > 5 && (dur <= 0 || t < dur - math.max(5.0, math.min(dur * 0.1, 60.0)));
    locals.insert(0, LocalHist(uri, title, keep ? t : 0, dur));
    if (locals.length > 50) locals = locals.sublist(0, 50);
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 400), () => _p.setString('state_v1', jsonEncode(_toJson())));
  }

  void clearHistory() {
    history = [];
    changed();
  }

  /* ── 搜索历史 ── */
  void addSearch(String q) {
    searchHist.remove(q);
    searchHist.insert(0, q);
    if (searchHist.length > 12) searchHist = searchHist.sublist(0, 12);
    changed();
  }

  void clearSearch() {
    searchHist = [];
    changed();
  }

  /* ── 待播队列 ── */
  bool inQueue(int id) => queue.any((f) => f.id == id);
  void enqueue(Film f, {bool next = false}) {
    queue.removeWhere((q) => q.id == f.id);
    next ? queue.insert(0, f) : queue.add(f);
    changed();
  }

  void dequeue(int id) {
    queue.removeWhere((q) => q.id == id);
    changed();
  }

  /// 拖动排序：把 from 位置的挪到 to（to 是挪走之前的下标，ReorderableListView 的约定）
  void moveQueue(int from, int to) {
    if (from < 0 || from >= queue.length) return;
    if (to > from) to--;
    final f = queue.removeAt(from);
    queue.insert(to.clamp(0, queue.length), f);
    changed();
  }

  void clearQueue() {
    queue = [];
    changed();
  }

  /* ── 设置 ── */
  void setMuted(bool v) {
    muted = v;
    changed();
  }

  void setVolume(double v) {
    volume = v.clamp(0.0, 1.0);
    muted = volume <= 0.001;
    changed();
  }

  void setMuteOnStartup(bool v) {
    muteOnStartup = v;
    changed();
  }

  void setShowStats(bool v) {
    showStats = v;
    playStatsOn = v;
    changed();
  }

  void setSubMode(SubMode m) {
    subMode = m;
    changed();
  }

  void setDark(bool v) {
    dark = v;
    changed();
  }
}
