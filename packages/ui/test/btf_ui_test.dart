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

  test('a typed time reads as hours, minutes and seconds', () {
    expect(parsePlayTime('1:23:00'), const Duration(hours: 1, minutes: 23));
    expect(parsePlayTime(' 83:05 '), const Duration(minutes: 83, seconds: 5));
    expect(parsePlayTime('45'), const Duration(minutes: 45));
    expect(parsePlayTime('1h05'), const Duration(hours: 1, minutes: 5));
    for (final bad in ['', 'abc', '1:2:3:4', '1:75', '-5']) {
      expect(parsePlayTime(bad), isNull, reason: bad);
    }
    expect(formatPlayTime(parsePlayTime('1:02:03')!), '1:02:03');
  });
}
