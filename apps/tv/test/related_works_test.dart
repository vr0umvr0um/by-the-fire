import 'dart:io';

import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_tv/src/data/providers.dart';
import 'package:btf_tv/src/platform/form_factor.dart';
import 'package:btf_tv/src/ui/home_rows.dart' show CardTile;
import 'package:btf_tv/src/ui/work_screen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  const ids = {'Dune': 438631, 'Dune Two': 693134, 'Arrival': 329865};
  TmdbCandidate work(int id) =>
      TmdbCandidate(id: id, title: '$id', originalTitle: '$id');

  Future<CatalogStore> playlist() async {
    final store = CatalogStore.inMemory();
    final source = store.addSource(kind: SourceKind.m3u, name: 'T', url: 'x');
    final dir = await Directory.systemTemp.createTemp('btf');
    final file = File('${dir.path}/list.m3u');
    await file.writeAsString(
      [
        '#EXTM3U',
        for (final t in ids.keys)
          '#EXTINF:-1 group-title="FR | FILMS",$t\nhttp://x/movie/1/$t.mkv',
      ].join('\n'),
    );
    await M3uImporter(
      store: store,
      sourceId: source,
      location: file.path,
    ).run();
    await dir.delete(recursive: true);
    for (final item in store.items(source, ContentKind.movie)) {
      store.setManualMatch(
        [item.groupKey],
        TmdbCandidate(
          id: ids[item.title]!,
          title: item.title,
          originalTitle: item.title,
        ),
      );
    }
    return store;
  }

  Future<void> open(WidgetTester tester, {required bool saga}) async {
    final store = (await tester.runAsync(playlist))!;
    addTearDown(store.close);
    final source = store.sources().single.id;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          formFactorProvider.overrideWithValue(FormFactor.tv),
          catalogStoreProvider.overrideWithValue(store),
          tmdbSheetProvider.overrideWith(
            (ref, key) async => TmdbSheet(
              collection: saga ? (id: 726871, name: 'Dune - Saga') : null,
            ),
          ),
          sagaProvider.overrideWith(
            (ref, id) async => [work(438631), work(693134), work(1)],
          ),
          // Advised twice, with the film itself and one the playlist lacks.
          similarWorksProvider.overrideWith(
            (ref, key) async => [
              work(693134),
              work(329865),
              work(2),
              work(438631),
              work(329865),
            ],
          ),
        ],
        child: MaterialApp(
          home: WorkScreen(
            item: store.itemForTmdb(source, TmdbKind.movie, 438631)!,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Titres similaires'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
  }

  testWidgets('the saga and similar films the playlist has', (tester) async {
    await open(tester, saga: true);
    expect(find.text('Dune - Saga'), findsOneWidget);
    // In the saga only, not a second time among the similar ones.
    expect(
      find.byWidgetPredicate((w) => w is CardTile && w.title == 'Dune Two'),
      findsOneWidget,
    );
    await tester.ensureVisible(find.text('Arrival').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Arrival').last);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AppBar, 'Arrival'), findsOneWidget);
  });

  testWidgets('a film without a saga has no saga row', (tester) async {
    await open(tester, saga: false);
    expect(find.text('Dune - Saga'), findsNothing);
  });
}
