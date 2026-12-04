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
    ),
    (
      kind: 'movie',
      id: 27205,
      year: 2010,
      original: 'Inception',
      titles: {'fr': 'Inception', 'en': 'Inception'},
      popularity: 80.0,
    ),
    (
      kind: 'movie',
      id: 999,
      year: 1995,
      original: 'Inception',
      titles: {'fr': 'Inception', 'en': 'Inception'},
      popularity: 1.0,
    ),
    (
      kind: 'tv',
      id: 1396,
      year: 2008,
      original: 'Breaking Bad',
      titles: {'fr': 'Breaking Bad', 'en': 'Breaking Bad'},
      popularity: 70.0,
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
    expect(m.pending(), hasLength(6));
    expect(await m.run(), 5);
    expect(progress.last.done, 6);
    expect(progress.last.matched, 5);

    // Le Parrain, The Godfather and Der Pate are one work.
    final works = store.itemsByIds(store.workIds(sourceId, ContentKind.movie));
    expect(works.map((w) => w.originalTitle), [
      'The Godfather',
      'Inception',
      'Film Inconnu',
    ]);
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
    expect(works[2].tmdb, isNull);
    expect(works[2].originalTitle, 'Film Inconnu');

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
}
