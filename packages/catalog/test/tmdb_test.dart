import 'dart:convert';
import 'dart:io';

import 'package:btf_catalog/btf_catalog.dart';
import 'package:test/test.dart';

/// A tiny TMDB: a few works with their titles per language.
class FakeTmdb {
  FakeTmdb._(this._server) {
    _server.listen(_handle);
  }

  static Future<FakeTmdb> start() async =>
      FakeTmdb._(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));

  final HttpServer _server;
  static const key = '0123456789abcdef0123456789abcdef';
  int requests = 0;

  Uri get url => Uri.parse('http://127.0.0.1:${_server.port}/3');

  static const _works = [
    (
      kind: 'movie',
      id: 238,
      year: 1972,
      original: 'The Godfather',
      titles: {'fr': 'Le Parrain', 'en': 'The Godfather', 'de': 'Der Pate'},
      popularity: 90.0,
      lang: 'en',
    ),
    (
      kind: 'movie',
      id: 27205,
      year: 2010,
      original: 'Inception',
      titles: {'fr': 'Inception', 'en': 'Inception'},
      popularity: 80.0,
      lang: 'en',
    ),
    (
      kind: 'movie',
      id: 999,
      year: 1995,
      original: 'Inception',
      titles: {'fr': 'Inception', 'en': 'Inception'},
      popularity: 1.0,
      lang: 'en',
    ),
    (
      kind: 'tv',
      id: 1396,
      year: 2008,
      original: 'Breaking Bad',
      titles: {'fr': 'Breaking Bad', 'en': 'Breaking Bad'},
      popularity: 70.0,
      lang: 'en',
    ),
    (
      kind: 'movie',
      id: 129,
      year: 2001,
      original: '千と千尋の神隠し',
      titles: {'fr': 'Le Voyage de Chihiro', 'en': 'Spirited Away'},
      popularity: 60.0,
      lang: 'ja',
    ),
  ];

  Future<void> _handle(HttpRequest request) async {
    requests++;
    final q = request.uri.queryParameters;
    final segments = request.uri.pathSegments.skip(1).toList();
    final response = request.response..headers.contentType = ContentType.json;
    if (q['api_key'] != key) {
      response.statusCode = 401;
      response.write('{"status_message":"Invalid API key"}');
      await response.close();
      return;
    }
    final language = (q['language'] ?? 'en').substring(0, 2);
    Map<String, Object?> json(dynamic w) {
      final title = (w.titles as Map<String, String>)[language] ?? w.original;
      final movie = w.kind == 'movie';
      return {
        'id': w.id,
        movie ? 'title' : 'name': title,
        movie ? 'original_title' : 'original_name': w.original,
        movie ? 'release_date' : 'first_air_date': '${w.year}-05-01',
        'poster_path': '/${w.id}-$language.jpg',
        'overview': 'Résumé $language',
        'vote_average': 8.5,
        'popularity': w.popularity,
        'original_language': w.lang,
      };
    }

    if (segments.first == 'search') {
      final kind = segments[1];
      final query = q['query']!.toLowerCase();
      final year = int.tryParse(q['year'] ?? q['first_air_date_year'] ?? '');
      final results = [
        for (final w in _works)
          if (w.kind == kind &&
              (year == null || w.year == year) &&
              [
                w.original,
                ...w.titles.values,
              ].any((t) => t.toLowerCase().contains(query)))
            json(w),
      ];
      response.write(jsonEncode({'results': results}));
    } else if (segments.length == 4 && segments[2] == 'season') {
      // Breaking Bad, season 1: a translated episode and an untranslated one.
      if (segments[1] != '1396' || segments[3] != '1') {
        response.statusCode = 404;
      } else {
        response.write(
          jsonEncode({
            'episodes': [
              {
                'episode_number': 1,
                'name': language == 'fr' ? 'Chute libre' : 'Pilot',
                'overview': 'Résumé $language',
                'still_path': '/e1.jpg',
              },
              {'episode_number': 2, 'name': 'Épisode 2', 'overview': ''},
            ],
          }),
        );
      }
    } else if (segments.first == 'movie' || segments.first == 'tv') {
      final id = int.parse(segments[1]);
      final w = _works.where((w) => w.id == id).firstOrNull;
      if (w == null) {
        response.statusCode = 404;
      } else {
        response.write(jsonEncode(json(w)));
      }
    } else {
      response.write('{}');
    }
    await response.close();
  }

  Future<void> close() => _server.close(force: true);
}

void main() {
  test('the series genres TMDB leaves in English are said in French', () {
    expect(
      [
        'Kids',
        'Reality',
        'Soap',
        'War & Politics',
        'Action & Adventure',
        'News',
        'Talk',
        'Drame',
      ].map(frenchGenre),
      [
        'Enfants',
        'Téléréalité',
        'Feuilleton',
        'Guerre & Politique',
        'Action & Aventure',
        'Actualités',
        'Talk-show',
        'Drame',
      ],
    );
  });

  test('a search result keeps its genres', () {
    final work = TmdbCandidate.fromJson(TmdbKind.movie, {
      'id': 603,
      'title': 'Matrix',
      'release_date': '1999-03-31',
      'genre_ids': [28, 878, 'x'],
    });
    expect(work.genreIds, [28, 878]);
    expect(work.withEnglishTitle('The Matrix').genreIds, [28, 878]);
    expect(work.released, DateTime(1999, 3, 31));
    expect(work.withEnglishTitle('The Matrix').released, DateTime(1999, 3, 31));
    expect(
      TmdbCandidate.fromJson(TmdbKind.tv, {'id': 1, 'name': 'A'}).genreIds,
      isEmpty,
    );
  });

  test('a person: their works once each, guest appearances left out', () {
    final sheet = TmdbPersonSheet.fromJson({
      'id': 17419,
      'name': 'Bryan Cranston',
      'profile_path': '/p.jpg',
      'biography': '  ',
      'combined_credits': {
        'cast': [
          {
            'media_type': 'tv',
            'id': 1396,
            'name': 'Breaking Bad',
            'original_name': 'Breaking Bad',
            'character': 'Walter White',
            'popularity': 70,
          },
          {
            'media_type': 'tv',
            'id': 1396,
            'name': 'Breaking Bad',
            'character': 'Walter White (voice)',
          },
          {
            'media_type': 'tv',
            'id': 22987,
            'name': 'Late Show',
            'character': 'Self - Guest',
            'popularity': 99,
          },
          {
            'media_type': 'movie',
            'id': 1,
            'title': 'Godzilla',
            'original_title': 'Godzilla',
            'character': 'Joe Brody',
            'popularity': 20,
          },
        ],
        'crew': [
          {
            'media_type': 'tv',
            'id': 2,
            'name': 'Mon épisode',
            'job': 'Director',
            'popularity': 5,
          },
          {'media_type': 'movie', 'id': 3, 'title': 'X', 'job': 'Producer'},
        ],
      },
    });
    expect(sheet.person.name, 'Bryan Cranston');
    expect(sheet.person.photoUrl, 'https://image.tmdb.org/t/p/w185/p.jpg');
    expect(sheet.biography, isNull);
    expect(
      [for (final c in sheet.credits) (c.work.title, c.role)],
      [
        ('Breaking Bad', 'Walter White'),
        ('Godzilla', 'Joe Brody'),
        ('Mon épisode', 'Réalisation'),
      ],
    );
    expect(sheet.credits.first.kind, TmdbKind.tv);
    expect([for (final c in sheet.credits) c.crew], [false, false, true]);
  });

  test('the sheet of a work: backdrop, cast and the best trailer', () {
    final sheet = TmdbSheet.fromJson(TmdbKind.tv, {
      'backdrop_path': '/b.jpg',
      'episode_run_time': [47],
      'genres': [
        {'id': 1, 'name': 'Drame'},
      ],
      'credits': {
        'cast': [
          {'name': 'Bryan Cranston', 'character': 'Walter White'},
          {'character': 'sans nom'},
        ],
      },
      'videos': {
        'results': [
          {'site': 'YouTube', 'key': 'tease', 'type': 'Teaser'},
          {'site': 'Vimeo', 'key': 'v', 'type': 'Trailer'},
          {'site': 'YouTube', 'key': 'fan', 'type': 'Trailer'},
          {
            'site': 'YouTube',
            'key': 'off',
            'type': 'Trailer',
            'official': true,
          },
          {'site': 'YouTube', 'key': 'bts', 'type': 'Featurette'},
        ],
      },
    });
    expect(sheet.backdropUrl, 'https://image.tmdb.org/t/p/w780/b.jpg');
    expect(sheet.runtime, 47);
    expect(sheet.genres, ['Drame']);
    expect(sheet.cast.single.character, 'Walter White');
    expect(sheet.trailer, 'off');
    expect(sheet.trailerUrl.toString(), 'https://www.youtube.com/watch?v=off');
    // Only a making-of: no trailer.
    expect(
      TmdbSheet.fromJson(TmdbKind.movie, {
        'videos': {
          'results': [
            {'site': 'YouTube', 'key': 'bts', 'type': 'Featurette'},
          ],
        },
      }).trailer,
      isNull,
    );
  });

  test('the sheet: TMDB rating, release, makers, channel, saga, age', () {
    final movie = TmdbSheet.fromJson(TmdbKind.movie, {
      'vote_average': 8.43,
      'vote_count': 1200,
      'release_date': '2021-09-15',
      'belongs_to_collection': {'id': 726871, 'name': 'Dune - Saga'},
      'credits': {
        'crew': [
          {'id': 137427, 'name': 'Denis Villeneuve', 'job': 'Director'},
          {'id': 1, 'name': 'Quelqu’un', 'job': 'Producer'},
        ],
      },
      'release_dates': {
        'results': [
          {
            'iso_3166_1': 'US',
            'release_dates': [
              {'certification': 'PG-13'},
            ],
          },
          {
            'iso_3166_1': 'FR',
            'release_dates': [
              {'certification': ''},
              {'certification': '12'},
            ],
          },
        ],
      },
    });
    expect(movie.voteAverage, 8.43);
    expect(movie.voteCount, 1200);
    expect(movie.released, DateTime(2021, 9, 15));
    expect(movie.makers.single.name, 'Denis Villeneuve');
    expect(movie.makers.single.id, 137427);
    expect(movie.collection, (id: 726871, name: 'Dune - Saga'));
    expect(movie.certification, '12');
    expect(movie.networks, isEmpty);

    final show = TmdbSheet.fromJson(TmdbKind.tv, {
      'first_air_date': '2021-04-29',
      'created_by': [
        {'id': 5, 'name': 'Alice Chegaray-Breugnot'},
      ],
      'networks': [
        {'name': 'TF1'},
      ],
      'content_ratings': {
        'results': [
          {'iso_3166_1': 'US', 'rating': 'TV-14'},
        ],
      },
    });
    expect(show.released, DateTime(2021, 4, 29));
    expect(show.makers.single.name, 'Alice Chegaray-Breugnot');
    expect(show.networks, ['TF1']);
    // No French rating: the American one.
    expect(show.certification, 'TV-14');
    expect(show.voteCount, isNull);
  });

  late FakeTmdb tmdb;
  late CatalogStore store;
  late int sourceId;
  late Directory dir;

  setUp(() async {
    tmdb = await FakeTmdb.start();
    store = CatalogStore.inMemory();
    sourceId = store.addSource(kind: SourceKind.m3u, name: 'T', url: 'x');
    dir = await Directory.systemTemp.createTemp('btf');
    final file = File('${dir.path}/list.m3u');
    await file.writeAsString(
      [
        '#EXTM3U',
        '#EXTINF:-1 group-title="FR| FILMS",FR| Le Parrain (1972)',
        'http://x/movie/1.mkv',
        '#EXTINF:-1 group-title="EN| MOVIES",EN| The Godfather (1972) 4K',
        'http://x/movie/2.mkv',
        '#EXTINF:-1 group-title="DE| FILME",DE| Der Pate (1972)',
        'http://x/movie/3.mkv',
        '#EXTINF:-1 group-title="FR| FILMS",FR| Inception (2010)',
        'http://x/movie/4.mkv',
        '#EXTINF:-1 group-title="FR| FILMS",FR| Le Voyage de Chihiro (2001)',
        'http://x/movie/8.mkv',
        '#EXTINF:-1 group-title="FR| FILMS",FR| Film Inconnu (2001)',
        'http://x/movie/5.mkv',
        '#EXTINF:-1 group-title="FR| SERIES",FR| Breaking Bad S01E01',
        'http://x/series/6.mkv',
      ].join('\n'),
    );
    await M3uImporter(
      store: store,
      sourceId: sourceId,
      location: file.path,
    ).run();
  });

  tearDown(() async {
    store.close();
    await tmdb.close();
    await dir.delete(recursive: true);
  });

  TmdbMatcher matcher([String key = FakeTmdb.key]) => TmdbMatcher(
    store: store,
    client: TmdbClient(key, baseUrl: tmdb.url, language: 'fr'),
    requestsPerSecond: 1000,
  );

  test('matches movies and series, merges translated titles', () async {
    final progress = <TmdbMatchProgress>[];
    final m = TmdbMatcher(
      store: store,
      client: TmdbClient(FakeTmdb.key, baseUrl: tmdb.url, language: 'fr'),
      requestsPerSecond: 1000,
      onProgress: progress.add,
    );
    expect(m.pending(), hasLength(7));
    expect(await m.run(), 6);
    expect(progress.last.done, 7);
    expect(progress.last.matched, 6);

    // Le Parrain, The Godfather and Der Pate are one work.
    final works = store.itemsByIds(store.workIds(sourceId, ContentKind.movie));
    // A Japanese film shows its English title, not the Japanese one.
    expect(works.map((w) => w.originalTitle), [
      'The Godfather',
      'Inception',
      'Spirited Away',
      'Film Inconnu',
    ]);
    expect(works[2].tmdb!.originalLanguage, 'ja');
    final godfather = works.first;
    expect(godfather.tmdb!.id, 238);
    expect(godfather.tmdb!.title, 'Le Parrain');
    expect(godfather.poster, 'https://image.tmdb.org/t/p/w342/238-fr.jpg');
    expect(godfather.tmdb!.overview, 'Résumé fr');
    expect(
      store.versions(sourceId, ContentKind.movie, godfather.groupKey),
      hasLength(3),
    );
    // Inception (2010), not the unpopular 1995 namesake.
    expect(works[1].tmdb!.id, 27205);
    // No match: provider title and poster stay.
    expect(works[3].tmdb, isNull);
    expect(works[3].originalTitle, 'Film Inconnu');
    expect(store.search('chihiro').single.originalTitle, 'Spirited Away');

    final series = store.itemsByIds(
      store.workIds(sourceId, ContentKind.episode),
    );
    expect(series.single.tmdb!.id, 1396);

    final results = store.search('parrain');
    expect(results, hasLength(1));
    expect(results.single.originalTitle, 'The Godfather');
    final all = store.search('god');
    expect(all.single.versions, hasLength(3));
  });

  test('found by its German title, a film is described in French', () async {
    store.db.execute(
      "DELETE FROM items WHERE external_id <> 'http://x/movie/3.mkv'",
    );
    await matcher().run();
    TmdbInfo pate() => store
        .itemsByIds(store.workIds(sourceId, ContentKind.movie))
        .single
        .tmdb!;
    expect(pate().id, 238);
    expect(pate().title, 'Le Parrain');
    expect(pate().overview, 'Résumé fr');

    // Kept in German by an earlier version: put right, once.
    store.db.execute(
      "UPDATE tmdb_matches SET title = 'Der Pate', overview = 'Résumé de'",
    );
    store.setSetting('tmdb.ownLanguage', null);
    await matcher().run();
    expect(pate().title, 'Le Parrain');
    expect(pate().overview, 'Résumé fr');
    final before = tmdb.requests;
    await matcher().run();
    expect(tmdb.requests, before);
  });

  test('older matches get their language and English title once', () async {
    await matcher().run();
    store.db.execute(
      'UPDATE tmdb_matches SET original_language = NULL, english_title = NULL',
    );
    final m = matcher();
    expect(m.pendingLanguages(), hasLength(4));
    await m.run();
    expect(m.pendingLanguages(), isEmpty);
    final chihiro = store
        .itemsByIds(store.workIds(sourceId, ContentKind.movie))
        .firstWhere((w) => w.tmdb?.id == 129);
    expect(chihiro.originalTitle, 'Spirited Away');
  });

  test('older matches are looked up once more for their genres', () async {
    await matcher().run();
    final found = store.db
        .select('SELECT COUNT(*) FROM tmdb_matches WHERE tmdb_id IS NOT NULL')
        .first
        .columnAt(0);
    store.db.execute('UPDATE tmdb_matches SET genre_ids = NULL');
    expect(matcher().pending(), hasLength(found));
    await matcher().run();
    expect(matcher().pending(), isEmpty);
    expect(
      store.db
          .select('SELECT COUNT(*) FROM tmdb_matches WHERE tmdb_id IS NOT NULL')
          .first
          .columnAt(0),
      found,
    );
  });

  test('a second run only asks for what is new', () async {
    await matcher().run();
    final before = tmdb.requests;
    expect(matcher().pending(), isEmpty);
    expect(await matcher().run(), 0);
    expect(tmdb.requests, before);
  });

  test('a refused key stops the run and saves nothing', () async {
    await expectLater(
      matcher('bad').run(),
      throwsA(isA<TmdbException>().having((e) => e.isAuthError, 'auth', true)),
    );
    expect(
      store.db.select('SELECT COUNT(*) AS n FROM tmdb_matches').first['n'],
      0,
    );
    await expectLater(
      TmdbClient('bad', baseUrl: tmdb.url).check(),
      throwsA(isA<TmdbException>()),
    );
  });

  test('pick is strict about titles and years', () {
    TmdbCandidate c(String title, int year, {double pop = 1}) => TmdbCandidate(
      id: year,
      title: title,
      originalTitle: title,
      year: year,
      popularity: pop,
    );
    expect(TmdbMatcher.pick([c('Dune', 1984)], 'Dune', 2021), isNull);
    expect(
      TmdbMatcher.pick([c('Dune', 1984), c('Dune', 2021)], 'Dune', 2021)?.id,
      2021,
    );
    expect(TmdbMatcher.pick([c('Dune', 2020)], 'Dune', 2021)?.id, 2020);
    expect(
      TmdbMatcher.pick(
        [c('Alien', 1979, pop: 2), c('Alien', 1979)],
        'Alien',
        null,
      )?.popularity,
      2,
    );
    expect(TmdbMatcher.pick([c('Aliens', 1986)], 'Alien', null), isNull);
    // Same year, a shared word, very few results: accepted.
    expect(
      TmdbMatcher.pick(
        [c('Mission: Impossible - Fallout', 2018)],
        'Mission Impossible 6 Fallout',
        2018,
      )?.id,
      2018,
    );
  });

  test('episodes of a season, in the language asked', () async {
    final tmdb = await FakeTmdb.start();
    addTearDown(tmdb.close);
    final client = TmdbClient(FakeTmdb.key, baseUrl: tmdb.url, language: 'fr');
    addTearDown(client.close);
    final episodes = await client.season(1396, 1);
    expect(episodes[1]!.name, 'Chute libre');
    expect(episodes[1]!.overview, 'Résumé fr');
    expect(episodes[1]!.stillUrl, 'https://image.tmdb.org/t/p/w300/e1.jpg');
    // "Épisode 2": TMDB has no title in French for it.
    expect(episodes[2]!.name, isNull);
    expect(episodes[2]!.overview, isNull);
    expect(await client.season(1396, 9), isEmpty);
  });
}
