import 'dart:io';

import 'package:btf_common/btf_common.dart';
import 'package:btf_ui/btf_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import 'src/home.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final dir = await getApplicationSupportDirectory();
  await dir.create(recursive: true);
  CrashLog.install(File('${dir.path}${Platform.pathSeparator}errors.log'));
  runApp(
    ProviderScope(
      overrides: [
        dbPathProvider.overrideWithValue(
          '${dir.path}${Platform.pathSeparator}tracker.db',
        ),
      ],
      child: const ByTheFireTrackerApp(),
    ),
  );
}

class ByTheFireTrackerApp extends StatefulWidget {
  const ByTheFireTrackerApp({super.key});

  @override
  State<ByTheFireTrackerApp> createState() => _ByTheFireTrackerAppState();
}

class _ByTheFireTrackerAppState extends State<ByTheFireTrackerApp> {
  final _navigator = GlobalKey<NavigatorState>();

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'By The Fire Tracker',
      navigatorKey: _navigator,
      builder: (context, child) =>
          TrackerShortcuts(navigator: _navigator, child: child!),
      debugShowCheckedModeBanner: false,
      theme: BtfTheme.dark(),
      // The app speaks French: so do the texts Flutter writes itself
      // (tooltips, copy and paste menu, dialogs).
      locale: const Locale('fr'),
      supportedLocales: const [Locale('fr')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: const TrackerHome(),
    );
  }
}
