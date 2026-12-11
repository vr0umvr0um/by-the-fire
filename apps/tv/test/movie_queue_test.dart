import 'dart:io';

import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_tv/src/ui/vod_player_screen.dart';
import 'package:btf_tv/src/ui/works_screen.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    '« Tout lire » plays the films of a category in the order shown',
    () async {
      final store = CatalogStore.inMemory();
      addTearDown(store.close);
      final source = store.addSource(kind: SourceKind.m3u, name: 'T', url: 'x');
      final dir = await Directory.systemTemp.createTemp('btf');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/list.m3u');
      await file.writeAsString(
        [
          '#EXTM3U',
          for (final t in ['Dune (2021)', 'Inception (2010)'])
            '#EXTINF:-1 group-title="FILMS",$t\nhttp://x/movie/1/$t.mkv',
        ].join('\n'),
      );
      await M3uImporter(
        store: store,
        sourceId: source,
        location: file.path,
      ).run();
      final ids = store.workIds(source, ContentKind.movie).reversed.toList();
      final queue = movieQueue(store, ids);
      expect(queue.map((e) => e.title), [
        for (final i in store.itemsByIds(ids)) i.title,
      ]);
      expect(queue.every((e) => e.kind == ContentKind.movie), isTrue);
      expect(queue.first.url, startsWith('http://x/movie/1/'));
      expect(nextLabel(queue.last), 'Film suivant');
    },
  );
}
