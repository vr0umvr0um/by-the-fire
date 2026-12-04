import 'package:btf_ui/btf_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/guide.dart';
import '../data/providers.dart';
import '../update/update_controller.dart';
import '../update/update_ui.dart';
import 'add_source_screen.dart';
import 'live_screen.dart';
import 'search_screen.dart';
import 'settings_screen.dart';
import 'works_screen.dart';

/// Main screen: side rail on TV and Windows, bottom bar on phones.
class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  int _tab = 0;

  static const _destinations = [
    (Icons.live_tv_outlined, Icons.live_tv, 'Direct'),
    (Icons.movie_outlined, Icons.movie, 'Films'),
    (Icons.video_library_outlined, Icons.video_library, 'Séries'),
    (Icons.search, Icons.search, 'Recherche'),
    (Icons.settings_outlined, Icons.settings, 'Réglages'),
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      ref.read(importControllerProvider.notifier).refreshStale();
      ref.read(tmdbControllerProvider.notifier).start();
      ref.read(guideControllerProvider.notifier).refreshStale();
      final update = await ref.read(updateControllerProvider.notifier).check();
      if (update != null && mounted) await showUpdateDialog(context, update);
    });
  }

  @override
  Widget build(BuildContext context) {
    if (ref.watch(sourcesProvider).isEmpty) return const _Welcome();
    final body = switch (_tab) {
      0 => const LiveScreen(),
      1 => const WorksScreen(series: false),
      2 => const WorksScreen(series: true),
      3 => const SearchScreen(),
      _ => const SettingsScreen(),
    };
    if (ref.watch(formFactorProvider).isMobile) {
      return Scaffold(
        body: SafeArea(child: body),
        bottomNavigationBar: NavigationBar(
          selectedIndex: _tab,
          onDestinationSelected: (i) => setState(() => _tab = i),
          destinations: [
            for (final (icon, selected, label) in _destinations)
              NavigationDestination(
                icon: Icon(icon),
                selectedIcon: Icon(selected),
                label: label,
              ),
          ],
        ),
      );
    }
    return Scaffold(
      body: Row(
        children: [
          FocusTraversalGroup(
            child: NavigationRail(
              selectedIndex: _tab,
              onDestinationSelected: (i) => setState(() => _tab = i),
              labelType: NavigationRailLabelType.all,
              // The logo leads back to live TV (mouse and touch; the remote
              // skips it).
              leading: Padding(
                padding: const EdgeInsets.symmetric(vertical: 16),
                child: Tooltip(
                  message: 'By The Fire TV · retour au direct',
                  child: GestureDetector(
                    onTap: () => setState(() => _tab = 0),
                    child: const MouseRegion(
                      cursor: SystemMouseCursors.click,
                      child: Icon(
                        Icons.local_fire_department,
                        color: BtfColors.rose,
                        size: 36,
                      ),
                    ),
                  ),
                ),
              ),
              destinations: [
                for (final (icon, selected, label) in _destinations)
                  NavigationRailDestination(
                    icon: Icon(icon),
                    selectedIcon: Icon(selected),
                    label: Text(label),
                  ),
              ],
            ),
          ),
          const VerticalDivider(width: 1),
          Expanded(child: FocusTraversalGroup(child: body)),
        ],
      ),
    );
  }
}

class _Welcome extends StatelessWidget {
  const _Welcome();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.local_fire_department,
              color: BtfColors.rose,
              size: 72,
            ),
            const SizedBox(height: 16),
            Text(
              'By The Fire TV',
              style: Theme.of(context).textTheme.headlineMedium,
            ),
            const SizedBox(height: 8),
            const Text(
              'Ajoute ta playlist Xtream Codes ou M3U pour commencer.',
            ),
            const SizedBox(height: 24),
            FilledButton.icon(
              autofocus: true,
              icon: const Icon(Icons.add),
              label: const Text('Ajouter une source'),
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const AddSourceScreen(),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
