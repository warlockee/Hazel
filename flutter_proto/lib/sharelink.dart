// 别人分享来的链接，在 App 里直接放：不用登录，不加进服务器列表，正连着的那台也不动。
//   https://hazel.direct/s/#<服务器指纹前 10 位><分享编号 4><密钥 12>    分享页的链接（粘来的文字里夹着也认）
//   https://hazel.direct/s/web#<同样的 26 个字符>                       同一页，但装了 App 也留在浏览器里（一起看要用网页）
//   hazel://play#<同样的 26 个字符>                                      分享页上「用 App 看」唤起的
// 分三步：拿编号向牵线服务问那台服务器的完整指纹（来回都用密钥签名，牵线服务看不到密钥，也冒充不了谁）→ 直连过去 →
// 问片名和播放地址。播放地址只在这一回有效（本机入口的端口会变），所以片子记的一直是链接本身，每次打开（含重试）现问。
// 规则在服务端（nas-backend/shares.mjs、net/cmd/hazel-net/web），网页那头是 deploy/web/site/share-link.js。
import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'api.dart';
import 'lang.dart';
import 'tunnel.dart';

const _signalHost = String.fromEnvironment('HAZEL_SIGNAL', defaultValue: 'signal.hazel.direct');

/// 放不了的原因。again：过几秒自己再试有没有用（到期、链接不对这些，再试也一样）
class ShareError extends ApiError {
  ShareError(this.why, super.msg, {this.again = false});
  final String why;
  final bool again;

  /// 牵线服务 / 服务器回的代号 → 给人看的话（和分享页 share-ui.js 的 WHY 是同一套）
  factory ShareError.of(String why, {String by = ''}) => switch (why) {
        'signal' => ShareError(why, L.shareWhySignal, again: true),
        'offline' => ShareError(why, L.shareWhyOffline, again: true),
        'unreachable' => ShareError(why, L.shareWhyUnreachable, again: true),
        'lost' => ShareError(why, L.shareWhyLost, again: true),
        'busy' => ShareError(why, L.shareWhyBusy, again: true),
        // 这边发的总是完整的：对方说「看不懂」（bad），是它还没学会 App 来问的这一种（1.9.46 及更早的服务端）
        'old' || 'bad' => ShareError(why, L.shareWhyOld),
        'expired' => ShareError(why, L.shareWhyExpired),
        'denied' => ShareError(why, L.shareWhyDenied),
        'slow' => ShareError(why, L.shareWhySlow),
        'full' => ShareError(why, by.isEmpty ? L.shareWhyFull : L.shareWhyFullBy(by)),
        'gone' => ShareError(why, L.shareWhyGone),
        'app' => ShareError(why, L.shareWhyApp),
        _ => ShareError(why, L.shareWhyOther),
      };
}

/// 问到的：这一回的播放地址、片长（秒）、片名、从第几秒开始放
typedef ShareInfo = ({String url, double duration, String title, double from});

class ShareLink {
  const ShareLink(this.fp10, this.id, this.secret);
  final String fp10, id, secret;

  /// 规整过的链接：片子的地址、「最近播放」和续播位置都用它
  String get uri => 'https://hazel.direct/s/#$fp10$id$secret';

  /// 同一条分享的网页版。这个地址不归 App 接（见 AndroidManifest.xml），点了一定在浏览器里开
  String get webUri => 'https://hazel.direct/s/web#$fp10$id$secret';

  static const _where = r'(?<![\w.\-])(?:(?:https?://)?(?:www\.|get\.)?hazel\.direct/s(?:/web)?/?|hazel:(?://)?play/?)(?:\?[^\s#]*)?';
  static final _re = RegExp('$_where(?:#|%23)([a-z2-7]{10})([0-9a-z]{4})([0-9a-z]{12})(?![0-9a-z])', caseSensitive: false);
  static final _like = RegExp('$_where(?:#|%23|\$|\\s)', caseSensitive: false);

  /// 从链接或粘来的一段文字里找；没有就返回 null
  static ShareLink? parse(String? raw) {
    final m = _re.firstMatch(raw ?? '');
    // 指纹只有小写（上面不分大小写是为了网址那一截）
    if (m == null || m[1] != m[1]!.toLowerCase()) return null;
    return ShareLink(m[1]!, m[2]!, m[3]!);
  }

  /// 是分享链接的样子，但缺了一截：该说「链接不完整」，别当成视频网址去放
  static bool broken(String? raw) => parse(raw) == null && _like.hasMatch(raw ?? '');

  /// 用链接里的密钥签名
  String sign(List<String> parts) => Hmac(sha256, utf8.encode(secret)).convert(utf8.encode(parts.join('\n'))).toString();
  String whoMac(String sid, String device) => sign(['hazel-who/1', fp10, 's:$id', sid, device]);
  String answerMac(String mac, String fp, List<String> hints) => sign(['hazel-who-answer/1', mac, fp, hints.join(',')]);

  /// 访客编号：这台设备固定的一个，服务器按它数「几台设备打开过」
  static String guestId(String device) => sha256.convert(utf8.encode(device)).toString().substring(0, 32);

  /* ── 测试里换掉的几处 ── */
  @visibleForTesting
  static String signal = _signalHost;
  @visibleForTesting
  static String Function() device = Tunnel.deviceFingerprint;
  @visibleForTesting
  static String Function(String fp, List<String> hints) baseFor = (fp, hints) {
    Tunnel.learn('hazel:$fp', hints: hints);
    return Tunnel.baseOf('hazel:$fp');
  };

  /// 问出这一回的播放地址；不行就抛 ShareError
  Future<ShareInfo> resolve() async {
    final dev = device();
    if (dev.isEmpty) throw ShareError.of(Tunnel.available ? 'other' : 'app'); // app：没带网络核心的版本
    final who = await _who(dev);
    final base = baseFor(who.fp, who.hints), at = '$base/k/s-$id-$secret/share/guest/', g = guestId(dev);
    // 两件事一起问，省一个来回
    final playing = _get('${at}play?g=$g&raw=1', const Duration(seconds: 60))..ignore();
    final o = await _get('${at}open?g=$g', const Duration(seconds: 25));
    final state = '${o['state']}';
    if (state != 'ok') throw ShareError.of(state, by: '${o['by'] ?? ''}');
    final p = await playing;
    final path = p['url'];
    if (path is! String || !path.startsWith('/k/')) throw ShareError.of('other');
    return (url: '$base$path', duration: _num(p['duration']), title: '${o['title'] ?? ''}', from: _num(o['from']));
  }

  static double _num(dynamic v) => v is num ? v.toDouble() : 0;

  /// 链接里只有指纹的前 10 位：问牵线服务，那台服务器用密钥签了名回全的。对不上就当链接无效，后面的都不做
  Future<({String fp, List<String> hints})> _who(String dev) async {
    final rnd = Random.secure();
    final sid = [for (var i = 0; i < 16; i++) rnd.nextInt(256).toRadixString(16).padLeft(2, '0')].join();
    final mac = whoMac(sid, dev);
    final Object? j;
    try {
      final r = await http
          .post(Uri.parse('${signal.contains('://') ? signal : 'https://$signal'}/web?s=$fp10'),
              headers: {'Content-Type': 'application/json'}, body: jsonEncode({'who': 1, 'id': 's:$id', 'sid': sid, 'device': dev, 'mac': mac}))
          .timeout(const Duration(seconds: 9));
      j = jsonDecode(utf8.decode(r.bodyBytes)); // 出错的也带 JSON：{"err":…}
    } catch (_) {
      throw ShareError.of('signal');
    }
    if (j is! Map) throw ShareError.of('signal');
    if (j['err'] != null) throw ShareError.of('${j['err']}');
    final fp = '${j['fp']}', hints = [for (final h in (j['hints'] is List ? j['hints'] as List : const [])) '$h'];
    if (!Tunnel.valid('hazel:$fp') || !fp.startsWith(fp10) || j['mac'] != answerMac(mac, fp, hints)) throw ShareError.of('denied');
    return (fp: fp, hints: hints);
  }

  static Future<Map> _get(String url, Duration timeout) async {
    final Object? j;
    try {
      final r = await http.get(Uri.parse(url), headers: {'Accept-Language': appLocale.languageCode}).timeout(timeout);
      if (r.statusCode == 401 || r.statusCode == 403) throw ShareError.of('expired'); // 刚问完那一下被停掉了
      j = jsonDecode(utf8.decode(r.bodyBytes));
    } on ShareError {
      rethrow;
    } catch (_) {
      // 本机入口连不过去时回的不是 JSON
      throw ShareError.of('unreachable');
    }
    if (j is! Map) throw ShareError.of('other');
    final d = j['data'];
    if (j['status'] == 1 && d is Map) return d;
    final msg = '${j['msg'] ?? ''}';
    throw msg.isEmpty ? ShareError.of('other') : ShareError('said', msg);
  }
}

/// 分享来的一部片。地址是链接本身；片名要连上以后才知道
class ShareFilm extends Film {
  ShareFilm(this.link, String title)
      : name = ValueNotifier(title),
        super.local(link.uri, title);
  final ShareLink link;

  /// 片名；问到以后会变，界面听着它
  final ValueNotifier<String> name;
  @override
  String get title => name.value;

  /// 上一回没打开：再点一次同一条链接时重新来
  bool failed = false;

  Future<ShareInfo> resolve() async {
    try {
      final r = await link.resolve();
      failed = false;
      if (r.title.isNotEmpty) name.value = r.title;
      return r;
    } catch (_) {
      failed = true;
      rethrow;
    }
  }
}

/// 日志、诊断报告里不能留密钥：分享链接、地址里的 /k/<会话或分享密钥>、本机代理那种把原地址编进去的地址，都抹掉
String hideKeys(String s) => s
    .replaceAllMapped(_linkRe, (m) => '${m[1]}…')
    .replaceAllMapped(_keyRe, (m) => '${m[1]}…')
    .replaceAll(_tokRe, 's-…')
    .replaceAllMapped(_proxyRe, (m) => '${m[1]}…');
final _linkRe = RegExp(r'((?:hazel\.direct/s(?:/web)?/?|hazel:(?://)?play/?)(?:\?[^\s#]*)?(?:#|%23))[0-9A-Za-z]+', caseSensitive: false);
final _keyRe = RegExp(r'(/k/)[^/\s?]+');
final _tokRe = RegExp(r's-[0-9A-Za-z]{4}-[0-9A-Za-z]{12}(?![0-9A-Za-z])');
final _proxyRe = RegExp(r'(127\.0\.0\.1:\d+/[\w\-]{24}/)[\w%=\-]+');
