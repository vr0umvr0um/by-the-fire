import 'package:btf_ui/btf_ui.dart';
import 'package:material_ui/material_ui.dart';

/// Why a screen or a list has nothing to show, in its middle.
class ScreenMessage extends StatelessWidget {
  const ScreenMessage(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: EdgeInsets.fromLTRB(
        24,
        24,
        24 + MediaQuery.paddingOf(context).right,
        24,
      ),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: const TextStyle(color: BtfColors.blush),
      ),
    ),
  );
}
