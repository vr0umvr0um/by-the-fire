import 'dart:math';

import 'package:flutter/widgets.dart';

import 'colors.dart';
import 'flame_logo.dart';

/// By The Fire Tracker's mark: the flame inside a progress ring, on no
/// background.
class TrackerLogo extends StatelessWidget {
  const TrackerLogo({super.key, this.size = 36});

  final double size;

  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: Size.square(size), painter: const TrackerPainter());
}

class TrackerPainter extends CustomPainter {
  const TrackerPainter();

  /// Share of the ring drawn in rose: a series well under way.
  static const progress = 0.7;

  @override
  void paint(Canvas canvas, Size size) {
    final side = size.shortestSide;
    final center = size.center(Offset.zero);
    final stroke = side * 0.085;
    final radius = side / 2 - stroke / 2 - side * 0.02;
    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;
    canvas
      ..drawCircle(center, radius, ring..color = BtfColors.dusk)
      ..drawArc(
        Rect.fromCircle(center: center, radius: radius),
        -pi / 2,
        2 * pi * progress,
        false,
        ring..color = BtfColors.rose,
      );
    // The flame fills about 60 % of the ring's inside.
    final flame = side * 0.62;
    canvas.save();
    canvas.translate(center.dx - flame / 2, center.dy - flame / 2);
    const FlamePainter().paint(canvas, Size.square(flame));
    canvas.restore();
  }

  @override
  bool shouldRepaint(TrackerPainter old) => false;
}
