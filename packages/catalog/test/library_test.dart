import 'dart:convert';
import 'dart:io';

import 'package:btf_catalog/btf_catalog.dart';
import 'package:test/test.dart';

/// A series of two seasons: 1 (3 episodes, aired) and 2 (2 episodes, the
/// second one far in the future), plus specials.
Map<String, Object?> _showJson({String status = 'Returning Series'}) => {
  'id': 1396,
  'name': 'Breaking Bad',
  'original_name': 'Breaking Bad',
  'first_air_date': '2008-01-20',
  'poster_path': '/bb.jpg',
  'status': status,
  'seasons': [
    for (final n in [0, 1, 2]) {'season_number': n, 'name': 'Saison $n'},
  ],
  'season/0': {
    'season_number': 0,
    'episodes': [
      {'episode_number': 1, 'name': 'Bonus', 'air_date': '2009-01-01'},
    ],
  },
  'season/1': {
    'season_number': 1,
    'episodes': [
      for (final e in [1, 2, 3])
        {'episode_number': e, 'name': 'Épisode $e', 'air_date': '2008-01-2$e'},
    ],
  },
  'season/2': {
    'season_number': 2,
    'episodes': [
      {'episode_number': 1, 'air_date': '2009-03-08'},
      {'episode_number': 2, 'air_date': '2999-01-01'},
    ],
  },
};

void main() {
  late CatalogStore store;
  setUp(() => store = CatalogStore.inMemory());
  tearDown(() => store.close());

  LibraryEntry entry(
    TmdbKind kind,
    int id, {
    LibraryStatus status = LibraryStatus.following,
    DateTime? added,
  }) => LibraryEntry(
    kind: kind,
    tmdbId: id,
    status: status,
    title: 'Œuvre $id',
    addedAt: added ?? DateTime(2026, 12, 1),
  );

  test('specials count when chosen, placed by their air date', () {
    store.cacheShow(TmdbShow.fromJson(_showJson()), language: 'fr');
    List<String> codes() => [
      for (final e in store.cachedShow(1396)!.show.episodes) e.code,
    ];
    expect(codes(), ['S01E01', 'S01E02', 'S01E03', 'S02E01', 'S02E02']);
    expect(store.showProgress(store.cachedShow(1396)!.show).total, 5);

    store.withSpecials = true;
    expect(codes(), [
      'S01E01',
      'S01E02',
      'S01E03',
      'S00E01',
      'S02E01',
      'S02E02',
    ]);
    final show = store.cachedShow(1396)!.show;
    expect(store.showProgress(show).total, 6);
    for (final n in [1, 2, 3]) {
      store.logWatch(WatchTarget.episode(1396, 1, n), device: 'TV');
    }
    expect(store.showProgress(show).next?.code, 'S00E01');

    store.withSpecials = false;
    expect(
      store.showProgress(store.cachedShow(1396)!.show).next?.code,
      'S02E01',
    );
  });

  test('the library keeps works, by kind and status, newest first', () {
    store.putInLibrary(entry(TmdbKind.tv, 1, added: DateTime(2026, 1, 1)));
    store.putInLibrary(
      entry(
        TmdbKind.movie,
        1,
        status: LibraryStatus.watchlist,
        added: DateTime(2026, 2, 1),
      ),
    );
    store.putInLibrary(entry(TmdbKind.tv, 2, added: DateTime(2026, 3, 1)));
    expect(store.library().map((e) => (e.kind, e.tmdbId)), [
      (TmdbKind.tv, 2),
      (TmdbKind.movie, 1),
      (TmdbKind.tv, 1),
    ]);
    expect(store.library(kind: TmdbKind.tv).length, 2);
    expect(
      store.library(status: LibraryStatus.watchlist).single.kind,
      TmdbKind.movie,
    );

    final e = store.libraryEntry(TmdbKind.tv, 1)!;
    store.putInLibrary(e.copyWith(status: LibraryStatus.stopped));
    expect(store.libraryEntry(TmdbKind.tv, 1)!.status, LibraryStatus.stopped);

    store.removeFromLibrary(TmdbKind.tv, 1);
    expect(store.libraryEntry(TmdbKind.tv, 1), isNull);
    expect(store.libraryEntry(TmdbKind.movie, 1), isNotNull);
  });

  test('a series description survives the cache', () {
    final show = TmdbShow.fromJson(_showJson());
    expect(show.seasons.map((s) => s.number), [0, 1, 2]);
    expect(show.episodes.map((e) => e.code), [
      'S01E01',
      'S01E02',
      'S01E03',
      'S02E01',
      'S02E02',
    ]);
    expect(show.episodes.first.airDate, DateTime(2008, 1, 21));
    store.cacheShow(show, language: 'fr', at: DateTime(2026, 12, 5));
    final cached = store.cachedShow(1396)!;
    expect(cached.fetchedAt, DateTime(2026, 12, 5));
    expect(cached.show.title, 'Breaking Bad');
    expect(cached.show.year, 2008);
    expect(
      cached.show.episodes.map((e) => (e.code, e.airDate, e.name)),
      show.episodes.map((e) => (e.code, e.airDate, e.name)),
    );
    expect(store.cachedShow(1), isNull);
  });

  test('a series read again from TMDB replaces the one kept', () {
    store.cacheShow(
      TmdbShow.fromJson(_showJson()),
      language: 'fr',
      at: DateTime(2026, 12, 5),
    );
    expect(store.cachedShow(1396)!.show.ended, isFalse);
    store.cacheShow(
      TmdbShow.fromJson(_showJson(status: 'Ended')),
      language: 'fr',
      at: DateTime(2026, 12, 6),
    );
    final cached = store.cachedShow(1396)!;
    expect(cached.show.ended, isTrue);
    expect(cached.fetchedAt, DateTime(2026, 12, 6));
  });

  test('progression: next episode, everything up to here, take back', () {
    final show = TmdbShow.fromJson(_showJson());
    var p = store.showProgress(show);
    expect((p.watched, p.aired, p.total), (0, 4, 5));
    expect(p.next!.code, 'S01E01');
    expect(p.nextAvailable(DateTime.now()), isTrue);
    expect(p.toWatch, 4);

    // « Tout jusqu'ici » on S02E01: the whole first season too.
    final s2e1 = show.episodes[3];
    expect(store.unwatchedUpTo(show, s2e1).map((e) => e.code), [
      'S01E01',
      'S01E02',
      'S01E03',
      'S02E01',
    ]);
    store.markEpisodes(show, store.unwatchedUpTo(show, s2e1), device: 'Tel');
    p = store.showProgress(show);
    expect(p.watched, 4);
    expect(p.next!.code, 'S02E02');
    expect(p.nextAvailable(DateTime.now()), isFalse); // Not aired yet.
    expect(p.toWatch, 0);
    expect(p.finished, isFalse);
    expect(
      store.watchHistory().map((e) => e.title),
      containsAll(['Breaking Bad · S01E01', 'Breaking Bad · S02E01']),
    );

    // Taken back: S01E02 is unwatched, but the next stays after S02E01.
    store.markEpisodes(show, [show.episodes[1]], device: 'Tel', watched: false);
    p = store.showProgress(show);
    expect(p.watched, 3);
    expect(p.next!.code, 'S02E02');
    expect(store.unwatchedUpTo(show, s2e1).map((e) => e.code), ['S01E02']);
  });

  test('episodes left to watch, from the furthest one watched', () {
    final show = TmdbShow.fromJson(_showJson());
    store.markEpisodes(show, [show.episodes[1]], device: 'TV');
    final p = store.showProgress(show);
    expect(p.next!.code, 'S01E03');
    expect(p.toWatch, 2); // S01E03 and S02E01; S02E02 is not out.
    expect(store.lastEpisodeWatches().keys, [1396]);
  });

  test('episodes marked on their air day, each its own', () {
    final show = TmdbShow.fromJson(_showJson());
    store.markEpisodes(
      show,
      show.episodes.take(2),
      device: 'Tel',
      onRelease: true,
    );
    final days = {for (final e in store.watchHistory()) e.title: e.at};
    expect(days['Breaking Bad · S01E01'], DateTime(2008, 1, 21, 12));
    expect(days['Breaking Bad · S01E02'], DateTime(2008, 1, 22, 12));
    final e1 = show.episodes.first;
    store.markEpisodes(show, [e1], device: 'Tel', at: DateTime(2020));
    expect(
      store.watchedDays(WatchTarget.episode(show.id, e1.season, e1.number)),
      [DateTime(2020), DateTime(2008, 1, 21, 12)],
    );
  });

  test('marked again on an older day after being taken back: watched', () {
    final show = TmdbShow.fromJson(_showJson());
    final e1 = show.episodes.first;
    final target = WatchTarget.episode(show.id, e1.season, e1.number);
    store.markEpisodes(show, [e1], device: 'Tel');
    store.markEpisodes(show, [e1], device: 'Tel', watched: false);
    store.markEpisodes(show, [e1], device: 'Tel', onRelease: true);
    expect(store.watchState(target), isTrue);
    store.markEpisodes(show, [e1], device: 'Tel', watched: false);
    store.markEpisodes(show, [e1], device: 'Tel', at: DateTime(2010));
    expect(store.watchState(target), isTrue);
  });

  test('an ended series, all watched, is finished', () {
    final show = TmdbShow.fromJson(_showJson(status: 'Ended'));
    expect(show.ended, isTrue);
    store.markEpisodes(show, show.episodes, device: 'TV');
    final p = store.showProgress(show);
    expect(p.next, isNull);
    expect(p.finished, isTrue);
  });

  test('a finished series watched again: the next one, then the end', () {
    final show = TmdbShow.fromJson(_showJson(status: 'Ended'));
    final aired = show.episodes.where((e) => e.airedBy(DateTime.now()));
    store.markEpisodes(show, aired, device: 'TV', at: DateTime(2026, 1, 1));
    expect(store.rewatchRound(show.id), isNull);
    expect(store.startRewatch(show), 2);
    expect(store.rewatchRound(show.id), 2);
    final now = DateTime.now();
    expect(store.rewatchNext(show, 2, now)!.code, 'S01E01');
    store.markEpisodes(
      show,
      [show.episodes.first],
      device: 'TV',
      at: DateTime(2026, 2, 1),
    );
    expect(store.rewatchNext(show, 2, now)!.code, 'S01E02');
    expect(
      store.episodeWatchCounts(show.id)[WatchTarget.episode(show.id, 1, 1)],
      2,
    );
    store.markEpisodes(
      show,
      aired.skip(1),
      device: 'TV',
      at: DateTime(2026, 3, 1),
    );
    // Every aired episode seen twice: the round is over.
    expect(store.rewatchNext(show, 2, now), isNull);
    store.setRewatchRound(show.id, null);
    expect(store.rewatchRound(show.id), isNull);
    // Once more: the third time (the episode yet to air does not count).
    expect(store.startRewatch(show), 3);
  });

  test('a rewatch stopped stays so, until an episode is seen again', () {
    final show = TmdbShow.fromJson(_showJson(status: 'Ended'));
    final now = DateTime.now();
    final aired = show.episodes.where((e) => e.airedBy(now)).toList();
    DateTime ago(int days) => now.subtract(Duration(days: days));
    String? next() => store.showProgress(show, rewatch: true).next?.code;
    store.markEpisodes(show, aired, device: 'TV', at: ago(100));
    store.startRewatch(show);
    store.markEpisodes(show, [aired.first], device: 'TV', at: ago(3));
    expect(next(), aired[1].code);
    store.setRewatchRound(show.id, null, at: ago(2));
    expect(store.rewatchRound(show.id), isNull);
    expect(next(), isNot(aired[1].code));

    store.markEpisodes(show, [aired.first], device: 'TV', at: ago(1));
    expect(next(), aired[1].code);
  });

  test('a series removed, then its history back: still being rewatched', () {
    final show = TmdbShow.fromJson(_showJson(status: 'Ended'));
    final now = DateTime.now();
    final aired = show.episodes.where((e) => e.airedBy(now)).toList();
    void history() {
      for (final (episodes, days) in [
        (aired, 100),
        ([aired.first], 2),
      ]) {
        store.markEpisodes(
          show,
          episodes,
          device: 'TV',
          at: now.subtract(Duration(days: days)),
        );
      }
    }

    history();
    store.deleteWatchesOf(TmdbKind.tv, show.id);
    history();
    expect(store.showProgress(show, rewatch: true).next?.code, aired[1].code);
  });

  test('movies seen come from the journal, taken back ones left out', () {
    final t = DateTime(2026, 12, 1);
    store.logWatch(
      const WatchTarget.movie(603),
      device: 'TV',
      title: 'Matrix',
      at: t,
    );
    store.logWatch(
      const WatchTarget.movie(603),
      device: 'TV',
      at: t.add(const Duration(days: 2)),
    );
    store.logWatch(
      const WatchTarget.movie(238),
      device: 'TV',
      title: 'Parrain',
      at: t,
    );
    store.logWatch(
      const WatchTarget.movie(238),
      device: 'TV',
      watched: false,
      at: t.add(const Duration(hours: 1)),
    );
    // An episode of a series with the same TMDB number is not a movie.
    store.logWatch(const WatchTarget.episode(603, 1, 1), device: 'TV');
    final seen = store.seenMovies();
    expect(seen.map((m) => (m.tmdbId, m.title, m.times)), [(603, 'Matrix', 2)]);
  });

  test('favorites: added, listed by kind, shared, taken away', () {
    store.setTrackerFavorite(
      TmdbKind.tv,
      1396,
      title: 'Breaking Bad',
      favorite: true,
      at: DateTime(2026, 1, 1),
    );
    store.setTrackerFavorite(
      TmdbKind.movie,
      603,
      title: 'Matrix',
      favorite: true,
    );
    expect(store.isTrackerFavorite(TmdbKind.tv, 1396), isTrue);
    expect(store.isTrackerFavorite(TmdbKind.movie, 1396), isFalse);
    expect(
      [for (final f in store.trackerFavorites()) f.title],
      ['Matrix', 'Breaking Bad'],
    );
    expect(store.trackerFavorites(kind: TmdbKind.tv).single.tmdbId, 1396);

    final other = CatalogStore.inMemory();
    addTearDown(other.close);
    final elements = store.syncElements().values;
    expect(elements.keys, contains('loved:["tv",1396]'));
    other.applySync(elements);
    expect(other.trackerFavorites().length, 2);
    other.applySync({'loved:["movie",603]': null});
    expect(other.isTrackerFavorite(TmdbKind.movie, 603), isFalse);

    store.setTrackerFavorite(TmdbKind.tv, 1396, title: '', favorite: false);
    expect(store.isTrackerFavorite(TmdbKind.tv, 1396), isFalse);
  });

  test('« Lire sur la TV » goes to the TV, then away', () {
    final tv = CatalogStore.inMemory();
    addTearDown(tv.close);
    expect(store.playRequest(), isNull);
    store.setPlayRequest(
      PlayRequest(
        kind: TmdbKind.tv,
        tmdbId: 1396,
        title: 'Breaking Bad · S01E02',
        at: DateTime(2026, 12, 8, 21),
        season: 1,
        episode: 2,
      ),
    );
    final elements = store.syncElements().values;
    expect(elements.keys, contains('play:[]'));
    tv.applySync(elements);
    final r = tv.playRequest()!;
    expect((r.kind, r.tmdbId, r.season, r.episode), (TmdbKind.tv, 1396, 1, 2));
    expect(r.title, 'Breaking Bad · S01E02');
    expect(r.at, DateTime(2026, 12, 8, 21));

    // Played on the TV: taken back everywhere.
    tv.setPlayRequest(null);
    expect(tv.syncElements().values.keys, isNot(contains('play:[]')));
    store.applySync({'play:[]': null});
    expect(store.playRequest(), isNull);
  });

  test('a series played goes to « Je regarde », unless given up', () {
    expect(
      store.followSeries(1396, title: 'Breaking Bad', poster: '/bb.jpg'),
      isTrue,
    );
    final added = store.libraryEntry(TmdbKind.tv, 1396)!;
    expect(added.status, LibraryStatus.following);
    expect(added.poster, '/bb.jpg');
    expect(store.followSeries(1396, title: 'Breaking Bad'), isFalse);

    store.putInLibrary(entry(TmdbKind.tv, 2, status: LibraryStatus.watchlist));
    expect(store.followSeries(2, title: 'Autre'), isTrue);
    final moved = store.libraryEntry(TmdbKind.tv, 2)!;
    expect(moved.status, LibraryStatus.following);
    expect(moved.title, 'Œuvre 2');
    expect(moved.addedAt, DateTime(2026, 12, 1));

    store.putInLibrary(entry(TmdbKind.tv, 3, status: LibraryStatus.stopped));
    expect(store.followSeries(3, title: 'Arrêtée'), isFalse);
    expect(store.libraryEntry(TmdbKind.tv, 3)!.status, LibraryStatus.stopped);
  });

  test('the library travels with the synchronisation', () {
    final other = CatalogStore.inMemory();
    addTearDown(other.close);
    store.putInLibrary(entry(TmdbKind.tv, 1396));
    final elements = store.syncElements().values;
    expect(elements.keys, contains('library:["tv",1396]'));
    expect(other.applySync(elements), elements.length);
    final copy = other.libraryEntry(TmdbKind.tv, 1396)!;
    expect(copy.title, 'Œuvre 1396');
    expect(copy.status, LibraryStatus.following);
    expect(copy.addedAt, DateTime(2026, 12, 1));
    other.applySync({'library:["tv",1396]': null});
    expect(other.libraryEntry(TmdbKind.tv, 1396), isNull);
  });

  test('the calendar lists the episodes of followed series by date', () {
    store.cacheShow(TmdbShow.fromJson(_showJson()), language: 'fr');
    store.putInLibrary(entry(TmdbKind.tv, 1396));
    store.logWatch(const WatchTarget.episode(1396, 1, 2), device: 'TV');
    final days = store.calendar(DateTime(2008, 1, 22), DateTime(2008, 1, 23));
    expect(days.map((c) => (c.episode.code, c.watched)), [
      ('S01E02', true),
      ('S01E03', false),
    ]);
    expect(
      store.calendar(DateTime(2998), DateTime(3000)).single.episode.code,
      'S02E02',
    );
    // Not followed (to watch, given up): not in the calendar.
    store.putInLibrary(
      entry(TmdbKind.tv, 1396, status: LibraryStatus.watchlist),
    );
    expect(store.calendar(DateTime(2000), DateTime(3000)), isEmpty);
  });

  test('the client reads a series with all its seasons', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final appended = <String?>[];
    server.listen((request) async {
      final q = request.uri.queryParameters;
      appended.add(q['append_to_response']);
      final full = _showJson();
      final body = q['append_to_response'] == null
          ? {
              for (final e in full.entries)
                if (!e.key.startsWith('season/')) e.key: e.value,
            }
          : {
              for (final part in q['append_to_response']!.split(','))
                part: full[part],
            };
      request.response
        ..headers.contentType = ContentType.json
        ..write(jsonEncode(body));
      await request.response.close();
    });
    final client = TmdbClient(
      '0123456789abcdef0123456789abcdef',
      baseUrl: Uri.parse('http://127.0.0.1:${server.port}/3'),
    );
    addTearDown(client.close);
    final show = (await client.show(1396))!;
    expect(appended, [null, 'season/0,season/1,season/2']);
    expect(show.episodes.length, 5);
    expect(show.seasons.first.episodes.single.name, 'Bonus');
  });
}
