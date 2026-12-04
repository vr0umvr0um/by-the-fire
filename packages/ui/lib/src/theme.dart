import 'package:material_ui/material_ui.dart';

import 'colors.dart';

/// Theme shared by By The Fire TV and By The Fire Tracker.
abstract final class BtfTheme {
  static ThemeData dark() {
    final scheme =
        ColorScheme.fromSeed(
          seedColor: BtfColors.violet,
          brightness: Brightness.dark,
        ).copyWith(
          // Rose reads well on the night background (text, icons, focus);
          // violet is kept for filled surfaces, with white on top.
          primary: BtfColors.rose,
          onPrimary: BtfColors.night,
          secondary: BtfColors.violet,
          onSecondary: Colors.white,
          primaryContainer: BtfColors.violet,
          onPrimaryContainer: Colors.white,
          secondaryContainer: BtfColors.violet,
          onSecondaryContainer: Colors.white,
          surface: BtfColors.night,
          onSurface: Colors.white,
          onSurfaceVariant: BtfColors.blush,
          surfaceContainerLowest: BtfColors.night,
          surfaceContainerLow: BtfColors.dusk,
          surfaceContainer: BtfColors.dusk,
          surfaceContainerHigh: BtfColors.dusk,
          surfaceContainerHighest: BtfColors.dusk,
          outline: BtfColors.violet,
          outlineVariant: BtfColors.dusk,
        );
    return ThemeData(
      colorScheme: scheme,
      scaffoldBackgroundColor: BtfColors.night,
      navigationRailTheme: const NavigationRailThemeData(
        backgroundColor: BtfColors.dusk,
      ),
      dividerTheme: const DividerThemeData(color: BtfColors.dusk),
    );
  }
}
