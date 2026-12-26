import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_tv/src/ui/vod_player_screen.dart';
import 'package:btf_tv/src/ui/works_screen.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/playlist.dart';

void main() {
  test(
    '« Tout lire » plays the films of a category in the order shown',
    () async {
      final store = CatalogStore.inMemory();
      addTearDown(store.close);
      final source = store.addSource(name: 'T', url: 'x');
      importPlaylist(store, source, [
        for (final t in ['Dune (2021)', 'Inception (2010)'])
          Entry.movie('FILMS', t),
      ]);
      final ids = store.workIds(source, ContentKind.movie).reversed.toList();
      final queue = movieQueue(store, ids);
      expect(queue.map((e) => e.title), [
        for (final i in store.itemsByIds(ids)) i.title,
      ]);
      expect(queue.every((e) => e.kind == ContentKind.movie), isTrue);
      expect(queue.first.externalId, startsWith('FILMS/'));
      expect(nextLabel(queue.last), 'Film suivant');
    },
  );
}
