import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_tv/main.dart';
import 'package:btf_tv/src/data/providers.dart';
import 'package:btf_tv/src/platform/form_factor.dart';
import 'package:btf_tv/src/ui/home_rows.dart';
import 'package:btf_tv/src/ui/work_screen.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/playlist.dart';

void main() {
  Future<CatalogStore> playlist() async {
    final store = CatalogStore.inMemory();
    final id = store.addSource(name: 'Test', url: 'x');
    importPlaylist(store, id, [
      for (final title in ['Lost', 'Dark']) Entry.series('FR | SERIES', title),
    ]);
    store.setSetting(
      ImportController.rulesSettingKey(id),
      '${TitleParser.rulesVersion}',
    );
    return store;
  }

  testWidgets('« Reprendre » follows the last series watched, also between '
      'two episodes', (tester) async {
    final store = (await tester.runAsync(playlist))!;
    addTearDown(store.close);
    final source = store.sources().single.id;
    final series = store.items(source, ContentKind.series);

    void played(String title, int minutes, DateTime at) {
      final show = series.firstWhere((e) => e.title.contains(title));
      store.saveProgress(
        PlaybackProgress(
          sourceId: source,
          kind: ContentKind.episode,
          externalId: '$title-1',
          parentId: show.externalId,
          groupKey: show.groupKey,
          label: '$title · S01E01',
          position: Duration(minutes: minutes),
          duration: const Duration(minutes: 40),
          updatedAt: at,
        ),
      );
    }

    final lost = series.firstWhere((e) => e.title.contains('Lost'));
    store.setManualMatch([
      lost.groupKey,
    ], const TmdbCandidate(id: 4607, title: 'Lost', originalTitle: 'Lost'));
    store.putInLibrary(
      LibraryEntry(
        kind: TmdbKind.tv,
        tmdbId: 4607,
        status: LibraryStatus.following,
        title: 'Lost',
        addedAt: DateTime(2026),
      ),
    );
    final show = TmdbShow.fromJson({
      'id': 4607,
      'name': 'Lost',
      'status': 'Ended',
      'seasons': [
        {'season_number': 1},
      ],
      'season/1': {
        'season_number': 1,
        'episodes': [
          {'episode_number': 1, 'air_date': '2004-09-22'},
          {'episode_number': 2, 'air_date': '2004-09-29', 'name': 'Le pilote'},
        ],
      },
    });
    store.cacheShow(show, language: 'fr');
    store.markEpisodes(show, [show.episodes.first], device: 'test');

    played('Dark', 1, DateTime(2026, 12, 14));
    played('Lost', 39, DateTime(2026, 12, 15));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          formFactorProvider.overrideWithValue(FormFactor.desktop),
          catalogStoreProvider.overrideWithValue(store),
        ],
        child: const ByTheFireTvApp(),
      ),
    );
    await tester.pump();

    expect(find.text('Reprendre'), findsOneWidget);
    expect(find.text('S01E02 · Le pilote'), findsOneWidget);
    expect(find.text('Épisode suivant'), findsOneWidget);
    // The other one stays within reach.
    expect(find.text('Continuer'), findsOneWidget);
    expect(find.text('Dark · S01E01'), findsOneWidget);
  });

  testWidgets('a series in « Continuer » is not in « Épisodes suivants » '
      'too', (tester) async {
    final store = (await tester.runAsync(playlist))!;
    addTearDown(store.close);
    final source = store.sources().single.id;
    final series = store.items(source, ContentKind.series);
    for (final (i, title) in ['Lost', 'Dark'].indexed) {
      final item = series.firstWhere((e) => e.title.contains(title));
      store.saveProgress(
        PlaybackProgress(
          sourceId: source,
          kind: ContentKind.episode,
          externalId: '$title-4',
          parentId: item.externalId,
          groupKey: item.groupKey,
          label: '$title · S04E02',
          position: const Duration(minutes: 10),
          duration: const Duration(minutes: 40),
          updatedAt: DateTime(2026, 12, 14 + i),
        ),
      );
    }
    final lost = series.firstWhere((e) => e.title.contains('Lost'));
    store.setManualMatch([
      lost.groupKey,
    ], const TmdbCandidate(id: 4607, title: 'Lost', originalTitle: 'Lost'));
    store.putInLibrary(
      LibraryEntry(
        kind: TmdbKind.tv,
        tmdbId: 4607,
        status: LibraryStatus.following,
        title: 'Lost',
        addedAt: DateTime(2026),
      ),
    );
    final show = TmdbShow.fromJson({
      'id': 4607,
      'name': 'Lost',
      'status': 'Ended',
      'seasons': [
        {'season_number': 1},
      ],
      'season/1': {
        'season_number': 1,
        'episodes': [
          {'episode_number': 1, 'air_date': '2004-09-22'},
          {'episode_number': 2, 'air_date': '2004-09-29'},
        ],
      },
    });
    store.cacheShow(show, language: 'fr');
    store.markEpisodes(show, [show.episodes.first], device: 'test');

    Future<void> home() async {
      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: [
            formFactorProvider.overrideWithValue(FormFactor.desktop),
            catalogStoreProvider.overrideWithValue(store),
          ],
          child: const ByTheFireTvApp(),
        ),
      );
      await tester.pump();
    }

    await home();
    expect(find.text('Lost · S04E02'), findsOneWidget);
    expect(find.text('Épisodes suivants'), findsNothing);

    // « Continuer » hidden: its next episode is the only way to it.
    saveHomeRows(store, [
      for (final (row, _) in homeRows(store))
        (row, row != HomeRow.continueWatching),
    ]);
    await home();
    expect(find.text('Épisodes suivants'), findsOneWidget);
    expect(find.text('S01E02'), findsOneWidget);
  });

  testWidgets('a long press takes a work out of « Continuer » and « En '
      'cours », until it is played again', (tester) async {
    final store = (await tester.runAsync(playlist))!;
    addTearDown(store.close);
    final source = store.sources().single.id;
    final series = store.items(source, ContentKind.series);
    void played(String title, DateTime at) {
      final show = series.firstWhere((e) => e.title.contains(title));
      store.saveProgress(
        PlaybackProgress(
          sourceId: source,
          kind: ContentKind.episode,
          externalId: '$title-1',
          parentId: show.externalId,
          groupKey: show.groupKey,
          label: '$title · S01E01',
          position: const Duration(minutes: 10),
          duration: const Duration(minutes: 40),
          updatedAt: at,
        ),
      );
    }

    Future<void> home() async {
      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: [
            formFactorProvider.overrideWithValue(FormFactor.desktop),
            catalogStoreProvider.overrideWithValue(store),
          ],
          child: const ByTheFireTvApp(),
        ),
      );
      await tester.pump();
    }

    Future<void> remove(String on) async {
      await tester.ensureVisible(find.text(on));
      await tester.pumpAndSettle();
      await tester.longPress(find.text(on));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Retirer de « Continuer »'));
      await tester.pumpAndSettle();
    }

    played('Dark', DateTime(2026, 12, 14));
    played('Lost', DateTime(2026, 12, 15));
    final seen = series.firstWhere((e) => e.title.contains('Lost'));
    store.saveProgress(
      PlaybackProgress(
        sourceId: source,
        kind: ContentKind.episode,
        externalId: 'Lost-2',
        parentId: seen.externalId,
        groupKey: seen.groupKey,
        position: const Duration(minutes: 40),
        duration: const Duration(minutes: 40),
        updatedAt: DateTime(2026, 12, 13),
      ),
    );
    await home();
    // Lost in the large card, Dark in the row.
    await remove('Dark · S01E01');
    expect(find.text('Continuer'), findsNothing);
    expect(find.text('Lost · S01E01'), findsOneWidget);
    await remove('Reprendre');
    expect(find.text('Reprendre'), findsNothing);
    // Out of « En cours » too; the episode seen to the end stays seen.
    expect(store.continueWatching(source), isEmpty);
    expect(store.lastPlayed(source).single.finished, isTrue);

    // Still out at the next start; back once played.
    await home();
    expect(find.text('Reprendre'), findsNothing);
    played('Dark', DateTime(2026, 12, 16));
    await home();
    expect(find.text('Dark · S01E01'), findsOneWidget);
    expect(find.text('Lost · S01E01'), findsNothing);
  });

  testWidgets('holding OK on the remote opens the menu of « Continuer », and '
      'chooses nothing by itself', (tester) async {
    final store = (await tester.runAsync(playlist))!;
    addTearDown(store.close);
    final source = store.sources().single.id;
    for (final (i, show) in store.items(source, ContentKind.series).indexed) {
      store.saveProgress(
        PlaybackProgress(
          sourceId: source,
          kind: ContentKind.episode,
          externalId: '${show.title}-1',
          parentId: show.externalId,
          groupKey: show.groupKey,
          label: '${show.title} · S01E01',
          position: const Duration(minutes: 10),
          duration: const Duration(minutes: 40),
          updatedAt: DateTime(2026, 12, 14 + i),
        ),
      );
    }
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
    final label = store.continueWatching(source).last.label!;
    final card = find.descendant(
      of: find.byType(CardRow),
      matching: find.text(label),
    );
    await tester.ensureVisible(card);
    Focus.of(tester.element(card)).requestFocus();
    await tester.pumpAndSettle();
    // The image and the card above came: the focus is still there.
    expect(Focus.of(tester.element(card)).hasFocus, isTrue);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.select);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    for (var i = 0; i < 5; i++) {
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.select);
    }
    await tester.sendKeyUpEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(find.text('Retirer de « Continuer »'), findsOneWidget);
    expect(store.continueWatching(source), hasLength(2));
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(card, findsNothing);
    expect(store.continueWatching(source), hasLength(1));
  });

  testWidgets('a film begun under another name than its first version leaves '
      '« Continuer »', (tester) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = CatalogStore.inMemory();
    addTearDown(store.close);
    final source = store.addSource(name: 'Test', url: 'x');
    await tester.runAsync(
      () async => importPlaylist(store, source, [
        Entry.movie('EN | MOVIES', 'Wrath of the Titans (2012)'),
        Entry.movie('MULTI | MOVIES', 'La Colère des Titans (2012)'),
        Entry.movie('EN | MOVIES', 'Alien (1979)'),
      ]),
    );
    store.setSetting(
      ImportController.rulesSettingKey(source),
      '${TitleParser.rulesVersion}',
    );
    final films = store.items(source, ContentKind.movie);
    CatalogItem of(String title) =>
        films.firstWhere((e) => e.title.contains(title));
    store.setManualMatch(
      [of('Wrath').groupKey, of('Colère').groupKey],
      const TmdbCandidate(
        id: 57165,
        title: 'La Colère des Titans',
        originalTitle: 'Wrath of the Titans',
      ),
    );
    for (final (i, title) in ['Colère', 'Alien'].indexed) {
      final film = of(title);
      store.saveProgress(
        PlaybackProgress(
          sourceId: source,
          kind: ContentKind.movie,
          externalId: film.externalId,
          groupKey: film.groupKey,
          label: 'Version $title',
          position: const Duration(minutes: 10),
          duration: const Duration(minutes: 100),
          updatedAt: DateTime(2026, 12, 14 + i),
        ),
      );
    }
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          formFactorProvider.overrideWithValue(FormFactor.mobile),
          catalogStoreProvider.overrideWithValue(store),
        ],
        child: const ByTheFireTvApp(),
      ),
    );
    await tester.pump();
    await tester.ensureVisible(find.text('Version Colère'));
    await tester.pumpAndSettle();
    await tester.longPress(find.text('Version Colère'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Retirer de « Continuer »'));
    await tester.pumpAndSettle();
    expect(find.text('Version Colère'), findsNothing);
    expect(store.continueWatching(source).single.label, 'Version Alien');
  });

  testWidgets('on a phone, the title has more room than the image and '
      '« Chercher » is whole', (tester) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = (await tester.runAsync(playlist))!;
    addTearDown(store.close);
    final source = store.sources().single.id;
    final lost = store.items(source, ContentKind.series).first;
    store.saveProgress(
      PlaybackProgress(
        sourceId: source,
        kind: ContentKind.episode,
        externalId: 'Lost-1',
        parentId: lost.externalId,
        groupKey: lost.groupKey,
        label: 'Lost · S01E01',
        position: const Duration(minutes: 10),
        duration: const Duration(minutes: 40),
        updatedAt: DateTime(2026),
      ),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          formFactorProvider.overrideWithValue(FormFactor.mobile),
          catalogStoreProvider.overrideWithValue(store),
        ],
        child: const ByTheFireTvApp(),
      ),
    );
    await tester.pump();
    final title = tester.getRect(find.text('Reprendre')).left;
    expect(title, lessThan(180));
    final search = find.text('Chercher');
    expect(
      find.ancestor(
        of: search,
        matching: find.byWidgetPredicate(
          (w) =>
              w is SingleChildScrollView &&
              w.scrollDirection == Axis.horizontal,
        ),
      ),
      findsNothing,
    );
    expect(tester.getRect(search).right, lessThan(360));
    expect(tester.takeException(), isNull);
  });

  testWidgets('« Épisodes suivants » has only the series being watched', (
    tester,
  ) async {
    final store = (await tester.runAsync(playlist))!;
    addTearDown(store.close);
    final source = store.sources().single.id;
    final series = store.items(source, ContentKind.series);

    TmdbShow follow(int id, String title, LibraryStatus status) {
      final item = series.firstWhere((e) => e.title.contains(title));
      store.setManualMatch([
        item.groupKey,
      ], TmdbCandidate(id: id, title: title, originalTitle: title));
      store.putInLibrary(
        LibraryEntry(
          kind: TmdbKind.tv,
          tmdbId: id,
          status: status,
          title: title,
          addedAt: DateTime(2026),
        ),
      );
      final show = TmdbShow.fromJson({
        'id': id,
        'name': title,
        'status': 'Ended',
        'seasons': [
          {'season_number': 1},
        ],
        'season/1': {
          'season_number': 1,
          'episodes': [
            {'episode_number': 1, 'air_date': '2004-09-22'},
            {'episode_number': 2, 'air_date': '2004-09-29'},
            {'episode_number': 3, 'air_date': '2004-10-06'},
          ],
        },
      });
      store.cacheShow(show, language: 'fr');
      return show;
    }

    Map<String, bool> watching() => {
      for (final w in store.followedWorks(source)) w.entry.title: w.watching,
    };

    final lost = follow(4607, 'Lost', LibraryStatus.following);
    follow(70523, 'Dark', LibraryStatus.following);
    // « Je regarde », but nothing seen yet.
    expect(watching(), {'Lost': false, 'Dark': false});
    store.markEpisodes(lost, [lost.episodes.first], device: 'test');
    expect(watching(), {'Lost': true, 'Dark': false});

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          formFactorProvider.overrideWithValue(FormFactor.desktop),
          catalogStoreProvider.overrideWithValue(store),
        ],
        child: const ByTheFireTvApp(),
      ),
    );
    await tester.pump();
    final row = find.ancestor(
      of: find.text('Épisodes suivants'),
      matching: find.byType(CardRow),
    );
    final card = find.descendant(of: row, matching: find.text('S01E02'));
    expect(find.descendant(of: row, matching: find.text('Lost')), findsWidgets);
    expect(find.descendant(of: row, matching: find.text('Dark')), findsNothing);

    // Taken out by a long press, until another episode is seen.
    await tester.ensureVisible(card);
    await tester.pumpAndSettle();
    await tester.longPress(card);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Retirer de « Épisodes suivants »'));
    await tester.pumpAndSettle();
    expect(find.text('Épisodes suivants'), findsNothing);
    expect(watching()['Lost'], isTrue);
    store.markEpisodes(lost, [lost.episodes[1]], device: 'test');
    ProviderScope.containerOf(tester.element(find.byType(HomeRows)))
        .read(userDataRevisionProvider.notifier)
        .bump();
    await tester.pumpAndSettle();
    expect(find.text('S01E03'), findsOneWidget);

    // Put back in « À voir »: no longer being watched.
    store.putInLibrary(
      store
          .libraryEntry(TmdbKind.tv, 4607)!
          .copyWith(status: LibraryStatus.watchlist),
    );
    expect(watching()['Lost'], isFalse);
  });

  for (final factor in [FormFactor.tv, FormFactor.desktop]) {
    testWidgets('a whole series marked watched (${factor.name})', (
      tester,
    ) async {
      final store = (await tester.runAsync(playlist))!;
      addTearDown(store.close);
      final source = store.sources().single.id;
      final series = store.items(source, ContentKind.series);
      CatalogItem of(String title) =>
          series.firstWhere((e) => e.title.contains(title));
      store.setManualMatch([
        of('Lost').groupKey,
      ], const TmdbCandidate(id: 4607, title: 'Lost', originalTitle: 'Lost'));
      // The third episode is not in the playlist, the fourth not out yet.
      store.cacheShow(
        TmdbShow.fromJson({
          'id': 4607,
          'name': 'Lost',
          'seasons': [
            {'season_number': 1},
          ],
          'season/1': {
            'season_number': 1,
            'episodes': [
              for (final n in [1, 2, 3])
                {'episode_number': n, 'air_date': '2004-09-2$n'},
              {'episode_number': 4, 'air_date': '2999-01-01'},
            ],
          },
        }),
        language: 'fr',
      );

      Future<void> markAll(String title) async {
        await tester.pumpWidget(
          ProviderScope(
            key: UniqueKey(),
            overrides: [
              formFactorProvider.overrideWithValue(factor),
              catalogStoreProvider.overrideWithValue(store),
              tmdbSheetProvider.overrideWith((ref, key) async => null),
              similarWorksProvider.overrideWith((ref, key) async => const []),
              tmdbSeasonProvider.overrideWith((ref, key) async => const {}),
              seriesDetailsProvider.overrideWith(
                (ref, key) async => SeriesDetails(
                  seasons: {
                    1: [
                      for (final n in [1, if (title == 'Lost') 2])
                        SeriesEpisode(
                          id: '$title-$n',
                          season: 1,
                          number: n,
                          title: 'Épisode $n',
                        ),
                    ],
                  },
                ),
              ),
            ],
            child: MaterialApp(
              home: WorkScreen(
                item: store
                    .items(source, ContentKind.series)
                    .firstWhere((e) => e.title.contains(title)),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Série entièrement vue'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Marquer vue'));
        await tester.pumpAndSettle();
        expect(find.text('Série entièrement vue'), findsNothing);
      }

      await markAll('Lost');
      expect(store.watchedEpisodes(4607), {
        for (final n in [1, 2, 3]) WatchTarget.episode(4607, 1, n),
      });
      expect(
        store.libraryEntry(TmdbKind.tv, 4607)?.status,
        LibraryStatus.following,
      );

      // Without a TMDB entry: kept in this playlist.
      await markAll('Dark');
      expect(
        store
            .progressOfWork(source, of('Dark').groupKey)
            .values
            .single
            .finished,
        isTrue,
      );
    });
  }
}
