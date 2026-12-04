import 'package:material_ui/material_ui.dart';

import 'colors.dart';
import 'flame_logo.dart';

/// Temporary home screen used until each app has real screens.
class PlaceholderHome extends StatelessWidget {
  const PlaceholderHome({
    super.key,
    required this.appName,
    required this.subtitle,
  });

  final String appName;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Scaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const FlameLogo(size: 96),
            const SizedBox(height: 16),
            Text(appName, style: text.headlineMedium),
            const SizedBox(height: 8),
            Text(
              subtitle,
              style: text.bodyLarge?.copyWith(color: BtfColors.blush),
            ),
          ],
        ),
      ),
    );
  }
}
