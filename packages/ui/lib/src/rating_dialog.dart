import 'package:material_ui/material_ui.dart';

/// Asks for a rating out of 10, [rating] being the current one: 1 to 10,
/// 0 for « Retirer la note », null when cancelled.
Future<int?> askRating(BuildContext context, int? rating) => showDialog<int>(
  context: context,
  builder: (context) => AlertDialog(
    title: const Text('Ma note'),
    content: Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (var n = 1; n <= 10; n++)
          ChoiceChip(
            autofocus: n == (rating ?? 1),
            label: Text('$n'),
            selected: rating == n,
            onSelected: (_) => Navigator.of(context).pop(n),
          ),
      ],
    ),
    actions: [
      if (rating != null)
        TextButton(
          onPressed: () => Navigator.of(context).pop(0),
          child: const Text('Retirer la note'),
        ),
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Annuler'),
      ),
    ],
  ),
);
