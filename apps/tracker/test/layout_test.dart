import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_common/btf_common.dart';
import 'package:btf_tracker/main.dart';
import 'package:btf_tracker/src/data.dart';
import 'package:btf_tracker/src/poster.dart';
import 'package:btf_tracker/src/stats_screen.dart';
import 'package:btf_tracker/src/work_screen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// No TMDB key, no Google account.
class _Secrets extends AppSecrets {
  @override
  Future<String?> tmdbKey() async => null;

  @override
  Future<String?> googleRefreshToken() async => null;
}

const _long =
    'Un pilote anglais s’échoue au Japon et devient l’enjeu d’une lutte de '
    'pouvoir entre seigneurs. Peu à peu, il apprend les usages d’un monde qui '
    'le fascine et le menace, tandis que la guerre approche et que chacun '
    'choisit son camp, souvent contre ses propres intérêts et ceux des siens.';

void main() {
  late CatalogStore store;

  Future<void> open(WidgetTester tester, {double textScale = 1}) async {
    tester.view.physicalSize = const Size(360, 740);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    store = CatalogStore.inMemory();
    addTearDown(store.close);
    for (var i = 0; i < 5; i++) {
      store
        ..putInLibrary(
          LibraryEntry(
            kind: TmdbKind.movie,
            tmdbId: 10 + i,
            status: LibraryStatus.watchlist,
            title: 'Le Cercle des poètes disparus $i',
            year: 1989,
            addedAt: DateTime(2026),
          ),
        )
        ..logWatch(WatchTarget.movie(20 + i), device: 'TV', title: 'Vu $i')
        ..cacheFacts(
          TmdbKind.movie,
          20 + i,
          const TmdbFacts(runtime: 120, genres: ['Science-Fiction']),
        );
    }
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          catalogStoreProvider.overrideWithValue(store),
          appSecretsProvider.overrideWithValue(_Secrets()),
          preferredLanguagesProvider.overrideWithValue(['fr']),
          movieProvider.overrideWith(
            (ref, id) async => TmdbCandidate(
              id: id,
              title: 'Shōgun',
              originalTitle: 'Shōgun',
              overview: _long,
            ),
          ),
        ],
        child: const ByTheFireTrackerApp(),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> library(WidgetTester tester) async {
    await tester.tap(find.text('Bibliothèque').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Films'));
    await tester.pumpAndSettle();
  }

  double posterWidth(WidgetTester tester) =>
      tester.getSize(find.byType(Poster).hitTestable().first).width;

  testWidgets('a poster is as wide on « Accueil » and in the library', (
    tester,
  ) async {
    await open(tester);
    expect(posterWidth(tester), posterCardWidth);
    await library(tester);
    expect(posterWidth(tester), posterCardWidth);
  });

  testWidgets('the posters of the library: smaller or larger', (tester) async {
    await open(tester);
    await tester.tap(find.byTooltip('Réglages'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Grandes'),
      100,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.ensureVisible(find.text('Grandes'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Grandes'));
    await tester.pumpAndSettle();
    Navigator.of(tester.element(find.text('Grandes'))).pop();
    await tester.pumpAndSettle();
    await library(tester);
    expect(posterWidth(tester), 160);
    expect(tester.takeException(), isNull);
  });

  for (final scale in [1.0, 2.0]) {
    testWidgets('a sheet, texts ×$scale: the actions stay at the bottom', (
      tester,
    ) async {
      await open(tester, textScale: scale);
      for (final kind in TmdbKind.values) {
        final navigator = Navigator.of(
          tester.element(find.byType(Scaffold).first),
        );
        navigator.push(
          MaterialPageRoute<void>(
            builder: (_) => WorkScreen(kind: kind, id: 99, title: 'Titre'),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final rate = find.text('Noter').hitTestable();
        expect(tester.getRect(rate).bottom, inInclusiveRange(660, 740));
        navigator.pop();
        await tester.pumpAndSettle();
      }
    });
  }

  testWidgets('a long summary is cut, then whole once asked', (tester) async {
    await open(tester);
    Navigator.of(tester.element(find.byType(Scaffold).first)).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            const WorkScreen(kind: TmdbKind.movie, id: 99, title: 'Titre'),
      ),
    );
    await tester.pumpAndSettle();
    final cut = tester.getSize(find.text(_long)).height;
    await tester.tap(find.text('Lire la suite'));
    await tester.pumpAndSettle();
    expect(tester.getSize(find.text(_long)).height, greaterThan(cut));
    expect(find.text('Réduire'), findsOneWidget);
  });

  testWidgets('the statistics hold with very large texts', (tester) async {
    await open(tester, textScale: 2);
    Navigator.of(tester.element(find.byType(Scaffold).first))
        .push(MaterialPageRoute<void>(builder: (_) => const StatsScreen()));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView).last, const Offset(0, -900));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
