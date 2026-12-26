import 'package:btf_catalog/btf_catalog.dart';
import 'package:test/test.dart';

import 'support/playlist.dart';

void main() {
  test(
    'recent channels: latest first, once each, gone ones left out',
    () async {
      final store = CatalogStore.inMemory();
      addTearDown(store.close);
      final source = store.addSource(name: 'T', url: 'x');
      importPlaylist(store, source, [
        for (final n in ['TF1', 'France 2', 'Arte'])
          Entry.live('FR', n, epgId: n),
      ]);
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
    final a = store.addSource(name: 'A', url: 'x');
    final b = store.addSource(name: 'B', url: 'y');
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
