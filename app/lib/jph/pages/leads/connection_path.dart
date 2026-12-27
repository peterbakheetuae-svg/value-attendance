import 'package:flutter/material.dart' hide Text;

import '../../widgets/filter_tab.dart';
import '../../widgets/glass_ui.dart';
import '../../widgets/jph_form_ui.dart';
import 'leads_api.dart' show tr;
import 'package:jph_real_estate_hr/jph/l10n/tx_text.dart';

/// «خط سير الليد» (الربط, owner 2026-12-27): a connection as the steps a lead goes through, one under the other — green when
/// the step works, amber when something waits for a decision, red when it is stopped, with the fault in words beside its fix.
enum PathState { ok, wait, bad, off }

Color pathColor(bool isDark, PathState s) => switch (s) {
      PathState.ok => Glass.goodOn(isDark),
      PathState.wait => isDark ? Glass.amber : const Color(0xFF8A5A00),
      PathState.bad => isDark ? Glass.bad : const Color(0xFFB3261E),
      PathState.off => JphUi.sub(isDark),
    };

Text pathText(bool isDark, String s, {double size = 14.5, FontWeight w = FontWeight.w800, Color? color}) =>
    Text(s, style: TextStyle(fontSize: size, fontWeight: w, color: color ?? JphUi.text(isDark), height: 1.45));

Text pathSub(bool isDark, String s, {Color? color}) => pathText(isDark, s, size: 13, w: FontWeight.w600, color: color ?? JphUi.sub(isDark));

Widget pathIcon(bool isDark, IconData i, String tip, VoidCallback? f) => IconButton(
    tooltip: tip, onPressed: f, visualDensity: VisualDensity.compact, icon: Icon(i, size: 21, color: isDark ? Glass.accentText : Glass.blue));

/// a card inside a step; [state] colours it (null: the plain glass tile)
Widget pathTile(bool isDark, List<Widget> children, {PathState? state}) {
  final c = state == null ? null : pathColor(isDark, state);
  return Container(
    margin: const EdgeInsets.only(top: 8),
    padding: const EdgeInsets.all(12),
    decoration: c == null
        ? Glass.tile(isDark, r: 14)
        : BoxDecoration(color: c.withValues(alpha: isDark ? 0.14 : 0.08), borderRadius: BorderRadius.circular(14), border: Border.all(color: c.withValues(alpha: 0.6))),
    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
  );
}

/// one fault, in words, and the button that fixes it
Widget pathFault(bool isDark, String text, {PathState state = PathState.bad, String? fix, IconData icon = Icons.build_rounded, VoidCallback? onFix}) =>
    pathTile(isDark, state: state, [
      pathText(isDark, text, size: 13, w: FontWeight.w700, color: pathColor(isDark, state)),
      if (fix != null) ...[
        const SizedBox(height: 10),
        Align(alignment: AlignmentDirectional.centerStart, child: FilterTab(isDark: isDark, icon: icon, label: fix, onTap: onFix)),
      ],
    ]);

class PathStep {
  final IconData icon;
  final PathState state;
  final String title;
  final String sub;
  final List<Widget> actions;
  final List<Widget> children;

  /// opens / closes the step's own list (null: nothing to open)
  final VoidCallback? onToggle;
  final bool open;
  const PathStep({required this.icon, required this.state, required this.title, this.sub = '', this.actions = const [], this.children = const [], this.onToggle, this.open = false});
}

class ConnectionPath extends StatelessWidget {
  final bool isDark;
  final List<PathStep> steps;

  /// the main button, then «متقدم»
  final String actionLabel;
  final IconData actionIcon;
  final VoidCallback? onAction;
  final bool advancedOpen;
  final VoidCallback onAdvanced;
  final List<Widget> advanced;

  const ConnectionPath({
    super.key,
    required this.isDark,
    required this.steps,
    required this.actionLabel,
    required this.actionIcon,
    required this.onAction,
    required this.advancedOpen,
    required this.onAdvanced,
    required this.advanced,
  });

  Widget _step(PathStep s, PathStep? next) {
    final c = pathColor(isDark, s.state);
    // a Stack, not IntrinsicHeight: a step may hold any list, and the line simply follows the height it takes
    return Stack(children: [
      if (next != null)
        PositionedDirectional(start: 20, top: 46, bottom: 4, width: 2.5, child: ColoredBox(color: pathColor(isDark, next.state))),
      Container(
        width: 42,
        height: 42,
        decoration: BoxDecoration(shape: BoxShape.circle, color: c.withValues(alpha: 0.14), border: Border.all(color: c, width: 1.6)),
        child: Icon(s.icon, size: 21, color: c),
      ),
      Padding(
        padding: EdgeInsetsDirectional.only(start: 54, bottom: next == null ? 0 : 20),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          InkWell(
            onTap: s.onToggle,
            borderRadius: BorderRadius.circular(12),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 44),
              child: Row(children: [
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
                  pathText(isDark, s.title),
                  if (s.sub.isNotEmpty) pathSub(isDark, s.sub),
                ])),
                ...s.actions,
                if (s.onToggle != null)
                  Padding(
                    padding: const EdgeInsets.all(8),
                    child: Icon(s.open ? Icons.expand_less_rounded : Icons.expand_more_rounded, size: 24, color: JphUi.sub(isDark)),
                  ),
              ]),
            ),
          ),
          ...s.children,
        ]),
      ),
    ]);
  }

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (final (i, s) in steps.indexed) _step(s, i + 1 < steps.length ? steps[i + 1] : null),
        const SizedBox(height: 18),
        Row(children: [
          FilterTab(isDark: isDark, expand: true, selected: true, icon: actionIcon, label: actionLabel, onTap: onAction),
          const SizedBox(width: 8),
          FilterTab(isDark: isDark, icon: Icons.tune_rounded, label: tr('متقدم'), selected: advancedOpen, onTap: onAdvanced),
        ]),
        if (advancedOpen) pathTile(isDark, advanced),
      ]);
}
