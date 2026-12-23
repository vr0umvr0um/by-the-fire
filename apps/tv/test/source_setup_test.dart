import 'dart:async';
import 'dart:io';

import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_tv/src/data/providers.dart';
import 'package:btf_tv/src/data/source_secrets.dart';
import 'package:btf_tv/src/data/source_setup.dart';
import 'package:btf_tv/src/data/source_transfer.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

/// A vault whose writes fail [failures] times.
class _FlakyVault extends FlutterSecureStorage {
  _FlakyVault(this.failures);

  int failures;
  final values = <String, String>{};

  @override
  Future<void> write({
    required String key,
    required String? value,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (failures > 0) {
      failures--;
      throw const FormatException('Damaged vault file');
    }
    if (value == null) {
      values.remove(key);
    } else {
      values[key] = value;
    }
  }

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => values[key];
}

void main() {
  test('a pasted address loses its invisible characters', () {
    expect(
      cleanAddress(' ​http://example.com:8080﻿\n'),
      'http://example.com:8080',
    );
  });

  test('an unreachable server says why, never where', () {
    expect(
      unreachableReason(
        const SocketException(
          'Failed host lookup: x.example',
          osError: OSError('No such host is known.', 11001),
        ),
      ),
      startsWith('son nom est introuvable'),
    );
    expect(
      unreachableReason(
        const SocketException('x', osError: OSError('refused', 10061)),
      ),
      startsWith('la connexion est refusée'),
    );
    expect(unreachableReason(TimeoutException('t')), contains('délai'));
    expect(
      unreachableReason(const FormatException('<html>')),
      contains('serveur Xtream'),
    );
  });

  ProviderContainer container(_FlakyVault vault, CatalogStore store) {
    final c = ProviderContainer(
      overrides: [
        catalogStoreProvider.overrideWithValue(store),
        sourceSecretsProvider.overrideWithValue(SourceSecrets(vault)),
      ],
    );
    addTearDown(c.dispose);
    return c;
  }

  const draft = SourceDraft(kind: SourceKind.m3u, m3u: '/tmp/list.m3u');

  test('a vault that fails for good: no source without its link', () async {
    final store = CatalogStore.inMemory();
    addTearDown(store.close);
    final setup = container(_FlakyVault(99), store).read(sourceSetupProvider);
    await expectLater(
      setup.save(draft),
      throwsA(
        isA<SourceSetupException>().having(
          (e) => e.message,
          'message',
          startsWith('Impossible d’enregistrer les identifiants'),
        ),
      ),
    );
    expect(store.sources(), isEmpty);
  });

  test('the proxy is kept as host:port, a login in it is refused', () async {
    final store = CatalogStore.inMemory();
    addTearDown(store.close);
    final c = container(_FlakyVault(0), store);
    final id = store.addSource(kind: SourceKind.m3u, name: 'T', url: 'x');
    await c.read(sourceSecretsProvider).saveM3u(id, '/tmp/list.m3u');
    store.setSourceProxy(id, '192.168.1.20:8080');
    final sent = await c
        .read(sourceSetupProvider)
        .draftOf(store.sources().single);
    expect(sent!.proxy, '192.168.1.20:8080');

    await expectLater(
      c
          .read(sourceSetupProvider)
          .save(
            const SourceDraft(
              kind: SourceKind.m3u,
              m3u: '/tmp/autre.m3u',
              proxy: 'moi:secret@proxy.test:8080',
            ),
          ),
      throwsA(
        isA<SourceSetupException>().having(
          (e) => e.message,
          'message',
          allOf(startsWith('Proxy invalide'), isNot(contains('secret'))),
        ),
      ),
    );
    expect(store.sources(), hasLength(1));
  });

  test('the User-Agent of a source goes with it to another device', () async {
    final store = CatalogStore.inMemory();
    addTearDown(store.close);
    final c = container(_FlakyVault(0), store);
    final id = store.addSource(kind: SourceKind.m3u, name: 'T', url: 'x');
    await c.read(sourceSecretsProvider).saveM3u(id, '/tmp/list.m3u');
    store.setSourceHeaders(id, userAgent: ' VLC/3.0.20 ', referer: '');
    expect(store.sourceUserAgent(id), 'VLC/3.0.20');
    expect(store.sourceReferer(id), isNull);
    final draft = await c
        .read(sourceSetupProvider)
        .draftOf(store.sources().single);
    expect(draft!.userAgent, 'VLC/3.0.20');
    expect(draft.referer, isNull);
  });

  test('an Xtream source sent along keeps its live format', () async {
    final store = CatalogStore.inMemory();
    addTearDown(store.close);
    final c = container(_FlakyVault(0), store);
    final id = store.addSource(kind: SourceKind.xtream, name: 'X', url: 'x');
    await c
        .read(sourceSecretsProvider)
        .saveXtream(
          id,
          XtreamCredentials(
            server: 'http://exemple.test:8080',
            username: 'utilisateur',
            password: 'motdepasse',
          ),
        );
    store.setSourceLiveHls(id, true);
    final draft = await c
        .read(sourceSetupProvider)
        .draftOf(store.sources().single);
    expect(draft!.liveHls, isTrue);
  });
}
