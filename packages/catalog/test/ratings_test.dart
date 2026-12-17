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
}
