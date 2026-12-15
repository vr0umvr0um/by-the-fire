import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_common/btf_common.dart';
import 'package:btf_ui/btf_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'data.dart';
import 'empty_state.dart';
import 'playlist.dart';
import 'poster.dart';
import 'work_screen.dart';

/// How the library is ordered.
enum LibrarySort {
  added('Ajout récent'),
  title('Titre'),
  year('Année'),
  rating('Ma note'),
  lastSeen('Vu récemment'),
  timeLeft('Temps restant');

  const LibrarySort(this.label);
  final String label;
}

/// What the library keeps: a genre, a decade (its first year), a lowest
/// rating of mine; null for any.
class LibraryFilter {
  const LibraryFilter({this.genre, this.decade, this.minRating});

  final String? genre;
  final int? decade;
  final int? minRating;

  bool get isEmpty => genre == null && decade == null && minRating == null;

  /// [genres]: null when TMDB was never asked (left out by a genre).
  bool matches({
    required int? year,
    required int? rating,
    required List<String>? genres,
  }) =>
      (genre == null || (genres?.map(frenchGenre).contains(genre) ?? false)) &&
      (decade == null || (year != null && year ~/ 10 * 10 == decade)) &&
      (minRating == null || (rating != null && rating >= minRating!));
}

/// Whether [entry] answers [query] (title or original title, accents and
/// case ignored).
bool libraryMatches(LibraryEntry entry, String query) {
  final q = foldDiacritics(query.trim().toLowerCase());
  if (q.isEmpty) return true;
  return [
    entry.title,
    ?entry.originalTitle,
  ].any((t) => foldDiacritics(t.toLowerCase()).contains(q));
}

/// [entries] in the order of [sort]; [ratings], [lastSeen] (last time
/// watched) and [minutesLeft] by TMDB id. Those without come last.
List<LibraryEntry> sortLibrary(
  List<LibraryEntry> entries,
  LibrarySort sort,
  Map<int, int> ratings, {
  Map<int, DateTime> lastSeen = const {},
  Map<int, int> minutesLeft = const {},
}) {
  int byTitle(LibraryEntry a, LibraryEntry b) =>
      foldDiacritics(a.title.toLowerCase())
          .compareTo(foldDiacritics(b.title.toLowerCase()));
  final out = [...entries];
  switch (sort) {
    case LibrarySort.added:
      out.sort((a, b) => b.addedAt.compareTo(a.addedAt));
    case LibrarySort.title:
      out.sort(byTitle);
    case LibrarySort.year:
      out.sort((a, b) {
        final c = (b.year ?? 0).compareTo(a.year ?? 0);
        return c != 0 ? c : byTitle(a, b);
      });
    case LibrarySort.rating:
      out.sort((a, b) {
        final c = (ratings[b.tmdbId] ?? 0).compareTo(ratings[a.tmdbId] ?? 0);
        return c != 0 ? c : byTitle(a, b);
      });
    case LibrarySort.lastSeen:
      final never = DateTime(0);
      out.sort((a, b) {
        final c = (lastSeen[b.tmdbId] ?? never).compareTo(
          lastSeen[a.tmdbId] ?? never,
        );
        return c != 0 ? c : byTitle(a, b);
      });
    case LibrarySort.timeLeft:
      // The shortest first: what can be finished soon.
      const unknown = 1 << 30;
      out.sort((a, b) {
        final c = (minutesLeft[a.tmdbId] ?? unknown).compareTo(
          minutesLeft[b.tmdbId] ?? unknown,
        );
        return c != 0 ? c : byTitle(a, b);
      });
  }
  return out;
}

/// Everything kept: series (followed, to watch, given up, finished) and
/// movies (to watch, seen). Searchable and sortable.
class LibraryScreen extends ConsumerStatefulWidget {
  const LibraryScreen({super.key});

  @override
  ConsumerState<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends ConsumerState<LibraryScreen> {
  final _search = TextEditingController();
  String _query = '';
  LibrarySort _sort = LibrarySort.added;

  /// Only what a playlist of the user has.
  bool _inPlaylist = false;
  LibraryFilter _filter = const LibraryFilter();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final library = ref.watch(libraryProvider);
    final seen = ref.watch(seenMoviesProvider);
    final store = ref.watch(catalogStoreProvider);
    final seenIds = {for (final m in seen) m.tmdbId};
    final tvRatings = store.ratings(TmdbKind.tv);
    final movieRatings = store.ratings(TmdbKind.movie);
    final q = foldDiacritics(_query.trim().toLowerCase());
    final available = ref.watch(availabilityProvider);
    final inPlaylist = _inPlaylist && available.isNotEmpty;
    final filter = _filter;
    bool shown(TmdbKind kind, int id, {int? year}) =>
        (!inPlaylist || available.containsKey((kind, id))) &&
        (filter.isEmpty ||
            filter.matches(
              year: year,
              rating: (kind == TmdbKind.tv ? tvRatings : movieRatings)[id],
              genres: filter.genre == null
                  ? null
                  : store.cachedFacts(kind, id)?.genres,
            ));

    final now = DateTime.now();
    final progress = <int, ShowProgress>{
      for (final e in library)
        if (e.kind == TmdbKind.tv)
          if (store.cachedShow(e.tmdbId)?.show case final show?)
            e.tmdbId: store.showProgress(show),
    };
    final tvSeen = store.lastEpisodeWatches();
    final movieSeen = {for (final m in seen) m.tmdbId: m.at};

    List<LibraryEntry> pick(TmdbKind kind, bool Function(LibraryEntry) keep) =>
        sortLibrary(
          [
            for (final e in library)
              if (e.kind == kind &&
                  keep(e) &&
                  libraryMatches(e, _query) &&
                  shown(kind, e.tmdbId, year: e.year))
                e,
          ],
          _sort,
          kind == TmdbKind.tv ? tvRatings : movieRatings,
          lastSeen: kind == TmdbKind.tv ? tvSeen : movieSeen,
          minutesLeft: kind == TmdbKind.tv
              ? {
                  for (final MapEntry(:key, :value) in progress.entries)
                    if (value.minutesToWatch > 0) key: value.minutesToWatch,
                }
              : const {},
        );
    bool finished(LibraryEntry e) => progress[e.tmdbId]?.finished ?? false;
    // Following, all that is out is seen: waiting for the next episode.
    bool upToDate(LibraryEntry e) => switch (progress[e.tmdbId]) {
      final p? => p.watched > 0 && !p.nextAvailable(now),
      null => false,
    };

    // From the journal: known even before TMDB describes the series.
    bool started(LibraryEntry e) => tvSeen.containsKey(e.tmdbId);
    final following = pick(
      TmdbKind.tv,
      (e) =>
          e.status == LibraryStatus.following &&
          started(e) &&
          !finished(e) &&
          !upToDate(e),
    );
    final notStarted = pick(
      TmdbKind.tv,
      (e) => e.status == LibraryStatus.following && !started(e),
    );
    final waiting = pick(
      TmdbKind.tv,
      (e) => e.status == LibraryStatus.following && !finished(e) && upToDate(e),
    );
    final done = pick(TmdbKind.tv, finished);
    final toWatch = pick(
      TmdbKind.tv,
      (e) => e.status == LibraryStatus.watchlist && !finished(e),
    );
    final stopped = pick(
      TmdbKind.tv,
      (e) => e.status == LibraryStatus.stopped && !finished(e),
    );
    final moviesToWatch = pick(
      TmdbKind.movie,
      (e) => !seenIds.contains(e.tmdbId) && e.status != LibraryStatus.stopped,
    );
    final moviesStopped = pick(
      TmdbKind.movie,
      (e) => !seenIds.contains(e.tmdbId) && e.status == LibraryStatus.stopped,
    );
    final entries = {for (final e in library) (e.kind, e.tmdbId): e};
    List<Widget> favorites(TmdbKind kind) => [
      for (final f in store.trackerFavorites(kind: kind))
        if (shown(kind, f.tmdbId) &&
            (q.isEmpty || foldDiacritics(f.title.toLowerCase()).contains(q)))
          switch (entries[(kind, f.tmdbId)]) {
            final e? => _EntryCard(
              e,
              progress: progress[e.tmdbId],
              rating: store.ratings(kind)[e.tmdbId],
              now: now,
            ),
            null => _PosterCard(
              kind: kind,
              id: f.tmdbId,
              poster: store.posterOf(kind, f.tmdbId),
              title: f.title,
              line: '',
            ),
          },
    ];
    final seenShown = [
      for (final m in seen)
        if ((q.isEmpty ||
                foldDiacritics((m.title ?? '').toLowerCase()).contains(q)) &&
            shown(
              TmdbKind.movie,
              m.tmdbId,
              year: store.libraryEntry(TmdbKind.movie, m.tmdbId)?.year,
            ))
          m,
    ];
    if (_sort == LibrarySort.lastSeen) {
      seenShown.sort((a, b) => b.at.compareTo(a.at));
    }
    if (_sort == LibrarySort.title) {
      seenShown.sort(
        (a, b) =>
            foldDiacritics((a.title ?? '').toLowerCase())
                .compareTo(foldDiacritics((b.title ?? '').toLowerCase())),
      );
    } else if (_sort == LibrarySort.rating) {
      seenShown.sort(
        (a, b) => (movieRatings[b.tmdbId] ?? 0).compareTo(
          movieRatings[a.tmdbId] ?? 0,
        ),
      );
    }
    final searching = q.isNotEmpty;
    EmptyState? filteredOut(String none) => searching
        ? EmptyState(
            icon: Icons.search_off,
            title: '$none « ${_query.trim()} » ici.',
          )
        : inPlaylist
        ? EmptyState(
            icon: Icons.live_tv,
            title: '$none de ta bibliothèque dans ta playlist.',
          )
        : null;
    void search() =>
        ref.read(trackerTabProvider.notifier).show(TrackerTab.search);

    return DefaultTabController(
      length: 2,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 4, 0),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _search,
                    onChanged: (v) => setState(() => _query = v),
                    textInputAction: TextInputAction.search,
                    decoration: InputDecoration(
                      isDense: true,
                      prefixIcon: const Icon(Icons.search),
                      hintText: 'Chercher dans ma bibliothèque',
                      suffixIcon: _query.isEmpty
                          ? null
                          : IconButton(
                              tooltip: 'Effacer',
                              icon: const Icon(Icons.close),
                              onPressed: () => setState(() {
                                _search.clear();
                                _query = '';
                              }),
                            ),
                    ),
                  ),
                ),
                if (available.isNotEmpty)
                  IconButton(
                    tooltip: 'Dans ma playlist',
                    isSelected: inPlaylist,
                    icon: const Icon(Icons.live_tv_outlined),
                    selectedIcon: const Icon(
                      Icons.live_tv,
                      color: BtfColors.rose,
                    ),
                    onPressed: () => setState(() => _inPlaylist = !_inPlaylist),
                  ),
                IconButton(
                  tooltip: 'Filtrer',
                  isSelected: !_filter.isEmpty,
                  icon: const Icon(Icons.filter_list),
                  selectedIcon: const Icon(
                    Icons.filter_list,
                    color: BtfColors.rose,
                  ),
                  onPressed: () => _chooseFilter(
                    context,
                    store,
                    library,
                    seen,
                    current: () => _filter,
                    apply: (f) => setState(() => _filter = f),
                  ),
                ),
                PopupMenuButton<LibrarySort>(
                  tooltip: 'Trier',
                  icon: const Icon(Icons.sort),
                  initialValue: _sort,
                  onSelected: (s) => setState(() => _sort = s),
                  itemBuilder: (_) => [
                    for (final s in LibrarySort.values)
                      CheckedPopupMenuItem(
                        value: s,
                        checked: s == _sort,
                        child: Text(s.label),
                      ),
                  ],
                ),
              ],
            ),
          ),
          const TabBar(
            tabs: [
              Tab(text: 'Séries'),
              Tab(text: 'Films'),
            ],
          ),
          Expanded(
            child: TabBarView(
              children: [
                RefreshIndicator(
                  onRefresh: ref.read(trackerProvider).refresh,
                  child: _Sections(
                    empty:
                        filteredOut('Aucune série') ??
                        EmptyState(
                          icon: Icons.video_library_outlined,
                          title: 'Aucune série pour l’instant.',
                          text:
                              'Les séries que tu regardes, veux voir ou as '
                              'finies se rangent ici.',
                          action: ('Chercher une série', search),
                        ),
                    sections: [
                      ('Favoris', favorites(TmdbKind.tv)),
                      for (final (title, entries) in [
                        ('En cours', following),
                        ('Pas commencées', notStarted),
                        ('À jour', waiting),
                        ('À commencer', toWatch),
                        ('Terminées', done),
                        ('Arrêtées', stopped),
                      ])
                        (
                          title,
                          [
                            for (final e in entries)
                              _EntryCard(
                                e,
                                progress: progress[e.tmdbId],
                                rating: tvRatings[e.tmdbId],
                                now: now,
                              ),
                          ],
                        ),
                    ],
                  ),
                ),
                RefreshIndicator(
                  onRefresh: ref.read(trackerProvider).refresh,
                  child: _Sections(
                    empty:
                        filteredOut('Aucun film') ??
                        EmptyState(
                          icon: Icons.movie_outlined,
                          title: 'Aucun film pour l’instant.',
                          text:
                              'Les films à voir et ceux déjà vus se '
                              'rangent ici.',
                          action: ('Chercher un film', search),
                        ),
                    sections: [
                      ('Favoris', favorites(TmdbKind.movie)),
                      (
                        'À voir',
                        [
                          for (final e in moviesToWatch)
                            _EntryCard(
                              e,
                              rating: movieRatings[e.tmdbId],
                              now: now,
                            ),
                        ],
                      ),
                      (
                        'Vus',
                        [
                          for (final m in seenShown)
                            _PosterCard(
                              kind: TmdbKind.movie,
                              id: m.tmdbId,
                              poster: store.posterOf(TmdbKind.movie, m.tmdbId),
                              title: m.title ?? 'Film ${m.tmdbId}',
                              line: [
                                'Vu le ${formatDay(m.at)}',
                                if (m.times > 1) '${m.times} fois',
                                if (movieRatings[m.tmdbId] case final r?)
                                  '★ $r',
                              ].join(' · '),
                            ),
                        ],
                      ),
                      (
                        'Abandonnés',
                        [
                          for (final e in moviesStopped)
                            _EntryCard(
                              e,
                              rating: movieRatings[e.tmdbId],
                              now: now,
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Genre, decade and lowest rating, chosen in a sheet; every change is
/// [apply]ed at once.
Future<void> _chooseFilter(
  BuildContext context,
  CatalogStore store,
  List<LibraryEntry> library,
  List<SeenMovie> seen, {
  required LibraryFilter Function() current,
  required void Function(LibraryFilter) apply,
}) {
  final works = [
    for (final e in library) (e.kind, e.tmdbId, e.year),
    for (final m in seen)
      (
        TmdbKind.movie,
        m.tmdbId,
        store.libraryEntry(TmdbKind.movie, m.tmdbId)?.year,
      ),
  ];
  final genres = {
    for (final (kind, id, _) in works)
      for (final g in store.cachedFacts(kind, id)?.genres ?? const <String>[])
        frenchGenre(g),
  }.toList()..sort();
  final decades = {
    for (final (_, _, year) in works)
      if (year != null) year ~/ 10 * 10,
  }.toList()..sort((a, b) => b.compareTo(a));
  // Else the search field takes the focus back, and the keyboard with it.
  FocusManager.instance.primaryFocus?.unfocus();
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (sheet) => StatefulBuilder(
      builder: (sheet, refresh) {
        void set(LibraryFilter f) {
          apply(f);
          refresh(() {});
        }

        final f = current();
        Widget title(String text) => Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: Text(text, style: Theme.of(sheet).textTheme.titleSmall),
        );
        Widget chips<T>(
          List<T> values,
          T? chosen,
          String Function(T) label,
          LibraryFilter Function(T?) pick,
        ) => Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final v in values)
                ChoiceChip(
                  label: Text(label(v)),
                  selected: v == chosen,
                  onSelected: (on) => set(pick(on ? v : null)),
                ),
            ],
          ),
        );
        return SafeArea(
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (genres.isNotEmpty) ...[
                  title('Genre'),
                  chips(
                    genres,
                    f.genre,
                    (g) => g,
                    (g) => LibraryFilter(
                      genre: g,
                      decade: f.decade,
                      minRating: f.minRating,
                    ),
                  ),
                ],
                if (decades.isNotEmpty) ...[
                  title('Décennie'),
                  chips(
                    decades,
                    f.decade,
                    (d) => 'Années $d',
                    (d) => LibraryFilter(
                      genre: f.genre,
                      decade: d,
                      minRating: f.minRating,
                    ),
                  ),
                ],
                title('Ma note'),
                chips(
                  const [6, 7, 8, 9],
                  f.minRating,
                  (n) => '$n et plus',
                  (n) => LibraryFilter(
                    genre: f.genre,
                    decade: f.decade,
                    minRating: n,
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(8),
                  child: TextButton(
                    onPressed: f.isEmpty
                        ? null
                        : () => set(const LibraryFilter()),
                    child: const Text('Tout afficher'),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
}

void _open(BuildContext context, TmdbKind kind, int id, String title) =>
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => WorkScreen(kind: kind, id: id, title: title),
      ),
    );

class _Sections extends StatefulWidget {
  const _Sections({required this.sections, required this.empty});

  /// Titles and their posters.
  final List<(String, List<Widget>)> sections;
  final Widget empty;

  @override
  State<_Sections> createState() => _SectionsState();
}

class _SectionsState extends State<_Sections> {
  /// Sections folded by a tap on their title.
  final _folded = <String>{};

  @override
  Widget build(BuildContext context) {
    if (widget.sections.every((s) => s.$2.isEmpty)) return widget.empty;
    final scale = MediaQuery.textScalerOf(context).scale(1);
    return CustomScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [
        for (final (title, cards) in widget.sections)
          if (cards.isNotEmpty) ...[
            SliverToBoxAdapter(
              child: InkWell(
                onTap: () => setState(
                  () => _folded.contains(title)
                      ? _folded.remove(title)
                      : _folded.add(title),
                ),
                child: Row(
                  children: [
                    Expanded(child: _Header('$title (${cards.length})')),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(0, 12, 16, 0),
                      child: Icon(
                        _folded.contains(title)
                            ? Icons.expand_more
                            : Icons.expand_less,
                        color: BtfColors.blush,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (!_folded.contains(title))
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
                sliver: SliverGrid.builder(
                  gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 120,
                    mainAxisExtent: 120 * 1.5 + 52 * scale,
                    crossAxisSpacing: 10,
                    mainAxisSpacing: 12,
                  ),
                  itemCount: cards.length,
                  itemBuilder: (context, i) => cards[i],
                ),
              ),
          ],
        const SliverToBoxAdapter(child: SizedBox(height: 24)),
      ],
    );
  }
}

/// A work of the library as a poster: for a series, how far the user is
/// and what comes next.
class _EntryCard extends StatelessWidget {
  const _EntryCard(this.entry, {this.progress, this.rating, required this.now});

  final LibraryEntry entry;
  final ShowProgress? progress;
  final int? rating;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final p = progress;
    final next = p?.next;
    final fresh =
        p != null &&
        p.watched > 0 &&
        next != null &&
        next.airedBy(now) &&
        now.difference(next.airDate!) < const Duration(days: 14);
    final line = p == null
        ? [
            if (entry.year != null) '${entry.year}',
            if (rating != null) '★ $rating',
          ].join(' · ')
        : p.finished
        ? 'Terminée${rating == null ? '' : ' · ★ $rating'}'
        : next != null && !next.airedBy(now) && p.watched > 0
        ? next.airDate == null
              ? 'Suite annoncée'
              : '${next.code} le ${formatDay(next.airDate!)}'
        : '${p.watched}/${p.aired} vus';
    return _PosterCard(
      kind: entry.kind,
      id: entry.tmdbId,
      poster: entry.poster,
      title: entry.title,
      line: line,
      fresh: fresh,
      progress: p != null && p.aired > 0 && !p.finished
          ? (p.watched / p.aired).clamp(0, 1).toDouble()
          : null,
    );
  }
}

class _PosterCard extends ConsumerWidget {
  const _PosterCard({
    required this.kind,
    required this.id,
    required this.poster,
    required this.title,
    required this.line,
    this.fresh = false,
    this.progress,
  });

  final TmdbKind kind;
  final int id;
  final String? poster;
  final String title;
  final String line;

  /// « Nouvel épisode ».
  final bool fresh;

  /// Share of the aired episodes seen.
  final double? progress;

  @override
  Widget build(BuildContext context, WidgetRef ref) => InkWell(
    borderRadius: BorderRadius.circular(6),
    onTap: () => _open(context, kind, id, title),
    onLongPress: () => rateWork(context, ref, kind, id),
    onSecondaryTap: () => rateWork(context, ref, kind, id),
    child: LayoutBuilder(
      builder: (context, box) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Stack(
            children: [
              Poster(poster, width: box.maxWidth),
              if (fresh)
                Positioned(
                  top: 4,
                  left: 4,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: BtfColors.violet,
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: const Text(
                      'Nouvel épisode',
                      style: TextStyle(fontSize: 10, color: Colors.white),
                    ),
                  ),
                ),
              Positioned(
                top: 2,
                right: 2,
                child: PlaylistMark(kind: kind, id: id),
              ),
              if (progress case final value?)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: ClipRRect(
                    borderRadius: const BorderRadius.vertical(
                      bottom: Radius.circular(6),
                    ),
                    child: LinearProgressIndicator(
                      value: value,
                      minHeight: 4,
                      color: BtfColors.rose,
                      backgroundColor: Colors.black54,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 12, height: 1.2),
          ),
          if (line.isNotEmpty)
            Text(
              line,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 11, color: BtfColors.blush),
            ),
        ],
      ),
    ),
  );
}

class _Header extends StatelessWidget {
  const _Header(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
    child: Text(
      text,
      style: Theme.of(context).textTheme.titleMedium
          ?.copyWith(color: BtfColors.rose),
    ),
  );
}
