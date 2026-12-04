import 'package:btf_tv/src/ui/fullscreen.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('a mouse double click is seen, a single click is not', (
    tester,
  ) async {
    var count = 0;
    await tester.pumpWidget(
      MouseDoubleClick(
        onDoubleClick: () => count++,
        child: const ColoredBox(color: Color(0xFF000000)),
      ),
    );
    final center = tester.getCenter(find.byType(ColoredBox));
    await tester.tapAt(center, kind: PointerDeviceKind.mouse);
    await tester.pump(const Duration(milliseconds: 600));
    expect(count, 0);
    await tester.tapAt(center, kind: PointerDeviceKind.mouse);
    await tester.pump(const Duration(milliseconds: 150));
    await tester.tapAt(center, kind: PointerDeviceKind.mouse);
    expect(count, 1);
    // Touch is left to the gesture detector.
    await tester.pump(const Duration(milliseconds: 600));
    await tester.tapAt(center);
    await tester.tapAt(center);
    expect(count, 1);
  });
}
