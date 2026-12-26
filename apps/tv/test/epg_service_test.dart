import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_tv/src/data/guide.dart';
import 'package:btf_tv/src/data/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/playlist.dart';
import 'support/programmes.dart';

void main() {
  test(
    'now/next is read again only when the clock or the guide moves',
    () async {
      final store = CatalogStore.inMemory();
      addTearDown(store.close);
      final source = store.addSource(name: 'T', url: 'x');
      importPlaylist(store, source, const [
        Entry.live('FR', 'TF1', epgId: 'tf1'),
      ]);
      final item = store.items(source, ContentKind.live).single;

      final now = DateTime(2026, 12, 11, 20, 30);
      EpgProgramme show(String title) => EpgProgramme(
        start: DateTime(2026, 12, 11, 20),
        stop: DateTime(2026, 12, 11, 21),
        title: title,
      );
      saveProgrammes(store, source, 'tf1', [show('JT')]);

      final container = ProviderContainer(
        overrides: [catalogStoreProvider.overrideWithValue(store)],
      );
      addTearDown(container.dispose);
      final epg = container.read(epgServiceProvider);
      String? title(DateTime at) => epg.nowNext(item, at).current?.title;

      expect(title(now), 'JT');
      saveProgrammes(store, source, 'tf1', [show('Film')]);
      expect(title(now), 'JT');
      container.read(guideRevisionProvider.notifier).bump();
      expect(title(now), 'Film');
      saveProgrammes(store, source, 'tf1', [show('Série')]);
      expect(title(now.add(const Duration(seconds: 30))), 'Série');

      store.setGuideShift(source, const Duration(hours: 1));
      container.read(guideRevisionProvider.notifier).bump();
      final later = now.add(const Duration(hours: 1));
      expect(
        epg.nowNext(item, later).current?.start,
        DateTime(2026, 12, 11, 21),
      );
    },
  );
}
