import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hazel/licenses.dart';

// 「开源许可」页：App 里另带的原生库（播放内核 libmpv、网络内核）Flutter 看不见，要我们自己登记。
// 条目从 assets/licenses/ 来（scripts/licenses.py 生成）；这里核对它们登记得进去、版本和编译脚本 / go.mod 里钉住的一致。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final texts = [for (final f in Directory('assets/licenses').listSync().whereType<File>()) f.readAsStringSync()];

  test('每个文件登记成一条，App 自己的说明排第一，LGPL 的几个带着许可全文', () async {
    final got = <String, String>{};
    await for (final e in nativeLicenses()) {
      got[e.packages.single] = e.paragraphs.map((p) => p.text).join('\n');
    }
    expect(got.length, texts.length);
    expect(got.keys.first, 'Hazel');
    expect(got['Hazel'], contains('github.com/warlockee/Hazel/tree/main/scripts/libmpv'));
    for (final name in ['mpv', 'GNU FriBidi', 'libplacebo']) {
      expect(got[name], contains('GNU LESSER GENERAL PUBLIC LICENSE'), reason: name);
      expect(got[name], contains('Version 2.1, February 1999'), reason: name);
    }
    // LGPL 第 3 版 = GPL 第 3 版加几条额外许可，两份都要带
    expect(got['FFmpeg'], contains('GNU LESSER GENERAL PUBLIC LICENSE'));
    expect(got['FFmpeg'], contains('Version 3, 29 June 2007'));
    expect(got['FFmpeg'], contains('GNU GENERAL PUBLIC LICENSE'));
    for (final f in ['EB Garamond', 'Noto Serif SC']) {
      expect(got[f], contains('SIL OPEN FONT LICENSE Version 1.1'), reason: f);
    }
    expect(got['quic-go'], contains('Permission is hereby granted'));
    for (final e in got.entries) {
      expect(e.value.length, greaterThan(300), reason: '${e.key} 的正文太短，像是没取到');
    }
  });

  test('编译脚本里钉住的每个库都有条目，版本一致', () {
    final get = RegExp(r'^\s*get\s+(\S+)\s+(\S+)\s+(https://\S+)', multiLine: true);
    var n = 0;
    for (final script in ['desktop', 'android']) {
      for (final m in get.allMatches(File('../scripts/libmpv/$script/build.sh').readAsStringSync())) {
        final url = m.group(3)!.replaceFirst(RegExp(r'\.git$'), ''), tag = m.group(2)!;
        final hit = texts.any((t) => t.contains(' - $url (tag ') && RegExp('\\(tag [^)]*${RegExp.escape(tag)}[,)]').hasMatch(t));
        expect(hit, isTrue, reason: '$script 版的 ${m.group(1)} $tag 没有对应的许可条目（重跑 scripts/licenses.py）');
        n++;
      }
    }
    expect(n, greaterThan(20));
  });

  test('网络内核 go.mod 里的每个模块都有条目，版本一致', () {
    final mods = RegExp(r'^\s+(\S+\.\S+/\S+)\s+(v\S+)', multiLine: true).allMatches(File('../net/go.mod').readAsStringSync()).toList();
    expect(mods.length, greaterThan(5));
    // 只有服务器用到的，App 里没有（scripts/licenses.py 里有同一份）
    const serverOnly = {'github.com/apernet/quic-go', 'github.com/andybalholm/brotli', 'github.com/klauspost/compress', 'github.com/refraction-networking/utls'};
    for (final m in mods.where((m) => !serverOnly.contains(m.group(1)))) {
      expect(texts.any((t) => t.contains('\n${m.group(1)}@${m.group(2)}\n')), isTrue, reason: '${m.group(1)}@${m.group(2)}（重跑 scripts/licenses.py）');
    }
  });

  testWidgets('许可页打开后，Hazel 的说明在最前面，mpv 和 FFmpeg 找得到', (tester) async {
    LicenseRegistry.reset();
    registerNativeLicenses();
    await tester.pumpWidget(MaterialApp(
      home: Builder(builder: (c) => TextButton(onPressed: () => showLicensePage(context: c, applicationName: 'Hazel', applicationVersion: '1.0.0'), child: const Text('go'))),
    ));
    await tester.tap(find.text('go'));
    // 读资源是真的异步，许可页又是一条一条排版的：两边轮着推，直到列表出来
    for (var i = 0; i < 200 && find.byType(ListTile).evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 50));
    }
    final tiles = tester.widgetList<ListTile>(find.byType(ListTile)).toList();
    expect((tiles.first.title as Text).data, 'Hazel');
    await tester.scrollUntilVisible(find.text('FFmpeg'), 100);
    expect(find.text('FFmpeg'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('mpv'), 300);
    expect(find.text('mpv'), findsOneWidget);
  });
}
