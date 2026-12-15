import 'dart:io';

import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_tracker/btf_tracker.dart';
import 'package:btf_tv/main.dart';
import 'package:btf_tv/src/data/providers.dart';
import 'package:btf_tv/src/platform/form_factor.dart';
import 'package:btf_tv/src/ui/followed_screen.dart';
import 'package:btf_tv/src/ui/tracking_screen.dart';
import 'package:btf_tv/src/ui/watch_link.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _Secrets extends AppSecrets {
  @override
  Future<String?> tmdbKey() async => null;

  @override
  Future<String?> googleRefreshToken() async => null;
}

Widget _app(CatalogStore store, FormFactor formFactor) => ProviderScope(
  overrides: [
    formFactorProvider.overrideWithValue(formFactor),
    catalogStoreProvider.overrideWithValue(store),
    appSecretsProvider.overrideWithValue(_Secrets()),
    ...trackerOverrides,
  ],
  child: const ByTheFireTvApp(),
);

/// A playlist with one film, known of TMDB.
Future<CatalogStore> _store() async {
  final store = CatalogStore.inMemory();
  final id = store.addSource(kind: SourceKind.m3u, name: 'Test', url: 'x');
  final dir = await Directory.systemTemp.createTemp('btf');
  final file = File('${dir.path}/list.m3u');
  await file.writeAsString(
    '#EXTM3U\n'
    '#EXTINF:-1 group-title="FR| FILMS",FR| Inception (2010)\n'
    'http://example.com/movie/u/p/1.mkv',
  );
  await M3uImporter(store: store, sourceId: id, location: file.path).run();
  store.setSetting(
    ImportController.rulesSettingKey(id),
    '${TitleParser.rulesVersion}',
  );
  await dir.delete(recursive: true);
  return store;
}

void main() {
  Future<CatalogStore> open(WidgetTester tester, FormFactor factor) async {
    final store = (await tester.runAsync(_store))!;
    addTearDown(store.close);
    await tester.pumpWidget(_app(store, factor));
    await tester.pump();
    final tab = factor.isMobile
        ? find.byIcon(Icons.bookmark_border)
        : find.text('Suivie');
    await tester.tap(tab.first);
    await tester.pumpAndSettle();
    return store;
  }

  for (final factor in [FormFactor.mobile, FormFactor.desktop]) {
    testWidgets('« Suivie » holds the tracker (${factor.name})', (
      tester,
    ) async {
      if (factor.isMobile) {
        tester.view.physicalSize = const Size(360, 780);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
      }
      await open(tester, factor);
      expect(find.byType(FollowedScreen), findsOneWidget);

      await tester.tap(find.text('À suivre'));
      await tester.pumpAndSettle();
      expect(find.byType(UpNextScreen), findsOneWidget);

      await tester.ensureVisible(find.text('Bibliothèque'));
      await tester.tap(find.text('Bibliothèque'));
      await tester.pumpAndSettle();
      expect(find.byType(LibraryScreen), findsOneWidget);

      await tester.tap(find.byTooltip('Statistiques'));
      await tester.pumpAndSettle();
      expect(find.byType(StatsScreen), findsOneWidget);
    });
  }

  testWidgets('Android TV keeps its simple list', (tester) async {
    await open(tester, FormFactor.tv);
    expect(find.byType(FollowedScreen), findsOneWidget);
    expect(find.byType(TrackingScreen), findsNothing);
    expect(find.text('Bibliothèque'), findsNothing);
  });

  testWidgets('an empty list leads to the search, each time', (tester) async {
    await open(tester, FormFactor.mobile);
    await tester.tap(find.text('À suivre'));
    await tester.pumpAndSettle();
    final container = ProviderScope.containerOf(
      tester.element(find.byType(UpNextScreen)),
    );
    for (var i = 0; i < 2; i++) {
      container.read(trackerTabProvider.notifier).show(TrackerTab.search);
      await tester.pumpAndSettle();
      expect(find.byType(SearchScreen), findsOneWidget);
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(find.byType(SearchScreen), findsNothing);
    }
  });

  testWidgets('« Regarder » opens the work in this app', (tester) async {
    await open(tester, FormFactor.mobile);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(TrackingScreen)),
    );
    final opened = await container.read(linkOpenerProvider)(
      watchUri(TmdbKind.movie, 27205),
    );
    await tester.pumpAndSettle();
    expect(opened, isTrue);
    expect(
      tester.widget<WatchLinkScreen>(find.byType(WatchLinkScreen)).link.tmdbId,
      27205,
    );
  });
}
