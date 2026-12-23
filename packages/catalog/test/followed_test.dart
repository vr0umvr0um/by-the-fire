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

  test('a series given up leaves « Continuer »', () async {
    await import([episode('Lost S01 E01')]);
    match(ContentKind.series, {'Lost': 4607});
    match(ContentKind.episode, {'Lost': 4607});
    final ep = store.items(source, ContentKind.episode).single;
    store.saveProgress(
      PlaybackProgress(
        sourceId: source,
        kind: ContentKind.episode,
        externalId: ep.externalId,
        groupKey: ep.groupKey,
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
    await import([
      movie('Inception (2010)'),
      '#EXTINF:-1 group-title="EN | MOVIES",Inception (2010)\n'
          'http://x/movie/1/en.mkv',
      episode('Breaking Bad S01E01'),
      movie('Matrix (1999)'),
    ]);
    match(ContentKind.movie, {'Inception': 27205, 'Matrix': 603});
    match(ContentKind.episode, {'Breaking Bad': 1396});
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
      ContentKind.episode,
    );
    expect(store.itemForTmdb(source, TmdbKind.tv, 27205), isNull);
    expect(store.itemForTmdb(source, TmdbKind.movie, 238), isNull);

    // On the TV itself, its own index wins over what comes back.
    expect(store.applySync({index.keys.first: null}), 0);
    expect(store.availability(), hasLength(2));
  });

  test('a playlist of tens of thousands of works still shows', () async {
    await import([movie('Inception (2010)')]);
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
    final source = store.addSource(kind: SourceKind.m3u, name: 'T', url: 'x');
    final dir = await Directory.systemTemp.createTemp('btf');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/list.m3u');
    await file.writeAsString(
      [
        '#EXTM3U',
        '#EXTINF:-1 group-title="DE | FILME",DE | Kampf der Titanen',
        'http://x/movie/1.mkv',
        '#EXTINF:-1 group-title="FR | FILMS",FR | Le Choc des Titans',
        'http://x/movie/2.mkv',
      ].join('\n'),
    );
    await M3uImporter(
      store: store,
      sourceId: source,
      location: file.path,
    ).run();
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
