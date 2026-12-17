import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_tv/src/data/providers.dart';
import 'package:btf_tv/src/platform/form_factor.dart';
import 'package:btf_tv/src/ui/followed_screen.dart';
import 'package:btf_tv/src/ui/watch_journal_screen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  for (final factor in FormFactor.values) {
    testWidgets('the history opens from « Suivie » (${factor.name})', (
      tester,
    ) async {
      final store = CatalogStore.inMemory();
      addTearDown(store.close);
      store.logWatch(
        const WatchTarget.movie(27205),
        device: 'test',
        title: 'Inception',
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            formFactorProvider.overrideWithValue(factor),
            catalogStoreProvider.overrideWithValue(store),
          ],
          child: const MaterialApp(home: Scaffold(body: FollowedScreen())),
        ),
      );
      await tester.pump();
      await tester.tap(find.text('Historique'));
      await tester.pumpAndSettle();
      expect(find.byType(WatchJournalScreen), findsOneWidget);
      expect(find.text('Inception'), findsOneWidget);
    });
  }
}
