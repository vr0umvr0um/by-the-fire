import 'package:material_ui/material_ui.dart';

/// The cross at the end of a search field: empties it, shown only when
/// something is typed. [onCleared] runs after (to search again, or to
/// show everything).
class ClearFieldButton extends StatelessWidget {
  const ClearFieldButton(this.controller, {super.key, this.onCleared});

  final TextEditingController controller;
  final VoidCallback? onCleared;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: controller,
    builder: (context, value, _) => value.text.isEmpty
        ? const SizedBox.shrink()
        : IconButton(
            tooltip: 'Effacer',
            icon: const Icon(Icons.close),
            onPressed: () {
              controller.clear();
              onCleared?.call();
            },
          ),
  );
}
