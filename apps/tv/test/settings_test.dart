import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_tv/src/data/providers.dart';
import 'package:btf_tv/src/data/source_secrets.dart';
import 'package:btf_tv/src/platform/display_rate.dart';
import 'package:btf_tv/src/platform/form_factor.dart';
import 'package:btf_tv/src/ui/settings_screen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// TMDB, answering with [status] once [gate] opens.
class _SlowTmdb extends Fake
    implements HttpOverrides, HttpClient, HttpClientRequest {
  _SlowTmdb(this.status);

  final int status;
  final gate = Completer<void>();

  @override
  HttpClient createHttpClient(SecurityContext? context) => this;

  @override
  set connectionTimeout(Duration? value) {}

  @override
  Future<HttpClientRequest> getUrl(Uri url) async => this;

  @override
  HttpHeaders get headers => _NoHeaders();

  @override
  Future<HttpClientResponse> close({bool force = false}) async {
    await gate.future;
    return _Answer(status);
  }
}

class _NoHeaders extends Fake implements HttpHeaders {
  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {}
}

class _Answer extends StreamView<List<int>> implements HttpClientResponse {
  _Answer(this.statusCode) : super(Stream.value(utf8.encode('{}')));

  @override
  final int statusCode;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Secrets extends SourceSecrets {
  String? saved;

  @override
  Future<String?> tmdbKey() async => saved;

  @override
  Future<void> saveTmdbKey(String? key) async => saved = key;
}

void main() {
  late CatalogStore store;
  late _Secrets secrets;

  Future<void> open(WidgetTester tester, FormFactor device) async {
    store = CatalogStore.inMemory();
    secrets = _Secrets();
    addTearDown(store.close);
    // Everything at once: the list only builds what is on screen.
    tester.view.physicalSize = const Size(1200, 6000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          formFactorProvider.overrideWithValue(device),
          sourceSecretsProvider.overrideWithValue(secrets),
          catalogStoreProvider.overrideWithValue(store),
        ],
        child: const MaterialApp(home: Scaffold(body: SettingsScreen())),
      ),
    );
    await tester.pump();
  }

  testWidgets('a source being counted is not said to be empty', (tester) async {
    final store = CatalogStore.inMemory();
    addTearDown(store.close);
    store.addSource(name: 'Test', url: 'x');
    final counts = Completer<Map<ContentKind, int>>();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          formFactorProvider.overrideWithValue(FormFactor.desktop),
          catalogStoreProvider.overrideWithValue(store),
          sourceCountsProvider.overrideWith((ref, id) => counts.future),
        ],
        child: const MaterialApp(home: Scaffold(body: SettingsScreen())),
      ),
    );
    await tester.pump();
    expect(find.text('Vide'), findsNothing);
    expect(find.text('Comptage…'), findsOneWidget);
    counts.complete(const {});
    await tester.pumpAndSettle();
    expect(find.text('Vide'), findsOneWidget);
    expect(find.text('Comptage…'), findsNothing);
  });

  testWidgets('a TMDB key given up is not there when asked again', (
    tester,
  ) async {
    await open(tester, FormFactor.desktop);
    await tester.tap(find.text('Ajouter une clé TMDB'));
    await tester.pump();
    // The tests have no network: the key cannot be checked.
    await tester.enterText(find.byType(TextField), 'abandon');
    await tester.tap(find.text('Enregistrer'));
    await tester.pumpAndSettle();
    final error = find.text('TMDB ne répond pas. Réessaie plus tard.');
    expect(error, findsOneWidget);

    await tester.tap(find.text('Annuler'));
    await tester.pump();
    await tester.tap(find.text('Ajouter une clé TMDB'));
    await tester.pump();
    expect(error, findsNothing);
    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.controller!.text, isEmpty);
  });

  for (final (status, answer) in [(200, 'accepted'), (401, 'refused')]) {
    testWidgets('a TMDB key given up while checked, then $answer', (
      tester,
    ) async {
      final tmdb = _SlowTmdb(status);
      final before = HttpOverrides.current;
      HttpOverrides.global = tmdb;
      addTearDown(() => HttpOverrides.global = before);
      await open(tester, FormFactor.desktop);
      await tester.tap(find.text('Ajouter une clé TMDB'));
      await tester.pump();
      await tester.enterText(find.byType(TextField), 'abandon');
      await tester.tap(find.text('Enregistrer'));
      await tester.pump();
      expect(find.text('Vérification…'), findsOneWidget);
      await tester.tap(find.text('Annuler'));
      await tester.pump();
      // Asked again before TMDB answers.
      await tester.tap(find.text('Ajouter une clé TMDB'));
      await tester.pump();
      await tester.enterText(find.byType(TextField), 'autre');
      tmdb.gate.complete();
      await tester.pumpAndSettle();

      expect(secrets.saved, isNull);
      expect(find.textContaining('Clé refusée'), findsNothing);
      expect(find.text('Enregistrer'), findsOneWidget);
      final field = tester.widget<TextField>(find.byType(TextField));
      expect(field.controller!.text, 'autre');

      await tester.tap(find.text('Enregistrer'));
      await tester.pumpAndSettle();
      expect(secrets.saved, status == 200 ? 'autre' : isNull);
    });
  }

  testWidgets('on a phone, the names of the home rows have room', (
    tester,
  ) async {
    await open(tester, FormFactor.mobile);
    tester.view.physicalSize = const Size(360, 6000);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Rangées de l’accueil'));
    await tester.pumpAndSettle();
    final label = tester.renderObject<RenderBox>(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Téléchargements'),
      ),
    );
    // About 105 px in the font of the app.
    expect(label.constraints.maxWidth, greaterThanOrEqualTo(130));
  });

  /// What is stored after each of two touches on the switch [label].
  Future<List<String?>> switched(
    WidgetTester tester,
    String label,
    String key,
  ) async {
    final tile = find.widgetWithText(SwitchListTile, label);
    final before = tester.widget<SwitchListTile>(tile).value;
    final stored = <String?>[];
    for (var i = 0; i < 2; i++) {
      await tester.tap(tile);
      await tester.pump();
      stored.add(store.setting(key));
      expect(
        tester.widget<SwitchListTile>(tile).value,
        i == 0 ? !before : before,
      );
    }
    return stored;
  }

  testWidgets('a switch is stored only when it is not at its default', (
    tester,
  ) async {
    await open(tester, FormFactor.desktop);
    for (final (label, key) in [
      ('Réduire les animations', 'tv.reduceMotion'),
      ('Reprendre la dernière chaîne au lancement', 'tv.live.resume'),
      ('Inverser Haut et Bas pour zapper', 'tv.live.invertZap'),
      ('Désentrelacer les chaînes', 'tv.deinterlace'),
      ('Envoyer le son Dolby et DTS à l’ampli', 'tv.passthrough'),
    ]) {
      expect(await switched(tester, label, key), ['true', null]);
    }
  });

  testWidgets('on the TV, the refresh rate follows the video at first', (
    tester,
  ) async {
    await open(tester, FormFactor.tv);
    const label = 'Adapter la fréquence de l’écran à la vidéo';
    final tile = find.widgetWithText(SwitchListTile, label);
    expect(tester.widget<SwitchListTile>(tile).value, isTrue);
    await tester.tap(tile);
    await tester.pump();
    expect(store.setting(matchRateKey), 'false');
    await tester.tap(tile);
    await tester.pump();
    expect(store.setting(matchRateKey), isNull);
    expect(find.text('Désentrelacer les chaînes'), findsNothing);
  });

  testWidgets('a choice is stored only when it is not the usual one', (
    tester,
  ) async {
    await open(tester, FormFactor.desktop);
    for (final (title, key, usual, other, stored) in [
      ('Saut dans un film ou un épisode', 'tv.vod.step', '10 s', '30 s', '30'),
      ('Bandeau du lecteur affiché', 'tv.player.overlay', '4 s', '8 s', '8'),
      ('Jours de guide gardés', 'epg.days', '3 j', '7 j', '7'),
      ('Mise à jour des playlists', 'tv.refresh.hour', 'Auto', '6 h', '6'),
    ]) {
      final tile = find.widgetWithText(ListTile, title);
      Future<void> choose(String from, String to) async {
        await tester.tap(find.descendant(of: tile, matching: find.text(from)));
        await tester.pumpAndSettle();
        await tester.tap(find.text(to).last);
        await tester.pumpAndSettle();
      }

      await choose(usual, other);
      expect(store.setting(key), stored);
      await choose(other, usual);
      expect(store.setting(key), isNull);
    }
  });
}
