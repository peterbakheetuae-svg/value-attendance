import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart' hide Text;
import 'package:flutter/services.dart';
import 'package:jph_real_estate_hr/jph/l10n/tx_text.dart';

/// The 6-digit linking code (owner 2027-01-02, after the «OTP verification» video): a lock in a ring of six parts, each
/// box wired to it — a digit lights its wire and its part of the ring; the button closes into a spinner while the code is
/// checked, then everything turns green («Code verified») or red and the digits fall away.
/// [verify] / [resend] answer as the API does ({success, message}). Returns true once the code was accepted.
Future<bool> showLinkCodeDialog(BuildContext context, {required bool isDark, required String who, required String Function(String) tr,
    required Future<Map<String, dynamic>> Function(String code) verify, required Future<Map<String, dynamic>> Function() resend}) async {
  final dir = Directionality.of(context);   // a dialog opens outside the page's own direction
  return await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      barrierColor: Colors.black.withValues(alpha: 0.72),
        builder: (_) => Directionality(textDirection: dir, child: _LinkCodeDialog(isDark: isDark, who: who, tr: tr, verify: verify, resend: resend)),
      ) ?? false;
}

enum _St { input, checking, done, wrong }

const _cyan = Color(0xFF22BFE0), _green = Color(0xFF2FC98A), _red = Color(0xFFF2506B);

class _LinkCodeDialog extends StatefulWidget {
  final bool isDark;
  final String who;
  final String Function(String) tr;
  final Future<Map<String, dynamic>> Function(String code) verify;
  final Future<Map<String, dynamic>> Function() resend;
  const _LinkCodeDialog({required this.isDark, required this.who, required this.tr, required this.verify, required this.resend});

  @override
  State<_LinkCodeDialog> createState() => _LinkCodeDialogState();
}

class _LinkCodeDialogState extends State<_LinkCodeDialog> with TickerProviderStateMixin {
  static const _len = 6;
  final _code = TextEditingController();
  final _focus = FocusNode();
  _St _st = _St.input;
  /// what the last answer said, kept under the boxes while a new code is typed
  String _error = '';
  bool _sending = false;
  int _wait = 60;
  Timer? _tick;
  late final AnimationController _spin = AnimationController(vsync: this, duration: const Duration(milliseconds: 900));
  late final AnimationController _shake = AnimationController(vsync: this, duration: const Duration(milliseconds: 420));

  String Function(String) get tr => widget.tr;
  bool get _full => _code.text.length == _len;
  Color get _tone => switch (_st) { _St.done => _green, _St.wrong => _red, _ => _cyan };
  Color get _ink => widget.isDark ? Colors.white : const Color(0xFF0F1B2D);
  Color get _soft => widget.isDark ? const Color(0xFF93A0B4) : const Color(0xFF5B6B80);

  @override
  void initState() {
    super.initState();
    _countdown();
    _focus.addListener(() => setState(() {}));
  }

  void _countdown() {
    _tick?.cancel();
    _wait = 60;
    _tick = Timer.periodic(const Duration(seconds: 1), (t) {
      if (--_wait <= 0) t.cancel();
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    _spin.dispose();
    _shake.dispose();
    _code.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _verify() async {
    if (!_full || _st != _St.input) return;
    _focus.unfocus();
    setState(() { _st = _St.checking; _error = ''; });
    _spin.repeat();
    // long enough to be seen, however fast the answer comes
    final r = (await Future.wait([widget.verify(_code.text), Future<Map<String, dynamic>>.delayed(const Duration(milliseconds: 700), () => const {})])).first;
    if (!mounted) return;
    _spin.stop();
    if (r['success'] != false) {
      HapticFeedback.mediumImpact();
      setState(() => _st = _St.done);
      return;
    }
    HapticFeedback.heavyImpact();
    setState(() { _st = _St.wrong; _error = '${r['message'] ?? tr('الكود غلط')}'; });
    _shake.forward(from: 0);
    await Future<void>.delayed(const Duration(milliseconds: 1100));
    if (!mounted) return;
    _code.clear();
    setState(() => _st = _St.input);
    _focus.requestFocus();
  }

  Future<void> _resend() async {
    setState(() => _sending = true);
    final r = await widget.resend();
    if (!mounted) return;
    setState(() { _sending = false; _error = r['success'] == false ? '${r['message']}' : ''; });
    if (r['success'] != false) { _code.clear(); _countdown(); _focus.requestFocus(); }
  }

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.of(context).disableAnimations;
    final d = Duration(milliseconds: still ? 0 : 320);
    final (title, sub) = switch (_st) {
      _St.done => (tr('تم الربط'), tr('الكود اتأكد والحساب اتربط.')),
      _St.wrong => (tr('الكود مش مظبوط'), '${tr('راجع الكود في إشعارات')} ${widget.who}'),
      _ => (tr('كود التأكيد'), '${tr('اكتب الكود اللي وصل في إشعارات الحساب ده على فاليو عقار')}: ${widget.who}'),
    };
    return PopScope(
      canPop: _st == _St.input,
      onPopInvokedWithResult: (popped, _) { if (!popped && _st == _St.done) Navigator.pop(context, true); },
      child: Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.all(16),
        child: AnimatedBuilder(
          animation: _shake,
          builder: (_, child) => Transform.translate(
              offset: Offset(still || !_shake.isAnimating ? 0 : math.sin(_shake.value * math.pi * 7) * 7 * (1 - _shake.value), 0), child: child),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 400),
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(28),
                gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter,
                    colors: widget.isDark ? const [Color(0xFF141C27), Color(0xFF0B1019)] : const [Colors.white, Color(0xFFF1F5FA)]),
                border: Border.all(color: widget.isDark ? const Color(0xFF263241) : const Color(0xFFD9E1EB)),
                boxShadow: [BoxShadow(color: _tone.withValues(alpha: _st == _St.input ? 0.06 : 0.16), blurRadius: 44)],
              ),
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 10, 20, 22),
                child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: IconButton(
                      tooltip: tr('قفل'),
                      visualDensity: VisualDensity.compact,
                      onPressed: _st == _St.checking ? null : () => Navigator.pop(context, _st == _St.done),
                      icon: Icon(Icons.close_rounded, color: _soft, size: 20),
                    ),
                  ),
                  Semantics(liveRegion: true, child: Text(title, textAlign: TextAlign.center, style: TextStyle(fontSize: 21, fontWeight: FontWeight.w800, color: _ink))),
                  const SizedBox(height: 4),
                  Text(sub, textAlign: TextAlign.center, style: TextStyle(fontSize: 13.5, height: 1.5, color: _soft)),
                  const SizedBox(height: 18),
                  // the digits read left to right in every language
                  Directionality(textDirection: TextDirection.ltr, child: _vault(d)),
                  const SizedBox(height: 14),
                  _below(),
                  const SizedBox(height: 18),
                  Center(child: _button(d)),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// the lock, its wires and the six boxes
  Widget _vault(Duration d) => LayoutBuilder(builder: (context, box) {
        const gap = 8.0, orb = 92.0, wires = 54.0;
        final w = math.min(48.0, (box.maxWidth - gap * (_len - 1)) / _len), h = w * 1.18, row = w * _len + gap * (_len - 1);
        return TweenAnimationBuilder<double>(
          tween: Tween(end: _code.text.length.toDouble()),
          duration: d,
          curve: Curves.easeOut,
          builder: (_, lit, __) => TweenAnimationBuilder<Color?>(
            tween: ColorTween(end: _tone),
            duration: d,
            builder: (_, tone, __) => SizedBox(
              width: row,
              child: Column(children: [
                AnimatedBuilder(
                  animation: _spin,
                  builder: (_, orbChild) => CustomPaint(
                    size: Size(row, orb + wires),
                    painter: _VaultPainter(lit: lit, tone: tone!, dark: widget.isDark, orb: orb, box: w, gap: gap,
                        spin: _st == _St.checking ? _spin.value : null),
                    child: SizedBox(width: row, height: orb + wires, child: Align(alignment: Alignment.topCenter, child: SizedBox(width: orb, height: orb, child: orbChild))),
                  ),
                  child: Center(child: _lock(d)),
                ),
                SizedBox(
                  width: row,
                  height: h,
                  child: AnimatedSwitcher(
                    duration: d,
                    child: _st == _St.done
                        ? Container(
                            key: const ValueKey('done'),
                            alignment: Alignment.center,
                            decoration: BoxDecoration(color: _green.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(14), border: Border.all(color: _green.withValues(alpha: 0.5))),
                            child: Row(mainAxisSize: MainAxisSize.min, textDirection: Directionality.of(this.context), children: [
                              const Icon(Icons.verified_user_outlined, size: 18, color: _green),
                              const SizedBox(width: 8),
                              Text(tr('الكود صح'), style: const TextStyle(color: _green, fontWeight: FontWeight.w800)),
                            ]),
                          )
                        : Stack(key: const ValueKey('boxes'), children: [
                            Row(children: [for (var i = 0; i < _len; i++) ...[if (i > 0) const SizedBox(width: gap), _digit(i, w, h, d)]]),
                            // one field over the six boxes: typing, pasting and the phone's own code suggestion all work
                            Positioned.fill(
                              child: Opacity(
                                opacity: 0,
                                child: TextField(
                                  controller: _code,
                                  focusNode: _focus,
                                  autofocus: true,
                                  enabled: _st == _St.input,
                                  showCursor: false,
                                  enableInteractiveSelection: false,
                                  keyboardType: TextInputType.number,
                                  autofillHints: const [AutofillHints.oneTimeCode],
                                  inputFormatters: [_digitsOnly],
                                  decoration: InputDecoration(labelText: tr('الكود')),
                                  onChanged: (_) { HapticFeedback.selectionClick(); setState(() => _error = ''); },
                                  onSubmitted: (_) => _verify(),
                                ),
                              ),
                            ),
                          ]),
                  ),
                ),
              ]),
            ),
          ),
        );
      });

  Widget _lock(Duration d) {
    final plain = _st == _St.input || _st == _St.checking;
    return AnimatedContainer(
      duration: d,
      width: 54,
      height: 54,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: RadialGradient(center: const Alignment(-0.3, -0.5), radius: 1.1,
            colors: plain ? const [Color(0xFF5A6678), Color(0xFF1B2430)] : [Color.lerp(_tone, Colors.white, 0.25)!, _tone]),
        boxShadow: [BoxShadow(color: plain ? Colors.black38 : _tone.withValues(alpha: 0.45), blurRadius: 16)],
      ),
      child: AnimatedSwitcher(
        duration: d,
        transitionBuilder: (c, a) => ScaleTransition(scale: a, child: FadeTransition(opacity: a, child: c)),
        child: Icon(
          switch (_st) { _St.done => Icons.check_rounded, _St.wrong => Icons.close_rounded, _ => _full ? Icons.lock_open_rounded : Icons.lock_rounded },
          key: ValueKey('$_st$_full'), color: Colors.white, size: plain ? 24 : 30),
      ),
    );
  }

  Widget _digit(int i, double w, double h, Duration d) {
    final t = _code.text, has = i < t.length, now = _st == _St.input && _focus.hasFocus && i == math.min(t.length, _len - 1);
    final edge = _st == _St.wrong ? _red : now ? _cyan : widget.isDark ? const Color(0xFF2A3644) : const Color(0xFFCBD5E1);
    return AnimatedContainer(
      duration: d,
      width: w,
      height: h,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: _st == _St.wrong ? _red.withValues(alpha: 0.14) : widget.isDark ? const Color(0xFF0A0F16) : Colors.white,
        borderRadius: BorderRadius.circular(13),
        border: Border.all(color: edge, width: now || _st == _St.wrong ? 1.8 : 1.1),
        boxShadow: [if (now || _st == _St.wrong) BoxShadow(color: edge.withValues(alpha: 0.35), blurRadius: 12)],
      ),
      child: AnimatedSwitcher(
        duration: d,
        transitionBuilder: (c, a) => SlideTransition(position: Tween(begin: const Offset(0, 0.5), end: Offset.zero).animate(a), child: FadeTransition(opacity: a, child: c)),
        child: has
            ? Text(t[i], key: ValueKey('$i${t[i]}'), style: TextStyle(fontSize: 22, height: 1.2, fontWeight: FontWeight.w800, color: _st == _St.wrong ? _red : _ink))
            : now
                ? Container(key: ValueKey('c$i'), width: 2, height: 20, color: _cyan)
                : SizedBox(key: ValueKey('e$i')),
      ),
    );
  }

  /// under the boxes: what is happening, what went wrong, and «ابعت تاني»
  Widget _below() {
    Widget line(IconData? i, String s, Color c) => Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          if (i != null) ...[Icon(i, size: 16, color: c), const SizedBox(width: 6)],
          Flexible(child: Text(s, textAlign: TextAlign.center, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: c))),
        ]);
    return Column(children: [
      if (_error.isNotEmpty) line(Icons.error_outline_rounded, _error, _red),
      if (_st == _St.checking) line(null, tr('بنتأكد من الكود…'), _soft),
      if (_st == _St.done) line(Icons.verified_user_outlined, tr('كله تمام'), _soft),
      if (_st == _St.input)
        Wrap(alignment: WrapAlignment.center, crossAxisAlignment: WrapCrossAlignment.center, children: [
          Text(tr('الكود موصلش؟'), style: TextStyle(fontSize: 13.5, color: _soft)),
          TextButton(
            onPressed: _wait > 0 || _sending ? null : _resend,
            style: TextButton.styleFrom(foregroundColor: _cyan, disabledForegroundColor: _soft, padding: const EdgeInsets.symmetric(horizontal: 8)),
            child: Text(_wait > 0 ? '${tr('ابعت تاني بعد')} $_wait' : tr('ابعت تاني'), style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800)),
          ),
        ]),
    ]);
  }

  /// full width while it can be pressed; a small circle while the code is checked or refused
  Widget _button(Duration d) {
    final round = _st == _St.checking || _st == _St.wrong, live = _st == _St.done || (_st == _St.input && _full);
    final off = widget.isDark ? const Color(0xFF232A33) : const Color(0xFFE2E8F0);
    return LayoutBuilder(builder: (context, box) => Semantics(
          button: true,
          enabled: live,
          child: GestureDetector(
            onTap: !live ? null : _st == _St.done ? () => Navigator.pop(context, true) : _verify,
            child: AnimatedContainer(
              duration: d,
              curve: Curves.easeInOutCubic,
              width: round ? 52 : box.maxWidth,
              height: 52,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(26),
                gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter,
                    colors: live || round ? [Color.lerp(_tone, Colors.white, 0.22)!, _tone] : [off, off]),
                boxShadow: [if (live || round) BoxShadow(color: _tone.withValues(alpha: 0.35), blurRadius: 18, offset: const Offset(0, 6))],
              ),
              child: switch (_st) {
                _St.checking => const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.6, color: Color(0xFF06222B))),
                _St.wrong => const Icon(Icons.close_rounded, color: Colors.white),
                _ => Text(_st == _St.done ? tr('كمّل') : tr('تأكيد الربط'), maxLines: 1, overflow: TextOverflow.clip, softWrap: false,
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: live ? const Color(0xFF06222B) : _soft)),
              },
            ),
          ),
        ));
  }

  /// digits only — the Arabic ones too — and never more than six
  static final _digitsOnly = TextInputFormatter.withFunction((_, v) {
    final s = v.text.split('').map((c) {
      final a = '٠١٢٣٤٥٦٧٨٩'.indexOf(c), p = '۰۱۲۳۴۵۶۷۸۹'.indexOf(c);
      return a >= 0 ? '$a' : p >= 0 ? '$p' : RegExp(r'\d').hasMatch(c) ? c : '';
    }).join();
    final t = s.length > _len ? s.substring(0, _len) : s;
    return TextEditingValue(text: t, selection: TextSelection.collapsed(offset: t.length));
  });
}

/// the ring of six parts and the six wires; [lit] of them are on (a part of one while it lights)
class _VaultPainter extends CustomPainter {
  final double lit, orb, box, gap;
  final double? spin;
  final Color tone;
  final bool dark;
  const _VaultPainter({required this.lit, required this.tone, required this.dark, required this.orb, required this.box, required this.gap, this.spin});

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, orb / 2), r = orb / 2 - 5;
    final base = dark ? const Color(0xFF2B3745) : const Color(0xFFCBD5E1);
    Paint pen(Color x, double w) => Paint()..style = PaintingStyle.stroke..strokeCap = StrokeCap.round..strokeWidth = w..color = x;
    final ring = Rect.fromCircle(center: c, radius: r);
    const part = math.pi / 3, hole = 0.2;
    for (var k = 0; k < 24; k++) {
      final a = k * math.pi / 12, u = Offset(math.cos(a), math.sin(a));
      canvas.drawLine(c + u * (r + 3), c + u * (r + 5), pen(base.withValues(alpha: 0.7), 1));
    }
    for (var i = 0; i < 6; i++) {
      final on = (lit - i).clamp(0.0, 1.0), from = -math.pi / 2 + i * part + hole / 2;
      canvas.drawArc(ring, from, part - hole, false, pen(base, 3));
      if (on > 0) {
        canvas.drawArc(ring, from, (part - hole) * on, false, pen(tone.withValues(alpha: 0.28), 8)..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4));
        canvas.drawArc(ring, from, (part - hole) * on, false, pen(tone, 3.2));
      }
      final x = i * (box + gap) + box / 2, top = Offset(c.dx + (i - 2.5) * 9, orb - 1), foot = Offset(x, size.height - 1);
      final wire = Path()..moveTo(foot.dx, foot.dy)..cubicTo(foot.dx, orb + 14, top.dx, size.height - 16, top.dx, top.dy);
      canvas.drawPath(wire, pen(base, 1.3));
      if (on > 0) {
        final m = wire.computeMetrics().first;
        canvas.drawPath(m.extractPath(0, m.length * on), pen(tone.withValues(alpha: 0.3), 5)..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3));
        canvas.drawPath(m.extractPath(0, m.length * on), pen(tone, 1.9));
      }
      canvas.drawCircle(top, 1.8, Paint()..color = on == 1 ? tone : base);
    }
    if (spin != null) canvas.drawArc(Rect.fromCircle(center: c, radius: r - 7), spin! * math.pi * 2, math.pi * 0.7, false, pen(tone, 2));
  }

  @override
  bool shouldRepaint(_VaultPainter o) => o.lit != lit || o.tone != tone || o.spin != spin || o.dark != dark || o.box != box;
}
