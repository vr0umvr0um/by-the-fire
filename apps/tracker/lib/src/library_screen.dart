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

    List<LibraryEntry> pick(TmdbKind kind, bool Function(LibraryEntry) keep) =>
        sortLibrary(
          [
            for (final e in library)
              if (e.kind == kind && keep(e) && libraryMatches(e, _query)) e,
          ],
          _sort,
          kind == TmdbKind.tv ? tvRatings : movieRatings,
        );

    bool finished(LibraryEntry e) {
      final show = store.cachedShow(e.tmdbId)?.show;
      return show != null && store.showProgress(show).finished;
    }

    final following = pick(
      TmdbKind.tv,
      (e) => e.status == LibraryStatus.following && !finished(e),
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
    final moviesToWatch = pick(
      TmdbKind.movie,
      (e) => !seenIds.contains(e.tmdbId),
    );
    final q = foldDiacritics(_query.trim().toLowerCase());
    final seenShown = [
      for (final m in seen)
        if (q.isEmpty ||
            foldDiacritics((m.title ?? '').toLowerCase()).contains(q))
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
                    empty: searching
                        ? EmptyState(
                            icon: Icons.search_off,
                            title: 'Aucune série « ${_query.trim()} » ici.',
                          )
                        : EmptyState(
                            icon: Icons.video_library_outlined,
                            title: 'Aucune série pour l’instant.',
                            text:
                                'Les séries que tu regardes, veux voir ou as '
                                'finies se rangent ici.',
                            action: ('Chercher une série', search),
                          ),
                    ratings: tvRatings,
                    sections: [
                      ('Je regarde', following),
                      ('À voir', toWatch),
                      ('Terminées', done),
                      ('Arrêtées', stopped),
                    ],
                  ),
                ),
                RefreshIndicator(
                  onRefresh: ref.read(trackerProvider).refresh,
                  child: moviesToWatch.isEmpty && seenShown.isEmpty
                      ? searching
                            ? EmptyState(
                                icon: Icons.search_off,
                                title: 'Aucun film « ${_query.trim()} » ici.',
                              )
                            : EmptyState(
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

class _Sections extends StatelessWidget {
  const _Sections({
    required this.sections,
    required this.empty,
    required this.ratings,
  });

  final List<(String, List<LibraryEntry>)> sections;
  final Widget empty;
  final Map<int, int> ratings;

  @override
  Widget build(BuildContext context) {
    if (sections.every((s) => s.$2.isEmpty)) return empty;
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        for (final (title, entries) in sections)
          if (entries.isNotEmpty) ...[
            _Header('$title (${entries.length})'),
            for (final e in entries) _EntryTile(e, rating: ratings[e.tmdbId]),
          ],
      ],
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
  const _EntryTile(this.entry, {this.rating});

  final LibraryEntry entry;
  final int? rating;

  @override
  Widget build(BuildContext context) => ListTile(
    leading: Poster(entry.poster, width: 40),
    title: Text(entry.title),
    subtitle: Text(
      [
        if (entry.year != null) '${entry.year}',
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
