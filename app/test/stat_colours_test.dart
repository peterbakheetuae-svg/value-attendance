// The number squares (JphUi.stat — «لوحة السيلز», the finance and project pages) in both modes (owner 2026-12-26: they were
// faint in the light one): every data colour reads on its own square, and on the light mode the square is solid.
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jph_real_estate_hr/jph/pages/leads/leads_api.dart' show pill;
import 'package:jph_real_estate_hr/jph/theme/appearance.dart';
import 'package:jph_real_estate_hr/jph/widgets/glass_ui.dart';
import 'package:jph_real_estate_hr/jph/widgets/jph_form_ui.dart';

double contrast(Color a, Color b) {
  final x = a.computeLuminance() + 0.05, y = b.computeLuminance() + 0.05;
  return x > y ? x / y : y / x;
}

void main() {
  final colours = <String, Color>{
    'info': Ar.info, 'accent': Ar.accent, 'red': Ar.red, 'amber': Ar.amber, 'green': Ar.green, 'tan': Ar.tan, 'grey': Ar.grey,
    'violet': const Color(0xFFB28DFF), 'teal': const Color(0xFF3FC1C9), 'yellow': Colors.yellow, 'white': Colors.white, 'black': Colors.black,
  };

  test('light: the number reads on its square (4.5) and the square lets nothing through', () {
    for (final e in colours.entries) {
      expect(contrast(JphUi.ink(false, e.value), JphUi.statFill(false, e.value)), greaterThanOrEqualTo(4.5), reason: e.key);
      expect(JphUi.statFill(false, e.value).a, 1.0, reason: e.key);
    }
  });

  test('dark: nothing changed', () {
    for (final c in colours.values) {
      expect(JphUi.ink(true, c), c);
      expect(JphUi.statFill(true, c), c.withOpacity(0.2));
    }
  });

  testWidgets('the square uses them: its number, its icon and its name', (t) async {
    await t.pumpWidget(MaterialApp(home: Scaffold(body: SizedBox(width: 110, child: JphUi.stat(false, 'كل العملاء', '1980', Icons.groups_rounded, Ar.info)))));
    await t.pumpAndSettle();
    final fill = JphUi.statFill(false, Ar.info);
    expect(contrast(t.widget<Icon>(find.byType(Icon)).color!, fill), greaterThanOrEqualTo(4.5));
    for (final s in ['كل العملاء', '1980']) {
      expect(contrast(t.widget<RichText>(find.descendant(of: find.text(s), matching: find.byType(RichText))).text.style!.color!, fill), greaterThanOrEqualTo(4.5), reason: s);
    }
  });

  for (final dark in [false, true]) {
    testWidgets('a chip and a pill read on themselves (${dark ? 'dark' : 'light'})', (t) async {
      final was = Appearance.dark;
      Appearance.dark = dark;
      addTearDown(() => Appearance.dark = was);
      for (final e in {'info': Ar.info, 'red': Ar.red, 'amber': Ar.amber, 'green': Ar.green, 'accent': Ar.accent}.entries) {
        await t.pumpWidget(MaterialApp(home: Material(child: Column(children: [JphUi.chip('شارة', e.value), pill('كبسولة', e.value)]))));
        for (final s in ['شارة', 'كبسولة']) {
          final ink = t.widget<RichText>(find.descendant(of: find.text(s), matching: find.byType(RichText))).text.style!.color!;
          final box = t.widget<Container>(find.ancestor(of: find.text(s), matching: find.byType(Container)).first).decoration! as BoxDecoration;
          if (dark) {
            expect(ink, e.value, reason: 'the dark one keeps its own bright colour');
          } else {
            expect(box.color!.a, 1.0, reason: 'solid: the page picture does not show through');
            expect(contrast(ink, box.color!), greaterThanOrEqualTo(4.5), reason: '${e.key} $s');
          }
        }
      }
    });
  }

  testWidgets('squares side by side are one height, a long amount included', (t) async {
    await t.pumpWidget(MaterialApp(
      home: Material(
        child: Row(children: [
          for (final (l, v) in [('إجمالي المبالغ', '4000.00 جنيه'), ('إجمالي الطلبات', '2')]) Expanded(child: JphUi.stat(false, l, v, Icons.list_alt_rounded, Ar.info, size: 22)),
        ]),
      ),
    ));
    await t.pumpAndSettle();
    final h = [for (final l in ['إجمالي المبالغ', 'إجمالي الطلبات']) t.getSize(find.ancestor(of: find.text(l), matching: find.byType(Container)).first).height];
    expect(h[0], closeTo(h[1], 1));
  });

  test('no page draws a square of its own again', () {
    final own = [
      for (final f in Directory('lib/jph/pages').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart')))
        if (f.readAsStringSync().contains(RegExp(r'_buildStatCard\(\{[^{]*bgColor'))) f.path,
    ];
    expect(own, isEmpty, reason: 'JphUi.stat is the square');
  });
}
