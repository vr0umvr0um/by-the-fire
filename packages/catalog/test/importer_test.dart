import 'dart:io';

import 'package:btf_catalog/btf_catalog.dart';
import 'package:test/test.dart';

import 'support/fake_xtream.dart';

void main() {
  late FakeXtream server;
  late CatalogStore store;
  late int sourceId;

  XtreamClient client() => XtreamClient(
    XtreamCredentials(
      server: server.url,
      username: server.username,
      password: server.password,
    ),
    retries: 1,
  );

  Future<ImportReport> import() async {
    final c = client();
    try {
      return await XtreamImporter(
        store: store,
        sourceId: sourceId,
        client: c,
        parser: TitleParser(currentYear: 2026),
      ).run();
    } finally {
      c.close();
    }
  }

  setUp(() async {
    server = await FakeXtream.start();
    server.categories['live']!.addAll([
      {'category_id': '1', 'category_name': 'FR | GÉNÉRALISTES'},
    ]);
    server.categories['vod']!.addAll([
      {'category_id': '10', 'category_name': 'FR | NETFLIX'},
      {'category_id': '11', 'category_name': 'EN | MOVIES'},
      {'category_id': '12', 'category_name': 'VOSTFR'},
    ]);
    server.categories['series']!.addAll([
      {'category_id': '20', 'category_name': 'ARABIC SERIES'},
    ]);
    server.streams['live']!.addAll([
      {
        'num': 1, 'name': 'FR: TF1 HD', 'stream_id': 101, //
        'category_id': '1', 'epg_channel_id': 'tf1.fr',
      },
    ]);
    server.streams['vod']!.addAll([
      {
        'num': 1, 'name': 'Inception (2010)', 'stream_id': 201, //
        'category_id': '10', 'container_extension': 'mkv', 'tmdb': '27205',
      },
      {
        'num': 2, 'name': 'EN - Inception', 'stream_id': 202, //
        'category_id': '11', 'container_extension': 'mp4', 'tmdb': 27205,
      },
      {
        'num': 3, 'name': 'Parasite (2019)', 'stream_id': 203, //
        'category_id': '12', 'container_extension': 'mp4', 'rating': '8.5',
      },
      {
        'num': 4, 'name': 'FR - Amélie (2001)', 'stream_id': 204, //
        'category_id': '10', 'container_extension': 'mp4',
      },
    ]);
    server.streams['series']!.addAll([
      {
        'num': 1, 'name': 'باب الحارة', 'series_id': 301, //
        'category_id': '20', 'releaseDate': '2006-09-01',
      },
    ]);
    store = CatalogStore.inMemory();
    sourceId = store.addSource(
      kind: SourceKind.xtream,
      name: 'Test',
      url: server.url,
    );
  });

  tearDown(() async {
    store.close();
    await server.close();
  });

  test('first import stores categories, entries and languages', () async {
    final report = await import();
    expect(report.failures, isEmpty);
    expect(store.count(sourceId: sourceId), 6);
    expect(store.count(kind: ContentKind.movie), 4);

    final parasite = store.db
        .select(
          "SELECT title, year, subtitles, rating FROM items WHERE external_id='203'",
        )
        .first;
    expect(parasite['title'], 'Parasite');
    expect(parasite['year'], 2019);
    expect(parasite['subtitles'], 'fr'); // from the VOSTFR category

    final series = store.db
        .select(
          "SELECT audio, year, language_source FROM items WHERE kind='series'",
        )
        .first;
    expect(series['audio'], 'ar');
    expect(series['year'], 2006); // from releaseDate
    expect(series['language_source'], 'category'); // "ARABIC SERIES"

    final langs = store.db
        .select("SELECT languages FROM categories WHERE external_id='11'")
        .first;
    expect(langs['languages'], 'en');
  });

  test('second import without changes writes nothing', () async {
    await import();
    final report = await import();
    for (final k in report.kinds) {
      expect(k.changed, isFalse, reason: k.toString());
    }
  });

  test('a channel keeping an archive can be replayed', () async {
    server.streams['live']!.add({
      'num': 2, 'name': 'FR: France 2', 'stream_id': 102, //
      'category_id': '1', 'tv_archive': 1, 'tv_archive_duration': '7',
    });
    await import();
    final channels = {
      for (final r in store.db.select(
        "SELECT external_id, archive_days FROM items WHERE kind='live'",
      ))
        r['external_id']: r['archive_days'],
    };
    expect(channels, {'101': null, '102': 7});
    expect(store.recentChannels(sourceId), isEmpty);
    store.recordChannel(sourceId, '102');
    final france2 = store.recentChannels(sourceId).single;
    expect(france2.archiveDays, 7);
    final now = DateTime(2026, 12, 6, 21);
    expect(france2.canReplay(DateTime(2026, 12, 6, 20), now), isTrue);
    expect(france2.canReplay(DateTime(2026, 11, 28, 20), now), isFalse);
    expect(france2.canReplay(DateTime(2026, 12, 6, 22), now), isFalse);
  });

  test('« Nouveautés »: the works added last, one per work', () async {
    final vod = server.streams['vod']!;
    vod[0]['added'] = '1764000000'; // Inception FR
    vod[1]['added'] = '1765000000'; // Inception EN, newer
    vod[2]['added'] = '1763000000'; // Parasite
    await import();
    final ids = store.newWorkIds(sourceId, ContentKind.movie);
    final titles = [for (final i in store.itemsByIds(ids)) i.title];
    // Amélie has no date; Inception's two versions make one work.
    expect(titles, ['Inception', 'Parasite']);
    expect(store.hasAddedDates(sourceId, ContentKind.movie), isTrue);
    expect(store.hasAddedDates(sourceId, ContentKind.live), isFalse);
  });

  test('the subscription is read from the account answer', () {
    final a = XtreamAccount.fromJson({
      'user_info': {
        'status': 'Active',
        'exp_date': '1796083200',
        'is_trial': '0',
        'max_connections': '2',
        'active_cons': 1,
      },
    });
    expect(a.active, isTrue);
    expect(a.expiresAt, DateTime.fromMillisecondsSinceEpoch(1796083200000));
    expect(a.maxConnections, 2);
    expect(a.activeConnections, 1);
    expect(a.daysLeft(a.expiresAt!.subtract(const Duration(days: 3))), 3);
    final unlimited = XtreamAccount.fromJson({
      'user_info': {'status': 'Active', 'exp_date': null},
    });
    expect(unlimited.expiresAt, isNull);
    expect(unlimited.daysLeft(DateTime.now()), isNull);
    expect(
      XtreamAccount.fromJson({
        'user_info': {'status': 'Expired'},
      }).active,
      isFalse,
    );
  });

  test('replay URL follows the Xtream timeshift format', () {
    final c = XtreamCredentials(
      server: 'http://example.test:8080',
      username: 'u',
      password: 'p',
    );
    final url = c.catchupUrl(
      '102',
      DateTime(2026, 12, 6, 20, 5),
      const Duration(minutes: 55),
    );
    expect(
      url.toString(),
      'http://example.test:8080/timeshift/u/p/55/2026-12-06:20-05/102.ts',
    );
  });

  test('changes are applied one by one', () async {
    await import();
    final vod = server.streams['vod']!;
    vod.removeWhere((e) => e['stream_id'] == 204); // removed
    vod.first['name'] = 'Inception (2010) [MULTI]'; // changed
    vod.insert(0, {
      'num': 0, 'name': 'FR - Dune (2021)', 'stream_id': 205, //
      'category_id': '10', 'container_extension': 'mkv',
    }); // added at the top: the others move
    for (var i = 0; i < vod.length; i++) {
      vod[i]['num'] = i + 1;
    }

    final report = await import();
    final movies = report.kinds.firstWhere((k) => k.kind == ContentKind.movie);
    expect(movies.inserted, 1);
    expect(movies.updated, 1);
    expect(movies.deleted, 1);
    expect(movies.moved, 2); // positions shifted, content unchanged
    expect(store.count(kind: ContentKind.movie), 4);

    final hits = store.search('inception');
    expect(hits.single.languages, containsAll(['mul', 'en']));
    expect(store.search('amelie'), isEmpty); // removed from the index too
  });

  test('a failure in the middle keeps the previous data', () async {
    await import();
    server.breakAction = 'get_vod_streams';
    server.breakAfter = 2;
    final report = await import();
    expect(report.failures.keys, [ContentKind.movie]);
    expect(store.count(kind: ContentKind.movie), 4);
    expect(store.count(kind: ContentKind.live), 1); // other kinds still done
  });

  test('wrong password is reported', () async {
    final c = XtreamClient(
      XtreamCredentials(
        server: server.url,
        username: server.username,
        password: 'wrong',
      ),
      retries: 0,
    );
    addTearDown(c.close);
    await expectLater(
      c.accountInfo(),
      throwsA(
        isA<XtreamException>().having((e) => e.isAuthError, 'auth', true),
      ),
    );
  });

  group('search', () {
    setUp(import);

    test('versions of the same work are grouped across categories', () {
      final hits = store.search('incep');
      expect(hits, hasLength(1));
      expect(hits.single.title, 'Inception');
      expect(hits.single.versions, hasLength(2));
      expect(hits.single.languages, {'fr', 'en'});
      expect(
        hits.single.versions.map((v) => v.categoryName),
        containsAll(['FR | NETFLIX', 'EN | MOVIES']),
      );
    });

    test('accents are ignored', () {
      expect(store.search('AMELIE').single.title, 'Amélie');
      expect(store.search('amélie').single.title, 'Amélie');
    });

    test('non-Latin titles are found', () {
      expect(store.search('الحارة').single.languages, {'ar'});
    });

    test('language filter and kind filter', () {
      expect(store.search('inception', languages: {'de'}), isEmpty);
      expect(store.search('inception', languages: {'en'}), hasLength(1));
      expect(store.search('tf1', kinds: {ContentKind.movie}), isEmpty);
      expect(store.search('tf1', kinds: {ContentKind.live}), hasLength(1));
    });

    test('short queries use a prefix match', () {
      expect(store.search('TF').single.title, 'TF1');
    });
  });

  test('M3U import from a file', () async {
    final dir = await Directory.systemTemp.createTemp('btf');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/list.m3u')
      ..writeAsStringSync('''
#EXTM3U
#EXTINF:-1 tvg-id="tf1.fr" group-title="FR | TV",FR: TF1
http://h/live/1.ts
#EXTINF:-1 group-title="Films",Le Dîner de cons (1998) VFF
http://h/movie/2.mkv
#EXTINF:-1 group-title="Séries",Lupin S01E01
http://h/series/3.mp4
#EXTINF:-1 group-title="Séries",Lupin S01E02
http://h/series/4.mp4
''');
    final m3uSource = store.addSource(
      kind: SourceKind.m3u,
      name: 'M3U',
      url: file.path,
    );
    final report = await M3uImporter(
      store: store,
      sourceId: m3uSource,
      location: file.path,
    ).run();
    expect(report.kinds.map((k) => k.total), [1, 1, 2]);
    final lupin = store.search('lupin');
    expect(lupin.single.versions, hasLength(2)); // episodes grouped
    expect(store.search('diner').single.languages, {'fr'});

    final again = await M3uImporter(
      store: store,
      sourceId: m3uSource,
      location: file.path,
    ).run();
    expect(again.changed, isFalse);
  });
}
