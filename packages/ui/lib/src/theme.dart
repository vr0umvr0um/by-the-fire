import 'package:material_ui/material_ui.dart';

import 'colors.dart';

/// Theme shared by By The Fire TV and By The Fire Tracker.
abstract final class BtfTheme {
  static ThemeData dark() {
    final scheme =
        ColorScheme.fromSeed(
          seedColor: BtfColors.ember,
          brightness: Brightness.dark,
        ).copyWith(
          primary: BtfColors.ember,
          secondary: BtfColors.flame,
          surface: BtfColors.hearth,
        );
    return ThemeData(
      colorScheme: scheme,
      scaffoldBackgroundColor: BtfColors.ash,
    );
  }
}
