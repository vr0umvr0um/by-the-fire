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

  testWidgets('« Passer le générique » leaves on its own after 5 s', (
    tester,
  ) async {
    var stays = 0;
    Future<void> show() => tester.pumpWidget(
      MaterialApp(
        home: SkipBanner(
          text: 'Générique de début',
          onSkip: () {},
          onStay: () => stays++,
        ),
      ),
    );

    await show();
    await tester.pump(const Duration(seconds: 4));
    await show(); // Rebuilt meanwhile: the five seconds go on.
    expect(stays, 0);
    await tester.pump(const Duration(seconds: 1));
    expect(stays, 1);

    // Skipped before: nothing left to hide.
    await tester.pumpWidget(const SizedBox());
    await show();
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
    expect(stays, 1);
  });
}
