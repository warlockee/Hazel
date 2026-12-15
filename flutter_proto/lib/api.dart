// 服务端接口（nas-backend/server.mjs）。
// /api/* 都装进信封 POST 到 /api/edge/request，带 Bearer 会话；其余（/sub、/library、/admin、/diag、媒体）
// 把会话放在路径里：<server>/k/<会话>/…
import 'tunnel.dart';
import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'lang.dart';

/// 产品名：Hazel（中文名 榛子）。窗口标题、播放器标题用它；中英文环境都能用
const appName = 'Hazel';

const defaultServer = String.fromEnvironment('HAZEL_SERVER', defaultValue: 'https://media.infer.ing');

class ApiError implements Exception {
  ApiError(this.msg, {this.auth = false});
  final String msg;
  final bool auth;
  @override
  String toString() => msg;
}

class Film {
  Film({required this.id, required this.title, this.cover = '', this.duration = '', this.tags = const [], this.description = '', this.score, this.playPath, this.playDuration = 0, this.localUri});

  /// 不经服务端、直接播的文件或网址（从系统的「打开方式」、「打开文件」进来的）：没有收藏 / 待播 / 详情 / 服务端字幕
  Film.local(String uri, String title) : this(id: -1 - (uri.hashCode & 0x3fffffff), title: title, localUri: uri);
  final int id;
  final String title, cover, duration, description;
  final List<String> tags;
  final num? score;

  /// 服务端在列表里直接给的播放地址（相对路径，只有能直接给文件的片子才有）：点播时不用再问一次
  final String? playPath;
  final String? localUri;
  bool get local => localUri != null;
  final double playDuration;

  /// 分类 = 顶层文件夹，服务端放在 author.name；没有就用第一个标签
  String get category => tags.isNotEmpty ? tags.first : '';

  /// 队列 / 片库里那一行的副标题：「片长 · 标签 · 标签」
  String get meta => [if (duration.isNotEmpty) duration, ...tags.take(2)].join(' · ');

  factory Film.fromJson(Map j) {
    final tags = [for (final t in (j['tags'] as List? ?? const [])) '$t'];
    final cat = (j['author'] as Map?)?['name'];
    if (cat is String && cat.isNotEmpty && !tags.contains(cat)) tags.insert(0, cat);
    return Film(
      id: (j['id'] as num).toInt(),
      title: '${j['title'] ?? ''}',
      cover: '${j['cover'] ?? ''}',
      duration: _dur(j['duration']),
      tags: tags,
      description: '${j['description'] ?? ''}',
      score: j['score'] as num?,
      playPath: j['play_path'] as String?,
      playDuration: (j['play_duration'] as num?)?.toDouble() ?? 0,
    );
  }

  /// 列表里是「m:ss」字符串，详情里是秒数
  static String _dur(dynamic d) {
    if (d is num) {
      final t = d.round(), h = t ~/ 3600, m = (t % 3600) ~/ 60, s = t % 60;
      String two(int n) => n.toString().padLeft(2, '0');
      return d <= 0 ? '' : (h > 0 ? '$h:${two(m)}:${two(s)}' : '$m:${two(s)}');
    }
    return '${d ?? ''}';
  }

  Map<String, dynamic> toJson() => {'id': id, 'title': title, 'cover': cover, 'duration': duration, 'tags': tags, 'description': description};
}

class Paged {
  Paged(this.items, this.pages);
  final List<Film> items;
  final int pages;
}

class PlayInfo {
  PlayInfo(this.url, this.duration);
  final String url;
  final double duration; // 秒；HLS 按需转码时播放列表会越长越长，以它为准
}

class Api {
  Api(this.server, [this.token]);
  final String server;
  String? token;

  /// 会话失效（服务端回「未授权」）时调用：回到输码页
  static void Function()? onAuthLost;

  /// 发请求实际用的地址（直连服务器是本机入口，见 tunnel.dart）
  String get base => Tunnel.baseOf(server);

  String get keyed => '$base/k/$token';

  Future<dynamic> edge(String method, String path, {Object? body, Duration timeout = const Duration(seconds: 20)}) async {
    final env = {
      'method': method,
      'path': path,
      'body': body == null ? '' : base64.encode(utf8.encode(jsonEncode(body))),
      'content_type': body == null ? '' : 'application/json',
    };
    final http.Response res;
    try {
      res = await http
          .post(Uri.parse('$base/api/edge/request'),
              headers: {'Content-Type': 'application/json', 'Accept-Language': appLocale.languageCode, if (token != null) 'Authorization': 'Bearer $token'},
              body: jsonEncode(env))
          .timeout(timeout);
    } on TimeoutException {
      throw ApiError(L.errTimeout);
    } catch (_) {
      throw ApiError(L.errOffline);
    }
    final isLogin = path.startsWith('/api/account/loginByPassword');
    if (res.statusCode == 401 && !isLogin) {
      onAuthLost?.call();
      throw ApiError(L.errCodeExpired, auth: true);
    }
    if (res.statusCode == 429) throw ApiError(L.errTooMany);
    dynamic j;
    try {
      j = jsonDecode(utf8.decode(res.bodyBytes));
    } catch (_) {
      throw ApiError(L.errHttp(res.statusCode));
    }
    if (j is! Map || j['status'] != 1) {
      final msg = j is Map ? '${j['msg'] ?? L.errBadResponse}' : L.errBadResponse;
      if (j is Map && j['code'] == 'unauthorized' && !isLogin) {
        onAuthLost?.call();
        throw ApiError(L.errCodeExpired, auth: true);
      }
      throw ApiError(msg);
    }
    return j['data'];
  }

  /// 路径里带会话的 GET（/sub、/library、/admin），返回 JSON；admin 的错误也是 HTTP 200 + {status:0,msg}
  Future<dynamic> keyedGet(String path, {Duration timeout = const Duration(seconds: 20)}) async {
    final sep = path.contains('?') ? '&' : '?';
    final http.Response res;
    try {
      res = await http.get(Uri.parse('$keyed$path${sep}_=${DateTime.now().millisecondsSinceEpoch}'), headers: {'Accept-Language': appLocale.languageCode}).timeout(timeout);
    } catch (_) {
      throw ApiError(L.errOffline);
    }
    if (res.statusCode == 403) throw ApiError(L.errNeedAdmin);
    if (res.statusCode == 401) {
      onAuthLost?.call();
      throw ApiError(L.errCodeExpired, auth: true);
    }
    if (res.statusCode == 404) throw ApiError('not_found');
    if (res.statusCode != 200) throw ApiError(L.errHttp(res.statusCode));
    final j = jsonDecode(utf8.decode(res.bodyBytes));
    if (j is Map && j.containsKey('status')) {
      if (j['status'] != 1) throw ApiError('${j['msg'] ?? L.errFailed}');
      return j['data'];
    }
    return j;
  }

  Future<String> login(String code) async {
    Tunnel.setCode(server, code);
    final d = await edge('POST', '/api/account/loginByPassword', body: {'username': '设备', 'password': code.trim()});
    return token = d['token'] as String;
  }

  Future<void> logout() async {
    try {
      await edge('POST', '/api/account/logout', timeout: const Duration(seconds: 5));
    } catch (_) {}
  }

  Future<Map> me() async {
    final m = await edge('GET', '/api/account/me') as Map;
    unawaited(syncNet());
    return m;
  }

  /// 问服务器“能不能直连”：能的话记下它的指纹、地址提示和发给这台设备的配对证明。
  /// 原来用网址连的服务器从此先走直连（出门在外也能连），没打通时照旧经网址。
  Future<void> syncNet() async {
    if (!Tunnel.available) return;
    final d = await netStatus();
    if (d == null || d['enabled'] != true || d['fp'] is! String) return;
    Tunnel.learn(server, fp: d['fp'] as String, hints: [for (final h in (d['hints'] as List? ?? const [])) '$h'], proof: '${d['proof'] ?? ''}');
  }

  /// 服务器的远程访问状态（/api/net）；问不到（老服务器、断网）返回 null。
  Future<Map?> netStatus() async {
    final t = token;
    if (t == null) return null;
    try {
      final dev = Tunnel.available ? '?device=${Tunnel.deviceFingerprint()}' : '';
      final res = await http.get(Uri.parse('$base/api/net$dev'), headers: {'Authorization': 'Bearer $t'}).timeout(const Duration(seconds: 10));
      if (res.statusCode != 200) return null;
      final j = jsonDecode(utf8.decode(res.bodyBytes));
      final d = j is Map ? j['data'] : null;
      return d is Map ? d : null;
    } catch (_) {
      return null;
    }
  }

  Paged _paged(dynamic d) => Paged(
        [for (final it in (d['items'] as List? ?? const [])) Film.fromJson(it as Map)],
        ((d['pagination'] as Map?)?['pages'] as num?)?.toInt() ?? 0,
      );

  /// seed：给了就按这个种子把整个片库打乱后分页（首页接着播的顺序）；不给是最新在前
  Future<Paged> videos(int page, {int size = 30, int? seed}) async =>
      _paged(await edge('GET', '/api/videos?page=$page&size=$size${seed == null ? '' : '&sort=random&seed=$seed'}'));

  Future<Paged> category(String name, int page, {int size = 30}) async =>
      _paged(await edge('GET', '/api/videos/category/${Uri.encodeComponent(name)}?page=$page&size=$size'));

  Future<Paged> search(String q, int page, {int size = 20}) async =>
      _paged(await edge('GET', '/api/search?q=${Uri.encodeQueryComponent(q)}&type=video&page=$page&size=$size'));

  Future<Film> detail(int id) async => Film.fromJson((await edge('GET', '/api/videos/$id'))['video'] as Map);

  Future<List<Film>> related(int id) async {
    final d = await edge('GET', '/api/videos/$id/related');
    return [for (final it in (d['items'] as List? ?? const [])) Film.fromJson(it as Map)];
  }

  /// 分类（顶层文件夹）及条目数
  Future<List<({String name, int count})>> categories() async {
    final d = await edge('GET', '/api/tags');
    final groups = d['categories'] as List? ?? const [];
    if (groups.isEmpty) return [];
    return [
      for (final t in ((groups.first as Map)['tags'] as List? ?? const []))
        (name: '${(t as Map)['name']}', count: (t['hot_score'] as num?)?.toInt() ?? 0)
    ];
  }

  /// 拿播放地址。**会让服务端预热转码**：只对要播 / 马上要播的片调，别批量调。
  Future<PlayInfo> play(int id, {int ep = 1}) async {
    final d = await edge('GET', '/api/videos/$id/play?ep=$ep&page_texts=0&raw=1', timeout: const Duration(seconds: 60));
    final url = '${(d['streams'] as Map?)?['main'] ?? d['video_url'] ?? ''}';
    if (url.isEmpty) throw ApiError(L.errNoUrl);
    return PlayInfo(url, (d['duration'] as num?)?.toDouble() ?? 0);
  }

  /* ── 片库版本（有新片 / 删片时提示） ── */
  Future<Map> libraryStatus() async => await keyedGet('/library/status', timeout: const Duration(seconds: 10)) as Map;
  Future<List<int>> libraryIds() async => [for (final i in ((await keyedGet('/library/ids')) as Map)['ids'] as List) (i as num).toInt()];

  /* ── 设备管理（管理员） ── */
  Future<Map> devices() async => await keyedGet('/admin/devices') as Map;
  Future<Map> createDevice(String name, bool admin) async =>
      await keyedGet('/admin/devices/create?name=${Uri.encodeQueryComponent(name)}${admin ? '&admin=1' : ''}') as Map;
  Future<Map> deviceCode(String id) async => await keyedGet('/admin/devices/code?id=$id') as Map;
  Future<void> revokeDevice(String id) async => keyedGet('/admin/devices/revoke?id=$id');

  /* ── 崩溃报告 ── */
  Future<bool> diagReport(Map body) async {
    try {
      final r = await http
          .post(Uri.parse('$keyed/diag/report'), headers: {'Content-Type': 'application/json'}, body: jsonEncode(body))
          .timeout(const Duration(seconds: 20));
      return r.statusCode == 200;
    } catch (_) {
      return false;
    }
  }
}
