import 'dart:math' show min;

import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_ui/btf_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/downloads.dart';
import '../data/guide.dart';
import '../data/providers.dart';
import '../data/reminders.dart';
import '../data/source_account.dart';
import 'downloads_screen.dart' show removeDownload;
import 'edit_actions.dart';
import 'focus_tile.dart';
import 'followed_screen.dart' show followedProvider;
import 'live_screen.dart' show ChannelLogo;
import 'player_screen.dart';
import 'vod_player_screen.dart';
import 'watch_link.dart';
import 'work_screen.dart';
import 'works_screen.dart' show Poster;

/// The rows of « Accueil ». Their order, and those hidden,
/// are chosen in the Réglages.
enum HomeRow {
  favorites('Favoris'),
  resume('Reprendre'),
  continueWatching('Continuer'),
  nextEpisodes('Épisodes suivants'),
  onNow('En ce moment'),
  recentChannels('Chaînes récentes'),
  reminders('Bientôt à la télé'),
  newInPlaylist('Nouveautés dans ta playlist'),
  trending('Tendances de la semaine'),
  downloads('Téléchargements');

  const HomeRow(this.label);
  final String label;
}

/// `resume,onNow,-reminders`: the rows in order, `-` before a hidden one.
const homeRowsKey = 'tv.home.rows';

/// Every row, in the chosen order, with whether it is shown.
List<(HomeRow, bool)> homeRows(CatalogStore store) {
  final saved = (store.setting(homeRowsKey) ?? '').split(',');
  final out = <(HomeRow, bool)>[];
  for (final s in saved) {
    final hidden = s.startsWith('-');
    final row = HomeRow.values.asNameMap()[hidden ? s.substring(1) : s];
    if (row != null && !out.any((r) => r.$1 == row)) out.add((row, !hidden));
  }
  // New rows (or none saved): at the end, shown.
  for (final row in HomeRow.values) {
    if (!out.any((r) => r.$1 == row)) out.add((row, true));
  }
  return out;
}

void saveHomeRows(CatalogStore store, List<(HomeRow, bool)> rows) =>
    store.setSetting(
      homeRowsKey,
      [for (final (row, shown) in rows) '${shown ? '' : '-'}${row.name}']
          .join(','),
    );

/// What everyone watches this week, by kind; empty offline or without a key.
final trendingWorksProvider = FutureProvider<List<(TmdbKind, TmdbCandidate)>>((
  ref,
) async {
  final key = await ref.read(tmdbControllerProvider.notifier).key();
  if (key == null) return const [];
  final client = TmdbClient(
    key,
    language: ref.read(preferredLanguagesProvider).first,
    retries: 1,
  );
  try {
    return [
      for (final kind in TmdbKind.values)
        for (final w in await client.trending(kind)) (kind, w),
    ];
  } on Object {
    return const [];
  } finally {
    client.close();
  }
});

/// [trendingWorksProvider] reduced to the playlist, less what is kept or
/// seen: again when these change, without asking TMDB again.
final trendingProvider = FutureProvider<List<CatalogItem>>((ref) async {
  ref.watch(userDataRevisionProvider);
  ref.watch(catalogRevisionProvider);
  final source = ref.watch(activeSourceProvider);
  if (source == null) return const [];
  final works = await ref.watch(trendingWorksProvider.future);
  final store = ref.read(catalogStoreProvider);
  return [
    for (final (kind, w) in works)
      if (!store.keptOrSeen(kind, w.id))
        ?store.itemForTmdb(source.id, kind, w.id),
  ];
});

/// « Accueil »: the header and the rows, over the image of the work
/// focused.
class HomeTab extends ConsumerStatefulWidget {
  const HomeTab({super.key, required this.onSearch});

  /// Opens « Recherche »; true to dictate at once.
  final ValueChanged<bool> onSearch;

  @override
  ConsumerState<HomeTab> createState() => _HomeTabState();
}

class _HomeTabState extends ConsumerState<HomeTab> {
  /// The film or series focused last; a channel leaves it in place.
  CatalogItem? _focused;

  /// Keeps the rows, their focus and their open menu when the image and the
  /// card of the work focused come around them.
  final _rows = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final mobile = ref.watch(formFactorProvider).isMobile;
    final focused = mobile ? null : _focused;
    final backdrop = focused?.tmdb?.backdropUrl;
    final rows = ListView(
      key: _rows,
      children: [
        HomeHeader(onSearch: widget.onSearch),
        HomeRows(
          onFocus: (item) {
            if (item != null && item.id != _focused?.id) {
              setState(() => _focused = item);
            }
          },
        ),
        const SizedBox(height: 24),
      ],
    );
    // The card stays at the top; the rows scroll under it.
    final list = focused == null
        ? rows
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                height: MediaQuery.sizeOf(context).height * 0.34,
                child: _FocusedCard(item: focused),
              ),
              Expanded(child: rows),
            ],
          );
    if (backdrop == null) return list;
    return Stack(
      fit: StackFit.expand,
      children: [
        Image.network(
          backdrop,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => const SizedBox.shrink(),
        ),
        // The image stays a hint: the text keeps its contrast.
        ColoredBox(color: BtfColors.night.withValues(alpha: 0.88)),
        list,
      ],
    );
  }
}

/// The work focused in the rows, in large: title, year, rating, versions,
/// summary.
class _FocusedCard extends StatelessWidget {
  const _FocusedCard({required this.item});

  final CatalogItem item;

  @override
  Widget build(BuildContext context) {
    final tmdb = item.tmdb;
    final facts = [
      if ((tmdb?.year ?? item.year) case final year?) '$year',
      if ((tmdb?.rating ?? item.rating) case final r? when r > 0)
        r.toStringAsFixed(1).replaceAll('.', ','),
      if (item.audio.isNotEmpty) item.audio.map(languageLabel).join(', '),
      if (item.quality.isNotEmpty) item.quality.join(' · '),
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 8),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.end,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            tmdb?.title ?? item.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          if (facts.isNotEmpty)
            Text(
              facts.join(' · '),
              style: const TextStyle(color: BtfColors.blush),
            ),
          if (tmdb?.overview case final overview? when overview.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 720),
                child: Text(
                  overview,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// « Demandé depuis le téléphone », the time, the synchronisation, the
/// subscription, and the shortcuts.
class HomeHeader extends ConsumerWidget {
  const HomeHeader({super.key, required this.onSearch});

  /// Opens « Recherche »; true to dictate at once.
  final ValueChanged<bool> onSearch;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(userDataRevisionProvider);
    final store = ref.watch(catalogStoreProvider);
    final source = ref.watch(activeSourceProvider);
    final now = watchGuideTime(ref, context);
    final tv = ref.watch(formFactorProvider).isTv;
    final request = store.playRequest();
    final fresh =
        request != null &&
        now.difference(request.at) <= const Duration(hours: 12);
    final account = source == null ? null : storedAccount(store, source.id);
    final ending = account != null && accountEndsSoon(account, now)
        ? accountLine(account, now)
        : null;
    final recent = source == null
        ? const <CatalogItem>[]
        : store.recentChannels(source.id);
    void drop() {
      store.setPlayRequest(null);
      ref.read(userDataRevisionProvider.notifier).bump();
    }

    Widget shortcut(IconData icon, String label, VoidCallback onTap) =>
        FocusTile(
          onTap: onTap,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 20),
              const SizedBox(width: 8),
              Flexible(child: Text(label)),
            ],
          ),
        );

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (fresh)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Wrap(
                    spacing: 12,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      const Icon(Icons.smartphone, color: BtfColors.rose),
                      Text('Demandé depuis le téléphone : ${request.title}'),
                      FilledButton(
                        autofocus: true,
                        onPressed: () {
                          drop();
                          Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => WatchLinkScreen(
                                WatchLink(
                                  request.kind,
                                  request.tmdbId,
                                  season: request.season,
                                  episode: request.episode,
                                ),
                              ),
                            ),
                          );
                        },
                        child: const Text('Lire'),
                      ),
                      TextButton(onPressed: drop, child: const Text('Ignorer')),
                    ],
                  ),
                ),
              ),
            ),
          Row(
            children: [
              Expanded(
                // On two lines on a phone, never cut off.
                child: Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      if (recent.isNotEmpty)
                        shortcut(
                          Icons.live_tv,
                          'Dernière chaîne',
                          () => Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => PlayerScreen(
                                playlist: LivePlaylist.of(recent),
                                index: 0,
                              ),
                            ),
                          ),
                        ),
                      shortcut(Icons.search, 'Chercher', () => onSearch(false)),
                      if (tv)
                        shortcut(
                          Icons.mic_none,
                          'Dicter',
                          () => onSearch(true),
                        ),
                    ],
                  ),
                ),
              ),
              const SyncIndicator(),
              const SizedBox(width: 12),
              Text(
                '${now.hour.toString().padLeft(2, '0')}:'
                '${now.minute.toString().padLeft(2, '0')}',
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ],
          ),
          if (ending != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                ending,
                style: const TextStyle(color: BtfColors.blush, fontSize: 12),
              ),
            ),
        ],
      ),
    );
  }
}

/// Followed by the source and the group key of a work: the date of its last
/// position when it was taken out of « Continuer ». Without it, the next
/// episode of a series would still be offered. Played again, it is back.
const _leftPrefix = 'tv.home.left.';

String _leftKey(PlaybackProgress p) =>
    '$_leftPrefix${p.sourceId}.${p.groupKey}';

bool _left(CatalogStore store, PlaybackProgress p) =>
    p.updatedAt.millisecondsSinceEpoch <=
    (int.tryParse(store.setting(_leftKey(p)) ?? '') ?? -1);

/// The setting that keeps the episode of a series taken out of « Épisodes
/// suivants »: the series is back with the following one.
String _nextLeftKey(CatalogSource source, FollowedWork w) =>
    'tv.home.nextleft.${source.id}.${w.entry.tmdbId}';

/// The last work played that has a sequel: where it was left, or the next
/// episode out when the last one is finished (then without progress).
(CatalogItem, String?, PlaybackProgress?)? _resumed(
  CatalogStore store,
  int sourceId,
  CatalogItem? Function(PlaybackProgress) workOf,
  List<FollowedWork> followed,
  DateTime now,
) {
  for (final p in store.lastPlayed(sourceId)) {
    if (_left(store, p)) continue;
    final item = workOf(p);
    if (item == null) continue;
    if (p.resumable) return (item, p.label, p);
    if (p.kind != ContentKind.episode || item.tmdb == null) continue;
    final next = followed
        .where(
          (w) => w.entry.kind == TmdbKind.tv && w.entry.tmdbId == item.tmdb!.id,
        )
        .firstOrNull
        ?.next;
    if (next != null && next.airedBy(now)) {
      return (item, [next.code, ?next.name].join(' · '), null);
    }
  }
  return null;
}

/// The rows chosen in the Réglages, those with something to show.
class HomeRows extends ConsumerWidget {
  const HomeRows({super.key, required this.onFocus});

  /// The film or series focused (null for a channel), for the card above
  /// the rows and the background.
  final ValueChanged<CatalogItem?> onFocus;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(userDataRevisionProvider);
    ref.watch(catalogRevisionProvider);
    final source = ref.watch(activeSourceProvider);
    if (source == null) return const SizedBox.shrink();
    final store = ref.watch(catalogStoreProvider);
    final mobile = ref.watch(formFactorProvider).isMobile;
    final tv = ref.watch(formFactorProvider).isTv;
    final now = watchGuideTime(ref, context);
    final width = mobile ? 110.0 : 150.0;

    CatalogItem? workOf(PlaybackProgress p) => _workOf(store, source, p);
    void open(CatalogItem item) => Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => WorkScreen(item: item)));
    // Keyed by what they show: when a row changes (a channel played moves
    // first), the focus stays on its card.
    Widget work(
      CatalogItem item, {
      String? line,
      double? progress,
      VoidCallback? onLongPress,
    }) => CardTile(
      key: ValueKey(item.id),
      width: width,
      image: Poster(url: item.poster, title: item.title),
      title: item.tmdb?.title ?? item.title,
      line: line,
      progress: progress,
      onFocused: () => onFocus(item),
      onTap: () => open(item),
      onLongPress: onLongPress,
    );
    void startedActions(CatalogItem item) =>
        _startedActions(context, ref, source, item);

    final started = [
      for (final p in store.continueWatching(source.id))
        if (!_left(store, p))
          if (workOf(p) case final item?) (p, item),
    ];
    final shownRows = [
      for (final (row, shown) in homeRows(store))
        if (shown) row,
    ];
    // A series left in the middle of an episode: once, in « Continuer ».
    final continued = {
      if (shownRows.contains(HomeRow.continueWatching))
        for (final (p, item) in started)
          if (p.kind == ContentKind.episode) ?item.tmdb?.id,
    };
    final resume = shownRows.contains(HomeRow.resume)
        ? _resumed(store, source.id, workOf, ref.watch(followedProvider), now)
        : null;
    final favorites = store.favoriteChannels(source.id);
    final favoriteIds = {for (final f in favorites) f.id};
    final channels = <CatalogItem>[
      ...favorites,
      for (final c in store.recentChannels(source.id))
        if (!favoriteIds.contains(c.id)) c,
    ];
    final epg = ref.read(epgServiceProvider);
    Widget channel(List<CatalogItem> list, int i) =>
        _channelCard(context, ref, list, i, width: width, now: now);

    final rows = <Widget>[];
    var first = true;
    void add(HomeRow row, List<Widget> cards) {
      if (cards.isEmpty) return;
      rows.add(CardRow(key: ValueKey(row), title: row.label, cards: cards));
    }

    for (final row in shownRows) {
      switch (row) {
        case HomeRow.favorites:
          add(row, [
            for (var i = 0; i < favorites.length; i++) channel(favorites, i),
          ]);
        case HomeRow.resume:
          if (resume case (final item, final label, final p)) {
            rows.add(
              _ResumeCard(
                item: item,
                label: label,
                progress: p,
                autofocus: first && !mobile,
                onFocused: () => onFocus(item),
                onTap: () => open(item),
                onLongPress: () => startedActions(item),
              ),
            );
            first = false;
          }
        case HomeRow.continueWatching:
          add(row, [
            for (final (p, item) in started)
              if (item.id != resume?.$1.id)
                work(
                  item,
                  line: p.label,
                  progress: p.fraction,
                  onLongPress: () => startedActions(item),
                ),
          ]);
        case HomeRow.nextEpisodes:
          add(row, [
            for (final w in ref.watch(followedProvider))
              if ((w.item, w.next) case (final item?, final next?)
                  when w.watching &&
                      !continued.contains(w.entry.tmdbId) &&
                      next.airedBy(now) &&
                      store.setting(_nextLeftKey(source, w)) != next.code)
                work(
                  item,
                  line: next.code,
                  onLongPress: () =>
                      _nextActions(context, ref, source, w, item, next),
                ),
          ]);
        case HomeRow.onNow:
          final live = [
            for (final c in channels)
              if (epg.nowNext(c, now).current != null) c,
          ];
          add(row, [for (var i = 0; i < live.length; i++) channel(live, i)]);
        case HomeRow.recentChannels:
          final recent = store.recentChannels(source.id);
          add(row, [
            for (var i = 0; i < recent.length; i++) channel(recent, i),
          ]);
        case HomeRow.reminders:
          final coming = [
            for (final r in ref.watch(remindersProvider))
              if (r.start.isAfter(now)) r,
          ]..sort((a, b) => a.start.compareTo(b.start));
          add(row, [
            for (final r in coming)
              _reminderCard(context, store, r, width: width, now: now),
          ]);
        case HomeRow.newInPlaylist:
          final ids = [
            for (final kind in [ContentKind.movie, ContentKind.series])
              ...?ref
                  .watch(newWorkIdsProvider((source.id, kind)))
                  .value
                  ?.take(10),
          ];
          add(row, [for (final item in store.itemsByIds(ids)) work(item)]);
        case HomeRow.trending:
          add(row, [
            for (final item in ref.watch(trendingProvider).value ?? const [])
              work(item),
          ]);
        case HomeRow.downloads:
          if (tv) continue;
          final done = [
            for (final d in ref.watch(downloadsProvider).values)
              if (d.status == DownloadStatus.done) d.entry,
          ];
          add(row, [
            for (final e in done) _downloadCard(context, ref, e, width: width),
          ]);
      }
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: rows,
    );
  }

  CatalogItem? _workOf(
    CatalogStore store,
    CatalogSource source,
    PlaybackProgress p,
  ) => store
      .versions(
        source.id,
        p.kind == ContentKind.episode ? ContentKind.series : ContentKind.movie,
        p.groupKey,
      )
      .firstOrNull;

  void _nextActions(
    BuildContext context,
    WidgetRef ref,
    CatalogSource source,
    FollowedWork w,
    CatalogItem item,
    ShowEpisode next,
  ) => showActions(context, item.tmdb?.title ?? item.title, [
    EditAction(Icons.playlist_remove, 'Retirer de « Épisodes suivants »', () {
      ref
          .read(catalogStoreProvider)
          .setSetting(_nextLeftKey(source, w), next.code);
      ref.read(userDataRevisionProvider.notifier).bump();
    }),
  ]);

  void _startedActions(
    BuildContext context,
    WidgetRef ref,
    CatalogSource source,
    CatalogItem item,
  ) {
    final store = ref.read(catalogStoreProvider);
    showActions(context, item.tmdb?.title ?? item.title, [
      EditAction(Icons.playlist_remove, 'Retirer de « Continuer »', () {
        // Its versions may have been started under several names.
        for (final p in store.lastPlayed(source.id)) {
          if (_workOf(store, source, p)?.id != item.id) continue;
          store.setSetting(
            _leftKey(p),
            '${p.updatedAt.millisecondsSinceEpoch}',
          );
          // Out of « En cours » too; what was seen to the end stays.
          for (final saved
              in store.progressOfWork(p.sourceId, p.groupKey).values) {
            if (saved.finished) continue;
            store.clearProgress(saved.sourceId, saved.kind, saved.externalId);
          }
        }
        ref.read(userDataRevisionProvider.notifier).bump();
      }),
    ]);
  }

  Widget _channelCard(
    BuildContext context,
    WidgetRef ref,
    List<CatalogItem> list,
    int i, {
    required double width,
    required DateTime now,
  }) {
    final epg = ref.read(epgServiceProvider);
    final c = list[i];
    final current = epg.nowNext(c, now).current;
    return CardTile(
      key: ValueKey(c.id),
      width: width * 1.4,
      image: ColoredBox(
        color: BtfColors.dusk,
        child: Center(
          child: ChannelLogo(url: c.logo, size: width * 0.6),
        ),
      ),
      imageRatio: 1,
      title: c.title,
      line: current?.title,
      progress: current == null
          ? null
          : now.difference(current.start).inSeconds /
                current.stop.difference(current.start).inSeconds,
      onFocused: () => onFocus(null),
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) =>
              PlayerScreen(playlist: LivePlaylist.of(list), index: i),
        ),
      ),
    );
  }

  Widget _reminderCard(
    BuildContext context,
    CatalogStore store,
    Reminder r, {
    required double width,
    required DateTime now,
  }) => CardTile(
    width: width * 1.4,
    image: const ColoredBox(
      color: BtfColors.dusk,
      child: Center(child: Icon(Icons.alarm, size: 40)),
    ),
    imageRatio: 1,
    title: r.title,
    line: '${r.channel} · ${_when(r.start, now)}',
    onFocused: () => onFocus(null),
    onTap: () {
      final item = store.item(r.itemId);
      if (item == null) return;
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) =>
              PlayerScreen(playlist: LivePlaylist.of([item]), index: 0),
        ),
      );
    },
  );

  Widget _downloadCard(
    BuildContext context,
    WidgetRef ref,
    VodEntry e, {
    required double width,
  }) => CardTile(
    width: width * 1.4,
    image: ColoredBox(
      color: BtfColors.dusk,
      child: Center(
        child: Icon(
          e.kind == ContentKind.movie
              ? Icons.movie_outlined
              : Icons.video_library_outlined,
          size: 40,
        ),
      ),
    ),
    imageRatio: 1,
    title: e.title,
    line: e.subtitle,
    onFocused: () => onFocus(null),
    onTap: () => Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => VodPlayerScreen(queue: [e], index: 0),
      ),
    ),
    onLongPress: () => showActions(context, e.title, [
      EditAction(
        Icons.delete_outline,
        'Supprimer le téléchargement',
        () => removeDownload(context, ref, e),
      ),
    ]),
  );
}

/// « à 21:00 », « demain à 21:00 », « le 12/12 à 21:00 ».
String _when(DateTime at, DateTime now) {
  final time = formatClock(at);
  final days = DateTime(
    at.year,
    at.month,
    at.day,
  ).difference(DateTime(now.year, now.month, now.day)).inDays;
  return switch (days) {
    0 => 'à $time',
    1 => 'demain à $time',
    _ => 'le ${at.day}/${at.month} à $time',
  };
}

/// A titled row of cards, scrolled sideways.
class CardRow extends StatelessWidget {
  const CardRow({super.key, required this.title, required this.cards});

  final String title;
  final List<Widget> cards;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      SectionTitle(title, padding: const EdgeInsets.fromLTRB(16, 16, 16, 6)),
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: cards,
        ),
      ),
    ],
  );
}

/// A poster (or a logo) with two lines under it.
class CardTile extends StatelessWidget {
  const CardTile({
    super.key,
    required this.width,
    required this.image,
    required this.title,
    required this.onTap,
    this.onLongPress,
    this.onFocused,
    this.line,
    this.progress,
    this.imageRatio = 1.5,
  });

  final double width;
  final Widget image;

  /// Height over width of the image.
  final double imageRatio;
  final String title;
  final String? line;
  final double? progress;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final VoidCallback? onFocused;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: width,
    child: FocusTile(
      padding: const EdgeInsets.all(4),
      onTap: onTap,
      onLongPress: onLongPress,
      onFocused: onFocused,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: SizedBox(
              width: width,
              height: (width - 8) * imageRatio,
              child: image,
            ),
          ),
          if (progress case final p?)
            LinearProgressIndicator(
              value: p.clamp(0, 1),
              minHeight: 3,
              color: BtfColors.rose,
            ),
          const SizedBox(height: 4),
          Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
          Text(
            line ?? '',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: BtfColors.blush, fontSize: 12),
          ),
        ],
      ),
    ),
  );
}

/// The film or episode left in the middle, in large: one press to go on.
class _ResumeCard extends StatelessWidget {
  const _ResumeCard({
    required this.item,
    required this.label,
    required this.progress,
    required this.onTap,
    required this.onLongPress,
    required this.onFocused,
    this.autofocus = false,
  });

  final CatalogItem item;
  final String? label;

  /// Null for the next episode, not started.
  final PlaybackProgress? progress;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final VoidCallback onFocused;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    final progress = this.progress;
    final left = progress == null
        ? null
        : (progress.duration - progress.position).inMinutes;
    final backdrop = item.tmdb?.backdropUrl;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
      child: FocusTile(
        autofocus: autofocus,
        onTap: onTap,
        onLongPress: onLongPress,
        onFocused: onFocused,
        padding: const EdgeInsets.all(8),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: SizedBox(
                // On a phone, most of the width goes to the title.
                width: min(240, MediaQuery.sizeOf(context).width * 0.36),
                child: AspectRatio(
                  aspectRatio: 16 / 9,
                  child: backdrop == null
                      ? Poster(url: item.poster, title: item.title)
                      : Image.network(
                          backdrop,
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) =>
                              Poster(url: item.poster, title: item.title),
                        ),
                ),
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Reprendre',
                    style: TextStyle(color: BtfColors.rose, fontSize: 12),
                  ),
                  Text(
                    item.tmdb?.title ?? item.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  if (label case final label?)
                    Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: BtfColors.blush),
                    ),
                  const SizedBox(height: 8),
                  if (progress != null) ...[
                    LinearProgressIndicator(
                      value: progress.fraction,
                      color: BtfColors.rose,
                    ),
                    const SizedBox(height: 4),
                  ],
                  Text(
                    left == null
                        ? 'Épisode suivant'
                        : left <= 1
                        ? 'Presque fini'
                        : 'Encore $left min',
                    style: const TextStyle(
                      color: BtfColors.blush,
                      fontSize: 12,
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

/// Réglages: which rows « Accueil » shows, and in which order. Up and down
/// buttons rather than dragging, for the remote.
class HomeRowsTile extends ConsumerWidget {
  const HomeRowsTile({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final store = ref.watch(catalogStoreProvider);
    final shown = homeRows(store).where((r) => r.$2).length;
    return ListTile(
      leading: const Icon(Icons.view_agenda_outlined),
      title: const Text('Rangées de l’accueil'),
      subtitle: Text('$shown sur ${HomeRow.values.length} affichées'),
      trailing: const Icon(Icons.chevron_right),
      onTap: () async {
        await showDialog<void>(
          context: context,
          builder: (_) => const _HomeRowsDialog(),
        );
        ref.read(userDataRevisionProvider.notifier).bump();
      },
    );
  }
}

class _HomeRowsDialog extends ConsumerStatefulWidget {
  const _HomeRowsDialog();

  @override
  ConsumerState<_HomeRowsDialog> createState() => _HomeRowsDialogState();
}

class _HomeRowsDialogState extends ConsumerState<_HomeRowsDialog> {
  late final _rows = homeRows(ref.read(catalogStoreProvider));

  void _change(void Function() change) {
    setState(change);
    saveHomeRows(ref.read(catalogStoreProvider), _rows);
  }

  void _move(int i, int delta) => _change(() {
    final row = _rows.removeAt(i);
    _rows.insert(i + delta, row);
  });

  @override
  Widget build(BuildContext context) => AlertDialog(
    // Narrow margins: on a phone, the names need the width.
    insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
    title: const Text('Rangées de l’accueil'),
    content: SizedBox(
      width: 420,
      child: ListView(
        shrinkWrap: true,
        children: [
          for (final (i, (row, shown)) in _rows.indexed)
            Row(
              children: [
                Checkbox(
                  autofocus: i == 0,
                  value: shown,
                  onChanged: (v) => _change(() => _rows[i] = (row, v ?? true)),
                ),
                Expanded(child: Text(row.label)),
                IconButton(
                  tooltip: 'Monter ${row.label}',
                  icon: const Icon(Icons.arrow_upward),
                  onPressed: i == 0 ? null : () => _move(i, -1),
                ),
                IconButton(
                  tooltip: 'Descendre ${row.label}',
                  icon: const Icon(Icons.arrow_downward),
                  onPressed: i == _rows.length - 1 ? null : () => _move(i, 1),
                ),
              ],
            ),
        ],
      ),
    ),
    actions: [
      FilledButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Fermer'),
      ),
    ],
  );
}
