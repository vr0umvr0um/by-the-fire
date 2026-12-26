import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_tv/src/data/providers.dart';
import 'package:btf_tv/src/ui/home_rows.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/playlist.dart';

void main() {
  late CatalogStore store;
  late int source;

  setUp(() async {
    store = CatalogStore.inMemory();
    source = store.addSource(name: 'T', url: 'x');
    importPlaylist(store, source, [
      for (final t in ['Inception (2010)', 'Dune (2021)', 'Le Parrain (1972)'])
        Entry.movie('FR | FILMS', t),
      Entry.series('FR | SERIES', 'Breaking Bad'),
    ]);
    for (final (kind, ids) in [
      (
        ContentKind.movie,
        {'Inception': 27205, 'Dune': 438631, 'Le Parrain': 238},
      ),
      (ContentKind.series, {'Breaking Bad': 1396}),
    ]) {
      for (final item in store.itemsByIds(store.workIds(source, kind))) {
        final id = ids.entries
            .where((e) => item.title.contains(e.key))
            .firstOrNull
            ?.value;
        if (id == null) continue;
        store.setManualMatch([
          item.groupKey,
        ], TmdbCandidate(id: id, title: item.title, originalTitle: item.title));
      }
    }
  });

  tearDown(() async {
    store.close();
  });

  TmdbCandidate work(int id) =>
      TmdbCandidate(id: id, title: '$id', originalTitle: '$id');

  void keep(int id) => store.putInLibrary(
    LibraryEntry(
      kind: TmdbKind.movie,
      tmdbId: id,
      status: LibraryStatus.watchlist,
      title: '$id',
      addedAt: DateTime(2026, 12, 1),
    ),
  );

  test('the trends show what the playlist has, not yet kept or seen', () async {
    keep(438631);
    store.logWatch(WatchTarget.movie(238), device: 'tv');
    final container = ProviderContainer(
      overrides: [
        catalogStoreProvider.overrideWithValue(store),
        trendingWorksProvider.overrideWith(
          (ref) async => [
            // 603 is not in the playlist.
            for (final id in [603, 27205, 438631, 238])
              (TmdbKind.movie, work(id)),
            (TmdbKind.tv, work(1396)),
          ],
        ),
      ],
    );
    addTearDown(container.dispose);
    final sub = container.listen(trendingProvider, (_, _) {});
    addTearDown(sub.close);
    Future<List<String>> titles() async => [
      for (final i in await container.read(trendingProvider.future)) i.title,
    ];
    expect(await titles(), ['Inception', 'Breaking Bad']);

    // Added to the list: it leaves at once.
    keep(27205);
    container.read(userDataRevisionProvider.notifier).bump();
    expect(await titles(), ['Breaking Bad']);
  });
}
