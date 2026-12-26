import 'package:btf_catalog/btf_catalog.dart';
import 'package:test/test.dart';

import 'support/playlist.dart';

void main() {
  late CatalogStore store;
  late int source;

  void import(List<Entry> entries) => importPlaylist(store, source, entries);

  Entry movie(String title) => Entry.movie('FR | FILMS', title);

  Entry series(String title) => Entry.series('FR | SERIES', title);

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
    source = store.addSource(name: 'T', url: 'x');
  });

  tearDown(() async {
    store.close();
  });

  test(
    'the list matched to the playlist; « Nouveau » when one arrives',
    () async {
      import([movie('Inception (2010)'), series('Breaking Bad')]);
      match(ContentKind.movie, {'Inception': 27205});
      match(ContentKind.series, {'Breaking Bad': 1396});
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
      expect(works.first.item!.kind, ContentKind.series);

      // The playlist gets Le Parrain: it comes first, « Nouveau ».
      import([
        movie('Inception (2010)'),
        series('Breaking Bad'),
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

  test('a series seen and watched again: the episode after the last one', () {
    import([series('Person of Interest')]);
    match(ContentKind.series, {'Person of Interest': 1411});
    store.putInLibrary(
      entry(
        TmdbKind.tv,
        1411,
        'Person of Interest',
        2,
        LibraryStatus.following,
      ),
    );
    final show = TmdbShow.fromJson({
      'id': 1411,
      'name': 'Person of Interest',
      'status': 'Ended',
      'seasons': [
        {'season_number': 1},
        {'season_number': 2},
      ],
      'season/1': {
        'season_number': 1,
        'episodes': [
          for (final n in [1, 2, 3])
            {'episode_number': n, 'air_date': '2011-09-2$n'},
        ],
      },
      // Announced by TMDB, without a date.
      'season/2': {
        'season_number': 2,
        'episodes': [
          {'episode_number': 1},
        ],
      },
    });
    store.cacheShow(show, language: 'fr');
    final aired = show.episodes.take(3).toList();
    final now = DateTime(2026, 12, 26);
    FollowedWork work() => store.followedWorks(source, now: now).single;

    store.markEpisodes(show, aired, device: 'TV', at: DateTime(2020));
    expect(work().next!.code, 'S02E01');
    store.markEpisodes(
      show,
      [aired.first],
      device: 'TV',
      at: DateTime(2026, 12, 20),
    );
    expect(work().next!.code, 'S01E02');
    expect(work().watching, isTrue);
    // Seen twice long ago: no longer being watched again.
    expect(
      store.followedWorks(source, now: DateTime(2027, 6)).single.next!.code,
      'S02E01',
    );
    // The figures of the series do not change.
    expect(store.showProgress(show).next!.code, 'S02E01');

    // Seen again to the end.
    store.markEpisodes(
      show,
      aired.skip(1),
      device: 'TV',
      at: DateTime(2026, 12, 21),
    );
    expect(work().next!.code, 'S02E01');
  });

  test('a series given up leaves « Continuer »', () async {
    import([series('Lost')]);
    match(ContentKind.series, {'Lost': 4607});
    final lost = store.items(source, ContentKind.series).single;
    store.saveProgress(
      PlaybackProgress(
        sourceId: source,
        kind: ContentKind.episode,
        externalId: '1',
        groupKey: lost.groupKey,
        parentId: lost.externalId,
        position: const Duration(minutes: 10),
        duration: const Duration(minutes: 40),
        updatedAt: DateTime(2026),
      ),
    );
    store.putInLibrary(
      entry(TmdbKind.tv, 4607, 'Lost', 2, LibraryStatus.following),
    );
    expect(store.continueWatching(source), hasLength(1));
    store.putInLibrary(
      entry(TmdbKind.tv, 4607, 'Lost', 2, LibraryStatus.stopped),
    );
    expect(store.continueWatching(source), isEmpty);
  });

  test('« disponible dans ta playlist » travels to the tracker', () async {
    import([
      movie('Inception (2010)'),
      Entry.movie('EN | MOVIES', 'Inception (2010)'),
      series('Breaking Bad'),
      movie('Matrix (1999)'),
    ]);
    match(ContentKind.movie, {'Inception': 27205, 'Matrix': 603});
    match(ContentKind.series, {'Breaking Bad': 1396});
    store.putInLibrary(entry(TmdbKind.movie, 27205, 'Inception', 1));
    store.putInLibrary(
      entry(TmdbKind.tv, 1396, 'Breaking Bad', 2, LibraryStatus.following),
    );
    store.putInLibrary(entry(TmdbKind.movie, 238, 'Le Parrain', 3));

    // Only the library's works: not Matrix, not Le Parrain (absent).
    final own = store.libraryAvailability(source);
    expect(own.keys.toSet(), {(TmdbKind.movie, 27205), (TmdbKind.tv, 1396)});
    expect(own[(TmdbKind.movie, 27205)], ['en', 'fr']);

    // The phone has no source: it keeps the index as received.
    final phone = CatalogStore.inMemory();
    addTearDown(phone.close);
    final elements = store.syncElements().values;
    final index = {
      for (final e in elements.entries)
        if (e.key.startsWith('available:')) e.key: e.value,
    };
    expect(index, hasLength(2));
    phone.applySync(elements);
    final there = phone.availability();
    expect(there[(TmdbKind.movie, 27205)]!.single.source, 'T');
    expect(there[(TmdbKind.movie, 27205)]!.single.languages, ['en', 'fr']);
    expect(there[(TmdbKind.tv, 1396)], isNotNull);
    expect(there[(TmdbKind.movie, 238)], isNull);
    // And passes it on unchanged.
    expect({
      for (final e in phone.syncElements().values.entries)
        if (e.key.startsWith('available:')) e.key: e.value,
    }, index);

    // Gone from the playlist: the deletion reaches the phone.
    phone.applySync({index.keys.first: null});
    expect(phone.availability(), hasLength(1));

    // « Regarder » finds the work in the source.
    expect(
      store.itemForTmdb(source, TmdbKind.movie, 27205)!.title,
      'Inception',
    );
    expect(
      store.itemForTmdb(source, TmdbKind.tv, 1396)!.kind,
      ContentKind.series,
    );
    expect(store.itemForTmdb(source, TmdbKind.tv, 27205), isNull);
    expect(store.itemForTmdb(source, TmdbKind.movie, 238), isNull);

    // On the TV itself, its own index wins over what comes back.
    expect(store.applySync({index.keys.first: null}), 0);
    expect(store.availability(), hasLength(2));
  });

  test('a playlist of tens of thousands of works still shows', () async {
    import([movie('Inception (2010)')]);
    match(ContentKind.movie, {'Inception': 27205});
    store.putInLibrary(entry(TmdbKind.movie, 27205, 'Inception', 1));
    final id = store.workIds(source, ContentKind.movie).single;
    // More ids than SQLite takes in one query (32 766).
    final many = [for (var i = 0; i < 40000; i++) -i - 1, id];
    expect(store.itemsByIds(many).single.id, id);
    expect(store.followedWorks(source).single.available, isTrue);
  });

  test('a work TMDB knows comes in the preferred language', () async {
    final store = CatalogStore.inMemory()..preferredLanguages = ['fr'];
    addTearDown(store.close);
    final source = store.addSource(name: 'T', url: 'x');
    importPlaylist(store, source, [
      Entry.movie('DE | FILME', 'DE | Kampf der Titanen', id: '1'),
      Entry.movie('FR | FILMS', 'FR | Le Choc des Titans', id: '2'),
    ]);
    for (final item in store.items(source, ContentKind.movie)) {
      store.setManualMatch(
        [item.groupKey],
        TmdbCandidate(
          id: 18823,
          title: item.title,
          originalTitle: 'Clash of the Titans',
        ),
      );
    }
    String title() => store.itemForTmdb(source, TmdbKind.movie, 18823)!.title;
    expect(title(), 'Le Choc des Titans');
    // Without a preference, the provider's order.
    store.preferredLanguages = const [];
    expect(title(), 'Kampf der Titanen');
  });
}
