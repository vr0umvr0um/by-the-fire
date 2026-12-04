import 'dart:io';

import 'package:btf_catalog/btf_catalog.dart';
import 'package:test/test.dart';

import 'support/fake_xtream.dart';

/// Import of a large generated playlist through a local Xtream server.
/// Prints timings; bounds are generous so that slow CI machines pass.
void main() {
  test('large playlist: first import, refresh and search', () async {
    const live = 30000, movies = 150000, series = 20000;
    final server = await FakeXtream.start();
    addTearDown(server.close);
    const langs = ['FR', 'EN', 'DE', 'AR', 'TR', 'ES', 'IT', 'PL'];
    for (var c = 0; c < 200; c++) {
      final lang = langs[c % langs.length];
      server.categories['live']!.add({
        'category_id': '$c',
        'category_name': '$lang | CHANNELS $c',
      });
      server.categories['vod']!.add({
        'category_id': '$c',
        'category_name': '$lang | MOVIES $c',
      });
      server.categories['series']!.add({
        'category_id': '$c',
        'category_name': '$lang | SERIES $c',
      });
    }
    for (var i = 0; i < live; i++) {
      server.streams['live']!.add({
        'num': i,
        'name': '${langs[i % 8]}: Channel $i HD',
        'stream_id': i,
        'category_id': '${i % 200}',
        'epg_channel_id': 'ch$i',
        'stream_icon': 'http://logo/$i.png',
      });
    }
    for (var i = 0; i < movies; i++) {
      server.streams['vod']!.add({
        'num': i,
        'name': i.isEven
            ? '${langs[i % 8]} - Movie number ${i ~/ 2} (${1950 + i % 75})'
            : 'Movie number ${i ~/ 2} (${1950 + (i - 1) % 75}) [MULTI]',
        'stream_id': i,
        'category_id': '${i % 200}',
        'container_extension': i % 3 == 0 ? 'mkv' : 'mp4',
        'rating': '${i % 10}',
        'stream_icon': 'http://img/$i.jpg',
        'added': '${1600000000 + i}',
      });
    }
    for (var i = 0; i < series; i++) {
      server.streams['series']!.add({
        'num': i,
        'name': '${langs[i % 8]} - Series $i',
        'series_id': i,
        'category_id': '${i % 200}',
        'cover': 'http://img/s$i.jpg',
        'releaseDate': '20${(i % 25).toString().padLeft(2, '0')}-01-01',
      });
    }

    final dir = await Directory.systemTemp.createTemp('btf_large');
    addTearDown(() => dir.delete(recursive: true));
    final store = CatalogStore.open('${dir.path}/catalog.db');
    addTearDown(store.close);
    final sourceId = store.addSource(
      kind: SourceKind.xtream,
      name: 'large',
      url: server.url,
    );

    Future<ImportReport> run() async {
      final client = XtreamClient(
        XtreamCredentials(
          server: server.url,
          username: server.username,
          password: server.password,
        ),
      );
      try {
        return await XtreamImporter(
          store: store,
          sourceId: sourceId,
          client: client,
        ).run();
      } finally {
        client.close();
      }
    }

    final first = await run();
    print('First import:\n$first');
    expect(first.failures, isEmpty);
    expect(store.count(), live + movies + series);

    final second = await run();
    print('Refresh without changes:\n$second');
    expect(second.changed, isFalse);

    final watch = Stopwatch()..start();
    final hits = store.search('movie number 4242');
    final searchMs = watch.elapsedMilliseconds;
    print('Search: ${hits.length} results in $searchMs ms');
    expect(hits.first.title, 'Movie number 4242');
    expect(hits.first.versions, hasLength(2)); // FR/EN… and MULTI grouped

    expect(first.total, lessThan(const Duration(minutes: 3)));
    expect(searchMs, lessThan(2000));
  }, timeout: const Timeout(Duration(minutes: 6)));
}
