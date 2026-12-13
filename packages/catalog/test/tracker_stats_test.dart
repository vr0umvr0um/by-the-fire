import 'dart:convert';
import 'dart:io';

import 'package:btf_catalog/btf_catalog.dart';
import 'package:test/test.dart';

/// An ended series of three episodes: 50 minutes, except the last.
TmdbShow _show() => TmdbShow.fromJson({
  'id': 1,
  'name': 'Mini',
  'first_air_date': '2025-01-01',
  'status': 'Ended',
  'seasons': [
    {'season_number': 1},
  ],
  'season/1': {
    'season_number': 1,
    'episodes': [
      for (final n in [1, 2, 3])
        {
          'episode_number': n,
          'air_date': '2025-01-0$n',
          if (n < 3) 'runtime': 50,
        },
    ],
  },
});

void main() {
  late CatalogStore store;

  setUp(() => store = CatalogStore.inMemory());
  tearDown(() => store.close());

  void watch(WatchTarget t, DateTime at, {bool watched = true}) =>
      store.logWatch(
        t,
        device: 'TV',
        at: at,
        watched: watched,
        title: t.isEpisode ? 'Mini · S01E0${t.episode}' : null,
      );

  test('statistics: counts, time, months, genres, series', () {
    final now = DateTime(2026, 12, 5);
    store.cacheShow(_show(), language: 'fr');
    store.putInLibrary(
      LibraryEntry(
        kind: TmdbKind.tv,
        tmdbId: 1,
        status: LibraryStatus.following,
        title: 'Mini',
        addedAt: DateTime(2026),
      ),
    );
    for (final n in [1, 2, 3]) {
      watch(WatchTarget.episode(1, 1, n), DateTime(2026, 11, n));
    }
    // A movie watched twice, a third time taken back.
    watch(const WatchTarget.movie(603), DateTime(2026, 12, 1));
    watch(const WatchTarget.movie(603), DateTime(2026, 12, 2));
    watch(const WatchTarget.movie(603), DateTime(2026, 12, 3));
    watch(const WatchTarget.movie(603), DateTime(2026, 12, 4), watched: false);
    // Another movie long ago, TMDB never asked.
    watch(const WatchTarget.movie(238), DateTime(2001, 1, 1));

    expect(store.missingFacts().toSet(), {
      (TmdbKind.tv, 1),
      (TmdbKind.movie, 603),
      (TmdbKind.movie, 238),
    });
    store.cacheFacts(
      TmdbKind.movie,
      603,
      const TmdbFacts(runtime: 136, genres: ['Action', 'Science-Fiction']),
    );
    store.cacheFacts(
      TmdbKind.tv,
      1,
      const TmdbFacts(runtime: 45, genres: ['Drame']),
    );
    expect(store.missingFacts(), [(TmdbKind.movie, 238)]);

    final s = store.trackerStats(now: now);
    expect(s.episodes, 3);
    expect(s.movies, 3);
    // Episodes: 50 + 50 + 45 (the series' time); movies 136 × 2 + 105.
    expect(s.minutes, 50 + 50 + 45 + 136 * 2 + movieGuess);
    expect(s.knownMinutes, 50 + 50 + 45 + 136 * 2);
    expect(s.months, hasLength(12));
    expect(s.months.first.month, DateTime(2026, 1));
    expect(s.months.last.month, DateTime(2026, 12));
    expect(s.months[10].episodes, 3);
    expect(s.months[10].minutes, 145);
    expect(s.months[11].movies, 2);
    expect(s.genres.first, ('Action', 272));
    expect(s.genres.last, ('Drame', 145));
    expect(s.seriesStarted, 1);
    expect(s.seriesFollowing, 1);
    expect(s.seriesFinished, 1);
    expect(s.topSeries, [('Mini', 3)]);
  });

  test('films seen by decade of release, those with a year', () {
    for (final (id, year) in [
      (603, 1999),
      (238, 1972),
      (11, 1977),
      (5, null),
    ]) {
      store.putInLibrary(
        LibraryEntry(
          kind: TmdbKind.movie,
          tmdbId: id,
          status: LibraryStatus.watchlist,
          title: 'Film $id',
          year: year,
          addedAt: DateTime(2026),
        ),
      );
      watch(WatchTarget.movie(id), DateTime(2026, 12, 1));
    }
    // Seen twice: one film all the same.
    watch(const WatchTarget.movie(603), DateTime(2026, 12, 2));
    // Not in the library: no year.
    watch(const WatchTarget.movie(77), DateTime(2026, 12, 2));
    expect(store.trackerStats(now: DateTime(2026, 12, 5)).filmsByDecade, [
      (1970, 2),
      (1990, 1),
    ]);
  });

  test('« Mon année »: one year only, its best month, its films', () {
    store.cacheShow(_show(), language: 'fr');
    for (final n in [1, 2]) {
      watch(WatchTarget.episode(1, 1, n), DateTime(2025, 3, n));
    }
    watch(WatchTarget.episode(1, 1, 3), DateTime(2026, 2, 1));
    store.logWatch(
      const WatchTarget.movie(603),
      device: 'TV',
      at: DateTime(2025, 6, 1),
      title: 'Matrix',
    );
    store.logWatch(
      const WatchTarget.movie(238),
      device: 'TV',
      at: DateTime(2025, 5, 1),
      title: 'Le Parrain',
    );
    store.logWatch(
      const WatchTarget.movie(11),
      device: 'TV',
      at: DateTime(2025, 4, 1),
      title: 'Star Wars',
    );
    store.logWatch(
      const WatchTarget.movie(603),
      device: 'TV',
      at: DateTime(2025, 6, 2),
      title: 'Matrix',
    );
    store.setRating(TmdbKind.movie, 603, 9);

    expect(store.watchYears(), [2026, 2025]);
    final y = store.trackerStats(year: 2025);
    expect(y.episodes, 2);
    expect(y.movies, 4);
    expect(y.months.first.month, DateTime(2025, 1));
    expect(y.months.last.month, DateTime(2025, 12));
    expect(y.bestMonth!.month, DateTime(2025, 6)); // Matrix twice
    expect(y.activeDays, 6);
    // The rated one first, then in the order they were seen.
    expect(y.films, [('Matrix', 9), ('Star Wars', null), ('Le Parrain', null)]);
    expect(store.trackerStats(year: 2024).isEmpty, isTrue);
    expect(store.trackerStats(year: 2024).bestMonth, isNull);
    final june = store.trackerStats(since: DateTime(2025, 6, 1));
    expect(june.movies + june.episodes, lessThan(y.movies + y.episodes));
    expect(store.trackerStats(since: DateTime(2100)).isEmpty, isTrue);
  });

  test('series finished in the year, streak, days of the week, hours', () {
    store.cacheShow(_show(), language: 'fr');
    store.putInLibrary(
      LibraryEntry(
        kind: TmdbKind.tv,
        tmdbId: 1,
        status: LibraryStatus.following,
        title: 'Mini',
        addedAt: DateTime(2025),
      ),
    );
    // Monday 3, Tuesday 4, Wednesday 5 March 2025, then Saturday 8.
    watch(WatchTarget.episode(1, 1, 1), DateTime(2025, 3, 3, 21));
    watch(WatchTarget.episode(1, 1, 2), DateTime(2025, 3, 4, 21));
    watch(WatchTarget.episode(1, 1, 3), DateTime(2025, 3, 5, 22));
    store.logWatch(
      const WatchTarget.movie(603),
      device: 'TV',
      at: DateTime(2025, 3, 8, 15),
      title: 'Matrix',
    );
    final y = store.trackerStats(year: 2025);
    expect(y.finishedSeries, ['Mini']);
    expect(store.trackerStats(year: 2026).finishedSeries, isEmpty);
    expect(y.longestStreak, 3);
    expect(y.byWeekday[DateTime.monday - 1], 50);
    expect(y.byWeekday[DateTime.saturday - 1], movieGuess);
    expect(y.byWeekday[DateTime.sunday - 1], 0);
    expect(y.byHour[21], 100);
    expect(y.byHour[15], movieGuess);
  });

  test('imported works get their poster from the facts', () {
    // As a WeTrakr import leaves them: no poster.
    store.putInLibrary(
      LibraryEntry(
        kind: TmdbKind.movie,
        tmdbId: 680,
        status: LibraryStatus.watchlist,
        title: 'Pulp Fiction',
        addedAt: DateTime(2026),
      ),
    );
    store.putInLibrary(
      LibraryEntry(
        kind: TmdbKind.tv,
        tmdbId: 1,
        status: LibraryStatus.following,
        title: 'Mini',
        poster: '/own.jpg',
        addedAt: DateTime(2026),
      ),
    );
    // A movie only in the journal.
    watch(const WatchTarget.movie(603), DateTime(2026, 12, 1));
    expect(store.missingFacts().toSet(), {
      (TmdbKind.movie, 680),
      (TmdbKind.tv, 1),
      (TmdbKind.movie, 603),
    });
    expect(store.posterOf(TmdbKind.movie, 603), isNull);

    store.cacheFacts(TmdbKind.movie, 680, const TmdbFacts(poster: '/pulp.jpg'));
    store.cacheFacts(TmdbKind.tv, 1, const TmdbFacts(poster: '/tmdb.jpg'));
    store.cacheFacts(
      TmdbKind.movie,
      603,
      const TmdbFacts(poster: '/matrix.jpg'),
    );
    expect(store.missingFacts(), isEmpty);
    expect(store.libraryEntry(TmdbKind.movie, 680)!.poster, '/pulp.jpg');
    // A poster already there stays.
    expect(store.libraryEntry(TmdbKind.tv, 1)!.poster, '/own.jpg');
    expect(store.posterOf(TmdbKind.tv, 1), '/own.jpg');
    expect(store.posterOf(TmdbKind.movie, 603), '/matrix.jpg');
    expect(store.cachedFacts(TmdbKind.movie, 603)!.poster, '/matrix.jpg');
  });

  test('the actors seen the most: works, not watches; two at least', () {
    const keanu = TmdbCastMember(
      id: 6384,
      name: 'Keanu Reeves',
      photo: '/k.jpg',
    );
    const laurence = TmdbCastMember(id: 2975, name: 'Laurence Fishburne');
    const carrie = TmdbCastMember(id: 530, name: 'Carrie-Anne Moss');
    store.cacheFacts(
      TmdbKind.movie,
      603,
      const TmdbFacts(cast: [keanu, laurence, carrie]),
    );
    store.cacheFacts(TmdbKind.movie, 604, const TmdbFacts(cast: [keanu]));
    store.cacheFacts(TmdbKind.tv, 1, const TmdbFacts(cast: [keanu, laurence]));
    watch(const WatchTarget.movie(603), DateTime(2026, 1, 1));
    watch(const WatchTarget.movie(603), DateTime(2026, 2, 1));
    watch(const WatchTarget.movie(604), DateTime(2026, 3, 1));
    for (final n in [1, 2]) {
      watch(WatchTarget.episode(1, 1, n), DateTime(2026, 4, n));
    }
    final top = store.trackerStats(now: DateTime(2026, 12, 5)).topActors;
    expect(top.map((a) => (a.id, a.name, a.photo, a.works)), [
      (6384, 'Keanu Reeves', '/k.jpg', 3),
      (2975, 'Laurence Fishburne', null, 2),
    ]);
  });

  test('facts read before the cast was kept are read again', () {
    watch(const WatchTarget.movie(603), DateTime(2026, 1, 1));
    store.db.execute(
      "INSERT INTO tmdb_facts (kind, tmdb_id, runtime, genres, fetched_at) "
      "VALUES ('movie', 603, 136, '[]', 0)",
    );
    expect(store.cachedFacts(TmdbKind.movie, 603)!.runtime, 136);
    expect(store.missingFacts(), [(TmdbKind.movie, 603)]);
    store.cacheFacts(TmdbKind.movie, 603, const TmdbFacts(runtime: 136));
    expect(store.missingFacts(), isEmpty);
  });

  test('no journal, no statistics', () {
    final s = store.trackerStats();
    expect(s.isEmpty, isTrue);
    expect(s.knownShare, 1);
  });

  test('the client reads running times and genres', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      final path = request.uri.path;
      final body = path.endsWith('/movie/603')
          ? {
              'runtime': 136,
              'genres': [
                {'id': 28, 'name': 'Action'},
              ],
              'poster_path': '/matrix.jpg',
              'credits': {
                'cast': [
                  {
                    'id': 6384,
                    'name': 'Keanu Reeves',
                    'profile_path': '/k.jpg',
                  },
                ],
              },
            }
          : path.endsWith('/tv/1')
          ? {
              'episode_run_time': [45, 50],
              'genres': [
                {'id': 18, 'name': 'Drame'},
              ],
              'aggregate_credits': {
                'cast': [
                  {'id': 17419, 'name': 'Bryan Cranston'},
                ],
              },
            }
          : null;
      request.response.statusCode = body == null ? 404 : 200;
      request.response
        ..headers.contentType = ContentType.json
        ..write(jsonEncode(body ?? {'status_code': 34}));
      await request.response.close();
    });
    final client = TmdbClient(
      '0123456789abcdef0123456789abcdef',
      baseUrl: Uri.parse('http://127.0.0.1:${server.port}/3'),
    );
    addTearDown(client.close);
    final movie = (await client.facts(TmdbKind.movie, 603))!;
    expect(movie.runtime, 136);
    expect(movie.genres, ['Action']);
    expect(movie.poster, '/matrix.jpg');
    expect(movie.cast.single.id, 6384);
    expect(movie.cast.single.photo, '/k.jpg');
    final tv = (await client.facts(TmdbKind.tv, 1))!;
    expect(tv.runtime, 45);
    expect(tv.poster, isNull);
    expect(tv.genres, ['Drame']);
    expect(tv.cast.single.name, 'Bryan Cranston');
    final unknown = (await client.facts(TmdbKind.movie, 9))!;
    expect(unknown.runtime, isNull);
  });
}
