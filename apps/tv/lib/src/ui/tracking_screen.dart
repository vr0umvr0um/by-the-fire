import 'dart:async';

import 'package:btf_tracker/btf_tracker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'followed_screen.dart';
import 'watch_journal_screen.dart';

/// « Suivie » on the phone and the PC: the list, and the screens of the
/// tracker. Android TV keeps [FollowedScreen] alone.
class TrackingScreen extends ConsumerStatefulWidget {
  const TrackingScreen({super.key});

  @override
  ConsumerState<TrackingScreen> createState() => _TrackingScreenState();
}

class _TrackingScreenState extends ConsumerState<TrackingScreen> {
  @override
  void initState() {
    super.initState();
    // Posters and running times of works that came without.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(ref.read(factsFetchProvider.notifier).run());
    });
  }

  void _open(Widget screen) => unawaited(
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => screen)),
  );

  @override
  Widget build(BuildContext context) {
    // The empty lists of the tracker lead to its search.
    ref.listen(trackerTabProvider, (_, tab) {
      if (tab != TrackerTab.search) return;
      ref.read(trackerTabProvider.notifier).show(TrackerTab.home);
      _open(
        Scaffold(
          appBar: AppBar(title: const Text('Rechercher')),
          body: const SearchScreen(),
        ),
      );
    });
    return DefaultTabController(
      length: 3,
      child: Column(
        children: [
          Row(
            children: [
              const Expanded(
                child: TabBar(
                  isScrollable: true,
                  tabAlignment: TabAlignment.start,
                  // The three tabs fit the width of a small phone.
                  labelPadding: EdgeInsets.symmetric(horizontal: 10),
                  tabs: [
                    Tab(text: 'Ma liste'),
                    Tab(text: 'À suivre'),
                    Tab(text: 'Bibliothèque'),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Historique',
                icon: const Icon(Icons.history),
                onPressed: () => _open(const WatchJournalScreen()),
              ),
              IconButton(
                tooltip: 'Statistiques',
                icon: const Icon(Icons.insights),
                onPressed: () => _open(const StatsScreen()),
              ),
            ],
          ),
          const Expanded(
            child: TabBarView(
              // Swiping sideways marks an episode of « À suivre » watched.
              physics: NeverScrollableScrollPhysics(),
              children: [
                FollowedScreen(title: false),
                UpNextScreen(),
                LibraryScreen(),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
