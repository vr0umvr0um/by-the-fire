import 'package:btf_catalog/btf_catalog.dart';
import 'package:test/test.dart';

import 'support/playlist.dart';

void main() {
  test('titles beginning with the search come first', () async {
    final store = CatalogStore.inMemory();
    addTearDown(store.close);
    final id = store.addSource(name: 'T', url: 'x');
    importPlaylist(store, id, [
      for (final (i, (g, t)) in [
        ('FR | FILMS', 'Planet Dune'),
        ('FR | FILMS', 'Dune Part Two'),
        ('DE | FILME', 'Dune 1984'),
      ].indexed)
        Entry.movie(g, t, id: '$i'),
    ]);
    expect([for (final r in store.search('dune')) r.title].last, 'Planet Dune');
    // In the user's language first, but a title that begins with the search
    // stays before one that only contains it.
    expect(
      [
        for (final r in store.search('dune', preferredLanguages: ['fr']))
          r.title,
      ],
      ['Dune Part Two', 'Dune', 'Planet Dune'],
    );
  });
}
