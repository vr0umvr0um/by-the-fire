import 'dart:io';

import 'package:btf_catalog/btf_catalog.dart';
import 'package:test/test.dart';

void main() {
  test(
    'categories of the preferred languages first, until moved by hand',
    () async {
      final store = CatalogStore.inMemory();
      addTearDown(store.close);
      final id = store.addSource(kind: SourceKind.m3u, name: 'T', url: 'x');
      final dir = await Directory.systemTemp.createTemp('btf');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/list.m3u');
      await file.writeAsString(
        [
          '#EXTM3U',
          for (final g in ['VIP | SPORT', 'AR | NEWS', 'FR | INFOS'])
            '#EXTINF:-1 group-title="$g",Chaîne $g\nhttp://x/$g.ts',
        ].join('\n'),
      );
      await M3uImporter(store: store, sourceId: id, location: file.path).run();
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
    final id = store.addSource(kind: SourceKind.m3u, name: 'T', url: 'x');
    final dir = await Directory.systemTemp.createTemp('btf');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/list.m3u');
    await file.writeAsString(
      [
        '#EXTM3U',
        for (final g in [
          'VIP | SPORT',
          'AF | SENEGAL',
          'EU | FRANCE GENERALE',
          'FR | INFOS',
        ])
          '#EXTINF:-1 group-title="$g",Chaîne $g\nhttp://x/$g.ts',
      ].join('\n'),
    );
    await M3uImporter(store: store, sourceId: id, location: file.path).run();
    store.preferredLanguages = ['fr'];
    expect(
      [for (final c in store.categories(id, ContentKind.live)) c.name],
      ['EU | FRANCE GENERALE', 'FR | INFOS', 'AF | SENEGAL', 'VIP | SPORT'],
    );
  });

  test('adult categories hidden once, separators left out', () async {
    final store = CatalogStore.inMemory();
    addTearDown(store.close);
    final id = store.addSource(kind: SourceKind.m3u, name: 'T', url: 'x');
    final dir = await Directory.systemTemp.createTemp('btf');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/list.m3u');
    await file.writeAsString(
      [
        '#EXTM3U',
        '#EXTINF:-1 group-title="FR | INFOS",✦✦✦ INFOS ✦✦✦\nhttp://x/0.ts',
        '#EXTINF:-1 group-title="FR | INFOS",FR: France 24\nhttp://x/1.ts',
        '#EXTINF:-1 group-title="XX | FOR ADULT",Nuit\nhttp://x/2.ts',
      ].join('\n'),
    );
    Future<void> import() =>
        M3uImporter(store: store, sourceId: id, location: file.path).run();
    await import();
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
    await import();
    expect(names(), ['FR | INFOS', 'XX | FOR ADULT']);
  });

  test('all the entries follow the order of the categories', () async {
    final store = CatalogStore.inMemory();
    addTearDown(store.close);
    final id = store.addSource(kind: SourceKind.m3u, name: 'T', url: 'x');
    final dir = await Directory.systemTemp.createTemp('btf');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/list.m3u');
    await file.writeAsString(
      [
        '#EXTM3U',
        for (final (g, t) in [
          ('VIP | SPORT', 'Replay FIFA'),
          ('AR | FILMS', 'Film arabe'),
          ('FR | FILMS', 'Dune'),
          ('FR | FILMS', 'Inception'),
        ])
          '#EXTINF:-1 group-title="$g",$t\nhttp://x/movie/u/p/$t.mkv',
      ].join('\n'),
    );
    await M3uImporter(store: store, sourceId: id, location: file.path).run();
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
