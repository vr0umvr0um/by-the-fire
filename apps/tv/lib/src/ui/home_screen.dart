import 'dart:async';

import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_ui/btf_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/guide.dart';
import '../data/providers.dart';
import '../data/source_account.dart';
import 'add_source_screen.dart';
import 'focus_tile.dart';
import 'followed_screen.dart';
import 'for_you_screen.dart';
import 'home_rows.dart' show HomeTab;
import 'live_screen.dart';
import 'player_screen.dart';
import 'search_screen.dart';
import 'settings_screen.dart';
import 'source_transfer_screens.dart';
import 'tracking_screen.dart';
import 'tracking_settings.dart';
import 'works_screen.dart';

/// Main screen: side rail on TV and Windows, bottom bar on phones.
class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  /// Opens on « Accueil ».
  int _tab = 0;

  static const _searchTab = 6;

  /// « Dicter » from « Suivie »: the search listens as it opens.
  bool _dictate = false;

  static const _destinations = [
    (Icons.home_outlined, Icons.home, 'Accueil'),
    (Icons.bookmark_border, Icons.bookmark, 'Suivie'),
    (Icons.live_tv_outlined, Icons.live_tv, 'Direct'),
    (Icons.movie_outlined, Icons.movie, 'Films'),
    (Icons.video_library_outlined, Icons.video_library, 'Séries'),
    (Icons.auto_awesome_outlined, Icons.auto_awesome, 'Pour toi'),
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
      ref.read(syncControllerProvider); // Synchronises from now on.
      unawaited(runWeeklyBackup(ref));
      unawaited(startReminders(ref));
      _resumeLastChannel();
      _warnSubscription();
      if (mounted) await checkForUpdate(context, ref, tvUpdates);
      if (mounted) await showNotesAfterUpdate(context, ref, tvUpdates);
    });
    // The app may stay open for days on a TV: the sources are refreshed
    // as they get old, not only at launch.
    _refreshTimer = Timer.periodic(const Duration(hours: 1), (_) {
      ref.read(importControllerProvider.notifier).refreshStale();
    });
  }

  Timer? _refreshTimer;

  @override
  void dispose() {
    _refreshTimer?.cancel();
    super.dispose();
  }

  /// Once a day at most: the subscription of a source ends within a week.
  void _warnSubscription() {
    final store = ref.read(catalogStoreProvider);
    final now = DateTime.now();
    final today = '${now.year}-${now.month}-${now.day}';
    if (store.setting(_warnedKey) == today || !mounted) return;
    for (final source in ref.read(sourcesProvider)) {
      final account = storedAccount(store, source.id);
      if (account == null || !accountEndsSoon(account, now)) continue;
      store.setSetting(_warnedKey, today);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 10),
          content: Text(
            '« ${source.name} » : ${accountLine(account, now)}. '
            'Pense à renouveler l’abonnement auprès du fournisseur.',
          ),
        ),
      );
      return;
    }
  }

  static const _warnedKey = 'tv.subscription.warned';

  /// « Reprendre la dernière chaîne » (Réglages): the app opens on it.
  void _resumeLastChannel() {
    final store = ref.read(catalogStoreProvider);
    final source = ref.read(activeSourceProvider);
    if (source == null || store.setting(resumeChannelKey) != 'true') return;
    final recent = store.recentChannels(source.id);
    if (recent.isEmpty || !mounted) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            PlayerScreen(playlist: LivePlaylist.of(recent), index: 0),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (ref.watch(sourcesProvider).isEmpty) return const _Welcome();
    final body = switch (_tab) {
      0 => HomeTab(
        onSearch: (dictate) => setState(() {
          _dictate = dictate;
          _tab = _searchTab;
        }),
      ),
      1 =>
        ref.watch(formFactorProvider).isTv
            ? const FollowedScreen()
            : const TrackingScreen(),
      2 => const LiveScreen(),
      3 => const WorksScreen(series: false),
      4 => const WorksScreen(series: true),
      5 => const ForYouScreen(),
      _searchTab => SearchScreen(dictate: _dictate),
      _ => const SettingsScreen(),
    };
    if (ref.watch(formFactorProvider).isMobile) {
      return Scaffold(
        body: SafeArea(child: body),
        bottomNavigationBar: NavigationBar(
          // Eight labels do not fit a phone's width: a long press names them.
          labelBehavior: NavigationDestinationLabelBehavior.alwaysHide,
          selectedIndex: _tab,
          onDestinationSelected: (i) => setState(() {
            _tab = i;
            _dictate = false;
          }),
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
            child: _Rail(
              selected: _tab,
              onSelect: (i) => setState(() {
                _tab = i;
                _dictate = false;
              }),
            ),
          ),
          const VerticalDivider(width: 1),
          Expanded(child: FocusTraversalGroup(child: body)),
        ],
      ),
    );
  }
}

/// Side menu of TV and Windows. Its entries show the focus as everywhere
/// else in the app: rose border, violet when chosen.
class _Rail extends StatelessWidget {
  const _Rail({required this.selected, required this.onSelect});

  final int selected;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    // The whole height of the window, entries at the top.
    return Container(
      width: 88,
      height: double.infinity,
      alignment: Alignment.topCenter,
      color: BtfColors.dusk,
      // Scrolls in a window too short for the whole menu.
      child: SingleChildScrollView(
        child: Column(
          children: [
            // The logo leads back to live TV (mouse and touch; the remote
            // skips it).
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Tooltip(
                message: 'By The Fire TV · retour au direct',
                child: GestureDetector(
                  onTap: () => onSelect(0),
                  child: const MouseRegion(
                    cursor: SystemMouseCursors.click,
                    child: TvLogo(),
                  ),
                ),
              ),
            ),
            // How the synchronisation is doing (mouse and touch).
            const ExcludeFocus(child: SyncIndicator()),
            for (final (i, (icon, chosen, label))
                in _HomeScreenState._destinations.indexed)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                child: FocusTile(
                  selected: i == selected,
                  onTap: () => onSelect(i),
                  padding: const EdgeInsets.symmetric(
                    vertical: 8,
                    horizontal: 4,
                  ),
                  // Every entry the width of the menu: same squares, the
                  // longest label (« Réglages ») inside its border too.
                  child: SizedBox(
                    width: double.infinity,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          i == selected ? chosen : icon,
                          color: i == selected ? Colors.white : BtfColors.blush,
                        ),
                        const SizedBox(height: 4),
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            label,
                            maxLines: 1,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: i == selected
                                  ? FontWeight.w600
                                  : FontWeight.normal,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _Welcome extends ConsumerWidget {
  const _Welcome();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // On the TV and the PC, the phone sends the source: nothing to type
    // with the remote. On a phone, the form.
    final fromPhone = !ref.watch(formFactorProvider).isMobile;
    void add() => Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => const AddSourceScreen()));
    return Scaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const TvLogo(size: 72),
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
            if (fromPhone) ...[
              FilledButton.icon(
                autofocus: true,
                icon: const Icon(Icons.qr_code_2),
                label: const Text('Depuis mon téléphone'),
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const ReceiveSourceScreen(),
                  ),
                ),
              ),
              const Padding(
                padding: EdgeInsets.fromLTRB(24, 8, 24, 16),
                child: Text(
                  'Scanne le QR code avec l’app By The Fire du téléphone : '
                  'la source arrive ici sans rien taper.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: BtfColors.blush),
                ),
              ),
              OutlinedButton.icon(
                icon: const Icon(Icons.keyboard),
                label: const Text('Ajouter une source'),
                onPressed: add,
              ),
            ] else
              FilledButton.icon(
                autofocus: true,
                icon: const Icon(Icons.add),
                label: const Text('Ajouter une source'),
                onPressed: add,
              ),
          ],
        ),
      ),
    );
  }
}
