import 'package:btf_ui/btf_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('dark theme uses the night palette', () {
    final theme = BtfTheme.dark();
    expect(theme.colorScheme.brightness, Brightness.dark);
    expect(theme.colorScheme.primary, BtfColors.rose);
    expect(theme.scaffoldBackgroundColor, BtfColors.night);
  });

  testWidgets('placeholder shows the app name', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: BtfTheme.dark(),
        home: const PlaceholderHome(appName: 'By The Fire', subtitle: 'test'),
      ),
    );
    expect(find.text('By The Fire'), findsOneWidget);
  });
}
