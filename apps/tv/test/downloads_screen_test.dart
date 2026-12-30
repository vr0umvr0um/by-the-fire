import 'dart:io';

import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_tv/src/data/downloads.dart';
import 'package:btf_tv/src/data/providers.dart';
import 'package:btf_tv/src/platform/form_factor.dart';
import 'package:btf_tv/src/ui/downloads_screen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  Future<CatalogStore> open(
    WidgetTester tester,
    FormFactor device, {
    List<Override> overrides = const [],
    Directory? downloads,
  }) async {
    final store = CatalogStore.inMemory();
    addTearDown(store.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          formFactorProvider.overrideWithValue(device),
          catalogStoreProvider.overrideWithValue(store),
          defaultDownloadsDirProvider.overrideWith(
            (ref) async =>
                downloads ?? (throw const FileSystemException('none')),
          ),
          ...overrides,
        ],
        child: const MaterialApp(home: DownloadsScreen()),
      ),
    );
    await tester.pump();
    return store;
  }

  /// Lets the real writes on the disk go on between two frames.
  Future<void> written(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  testWidgets('« Wi-Fi uniquement » is on at first, and can be turned off', (
    tester,
  ) async {
    final store = await open(tester, FormFactor.mobile);
    const label = 'Télécharger en Wi-Fi uniquement';
    expect(
      tester
          .widget<SwitchListTile>(find.widgetWithText(SwitchListTile, label))
          .value,
      isTrue,
    );
    await tester.tap(find.text(label));
    await tester.pump();
    expect(store.setting(downloadWifiKey), 'false');
  });

  testWidgets('the folder is picked on a computer', (tester) async {
    final dir = Directory.systemTemp.createTempSync('btf_pick');
    addTearDown(() => dir.deleteSync(recursive: true));
    await open(
      tester,
      FormFactor.desktop,
      overrides: [
        downloadPlacesProvider.overrideWith((ref) async => const []),
        pickFolderProvider.overrideWithValue((from) async => dir.path),
      ],
    );
    await tester.tap(find.text('Dossier des téléchargements'));
    await written(tester);
    expect(find.text(dir.path), findsOneWidget);
  });

  testWidgets('a new folder: the videos already there can follow', (
    tester,
  ) async {
    final old = Directory.systemTemp.createTempSync('btf_old');
    final dir = Directory.systemTemp.createTempSync('btf_pick');
    addTearDown(() => old.deleteSync(recursive: true));
    addTearDown(() => dir.deleteSync(recursive: true));
    File('${old.path}/1-movie-7.json').writeAsStringSync(
      '{"source": 1, "kind": "movie", "id": "7", "title": "Film", "container": "mkv", '
      '"file": "Film.mkv"}',
    );
    File('${old.path}/Film.mkv').writeAsStringSync('vidéo');
    await open(
      tester,
      FormFactor.desktop,
      downloads: old,
      overrides: [
        downloadPlacesProvider.overrideWith((ref) async => const []),
        pickFolderProvider.overrideWithValue((from) async => dir.path),
      ],
    );
    await written(tester);
    await tester.tap(find.text('Dossier des téléchargements'));
    await written(tester);
    expect(
      find.text('Déplacer aussi la vidéo déjà téléchargée ?'),
      findsOneWidget,
    );
    await tester.tap(find.text('Déplacer'));
    await written(tester);
    expect(find.text('Vidéo déplacée.'), findsOneWidget);
    expect(File('${dir.path}/Film.mkv').existsSync(), isTrue);
    expect(old.listSync(), isEmpty);
  });

  testWidgets('a video, and a download cut off, are deleted once confirmed', (
    tester,
  ) async {
    final dir = Directory.systemTemp.createTempSync('btf_delete');
    addTearDown(() => dir.deleteSync(recursive: true));
    for (final (id, title) in [('7', 'Film'), ('8', 'Autre')]) {
      File('${dir.path}/1-movie-$id.json').writeAsStringSync(
        '{"source": 1, "kind": "movie", "id": "$id", "title": "$title", '
        '"container": "mkv", "file": "$title.mkv"}',
      );
    }
    File('${dir.path}/Film.mkv').writeAsStringSync('vidéo');
    File('${dir.path}/1-movie-8.part').writeAsStringSync('vid');
    await open(tester, FormFactor.desktop, downloads: dir);
    // Two descriptions to read, a few disk accesses each.
    for (var i = 0; i < 10 && find.text('Autre').evaluate().isEmpty; i++) {
      await written(tester);
    }
    Finder delete(String title) => find.descendant(
      of: find.widgetWithText(ListTile, title),
      matching: find.byTooltip('Supprimer le téléchargement'),
    );
    await tester.tap(delete('Film'));
    await written(tester);
    await tester.tap(find.text('Garder'));
    await written(tester);
    expect(File('${dir.path}/Film.mkv').existsSync(), isTrue);

    for (final title in ['Film', 'Autre']) {
      await tester.tap(delete(title));
      await written(tester);
      await tester.tap(find.text('Supprimer'));
      await written(tester);
      expect(find.text(title), findsNothing);
    }
    expect(dir.listSync(), isEmpty);
  });

  testWidgets('on Android, the folder is one of a few places', (tester) async {
    final dir = Directory.systemTemp.createTempSync('btf_pick');
    addTearDown(() => dir.deleteSync(recursive: true));
    final store = await open(
      tester,
      FormFactor.tv,
      overrides: [
        downloadPlacesProvider.overrideWith(
          (ref) async => [
            ('Dossier de l’application', Directory('${dir.path}/app')),
            ('Carte SD ou clé USB', Directory('${dir.path}/sd')),
          ],
        ),
      ],
    );
    await tester.tap(find.text('Dossier des téléchargements'));
    await tester.pumpAndSettle();
    expect(find.text('Dossier de l’application'), findsOneWidget);
    await tester.tap(find.text('Carte SD ou clé USB'));
    await written(tester);
    expect(store.setting(downloadDirsKey), '${dir.path}/sd');
    expect(find.text('${dir.path}/sd'), findsOneWidget);
  });

  test('the places of an Android device', () {
    final places = androidPlaces([
      Directory('/storage/emulated/0/Android/data/app.bythefire.tv/files'),
      Directory('/storage/1A2B-3C4D/Android/data/app.bythefire.tv/files'),
    ]);
    expect(
      [for (final (label, dir) in places) (label, dir.path)],
      [
        (
          'Dossier de l’application',
          '/storage/emulated/0/Android/data/app.bythefire.tv/files/By The Fire',
        ),
        (
          'Téléchargements de l’appareil',
          '/storage/emulated/0/Download/By The Fire',
        ),
        (
          'Carte SD ou clé USB',
          '/storage/1A2B-3C4D/Android/data/app.bythefire.tv/files/By The Fire',
        ),
      ],
    );
  });

  testWidgets('no Wi-Fi setting on a computer', (tester) async {
    await open(tester, FormFactor.desktop);
    expect(find.textContaining('Wi-Fi'), findsNothing);
  });
}
