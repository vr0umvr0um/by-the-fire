import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_common/btf_common.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _NoSecrets extends AppSecrets {
  @override
  Future<void> saveGoogleRefreshToken(String? token) async {}
}

class _FakeSync extends SyncController {
  _FakeSync(this.initial);

  final SyncStatus initial;
  var connections = 0;

  @override
  SyncStatus build() => initial;

  @override
  Future<void> connect() async => connections++;
}

void main() {
  late CatalogStore store;
  setUp(() => store = CatalogStore.inMemory());
  tearDown(() => store.close());

  test('disconnecting keeps the dates of the last synchronisation', () async {
    store.saveSyncBase({'loved:["tv",1]': const SyncEntry('{}', 10)});
    final container = ProviderContainer(
      overrides: [
        catalogStoreProvider.overrideWithValue(store),
        appSecretsProvider.overrideWithValue(_NoSecrets()),
        syncControllerProvider.overrideWith(
          () => _FakeSync(const SyncStatus(available: true, connected: true)),
        ),
      ],
    );
    addTearDown(container.dispose);
    await container.read(syncControllerProvider.notifier).disconnect();
    expect(container.read(syncControllerProvider).connected, isFalse);
    expect(store.syncBase(), hasLength(1));
  });

  testWidgets('refused by Google: no « Connecté », a way to reconnect', (
    tester,
  ) async {
    final sync = _FakeSync(
      const SyncStatus(
        available: true,
        connected: true,
        refused: true,
        error: 'Google refuse l’accès (invalid_client) : reconnecte-toi.',
      ),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [syncControllerProvider.overrideWith(() => sync)],
        child: const MaterialApp(home: Scaffold(body: SyncSettingsTile())),
      ),
    );
    expect(find.text('Connecté.'), findsNothing);
    expect(find.text('Synchronisation arrêtée.'), findsOneWidget);
    expect(find.textContaining('invalid_client'), findsOneWidget);
    await tester.tap(find.text('Se reconnecter'));
    expect(sync.connections, 1);
  });
}
