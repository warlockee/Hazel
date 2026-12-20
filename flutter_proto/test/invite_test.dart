import 'package:flutter_test/flutter_test.dart';
import 'package:hazel/invite.dart';

void main() {
  test('分享链接：服务器和码都在 # 后面', () {
    final link = Invite.link('http://192.168.1.10:17680/', 'abcd-efgh-2345');
    expect(link, 'https://get.hazel.direct/join#s=http%3A%2F%2F192.168.1.10%3A17680&c=ABCDEFGH2345');
    final i = Invite.parse(link)!;
    expect(i.server, 'http://192.168.1.10:17680');
    expect(i.code, 'ABCDEFGH2345');
    expect(i.formatted, 'ABCD-EFGH-2345');
  });
  test('App 链接 hazel://connect', () {
    final i = Invite.parse('hazel://connect?s=https%3A%2F%2Fmedia.example.com&c=ABCDEFGH2345')!;
    expect(i.server, 'https://media.example.com');
    expect(Invite.parse('hazel://connect?c=ABCDEFGH2345')!.server, isNull);
  });
  test('只有连接码', () {
    expect(Invite.parse(' abcd-efgh-2345 ')!.code, 'ABCDEFGH2345');
    expect(Invite.parse('ABCD-EFGH'), isNull);
    expect(Invite.parse('https://example.com/page'), isNull);
  });
  test('只认 http/https 服务器', () {
    expect(Invite.parse('https://get.hazel.direct/join#s=javascript%3Aalert(1)&c=ABCDEFGH2345')!.server, isNull);
    expect(Invite.parse('https://get.hazel.direct/join#s=ftp%3A%2F%2Fx&c=ABCDEFGH2345')!.server, isNull);
  });
  test('手填地址补协议', () {
    expect(Invite.normServer('media.example.com'), 'https://media.example.com');
    expect(Invite.normServer('192.168.1.10:17680'), 'http://192.168.1.10:17680');
    expect(Invite.normServer('nas.local:17680/'), 'http://nas.local:17680');
    expect(Invite.normServer('nas:17680'), 'http://nas:17680');
    expect(Invite.normServer('localhost:17680'), 'http://localhost:17680');
    expect(Invite.normServer('http://nas:17680/'), 'http://nas:17680');
    expect(Invite.normServer('  '), isNull);
    expect(Invite.normServer('ftp://x'), isNull);
  });
  test('显示用的主机名', () {
    expect(serverLabel('https://media.example.com'), 'media.example.com');
    expect(serverLabel('http://192.168.1.10:17680'), '192.168.1.10:17680');
  });
  test('邀请里的服务器指纹和地址提示', () {
    final fp = 'a' * 52;
    final link = Invite.link('http://192.168.1.10:17680', 'ABCD2345WXYZ', fp: fp, hints: ['192.168.1.10:17681']);
    expect(link, '$joinBase#s=http%3A%2F%2F192.168.1.10%3A17680&c=ABCD2345WXYZ&f=$fp&h=192.168.1.10:17681');
    final inv = Invite.parse(link)!;
    expect(inv.server, 'http://192.168.1.10:17680');
    expect(inv.fp, fp);
    expect(inv.hints, ['192.168.1.10:17681']);
    // 只有指纹的服务器
    final d = Invite.parse('$joinBase#s=${Uri.encodeComponent('hazel:$fp')}&c=ABCD2345WXYZ&f=$fp')!;
    expect(d.server, 'hazel:$fp');
    expect(d.hints, isEmpty);
    // 不像样的指纹、提示都丢掉；老链接照常
    final bad = Invite.parse('$joinBase#s=https%3A%2F%2Fm.example.com&c=ABCD2345WXYZ&f=nope&h=evil.example.com:1,10.0.0.2:17681')!;
    expect(bad.fp, isNull);
    expect(bad.hints, ['10.0.0.2:17681']);
    expect(Invite.parse('$joinBase#s=https%3A%2F%2Fm.example.com&c=ABCD2345WXYZ')!.fp, isNull);
    expect(Invite.link('https://m.example.com', 'ABCD2345WXYZ'), '$joinBase#s=https%3A%2F%2Fm.example.com&c=ABCD2345WXYZ');
  });

  test('手填地址：中文输入法打出来的全角句号、冒号、数字按半角的认', () {
    expect(Invite.normServer('10。0。2。2：18096'), 'http://10.0.2.2:18096');
    expect(Invite.normServer('ｍｅｄｉａ．example．com'), 'https://media.example.com');
    expect(Invite.normServer(' https：／／media.example.com／ '), 'https://media.example.com');
    // 拼音输入法把字母转成了汉字：不当地址收（界面上会提示地址不对）
    expect(Invite.normServer('的魔.哈在了.direct'), isNull);
    expect(Invite.normServer('我的服务器'), isNull);
  });
}
