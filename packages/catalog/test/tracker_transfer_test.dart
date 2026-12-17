import 'dart:convert';

import 'package:btf_catalog/btf_catalog.dart';
import 'package:test/test.dart';

List<int> _bytes(Object? json) => utf8.encode(jsonEncode(json));

void main() {
  late CatalogStore store;

  setUp(() => store = CatalogStore.inMemory());
  tearDown(() => store.close());

  void fill(CatalogStore s) {
    s.putInLibrary(
      LibraryEntry(
        kind: TmdbKind.tv,
        tmdbId: 1396,
        status: LibraryStatus.following,
        title: 'Breaking Bad',
        originalTitle: 'Breaking Bad',
        year: 2008,
        poster: '/bb.jpg',
        addedAt: DateTime.utc(2026, 12, 1),
      ),
    );
    s.putInLibrary(
      LibraryEntry(
        kind: TmdbKind.movie,
        tmdbId: 603,
        status: LibraryStatus.watchlist,
        title: 'Matrix',
        addedAt: DateTime.utc(2026, 12, 2),
      ),
    );
    s.logWatch(
      const WatchTarget.episode(1396, 1, 1),
      device: 'TV',
      title: 'Breaking Bad · S01E01',
      at: DateTime.utc(2026, 12, 3, 20),
    );
    s.logWatch(
      const WatchTarget.episode(1396, 1, 1),
      device: 'Téléphone',
      watched: false,
      at: DateTime.utc(2026, 12, 3, 21),
    );
    s.setTrackerFavorite(
      TmdbKind.tv,
      1396,
      title: 'Breaking Bad',
      favorite: true,
      at: DateTime.utc(2026, 12, 4),
    );
  }

  test('the JSON export reads back into another device', () {
    fill(store);
    final json = store.exportTrackerJson(now: DateTime.utc(2026, 12, 5));
    final doc = jsonDecode(json) as Map;
    expect(doc['format'], trackerExportFormat);
    expect(doc['exported'], '2026-12-05T00:00:00.000Z');
    expect((doc['journal'] as List).length, 2);

    final other = CatalogStore.inMemory();
    addTearDown(other.close);
    final report = other.importTracker({
      'export.json': utf8.encode(json),
    }, device: 'Téléphone');
    expect(report.libraryAdded, 2);
    expect(report.watchesAdded, 2);
    expect(report.favoritesAdded, 1);
    expect(report.skipped, 0);
    final loved = other.trackerFavorites().single;
    expect(loved.title, 'Breaking Bad');
    expect(loved.addedAt.toUtc(), DateTime.utc(2026, 12, 4));
    final bb = other.libraryEntry(TmdbKind.tv, 1396)!;
    expect(bb.status, LibraryStatus.following);
    expect(bb.poster, '/bb.jpg');
    expect(bb.addedAt.toUtc(), DateTime.utc(2026, 12, 1));
    // « Not watched » came along: the last word is the same.
    expect(other.watchState(const WatchTarget.episode(1396, 1, 1)), isFalse);
    expect(
      other.allWatchEvents().map((e) => e.id),
      store.allWatchEvents().map((e) => e.id),
    );

    // Again: nothing new.
    final again = other.importTracker({
      'export.json': utf8.encode(json),
    }, device: 'Téléphone');
    expect(again.isEmpty, isTrue);
  });

  test('an import keeps what the library already has', () {
    fill(store);
    final json = store.exportTrackerJson();
    final other = CatalogStore.inMemory();
    addTearDown(other.close);
    other.putInLibrary(
      LibraryEntry(
        kind: TmdbKind.tv,
        tmdbId: 1396,
        status: LibraryStatus.stopped,
        title: 'Breaking Bad',
        addedAt: DateTime(2026),
      ),
    );
    final report = other.importTracker({
      'a.json': utf8.encode(json),
    }, device: 'x');
    expect(report.libraryAdded, 1);
    expect(
      other.libraryEntry(TmdbKind.tv, 1396)!.status,
      LibraryStatus.stopped,
    );
  });

  test('CSV exports, quoted, with a BOM', () {
    fill(store);
    store.putInLibrary(
      LibraryEntry(
        kind: TmdbKind.movie,
        tmdbId: 1,
        status: LibraryStatus.watchlist,
        title: 'Avec "Walter", enfin',
        addedAt: DateTime.utc(2026, 12, 3),
      ),
    );
    final lib = store.exportLibraryCsv();
    expect(lib, startsWith('﻿type,tmdb,statut,'));
    expect(
      lib,
      contains(
        'série,1396,je regarde,Breaking Bad,Breaking Bad,2008,2026-12-01\r\n',
      ),
    );
    expect(lib, contains('film,603,à voir,Matrix,,,2026-12-02\r\n'));
    expect(
      lib,
      contains('film,1,à voir,"Avec ""Walter"", enfin",,,2026-12-03\r\n'),
    );
    final journal = store.exportJournalCsv().split('\r\n');
    expect(journal, hasLength(4)); // header, two events, end
    expect(
      journal[1],
      '2026-12-03T20:00:00.000Z,épisode,1396,1,1,Breaking Bad · S01E01,oui,TV',
    );
    expect(journal[2], endsWith(',non,Téléphone'));
  });

  test('files that are not exports are refused', () {
    expect(
      () => store.importTracker({'a.json': utf8.encode('{nope')}, device: 'x'),
      throwsA(isA<TrackerImportException>()),
    );
    expect(
      () => store.importTracker({
        'a.json': _bytes({'hello': 1}),
      }, device: 'x'),
      throwsA(
        isA<TrackerImportException>().having(
          (e) => e.message,
          'message',
          '« a.json » n’est pas un export connu.',
        ),
      ),
    );
  });
}
