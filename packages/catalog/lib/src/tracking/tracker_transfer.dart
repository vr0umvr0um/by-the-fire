import 'dart:convert';

import '../store/catalog_store.dart';
import '../tmdb/tmdb_client.dart';
import '../util/lenient.dart';
import 'favorites.dart';
import 'library.dart';
import 'ratings.dart';
import 'watch_journal.dart';

/// Format name of the tracker's own JSON export.
const trackerExportFormat = 'by-the-fire-tracker';

/// What an import added.
class TrackerImportReport {
  int libraryAdded = 0;
  int watchesAdded = 0;
  int ratingsAdded = 0;
  int favoritesAdded = 0;

  /// Items without a TMDB id or not understood.
  int skipped = 0;

  /// Files read.
  int files = 0;

  bool get isEmpty =>
      libraryAdded == 0 &&
      watchesAdded == 0 &&
      ratingsAdded == 0 &&
      favoritesAdded == 0;
}

/// The input is not an export this app can read.
class TrackerImportException implements Exception {
  const TrackerImportException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Export and import of the tracker's data (step 8.4): the library and
/// the whole journal, as JSON (complete, can be imported again) and CSV
/// (to read in a spreadsheet); import of that JSON.
extension TrackerTransfer on CatalogStore {
  /// The whole journal, oldest first.
  List<WatchEvent> allWatchEvents() => [
    for (final r in db.select('SELECT * FROM watch_events ORDER BY at, id'))
      if (WatchTarget.parse(r['target'] as String) case final t?)
        WatchEvent(
          id: r['id'] as String,
          target: t,
          watched: r['watched'] == 1,
          at: DateTime.fromMillisecondsSinceEpoch(r['at'] as int),
          device: r['device'] as String,
          title: r['title'] as String?,
        ),
  ];

  /// Everything, as JSON: can be imported again with [importTracker].
  String exportTrackerJson({DateTime? now}) =>
      const JsonEncoder.withIndent('  ').convert({
        'format': trackerExportFormat,
        'version': 1,
        'exported': (now ?? DateTime.now()).toUtc().toIso8601String(),
        'library': [
          for (final e in library())
            {
              'kind': e.kind.name,
              'tmdb': e.tmdbId,
              'status': e.status.name,
              'title': e.title,
              'original_title': ?e.originalTitle,
              'year': ?e.year,
              'poster': ?e.poster,
              'added': e.addedAt.toUtc().toIso8601String(),
            },
        ],
        'favorites': [
          for (final f in trackerFavorites())
            {
              'kind': f.kind.name,
              'tmdb': f.tmdbId,
              'title': f.title,
              'added': f.addedAt.toUtc().toIso8601String(),
            },
        ],
        'ratings': [
          for (final kind in TmdbKind.values)
            for (final MapEntry(key: id, value: r) in ratings(kind).entries)
              {'kind': kind.name, 'tmdb': id, 'rating': r},
        ],
        'journal': [
          for (final e in allWatchEvents())
            {
              'id': e.id,
              'type': e.target.isEpisode ? 'episode' : 'movie',
              'tmdb': e.target.tmdbId,
              'season': ?e.target.season,
              'episode': ?e.target.episode,
              'watched': e.watched,
              'at': e.at.toUtc().toIso8601String(),
              'device': e.device,
              'title': ?e.title,
            },
        ],
      });

  /// The library as CSV.
  String exportLibraryCsv() => _csv([
    ['type', 'tmdb', 'statut', 'titre', 'titre original', 'année', 'ajouté le'],
    for (final e in library())
      [
        e.kind == TmdbKind.tv ? 'série' : 'film',
        e.tmdbId,
        switch (e.status) {
          LibraryStatus.watchlist => 'à voir',
          LibraryStatus.following => 'je regarde',
          LibraryStatus.stopped => 'arrêtée',
        },
        e.title,
        e.originalTitle,
        e.year,
        _day(e.addedAt),
      ],
  ]);

  /// The journal as CSV, oldest first.
  String exportJournalCsv() => _csv([
    ['date', 'type', 'tmdb', 'saison', 'épisode', 'titre', 'vu', 'appareil'],
    for (final e in allWatchEvents())
      [
        e.at.toUtc().toIso8601String(),
        e.target.isEpisode ? 'épisode' : 'film',
        e.target.tmdbId,
        e.target.season,
        e.target.episode,
        e.title,
        e.watched ? 'oui' : 'non',
        e.device,
      ],
  ]);

  /// Reads files chosen by the user (names and bytes): JSON exports of this
  /// app. Works already in the library keep their status; watches already
  /// known are not added twice, so importing again changes nothing.
  TrackerImportReport importTracker(
    Map<String, List<int>> files, {
    required String device,
  }) {
    final docs = <Map<Object?, Object?>>[];
    for (final MapEntry(key: name, value: bytes) in files.entries) {
      final doc = _json(name, bytes);
      if (doc is! Map || doc['format'] != trackerExportFormat) {
        throw TrackerImportException('« $name » n’est pas un export connu.');
      }
      docs.add(doc);
    }
    final report = TrackerImportReport();
    final events = <WatchEvent>[];
    for (final doc in docs) {
      report.files++;
      _readOwn(doc, events, report);
    }
    report.watchesAdded = mergeWatchEvents(events);
    return report;
  }

  void _readOwn(
    Map<Object?, Object?> doc,
    List<WatchEvent> events,
    TrackerImportReport report,
  ) {
    for (final e in (doc['library'] as List?) ?? const []) {
      if (e is! Map) continue;
      final kind = TmdbKind.values.asNameMap()[e['kind']];
      final id = asInt(e['tmdb']);
      final title = e['title'];
      if (kind == null || id == null || title is! String) {
        report.skipped++;
        continue;
      }
      _addToLibrary(
        LibraryEntry(
          kind: kind,
          tmdbId: id,
          status:
              LibraryStatus.values.asNameMap()[e['status']] ??
              LibraryStatus.watchlist,
          title: title,
          originalTitle: e['original_title'] as String?,
          year: asInt(e['year']),
          poster: e['poster'] as String?,
          addedAt: _date(e['added']) ?? DateTime.now(),
        ),
        report,
      );
    }
    for (final e in (doc['ratings'] as List?) ?? const []) {
      if (e is! Map) continue;
      final kind = TmdbKind.values.asNameMap()[e['kind']];
      final id = asInt(e['tmdb']);
      if (kind == null || id == null) {
        report.skipped++;
        continue;
      }
      _addRating(kind, id, asInt(e['rating']), report);
    }
    for (final e in (doc['favorites'] as List?) ?? const []) {
      if (e is! Map) continue;
      final kind = TmdbKind.values.asNameMap()[e['kind']];
      final id = asInt(e['tmdb']);
      final title = e['title'];
      if (kind == null || id == null || title is! String) {
        report.skipped++;
        continue;
      }
      _addFavorite(kind, id, title, _date(e['added']), report);
    }
    for (final e in (doc['journal'] as List?) ?? const []) {
      if (e is! Map) continue;
      final id = asInt(e['tmdb']);
      final at = _date(e['at']);
      final season = asInt(e['season']);
      final episode = asInt(e['episode']);
      final target = switch (e['type']) {
        'movie' when id != null => WatchTarget.movie(id),
        'episode' when id != null && season != null && episode != null =>
          WatchTarget.episode(id, season, episode),
        _ => null,
      };
      if (target == null || at == null || e['id'] is! String) {
        report.skipped++;
        continue;
      }
      events.add(
        WatchEvent(
          id: e['id'] as String,
          target: target,
          watched: e['watched'] != false,
          at: at,
          device: (e['device'] as String?) ?? 'Import',
          title: e['title'] as String?,
        ),
      );
    }
  }

  /// A rating from 1 to 10, unless the work already has one here.
  void _addRating(
    TmdbKind kind,
    int id,
    int? value,
    TrackerImportReport report,
  ) {
    if (value == null || value < 1 || value > 10) {
      report.skipped++;
      return;
    }
    if (rating(kind, id) != null) return;
    setRating(kind, id, value);
    report.ratingsAdded++;
  }

  void _addFavorite(
    TmdbKind kind,
    int id,
    String title,
    DateTime? at,
    TrackerImportReport report,
  ) {
    if (isTrackerFavorite(kind, id)) return;
    setTrackerFavorite(kind, id, title: title, favorite: true, at: at);
    report.favoritesAdded++;
  }

  void _addToLibrary(LibraryEntry entry, TrackerImportReport report) {
    if (libraryEntry(entry.kind, entry.tmdbId) != null) return;
    putInLibrary(entry);
    report.libraryAdded++;
  }
}

Object? _json(String name, List<int> bytes) {
  try {
    return jsonDecode(utf8.decode(bytes, allowMalformed: true));
  } on FormatException {
    throw TrackerImportException('« $name » n’est pas un fichier JSON.');
  }
}

DateTime? _date(Object? v) => v is String ? DateTime.tryParse(v) : null;

String _day(DateTime d) {
  final l = d.toLocal();
  return '${l.year}-${l.month.toString().padLeft(2, '0')}-'
      '${l.day.toString().padLeft(2, '0')}';
}

/// RFC 4180, with a BOM so spreadsheets read the accents.
String _csv(List<List<Object?>> rows) {
  String cell(Object? v) {
    final s = v?.toString() ?? '';
    return s.contains(RegExp('[",\r\n]')) ? '"${s.replaceAll('"', '""')}"' : s;
  }

  return '﻿${rows.map((r) => r.map(cell).join(',')).join('\r\n')}\r\n';
}
