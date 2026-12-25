// 只有挑出来的东西变了才重画
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hazel/picked.dart';

void main() {
  testWidgets('位置每 0.1 秒变一次，显示的秒数变了才重画；换了来源跟着换', (t) async {
    final a = ValueNotifier(0), b = ValueNotifier(50000);
    var built = 0;
    Widget w(ValueNotifier<int> of) => Directionality(
        textDirection: TextDirection.ltr,
        child: Picked(of: of, pick: (int ms) => ms ~/ 1000, builder: (_, ms) {
          built++;
          return Text('${ms ~/ 1000}');
        }));
    await t.pumpWidget(w(a));
    for (var i = 1; i <= 100; i++) {
      a.value = i * 100;
      await t.pump();
    }
    expect(find.text('10'), findsOneWidget);
    expect(built, 11, reason: '10 秒里报了 100 次，只画第一次和 10 次换秒');
    await t.pumpWidget(w(b));
    expect(find.text('50'), findsOneWidget);
    b.value = 51000;
    await t.pump();
    expect(find.text('51'), findsOneWidget);
    final n = built;
    a.value = 99000;
    await t.pump();
    expect(built, n, reason: '旧的来源不再听');
  });
}
