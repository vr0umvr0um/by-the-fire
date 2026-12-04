import 'package:btf_ui/btf_ui.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  runApp(const ByTheFireTrackerApp());
}

class ByTheFireTrackerApp extends StatelessWidget {
  const ByTheFireTrackerApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'By The Fire Tracker',
      debugShowCheckedModeBanner: false,
      theme: BtfTheme.dark(),
      // The app speaks French: so do the texts Flutter writes itself
      // (tooltips, copy and paste menu, dialogs).
      locale: const Locale('fr'),
      supportedLocales: const [Locale('fr')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: const PlaceholderHome(
        appName: 'By The Fire Tracker',
        subtitle: 'Étape 0 : squelette',
      ),
    );
  }
}
