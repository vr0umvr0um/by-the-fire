import 'dart:async';

import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_ui/btf_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/guide.dart';
import '../data/providers.dart';
import 'category_browser.dart';
import 'edit_actions.dart';
import 'focus_tile.dart';
import 'guide_grid.dart';
import 'player_screen.dart';
import 'screen_message.dart';

/// Live TV: categories on the left, channels on the right (TV and desktop),
/// or categories then channels (phone).
class LiveScreen extends ConsumerWidget {
  const LiveScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final source = ref.watch(activeSourceProvider);
    ref.watch(catalogRevisionProvider);
    ref.watch(userDataRevisionProvider);
    ref.watch(recentChannelsRevisionProvider);
    if (source == null) return const SizedBox.shrink();
    final store = ref.watch(catalogStoreProvider);
    if (!store.hasItems(source.id, ContentKind.live)) {
      final status = ref.watch(importControllerProvider)[source.id];
      return ScreenMessage(
        status?.running ?? false
            ? 'Chargement des chaînes…'
            : 'Aucune chaîne dans cette source.',
      );
    }
    final categories = ref.watch(
      categoriesProvider((source.id, ContentKind.live)),
    );
    // « Toutes les chaînes » goes through these categories.
    final total = categories.fold(0, (n, c) => n + c.itemCount);
    final favorites = store.favoriteChannels(source.id).length;
    final recent = store.recentChannels(source.id).length;
    return CategoryBrowser(
      reduces: true,
      categories: [
        BrowseCategory(
          favoritesKey,
          'Favoris',
          count: favorites,
          icon: Icons.star,
        ),
        if (recent > 0)
          BrowseCategory(
            recentKey,
            'Récentes',
            count: recent,
            icon: Icons.history,
          ),
        for (final g in store.customGroups(ContentKind.live))
          if (g.itemCount > 0)
            BrowseCategory(
              groupKey(g.id),
              g.name,
              count: g.itemCount,
              icon: Icons.folder_special,
            ),
        BrowseCategory(allKey, 'Toutes les chaînes', count: total),
        ...providerCategories(categories),
      ],
      // Whole beside the menus too, its times and stars in sight.
      builder: (context, c) => SafeArea(
        left: false,
        top: false,
        bottom: false,
        child: ChannelList(sourceId: source.id, categoryKey: c.key),
      ),
    );
  }
}

/// Channels of one category, all of them, or the favorites, loaded page by
/// page: a list of tens of thousands of channels opens instantly.
class ChannelList extends ConsumerStatefulWidget {
  const ChannelList({
    super.key,
    required this.sourceId,
    this.categoryKey = allKey,
  });

  final int sourceId;
  final String categoryKey;

  @override
  ConsumerState<ChannelList> createState() => _ChannelListState();
}

class _ChannelListState extends ConsumerState<ChannelList> {
  double get _rowHeight => rowExtent(context, 72);

  String _query = '';

  /// The big letter shown while the list scrolls fast, and the scroll burst
  /// it is measured on: a burst ends 700 ms after the last move.
  String? _letter;
  Timer? _burstEnd;
  DateTime? _burstStart;
  double _burst = 0;

  int get sourceId => widget.sourceId;
  String get categoryKey => widget.categoryKey;

  @override
  void didUpdateWidget(ChannelList old) {
    super.didUpdateWidget(old);
    if (old.categoryKey != widget.categoryKey) _query = '';
  }

  @override
  void dispose() {
    _burstEnd?.cancel();
    super.dispose();
  }

  bool _onScroll(ScrollNotification n, LivePlaylist playlist) {
    if (n is! ScrollUpdateNotification || playlist.length == 0) return false;
    final now = DateTime.now();
    _burstStart ??= now;
    _burst += (n.scrollDelta ?? 0).abs();
    _burstEnd?.cancel();
    _burstEnd = Timer(const Duration(milliseconds: 700), () {
      _burstStart = null;
      _burst = 0;
      if (mounted && _letter != null) setState(() => _letter = null);
    });
    final seconds = now.difference(_burstStart!).inMilliseconds / 1000 + 0.05;
    if (_burst < 10 * _rowHeight || _burst / seconds < 15 * _rowHeight) {
      return false;
    }
    final top = (n.metrics.pixels / _rowHeight).floor();
    final title = playlist[top.clamp(0, playlist.length - 1)]?.title;
    final letter = title == null ? null : _initial(title);
    if (letter != _letter) setState(() => _letter = letter);
    return false;
  }

  /// The first letter of a name, after a « FR| » prefix; « # » for a digit.
  static String? _initial(String title) {
    final name = foldDiacritics(title.split('|').last.trim()).toUpperCase();
    if (name.isEmpty) return null;
    final c = name[0];
    return RegExp('[0-9]').hasMatch(c) ? '#' : c;
  }

  /// The channels whose name holds every word typed, accents aside.
  static LivePlaylist _matching(LivePlaylist all, String query) {
    final words = foldDiacritics(query.toLowerCase()).split(' ')
      ..removeWhere((w) => w.isEmpty);
    return LivePlaylist.of([
      for (var i = 0; i < all.length; i++)
        if (all[i] case final item?
            when words.every(foldDiacritics(item.title.toLowerCase()).contains))
          item,
    ]);
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(catalogRevisionProvider);
    ref.watch(userDataRevisionProvider);
    final store = ref.watch(catalogStoreProvider);
    LivePlaylist playlist;
    final group = groupIdOf(categoryKey);
    if (categoryKey == favoritesKey) {
      playlist = LivePlaylist.of(store.favoriteChannels(sourceId));
    } else if (categoryKey == recentKey) {
      ref.watch(recentChannelsRevisionProvider);
      playlist = LivePlaylist.of(store.recentChannels(sourceId));
    } else if (group != null) {
      playlist = LivePlaylist.of([
        for (final i in store.groupItems(group))
          if (!i.hidden) i,
      ]);
    } else {
      playlist = LivePlaylist(
        store,
        sourceId,
        categoryKey == allKey ? null : categoryKey,
      );
    }
    if (categoryKey == favoritesKey && playlist.length == 0) {
      return const ScreenMessage(
        'Aucune chaîne favorite. Choisis l’étoile à droite d’une chaîne '
        'pour la retrouver ici et sur l’accueil.',
      );
    }
    if (_query.trim().isNotEmpty) playlist = _matching(playlist, _query);
    final movable =
        categoryKey != favoritesKey &&
        categoryKey != allKey &&
        categoryKey != recentKey;
    final view = ref.watch(liveViewProvider);
    void showActions(CatalogItem item) => showChannelActions(
      context,
      ref,
      item,
      groupId: group,
      movable: movable,
    );
    return HeaderAbove(
      header: LayoutBuilder(
        builder: (context, constraints) => _header(
          view,
          wide: constraints.maxWidth >= rowExtent(context, 720),
        ),
      ),
      body: switch (view) {
        LiveView.list => _list(context, playlist, group, movable),
        LiveView.guide => GuideGrid(
          playlist: playlist,
          onLongPress: showActions,
        ),
        LiveView.nowNext => NowNextList(
          playlist: playlist,
          onLongPress: showActions,
        ),
      },
    );
  }

  /// The search field and the three views; when [wide] is false, « Liste »
  /// and « Guide » are their names alone, « En ce moment » its icon alone
  /// (its columns say what it is).
  Widget _header(LiveView view, {required bool wide}) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              key: ValueKey(categoryKey),
              textAlignVertical: TextAlignVertical.center,
              decoration: InputDecoration(
                isDense: true,
                prefixIcon: const Icon(Icons.search),
                hintText: wide ? 'Chercher une chaîne' : 'Filtrer',
              ),
              onChanged: (v) => setState(() => _query = v),
            ),
          ),
          const SizedBox(width: 12),
          SegmentedButton<LiveView>(
            showSelectedIcon: false,
            segments: [
              for (final (v, icon, label) in [
                (LiveView.list, Icons.list, 'Liste'),
                (LiveView.guide, Icons.calendar_view_week, 'Guide'),
                (LiveView.nowNext, Icons.view_column_outlined, 'En ce moment'),
              ])
                if (wide)
                  ButtonSegment(value: v, icon: Icon(icon), label: Text(label))
                else if (v == LiveView.nowNext)
                  ButtonSegment(value: v, icon: Icon(icon), tooltip: label)
                else
                  ButtonSegment(value: v, label: Text(label)),
            ],
            selected: {view},
            onSelectionChanged: (v) =>
                ref.read(liveViewProvider.notifier).set(v.first),
          ),
        ],
      ),
    );
  }

  Widget _list(
    BuildContext context,
    LivePlaylist playlist,
    int? group,
    bool movable,
  ) {
    final store = ref.read(catalogStoreProvider);
    final list = ListView.builder(
      padding: const EdgeInsets.all(8),
      itemExtent: _rowHeight,
      itemCount: playlist.length,
      itemBuilder: (context, i) {
        final item = playlist[i];
        if (item == null) return const SizedBox.shrink();
        final favorite = store.isFavorite(
          item.sourceId,
          ContentKind.live,
          item.externalId,
        );
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: FocusTile(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 4,
                ),
                onTap: () => openChannel(context, playlist, i),
                onLongPress: () => showChannelActions(
                  context,
                  ref,
                  item,
                  groupId: group,
                  movable: movable,
                ),
                child: ChannelRow(item: item, number: i + 1),
              ),
            ),
            // Beside the tile, not in it: « Right » on the remote reaches it.
            Center(
              child: IconButton(
                style: focusRing,
                tooltip: favorite
                    ? 'Retirer des favoris'
                    : 'Ajouter aux favoris',
                icon: Icon(
                  favorite ? Icons.star : Icons.star_border,
                  color: favorite ? BtfColors.rose : BtfColors.blush,
                ),
                onPressed: () => toggleFavoriteChannel(
                  ref,
                  ScaffoldMessenger.maybeOf(context),
                  item,
                ),
              ),
            ),
          ],
        );
      },
    );
    return Stack(
      children: [
        NotificationListener<ScrollNotification>(
          onNotification: (n) => _onScroll(n, playlist),
          child: list,
        ),
        if (_letter case final letter?)
          Center(
            child: IgnorePointer(
              child: Container(
                width: 140,
                height: 140,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: BtfColors.dusk.withValues(alpha: 0.9),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  letter,
                  style: const TextStyle(
                    fontSize: 88,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class ChannelRow extends ConsumerWidget {
  const ChannelRow({super.key, required this.item, required this.number});

  final CatalogItem item;
  final int number;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final now = watchGuideTime(ref, context);
    final (:current, :next) = ref.read(epgServiceProvider).nowNext(item, now);
    const small = TextStyle(color: BtfColors.blush, fontSize: 12);
    return Row(
      children: [
        SizedBox(
          width: 44,
          child: Text(
            '$number',
            style: const TextStyle(color: BtfColors.blush, fontSize: 12),
          ),
        ),
        ChannelLogo(url: item.logo),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Flexible(
                    child: Text(
                      item.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 8),
                  ...itemTags(item),
                ],
              ),
              if (current != null) ...[
                const SizedBox(height: 2),
                Text(
                  '${formatClock(current.start)} · ${current.title}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 13),
                ),
                const SizedBox(height: 4),
                Row(
                  children: [
                    SizedBox(
                      // A phone held upright: room for what comes next.
                      width: MediaQuery.sizeOf(context).width < 600 ? 48 : 160,
                      child: LinearProgressIndicator(
                        value: current.progress(now),
                        minHeight: 4,
                        color: BtfColors.rose,
                      ),
                    ),
                    if (next != null) ...[
                      const SizedBox(width: 12),
                      Flexible(
                        child: Text(
                          'Ensuite ${formatClock(next.start)} · ${next.title}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: small.copyWith(fontSize: 11),
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// Two columns: the programme on air on each channel, and the next one.
class NowNextList extends ConsumerWidget {
  const NowNextList({super.key, required this.playlist, this.onLongPress});

  final LivePlaylist playlist;
  final void Function(CatalogItem item)? onLongPress;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final now = watchGuideTime(ref, context);
    final channelWidth = MediaQuery.sizeOf(context).width < 600 ? 132.0 : 240.0;
    const heading = TextStyle(color: BtfColors.blush, fontSize: 12);
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
          child: Row(
            children: [
              SizedBox(width: channelWidth),
              const Expanded(child: Text('Maintenant', style: heading)),
              const Expanded(child: Text('Ensuite', style: heading)),
            ],
          ),
        ),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.all(8),
            itemExtent: rowExtent(context, 64),
            itemCount: playlist.length,
            itemBuilder: (context, i) {
              final item = playlist[i];
              if (item == null) return const SizedBox.shrink();
              final (:current, :next) = ref
                  .read(epgServiceProvider)
                  .nowNext(item, now);
              return FocusTile(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 4,
                ),
                onTap: () => openChannel(context, playlist, i),
                onLongPress: onLongPress == null
                    ? null
                    : () => onLongPress!(item),
                child: Row(
                  children: [
                    SizedBox(
                      width: channelWidth,
                      child: Row(
                        children: [
                          ChannelLogo(
                            url: item.logo,
                            size: channelWidth < 200
                                ? ChannelLogo.narrowSize
                                : ChannelLogo.listSize,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              item.title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 13),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Expanded(child: _programme(current, now)),
                    Expanded(child: _programme(next, now)),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  /// The start time and title, and how far a programme on air is.
  Widget _programme(EpgProgramme? p, DateTime now) {
    if (p == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(right: 12),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${formatClock(p.start)} · ${p.title}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            // What comes next stays behind what is on.
            style: TextStyle(
              fontSize: 13,
              color: p.isOnAir(now) ? null : BtfColors.blush,
            ),
          ),
          if (p.isOnAir(now)) ...[
            const SizedBox(height: 4),
            LinearProgressIndicator(
              value: p.progress(now),
              minHeight: 4,
              color: BtfColors.rose,
            ),
          ],
        ],
      ),
    );
  }
}

/// Language and quality tags of an entry. Without [resolution], the one its
/// name announces is left out: the player knows the real one.
Iterable<Widget> itemTags(CatalogItem item, {bool resolution = true}) sync* {
  for (final l in item.audio) {
    yield InfoTag(languageLabel(l));
  }
  for (final l in item.subtitles) {
    yield InfoTag('ST ${languageLabel(l)}');
  }
  for (final q in item.quality) {
    if (!resolution && const {'4K', 'FHD', 'HD', 'SD'}.contains(q)) continue;
    yield InfoTag(q, strong: true);
  }
}

/// Every logo on the same card, whatever its shape and its colours.
class ChannelLogo extends StatelessWidget {
  const ChannelLogo({super.key, required this.url, this.size = listSize});

  /// In the lists; smaller where a phone has no room.
  static const listSize = 48.0;
  static const narrowSize = 36.0;

  final String? url;
  final double size;

  @override
  Widget build(BuildContext context) {
    final fallback = Icon(
      Icons.live_tv,
      size: size * 0.5,
      color: BtfColors.blush,
    );
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return Container(
      width: size,
      height: size,
      padding: EdgeInsets.all(size * 0.08),
      decoration: BoxDecoration(
        color: BtfColors.dusk,
        borderRadius: BorderRadius.circular(6),
      ),
      child: url == null || url!.isEmpty
          ? fallback
          : Image.network(
              url!,
              fit: BoxFit.contain,
              cacheWidth: (size * dpr).round(),
              errorBuilder: (_, _, _) => fallback,
            ),
    );
  }
}
