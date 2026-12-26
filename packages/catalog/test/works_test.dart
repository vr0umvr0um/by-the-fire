import 'dart:io';

import 'package:btf_catalog/btf_catalog.dart';
import 'package:test/test.dart';

import 'support/fake_xtream.dart';
import 'support/playlist.dart';

void main() {
  late FakeXtream server;
  late CatalogStore store;
  late int sourceId;

  setUp(() async {
    server = await FakeXtream.start();
    server.categories['vod']!.addAll([
      {'category_id': '10', 'category_name': 'FR | FILMS'},
      {'category_id': '20', 'category_name': 'EN | MOVIES'},
    ]);
    final movies = [
      ('FR - Inception (2010) HD', '10', 'http://img/inc-fr.jpg'),
      ('FR - Dune (2021) 4K', '10', ''),
      ('EN - Inception (2010) 4K', '20', ''),
      ('EN - Dune (2021)', '20', 'http://img/dune-en.jpg'),
      ('MULTI - Inception (2010) FHD', '20', ''),
      ('EN - Alien (1979)', '20', ''),
    ];
    for (final (i, (name, cat, icon)) in movies.indexed) {
      server.streams['vod']!.add({
        'name': name,
        'stream_id': 100 + i,
        'category_id': cat,
        'stream_icon': icon,
        'container_extension': 'mkv',
      });
    }
    store = CatalogStore.inMemory();
    sourceId = store.addSource(name: 'Test', url: server.url);
    final client = XtreamClient(
      XtreamCredentials(
        server: server.url,
        username: server.username,
        password: server.password,
      ),
    );
    await XtreamImporter(
      store: store,
      sourceId: sourceId,
      client: client,
      kinds: const [ContentKind.movie],
    ).run();
    client.close();
  });

  tearDown(() async {
    store.close();
    await server.close();
  });

  List<String> titles(List<int> ids) => [
    for (final i in store.itemsByIds(ids)) i.title,
  ];

  test('one tile per work, across languages and categories', () {
    final all = store.workIds(sourceId, ContentKind.movie);
    expect(titles(all), ['Inception', 'Dune', 'Alien']);
    final en = store.workIds(sourceId, ContentKind.movie, categoryId: '20');
    expect(titles(en), ['Inception', 'Dune', 'Alien']);
  });

  test('works sorted by year, or kept from a rating up', () {
    expect(
      titles(store.workIds(sourceId, ContentKind.movie, sort: WorkSort.year)),
      ['Dune', 'Inception', 'Alien'],
    );
    store.db.execute('UPDATE items SET rating = 8.1 WHERE title = ?', [
      'Alien',
    ]);
    store.db.execute('UPDATE items SET rating = 6.5 WHERE title = ?', ['Dune']);
    expect(
      titles(store.workIds(sourceId, ContentKind.movie, sort: WorkSort.rating)),
      ['Alien', 'Dune', 'Inception'],
    );
    expect(titles(store.workIds(sourceId, ContentKind.movie, minRating: 7)), [
      'Alien',
    ]);
  });

  test('works of one decade', () {
    expect(titles(store.workIds(sourceId, ContentKind.movie, decade: 2010)), [
      'Inception',
    ]);
    expect(titles(store.workIds(sourceId, ContentKind.movie, decade: 1970)), [
      'Alien',
    ]);
  });

  test('works with a version in one language', () {
    expect(titles(store.workIds(sourceId, ContentKind.movie, language: 'fr')), [
      'Inception',
      'Dune',
    ]);
    expect(titles(store.workIds(sourceId, ContentKind.movie, language: 'en')), [
      'Inception',
      'Dune',
      'Alien',
    ]);
  });

  test('works of one TMDB genre', () {
    final dune = store.itemsByIds(
      store.workIds(sourceId, ContentKind.movie),
    )[1];
    store.setManualMatch(
      [dune.groupKey],
      const TmdbCandidate(
        id: 438631,
        title: 'Dune',
        originalTitle: 'Dune',
        genreIds: [878, 12],
      ),
    );
    expect(titles(store.workIds(sourceId, ContentKind.movie, genre: 878)), [
      'Dune',
    ]);
    expect(store.workIds(sourceId, ContentKind.movie, genre: 8), isEmpty);
  });

  test('the works seen: the journal first, else the position', () {
    List<String> unseen() {
      final seen = store.seenItemIds(sourceId, ContentKind.movie);
      return titles([
        for (final id in store.workIds(sourceId, ContentKind.movie))
          if (!seen.contains(id)) id,
      ]);
    }

    CatalogItem of(String title) => store
        .items(sourceId, ContentKind.movie)
        .firstWhere((i) => i.title == title);
    void played(String title, int minutes) => store.saveProgress(
      PlaybackProgress(
        sourceId: sourceId,
        kind: ContentKind.movie,
        externalId: of(title).externalId,
        groupKey: of(title).groupKey,
        position: Duration(minutes: minutes),
        duration: const Duration(minutes: 100),
        updatedAt: DateTime(2026),
      ),
    );

    expect(unseen(), ['Inception', 'Dune', 'Alien']);
    // Begun is not seen.
    played('Alien', 40);
    expect(unseen(), ['Inception', 'Dune', 'Alien']);
    played('Alien', 95);
    expect(unseen(), ['Inception', 'Dune']);

    store.setManualMatch([
      of('Dune').groupKey,
    ], const TmdbCandidate(id: 438631, title: 'Dune', originalTitle: 'Dune'));
    const dune = WatchTarget.movie(438631);
    // An episode of a series with the same TMDB id is another work.
    store.logWatch(const WatchTarget.episode(438631, 1, 1), device: 'pc');
    expect(unseen(), ['Inception', 'Dune']);
    store.logWatch(dune, device: 'pc', at: DateTime(2026, 1, 1));
    expect(unseen(), ['Inception']);
    // Taken back, whatever the position says.
    played('Dune', 95);
    store.logWatch(
      dune,
      device: 'pc',
      watched: false,
      at: DateTime(2026, 1, 2),
    );
    expect(unseen(), ['Inception', 'Dune']);
  });

  test('a series is seen from its first episode watched', () {
    store.db.execute("UPDATE items SET kind = 'series'");
    final dune = store
        .items(sourceId, ContentKind.series)
        .firstWhere((i) => i.title == 'Dune');
    store.setManualMatch([
      dune.groupKey,
    ], const TmdbCandidate(id: 90228, title: 'Dune', originalTitle: 'Dune'));
    expect(store.seenItemIds(sourceId, ContentKind.series), isEmpty);
    store.logWatch(const WatchTarget.episode(90228, 1, 1), device: 'pc');
    expect(store.seenItemIds(sourceId, ContentKind.series), contains(dune.id));
  });

  test('works sorted from A to Z, accents aside', () {
    store.db.execute("UPDATE items SET title = 'Été' WHERE title = 'Dune'");
    expect(
      titles(store.workIds(sourceId, ContentKind.movie, sort: WorkSort.title)),
      ['Alien', 'Été', 'Inception'],
    );
  });

  test('a work without poster borrows one from another version', () {
    final dune = store.itemsByIds(
      store.workIds(sourceId, ContentKind.movie),
    )[1];
    expect(dune.title, 'Dune');
    expect(dune.logo, 'http://img/dune-en.jpg');
  });

  test('versions: preferred language, then MULTI, then by quality', () {
    final lead = store.itemsByIds(
      store.workIds(sourceId, ContentKind.movie),
    )[0];
    final versions = store.versions(sourceId, ContentKind.movie, lead.groupKey);
    expect(versions, hasLength(3));
    String describe(CatalogItem v) => '${v.audio.join()} ${v.quality.join()}';
    expect(orderVersions(versions, ['fr']).map(describe), [
      'fr HD',
      'mul FHD',
      'en 4K',
    ]);
    expect(orderVersions(versions, ['en']).map(describe), [
      'en 4K',
      'mul FHD',
      'fr HD',
    ]);
    // None in the preferred language: English before the others.
    expect(orderVersions(versions, ['de']).map(describe), [
      'mul FHD',
      'en 4K',
      'fr HD',
    ]);
    expect(
      store.categoryNames(sourceId, ContentKind.movie)['20'],
      'EN | MOVIES',
    );
  });

  test('progress: saved, resumable, continue watching', () {
    final works = store.itemsByIds(store.workIds(sourceId, ContentKind.movie));
    PlaybackProgress p(CatalogItem item, int pos, int at) => PlaybackProgress(
      sourceId: sourceId,
      kind: ContentKind.movie,
      externalId: item.externalId,
      groupKey: item.groupKey,
      position: Duration(minutes: pos),
      duration: const Duration(minutes: 100),
      updatedAt: DateTime.fromMillisecondsSinceEpoch(at),
    );
    store.saveProgress(p(works[0], 40, 1000));
    store.saveProgress(p(works[1], 95, 2000)); // finished
    store.saveProgress(p(works[2], 10, 3000));
    store.saveProgress(p(works[0], 50, 4000)); // updated

    final inception = store.progress(
      sourceId,
      ContentKind.movie,
      works[0].externalId,
    )!;
    expect(inception.position, const Duration(minutes: 50));
    expect(inception.fraction, closeTo(0.5, 1e-9));
    expect(
      store
          .progress(sourceId, ContentKind.movie, works[1].externalId)!
          .finished,
      isTrue,
    );
    expect(store.continueWatching(sourceId).map((e) => e.externalId), [
      works[0].externalId,
      works[2].externalId,
    ]);
    expect(store.progressOfWork(sourceId, works[0].groupKey), hasLength(1));
  });

  test('progress: found from any version of a work, whatever its name', () {
    importPlaylist(store, sourceId, [
      Entry.movie('EN | MOVIES', 'Wrath of the Titans (2012)'),
      Entry.movie('MULTI | MOVIES', 'La Colère des Titans (2012)'),
      Entry.movie('EN | MOVIES', 'Alien (1979)'),
    ]);
    CatalogItem of(String title) => store
        .itemsByIds(store.workIds(sourceId, ContentKind.movie))
        .firstWhere((e) => e.title.contains(title));
    final english = of('Wrath'), french = of('Colère');
    expect(english.groupKey, isNot(french.groupKey));
    store.setManualMatch(
      [english.groupKey, french.groupKey],
      const TmdbCandidate(
        id: 57165,
        title: 'La Colère des Titans',
        originalTitle: 'Wrath of the Titans',
      ),
    );
    store.saveProgress(
      PlaybackProgress(
        sourceId: sourceId,
        kind: ContentKind.movie,
        externalId: french.externalId,
        groupKey: french.groupKey,
        position: const Duration(minutes: 10),
        duration: const Duration(minutes: 100),
        updatedAt: DateTime(2026),
      ),
    );
    expect(store.progressOfWork(sourceId, english.groupKey).keys, [
      french.externalId,
    ]);
    expect(store.progressOfWork(sourceId, of('Alien').groupKey), isEmpty);
  });

  test('progress: every position forgotten at once', () {
    final works = store.itemsByIds(store.workIds(sourceId, ContentKind.movie));
    for (final (i, item) in works.take(2).indexed) {
      store.saveProgress(
        PlaybackProgress(
          sourceId: sourceId,
          kind: ContentKind.movie,
          externalId: item.externalId,
          groupKey: item.groupKey,
          position: const Duration(minutes: 10),
          duration: const Duration(minutes: 100),
          updatedAt: DateTime.fromMillisecondsSinceEpoch(1000 + i),
        ),
      );
    }
    expect(store.continueWatching(sourceId), hasLength(2));
    store.clearAllProgress();
    expect(store.continueWatching(sourceId), isEmpty);
  });

  test('favorites: works and channels, removed with the source', () {
    final works = store.itemsByIds(store.workIds(sourceId, ContentKind.movie));
    store.setFavorite(sourceId, ContentKind.movie, works[2].groupKey, true);
    store.setFavorite(sourceId, ContentKind.movie, works[0].groupKey, true);
    store.setFavorite(sourceId, ContentKind.movie, works[0].groupKey, true);
    expect(
      store.isFavorite(sourceId, ContentKind.movie, works[0].groupKey),
      isTrue,
    );
    expect(titles(store.favoriteWorkIds(sourceId, ContentKind.movie)).toSet(), {
      'Inception',
      'Alien',
    });
    store.setFavorite(sourceId, ContentKind.movie, works[2].groupKey, false);
    expect(titles(store.favoriteWorkIds(sourceId, ContentKind.movie)), [
      'Inception',
    ]);
    expect(store.favoriteChannels(sourceId), isEmpty);
    store.removeSource(sourceId);
    expect(
      store.db.select('SELECT COUNT(*) AS n FROM favorites').first['n'],
      0,
    );
  });

  test('Xtream series and movie details are read leniently', () {
    final series = SeriesDetails.fromJson({
      'info': {
        'plot': ' Une histoire. ',
        'backdrop_path': ['', 'http://img/back.jpg'],
        'rating': '8.1',
      },
      'episodes': {
        '2': [
          {'id': '22', 'episode_num': 1, 'season': 2, 'title': 'Retour'},
        ],
        '1': [
          {
            'id': '12',
            'episode_num': '2',
            'season': '1',
            'container_extension': 'mkv',
            'info': {'duration': '00:42:05', 'movie_image': 'http://img/e.jpg'},
          },
          {'id': 11, 'episode_num': 1, 'season': 1, 'title': 'Pilote'},
        ],
      },
    });
    expect(series.plot, 'Une histoire.');
    expect(series.backdrop, 'http://img/back.jpg');
    expect(series.rating, 8.1);
    expect(series.seasons.keys, [1, 2]);
    expect(series.seasons[1]!.map((e) => e.code), ['S01E01', 'S01E02']);
    final e2 = series.seasons[1]![1];
    expect(e2.title, 'Épisode 2');
    expect(e2.duration, const Duration(minutes: 42, seconds: 5));
    expect(e2.container, 'mkv');

    final flat = SeriesDetails.fromJson({
      'episodes': [
        {'id': '1', 'episode_num': 1, 'season': 1},
      ],
    });
    expect(flat.seasons[1], hasLength(1));
    expect(SeriesDetails.fromJson(const {}).seasons, isEmpty);

    final movie = MovieDetails.fromJson({
      'info': {
        'o_name': 'The Godfather',
        'duration_secs': 10500,
        'tmdb_id': '238',
      },
    });
    expect(movie.originalTitle, 'The Godfather');
    expect(movie.duration, const Duration(seconds: 10500));
    expect(movie.tmdbId, 238);
  });

  test('a version 1 catalog is upgraded in place', () async {
    final dir = await Directory.systemTemp.createTemp('btf');
    final path = '${dir.path}/catalog.db';
    var db = CatalogStore.open(path);
    final id = db.addSource(name: 'Old', url: 'x');
    db.db.execute('DROP TABLE progress; DROP TABLE favorites;');
    db.db.execute('DROP INDEX items_works; PRAGMA user_version = 1;');
    db.close();
    db = CatalogStore.open(path);
    expect(db.sources().single.id, id);
    db.setFavorite(id, ContentKind.live, '1', true);
    expect(db.isFavorite(id, ContentKind.live, '1'), isTrue);
    db.close();
    await dir.delete(recursive: true);
  });

  test('the M3U sources of version 25 are removed', () async {
    final dir = await Directory.systemTemp.createTemp('btf');
    final path = '${dir.path}/catalog.db';
    var db = CatalogStore.open(path);
    final old = db.addSource(name: 'Old', url: 'x');
    final kept = db.addSource(name: 'Kept', url: 'y');
    for (final id in [old, kept]) {
      importPlaylist(db, id, const [Entry.live('FR', 'TF1')]);
    }
    db.db.execute("UPDATE sources SET kind = 'm3u' WHERE id = ?", [old]);
    db.db.execute('PRAGMA user_version = 25');
    db.close();
    db = CatalogStore.open(path);
    expect(db.sources().single.id, kept);
    expect(db.count(), 1);
    expect(db.search('tf1').single.versions.single.sourceId, kept);
    expect(db.db.select('SELECT rowid FROM items_fts'), hasLength(1));
    db.close();
    await dir.delete(recursive: true);
  });

  test('the personal text of the library is dropped', () async {
    final dir = await Directory.systemTemp.createTemp('btf');
    final path = '${dir.path}/catalog.db';
    var db = CatalogStore.open(path);
    db.db.execute(
      'ALTER TABLE library ADD COLUMN note TEXT; PRAGMA user_version = 15;',
    );
    db.db.execute(
      "INSERT INTO library (kind, tmdb_id, status, title, added_at, note) "
      "VALUES ('tv', 1396, 'following', 'Breaking Bad', 0, 'À finir')",
    );
    db.close();
    db = CatalogStore.open(path);
    expect(
      db.db.select('PRAGMA table_info(library)').map((r) => r['name']),
      isNot(contains('note')),
    );
    expect(db.libraryEntry(TmdbKind.tv, 1396)!.title, 'Breaking Bad');
    db.close();
    await dir.delete(recursive: true);
  });

  test('the corrected language of version 18 is dropped', () async {
    final dir = await Directory.systemTemp.createTemp('btf');
    final path = '${dir.path}/catalog.db';
    var db = CatalogStore.open(path);
    db.db.execute(
      'ALTER TABLE item_edits ADD COLUMN audio TEXT; PRAGMA user_version = 18;',
    );
    db.close();
    db = CatalogStore.open(path);
    expect(
      db.db.select('PRAGMA table_info(item_edits)').map((r) => r['name']),
      isNot(contains('audio')),
    );
    db.close();
    await dir.delete(recursive: true);
  });
}
