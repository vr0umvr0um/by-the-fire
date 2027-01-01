import 'dart:async';

import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_ui/btf_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/guide.dart';
import '../data/providers.dart';
import '../data/source_account.dart';
import 'add_source_screen.dart';
import 'category_browser.dart'
    show BrowsingArea, CroppedRight, browsingProvider, menuMotion;
import 'focus_tile.dart';
import 'followed_screen.dart';
import 'remote_focus.dart';
import 'home_rows.dart' show HomeTab;
import 'live_screen.dart';
import 'player_screen.dart';
import 'search_screen.dart';
import 'settings_screen.dart';
import 'source_transfer_screens.dart';
import 'works_screen.dart';

/// Main screen: side rail on TV and Windows, bottom bar on phones.
/// 'true': the menu on the left keeps its icons alone.
const reducedRailKey = 'tv.reducedRail';

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  /// Opens on « Accueil ».
  int _tab = 0;

  static const _searchTab = 5;

  /// « Dicter » from « Accueil »: the search listens as it opens.
  bool _dictate = false;

  static const _destinations = [
    (Icons.home_outlined, Icons.home, 'Accueil'),
    (Icons.bookmark_border, Icons.bookmark, 'Suivie'),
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
      ref.read(syncControllerProvider); // Synchronises from now on.
      unawaited(runWeeklyBackup(ref));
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

  final _railNodes = [for (final _ in _destinations) FocusNode()];

  @override
  void dispose() {
    for (final node in _railNodes) {
      node.dispose();
    }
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
    openChannel(context, LivePlaylist.of(recent), 0);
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
      1 => const FollowedScreen(),
      2 => const LiveScreen(),
      3 => const WorksScreen(series: false),
      4 => const WorksScreen(series: true),
      _searchTab => SearchScreen(dictate: _dictate),
      _ => const SettingsScreen(),
    };
    if (ref.watch(formFactorProvider).isMobile) {
      return Scaffold(
        body: SafeArea(child: body),
        bottomNavigationBar: NavigationBar(
          // Seven labels do not fit a phone's width: a long press names them.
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
    ref.watch(userDataRevisionProvider);
    final always =
        ref.watch(catalogStoreProvider).setting(reducedRailKey) == 'true';
    final reduces = always || body is WorksScreen || body is LiveScreen;
    final reduced = always || reduces && ref.watch(browsingProvider);
    final motion = menuMotion(context);
    return Scaffold(
      body: LayoutBuilder(
        builder: (context, box) => Stack(
          children: [
            AnimatedPositioned(
              duration: motion,
              left: 0,
              top: 0,
              bottom: 0,
              width: reduced ? _Rail.reducedWidth : _Rail.width,
              child: BrowsingArea(
                browsing: false,
                child: Pane(
                  entry: () => _railNodes[_tab],
                  child: _Rail(
                    nodes: _railNodes,
                    selected: _tab,
                    reduced: reduced,
                    onSelect: (i) => setState(() {
                      _tab = i;
                      _dictate = false;
                    }),
                  ),
                ),
              ),
            ),
            // As wide as with the reduced menu, and only moved (see
            // CategoryBrowser).
            AnimatedPositioned(
              duration: motion,
              left: reduced ? _Rail.reducedWidth : _Rail.width,
              top: 0,
              bottom: 0,
              width:
                  box.maxWidth - (reduces ? _Rail.reducedWidth : _Rail.width),
              child: Row(
                children: [
                  const VerticalDivider(width: 1),
                  Expanded(
                    child: CroppedRight(
                      reduces && !reduced
                          ? _Rail.width - _Rail.reducedWidth
                          : 0,
                      child: Pane(child: body),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Side menu of TV and Windows. Its entries show the focus as everywhere
/// else in the app: rose border, violet when chosen.
class _Rail extends StatelessWidget {
  const _Rail({
    required this.nodes,
    required this.selected,
    required this.reduced,
    required this.onSelect,
  });

  static const width = 88.0;
  static const reducedWidth = 56.0;

  final List<FocusNode> nodes;
  final int selected;

  /// The icons alone, in entries as high.
  final bool reduced;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final motion = menuMotion(context);
    final labelHeight = MediaQuery.textScalerOf(context).scale(18);
    Widget entry(int i) {
      final (icon, chosen, label) = _HomeScreenState._destinations[i];
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        child: FocusTile(
          focusNode: nodes[i],
          selected: i == selected,
          onTap: () => onSelect(i),
          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
          // Every entry the width of the menu: same squares, the
          // longest label (« Réglages ») inside its border too.
          child: SizedBox(
            width: double.infinity,
            height: 28 + labelHeight,
            child: Column(
              children: [
                AnimatedSlide(
                  duration: motion,
                  // Alone, in the middle of its entry.
                  offset: Offset(0, reduced ? (labelHeight + 4) / 2 / 24 : 0),
                  child: Icon(
                    i == selected ? chosen : icon,
                    color: i == selected ? Colors.white : BtfColors.blush,
                  ),
                ),
                const SizedBox(height: 4),
                SizedBox(
                  height: labelHeight,
                  child: AnimatedOpacity(
                    duration: motion,
                    opacity: reduced ? 0 : 1,
                    alwaysIncludeSemantics: true,
                    child: FittedBox(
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
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    // The whole height of the window: the entries at the top, « Réglages »
    // apart at the bottom.
    return Container(
      height: double.infinity,
      alignment: Alignment.topCenter,
      color: BtfColors.dusk,
      // Scrolls in a window too short for the whole menu.
      child: Column(
        children: [
          Expanded(
            child: SingleChildScrollView(
              child: Column(
                children: [
                  // The logo leads back to « Accueil » (mouse and touch; the remote
                  // skips it).
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    child: Tooltip(
                      message: 'By The Fire TV · retour à l’accueil',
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
                  for (var i = 0; i < nodes.length - 1; i++) entry(i),
                ],
              ),
            ),
          ),
          entry(nodes.length - 1),
          const SizedBox(height: 4),
        ],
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
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 24),
              child: Text(
                'Ajoute ta playlist Xtream Codes pour commencer.',
                textAlign: TextAlign.center,
              ),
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
