import 'dart:math';

import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_common/btf_common.dart';
import 'package:btf_tracker/src/data.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  var asked = 0;
  var most = 0;

  Future<List<WatchlistFilm>> read({required bool online}) async {
    asked = most = 0;
    var running = 0;
    final store = CatalogStore.inMemory();
    addTearDown(store.close);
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

  test('offline, the films come without asking for each', () async {
    final films = await read(online: false);
    expect(asked, lessThanOrEqualTo(6));
    expect(films, hasLength(40));
    expect(films.every((f) => f.released == null), isTrue);
  });
}
