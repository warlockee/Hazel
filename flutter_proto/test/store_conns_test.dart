import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hazel/api.dart';
import 'package:hazel/store.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('多台服务器：各自的令牌和收藏分开存，重启后还在', () async {
    // 老版本存下来的样子：只有正连着的一台
    SharedPreferences.setMockInitialValues({
      'state_v1': jsonEncode({'server': 'https://a.example', 'token': 'ta', 'name': '甲', 'favs': [1, 2]}),
    });
    final st = Store.i;
    await st.load();
    expect(st.conns.map((c) => c.server), ['https://a.example']);
    // 打开 App 不自动进：要在列表里选
    expect(st.api, isNull);
    st.enter(st.conns.single);
    expect(st.favs, [1, 2]);

    // 再连一台：A 留着，B 的收藏从空开始
    st.signedIn(Api('https://b.example', 'tb'), {'nickname': '乙'});
    expect(st.server, 'https://b.example');
    expect(st.favs, isEmpty);
    st.toggleFav(9);

    // 不退出、直接换到 A 再换回 B（播放页左上角的菜单）：各自的收藏不串
    st.enter(st.conns.firstWhere((c) => c.server == 'https://a.example'));
    expect(st.favs, [1, 2]);
    st.enter(st.conns.firstWhere((c) => c.server == 'https://b.example'));
    expect(st.token, 'tb');
    expect(st.favs, [9]);

    // 换回 A
    st.leave();
    expect(st.api, isNull);
    st.enter(st.conns.firstWhere((c) => c.server == 'https://a.example'));
    expect(st.token, 'ta');
    expect(st.favs, [1, 2]);

    // 断开 A：条目和收藏留着，令牌作废
    st.signOut();
    final a = st.conns.firstWhere((c) => c.server == 'https://a.example');
    expect(a.token, '');
    expect(a.lib['favs'], [1, 2]);

    // 「重启」：从存下来的重新读
    await Future<void>.delayed(const Duration(milliseconds: 50));
    final saved = (await SharedPreferences.getInstance()).getString('state_v1')!;
    SharedPreferences.setMockInitialValues({'state_v1': saved});
    await st.load();
    expect(st.api, isNull);
    expect(st.conns.length, 2);
    final b = st.conns.firstWhere((c) => c.server == 'https://b.example');
    expect(b.token, 'tb');
    expect(b.lib['favs'], [9]);

    // 别名存得住，断开重连也不丢
    st.rename(b, ' 家里的 NAS ');
    expect(st.labelOf('https://b.example'), '家里的 NAS');
    expect(st.labelOf('https://a.example'), 'a.example');

    // 给 A 重新输码：原来的收藏接上
    st.signedIn(Api('https://a.example', 'ta2'), {'nickname': '甲'});
    expect(st.favs, [1, 2]);
    expect(st.conns.length, 2);
  });
}
