import 'package:btf_catalog/btf_catalog.dart';
import 'package:test/test.dart';

import 'support/playlist.dart';

void main() {
  test(
    'categories of the preferred languages first, until moved by hand',
    () async {
      final store = CatalogStore.inMemory();
      addTearDown(store.close);
      final id = store.addSource(name: 'T', url: 'x');
      importPlaylist(store, id, [
        for (final g in ['VIP | SPORT', 'AR | NEWS', 'FR | INFOS'])
          Entry.live(g, 'Chaîne $g'),
      ]);
      List<String> names() => [
        for (final c in store.categories(id, ContentKind.live)) c.name,
      ];
      expect(names(), ['VIP | SPORT', 'AR | NEWS', 'FR | INFOS']);
      store.preferredLanguages = ['fr'];
      expect(names(), ['FR | INFOS', 'VIP | SPORT', 'AR | NEWS']);
      // Moving one by hand: the order seen becomes the user's own.
      final ar = store
          .categories(id, ContentKind.live)
          .firstWhere((c) => c.name == 'AR | NEWS');
      store.moveCategory(id, ContentKind.live, ar.externalId, -1);
      expect(names(), ['FR | INFOS', 'AR | NEWS', 'VIP | SPORT']);
      final vip = store
          .categories(id, ContentKind.live)
          .firstWhere((c) => c.name == 'VIP | SPORT');
      store.moveCategoryToTop(id, ContentKind.live, vip.externalId);
      expect(names(), ['VIP | SPORT', 'FR | INFOS', 'AR | NEWS']);
    },
  );

  test('the home country of the language before other countries', () async {
    final store = CatalogStore.inMemory();
    addTearDown(store.close);
    final id = store.addSource(name: 'T', url: 'x');
    importPlaylist(store, id, [
      for (final g in [
        'VIP | SPORT',
        'AF | SENEGAL',
        'EU | FRANCE GENERALE',
        'FR | INFOS',
      ])
        Entry.live(g, 'Chaîne $g'),
    ]);
    store.preferredLanguages = ['fr'];
    expect(
      [for (final c in store.categories(id, ContentKind.live)) c.name],
      ['EU | FRANCE GENERALE', 'FR | INFOS', 'AF | SENEGAL', 'VIP | SPORT'],
    );
  });

  test('adult categories hidden once', () async {
    final store = CatalogStore.inMemory();
    addTearDown(store.close);
    final id = store.addSource(name: 'T', url: 'x');
    void import() => importPlaylist(store, id, const [
      Entry.live('FR | INFOS', 'FR: France 24'),
      Entry.live('XX | FOR ADULT', 'Nuit'),
    ]);
    import();
    List<String> names() => [
      for (final c in store.categories(id, ContentKind.live)) c.name,
    ];
    expect(names(), ['FR | INFOS']);
    expect(store.itemCount(id, ContentKind.live), 1);
    final adult = store
        .categories(id, ContentKind.live, includeHidden: true)
        .firstWhere((c) => c.name.startsWith('XX'));
    expect(adult.hidden, isTrue);
    store.setCategoryHidden(id, ContentKind.live, adult.externalId, false);
    import();
    expect(names(), ['FR | INFOS', 'XX | FOR ADULT']);
  });

  test('all the entries follow the order of the categories', () async {
    final store = CatalogStore.inMemory();
    addTearDown(store.close);
    final id = store.addSource(name: 'T', url: 'x');
    importPlaylist(store, id, [
      for (final (g, t) in [
        ('VIP | SPORT', 'Replay FIFA'),
        ('AR | FILMS', 'Film arabe'),
        ('FR | FILMS', 'Dune'),
        ('FR | FILMS', 'Inception'),
      ])
        Entry.movie(g, t),
    ]);
    store.preferredLanguages = ['fr'];
    const all = ['Dune', 'Inception', 'Replay FIFA', 'Film arabe'];
    expect([for (final i in store.items(id, ContentKind.movie)) i.title], all);
    // Paged across categories.
    expect([
      for (final i in store.items(id, ContentKind.movie, offset: 1, limit: 2))
        i.title,
    ], all.sublist(1, 3));
    expect([
      for (final w in store.workIds(id, ContentKind.movie))
        store.item(w)!.title,
    ], all);
  });
}
