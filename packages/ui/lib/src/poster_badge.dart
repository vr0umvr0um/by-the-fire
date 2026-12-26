import 'package:material_ui/material_ui.dart';

import 'colors.dart';

/// « Nouvel épisode », in the corner of a poster.
class PosterBadge extends StatelessWidget {
  const PosterBadge(this.label, {super.key});

  final String label;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
    decoration: BoxDecoration(
      color: BtfColors.violet,
      borderRadius: BorderRadius.circular(4),
    ),
    child: Text(
      label,
      style: const TextStyle(fontSize: 11, color: Colors.white),
    ),
  );
}
