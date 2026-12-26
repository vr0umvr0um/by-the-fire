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

  group('a film the playlist names in English', () {
    late CatalogStore store;

    setUp(() {
      store = CatalogStore.inMemory();
      final id = store.addSource(name: 'T', url: 'x');
      importPlaylist(store, id, const [
        Entry.movie('EN | MOVIES', 'EN| Wrath of the Titans (2012)', id: '1'),
        Entry.movie('DE | FILME', 'DE| Zorn der Titanen (2012)', id: '2'),
        Entry.movie('EN | MOVIES', 'EN| Heart (2009)', id: '3'),
        Entry.series('EN | SERIES', 'EN| Money Heist', id: '4'),
      ]);
      void match(String name, int tmdbId, String title, String original) =>
          store.db.execute(
            'INSERT INTO tmdb_matches (group_key, tmdb_id, title, '
            'original_title, checked_at) SELECT group_key, ?, ?, ?, 0 '
            'FROM items WHERE title = ?',
            [tmdbId, title, original, name],
          );
      const wrath = 'Wrath of the Titans';
      match(wrath, 57165, 'La Colère des Titans', wrath);
      match('Zorn der Titanen', 57165, 'La Colère des Titans', wrath);
      match('Heart', 12, 'Un cœur [à] prendre', 'Heart');
      // Same number as the film: TMDB counts films and series apart.
      match('Money Heist', 57165, 'La Casa de Papel', 'La casa de papel');
    });
    tearDown(() => store.close());

    test('is found by its French title, with every version', () {
      for (final q in ['colere des titans', 'COLÈRE', 'la colère']) {
        final hit = store.search(q).single;
        expect(hit.title, 'La Colère des Titans', reason: q);
        expect(hit.originalTitle, 'Wrath of the Titans');
        expect(hit.kind, ContentKind.movie);
        expect(hit.versions, hasLength(2));
      }
      expect(store.search('coeur').single.title, 'Un cœur [à] prendre');
      // Words being typed: « co » is the start of « cœur ».
      expect(store.search('prendre co'), hasLength(1));
      expect(store.search('[à]prendre*'), isEmpty);
    });

    test('is found even if one of its versions has no TMDB title', () {
      store.db.execute(
        'UPDATE tmdb_matches SET title = NULL WHERE group_key = '
        "(SELECT group_key FROM items WHERE title = 'Wrath of the Titans')",
      );
      expect(store.search('colere').single.versions, hasLength(2));
    });

    test('is still found by the name of the playlist, once', () {
      expect(store.search('wrath').single.title, 'Wrath of the Titans');
      expect(store.search('titans').single.versions, hasLength(2));
    });

    test('follows the filters, and what is hidden', () {
      expect(store.search('colere', kinds: {ContentKind.series}), isEmpty);
      expect(store.search('colere', languages: {'de'}), hasLength(1));
      expect(store.search('colere', languages: {'it'}), isEmpty);
      store.db.execute(
        'INSERT INTO item_edits (source_id, kind, external_id, '
        "hidden) SELECT source_id, kind, external_id, 1 FROM items "
        "WHERE title = 'Heart'",
      );
      expect(store.search('coeur'), isEmpty);
    });
  });
}
