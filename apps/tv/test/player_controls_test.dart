import 'package:btf_tv/src/ui/player_extras.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('hidden player controls take neither the touch nor the focus', (
    tester,
  ) async {
    var presses = 0;
    final focus = FocusNode();
    addTearDown(focus.dispose);
    Future<void> show(bool visible) => tester.pumpWidget(
      MaterialApp(
        home: PlayerControls(
          visible: visible,
          child: Center(
            child: IconButton(
              focusNode: focus,
              icon: const Icon(Icons.pause),
              onPressed: () => presses++,
            ),
          ),
        ),
      ),
    );

    await show(false);
    await tester.tap(find.byType(IconButton), warnIfMissed: false);
    focus.requestFocus();
    await tester.pump();
    expect(presses, 0);
    expect(focus.hasFocus, isFalse);

    await show(true);
    await tester.tap(find.byType(IconButton));
    focus.requestFocus();
    await tester.pump();
    expect(presses, 1);
    expect(focus.hasFocus, isTrue);
  });
}
