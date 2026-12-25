import 'dart:math' as math;

import 'package:flutter/material.dart' hide Text;

import 'jph_form_ui.dart';
import 'package:jph_real_estate_hr/jph/l10n/tx_text.dart';

/// Number squares of ONE size (owner 2026-12-25): three a row on the phone, more as the screen gets wider, the whole width
/// always used, and every square as tall as the tallest one of the grid's row.
class StatGrid extends StatelessWidget {
  final List<Widget> children;
  final double spacing;
  /// the narrowest a square gets before the row takes one less (never under three a row)
  final double minTile;
  const StatGrid({super.key, required this.children, this.spacing = 10, this.minTile = 170});

  /// squares a row for [n] squares in [width]: the rows are kept even (6 squares never go 5 + 1)
  static int colsFor(double width, int n, {double minTile = 170, double spacing = 10}) {
    if (n <= 3) return math.max(n, 1);
    final fit = math.max(3, ((width + spacing) / (minTile + spacing)).floor());
    if (fit >= n) return n;
    final rows = (n / fit).ceil();
    return math.max(3, (n / rows).ceil());
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        // one or two squares keep the size of a third of the phone's row — they are not blown up
        final cols = math.max(3, colsFor(box.maxWidth, children.length, minTile: minTile, spacing: spacing));
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (var i = 0; i < children.length; i += cols) ...[
            if (i > 0) SizedBox(height: spacing),
            IntrinsicHeight(
              child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                for (var j = 0; j < cols; j++) ...[
                  if (j > 0) SizedBox(width: spacing),
                  Expanded(child: i + j < children.length ? children[i + j] : const SizedBox.shrink()),
                ],
              ]),
            ),
          ],
        ]);
      });
}

/// one square: its name, its number (made smaller rather than cut), a small line under it
class StatBox extends StatelessWidget {
  final bool isDark;
  final String label, value;
  final Color? color;
  final String? hint;
  const StatBox({super.key, required this.isDark, required this.label, required this.value, this.color, this.hint});

  @override
  Widget build(BuildContext context) => Container(
        constraints: const BoxConstraints(minHeight: 92),
        padding: const EdgeInsets.all(10),
        decoration: JphUi.box(isDark),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
          Text(label, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: JphUi.sub(isDark))),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: AlignmentDirectional.centerStart,
            child: Text(value, maxLines: 1, style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900, color: color ?? JphUi.text(isDark))),
          ),
          if ((hint ?? '').isNotEmpty)
            Text(hint!, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, color: JphUi.sub(isDark))),
        ]),
      );
}
