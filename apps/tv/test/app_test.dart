import 'package:btf_tv/main.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('app starts and shows its name', (tester) async {
    await tester.pumpWidget(const ByTheFireTvApp());
    expect(find.text('By The Fire TV'), findsOneWidget);
  });
}
