import 'dart:convert';

import 'package:btf_catalog/btf_catalog.dart';
import 'package:test/test.dart';

void main() {
  late CatalogStore store;
  setUp(() => store = CatalogStore.inMemory());
  tearDown(() => store.close());

  test('a work is rated out of 10, and the rating taken back', () {
    expect(store.rating(TmdbKind.movie, 603), isNull);
    store.setRating(TmdbKind.movie, 603, 9);
    store.setRating(TmdbKind.tv, 1396, 10);
    expect(store.rating(TmdbKind.movie, 603), 9);
    expect(store.ratings(TmdbKind.tv), {1396: 10});
    store.setRating(TmdbKind.movie, 603, null);
    expect(store.rating(TmdbKind.movie, 603), isNull);
    expect(() => store.setRating(TmdbKind.movie, 1, 11), throwsArgumentError);
  });

  test('ratings travel with the synchronisation', () {
    store.setRating(TmdbKind.movie, 603, 8);
    final elements = store.syncElements().values;
    final key = syncKey('rating', ['movie', 603]);
    expect(elements, contains(key));

    final other = CatalogStore.inMemory();
    addTearDown(other.close);
    other.applySync({key: elements[key]});
    expect(other.rating(TmdbKind.movie, 603), 8);
    other.applySync({key: null});
    expect(other.rating(TmdbKind.movie, 603), isNull);
  });

  test('ratings are in the export, and imported once', () {
    store.setRating(TmdbKind.tv, 1396, 10);
    final json = store.exportTrackerJson();
    final other = CatalogStore.inMemory();
    addTearDown(other.close);
    other.setRating(TmdbKind.movie, 603, 5);
    final report = other.importTracker({
      'a.json': utf8.encode(json),
    }, device: 'x');
    expect(report.ratingsAdded, 1);
    expect(other.rating(TmdbKind.tv, 1396), 10);
    expect(other.rating(TmdbKind.movie, 603), 5);
    expect(
      other.importTracker({'a.json': utf8.encode(json)}, device: 'x').isEmpty,
      isTrue,
    );
  });

  test('Trakt and WeTrakr ratings are read; a rating here stays', () {
    store.setRating(TmdbKind.movie, 27205, 7);
    final trakt = [
      {
        'rated_at': '2024-01-02T10:00:00.000Z',
        'rating': 9,
        'type': 'movie',
        'movie': {
          'title': 'Matrix',
          'ids': {'tmdb': 603},
        },
      },
      {
        'rated_at': '2024-01-02T10:00:00.000Z',
        'rating': 10,
        'type': 'movie',
        'movie': {
          'title': 'Inception',
          'ids': {'tmdb': 27205},
        },
      },
      {
        'rated_at': '2024-01-03T10:00:00.000Z',
        'rating': 8,
        'type': 'episode',
        'episode': {'season': 1, 'number': 1},
        'show': {
          'title': 'Breaking Bad',
          'ids': {'tmdb': 1396},
        },
      },
    ];
    const weTrakr =
        'title,year,type,tmdb_id,imdb_id,show_title,season_number,'
        'episode_number,rating,rated_at,show_tmdb_id,wetrakr_id\r\n'
        'Lupin,,show,96677,,,,,8,2026-01-01T00:00:00.000Z,,1\r\n'
        'Pilote,,episode,62085,,Breaking Bad,1,1,9,,1396,2\r\n'
        'Dune,2021,movie,438631,,,,,7.5,,,3\r\n';
    final report = store.importTracker({
      'ratings-movies.json': utf8.encode(jsonEncode(trakt)),
      'ratings.csv': utf8.encode(weTrakr),
    }, device: 'x');
    expect(report.ratingsAdded, 3);
    expect(store.rating(TmdbKind.movie, 603), 9);
    expect(store.rating(TmdbKind.movie, 27205), 7); // already rated here
    expect(store.rating(TmdbKind.tv, 96677), 8);
    expect(store.rating(TmdbKind.movie, 438631), 8);
    expect(store.ratings(TmdbKind.tv), {96677: 8}); // not the episode's
  });
}
