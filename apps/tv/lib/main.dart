import 'dart:io';

import 'package:btf_ui/btf_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path_provider/path_provider.dart';

import 'src/data/providers.dart';
import 'src/platform/form_factor.dart';
import 'src/ui/home_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  final formFactor = await detectFormFactor();
  final dir = await getApplicationSupportDirectory();
  await dir.create(recursive: true);
  runApp(
    ProviderScope(
      overrides: [
        formFactorProvider.overrideWithValue(formFactor),
        dbPathProvider.overrideWithValue(
          '${dir.path}${Platform.pathSeparator}catalog.db',
        ),
      ],
      child: const ByTheFireTvApp(),
    ),
  );
}

class ByTheFireTvApp extends StatelessWidget {
  const ByTheFireTvApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'By The Fire TV',
      debugShowCheckedModeBanner: false,
      theme: BtfTheme.dark(),
      // The OK button of Android TV remotes activates the focused element.
      shortcuts: {
        ...WidgetsApp.defaultShortcuts,
        const SingleActivator(LogicalKeyboardKey.select):
            const ActivateIntent(),
      },
      home: const HomeScreen(),
    );
  }
}
