import 'dart:io';

import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_tv/src/data/providers.dart';
import 'package:btf_tv/src/platform/form_factor.dart';
import 'package:btf_tv/src/ui/work_screen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('episodes that cannot be read never show the password', (
    tester,
  ) async {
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
        retry: (_, _) => null,
        overrides: [
          formFactorProvider.overrideWithValue(FormFactor.tv),
          catalogStoreProvider.overrideWithValue(store),
          tmdbSheetProvider.overrideWith((ref, key) async => null),
          similarWorksProvider.overrideWith((ref, key) async => const []),
          seriesDetailsProvider.overrideWith(
            (ref, key) async => throw HttpException(
              'Connection closed',
              uri: Uri.parse('http://x/player_api.php?password=secret'),
            ),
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
    final message = find.textContaining(
      'Épisodes indisponibles',
      skipOffstage: false,
    );
    expect(message, findsOneWidget);
    expect(find.textContaining('secret', skipOffstage: false), findsNothing);
    expect(
      tester.widget<Text>(message).data,
      contains('la connexion a été coupée'),
    );
  });
}
