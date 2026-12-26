import 'dart:async';

import 'package:btf_common/btf_common.dart';
import 'package:btf_ui/btf_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'data.dart';
import 'for_you_screen.dart';
import 'history_screen.dart';
import 'library_screen.dart';
import 'notifications.dart';
import 'search_screen.dart';
import 'settings_screen.dart';
import 'stats_screen.dart';
import 'up_next_screen.dart';

/// The keys of the computer: Échap goes back, Ctrl+1 to 5 open a place,
/// Ctrl+F the search, F1 lists them. Above every screen of [navigator].
class TrackerShortcuts extends ConsumerWidget {
  const TrackerShortcuts({
    super.key,
    required this.navigator,
    required this.child,
  });

  final GlobalKey<NavigatorState> navigator;
  final Widget child;

  static const _keys = [
    ('Échap', 'Revenir en arrière'),
    (
      'Ctrl+1 à Ctrl+5',
      'Accueil, À suivre, Bibliothèque, Pour toi, Rechercher',
    ),
    ('Ctrl+F', 'Rechercher'),
    ('Clic droit, touche Menu, Maj+F10', 'Actions d’une affiche'),
    ('F1', 'Cette aide'),
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    void open(int tab) {
      navigator.currentState?.popUntil((r) => r.isFirst);
      ref.read(trackerTabProvider.notifier).show(tab);
    }

    void help() {
      final context = navigator.currentContext;
      if (context == null) return;
      showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Raccourcis clavier'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final (key, what) in _keys)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: '$key  ',
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        TextSpan(text: what),
                      ],
                    ),
                  ),
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Fermer'),
            ),
          ],
        ),
      );
    }

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            navigator.currentState?.maybePop(),
        const SingleActivator(LogicalKeyboardKey.f1): help,
        const SingleActivator(LogicalKeyboardKey.keyF, control: true): () =>
            open(TrackerTab.search),
        for (final (i, key) in const [
          LogicalKeyboardKey.digit1,
          LogicalKeyboardKey.digit2,
          LogicalKeyboardKey.digit3,
          LogicalKeyboardKey.digit4,
          LogicalKeyboardKey.digit5,
        ].indexed)
          SingleActivator(key, control: true): () => open(i),
      },
      child: child,
    );
  }
}

/// The five places of the tracker, at the bottom of the screen; the
/// settings behind the gear above.
class TrackerHome extends ConsumerStatefulWidget {
  const TrackerHome({super.key});

  @override
  ConsumerState<TrackerHome> createState() => _TrackerHomeState();
}

class _TrackerHomeState extends ConsumerState<TrackerHome> {
  int get _tab => ref.watch(trackerTabProvider);

  @override
  void initState() {
    super.initState();
    // Starts the synchronisation (when connected), the release
    // notifications (Android), and reads from TMDB the posters and running
    // times of works that came without (imports, other devices); offers a
    // newer version when there is one.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref.read(syncControllerProvider);
      ref.read(notificationSchedulerProvider);
      ref.read(factsFetchProvider.notifier).run();
      checkForUpdate(context, ref, trackerUpdates);
      unawaited(showNotesAfterUpdate(context, ref, trackerUpdates));
      unawaited(runWeeklyBackup(ref));
    });
  }

  @override
  Widget build(BuildContext context) {
    const titles = [
      'Accueil',
      'À suivre',
      'Bibliothèque',
      'Pour toi',
      'Rechercher',
    ];
    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            const TrackerLogo(size: 30),
            const SizedBox(width: 10),
            // Four buttons on a small phone, large system text: smaller,
            // never cut off.
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(titles[_tab], maxLines: 1),
              ),
            ),
          ],
        ),
        actions: [
          const SyncIndicator(),
          IconButton(
            tooltip: 'Historique',
            icon: const Icon(Icons.history),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const HistoryScreen()),
            ),
          ),
          IconButton(
            tooltip: 'Statistiques',
            icon: const Icon(Icons.insights),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const StatsScreen()),
            ),
          ),
          IconButton(
            tooltip: 'Réglages',
            icon: const Icon(Icons.settings_outlined),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => Scaffold(
                  appBar: AppBar(title: const Text('Réglages')),
                  body: const SettingsScreen(),
                ),
              ),
            ),
          ),
        ],
      ),
      body: IndexedStack(
        index: _tab,
        children: const [
          TrackerAccueil(),
          UpNextScreen(),
          LibraryScreen(),
          ForYouScreen(),
          SearchScreen(),
        ],
      ),
      bottomNavigationBar: _bottomBar(context),
    );
  }

  /// « Bibliothèque » on one line at a fifth of a small phone's width.
  Widget _bottomBar(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.1,
      child: NavigationBar(
        labelTextStyle: WidgetStateProperty.resolveWith(
          (states) => TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w500,
            letterSpacing: 0,
            color: states.contains(WidgetState.selected)
                ? colors.onSurface
                : colors.onSurfaceVariant,
          ),
        ),
        selectedIndex: _tab,
        onDestinationSelected: ref.read(trackerTabProvider.notifier).show,
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.home_outlined),
            selectedIcon: Icon(Icons.home),
            label: 'Accueil',
          ),
          NavigationDestination(
            icon: Icon(Icons.play_circle_outline),
            selectedIcon: Icon(Icons.play_circle),
            label: 'À suivre',
          ),
          NavigationDestination(
            icon: Icon(Icons.video_library_outlined),
            selectedIcon: Icon(Icons.video_library),
            label: 'Bibliothèque',
          ),
          NavigationDestination(
            icon: Icon(Icons.recommend_outlined),
            selectedIcon: Icon(Icons.recommend),
            label: 'Pour toi',
          ),
          NavigationDestination(icon: Icon(Icons.search), label: 'Rechercher'),
        ],
      ),
    );
  }
}
