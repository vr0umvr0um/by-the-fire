import 'package:flutter/widgets.dart';

import 'colors.dart';
import 'flame_logo.dart';

/// By The Fire TV's mark: the flame inside a television, on no background.
/// Its icons are generated from [TvPainter] by `tool/make_icons_test.dart`.
class TvLogo extends StatelessWidget {
  const TvLogo({super.key, this.size = 36});

  final double size;

  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: Size.square(size), painter: const TvPainter());
}

class TvPainter extends CustomPainter {
  const TvPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final side = size.shortestSide;
    canvas.save();
    canvas.translate((size.width - side) / 2, (size.height - side) / 2);
    final line = Paint()
      ..color = BtfColors.rose
      ..style = PaintingStyle.stroke
      ..strokeWidth = side * 0.075
      ..strokeCap = StrokeCap.round;
    canvas
      ..drawRRect(
        RRect.fromLTRBR(
          side * 0.08,
          side * 0.12,
          side * 0.92,
          side * 0.74,
          Radius.circular(side * 0.1),
        ),
        line,
      )
      ..drawLine(
        Offset(side * 0.34, side * 0.89),
        Offset(side * 0.66, side * 0.89),
        line,
      );
    final flame = side * 0.5;
    canvas.translate(side / 2 - flame / 2, side * 0.43 - flame / 2);
    const FlamePainter().paint(canvas, Size.square(flame));
    canvas.restore();
  }

  @override
  bool shouldRepaint(TvPainter old) => false;
}
