import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_common/btf_common.dart';
import 'package:btf_ui/btf_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'data.dart';
import 'playlist.dart';
import 'poster.dart';
import 'work_screen.dart';

/// Everything kept: series (followed, to watch, given up, finished) and
/// movies (to watch, seen).
class LibraryScreen extends ConsumerWidget {
  const LibraryScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final library = ref.watch(libraryProvider);
    final seen = ref.watch(seenMoviesProvider);
    final store = ref.watch(catalogStoreProvider);
    final seenIds = {for (final m in seen) m.tmdbId};

    final series = [
      for (final e in library)
        if (e.kind == TmdbKind.tv) e,
    ];
    bool finished(LibraryEntry e) {
      final show = store.cachedShow(e.tmdbId)?.show;
      return show != null && store.showProgress(show).finished;
    }

    final following = [
      for (final e in series)
        if (e.status == LibraryStatus.following && !finished(e)) e,
    ];
    final done = [
      for (final e in series)
        if (e.status != LibraryStatus.watchlist && finished(e)) e,
    ];
    final toWatch = [
      for (final e in series)
        if (e.status == LibraryStatus.watchlist) e,
    ];
    final stopped = [
      for (final e in series)
        if (e.status == LibraryStatus.stopped && !finished(e)) e,
    ];
    final moviesToWatch = [
      for (final e in library)
        if (e.kind == TmdbKind.movie && !seenIds.contains(e.tmdbId)) e,
    ];

    return DefaultTabController(
      length: 2,
      child: Column(
        children: [
          const TabBar(
            tabs: [
              Tab(text: 'Séries'),
              Tab(text: 'Films'),
            ],
          ),
          Expanded(
            child: TabBarView(
              children: [
                _Sections(
                  empty: 'Aucune série : cherche-en une dans « Rechercher ».',
                  sections: [
                    ('Je regarde', following),
                    ('À voir', toWatch),
                    ('Terminées', done),
                    ('Arrêtées', stopped),
                  ],
                ),
                ListView(
                  children: [
                    if (moviesToWatch.isEmpty && seen.isEmpty)
                      const Padding(
                        padding: EdgeInsets.all(32),
                        child: Text(
                          'Aucun film : cherche-en un dans « Rechercher ».',
                          textAlign: TextAlign.center,
                        ),
                      ),
                    if (moviesToWatch.isNotEmpty) ...[
                      const _Header('À voir'),
                      for (final e in moviesToWatch) _EntryTile(e),
                    ],
                    if (seen.isNotEmpty) ...[
                      const _Header('Vus'),
                      for (final m in seen)
                        ListTile(
                          leading: Poster(
                            library
                                .where(
                                  (e) =>
                                      e.kind == TmdbKind.movie &&
                                      e.tmdbId == m.tmdbId,
                                )
                                .firstOrNull
                                ?.poster,
                            width: 40,
                          ),
                          title: Text(m.title ?? 'Film ${m.tmdbId}'),
                          subtitle: Text(
                            'Vu le ${formatDay(m.at)}'
                            '${m.times > 1 ? ' · ${m.times} fois' : ''}',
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
  const _Sections({required this.sections, required this.empty});

  final List<(String, List<LibraryEntry>)> sections;
  final String empty;

  @override
  Widget build(BuildContext context) {
    if (sections.every((s) => s.$2.isEmpty)) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Text(empty, textAlign: TextAlign.center),
        ),
      );
    }
    return ListView(
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        for (final (title, entries) in sections)
          if (entries.isNotEmpty) ...[
            _Header('$title (${entries.length})'),
            for (final e in entries) _EntryTile(e),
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
  const _EntryTile(this.entry);

  final LibraryEntry entry;

  @override
  Widget build(BuildContext context) => ListTile(
    leading: Poster(entry.poster, width: 40),
    title: Text(entry.title),
    subtitle: Text(
      [
        if (entry.year != null) '${entry.year}',
        if (entry.note != null) entry.note!,
      ].join(' · '),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    ),
    trailing: PlaylistMark(kind: entry.kind, id: entry.tmdbId),
    onTap: () => _open(context, entry.kind, entry.tmdbId, entry.title),
  );
}
