import 'dart:math' as math;

import 'package:flutter/material.dart' hide Text;

import 'jph_form_ui.dart';
import 'package:jph_real_estate_hr/jph/l10n/tx_text.dart';

/// The bars of the sales reports and the marketing board. Colours by meaning: still worked on · booked or done · cancelled
/// (always with their names beside them), each readable on its own background.
Color barOpen(bool isDark) => isDark ? const Color(0xFF3987E5) : const Color(0xFF2A78D6);
Color barWon(bool isDark) => isDark ? const Color(0xFF2FA36B) : const Color(0xFF1B8A57);
Color barLost(bool isDark) => isDark ? const Color(0xFF85837D) : const Color(0xFFB8B3AA);

String thousands(num v) => '${v.round()}'.replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');

/// [v] of [max], from the start of the line
Widget barFill(num v, num max, Color c, {double h = 14}) => Align(
      alignment: AlignmentDirectional.centerStart,
      child: FractionallySizedBox(
        widthFactor: max <= 0 || v <= 0 ? 0 : (v / max).clamp(0.012, 1).toDouble(),
        child: Container(height: h, decoration: BoxDecoration(color: c, borderRadius: const BorderRadiusDirectional.horizontal(end: Radius.circular(4)))),
      ),
    );

/// parts of one whole, a thin gap between them
Widget barSplit(List<(num, Color)> parts, {double h = 12}) => Row(children: [
      for (final (i, p) in parts.where((x) => x.$1 > 0).indexed) ...[
        if (i > 0) const SizedBox(width: 2),
        Expanded(flex: math.max(1, p.$1.round()), child: Container(height: h, color: p.$2)),
      ],
    ]);

/// one line of a comparison: the name, its bar, its number at the end of it
Widget barRank(bool isDark, String label, num v, num max, {VoidCallback? onTap, bool on = false}) => InkWell(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: onTap == null ? 34 : 42),
        child: Row(children: [
          Expanded(
            flex: 4,
            child: Text(label, maxLines: 2, overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 13, fontWeight: on ? FontWeight.w900 : FontWeight.w600, color: on ? JphUi.primary(isDark) : JphUi.text(isDark))),
          ),
          const SizedBox(width: 8),
          Expanded(flex: 6, child: barFill(v, max, barOpen(isDark))),
          SizedBox(width: 46, child: Text(thousands(v), textAlign: TextAlign.end, style: TextStyle(fontWeight: FontWeight.w900, color: JphUi.text(isDark)))),
        ]),
      ),
    );

/// a measure: its name and number, its bar under them
Widget barMeasure(bool isDark, String label, num v, num max, Color c, {String? note}) => Padding(
      padding: const EdgeInsets.only(bottom: 11),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(
            child: Wrap(spacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
              Text(label, style: TextStyle(color: JphUi.text(isDark))),
              if (note != null) Text(note, style: TextStyle(fontSize: 12.5, color: JphUi.sub(isDark))),
            ]),
          ),
          const SizedBox(width: 8),
          Text(thousands(v), style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: JphUi.text(isDark))),
        ]),
        const SizedBox(height: 4),
        barFill(v, max, c),
      ]),
    );

/// a column for each value; an empty label leaves its place empty
Widget barColumns(bool isDark, List<num> v, List<String> labels, {bool allNumbers = true, double h = 150}) {
  final max = v.fold<num>(0, (a, b) => b > a ? b : a);
  return Column(children: [
    SizedBox(
      height: h,
      child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
        for (final x in v)
          Expanded(
            child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
              if (x > 0 && (allNumbers || x == max))
                SizedBox(height: 20, child: OverflowBox(maxWidth: 60, child: Text(thousands(x), style: TextStyle(fontSize: allNumbers && v.length > 8 ? 10.5 : 12.5, fontWeight: FontWeight.w900, color: JphUi.text(isDark))))),
              Container(
                height: max == 0 || x == 0 ? 0 : math.max(2, (h - 24) * x / max).toDouble(),
                constraints: const BoxConstraints(maxWidth: 24),
                margin: const EdgeInsets.symmetric(horizontal: 1),
                decoration: BoxDecoration(color: barOpen(isDark), borderRadius: const BorderRadius.vertical(top: Radius.circular(4))),
              ),
            ]),
          ),
      ]),
    ),
    Container(height: 1, color: JphUi.sub(isDark).withOpacity(0.4)),
    const SizedBox(height: 5),
    Row(children: [
      for (final l in labels)
        Expanded(
          child: labels.contains('')
              ? SizedBox(height: 18, child: OverflowBox(maxWidth: 60, child: Text(l, softWrap: false, style: TextStyle(fontSize: 11.5, color: JphUi.sub(isDark)))))
              : Padding(padding: const EdgeInsets.symmetric(horizontal: 2), child: FittedBox(fit: BoxFit.scaleDown, child: Text(l, style: TextStyle(fontSize: 11.5, color: JphUi.sub(isDark))))),
        ),
    ]),
  ]);
}

/// the groups of a report page: [tabs] = (its name, its icon, how many wait in it), one of them [on]
Widget barTabs(bool isDark, List<(String, IconData, int)> tabs, int on, void Function(int) pick) => Container(
      padding: const EdgeInsets.all(5),
      decoration: JphUi.box(isDark),
      child: Row(children: [
        for (final (i, x) in tabs.indexed)
          Expanded(
            child: InkWell(
              key: ValueKey('tab-$i'),
              borderRadius: BorderRadius.circular(14),
              onTap: i == on ? null : () => pick(i),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                height: 46,
                padding: const EdgeInsets.symmetric(horizontal: 5),
                decoration: BoxDecoration(color: i == on ? JphUi.primary(isDark) : Colors.transparent, borderRadius: BorderRadius.circular(14)),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(x.$2, size: 19, color: i == on ? Colors.white : JphUi.primary(isDark)),
                    const SizedBox(width: 6),
                    Text(x.$1, maxLines: 1, style: TextStyle(fontWeight: FontWeight.w800, color: i == on ? Colors.white : JphUi.text(isDark))),
                    if (x.$3 > 0) ...[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
                        decoration: BoxDecoration(color: i == on ? Colors.white : JphUi.primary(isDark), borderRadius: BorderRadius.circular(20)),
                        child: Text('${x.$3}', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w900, color: i == on ? JphUi.primary(isDark) : Colors.white)),
                      ),
                    ],
                  ]),
                ),
              ),
            ),
          ),
      ]),
    );
