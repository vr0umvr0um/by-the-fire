import 'package:btf_ui/btf_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  for (final careful in [true, false]) {
    testWidgets('OK at once ${careful ? 'cancels' : 'accepts'}', (
      tester,
    ) async {
      late BuildContext context;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (c) {
              context = c;
              return const SizedBox();
            },
          ),
        ),
      );
      Future<bool> ask() => confirm(
        context,
        title: 'Effacer ?',
        text: 'Tout.',
        action: 'Effacer',
        careful: careful,
      );

      final byKey = ask();
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(await byKey, !careful);

      final left = ask();
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      expect(await left, isFalse);
    });
  }
}
