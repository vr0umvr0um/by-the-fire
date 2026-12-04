import 'package:btf_ui/btf_ui.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  runApp(const ByTheFireTvApp());
}

class ByTheFireTvApp extends StatelessWidget {
  const ByTheFireTvApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'By The Fire TV',
      debugShowCheckedModeBanner: false,
      theme: BtfTheme.dark(),
      home: const PlaceholderHome(
        appName: 'By The Fire TV',
        subtitle: 'Étape 0 : squelette',
      ),
    );
  }
}
