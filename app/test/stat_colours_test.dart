// The number squares (JphUi.stat — «لوحة السيلز», the finance and project pages) in both modes (owner 2026-12-26: they were
// faint in the light one): every data colour reads on its own square, and on the light mode the square is solid.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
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
}
