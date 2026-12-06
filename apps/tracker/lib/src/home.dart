import 'dart:async';

import 'package:btf_common/btf_common.dart';
import 'package:btf_ui/btf_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'calendar_screen.dart';
import 'data.dart';
import 'for_you_screen.dart';
import 'library_screen.dart';
import 'notifications.dart';
import 'search_screen.dart';
import 'settings_screen.dart';
import 'stats_screen.dart';
import 'up_next_screen.dart';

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
      unawaited(runWeeklyBackup(ref));
    });
  }

  @override
  Widget build(BuildContext context) {
    const titles = [
      'À suivre',
      'Calendrier',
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
            // Large system text on a small phone: shortened, never cut off.
            Flexible(
              child: Text(
                titles[_tab],
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        actions: [
          const SyncIndicator(),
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
          UpNextScreen(),
          CalendarScreen(),
          LibraryScreen(),
          ForYouScreen(),
          SearchScreen(),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: ref.read(trackerTabProvider.notifier).show,
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.play_circle_outline),
            selectedIcon: Icon(Icons.play_circle),
            label: 'À suivre',
          ),
          NavigationDestination(
            icon: Icon(Icons.calendar_month_outlined),
            selectedIcon: Icon(Icons.calendar_month),
            label: 'Calendrier',
          ),
          NavigationDestination(
            icon: Icon(Icons.video_library_outlined),
            selectedIcon: Icon(Icons.video_library),
            label: 'Bibliothèque',
          ),
          NavigationDestination(
            icon: Icon(Icons.auto_awesome_outlined),
            selectedIcon: Icon(Icons.auto_awesome),
            label: 'Pour toi',
          ),
          NavigationDestination(icon: Icon(Icons.search), label: 'Rechercher'),
        ],
      ),
    );
  }
}
