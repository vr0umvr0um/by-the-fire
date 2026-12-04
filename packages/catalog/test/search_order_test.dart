import 'dart:io';

import 'package:btf_catalog/btf_catalog.dart';
import 'package:test/test.dart';

void main() {
  test('titles beginning with the search come first', () async {
    final store = CatalogStore.inMemory();
    addTearDown(store.close);
    final id = store.addSource(kind: SourceKind.m3u, name: 'T', url: 'x');
    final dir = await Directory.systemTemp.createTemp('btf');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/list.m3u');
    await file.writeAsString(
      [
        '#EXTM3U',
        for (final (i, (g, t)) in [
          ('FR | FILMS', 'Planet Dune'),
          ('FR | FILMS', 'Dune Part Two'),
          ('DE | FILME', 'Dune 1984'),
        ].indexed)
          '#EXTINF:-1 group-title="$g",$t\nhttp://x/movie/u/p/$i.mkv',
      ].join('\n'),
    );
    await M3uImporter(store: store, sourceId: id, location: file.path).run();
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
