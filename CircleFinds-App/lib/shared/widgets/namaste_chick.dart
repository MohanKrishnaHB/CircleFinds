import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// Star Chick doing a namaste bow: its side points swing forward and join at
/// the chest, it bows with happy eyes, then the hands go back. One run of
/// [progress] from 0 to 1 is one full bow.
///
/// Drawn from the "Star Chick: Thank You" design (variant A), in its
/// 120×120 coordinates, scaled to [size].
class NamasteChick extends StatelessWidget {
  const NamasteChick({super.key, required this.progress, this.size = 160});

  final Animation<double> progress;
  final double size;

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: size,
      child: CustomPaint(painter: _NamastePainter(progress)),
    );
  }
}

typedef _Pose = List<Offset>;

class _NamastePainter extends CustomPainter {
  _NamastePainter(this.progress) : super(repaint: progress);

  final Animation<double> progress;

  static const _body = [
    Offset(60, 26), Offset(71.8, 49.8), Offset(79, 72.2), Offset(83.5, 98.4),
    Offset(60, 86), Offset(36.5, 98.4), Offset(41, 72.2), Offset(48.2, 49.8),
  ];
  static const _Pose _rest = [Offset(48.2, 49.8), Offset(22, 53.6), Offset(41, 72.2), Offset(50, 62)];
  static const _Pose _forward = [Offset(44, 64), Offset(33, 78), Offset(44, 84), Offset(48, 72)];
  static const _Pose _pray = [Offset(52, 88), Offset(59.6, 77.5), Offset(59.5, 95), Offset(56, 93)];
  static const List<(double, _Pose)> _handKeys = [
    (0, _rest), (0.08, _rest), (0.19, _forward), (0.30, _pray),
    (0.72, _pray), (0.82, _forward), (0.92, _rest), (1, _rest),
  ];

  static final _gold = ui.Gradient.radial(
    const Offset(48, 42),
    62,
    const [Color(0xFFFFF4B0), Color(0xFFFFE04D), Color(0xFFEDB10F)],
    const [0, 0.45, 1],
    TileMode.clamp,
    null,
    const Offset(44, 36),
    0,
  );

  static double _ease(double p) => p < 0.5 ? 2 * p * p : 1 - math.pow(-2 * p + 2, 2) / 2;

  /// Eased value along keyframes [(t, value), …].
  static double _track(double t, List<(double, double)> keys) {
    if (t <= keys.first.$1) return keys.first.$2;
    for (var i = 1; i < keys.length; i++) {
      if (t <= keys[i].$1) {
        final (ta, a) = keys[i - 1];
        final (tb, b) = keys[i];
        final span = tb - ta;
        return a + (b - a) * _ease(span == 0 ? 1 : (t - ta) / span);
      }
    }
    return keys.last.$2;
  }

  /// Eased hand shape between the poses around [t].
  static _Pose _morph(double t, List<(double, _Pose)> keys) {
    var i = 1;
    while (i < keys.length - 1 && t > keys[i].$1) {
      i++;
    }
    final (ta, a) = keys[i - 1];
    final (tb, b) = keys[i];
    final p = _ease(((t - ta) / (tb - ta)).clamp(0.0, 1.0));
    return [for (var j = 0; j < a.length; j++) Offset.lerp(a[j], b[j], p)!];
  }

  static _Pose _mirror(_Pose pose) => [for (final p in pose) Offset(120 - p.dx, p.dy)];

  static Path _polygon(List<Offset> points) => Path()..addPolygon(points, true);

  /// A polygon filled and outlined with a thick round-joined stroke of the
  /// same paint, which is what rounds the star's points.
  static void _rounded(Canvas canvas, Path path, {Color? color, Shader? shader, double stroke = 10, MaskFilter? blur}) {
    final paint = Paint()
      ..color = color ?? Colors.black
      ..shader = shader
      ..maskFilter = blur;
    canvas.drawPath(path, paint);
    canvas.drawPath(
      path,
      paint
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..strokeJoin = StrokeJoin.round,
    );
  }

  /// Draws [draw] at [opacity] as one layer (like SVG's group opacity).
  static void _faded(Canvas canvas, double opacity, VoidCallback draw) {
    if (opacity <= 0.001) return;
    canvas.saveLayer(null, Paint()..color = Colors.black.withValues(alpha: opacity.clamp(0.0, 1.0)));
    draw();
    canvas.restore();
  }

  @override
  void paint(Canvas canvas, Size size) {
    final t = progress.value;
    double tr(List<(double, double)> keys) => _track(t, keys);

    final left = _morph(t, _handKeys);
    final right = _morph(t, [for (final (k, pose) in _handKeys) (k, _mirror(pose))]);
    final depth = tr([(0.08, 0), (0.19, 1), (0.82, 1), (0.92, 0)]);
    final dy = tr([(0.34, 0), (0.48, 5), (0.64, 5), (0.76, -1), (0.86, 0)]);
    final sc = tr([(0.34, 1), (0.48, 1.05), (0.64, 1.05), (0.86, 1)]);
    final sy = tr([(0.34, 1), (0.48, 0.9), (0.64, 0.9), (0.76, 1.02), (0.86, 1)]);
    final faceDy = tr([(0.34, 0), (0.48, 5), (0.64, 5), (0.80, 0)]);
    final faceSy = tr([(0.34, 1), (0.48, 0.84), (0.64, 0.84), (0.80, 1)]);
    final tuftDy = tr([(0.34, 0), (0.48, 7), (0.64, 7), (0.80, 0)]);
    final tuftSy = tr([(0.34, 1), (0.48, 0.55), (0.64, 0.55), (0.80, 1)]);
    final happy = tr([(0.42, 0), (0.46, 1), (0.68, 1), (0.72, 0)]);
    final blush = tr([(0.40, 0.45), (0.50, 0.8), (0.64, 0.8), (0.80, 0.45)]);

    canvas.save();
    canvas.scale(size.width / 120);
    canvas.clipPath(Path()..addOval(Rect.fromCircle(center: const Offset(60, 60), radius: 60)));
    canvas.drawRect(const Rect.fromLTWH(0, 0, 120, 120), Paint()..color = const Color(0xFFE3F1FF));

    // Ground shadow, widening as it bows.
    canvas.drawOval(
      Rect.fromCenter(center: const Offset(60, 105), width: 2 * (24 + 4 * (sc - 1) * 20), height: 7),
      Paint()
        ..color = const Color(0xFF1E3A5F).withValues(alpha: 0.22)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.5),
    );

    // The bow: squash down and swell slightly, anchored at the feet.
    canvas.save();
    canvas.translate(60, 98 + dy);
    canvas.scale(sc, sy * sc);
    canvas.translate(-60, -98);

    _rounded(canvas, _polygon(_body), shader: _gold);
    _rounded(canvas, _polygon(left), shader: _gold);
    _rounded(canvas, _polygon(right), shader: _gold);

    // Head tuft, folding down with the bow.
    canvas.save();
    canvas.translate(60, 26 + tuftDy);
    canvas.scale(1, tuftSy);
    canvas.translate(-60, -26);
    final tuft = Paint()
      ..color = const Color(0xFFE0A800)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;
    canvas.drawPath(Path()..moveTo(60, 26)..quadraticBezierTo(56, 16, 52, 14), tuft);
    canvas.drawPath(Path()..moveTo(60, 26)..quadraticBezierTo(62, 14, 68, 12), tuft);
    canvas.restore();

    // Face, dipping with the bow.
    canvas.save();
    canvas.translate(60, 64 + faceDy);
    canvas.scale(1, faceSy);
    canvas.translate(-60, -64);
    _rounded(
      canvas,
      _polygon(const [Offset(56, 67), Offset(64, 67), Offset(60, 73)]),
      color: const Color(0xFFF28C1E),
      stroke: 4,
    );
    const ink = Color(0xFF2B2B2B);
    _faded(canvas, 1 - happy, () {
      final eye = Paint()..color = ink;
      canvas.drawCircle(const Offset(52, 61), 3.5, eye);
      canvas.drawCircle(const Offset(68, 61), 3.5, eye);
    });
    _faded(canvas, happy, () {
      final arc = Paint()
        ..color = ink
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..strokeCap = StrokeCap.round;
      canvas.drawPath(Path()..moveTo(48, 63)..quadraticBezierTo(52, 57, 56, 63), arc);
      canvas.drawPath(Path()..moveTo(64, 63)..quadraticBezierTo(68, 57, 72, 63), arc);
    });
    _faded(canvas, blush, () {
      final cheek = Paint()..color = const Color(0xFFFF6B8B);
      canvas.drawCircle(const Offset(46, 69), 3.5, cheek);
      canvas.drawCircle(const Offset(74, 69), 3.5, cheek);
    });
    canvas.restore();

    // Hands in front of the face once they come forward: a soft drop
    // shadow, then a light edge on the left hand and a darker one on the
    // right so they read as two pressed palms.
    if (depth > 0.01) {
      for (final (hand, light) in [(left, true), (right, false)]) {
        final path = _polygon(hand);
        _faded(canvas, 0.38 * depth, () {
          canvas.save();
          canvas.translate(2, 3.5);
          _rounded(
            canvas,
            path,
            color: const Color(0xFF8A5A00),
            blur: const MaskFilter.blur(BlurStyle.normal, 1.8),
          );
          canvas.restore();
        });
        _rounded(canvas, path, shader: _gold);
        _faded(
          canvas,
          (light ? 0.2 : 0.13) * depth,
          () => _rounded(canvas, path, color: light ? Colors.white : const Color(0xFFB37800)),
        );
      }
    }

    canvas.restore();
    canvas.restore();
  }

  @override
  bool shouldRepaint(_NamastePainter oldDelegate) => oldDelegate.progress != progress;
}
