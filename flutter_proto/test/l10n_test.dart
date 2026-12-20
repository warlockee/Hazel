import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// 中英文案要一一对应：key 一样、花括号里的变量一样
void main() {
  Map<String, dynamic> arb(String f) => jsonDecode(File('lib/l10n/$f').readAsStringSync()) as Map<String, dynamic>;
  Set<String> vars(String s) => RegExp(r'\{(\w+)[,}]').allMatches(s).map((m) => m.group(1)!).where((v) => v != 'other').toSet();

  test('中英文的 key 和变量一致', () {
    final zh = arb('app_zh.arb'), en = arb('app_en.arb');
    final zk = zh.keys.where((k) => !k.startsWith('@')).toSet(), ek = en.keys.where((k) => !k.startsWith('@')).toSet();
    expect(ek.difference(zk), isEmpty, reason: '英文多出来的');
    expect(zk.difference(ek), isEmpty, reason: '英文缺的');
    for (final k in zk) {
      expect(vars(en[k] as String), vars(zh[k] as String), reason: k);
    }
  });

  test('英文里没有残留的中文', () {
    final en = arb('app_en.arb');
    for (final e in en.entries.where((e) => !e.key.startsWith('@'))) {
      expect(RegExp(r'[一-鿿]').hasMatch(e.value as String), isFalse, reason: e.key);
    }
  });
}
