// The number squares of the marketing pages (owner 2026-12-25): one size, three a row on the phone, more on a wider screen.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jph_real_estate_hr/jph/widgets/jph_form_ui.dart';
import 'package:jph_real_estate_hr/jph/widgets/stat_grid.dart';

Future<List<Rect>> show(WidgetTester t, double width, int n) async {
  t.view.physicalSize = Size(width, 2000);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(MaterialApp(
    home: Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        body: ListView(padding: const EdgeInsets.all(16), children: [
          StatGrid(children: [
            for (var i = 0; i < n; i++)
              StatBox(key: ValueKey(i), isDark: true, label: i == 0 ? 'المشروع صرف على التسويق' : 'حجوزات', value: i == 0 ? '12,345,678 جنيه' : '$i', hint: i == 1 ? 'تكلفة العميل: 1,250 جنيه' : null),
          ]),
        ]),
      ),
    ),
  ));
  expect(t.takeException(), isNull, reason: 'nothing overflows at $width');
  return [for (var i = 0; i < n; i++) t.getRect(find.byKey(ValueKey(i)))];
}

void main() {
  int perRow(List<Rect> r) => r.where((x) => (x.top - r.first.top).abs() < 1).length;

  for (final w in [320.0, 360.0, 412.0, 513.0]) {
    testWidgets('phone $w: three a row, one width, one height in a row, the whole width', (t) async {
      final r = await show(t, w, 6);
      expect(perRow(r), 3);
      for (final x in r) {
        expect(x.width, closeTo(r.first.width, 0.5));
      }
      expect({for (final x in r.take(3)) x.height.round()}.length, 1);
      expect(r.first.right, closeTo(w - 16, 0.5));
      expect(r[2].left, closeTo(16, 0.5));
    });
  }

  testWidgets('a wider screen takes more a row, in even rows', (t) async {
    expect(perRow(await show(t, 1280, 6)), 6);
    expect(perRow(await show(t, 1000, 6)), 3, reason: '5 fit, but 5 + 1 is not even');
    expect(perRow(await show(t, 1000, 7)), 4);
  });

  testWidgets('one or two squares keep the size of the others', (t) async {
    final r = await show(t, 412, 2);
    expect(r.first.width, lessThan(130));
  });

  testWidgets('the sale page: its icon squares fit three a row on a small phone, one height', (t) async {
    t.view.physicalSize = const Size(320, 1200);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ListView(padding: const EdgeInsets.all(32), children: [
          StatGrid(children: [
            for (final l in ['السعر', 'المقدم المدفوع', 'المحصّل', 'الباقي'])
              KeyedSubtree(key: ValueKey(l), child: JphUi.stat(true, l, '12,345,678 / 12,345,678 جنيه', Icons.sell_rounded, Colors.orange)),
          ]),
        ]),
      ),
    ));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    Rect r(String l) => t.getRect(find.byKey(ValueKey(l)));
    expect(r('السعر').top, r('المحصّل').top);
    expect(r('السعر').height, r('المقدم المدفوع').height);
    expect(r('الباقي').top, greaterThan(r('السعر').top));
  });
}
