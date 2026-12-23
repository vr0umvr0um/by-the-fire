import 'dart:io';

import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_tv/src/data/providers.dart';
import 'package:btf_tv/src/platform/form_factor.dart';
import 'package:btf_tv/src/ui/person_screen.dart';
import 'package:btf_tv/src/ui/search_screen.dart';
import 'package:btf_tv/src/ui/work_screen.dart';
import 'package:btf_tv/src/ui/works_screen.dart' show PosterGrid, PosterTile;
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
        for (final t in ['Godzilla (2014)', 'Inception (2010)'])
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
      (ContentKind.movie, {'Godzilla': 124905, 'Inception': 27205}),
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

  final cranston = TmdbPersonSheet.fromJson({
    'id': 17419,
    'name': 'Bryan Cranston',
    'combined_credits': {
      'cast': [
        {
          'media_type': 'tv',
          'id': 1396,
          'name': 'Breaking Bad',
          'character': 'Walter White',
          'popularity': 80,
        },
        {
          'media_type': 'movie',
          'id': 603,
          'title': 'Not in the playlist',
          'popularity': 50,
        },
        {
          'media_type': 'movie',
          'id': 124905,
          'title': 'Godzilla',
          'character': 'Joe Brody',
          'release_date': '2014-05-14',
          'popularity': 20,
        },
        {
          'media_type': 'movie',
          'id': 27205,
          'title': 'Inception',
          'character': 'Le voisin',
          'release_date': '2010-07-16',
          'popularity': 90,
        },
      ],
    },
  });

  test('an actor: films and series of the playlist, newest first', () {
    List<String> titles(TmdbKind kind) => [
      for (final i in personWorks(store, source, cranston, kind)) i.title,
    ];
    expect(titles(TmdbKind.movie), ['Godzilla', 'Inception']);
    expect(titles(TmdbKind.tv), ['Breaking Bad']);
  });

  Widget app(Widget home, {TmdbSheet? sheet}) => ProviderScope(
    overrides: [
      formFactorProvider.overrideWithValue(FormFactor.tv),
      catalogStoreProvider.overrideWithValue(store),
      personProvider.overrideWith((ref, id) async => cranston),
      tmdbSheetProvider.overrideWith((ref, key) async => sheet),
      sagaProvider.overrideWith((ref, id) async => const []),
      similarWorksProvider.overrideWith((ref, key) async => const []),
    ],
    child: MaterialApp(home: home),
  );

  testWidgets('the actor page shows the works of the playlist', (tester) async {
    await tester.pumpWidget(
      app(const PersonScreen(id: 17419, name: 'Bryan Cranston')),
    );
    await tester.pump();
    await tester.pump();
    expect(find.text('Bryan Cranston'), findsOneWidget);
    expect(find.textContaining('3 dans ta playlist'), findsOneWidget);
    expect(find.text('Films · 2'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Séries · 1'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.byType(PosterGrid), findsWidgets);
  });

  testWidgets('posters keep their shape, whatever the width', (tester) async {
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    for (final width in [660.0, 960.0, 1400.0]) {
      tester.view.physicalSize = Size(width, 900);
      await tester.pumpWidget(
        app(const PersonScreen(id: 17419, name: 'Bryan Cranston')),
      );
      await tester.pumpAndSettle();
      final poster = tester.getSize(
        find
            .descendant(
              of: find.byType(PosterTile),
              matching: find.byType(ClipRRect),
            )
            .first,
      );
      expect(poster.height / poster.width, closeTo(1.5, 0.01));
    }
  });

  testWidgets('the search finds an actor and opens their page', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          formFactorProvider.overrideWithValue(FormFactor.desktop),
          catalogStoreProvider.overrideWithValue(store),
          personProvider.overrideWith((ref, id) async => cranston),
          peopleSearchProvider.overrideWith(
            (ref, query) async => [
              const TmdbPerson(
                id: 17419,
                name: 'Bryan Cranston',
                knownFor: ['Breaking Bad', 'Malcolm'],
              ),
            ],
          ),
        ],
        child: const MaterialApp(home: Scaffold(body: SearchScreen())),
      ),
    );
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'cranston');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    expect(find.text('Personnes · 1'), findsOneWidget);
    expect(find.text('Breaking Bad, Malcolm'), findsOneWidget);
    await tester.tap(find.text('Bryan Cranston'));
    await tester.pumpAndSettle();
    expect(find.byType(PersonScreen), findsOneWidget);
  });

  testWidgets('the cast of a work opens the actor page', (tester) async {
    final inception = store.itemForTmdb(source, TmdbKind.movie, 27205)!;
    await tester.pumpWidget(
      app(
        WorkScreen(item: inception),
        sheet: const TmdbSheet(
          cast: [
            TmdbCastMember(
              id: 17419,
              name: 'Bryan Cranston',
              character: 'Le voisin',
            ),
            TmdbCastMember(name: 'Sans fiche'),
          ],
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    final card = find.text('Le voisin');
    await tester.scrollUntilVisible(
      card,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Distribution'), findsOneWidget);
    await tester.ensureVisible(card);
    await tester.pumpAndSettle();
    await tester.tap(card);
    await tester.pumpAndSettle();
    expect(find.byType(PersonScreen), findsOneWidget);
  });
}
