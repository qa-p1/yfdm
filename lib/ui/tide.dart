import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// The signature progress treatment: a tinted tide that rises across a
/// surface, its leading edge a slow, gentle wave.
class Tide extends StatefulWidget {
  const Tide({
    super.key,
    required this.fraction,
    required this.color,
    this.active = true,
    this.child,
  });

  /// 0..1, or null while the size is unknown (a drifting band instead).
  final double? fraction;
  final Color color;
  final bool active;
  final Widget? child;

  @override
  State<Tide> createState() => _TideState();
}

class _TideState extends State<Tide> with SingleTickerProviderStateMixin {
  late final AnimationController _wave = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2600),
  );

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(covariant Tide oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  void _sync() {
    final reduce = WidgetsBinding
        .instance
        .platformDispatcher
        .accessibilityFeatures
        .disableAnimations;
    if (widget.active && !reduce) {
      if (!_wave.isAnimating) _wave.repeat();
    } else {
      _wave.stop();
    }
  }

  @override
  void dispose() {
    _wave.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(end: widget.fraction ?? -1),
      duration: const Duration(milliseconds: 450),
      curve: Curves.easeOutCubic,
      builder: (context, f, child) => CustomPaint(
        painter: _TidePainter(
          fraction: widget.fraction == null ? null : f.clamp(0, 1),
          color: widget.color,
          wave: _wave,
        ),
        child: child,
      ),
      child: widget.child,
    );
  }
}

class _TidePainter extends CustomPainter {
  _TidePainter({
    required this.fraction,
    required this.color,
    required this.wave,
  }) : super(repaint: wave);
  final double? fraction;
  final Color color;
  final Animation<double> wave;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color;
    final t = wave.value;
    if (fraction == null) {
      // Unknown size: a soft band drifting left to right.
      final w = size.width * 0.35;
      final x = (t * (size.width + w)) - w;
      final rect = Rect.fromLTWH(x, 0, w, size.height);
      paint.shader = LinearGradient(
        colors: [color.withValues(alpha: 0), color, color.withValues(alpha: 0)],
      ).createShader(rect);
      canvas.drawRect(rect, paint);
      return;
    }
    final edge = size.width * fraction!;
    if (edge <= 0) return;
    if (fraction! >= 1) {
      canvas.drawRect(Offset.zero & size, paint);
      return;
    }
    const amp = 3.0;
    final path = Path()..moveTo(0, 0);
    path.lineTo(edge, 0);
    const steps = 24;
    for (var i = 0; i <= steps; i++) {
      final y = size.height * i / steps;
      final x =
          edge +
          amp * math.sin((y / size.height * 2 * math.pi) + t * 2 * math.pi);
      path.lineTo(x, y);
    }
    path
      ..lineTo(0, size.height)
      ..close();
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(_TidePainter old) =>
      old.fraction != fraction || old.color != color;
}
