import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_tv/src/data/providers.dart';
import 'package:btf_tv/src/platform/form_factor.dart';
import 'package:btf_tv/src/ui/work_screen.dart';
import 'package:btf_tv/src/ui/works_screen.dart' show Poster;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('an episode shows the TMDB image before the one of the '
      'provider, often dead', (tester) async {
    final store = CatalogStore.inMemory();
    addTearDown(store.close);
    final source = store.addSource(
      kind: SourceKind.xtream,
      name: 'T',
      url: 'http://x',
    );
    store.db.execute(
      'INSERT INTO items (source_id, kind, external_id, raw_name, title, '
      'audio, subtitles, quality, language_source, position, group_key, hash) '
      "VALUES (?, 'series', '7', 'Lupin', 'Lupin', '', '', '', 'none', 0, 'lupin', 0)",
      [source],
    );
    store.setManualMatch([
      'lupin',
    ], const TmdbCandidate(id: 96677, title: 'Lupin', originalTitle: 'Lupin'));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          formFactorProvider.overrideWithValue(FormFactor.tv),
          catalogStoreProvider.overrideWithValue(store),
          tmdbSheetProvider.overrideWith((ref, key) async => null),
          similarWorksProvider.overrideWith((ref, key) async => const []),
          seriesDetailsProvider.overrideWith(
            (ref, key) async => const SeriesDetails(
              seasons: {
                1: [
                  SeriesEpisode(
                    id: '1',
                    season: 1,
                    number: 1,
                    title: 'One',
                    image: 'http://x/dead.jpg',
                  ),
                  SeriesEpisode(
                    id: '2',
                    season: 1,
                    number: 2,
                    title: 'Two',
                    image: 'http://x/only.jpg',
                  ),
                ],
              },
            ),
          ),
          tmdbSeasonProvider.overrideWith(
            (ref, key) async => const {1: TmdbEpisode(still: '/e1.jpg')},
          ),
        ],
        child: MaterialApp(
          home: WorkScreen(
            item: store.itemForTmdb(source, TmdbKind.tv, 96677)!,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.textContaining('S01E02 · Two'),
      200,
      scrollable: find.byType(Scrollable).first,
    );

    String? imageOf(String code) => tester
        .widget<Poster>(
          find.byWidgetPredicate((w) => w is Poster && w.title == code),
        )
        .url;
    expect(imageOf('S01E01'), 'https://image.tmdb.org/t/p/w300/e1.jpg');
    expect(imageOf('S01E02'), 'http://x/only.jpg');
  });
}
