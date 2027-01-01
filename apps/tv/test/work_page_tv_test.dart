import 'dart:async';
import 'dart:io';

import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_tv/src/data/providers.dart';
import 'package:btf_tv/src/platform/form_factor.dart';
import 'package:btf_tv/src/ui/work_screen.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/playlist.dart';

void main() {
  Future<CatalogStore> fill(WidgetTester tester) async {
    tester.view.physicalSize = const Size(960, 540);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = CatalogStore.inMemory();
    addTearDown(store.close);
    final id = store.addSource(name: 'Test', url: 'x');
    await tester.runAsync(
      () async => importPlaylist(store, id, [
        Entry.movie('FR| FILMS', 'FR| Alien (1979) HD', id: '1'),
        Entry.movie('EN| MOVIES', 'EN| Alien (1979) 4K', id: '2'),
        Entry.series('FR| SERIES', 'FR| Lost', id: '3'),
      ]),
    );
    return store;
  }

  Future<void> open(
    WidgetTester tester,
    CatalogStore store,
    ContentKind kind, {
    FutureOr<SeriesDetails?> Function()? details,
  }) async {
    final item = store.items(store.sources().single.id, kind).first;
    await tester.pumpWidget(
      ProviderScope(
        retry: (_, _) => null,
        overrides: [
          formFactorProvider.overrideWithValue(FormFactor.tv),
          catalogStoreProvider.overrideWithValue(store),
          if (details != null)
            seriesDetailsProvider.overrideWith((ref, key) => details()),
        ],
        child: MaterialApp(home: WorkScreen(item: item)),
      ),
    );
    await tester.pumpAndSettle();
  }

  bool onButton(WidgetTester tester, String label) =>
      Focus.of(tester.element(find.text(label))).hasFocus;

  testWidgets('« Lire » has the focus, before the versions', (tester) async {
    final store = await fill(tester);
    await open(tester, store, ContentKind.movie);
    expect(onButton(tester, 'Lire'), isTrue);
    expect(
      tester.getCenter(find.text('Lire')).dy,
      lessThan(tester.getTopLeft(find.text('2 versions')).dy),
    );

    // The other buttons are icons, named when the remote is on them.
    expect(find.text('Ajouter aux favoris'), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(find.text('Ajouter aux favoris'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('Dans mes favoris'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(find.text('Dans mes favoris'), findsNothing);
    expect(find.text('Modifier'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the version begun is the one resumed', (tester) async {
    final store = await fill(tester);
    final source = store.sources().single.id;
    final second = store
        .items(source, ContentKind.movie)
        .firstWhere((m) => m.externalId == '2');
    store.saveProgress(
      PlaybackProgress(
        sourceId: source,
        kind: ContentKind.movie,
        externalId: second.externalId,
        groupKey: second.groupKey,
        position: const Duration(hours: 1, minutes: 2, seconds: 3),
        duration: const Duration(hours: 2),
        updatedAt: DateTime(2026),
      ),
    );
    await open(tester, store, ContentKind.movie);
    expect(find.text('Lire'), findsNothing);
    final button = find.widgetWithText(FilledButton, 'Reprendre à 1:02:03');
    expect(button, findsOneWidget);
  });

  SeriesDetails season() => const SeriesDetails(
    seasons: {
      1: [
        SeriesEpisode(id: 'a', season: 1, number: 1, title: 'Pilote'),
        SeriesEpisode(id: 'b', season: 1, number: 2, title: 'Suite'),
      ],
    },
  );

  testWidgets('a series starts with its first episode, then the next one', (
    tester,
  ) async {
    final store = await fill(tester);
    final loaded = Completer<SeriesDetails?>();
    final item = store
        .items(store.sources().single.id, ContentKind.series)
        .single;
    unawaited(Future<void>.microtask(() => loaded.complete(season())));
    await open(tester, store, ContentKind.series, details: () => loaded.future);
    expect(onButton(tester, 'Lire · S01E01 · Pilote'), isTrue);

    store.saveProgress(
      PlaybackProgress(
        sourceId: item.sourceId,
        kind: ContentKind.episode,
        externalId: 'a',
        groupKey: item.groupKey,
        parentId: item.externalId,
        position: const Duration(minutes: 40),
        duration: const Duration(minutes: 40),
        updatedAt: DateTime(2026),
      ),
    );
    ProviderScope.containerOf(tester.element(find.byType(WorkScreen)))
        .read(userDataRevisionProvider.notifier)
        .bump();
    await tester.pumpAndSettle();
    expect(onButton(tester, 'Épisode suivant · S01E02 · Suite'), isTrue);
  });

  testWidgets('the episodes unreachable can be asked again', (tester) async {
    final store = await fill(tester);
    var calls = 0;
    await open(
      tester,
      store,
      ContentKind.series,
      details: () async {
        if (calls++ == 0) throw const SocketException('down');
        return season();
      },
    );
    expect(onButton(tester, 'Réessayer'), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(onButton(tester, 'Lire · S01E01 · Pilote'), isTrue);
  });
}
