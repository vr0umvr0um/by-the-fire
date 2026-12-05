import 'package:btf_ui/btf_ui.dart';
import 'package:material_ui/material_ui.dart';

/// An empty list, with a picture, what to do, and maybe a button. Inside
/// a scrollable so that « pull to refresh » still works on it.
class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    required this.icon,
    required this.title,
    this.text,
    this.action,
  });

  final IconData icon;
  final String title;
  final String? text;

  /// Label and what it does.
  final (String, VoidCallback)? action;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => SingleChildScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: constraints.maxHeight),
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 96,
                  height: 96,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: BtfColors.rose.withValues(alpha: 0.12),
                  ),
                  child: Icon(icon, size: 48, color: BtfColors.rose),
                ),
                const SizedBox(height: 20),
                Text(
                  title,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                if (text != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    text!,
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: BtfColors.blush),
                  ),
                ],
                if (action case (final label, final onTap)) ...[
                  const SizedBox(height: 20),
                  FilledButton.tonal(onPressed: onTap, child: Text(label)),
                ],
              ],
            ),
          ),
        ),
      ),
    ),
  );
}
