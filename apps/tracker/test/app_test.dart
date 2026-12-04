import 'package:btf_tracker/main.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('app starts and shows its name', (tester) async {
    await tester.pumpWidget(const ByTheFireTrackerApp());
    expect(find.text('By The Fire Tracker'), findsOneWidget);
  });
}
