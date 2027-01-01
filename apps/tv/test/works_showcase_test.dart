import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_tv/main.dart';
import 'package:btf_tv/src/data/providers.dart';
import 'package:btf_tv/src/platform/form_factor.dart';
import 'package:btf_tv/src/ui/focus_tile.dart';
import 'package:btf_tv/src/ui/work_showcase.dart';
import 'package:btf_tv/src/ui/works_screen.dart';
import 'package:btf_ui/btf_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/playlist.dart';

void main() {
  /// « Films » on a TV, 60 films, the focus in the categories.
  Future<CatalogStore> openFilms(
    WidgetTester tester, {
    void Function(CatalogStore store, int source)? prepare,
  }) async {
    tester.view.physicalSize = const Size(960, 540);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = CatalogStore.inMemory();
    addTearDown(store.close);
    final id = store.addSource(name: 'Test', url: 'x');
    await tester.runAsync(
      () async => importPlaylist(store, id, [
        for (var i = 10; i < 70; i++)
          Entry.movie('FR| GENRE', 'FR| Film $i (2010)', id: '$i'),
      ]),
    );
    store.setSetting(
      ImportController.rulesSettingKey(id),
      '${TitleParser.rulesVersion}',
    );
    prepare?.call(store, id);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          formFactorProvider.overrideWithValue(FormFactor.tv),
          catalogStoreProvider.overrideWithValue(store),
        ],
        child: const ByTheFireTvApp(),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('Films'));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    return store;
  }

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await tester.pumpAndSettle();
  }

  testWidgets('the work focused is named above with its place, and the '
      'filters leave from the second row', (tester) async {
    await openFilms(tester);
    expect(find.byType(WorkSummary), findsNothing);
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(find.byType(WorkSummary), findsOneWidget);
    expect(find.text('1 sur 60'), findsOneWidget);
    expect(find.textContaining('Tri : '), findsOneWidget);

    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(find.text('1 sur 60'), findsNothing);
    expect(find.textContaining('Tri : '), findsNothing);

    await press(tester, LogicalKeyboardKey.arrowUp);
    expect(find.text('1 sur 60'), findsOneWidget);
    expect(find.textContaining('Tri : '), findsOneWidget);
  });

  testWidgets('the filters are on one line; those on stand out and are '
      'cleared at once', (tester) async {
    await openFilms(tester);
    FocusTile tile(String label) => tester.widget(
      find.ancestor(of: find.text(label), matching: find.byType(FocusTile)),
    );
    expect(
      tester.getCenter(find.text('Tous les genres')).dy,
      tester.getCenter(find.textContaining('Tri : ')).dy,
    );
    expect(find.text('Tout effacer'), findsNothing);
    expect(tile('Toutes les notes').selected, isFalse);

    for (final filter in ['Vus et non vus', 'Toutes les notes']) {
      await tester.ensureVisible(find.text(filter));
      await tester.pumpAndSettle();
      await tester.tap(find.text(filter));
      await tester.pumpAndSettle();
    }
    expect(tile('Non vus').selected, isTrue);
    expect(tile('Note TMDB 6 et plus').selected, isTrue);

    await tester.ensureVisible(find.text('Tout effacer'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tout effacer'));
    await tester.pumpAndSettle();
    expect(find.text('Tout effacer'), findsNothing);
    expect(tile('Vus et non vus').selected, isFalse);
    expect(tile('Toutes les notes').selected, isFalse);
  });

  testWidgets('a film begun shows how far in every list', (tester) async {
    await openFilms(
      tester,
      prepare: (store, source) {
        final film = store.items(source, ContentKind.movie).first;
        store.saveProgress(
          PlaybackProgress(
            sourceId: source,
            kind: ContentKind.movie,
            externalId: film.externalId,
            groupKey: film.groupKey,
            position: const Duration(minutes: 30),
            duration: const Duration(hours: 2),
            updatedAt: DateTime(2026),
          ),
        );
      },
    );
    final begun = tester
        .widgetList<PosterTile>(find.byType(PosterTile))
        .where((p) => p.progress != null);
    expect(begun.single.progress, 0.25);
  });

  testWidgets('without titles, and very large: a poster stays whole', (
    tester,
  ) async {
    await openFilms(
      tester,
      prepare: (store, _) => store
        ..setSetting(posterTitlesKey, 'false')
        ..setSetting(posterSizeKey, 'xlarge'),
    );
    await press(tester, LogicalKeyboardKey.arrowRight);
    for (var i = 0; i < 3; i++) {
      await press(tester, LogicalKeyboardKey.arrowDown);
      final rect = FocusManager.instance.primaryFocus!.rect;
      expect(rect.top, greaterThanOrEqualTo(0));
      expect(rect.bottom, lessThanOrEqualTo(540));
    }
    expect(
      tester.widget<PosterTile>(find.byType(PosterTile).first).showTitle,
      isFalse,
    );
    expect(tester.takeException(), isNull);
  });

  group('works renamed by hand keep their name', () {
    /// Two films known to TMDB, begun and renamed.
    void rename(CatalogStore store, int source) {
      final films = store.items(source, ContentKind.movie).take(2).toList();
      for (final (i, film) in films.indexed) {
        store
          ..setManualMatch(
            [film.groupKey],
            TmdbCandidate(
              id: 100 + i,
              title: 'Titre TMDB $i',
              originalTitle: 'Original $i',
              year: 2010,
            ),
          )
          ..renameItems([film], 'Mon film $i')
          ..saveProgress(
            PlaybackProgress(
              sourceId: source,
              kind: ContentKind.movie,
              externalId: film.externalId,
              groupKey: film.groupKey,
              position: const Duration(minutes: 30),
              duration: const Duration(hours: 2),
              updatedAt: DateTime(2026, 1, 1 + i),
            ),
          );
      }
    }

    testWidgets('above a list and in its menu', (tester) async {
      await openFilms(tester, prepare: rename);
      await press(tester, LogicalKeyboardKey.arrowRight);
      final summary = find.descendant(
        of: find.byType(WorkSummary),
        matching: find.text('Mon film 0'),
      );
      expect(summary, findsOneWidget);

      await tester.longPress(find.byType(PosterTile).first);
      await tester.pumpAndSettle();
      expect(find.text('Retirer de « En cours »'), findsOneWidget);
      expect(find.textContaining('Titre TMDB'), findsNothing);
    });

    testWidgets('on « Accueil » and in its menu', (tester) async {
      await openFilms(tester, prepare: rename);
      await tester.tap(find.byIcon(Icons.home_outlined));
      await tester.pumpAndSettle();
      expect(find.text('Reprendre'), findsOneWidget);
      expect(find.text('Mon film 0'), findsWidgets);
      expect(find.text('Mon film 1'), findsWidgets);
      expect(find.textContaining('Titre TMDB'), findsNothing);

      await tester.longPress(find.text('Reprendre'));
      await tester.pumpAndSettle();
      expect(find.text('Retirer de « Continuer »'), findsOneWidget);
      expect(find.textContaining('Titre TMDB'), findsNothing);
    });
  });

  test('3400 reads « 3 400 »', () {
    expect(groupDigits(120), '120');
    expect(groupDigits(3400), '3\u202f400');
    expect(groupDigits(1234567), '1\u202f234\u202f567');
  });
}
