import 'dart:convert';
import 'dart:async';

import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_ui/btf_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../data/providers.dart';
import 'edit_actions.dart';
import 'focus_tile.dart';
import 'watch_journal_screen.dart';
import 'work_screen.dart';
import 'works_screen.dart' show Poster, PosterGrid;

/// The works of the list for the source shown.
final followedProvider = Provider<List<FollowedWork>>((ref) {
  ref.watch(catalogRevisionProvider);
  ref.watch(userDataRevisionProvider);
  final source = ref.watch(activeSourceProvider);
  if (source == null) return const [];
  return ref.watch(catalogStoreProvider).followedWorks(source.id);
});

/// A series' episodes are read again from TMDB after this long.
const _showRefresh = Duration(hours: 12);

/// Reads from TMDB the seasons of the series of the list (next episode,
/// finished or not), those not read lately. Returns whether one changed.
Future<bool> refreshFollowedShows(WidgetRef ref) async {
  final store = ref.read(catalogStoreProvider);
  final stale = [
    for (final e in store.library(kind: TmdbKind.tv))
      if (e.status != LibraryStatus.stopped)
        if (store.cachedShow(e.tmdbId) case final c
            when c == null ||
                DateTime.now().difference(c.fetchedAt) > _showRefresh)
          e.tmdbId,
  ];
  if (stale.isEmpty) return false;
  final key = await ref.read(tmdbControllerProvider.notifier).key();
  if (key == null) return false;
  final language = ref.read(preferredLanguagesProvider).first;
  final client = TmdbClient(key, language: language, retries: 1);
  var changed = false;
  try {
    for (final id in stale) {
      final show = await client.show(id);
      if (show == null) continue;
      store.cacheShow(show, language: language);
      changed = true;
    }
  } on Object {
    // Offline or TMDB down: the kept seasons do.
  } finally {
    client.close();
  }
  return changed;
}

/// The episodes of a series: those kept, read again when old; null when
/// TMDB cannot be reached and nothing is kept.
Future<TmdbShow?> readShow(WidgetRef ref, int id) async {
  final store = ref.read(catalogStoreProvider);
  final language = ref.read(preferredLanguagesProvider).first;
  final kept = store.cachedShow(id);
  if (kept != null &&
      DateTime.now().difference(kept.fetchedAt) < _showRefresh) {
    return kept.show;
  }
  final key = await ref.read(tmdbControllerProvider.notifier).key();
  if (key == null) return kept?.show;
  final client = TmdbClient(key, language: language, retries: 1);
  try {
    final show = await client.show(id);
    if (show == null) return kept?.show;
    store.cacheShow(show, language: language);
    return show;
  } on Object {
    return kept?.show;
  } finally {
    client.close();
  }
}

/// How « Suivie » is narrowed: each pair of chips is one choice (or none).
class FollowedFilter {
  const FollowedFilter({
    this.query = '',
    this.kind,
    this.available,
    this.newOnly = false,
    this.started,
    this.sort = FollowedSort.usual,
  });

  factory FollowedFilter.fromJson(Map<String, Object?> j) => FollowedFilter(
    kind: switch (j['kind']) {
      'movie' => TmdbKind.movie,
      'tv' => TmdbKind.tv,
      _ => null,
    },
    available: j['available'] as bool?,
    newOnly: j['new'] == true,
    started: j['started'] as bool?,
    sort: FollowedSort.values.asNameMap()[j['sort']] ?? FollowedSort.usual,
  );

  final String query;
  final TmdbKind? kind;

  /// In the playlist (true), not yet (false), or both (null).
  final bool? available;
  final bool newOnly;

  /// Series begun (true), not begun (false), or both (null).
  final bool? started;
  final FollowedSort sort;

  /// What is kept between two visits (not the words searched).
  Map<String, Object?> toJson() => {
    'kind': kind?.name,
    'available': available,
    'new': newOnly,
    'started': started,
    'sort': sort.name,
  };

  FollowedFilter copyWith({
    String? query,
    TmdbKind? Function()? kind,
    bool? Function()? available,
    bool? newOnly,
    bool? Function()? started,
    FollowedSort? sort,
  }) => FollowedFilter(
    query: query ?? this.query,
    kind: kind == null ? this.kind : kind(),
    available: available == null ? this.available : available(),
    newOnly: newOnly ?? this.newOnly,
    started: started == null ? this.started : started(),
    sort: sort ?? this.sort,
  );
}

enum FollowedSort {
  usual('Nouveautés d’abord'),
  title('Titre'),
  year('Année'),
  airing('Prochaine diffusion');

  const FollowedSort(this.label);
  final String label;
}

/// [works] as [filter] asks; [watched] by TMDB id: episodes seen of a
/// series.
List<FollowedWork> filterFollowed(
  List<FollowedWork> works,
  FollowedFilter filter, {
  Map<int, int> watched = const {},
}) {
  final q = foldDiacritics(filter.query.trim().toLowerCase());
  bool matches(FollowedWork w) => [
    w.entry.title,
    ?w.entry.originalTitle,
    ?w.item?.title,
  ].any((t) => foldDiacritics(t.toLowerCase()).contains(q));
  bool started(FollowedWork w) => (watched[w.entry.tmdbId] ?? 0) > 0;
  final out = [
    for (final w in works)
      if ((q.isEmpty || matches(w)) &&
          (filter.kind == null || w.entry.kind == filter.kind) &&
          (filter.available == null || w.available == filter.available) &&
          (!filter.newOnly || w.isNew || w.newEpisode) &&
          (filter.started == null ||
              (w.entry.kind == TmdbKind.tv && started(w) == filter.started)))
        w,
  ];
  String title(FollowedWork w) => foldDiacritics(w.entry.title.toLowerCase());
  switch (filter.sort) {
    case FollowedSort.usual:
      break;
    case FollowedSort.title:
      out.sort((a, b) => title(a).compareTo(title(b)));
    case FollowedSort.year:
      out.sort((a, b) => (b.entry.year ?? 0).compareTo(a.entry.year ?? 0));
    case FollowedSort.airing:
      // The next to come first; nothing announced at the end.
      final far = DateTime(9999);
      out.sort(
        (a, b) => (a.next?.airDate ?? far).compareTo(b.next?.airDate ?? far),
      );
  }
  return out;
}

/// « Suivie »: what the user wants to watch, from the tracker app or added
/// here. What the playlist has opens at once; the rest waits, greyed.
class FollowedScreen extends ConsumerStatefulWidget {
  const FollowedScreen({super.key});

  @override
  ConsumerState<FollowedScreen> createState() => _FollowedScreenState();
}

class _FollowedScreenState extends ConsumerState<FollowedScreen> {
  static const _filterKey = 'tv.followed.filter';
  final _query = TextEditingController();
  final _field = FocusNode();
  late FollowedFilter _filter = _restore();

  FollowedFilter _restore() {
    final raw = ref.read(catalogStoreProvider).setting(_filterKey);
    if (raw == null) return const FollowedFilter();
    try {
      return FollowedFilter.fromJson(jsonDecode(raw) as Map<String, Object?>);
    } on Object {
      return const FollowedFilter();
    }
  }

  void _set(FollowedFilter filter) {
    setState(() => _filter = filter);
    ref
        .read(catalogStoreProvider)
        .setSetting(_filterKey, jsonEncode(filter.toJson()));
  }

  @override
  void dispose() {
    _query.dispose();
    _field.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    unawaited(
      refreshFollowedShows(ref).then((changed) {
        if (changed && mounted) {
          ref.read(userDataRevisionProvider.notifier).bump();
        }
      }),
    );
  }

  /// The search field and the sort menu.
  Widget _searchBar(FollowedFilter f) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
      child: Row(
        children: [
          Expanded(
            // Down leaves the field for the chips and the posters.
            child: CallbackShortcuts(
              bindings: {
                const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
                    _field.focusInDirection(TraversalDirection.down),
              },
              child: TextField(
                controller: _query,
                focusNode: _field,
                onChanged: (v) =>
                    setState(() => _filter = _filter.copyWith(query: v)),
                decoration: InputDecoration(
                  isDense: true,
                  prefixIcon: const Icon(Icons.search),
                  hintText: 'Chercher dans ma liste',
                  suffixIcon: ClearFieldButton(
                    _query,
                    onCleared: () =>
                        setState(() => _filter = _filter.copyWith(query: '')),
                  ),
                ),
              ),
            ),
          ),
          PopupMenuButton<FollowedSort>(
            tooltip: 'Trier',
            icon: const Icon(Icons.sort),
            initialValue: f.sort,
            onSelected: (s) => _set(f.copyWith(sort: s)),
            itemBuilder: (_) => [
              for (final s in FollowedSort.values)
                CheckedPopupMenuItem(
                  value: s,
                  checked: s == f.sort,
                  child: Text(s.label),
                ),
            ],
          ),
        ],
      ),
    );
  }

  /// Films, séries, in the playlist or not, new, started.
  Widget _filterChips(FollowedFilter f) {
    Widget chip(String label, bool on, VoidCallback onTap) => Padding(
      padding: const EdgeInsets.only(right: 6),
      child: FilterChip(
        label: Text(label),
        selected: on,
        onSelected: (_) => onTap(),
      ),
    );
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(
        children: [
          for (final (kind, label) in const [
            (TmdbKind.movie, 'Films'),
            (TmdbKind.tv, 'Séries'),
          ])
            chip(
              label,
              f.kind == kind,
              () => _set(f.copyWith(kind: () => f.kind == kind ? null : kind)),
            ),
          for (final (on, label) in const [
            (true, 'Dans ma playlist'),
            (false, 'Pas encore'),
          ])
            chip(
              label,
              f.available == on,
              () => _set(
                f.copyWith(available: () => f.available == on ? null : on),
              ),
            ),
          chip(
            'Nouveautés',
            f.newOnly,
            () => _set(f.copyWith(newOnly: !f.newOnly)),
          ),
          for (final (on, label) in const [
            (true, 'En cours'),
            (false, 'Pas commencées'),
          ])
            chip(
              label,
              f.started == on,
              () =>
                  _set(f.copyWith(started: () => f.started == on ? null : on)),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final all = ref.watch(followedProvider);
    ref.watch(userDataRevisionProvider);
    final store = ref.watch(catalogStoreProvider);
    final watched = <int, int>{
      for (final w in all)
        if (w.entry.kind == TmdbKind.tv)
          if (store.cachedShow(w.entry.tmdbId)?.show case final show?)
            w.entry.tmdbId: store.showProgress(show).watched,
    };
    final f = _filter;
    final works = filterFollowed(all, f, watched: watched);
    final width = PosterGrid.tileWidth(context);
    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 20, 16, 0),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Ma liste',
                    style: Theme.of(context).textTheme.titleMedium
                        ?.copyWith(color: BtfColors.rose),
                  ),
                ),
                TextButton.icon(
                  icon: const Icon(Icons.history),
                  label: const Text('Historique'),
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const WatchJournalScreen(),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        if (all.isEmpty)
          const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.all(32),
              child: Text(
                'Ta liste est vide.\n'
                'Ajoute des films et des séries avec « Ajouter à ma liste » '
                'sur leur page, ou depuis By The Fire Tracker sur ton '
                'téléphone.',
                textAlign: TextAlign.center,
              ),
            ),
          )
        else ...[
          SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [_searchBar(f), _filterChips(f)],
            ),
          ),
          if (works.isEmpty)
            const SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.all(32),
                child: Center(child: Text('Rien ne correspond à ces filtres.')),
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.all(12),
              sliver: SliverGrid.builder(
                gridDelegate: PosterGridDelegate(
                  maxCrossAxisExtent: width,
                  caption: 64,
                ),
                itemCount: works.length,
                itemBuilder: (context, i) => _FollowedTile(work: works[i]),
              ),
            ),
        ],
      ],
    );
  }
}

class _FollowedTile extends ConsumerWidget {
  const _FollowedTile({required this.work});

  final FollowedWork work;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final item = work.item;
    final entry = work.entry;
    final badge = work.isNew
        ? 'Nouveau'
        : work.newEpisode
        ? 'Nouvel épisode'
        : null;
    final next = work.next;
    final now = DateTime.now();
    final line = !work.available
        ? 'Pas encore dans ta playlist'
        : next == null
        ? null
        : next.airedBy(now)
        ? 'À suivre : ${next.code}'
        : next.airDate == null
        ? null
        : '${next.code} le ${formatDay(next.airDate!)}';
    return FocusTile(
      padding: const EdgeInsets.all(4),
      onTap: () {
        if (item != null) {
          Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => WorkScreen(item: item)),
          );
        } else {
          ScaffoldMessenger.of(context)
            ..hideCurrentSnackBar()
            ..showSnackBar(
              SnackBar(
                content: Text(
                  '« ${entry.title} » n’est pas encore dans ta playlist : '
                  'il remontera en haut, marqué « Nouveau », dès qu’il y '
                  'sera.',
                ),
              ),
            );
        }
      },
      onLongPress: () => showActions(context, entry.title, [
        EditAction(Icons.bookmark_remove_outlined, 'Retirer de ma liste', () {
          ref
              .read(catalogStoreProvider)
              .removeFromLibrary(entry.kind, entry.tmdbId);
          ref.read(userDataRevisionProvider.notifier).bump();
        }),
      ]),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Flexible(
            child: AspectRatio(
              aspectRatio: 2 / 3,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Opacity(
                      opacity: work.available ? 1 : 0.35,
                      child: Poster(
                        url: item?.poster ?? entry.posterUrl,
                        title: entry.title,
                      ),
                    ),
                    if (badge != null)
                      Align(
                        alignment: Alignment.topLeft,
                        child: Container(
                          margin: const EdgeInsets.all(4),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: BtfColors.violet,
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            badge,
                            style: const TextStyle(
                              fontSize: 11,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            item?.originalTitle ?? entry.originalTitle ?? entry.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12,
              height: 1.2,
              color: work.available ? null : BtfColors.blush,
            ),
          ),
          if (line != null)
            Text(
              line,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 11, color: BtfColors.blush),
            ),
        ],
      ),
    );
  }
}
