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

  test('an address that does not answer gives way to a backup', () async {
    final dir = await Directory.systemTemp.createTemp('btf');
    addTearDown(() => dir.delete(recursive: true));
    final path = '${dir.path}/catalog.db';
    final backup = File('${dir.path}/backup.m3u');
    await backup.writeAsString(
      '#EXTM3U\n#EXTINF:-1 group-title="FR| INFO",FR| Info\nhttp://x/1.ts',
    );
    final store = CatalogStore.open(path);
    addTearDown(store.close);
    final id = store.addSource(kind: SourceKind.m3u, name: 'T', url: 'x');
    final vault = _FlakyVault(0);
    final secrets = SourceSecrets(vault);
    final gone = '${dir.path}/gone.m3u';
    await secrets.saveM3u(id, gone);
    await secrets.saveBackups(id, [backup.path]);
    final c = ProviderContainer(
      overrides: [
        catalogStoreProvider.overrideWithValue(store),
        dbPathProvider.overrideWithValue(path),
        sourceSecretsProvider.overrideWithValue(secrets),
      ],
    );
    addTearDown(c.dispose);
    await c.read(importControllerProvider.notifier).refresh(id);
    // The guide and TMDB look-ups it starts end before the container goes.
    await Future<void>.delayed(const Duration(milliseconds: 300));
    final status = c.read(importControllerProvider)[id]!;
    expect(status.error, isNull);
    expect(status.summary, contains('Adresse de secours utilisée'));
    expect(store.items(id, ContentKind.live).single.title, 'Info');
    // The backup is now the source's own; the old address waits its turn.
    expect(await secrets.m3uLocation(id), backup.path);
    expect(await secrets.backups(id), [gone]);
  });
}
