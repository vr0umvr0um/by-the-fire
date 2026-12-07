import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:btf_catalog/btf_catalog.dart';
import 'package:test/test.dart';

List<int> _bytes(Object? json) => utf8.encode(jsonEncode(json));

Map<String, Object?> _bb() => {
  'title': 'Breaking Bad',
  'year': 2008,
  'ids': {'trakt': 1, 'slug': 'breaking-bad', 'tmdb': 1396},
};

Map<String, Object?> _matrix() => {
  'title': 'Matrix',
  'year': 1999,
  'ids': {'trakt': 2, 'imdb': 'tt0133093', 'tmdb': 603},
};

/// A Trakt history: an episode, a movie twice, an item without TMDB id.
List<Object?> _history() => [
  {
    'id': 11,
    'watched_at': '2024-05-01T20:00:00.000Z',
    'action': 'watch',
    'type': 'episode',
    'episode': {'season': 1, 'number': 1, 'title': 'Pilote'},
    'show': _bb(),
  },
  for (final (id, day) in [(12, '02'), (13, '09')])
    {
      'id': id,
      'watched_at': '2024-05-${day}T21:00:00.000Z',
      'action': 'watch',
      'type': 'movie',
      'movie': _matrix(),
    },
  {
    'id': 14,
    'watched_at': '2024-05-03T21:00:00.000Z',
    'type': 'movie',
    'movie': {
      'title': 'Inconnu',
      'ids': {'trakt': 9},
    },
  },
];

/// Trakt totals: S01E01 (also in the history) and S01E02.
List<Object?> _watchedShows() => [
  {
    'plays': 2,
    'last_watched_at': '2024-05-04T20:00:00.000Z',
    'show': _bb(),
    'seasons': [
      {
        'number': 1,
        'episodes': [
          for (final n in [1, 2])
            {
              'number': n,
              'plays': 1,
              'last_watched_at': '2024-05-0${n + 3}T20:00:00.000Z',
            },
        ],
      },
    ],
  },
];

List<Object?> _watchlist() => [
  {
    'rank': 1,
    'listed_at': '2024-01-01T10:00:00.000Z',
    'type': 'movie',
    'movie': {
      'title': 'Dune',
      'year': 2021,
      'ids': {'tmdb': 438631},
    },
  },
  {
    'rank': 2,
    'listed_at': '2024-01-02T10:00:00.000Z',
    'type': 'show',
    'show': _bb(),
  },
];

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

  test('Trakt: history, watched totals and watchlist', () {
    final report = store.importTracker({
      'watched-shows.json': _bytes(_watchedShows()),
      'history.json': _bytes(_history()),
      'watchlist.json': _bytes(_watchlist()),
    }, device: 'Téléphone');
    // History: S01E01 and Matrix twice; totals: only S01E02 is new.
    expect(report.watchesAdded, 4);
    expect(report.skipped, 1);
    expect(store.watchCount(const WatchTarget.movie(603)), 2);
    expect(
      store.lastWatched(const WatchTarget.movie(603))!.toUtc(),
      DateTime.utc(2024, 5, 9, 21),
    );
    expect(store.watchedEpisodes(1396), {
      const WatchTarget.episode(1396, 1, 1),
      const WatchTarget.episode(1396, 1, 2),
    });
    expect(
      store.lastWatched(const WatchTarget.episode(1396, 1, 1))!.toUtc(),
      DateTime.utc(2024, 5, 1, 20),
    );
    expect(store.allWatchEvents().first.title, 'Breaking Bad · S01E01');
    expect(store.allWatchEvents().first.device, 'Trakt');
    // A series watched is followed (the watchlist does not demote it);
    // Dune is to watch.
    expect(report.libraryAdded, 2);
    expect(
      store.libraryEntry(TmdbKind.tv, 1396)!.status,
      LibraryStatus.following,
    );
    expect(store.libraryEntry(TmdbKind.movie, 438631)!.title, 'Dune');
    expect(
      store.libraryEntry(TmdbKind.movie, 438631)!.status,
      LibraryStatus.watchlist,
    );

    // The same files again: nothing new.
    final again = store.importTracker({
      'history.json': _bytes(_history()),
      'watched-shows.json': _bytes(_watchedShows()),
    }, device: 'Téléphone');
    expect(again.isEmpty, isTrue);
  });

  test('a Trakt zip is read whole', () {
    final zip = Archive()
      ..addFile(ArchiveFile.bytes('trakt/history.json', _bytes(_history())))
      ..addFile(ArchiveFile.bytes('trakt/readme.txt', utf8.encode('hello')));
    final report = store.importTracker({
      'export.zip': ZipEncoder().encode(zip),
    }, device: 'x');
    expect(report.files, 1);
    expect(report.watchesAdded, 3);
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
    expect(
      () => store.importTracker({'a.zip': utf8.encode('PK?')}, device: 'x'),
      throwsA(isA<TrackerImportException>()),
    );
  });

  // An invented WeTrakr export: same columns as the real one.
  const header =
      'title,year,type,tmdb_id,imdb_id,show_title,season_number,'
      'episode_number,status,tracked_at,updated_at,source,show_tmdb_id,'
      'wetrakr_id,tags';
  String tracklog() => [
    header,
    'Breaking Bad,2008,show,1396,tt1,,,,watched,'
        '2024-05-04T20:00:00.000Z,2026-08-16T14:49:59.543Z,trakt,,10,',
    'Pilote,,episode,62085,tt2,Breaking Bad,1,1,watched,'
        '2024-05-01T20:00:00.000Z,2026-08-16T14:49:59.543Z,trakt,1396,10,',
    '"Birds of Prey (and the Fantabulous, ""Harley"")",2020,movie,495764,'
        'tt3,,,,watched,2020-02-07T19:00:00.000Z,2026-08-16T14:49:59.543Z,'
        'trakt,,339812,',
    'Matrix,1999,movie,603,tt4,,,,watched,,2026-08-16T14:49:59.543Z,'
        'trakt,,7,',
    'Dune,2021,movie,438631,tt5,,,,planning,2026-07-26T20:05:54.000Z,'
        '2026-08-16T14:49:59.543Z,,,8,',
    'Lupin,,show,96677,tt6,,,,watching,2023-10-05T07:53:00.000Z,'
        '2026-08-16T14:49:59.543Z,,,9,',
    'Plus tard,,show,1,tt7,,,,planning,2026-07-26T20:05:54.000Z,'
        '2026-08-16T14:49:59.543Z,,,11,',
    'Lâchée,,show,2,tt8,,,,dropped,2026-07-26T20:05:54.000Z,'
        '2026-08-16T14:49:59.543Z,,,12,',
    'Soulm8te,2025,movie,3,tt9,,,,dropped,2026-10-23T12:17:50.000Z,'
        '2026-08-16T14:49:59.543Z,,,13,',
    '',
  ].join('\r\n');
  const notes =
      'title,year,type,tmdb_id,imdb_id,show_title,season_number,'
      'episode_number,text,privacy,spoiler,created_at,show_tmdb_id,'
      'wetrakr_id\r\nLupin,,show,96677,,,,,"À finir, un jour",private,'
      'false,2026-01-01T00:00:00.000Z,,1\r\n';
  const favorites =
      'title,year,type,tmdb_id,imdb_id,created_at,wetrakr_id\r\n'
      'Hannibal,,show,40008,tt2243973,2026-07-19T06:20:42.000Z,1\r\n';
  const profile =
      'username,email,display_name,joined_at,plan,timezone,country\r\n'
      'quelqu1,quelqu1@example.com,Q,2020-01-01,free,UTC,FR\r\n';

  test('WeTrakr: its zip gives the watches and the statuses', () {
    final zip = Archive()
      ..addFile(ArchiveFile.bytes('tracklog.csv', utf8.encode(tracklog())))
      ..addFile(ArchiveFile.bytes('notes.csv', utf8.encode(notes)))
      ..addFile(ArchiveFile.bytes('favorites.csv', utf8.encode(favorites)))
      ..addFile(ArchiveFile.bytes('profile.csv', utf8.encode(profile)));
    final report = store.importTracker({
      'wetrakr_export.zip': ZipEncoder().encode(zip),
    }, device: 'x');
    expect(report.files, 2); // neither the notes nor the profile are read
    expect(report.favoritesAdded, 1);
    final loved = store.trackerFavorites().single;
    expect(
      (loved.kind, loved.tmdbId, loved.title),
      (TmdbKind.tv, 40008, 'Hannibal'),
    );
    expect(report.watchesAdded, 3);
    expect(store.watchedEpisodes(1396), {
      const WatchTarget.episode(1396, 1, 1),
    });
    final first = store.allWatchEvents().first;
    expect(first.title, 'Birds of Prey (and the Fantabulous, "Harley")');
    expect(first.device, 'WeTrakr');
    expect(first.at.toUtc(), DateTime.utc(2020, 2, 7, 19));
    // Without its date: the day of the export.
    expect(
      store.lastWatched(const WatchTarget.movie(603))!.toUtc(),
      DateTime.utc(2026, 8, 16, 14, 49, 59, 543),
    );
    expect(
      store.lastWatched(const WatchTarget.episode(1396, 1, 1))!.toUtc(),
      DateTime.utc(2024, 5, 1, 20),
    );
    LibraryStatus? status(TmdbKind k, int id) =>
        store.libraryEntry(k, id)?.status;
    expect(status(TmdbKind.tv, 1396), LibraryStatus.following);
    expect(status(TmdbKind.tv, 96677), LibraryStatus.following);
    expect(status(TmdbKind.tv, 1), LibraryStatus.watchlist);
    expect(status(TmdbKind.tv, 2), LibraryStatus.stopped);
    expect(status(TmdbKind.movie, 438631), LibraryStatus.watchlist);
    expect(status(TmdbKind.movie, 3), LibraryStatus.stopped);
    expect(status(TmdbKind.movie, 603), isNull);
    expect(report.libraryAdded, 6);

    // Again: nothing new.
    final again = store.importTracker({
      'tracklog.csv': utf8.encode(tracklog()),
    }, device: 'x');
    expect(again.isEmpty, isTrue);
  });

  test('WeTrakr after Trakt: the same watches are not doubled', () {
    store.importTracker({'history.json': _bytes(_history())}, device: 'x');
    final report = store.importTracker({
      'tracklog.csv': utf8.encode(tracklog()),
    }, device: 'x');
    // S01E01 at the same minute is the Trakt one; Birds of Prey and
    // Matrix (another date) are new.
    expect(report.watchesAdded, 2);
    expect(store.watchCount(const WatchTarget.episode(1396, 1, 1)), 1);
  });

  test('CSV files of nothing known are refused', () {
    expect(
      () => store.importTracker({
        'profile.csv': utf8.encode(profile),
      }, device: 'x'),
      throwsA(isA<TrackerImportException>()),
    );
  });
}
