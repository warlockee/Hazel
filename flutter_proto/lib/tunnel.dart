// 远程直连（原型）：服务器地址写成 hazel:<指纹> 时，不是去连某个网址，而是由网络核心（Go，见 /net）
// 经牵线服务找到那台服务器并直接连上，在本机回环地址开一个入口；App 其余部分照旧对着这个入口发 http。
// 现在只有安卓带了网络核心；其它平台 available 为 false。
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:path_provider/path_provider.dart';

const _broker = String.fromEnvironment('HAZEL_BROKER', defaultValue: 'broker.hazel.direct:443');
const _brokerFp = String.fromEnvironment('HAZEL_BROKER_FP', defaultValue: 'jro5gamgmg23dkmuei57vhye5k2bzr656dhsmety32bo5vo2wxlq');
const _stun = String.fromEnvironment('HAZEL_STUN', defaultValue: 'stun.cloudflare.com:3478,stun.l.google.com:19302');

typedef _TunnelC = Int32 Function(Pointer<Utf8>, Pointer<Utf8>, Pointer<Utf8>, Pointer<Utf8>, Pointer<Utf8>);
typedef _TunnelD = int Function(Pointer<Utf8>, Pointer<Utf8>, Pointer<Utf8>, Pointer<Utf8>, Pointer<Utf8>);
typedef _StrArgC = Pointer<Utf8> Function(Pointer<Utf8>);
typedef _Str2IntC = Int32 Function(Pointer<Utf8>, Pointer<Utf8>);
typedef _Str2IntD = int Function(Pointer<Utf8>, Pointer<Utf8>);
typedef _StrC = Pointer<Utf8> Function();
typedef _FreeC = Void Function(Pointer<Utf8>);
typedef _FreeD = void Function(Pointer<Utf8>);
typedef _VoidC = Void Function();
typedef _VoidD = void Function();

class Tunnel {
  static final _fpRe = RegExp(r'^hazel:[a-z2-7]{52}$');
  static DynamicLibrary? _lib;
  static String _dir = '';
  static final _ports = <String, int>{};

  static Future<void> init() async {
    if (!Platform.isAndroid) return;
    try {
      _dir = '${(await getApplicationSupportDirectory()).path}/net';
      _lib = DynamicLibrary.open('libhazelnet.so');
    } catch (_) {
      _lib = null;
    }
  }

  static bool get available => _lib != null;
  static bool isDirect(String server) => server.startsWith('hazel:');
  static bool valid(String server) => _fpRe.hasMatch(server);
  static String fpOf(String server) => server.substring(6);

  static String _take(Pointer<Utf8> p) {
    if (p == nullptr) return '';
    final s = p.toDartString();
    _lib!.lookupFunction<_FreeC, _FreeD>('HazelFree')(p);
    return s;
  }

  static T _withStrings<T>(List<String> args, T Function(List<Pointer<Utf8>>) f) {
    final ps = [for (final a in args) a.toNativeUtf8()];
    try {
      return f(ps);
    } finally {
      for (final p in ps) {
        malloc.free(p);
      }
    }
  }

  /// 发 http 请求时实际用的地址：普通服务器就是它自己；直连服务器是本机入口。
  /// 只开本机监听，不联网（很快）；真正去找服务器发生在第一个请求里。
  static String baseOf(String server) {
    if (!isDirect(server)) return server;
    final lib = _lib;
    if (lib == null || !valid(server)) return 'http://127.0.0.1:9'; // 连不上的地址：照常报「连不上服务器」
    final fp = fpOf(server);
    final int port = _ports[fp] ??
        _withStrings<int>([_dir, _broker, _brokerFp, fp, _stun], (p) => lib.lookupFunction<_TunnelC, _TunnelD>('HazelTunnel')(p[0], p[1], p[2], p[3], p[4]));
    if (port <= 0) return 'http://127.0.0.1:9';
    _ports[fp] = port;
    return 'http://127.0.0.1:$port';
  }

  /// 登录前调：把用户输入的连接码交给网络核心，用来向服务器证明这台设备有权配对（只保存证明，不保存码）。
  /// 配对成功后服务器记住这台设备的密钥，以后不再需要码。
  static void setCode(String server, String code) {
    final lib = _lib;
    if (lib == null || !valid(server)) return;
    baseOf(server); // 确保入口已开
    _withStrings([fpOf(server), code], (p) => lib.lookupFunction<_Str2IntC, _Str2IntD>('HazelSetCode')(p[0], p[1]));
  }

  /// 这台设备的身份指纹（服务器那边按它授权）
  static String deviceFingerprint() {
    final lib = _lib;
    if (lib == null) return '';
    return _withStrings([_dir], (p) => _take(lib.lookupFunction<_StrArgC, _StrArgC>('HazelFingerprint')(p[0])));
  }

  /// 当前连接状态：connected / via(direct|punch) / path(lan|wan) / connect_ms / stun_ms / lookup_ms / connects / err
  static Map<String, dynamic>? status(String server) {
    final lib = _lib;
    if (lib == null || !valid(server)) return null;
    final s = _withStrings([fpOf(server)], (p) => _take(lib.lookupFunction<_StrArgC, _StrArgC>('HazelStatus')(p[0])));
    if (s.isEmpty) return null;
    try {
      return jsonDecode(s) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }

  static String lastError() {
    final lib = _lib;
    return lib == null ? '' : _take(lib.lookupFunction<_StrC, _StrC>('HazelLastError')());
  }

  /// 给设置页看的一行状态（原型阶段的诊断信息）
  static String describe(String server, {required bool zh}) {
    if (!available) return zh ? '这个版本不支持远程直连' : 'Direct connection is not available in this build';
    final s = status(server);
    if (s == null) return zh ? '尚未连接' : 'Not connected yet';
    if (s['connected'] != true) {
      final e = '${s['err'] ?? ''}';
      final net = s['nat'] == null ? '' : (zh ? '（本机网络 ${s['nat']}，服务器网络 ${s['peer_nat'] ?? '?'}）' : ' (this network: ${s['nat']}, server network: ${s['peer_nat'] ?? '?'})');
      return zh ? '未连接${e.isEmpty ? '' : '：$e'}$net' : 'Not connected${e.isEmpty ? '' : ': $e'}$net';
    }
    final lan = s['path'] == 'lan';
    final how = switch ('${s['via']}') {
      'tcp' => zh ? 'TCP 退路' : 'TCP fallback',
      'tcp-punch' => zh ? 'TCP 打洞' : 'TCP hole punch',
      'tcp-spray' => zh ? 'TCP 批量探测打洞' : 'TCP port-scan hole punch',
      'spray' => zh ? '批量探测打洞' : 'port-scan hole punch',
      'punch' => zh ? '打洞' : 'hole punch',
      _ => zh ? '直达' : 'direct',
    };
    final where = lan ? (zh ? '局域网' : 'LAN') : (zh ? '远程' : 'remote');
    final viaBroker = s['lookup_ms'] != null;
    final detail = viaBroker
        ? (zh ? '（探测 ${s['stun_ms'] ?? 0}，牵线 ${s['lookup_ms']}）' : ' (probe ${s['stun_ms'] ?? 0}, lookup ${s['lookup_ms']})')
        : (zh ? '（用的是记住的地址）' : ' (remembered address)');
    return zh
        ? '直连 · $where · $how · 建连 ${s['connect_ms']} 毫秒$detail · 第 ${s['connects']} 次'
        : 'Direct · $where · $how · connected in ${s['connect_ms']} ms$detail · #${s['connects']}';
  }

  /// 网络变了：丢掉现有连接，下一个请求重连
  static void reset() => _lib?.lookupFunction<_VoidC, _VoidD>('HazelReset')();
}
