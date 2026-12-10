import 'dart:io';

import 'package:btf_catalog/btf_catalog.dart';
import 'package:test/test.dart';

void main() {
  test(
    'recent channels: latest first, once each, gone ones left out',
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
          for (final n in ['TF1', 'France 2', 'Arte'])
            '#EXTINF:-1 tvg-id="$n" group-title="FR",$n\nhttp://x/live/$n.ts',
        ].join('\n'),
      );
      await M3uImporter(
        store: store,
        sourceId: source,
        location: file.path,
      ).run();
      final ids = {
        for (final i in store.items(source, ContentKind.live)) i.title: i,
      };
      for (final n in ['TF1', 'Arte', 'TF1']) {
        store.recordChannel(source, ids[n]!.externalId);
      }
      store.recordChannel(source, 'gone');
      expect(
        [for (final c in store.recentChannels(source)) c.title],
        ['TF1', 'Arte'],
      );
      for (var i = 0; i < 30; i++) {
        store.recordChannel(source, 'x$i');
      }
      expect(store.recentChannelIds(source), hasLength(RecentChannels.keep));
    },
  );
  test('a recent channel is forgotten, the undo brings it back', () {
    final store = CatalogStore.inMemory();
    addTearDown(store.close);
    final a = store.addSource(kind: SourceKind.m3u, name: 'A', url: 'x');
    final b = store.addSource(kind: SourceKind.m3u, name: 'B', url: 'y');
    for (final id in ['1', '2', '3']) {
      store.recordChannel(a, id);
    }
    store.recordChannel(b, '9');

    final undo = store.forgetChannel(a, '2');
    expect(store.recentChannelIds(a), ['3', '1']);
    undo();
    expect(store.recentChannelIds(a), ['3', '2', '1']);

    store.forgetAllChannels();
    expect(store.recentChannelIds(a), isEmpty);
    expect(store.recentChannelIds(b), isEmpty);
  });
}
