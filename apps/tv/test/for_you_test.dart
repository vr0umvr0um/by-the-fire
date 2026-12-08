import 'dart:io';

import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_tv/src/data/providers.dart';
import 'package:btf_tv/src/platform/form_factor.dart';
import 'package:btf_tv/src/ui/for_you_screen.dart';
import 'package:btf_tv/src/ui/home_rows.dart' show CardTile;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  late CatalogStore store;
  late int source;
  late Directory dir;

  setUp(() async {
    store = CatalogStore.inMemory();
    source = store.addSource(kind: SourceKind.m3u, name: 'T', url: 'x');
    dir = await Directory.systemTemp.createTemp('btf');
    final file = File('${dir.path}/list.m3u');
    await file.writeAsString(
      [
        '#EXTM3U',
        for (final t in [
          'Inception (2010)',
          'Dune (2021)',
          'Le Parrain (1972)',
        ])
          '#EXTINF:-1 group-title="FR | FILMS",$t\nhttp://x/movie/1/$t.mkv',
        '#EXTINF:-1 group-title="FR | SERIES",Breaking Bad S01E01\n'
            'http://x/series/1/bb.mkv',
      ].join('\n'),
    );
    await M3uImporter(
      store: store,
      sourceId: source,
      location: file.path,
    ).run();
    for (final (kind, ids) in [
      (
        ContentKind.movie,
        {'Inception': 27205, 'Dune': 438631, 'Le Parrain': 238},
      ),
      (ContentKind.episode, {'Breaking Bad': 1396}),
    ]) {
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
  });

  tearDown(() async {
    store.close();
    await dir.delete(recursive: true);
  });

  TmdbCandidate work(int id) =>
      TmdbCandidate(id: id, title: '$id', originalTitle: '$id');

  test('« Pour toi » keeps what the playlist has, not yet kept or seen', () {
    store.putInLibrary(
      LibraryEntry(
        kind: TmdbKind.movie,
        tmdbId: 438631,
        status: LibraryStatus.watchlist,
        title: 'Dune',
        addedAt: DateTime(2026, 12, 1),
      ),
    );
    store.logWatch(WatchTarget.movie(238), device: 'tv');

    final rows = forYouRows(store, source, [
      (
        title: 'Parce que tu as aimé Interstellar',
        kind: TmdbKind.movie,
        // 603 is not in the playlist; Inception twice.
        works: [work(603), work(27205), work(438631), work(238), work(27205)],
      ),
      (title: 'Séries tendances', kind: TmdbKind.tv, works: [work(1396)]),
      (title: 'Films populaires', kind: TmdbKind.movie, works: [work(603)]),
    ]);

    expect(
      [for (final r in rows) r.title],
      ['Parce que tu as aimé Interstellar', 'Séries tendances'],
    );
    expect([for (final i in rows[0].items) i.title], ['Inception']);
    expect(rows[1].items.single.kind, ContentKind.episode);
  });

  test('a work added to the list leaves « Pour toi » at once', () async {
    final container = ProviderContainer(
      overrides: [
        catalogStoreProvider.overrideWithValue(store),
        forYouListsProvider.overrideWith(
          (ref) async => [
            (
              title: 'Films tendances',
              kind: TmdbKind.movie,
              works: [work(27205)],
            ),
          ],
        ),
      ],
    );
    addTearDown(container.dispose);
    final sub = container.listen(forYouProvider, (_, _) {});
    addTearDown(sub.close);
    expect(
      (await container.read(forYouProvider.future))!.single.title,
      'Films tendances',
    );

    store.putInLibrary(
      LibraryEntry(
        kind: TmdbKind.movie,
        tmdbId: 27205,
        status: LibraryStatus.watchlist,
        title: 'Inception',
        addedAt: DateTime(2026, 12, 9),
      ),
    );
    container.read(userDataRevisionProvider.notifier).bump();
    expect(await container.read(forYouProvider.future), isEmpty);
  });

  Widget screen(List<ForYouRow>? rows) => ProviderScope(
    overrides: [
      formFactorProvider.overrideWithValue(FormFactor.tv),
      catalogStoreProvider.overrideWithValue(store),
      forYouProvider.overrideWith((ref) async => rows),
    ],
    child: const MaterialApp(home: Scaffold(body: ForYouScreen())),
  );

  testWidgets('« Pour toi » shows a row per list', (tester) async {
    final inception = store.itemForTmdb(source, TmdbKind.movie, 27205)!;
    await tester.pumpWidget(
      screen([
        (title: 'Parce que tu as aimé Interstellar', items: [inception]),
        (title: 'Films tendances', items: [inception]),
      ]),
    );
    await tester.pump();
    expect(find.text('Parce que tu as aimé Interstellar'), findsOneWidget);
    expect(find.text('Films tendances'), findsOneWidget);
    expect(find.byType(CardTile), findsNWidgets(2));
  });

  testWidgets('« Pour toi » without TMDB says what it needs', (tester) async {
    await tester.pumpWidget(screen(null));
    await tester.pump();
    expect(find.textContaining('clé TMDB'), findsOneWidget);
  });
}
