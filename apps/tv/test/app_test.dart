import 'dart:io';

import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_tv/main.dart';
import 'package:btf_tv/src/data/providers.dart';
import 'package:btf_tv/src/platform/form_factor.dart';
import 'package:btf_tv/src/ui/player_screen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Widget _app(CatalogStore store, FormFactor formFactor) => ProviderScope(
  overrides: [
    formFactorProvider.overrideWithValue(formFactor),
    catalogStoreProvider.overrideWithValue(store),
  ],
  child: const ByTheFireTvApp(),
);

Future<CatalogStore> _storeWithChannels(int count) async {
  final store = CatalogStore.inMemory();
  final id = store.addSource(kind: SourceKind.m3u, name: 'Test', url: 'x');
  final dir = await Directory.systemTemp.createTemp('btf');
  final file = File('${dir.path}/list.m3u');
  await file.writeAsString(
    [
      '#EXTM3U',
      for (var i = 1; i <= count; i++) ...[
        '#EXTINF:-1 group-title="FR| INFO",FR| Chaîne $i HD',
        'http://example.com/live/$i.ts',
      ],
    ].join('\n'),
  );
  await M3uImporter(store: store, sourceId: id, location: file.path).run();
  await dir.delete(recursive: true);
  return store;
}

void main() {
  testWidgets('without a source, the app invites to add one', (tester) async {
    final store = CatalogStore.inMemory();
    addTearDown(store.close);
    await tester.pumpWidget(_app(store, FormFactor.desktop));
    expect(find.text('By The Fire TV'), findsOneWidget);
    expect(find.text('Ajouter une source'), findsOneWidget);
  });

  testWidgets('live TV lists categories and channels', (tester) async {
    final store = (await tester.runAsync(() => _storeWithChannels(250)))!;
    addTearDown(store.close);
    await tester.pumpWidget(_app(store, FormFactor.tv));
    await tester.pump();
    expect(find.text('Toutes les chaînes'), findsOneWidget);
    expect(find.text('FR| INFO'), findsOneWidget);
    expect(find.text('Chaîne 1'), findsOneWidget);
    expect(find.text('FR'), findsWidgets);
    expect(find.text('HD'), findsWidgets);
  });

  test('the zapping playlist reads channels page by page', () async {
    final store = await _storeWithChannels(250);
    addTearDown(store.close);
    final source = store.sources().single;
    final playlist = LivePlaylist(store, source.id, null);
    expect(playlist.length, 250);
    expect(playlist[0]!.title, 'Chaîne 1');
    expect(playlist[149]!.title, 'Chaîne 150');
    expect(playlist[249]!.title, 'Chaîne 250');
    expect(playlist[250], isNull);
    expect(playlist[-1], isNull);
  });
}
