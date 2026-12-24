import 'package:btf_tracker/src/work_card.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('the right click adds no nameless button for a screen reader', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      MaterialApp(
        home: MoreActions(onActions: () {}, child: const Text('Lupin')),
      ),
    );
    expect(
      tester.getSemantics(find.text('Lupin')),
      isSemantics(label: 'Lupin', hasTapAction: false),
    );
    semantics.dispose();
  });
}
