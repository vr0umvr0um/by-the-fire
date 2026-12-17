import 'dart:io';

import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_common/btf_common.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// A device whose network is not there yet.
class _NoNetwork extends HttpOverrides {
  var tries = 0;

  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      _NoNetworkClient(this);
}

class _NoNetworkClient extends Fake implements HttpClient {
  _NoNetworkClient(this.network);

  final _NoNetwork network;

  @override
  Future<HttpClientRequest> postUrl(Uri url) async {
    network.tries++;
    throw const SocketException('Failed host lookup');
  }

  @override
  void close({bool force = false}) {}
}

class _SignedIn extends AppSecrets {
  @override
  Future<String?> googleRefreshToken() async => 'refresh';
}

class _FakeUpdater extends Updater {
  _FakeUpdater() : super(trackerUpdates);

  var online = false;

  @override
  Future<String> notesOf([String? version]) async => online
      ? 'Les nouveautés'
      : throw const UpdateException('GitHub ne répond pas (403).');
}

void main() {
  testWidgets('offline at launch: tried again soon, then every ten minutes', (
    tester,
  ) async {
    final network = _NoNetwork();
    final before = HttpOverrides.current;
    HttpOverrides.global = network;
    addTearDown(() => HttpOverrides.global = before);
    final container = ProviderContainer(
      overrides: [
        catalogStoreProvider.overrideWithValue(CatalogStore.inMemory()),
        appSecretsProvider.overrideWithValue(_SignedIn()),
        googleClientProvider.overrideWithValue(
          const GoogleClient(id: 'id', secret: 'secret'),
        ),
      ],
    );
    container.listen(syncControllerProvider, (_, _) {});
    await tester.pump();
    expect(network.tries, 1);
    expect(container.read(syncControllerProvider).error, isNotNull);
    for (final (wait, tries) in const [(5, 2), (20, 3), (60, 4), (120, 4)]) {
      await tester.pump(Duration(seconds: wait));
      await tester.pump();
      expect(network.tries, tries);
    }
    container.dispose();
  });

  testWidgets('release notes out of reach: why, and another try', (
    tester,
  ) async {
    final updater = _FakeUpdater();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [updaterProvider(trackerUpdates).overrideWithValue(updater)],
        child: const MaterialApp(
          home: ReleaseNotesDialog(target: trackerUpdates),
        ),
      ),
    );
    await tester.pump();
    expect(find.textContaining('GitHub ne répond pas (403).'), findsOneWidget);
    updater.online = true;
    await tester.tap(find.text('Réessayer'));
    await tester.pump();
    await tester.pump();
    expect(find.text('Les nouveautés'), findsOneWidget);
    expect(find.text('Réessayer'), findsNothing);
  });
}
