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
  rating('Ma note');

  const LibrarySort(this.label);
  final String label;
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

/// [entries] in the order of [sort]; [ratings] by TMDB id.
List<LibraryEntry> sortLibrary(
  List<LibraryEntry> entries,
  LibrarySort sort,
  Map<int, int> ratings,
) {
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

  /// Posters (true) or lines; kept on the device.
  static const _gridKey = 'tracker.library.grid';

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
    final available = ref.watch(availabilityProvider);
    final inPlaylist = _inPlaylist && available.isNotEmpty;
    bool shown(TmdbKind kind, int id) =>
        !inPlaylist || available.containsKey((kind, id));

    List<LibraryEntry> pick(TmdbKind kind, bool Function(LibraryEntry) keep) =>
        sortLibrary(
          [
            for (final e in library)
              if (e.kind == kind &&
                  keep(e) &&
                  libraryMatches(e, _query) &&
                  shown(kind, e.tmdbId))
                e,
          ],
          _sort,
          kind == TmdbKind.tv ? tvRatings : movieRatings,
        );

    final now = DateTime.now();
    final progress = <int, ShowProgress>{
      for (final e in library)
        if (e.kind == TmdbKind.tv)
          if (store.cachedShow(e.tmdbId)?.show case final show?)
            e.tmdbId: store.showProgress(show),
    };
    bool finished(LibraryEntry e) => progress[e.tmdbId]?.finished ?? false;
    // Following, all that is out is seen: waiting for the next episode.
    bool upToDate(LibraryEntry e) => switch (progress[e.tmdbId]) {
      final p? => p.watched > 0 && !p.nextAvailable(now),
      null => false,
    };

    final following = pick(
      TmdbKind.tv,
      (e) =>
          e.status == LibraryStatus.following && !finished(e) && !upToDate(e),
    );
    final waiting = pick(
      TmdbKind.tv,
      (e) => e.status == LibraryStatus.following && !finished(e) && upToDate(e),
    );
    final done = pick(
      TmdbKind.tv,
      (e) => e.status != LibraryStatus.watchlist && finished(e),
    );
    final toWatch = pick(
      TmdbKind.tv,
      (e) => e.status == LibraryStatus.watchlist,
    );
    final stopped = pick(
      TmdbKind.tv,
      (e) => e.status == LibraryStatus.stopped && !finished(e),
    );
    final grid = store.setting(_gridKey) != 'false';
    final moviesToWatch = pick(
      TmdbKind.movie,
      (e) => !seenIds.contains(e.tmdbId),
    );
    final q = foldDiacritics(_query.trim().toLowerCase());
    final seenShown = [
      for (final m in seen)
        if ((q.isEmpty ||
                foldDiacritics((m.title ?? '').toLowerCase()).contains(q)) &&
            shown(TmdbKind.movie, m.tmdbId))
          m,
    ];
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
                  tooltip: grid ? 'Afficher en liste' : 'Afficher en grille',
                  icon: Icon(grid ? Icons.view_list : Icons.grid_view),
                  onPressed: () => setState(
                    () => store.setSetting(_gridKey, grid ? 'false' : null),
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
                    ratings: tvRatings,
                    progress: progress,
                    grid: grid,
                    now: now,
                    sections: [
                      ('En cours', following),
                      ('À jour', waiting),
                      ('À commencer', toWatch),
                      ('Terminées', done),
                      ('Arrêtées', stopped),
                    ],
                  ),
                ),
                RefreshIndicator(
                  onRefresh: ref.read(trackerProvider).refresh,
                  child: moviesToWatch.isEmpty && seenShown.isEmpty
                      ? filteredOut('Aucun film') ??
                            EmptyState(
                              icon: Icons.movie_outlined,
                              title: 'Aucun film pour l’instant.',
                              text:
                                  'Les films à voir et ceux déjà vus se '
                                  'rangent ici.',
                              action: ('Chercher un film', search),
                            )
                      : ListView(
                          physics: const AlwaysScrollableScrollPhysics(),
                          children: [
                            if (moviesToWatch.isNotEmpty) ...[
                              _Header('À voir (${moviesToWatch.length})'),
                              for (final e in moviesToWatch)
                                _EntryTile(e, rating: movieRatings[e.tmdbId]),
                            ],
                            if (seenShown.isNotEmpty) ...[
                              _Header('Vus (${seenShown.length})'),
                              for (final m in seenShown)
                                ListTile(
                                  leading: Poster(
                                    store.posterOf(TmdbKind.movie, m.tmdbId),
                                    width: 40,
                                  ),
                                  title: Text(m.title ?? 'Film ${m.tmdbId}'),
                                  subtitle: Text(
                                    [
                                      'Vu le ${formatDay(m.at)}',
                                      if (m.times > 1) '${m.times} fois',
                                      if (movieRatings[m.tmdbId] case final r?)
                                        '★ $r/10',
                                    ].join(' · '),
                                  ),
                                  onTap: () => _open(
                                    context,
                                    TmdbKind.movie,
                                    m.tmdbId,
                                    m.title ?? '',
                                  ),
                                ),
                            ],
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

void _open(BuildContext context, TmdbKind kind, int id, String title) =>
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => WorkScreen(kind: kind, id: id, title: title),
      ),
    );

class _Sections extends StatefulWidget {
  const _Sections({
    required this.sections,
    required this.empty,
    required this.ratings,
    this.progress = const {},
    this.grid = false,
    required this.now,
  });

  final List<(String, List<LibraryEntry>)> sections;
  final Widget empty;
  final Map<int, int> ratings;
  final Map<int, ShowProgress> progress;
  final bool grid;
  final DateTime now;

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
        for (final (title, entries) in widget.sections)
          if (entries.isNotEmpty) ...[
            SliverToBoxAdapter(
              child: InkWell(
                onTap: () => setState(
                  () => _folded.contains(title)
                      ? _folded.remove(title)
                      : _folded.add(title),
                ),
                child: Row(
                  children: [
                    Expanded(child: _Header('$title (${entries.length})')),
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
              widget.grid
                  ? SliverPadding(
                      padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
                      sliver: SliverGrid.builder(
                        gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                          maxCrossAxisExtent: 120,
                          mainAxisExtent: 120 * 1.5 + 52 * scale,
                          crossAxisSpacing: 10,
                          mainAxisSpacing: 12,
                        ),
                        itemCount: entries.length,
                        itemBuilder: (context, i) => _SeriesCard(
                          entries[i],
                          progress: widget.progress[entries[i].tmdbId],
                          rating: widget.ratings[entries[i].tmdbId],
                          now: widget.now,
                        ),
                      ),
                    )
                  : SliverList.builder(
                      itemCount: entries.length,
                      itemBuilder: (context, i) => _EntryTile(
                        entries[i],
                        rating: widget.ratings[entries[i].tmdbId],
                        progress: widget.progress[entries[i].tmdbId],
                      ),
                    ),
          ],
        const SliverToBoxAdapter(child: SizedBox(height: 24)),
      ],
    );
  }
}

/// A series as a poster: how far the user is, and what comes next.
class _SeriesCard extends StatelessWidget {
  const _SeriesCard(
    this.entry, {
    this.progress,
    this.rating,
    required this.now,
  });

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
        ? (entry.year == null ? null : '${entry.year}')
        : p.finished
        ? 'Terminée${rating == null ? '' : ' · ★ $rating'}'
        : next != null && !next.airedBy(now) && p.watched > 0
        ? next.airDate == null
              ? 'Suite annoncée'
              : '${next.code} le ${formatDay(next.airDate!)}'
        : '${p.watched}/${p.aired} vus';
    return InkWell(
      borderRadius: BorderRadius.circular(6),
      onTap: () => _open(context, entry.kind, entry.tmdbId, entry.title),
      child: LayoutBuilder(
        builder: (context, box) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Stack(
              children: [
                Poster(entry.poster, width: box.maxWidth),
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
                  child: PlaylistMark(kind: entry.kind, id: entry.tmdbId),
                ),
                if (p != null && p.aired > 0 && !p.finished)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: ClipRRect(
                      borderRadius: const BorderRadius.vertical(
                        bottom: Radius.circular(6),
                      ),
                      child: LinearProgressIndicator(
                        value: (p.watched / p.aired).clamp(0, 1).toDouble(),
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
              entry.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12, height: 1.2),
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
      ),
    );
  }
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

class _EntryTile extends StatelessWidget {
  const _EntryTile(this.entry, {this.rating, this.progress});

  final LibraryEntry entry;
  final int? rating;
  final ShowProgress? progress;

  @override
  Widget build(BuildContext context) => ListTile(
    leading: Poster(entry.poster, width: 40),
    title: Text(entry.title),
    subtitle: Text(
      [
        if (entry.year != null) '${entry.year}',
        if (progress case final p? when p.aired > 0 && !p.finished)
          '${p.watched}/${p.aired} vus',
        if (rating != null) '★ $rating/10',
        if (entry.note != null) entry.note!,
      ].join(' · '),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    ),
    trailing: PlaylistMark(kind: entry.kind, id: entry.tmdbId),
    onTap: () => _open(context, entry.kind, entry.tmdbId, entry.title),
  );
}
