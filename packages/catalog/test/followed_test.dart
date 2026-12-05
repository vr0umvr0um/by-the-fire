import 'dart:io';

import 'package:btf_catalog/btf_catalog.dart';
import 'package:test/test.dart';

void main() {
  late CatalogStore store;
  late int source;
  late Directory dir;

  Future<void> import(List<String> lines) async {
    final file = File('${dir.path}/list.m3u');
    await file.writeAsString(['#EXTM3U', ...lines].join('\n'));
    await M3uImporter(
      store: store,
      sourceId: source,
      location: file.path,
    ).run();
  }

  String movie(String title) =>
      '#EXTINF:-1 group-title="FR | FILMS",$title\nhttp://x/movie/1/$title.mkv';

  String episode(String title) =>
      '#EXTINF:-1 group-title="FR | SERIES",$title\nhttp://x/series/1/$title.mkv';

  /// Says by hand which TMDB work each title of [kind] is.
  void match(ContentKind kind, Map<String, int> ids) {
    for (final item in store.itemsByIds(store.workIds(source, kind))) {
      final id = ids.entries
          .where((e) => item.title.contains(e.key))
          .firstOrNull
          ?.value;
      if (id == null) continue;
      store.setManualMatch([
        item.groupKey,
      ], TmdbCandidate(id: id, title: item.title, originalTitle: item.title));
    }
  }

  LibraryEntry entry(
    TmdbKind kind,
    int id,
    String title,
    int day, [
    LibraryStatus status = LibraryStatus.watchlist,
  ]) => LibraryEntry(
    kind: kind,
    tmdbId: id,
    status: status,
    title: title,
    addedAt: DateTime(2026, 12, day),
  );

  setUp(() async {
    store = CatalogStore.inMemory();
    source = store.addSource(kind: SourceKind.m3u, name: 'T', url: 'x');
    dir = await Directory.systemTemp.createTemp('btf');
  });

  tearDown(() async {
    store.close();
    await dir.delete(recursive: true);
  });

  test(
    'the list matched to the playlist; « Nouveau » when one arrives',
    () async {
      await import([movie('Inception (2010)'), episode('Breaking Bad S01E01')]);
      match(ContentKind.movie, {'Inception': 27205});
      match(ContentKind.episode, {'Breaking Bad': 1396});
      store.putInLibrary(entry(TmdbKind.movie, 27205, 'Inception', 1));
      store.putInLibrary(entry(TmdbKind.movie, 238, 'Le Parrain', 3));
      store.putInLibrary(
        entry(TmdbKind.tv, 1396, 'Breaking Bad', 2, LibraryStatus.following),
      );
      store.putInLibrary(
        entry(TmdbKind.tv, 1, 'Arrêtée', 4, LibraryStatus.stopped),
      );

      var works = store.followedWorks(source);
      expect(works.map((w) => (w.entry.title, w.available, w.isNew)), [
        ('Breaking Bad', true, false),
        ('Inception', true, false),
        ('Le Parrain', false, false),
      ]);
      expect(works.first.item!.kind, ContentKind.episode);

      // The playlist gets Le Parrain: it comes first, « Nouveau ».
      await import([
        movie('Inception (2010)'),
        episode('Breaking Bad S01E01'),
        movie('Le Parrain (1972)'),
      ]);
      match(ContentKind.movie, {'Inception': 27205, 'Parrain': 238});
      works = store.followedWorks(source);
      expect(works.first.entry.title, 'Le Parrain');
      expect(works.first.isNew, isTrue);
      // Still new a week later, not after two.
      expect(
        store
            .followedWorks(
              source,
              now: DateTime.now().add(const Duration(days: 7)),
            )
            .first
            .isNew,
        isTrue,
      );
      expect(
        store
            .followedWorks(
              source,
              now: DateTime.now().add(const Duration(days: 15)),
            )
            .where((w) => w.isNew),
        isEmpty,
      );

      // Watched: the movie leaves the list.
      store.logWatch(const WatchTarget.movie(238), device: 'TV');
      expect(
        store.followedWorks(source).map((w) => w.entry.title),
        isNot(contains('Le Parrain')),
      );
    },
  );

  test('a series leaves once seen, and comes back with a new season', () {
    store.putInLibrary(
      entry(TmdbKind.tv, 1396, 'Breaking Bad', 2, LibraryStatus.following),
    );
    final now = DateTime.now();
    String day(Duration ago) =>
        now.subtract(ago).toIso8601String().substring(0, 10);
    Map<String, Object?> show(List<String> dates) => {
      'id': 1396,
      'name': 'Breaking Bad',
      'status': 'Ended',
      'seasons': [
        {'season_number': 1},
      ],
      'season/1': {
        'season_number': 1,
        'episodes': [
          for (final (i, d) in dates.indexed)
            {'episode_number': i + 1, 'air_date': d},
        ],
      },
    };
    final one = TmdbShow.fromJson(show([day(const Duration(days: 400))]));
    store.cacheShow(one, language: 'fr');
    store.markEpisodes(one, one.episodes, device: 'TV');
    expect(store.followedWorks(source), isEmpty);

    // A new episode out three days ago: back, with « Nouvel épisode » when
    // the playlist has the series (here it does not).
    final two = TmdbShow.fromJson({
      ...show([day(const Duration(days: 400)), day(const Duration(days: 3))]),
      'status': 'Returning Series',
    });
    store.cacheShow(two, language: 'fr');
    final works = store.followedWorks(source);
    expect(works.single.next!.code, 'S01E02');
    expect(works.single.newEpisode, isFalse); // Not in the playlist.
  });
}
