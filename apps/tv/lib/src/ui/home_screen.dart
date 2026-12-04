import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_ui/btf_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/providers.dart';
import '../update/update_controller.dart';
import '../update/update_ui.dart';
import 'add_source_screen.dart';
import 'live_screen.dart';
import 'settings_screen.dart';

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
    (Icons.settings_outlined, Icons.settings, 'Réglages'),
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      ref.read(importControllerProvider.notifier).refreshStale();
      final update = await ref.read(updateControllerProvider.notifier).check();
      if (update != null && mounted) await showUpdateDialog(context, update);
    });
  }

  @override
  Widget build(BuildContext context) {
    if (ref.watch(sourcesProvider).isEmpty) return const _Welcome();
    final body = switch (_tab) {
      0 => const LiveScreen(),
      1 => const _Coming(kind: ContentKind.movie),
      2 => const _Coming(kind: ContentKind.series),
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
              leading: const Padding(
                padding: EdgeInsets.symmetric(vertical: 16),
                child: Icon(
                  Icons.local_fire_department,
                  color: BtfColors.ember,
                  size: 36,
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
              color: BtfColors.ember,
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

/// Movies and series arrive with step 3 (posters, TMDB, versions).
class _Coming extends ConsumerWidget {
  const _Coming({required this.kind});

  final ContentKind kind;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(catalogRevisionProvider);
    final source = ref.watch(activeSourceProvider);
    final count = source == null
        ? 0
        : ref
              .watch(catalogStoreProvider)
              .count(sourceId: source.id, kind: kind);
    return Center(
      child: Text(
        '$count ${kindLabel(kind).toLowerCase()} importés.\n'
        'Les affiches et les fiches arrivent à la prochaine version.',
        textAlign: TextAlign.center,
      ),
    );
  }
}
