import 'package:flutter/widgets.dart';

import 'colors.dart';

/// The By The Fire flame: the same drawing in the apps and in their icons
/// (Windows, Android, Android TV banner), generated from [FlamePainter] by
/// `tool/make_icons_test.dart`.
class FlameLogo extends StatelessWidget {
  const FlameLogo({super.key, this.size = 36, this.background = false});

  final double size;

  /// On the night rounded square of the icons.
  final bool background;

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: Size.square(size),
    painter: FlamePainter(background: background),
  );
}

class FlamePainter extends CustomPainter {
  const FlamePainter({this.background = false});

  final bool background;

  @override
  void paint(Canvas canvas, Size size) {
    final side = size.shortestSide;
    canvas.save();
    canvas.translate((size.width - side) / 2, (size.height - side) / 2);
    if (background) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Offset.zero & Size.square(side),
          Radius.circular(side * 0.22),
        ),
        Paint()..color = BtfColors.night,
      );
    }
    // The flame is drawn in the 320x180 box of the TV banner, around
    // (160, 91); it fills 84 % of the height alone, 62 % on the icon.
    final scale = side * (background ? 0.62 : 0.84) / 122;
    canvas
      ..translate(side / 2, side / 2)
      ..scale(scale)
      ..translate(-160, -91);
    canvas
      ..drawPath(_outer, Paint()..color = BtfColors.violet)
      ..drawPath(_inner, Paint()..color = BtfColors.rose);
    canvas.restore();
  }

  @override
  bool shouldRepaint(FlamePainter old) => old.background != background;
}

final _outer = Path()
  ..moveTo(160, 30)
  ..cubicTo(175, 60, 200, 75, 200, 110)
  ..cubicTo(200, 135, 182, 152, 160, 152)
  ..cubicTo(138, 152, 120, 135, 120, 110)
  ..cubicTo(120, 90, 132, 78, 140, 66)
  ..cubicTo(142, 82, 150, 90, 158, 92)
  ..cubicTo(150, 70, 152, 50, 160, 30)
  ..close();

final _inner = Path()
  ..moveTo(160, 90)
  ..cubicTo(168, 104, 180, 112, 180, 126)
  ..cubicTo(180, 140, 171, 148, 160, 148)
  ..cubicTo(149, 148, 140, 140, 140, 126)
  ..cubicTo(140, 114, 150, 106, 160, 90)
  ..close();
