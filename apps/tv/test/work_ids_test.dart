import 'dart:io';

import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_tv/src/data/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/playlist.dart';

void main() {
  // The lists of a real catalog are computed in a background isolate: what
  // is sent there must be sendable.
  test('work lists are computed off the UI isolate', () async {
    final dir = await Directory.systemTemp.createTemp('btf');
    addTearDown(() => dir.delete(recursive: true));
    final path = '${dir.path}/catalog.db';
    final store = CatalogStore.open(path);
    final id = store.addSource(name: 'T', url: 'x');
    importPlaylist(store, id, [
      for (final (g, t) in [
        ('VIP | SPORT', 'Replay FIFA'),
        ('FR | FILMS', 'Dune'),
        ('FR | FILMS', 'Inception'),
      ])
        Entry.movie(g, t),
    ]);
    store.close();

    final container = ProviderContainer(
      overrides: [
        dbPathProvider.overrideWithValue(path),
        preferredLanguagesProvider.overrideWithValue(['fr']),
      ],
    );
    addTearDown(container.dispose);
    final ids = await container.read(
      workIdsProvider((id, ContentKind.movie, null)).future,
    );
    // In the menu's order: the user's language before the provider's first
    // category, also in the isolate (it has a store of its own).
    final check = CatalogStore.open(path);
    addTearDown(check.close);
    expect(
      [for (final i in ids) check.item(i)!.title],
      ['Dune', 'Inception', 'Replay FIFA'],
    );
  });
}
