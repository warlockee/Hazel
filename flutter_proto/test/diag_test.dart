// 播放诊断（lib/diag.dart）：平时不往外发，出了事才连同前后经过一起发；短时间里接连出事攒着发；没发成的下次打开补发。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hazel/diag.dart';
import 'package:hazel/netproxy.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'slot_test.dart' show FakeApi;

class _Api extends FakeApi {
  final got = <Map>[];
  var ok = true;
  @override
  Future<bool> diagReport(Map body) async {
    got.add(body);
    return ok;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final file = File('${Directory.systemTemp.path}/hazel-diag.txt');
  late _Api api;

  setUp(() {
    PackageInfo.setMockInitialValues(appName: 'Hazel', packageName: 'x', version: '9.9.9', buildNumber: '1', buildSignature: '');
    api = _Api();
    Diag.server = () => api;
    Diag.on = true;
    Diag.reset();
    Diag.init();
  });
  tearDown(() {
    Diag.reset();
    Diag.on = false;
    MediaProxy.trace = null;
  });
  Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 60));

  test('平时只记不发；出了事马上发，带着之前的经过和本机代理在等什么', () async {
    Diag.add('open film=7 /k/s-abcd-ABCDEFGHIJKL/x');
    MediaProxy.trace!('up-open bytes=100-');
    MediaProxy.trace!('chunk 0 +1024 fly=0 win=0');
    MediaProxy.trace!('chunk-end 0 1024/1024');
    MediaProxy.trace!('chunk-end 1024 2048/2048');
    await settle();
    expect(api.got, isEmpty);
    expect(file.existsSync(), isFalse, reason: '平时不写盘');

    Diag.trouble('SLOW seek to=60.0');
    await settle();
    expect(api.got.length, 1);
    final e = (api.got.first['events'] as List).join('\n');
    expect(api.got.first['trouble'], isTrue);
    expect(e, contains('open film=7'));
    expect(e, isNot(contains('ABCDEFGHIJKL')), reason: '会话不进记录');
    expect(e, contains('SLOW seek to=60.0'));
    expect(e, contains('up-open bytes=100-'));
    expect(e, contains('got 2 blocks 3KB'), reason: '连着的块并成一行');
    expect(e, contains('readers='));
    expect(file.existsSync(), isFalse, reason: '发成了就不留底');
  });

  test('接连出事不接连发；没发成的留在盘上，下次打开补发', () async {
    api.ok = false;
    Diag.trouble('STALL 2s first');
    await settle();
    Diag.trouble('STALL 2s second');
    await settle();
    expect(api.got.length, 1, reason: '两分钟里只发一次');
    final left = file.readAsStringSync();
    expect(left, contains('first'));
    expect(left, contains('second'));

    // 重新打开：读回来，补发时带着上回的
    Diag.reset();
    file.writeAsStringSync(left);
    api.ok = true;
    Diag.init();
    Diag.trouble('STALL 2s third');
    await settle();
    final e = (api.got.last['events'] as List).join('\n');
    expect(e, contains('prev| '));
    expect(e, contains('second'));
    expect(e, contains('third'));
  });
}
