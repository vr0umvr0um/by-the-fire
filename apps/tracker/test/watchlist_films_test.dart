import 'dart:async';
import 'dart:math';

import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_common/btf_common.dart';
import 'package:btf_tracker/src/data.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  var asked = 0;
  var most = 0;

  Future<List<WatchlistFilm>> read({
    required bool online,
    CatalogStore? kept,
  }) async {
    asked = most = 0;
    var running = 0;
    final store = kept ?? CatalogStore.inMemory();
    if (kept == null) addTearDown(store.close);
    for (var id = 1; id <= 40; id++) {
      store.putInLibrary(
        LibraryEntry(
          kind: TmdbKind.movie,
          tmdbId: id,
          status: LibraryStatus.watchlist,
          title: 'Film $id',
          addedAt: DateTime(2026),
        ),
      );
    }
    final container = ProviderContainer(
      overrides: [
        catalogStoreProvider.overrideWithValue(store),
        movieProvider.overrideWith((ref, id) async {
          asked++;
          most = max(most, ++running);
          await Future<void>.delayed(const Duration(milliseconds: 1));
          running--;
          return online
              ? TmdbCandidate.fromJson(TmdbKind.movie, {
                  'id': id,
                  'title': 'Film $id',
                  'release_date': '2027-01-${'${id % 28 + 1}'.padLeft(2, '0')}',
                })
              : null;
        }),
      ],
    );
    addTearDown(container.dispose);
    container.listen(watchlistFilmsProvider, (_, _) {});
    return container.read(watchlistFilmsProvider.future);
  }

  test('a long « À voir » asks TMDB for a few films at a time', () async {
    final films = await read(online: true);
    expect(asked, 40);
    expect(most, lessThanOrEqualTo(6));
    expect(films, hasLength(40));
    for (final f in films) {
      expect(f.released?.day, f.entry.tmdbId % 28 + 1);
    }
  });

  test('the days are kept on the device: nothing is asked twice', () async {
    final store = CatalogStore.inMemory();
    addTearDown(store.close);
    final first = await read(online: true, kept: store);
    final again = await read(online: false, kept: store);
    expect(asked, 0);
    expect(
      [for (final f in again) f.released],
      [for (final f in first) f.released],
    );

    // Old ones show at once, and are read again behind.
    store.db.execute('UPDATE film_releases SET fetched_at = 0');
    final old = await read(online: true, kept: store);
    expect(old.every((f) => f.released != null), isTrue);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(asked, 40);
    expect(most, lessThanOrEqualTo(6));
  });

  test('a series kept shows at once, then is read again', () async {
    final store = CatalogStore.inMemory();
    addTearDown(store.close);
    TmdbShow show(String name) =>
        TmdbShow.fromJson({'id': 1, 'name': name, 'seasons': <Object?>[]});
    store
      ..putInLibrary(
        LibraryEntry(
          kind: TmdbKind.tv,
          tmdbId: 1,
          status: LibraryStatus.following,
          title: 'Série',
          addedAt: DateTime(2026),
        ),
      )
      ..cacheShow(show('Avant'), language: 'fr', at: DateTime(2026));
    final answer = Completer<void>();
    final container = ProviderContainer(
      overrides: [
        catalogStoreProvider.overrideWithValue(store),
        showProvider.overrideWith((ref, id) async {
          await answer.future;
          store.cacheShow(show('Après'), language: 'fr');
          return store.cachedShow(1)!.show;
        }),
      ],
    );
    addTearDown(container.dispose);
    container.listen(upNextProvider, (_, _) {});
    Future<String> title() async =>
        (await container.read(upNextProvider.future)).single.show!.title;
    expect(await title().timeout(const Duration(seconds: 1)), 'Avant');
    answer.complete();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(await title(), 'Après');
  });

  test('offline, the films come without asking for each', () async {
    final films = await read(online: false);
    expect(asked, lessThanOrEqualTo(6));
    expect(films, hasLength(40));
    expect(films.every((f) => f.released == null), isTrue);
  });
}
