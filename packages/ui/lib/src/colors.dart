import 'package:flutter/widgets.dart';

/// Brand palette: a night sky, violet to rose.
/// https://coolors.co/011638-2e294e-9055a2-d499b9-e8c1c5
abstract final class BtfColors {
  /// Page background.
  static const Color night = Color(0xFF011638);

  /// Cards, side bar, missing posters.
  static const Color dusk = Color(0xFF2E294E);

  /// Filled accents: selected item, buttons, strong tags. White text on it.
  static const Color violet = Color(0xFF9055A2);

  /// Accent on dark: D-pad focus, progress, icons, accent text.
  static const Color rose = Color(0xFFD499B9);

  /// Secondary text.
  static const Color blush = Color(0xFFE8C1C5);

  /// Error messages.
  static const Color error = Color(0xFFFF5252);
}
