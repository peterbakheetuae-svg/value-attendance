import 'dart:math';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart' hide Text;
import 'package:flutter/rendering.dart';
import '../../widgets/glass_ui.dart';
import 'package:jph_real_estate_hr/jph/l10n/tx_text.dart';

class FingerUiConfig {
  final String title;
  final String subtitle;
  final Color color;
  final Color iconBg;
  final bool disabled;

  const FingerUiConfig({
    required this.title,
    required this.color,
    required this.iconBg,
    this.subtitle = "اضغط مطولاً للتأكيد",
    this.disabled = false,
  });

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is FingerUiConfig &&
        other.title == title &&
        other.color == color &&
        other.iconBg == iconBg &&
        other.disabled == disabled &&
        other.subtitle == subtitle;
  }

  @override
  int get hashCode {
    return Object.hash(title, color, iconBg, disabled, subtitle);
  }
}

enum PunchPhase { scanning, success, error }

/// What the fingerprint circle shows while a punch is made and after it (2026-12-22, owner: in the circle itself, in
/// place of the pop-up). null = the plain button.
class PunchStatus {
  final PunchPhase phase;
  final String title;

  /// the line under the title (null = the button's own)
  final String? subtitle;

  /// one small button under an error (e.g. open the location settings)
  final String? actionLabel;
  final VoidCallback? onAction;

  const PunchStatus.scanning(this.title)
      : phase = PunchPhase.scanning, subtitle = null, actionLabel = null, onAction = null;
  const PunchStatus.success(this.title, {this.subtitle})
      : phase = PunchPhase.success, actionLabel = null, onAction = null;
  const PunchStatus.error(this.title, {this.actionLabel, this.onAction})
      : phase = PunchPhase.error, subtitle = null;
}

class AnimatedFingerprintAction extends StatefulWidget {
  final FingerUiConfig config;
  final Future<void> Function() onSuccess;
  final ValueListenable<PunchStatus?>? status;

  const AnimatedFingerprintAction({
    super.key,
    required this.config,
    required this.onSuccess,
    this.status,
  });

  @override
  State<AnimatedFingerprintAction> createState() =>
      _AnimatedFingerprintActionState();
}

class _AnimatedFingerprintActionState extends State<AnimatedFingerprintAction>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  late Animation<double> _animation;
  bool _isPressed = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      duration: const Duration(milliseconds: 500),
      vsync: this,
    );

    _animation = Tween<double>(
      begin: 0.0,
      end: 1.0,
    ).animate(CurvedAnimation(
      parent: _controller,
      curve: Curves.linear,
    ));

    _controller.addStatusListener((status) {
      if (status == AnimationStatus.completed) {
        _completeAction();
      }
    });
  }

  @override
  void didUpdateWidget(covariant AnimatedFingerprintAction oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.config != widget.config) {
      _resetAnimation();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _resetAnimation() {
    _controller.reset();
    setState(() {
      _isPressed = false;
    });
  }

  void _completeAction() async {
    if (!mounted) return;

    try {
      await widget.onSuccess();
    } catch (_) {
      // تجاهل الأخطاء
    } finally {
      if (mounted) {
        _resetAnimation();
      }
    }
  }

  void _onTapDown(TapDownDetails details) {
    // while a punch is being made, and while its success shows: a second press would be the check-out
    final phase = widget.status?.value?.phase;
    if (widget.config.disabled || _isPressed || phase == PunchPhase.scanning || phase == PunchPhase.success) return;

    setState(() {
      _isPressed = true;
    });
    _controller.forward();
  }

  void _onTapCancel() {
    _resetAnimation();
  }

  void _onTapUp(TapUpDetails details) {
    if (_controller.status != AnimationStatus.completed) {
      _resetAnimation();
    }
  }

  @override
  Widget build(BuildContext context) {
    final status = widget.status;
    if (status == null) return _content(context, null);
    return ValueListenableBuilder<PunchStatus?>(valueListenable: status, builder: (context, st, _) => _content(context, st));
  }

  Widget _content(BuildContext context, PunchStatus? st) {
    final c = widget.config;
    final scanning = st?.phase == PunchPhase.scanning;
    final success = st?.phase == PunchPhase.success;
    final error = st?.phase == PunchPhase.error;
    // the day is refreshed as soon as the punch is recorded (the button may be disabled by then): the result still shows
    final disabled = c.disabled && st == null;
    final pressed = _isPressed && !disabled && !scanning && !success;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final primaryColor = disabled ? Ar.grey : (success ? Ar.green : c.color);
    final circleColor = primaryColor.withOpacity(0.2);

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // زر البصمة
        GestureDetector(
          onTapDown: _onTapDown,
          onTapUp: _onTapUp,
          onTapCancel: _onTapCancel,
          child: Stack(
            alignment: Alignment.center,
            children: [
              // الخلفية الأساسية
              Container(
                width: 140,
                height: 140,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: circleColor,
                ),
              ),

              // الدائرة المتحركة الخارجية
              AnimatedBuilder(
                animation: _animation,
                builder: (context, child) {
                  return CustomPaint(
                    size: Size(140, 140),
                    painter: _FingerprintCirclePainter(
                      progress: _animation.value,
                      color: primaryColor,
                      isPressed: pressed,
                    ),
                  );
                },
              ),

              // الأيقونة الداخلية
              Container(
                width: 100,
                height: 100,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: isDark
                      ? Colors.black.withOpacity(0.3)
                      : Colors.white.withOpacity(0.7),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withOpacity(0.1),
                      blurRadius: 10,
                      spreadRadius: 2,
                    ),
                  ],
                ),
                alignment: Alignment.center,
                child: scanning
                    ? null
                    : success
                        ? _FingerprintDone(color: primaryColor)
                        : Icon(
                            Icons.fingerprint,
                            size: 60,
                            color: primaryColor,
                          ),
              ),

              if (scanning) _ScanRing(color: primaryColor),

              // الدائرة الداخلية المتحركة
              if (pressed)
                AnimatedBuilder(
                  animation: _animation,
                  builder: (context, child) {
                    return Container(
                      width: 80,
                      height: 80,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: SweepGradient(
                          colors: [
                            primaryColor.withOpacity(0.1),
                            primaryColor.withOpacity(0.3),
                            primaryColor.withOpacity(0.6),
                            primaryColor.withOpacity(0.1),
                          ],
                          stops: const [0.0, 0.25, 0.5, 0.75],
                          transform: GradientRotation(
                            2 * pi * _animation.value,
                          ),
                        ),
                      ),
                    );
                  },
                ),
            ],
          ),
        ),

        // النص أسفل البصمة
        const SizedBox(height: 16),
        Semantics(
          liveRegion: st != null,
          child: Text(
            st?.title ?? c.title,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontWeight: FontWeight.w600,
              fontSize: error ? 14 : 16,
              color: disabled ? Colors.black38 : (error ? Ar.red : primaryColor),
            ),
          ),
        ),
        const SizedBox(height: 4),
        if (st?.onAction != null)
          TextButton(onPressed: st!.onAction, child: Text(st.actionLabel ?? ''))
        else
          Text(
            disabled ? "غير متاح الآن" : (st?.subtitle ?? c.subtitle),
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13,
              color: disabled ? Colors.black38 : Ar.grey.shade600,
            ),
          ),
      ],
    );
  }
}

/// While the punch is checked: a beam going round the circle, and the checks' names one after the other inside it.
class _ScanRing extends StatefulWidget {
  final Color color;
  const _ScanRing({required this.color});

  @override
  State<_ScanRing> createState() => _ScanRingState();
}

class _ScanRingState extends State<_ScanRing> with SingleTickerProviderStateMixin {
  static const _words = ['Scan', 'DDNS', 'WiFi', 'GPS'];

  // one round of the four words; the beam goes round twice in it
  late final AnimationController _c =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 2400))..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _c,
        builder: (_, __) {
          final word = _words[(_c.value * _words.length).floor() % _words.length];
          return Stack(alignment: Alignment.center, children: [
            Transform.rotate(
              angle: 4 * pi * _c.value,
              child: CustomPaint(size: const Size(140, 140), painter: _BeamPainter(widget.color)),
            ),
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 150),
              child: Text(
                word,
                key: ValueKey(word),
                style: TextStyle(fontSize: 26, fontWeight: FontWeight.w800, color: widget.color),
              ),
            ),
          ]);
        },
      );
}

class _BeamPainter extends CustomPainter {
  final Color color;
  const _BeamPainter(this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Rect.fromCircle(center: size.center(Offset.zero), radius: size.width / 2 - 3);
    // a tail fading in to a bright head
    final shader = SweepGradient(colors: [color.withOpacity(0), color], stops: const [0, 0.45]).createShader(rect);
    Paint beam(double width) => Paint()
      ..shader = shader
      ..style = PaintingStyle.stroke
      ..strokeWidth = width;
    const sweep = 2 * pi * 0.45;
    canvas.drawArc(rect, 0, sweep, false, beam(9)..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5));
    canvas.drawArc(rect, 0, sweep, false, beam(4));
  }

  @override
  bool shouldRepaint(covariant _BeamPainter old) => old.color != color;
}

/// The fingerprint with a check mark in its middle.
class _FingerprintDone extends StatelessWidget {
  final Color color;
  const _FingerprintDone({required this.color});

  @override
  Widget build(BuildContext context) => Stack(alignment: Alignment.center, children: [
        ShaderMask(
          blendMode: BlendMode.dstIn,
          shaderCallback: (r) => const RadialGradient(
            colors: [Colors.transparent, Colors.transparent, Colors.white],
            stops: [0, 0.46, 0.54],
          ).createShader(r),
          child: Icon(Icons.fingerprint, size: 60, color: color),
        ),
        Icon(Icons.check_rounded, size: 28, color: color),
      ]);
}

class _FingerprintCirclePainter extends CustomPainter {
  final double progress;
  final Color color;
  final bool isPressed;

  _FingerprintCirclePainter({
    required this.progress,
    required this.color,
    required this.isPressed,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width / 2;

    // رسم الدائرة الخلفية
    final backgroundPaint = Paint()
      ..color = color.withOpacity(0.1)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3;

    canvas.drawCircle(center, radius - 1.5, backgroundPaint);

    if (isPressed && progress > 0) {
      // رسم جزء التقدم
      final progressPaint = Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4
        ..strokeCap = StrokeCap.round;

      final sweepAngle = 2 * pi * progress;

      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius - 2),
        -pi / 2, // بدء من الأعلى
        sweepAngle,
        false,
        progressPaint,
      );

      // تأثير الوهج
      final glowPaint = Paint()
        ..color = color.withOpacity(0.3)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 8
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4);

      final glowAngle = sweepAngle + 0.1;

      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius - 3),
        -pi / 2,
        glowAngle,
        false,
        glowPaint,
      );
    }

    // رسم النقاط البصمة (نمط بصمة)
    if (!isPressed) {
      final dotPaint = Paint()
        ..color = color.withOpacity(0.5)
        ..style = PaintingStyle.fill;

      final dotRadius = 2.0;
      final dotCount = 12;
      final innerRadius = radius * 0.7;

      for (int i = 0; i < dotCount; i++) {
        final angle = 2 * pi * i / dotCount;
        final x = center.dx + innerRadius * cos(angle);
        final y = center.dy + innerRadius * sin(angle);

        canvas.drawCircle(Offset(x, y), dotRadius, dotPaint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _FingerprintCirclePainter oldDelegate) {
    return progress != oldDelegate.progress ||
        isPressed != oldDelegate.isPressed ||
        color != oldDelegate.color;
  }
}