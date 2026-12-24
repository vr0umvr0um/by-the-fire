import 'package:material_ui/material_ui.dart';

/// Asks before doing [action]; false when left. [careful]: « Annuler » has
/// the focus, against a slip of the remote.
Future<bool> confirm(
  BuildContext context, {
  required String title,
  required String text,
  required String action,
  bool careful = false,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(text),
        actions: [
          TextButton(
            autofocus: careful,
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Annuler'),
          ),
          FilledButton(
            autofocus: !careful,
            onPressed: () => Navigator.pop(context, true),
            child: Text(action),
          ),
        ],
      ),
    ) ??
    false;
