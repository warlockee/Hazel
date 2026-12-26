// 本地状态：登录、收藏、观看历史、搜索历史、待播队列、设置。存在 SharedPreferences（一个 JSON），改动后合并写入。
import 'dart:async';
import 'dart:io';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'lang.dart';

import 'api.dart';
import 'desktop/mpv_backend.dart' show playStatsOn;
import 'invite.dart';

/// 续播从第几秒开始（0 = 从头放）：上次看到 t 秒，全片 duration 秒。快看完的——剩不到 10%，至少 5 秒、至多 1 分钟——从头放
double resumeFrom(double t, double duration) {
  final tail = duration > 0 ? math.max(5.0, math.min(duration * 0.1, 60.0)) : 0.0;
  return t > 1 && (duration <= 0 || t < duration - tail) ? t : 0.0;
}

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

/// 一台连过的服务器：地址、它签发给这台设备的令牌、在它上面的收藏 / 历史 / 搜索记录 / 待播（片子编号是各服务器自己的，不能混）
class Conn {
  Conn(this.server, this.token, this.name, this.isAdmin, [this.lib = const {}, this.alias = '']);
  final String server;
  /// 空 = 断开过 / 失效了，要重新输连接码
  String token, name;
  bool isAdmin;
  Map lib;
  /// 用户给这台起的名字（只存在本机）；空 = 显示地址
  String alias;
  String get label => alias.isNotEmpty ? alias : serverLabel(server);
  Map<String, dynamic> toJson() => {'server': server, 'token': token, 'name': name, 'isAdmin': isAdmin, 'lib': lib, 'alias': alias};
}

class LocalHist {
  LocalHist(this.uri, this.title, this.t, this.dur);
  final String uri, title;
  final double t, dur;
}

/// 字幕显示：关 / 中文 / 原文 / 双语
enum SubMode { off, zh, orig, both }

/// 桌面版（音量默认 70%，存在 volume 里）；手机 / 平板存在 appVolume 里（老版本那里的 volume 没人用过，不能当真）
final _desk = Platform.isWindows || Platform.isMacOS || Platform.isLinux;

class Store extends ChangeNotifier {
  Store._();
  static final Store i = Store._();

  late SharedPreferences _p;

  // 登录
  /// 眼下 / 上一回连的服务器。哪个版本都不内置地址：头一回是空的，由邀请链接带进来或者用户自己填
  String server = '';
  String? token;
  String name = '';
  bool isAdmin = false;
  /// 会话失效后回到输码页时显示的提示
  String? gateNotice;
  /// 点邀请链接打开 App 时带进来的邀请，输码页拿去直接连（不存盘）
  Invite? pendingInvite;
  /// 连过的全部服务器（包括正连着的那台）。上面的 server / token / name / isAdmin 是正连着的那台；token == null 表示现在哪台都没进
  List<Conn> conns = [];
  /// 刚进了 / 刚退出一台服务器：接下来出现的主界面应该停在「远端」那一页（用一次就清掉，不存盘）
  bool wantRemote = false;

  // 本地数据
  List<int> favs = [];
  List<Hist> history = [];
  List<String> searchHist = [];
  List<Film> queue = [];
  /// 直接打开过的文件 / 网址（最近的在前，最多 50 个）：名字、看到哪了
  List<LocalHist> locals = [];
  /// iPhone「照片」里的视频在这里起的名字（ph:// 地址 → 名字）
  Map<String, String> names = {};

  // 设置
  bool muted = true;
  /// App 自己的音量（和系统音量相乘；各端都有音量条）。手机上默认满格：平时用系统音量键，嫌最小一格还响再往下调
  double volume = _desk ? 0.7 : 1.0;
  bool muteOnStartup = true;
  /// 几分钟没人碰就挂一幅画（gallery.dart）；0 = 不挂
  int idleArt = 5;
  /// 上次看到第几幅
  int artAt = 0;
  /// 打开过光阴集：右上角的画框以后少跳几下
  bool artSeen = false;
  /// 隔几小时再打开时先看一整幅画（cover.dart）
  bool coverOn = true;
  /// 上回用是什么时候（毫秒）；这次启动期间不变，存盘时写当时的钟点
  int lastUsed = 0;
  /// 播放页上显示起播 / 跳转耗时和解码方式（排查「慢」用）
  bool showStats = false;
  /// 播放手势的提示看过了（只出现一次）
  bool gestureHintSeen = false;
  SubMode subMode = SubMode.zh;
  bool dark = true;
  String lang = ''; // 界面语言：'' = 跟随系统，'zh'，'en'

  Api? get api => token == null ? null : Api(server, token);

  /// 播放器实际音量
  double get playVolume => muted ? 0 : volume;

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
    server = (j['server'] as String?) ?? '';
    token = j['token'] as String?;
    name = (j['name'] as String?) ?? '';
    isAdmin = j['isAdmin'] == true;
    _libFromJson(j);
    dark = j['dark'] != false;
    lang = (j['lang'] as String?) ?? '';
    langPref = lang;
    conns = [
      for (final c in (j['conns'] as List? ?? const []))
        if (c is Map && c['server'] is String && c['token'] is String)
          Conn('${c['server']}', '${c['token']}', '${c['name'] ?? ''}', c['isAdmin'] == true, (c['lib'] as Map?) ?? const {}, '${c['alias'] ?? ''}')
    ];
    _stash();
    // 每次打开 App 先不进任何服务器：点「远端」看到的是服务器列表，选一台再进（令牌都留着，不用重新输码）
    token = null;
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
    names = {for (final e in (j['names'] as Map? ?? const {}).entries) '${e.key}': '${e.value}'};
    muted = j['muted'] != false;
    volume = ((j[_desk ? 'volume' : 'appVolume'] as num?)?.toDouble() ?? volume).clamp(0.0, 1.0);
    muteOnStartup = j['muteOnStartup'] != false;
    artSeen = j['artSeen'] == true;
    coverOn = j['coverOn'] != false;
    lastUsed = (j['lastUsed'] as num?)?.toInt() ?? 0;
    idleArt = (j['idleArt'] as num?)?.toInt() ?? 5;
    artAt = (j['artAt'] as num?)?.toInt() ?? 0;
    showStats = j['showStats'] == true;
    gestureHintSeen = j['gestureHintSeen'] == true;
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

  Map<String, dynamic> _libData() => {
        'favs': favs,
        'history': [for (final h in history) h.toJson()],
        'searchHist': searchHist,
        'queue': [for (final q in queue) q.toJson()],
      };

  void _loadLib(Map j) {
    favs = [for (final f in (j['favs'] as List? ?? const [])) if (f is num) f.toInt()];
    history = [for (final h in (j['history'] as List? ?? const [])) ?Hist.fromJson(h)];
    searchHist = [for (final s in (j['searchHist'] as List? ?? const [])) if (s is String) s];
    queue = [for (final q in (j['queue'] as List? ?? const [])) if (q is Map && q['id'] is num) Film.fromJson(q)];
  }

  /// 把正连着的这台记进 conns（没有就加上），连同它现在的收藏 / 历史
  void _stash() {
    final t = token;
    if (t == null) return;
    final c = conns.where((c) => c.server == server).firstOrNull;
    if (c == null) {
      conns.add(Conn(server, t, name, isAdmin, _libData()));
    } else {
      c
        ..token = t
        ..name = name
        ..isAdmin = isAdmin
        ..lib = _libData();
    }
  }

  Map<String, dynamic> _json() {
    _stash();
    return {..._toJson(), 'conns': [for (final c in conns) c.toJson()]};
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
        if (names.isNotEmpty) 'names': names,
        'locals': [for (final l in locals) {'u': l.uri, 'n': l.title, 't': l.t, 'd': l.dur}],
        'muted': muted,
        (_desk ? 'volume' : 'appVolume'): volume,
        'muteOnStartup': muteOnStartup,
        'idleArt': idleArt,
        'artSeen': artSeen,
        'coverOn': coverOn,
        'lastUsed': DateTime.now().millisecondsSinceEpoch,
        'artAt': artAt,
        'showStats': showStats,
        'gestureHintSeen': gestureHintSeen,
        'subMode': subMode.name,
        'dark': dark,
        'lang': lang,
      };

  Timer? _saveTimer;
  void changed({bool now = false}) {
    notifyListeners();
    _saveTimer?.cancel();
    if (now) {
      _p.setString('state_v1', jsonEncode(_json()));
    } else {
      _saveTimer = Timer(const Duration(milliseconds: 400), () => _p.setString('state_v1', jsonEncode(_json())));
    }
  }

  /* ── 登录 ── */
  void signedIn(Api a, Map user) {
    _stash();
    final other = a.server != server || token == null;
    server = a.server;
    token = a.token;
    name = '${user['nickname'] ?? user['username'] ?? ''}';
    isAdmin = user['is_admin'] == true;
    gateNotice = null;
    if (other) _loadLib(conns.where((c) => c.server == server).firstOrNull?.lib ?? const {});
    wantRemote = true;
    changed(now: true);
  }

  /// 进一台连过的服务器
  void enter(Conn c) {
    _stash();
    server = c.server;
    token = c.token;
    name = c.name;
    isAdmin = c.isAdmin;
    gateNotice = null;
    _loadLib(c.lib);
    wantRemote = true;
    changed(now: true);
  }

  /// 回到选服务器那一页；这台的连接留着，下次直接进
  void leave() {
    if (token == null) return;
    _stash();
    token = null;
    isAdmin = false;
    wantRemote = true;
    changed(now: true);
  }

  void seenArt() {
    if (artSeen) return;
    artSeen = true;
    changed();
  }

  void seenGestureHint() {
    gestureHintSeen = true;
    changed(now: true);
  }

  /// 某台服务器显示成什么：起过别名用别名，否则是地址
  String labelOf(String server) => conns.where((c) => c.server == server).firstOrNull?.label ?? serverLabel(server);

  void rename(Conn c, String alias) {
    c.alias = alias.trim();
    changed(now: true);
  }

  /// 把一台没在连的服务器从列表里拿掉（连同它上面的收藏和历史）
  void forget(Conn c) {
    conns.remove(c);
    changed(now: true);
  }

  /// 收到邀请（深度链接）：没登录就交给输码页；已经登录的由调用方先确认、退出再交
  void offerInvite(Invite inv) {
    pendingInvite = inv;
    notifyListeners();
  }

  void signOut({String? notice}) {
    if (token == null) return;
    // 断开 / 连接码失效：令牌作废（留空），但这台服务器和它上面的收藏、历史还留在列表里，重新输码后接着用
    _stash();
    conns.where((c) => c.server == server).firstOrNull?.token = '';
    token = null;
    isAdmin = false;
    gateNotice = notice;
    wantRemote = true;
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
    _saveTimer = Timer(const Duration(milliseconds: 400), () => _p.setString('state_v1', jsonEncode(_json())));
  }

  /// 改了名字（或者只是给「照片」里的一部起了名字，地址没变）：看到哪跟着走
  void renameLocal(String from, String to, String title) {
    if (from != to) locals.removeWhere((l) => l.uri == to);
    locals = [for (final l in locals) l.uri == from ? LocalHist(to, title, l.t, l.dur) : l];
    changed();
  }

  void setName(String uri, String name) {
    name.isEmpty ? names.remove(uri) : names[uri] = name;
    changed();
  }

  /// 从「最近播放」里去掉（人自己去掉的，或者文件已经删了）
  void forgetLocals(Set<String> uris) {
    locals.removeWhere((l) => uris.contains(l.uri));
    changed();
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

  void setIdleArt(int v) {
    idleArt = v;
    changed();
  }

  void setCoverOn(bool v) {
    coverOn = v;
    changed();
  }

  /// 切走、关掉的时候记一下钟点
  void leaveNow() {
    _saveTimer?.cancel();
    _p.setString('state_v1', jsonEncode(_json()));
  }

  void setDark(bool v) {
    dark = v;
    changed();
  }

  void setLang(String v) {
    lang = v;
    changed();
    applyLang(v);
  }
}
