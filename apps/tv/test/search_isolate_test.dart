import 'dart:io';

import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_tv/src/data/providers.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/playlist.dart';

void main() {
  test('the search runs off the UI isolate, on the same catalog', () async {
    final dir = Directory.systemTemp.createTempSync('btf_search');
    addTearDown(() => dir.deleteSync(recursive: true));
    final path = '${dir.path}/catalog.db';
    final store = CatalogStore.open(path);
    addTearDown(store.close);
    final source = store.addSource(name: 'T', url: 'x');
    importPlaylist(store, source, const [
      Entry.movie('EN | MOVIES', 'EN| Wrath of the Titans (2012)', id: '1'),
    ]);
    store.db.execute(
      'INSERT INTO tmdb_matches (group_key, tmdb_id, title, checked_at) '
      "SELECT group_key, 57165, 'La Colère des Titans', 0 FROM items",
    );

    Future<List<SearchResult>> search(Set<ContentKind> kinds) =>
        searchInIsolate(
          path,
          'colere des titans',
          kinds: kinds,
          languages: const ['fr'],
          limit: 80,
        );
    final hit = (await search({})).single;
    expect(hit.title, 'La Colère des Titans');
    expect(store.item(hit.versions.single.itemId), isNotNull);
    expect(await search({ContentKind.series}), isEmpty);
  });
}
