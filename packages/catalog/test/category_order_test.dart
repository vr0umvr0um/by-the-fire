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
    },
  );
}
