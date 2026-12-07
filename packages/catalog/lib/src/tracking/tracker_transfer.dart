import 'dart:convert';

import 'package:archive/archive.dart';

import '../store/catalog_store.dart';
import '../tmdb/tmdb_client.dart';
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

  /// Files read (a zip counts for each JSON file inside).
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
/// (to read in a spreadsheet); import of that JSON and of a Trakt export.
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

  /// Reads files chosen by the user (names and bytes): a JSON export of
  /// this app, Trakt JSON files, WeTrakr CSV files, or a zip of them. Works already in the
  /// library keep their status; watches already known are not
  /// added twice, so importing again changes nothing.
  TrackerImportReport importTracker(
    Map<String, List<int>> files, {
    required String device,
  }) {
    final report = TrackerImportReport();
    final docs = <String, Object?>{};
    for (final MapEntry(key: name, value: bytes) in files.entries) {
      if (name.toLowerCase().endsWith('.zip')) {
        final Archive zip;
        try {
          zip = ZipDecoder().decodeBytes(bytes);
        } on Object {
          throw TrackerImportException('« $name » n’est pas un zip lisible.');
        }
        for (final f in zip.files) {
          if (!f.isFile) continue;
          final lower = f.name.toLowerCase();
          if (lower.endsWith('.json')) {
            docs[f.name] = _json(f.name, f.content);
          } else if (lower.endsWith('.csv')) {
            if (_WeTrakr.read(f.content) case final csv?) docs[f.name] = csv;
          }
        }
      } else if (name.toLowerCase().endsWith('.csv')) {
        if (_WeTrakr.read(bytes) case final csv?) docs[name] = csv;
      } else {
        docs[name] = _json(name, bytes);
      }
    }
    if (docs.isEmpty) {
      throw const TrackerImportException('Aucun fichier d’export reconnu.');
    }
    // History first: its watches have their own dates, the totals of the
    // « watched » files only fill what it lacks.
    final ordered = docs.entries.toList()
      ..sort((a, b) => _rank(a.value).compareTo(_rank(b.value)));
    final events = <WatchEvent>[];
    final known = <WatchTarget>{};
    final slots = <String>{};
    for (final e in allWatchEvents()) {
      if (!e.watched) continue;
      known.add(e.target);
      slots.add(_slot(e.target, e.at));
    }
    for (final d in ordered) {
      report.files++;
      final v = d.value;
      if (v is Map && v['format'] == trackerExportFormat) {
        _readOwn(v, events, report);
      } else if (v is List) {
        _readTrakt(v, events, known, slots, report);
      } else if (v is _WeTrakr) {
        _readWeTrakr(v, events, known, slots, report);
      } else {
        throw TrackerImportException('« ${d.key} » n’est pas un export connu.');
      }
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
      final id = _int(e['tmdb']);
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
          year: _int(e['year']),
          poster: e['poster'] as String?,
          addedAt: _date(e['added']) ?? DateTime.now(),
        ),
        report,
      );
    }
    for (final e in (doc['ratings'] as List?) ?? const []) {
      if (e is! Map) continue;
      final kind = TmdbKind.values.asNameMap()[e['kind']];
      final id = _int(e['tmdb']);
      if (kind == null || id == null) {
        report.skipped++;
        continue;
      }
      _addRating(kind, id, _int(e['rating']), null, report);
    }
    for (final e in (doc['favorites'] as List?) ?? const []) {
      if (e is! Map) continue;
      final kind = TmdbKind.values.asNameMap()[e['kind']];
      final id = _int(e['tmdb']);
      final title = e['title'];
      if (kind == null || id == null || title is! String) {
        report.skipped++;
        continue;
      }
      _addFavorite(kind, id, title, _date(e['added']), report);
    }
    for (final e in (doc['journal'] as List?) ?? const []) {
      if (e is! Map) continue;
      final id = _int(e['tmdb']);
      final at = _date(e['at']);
      final season = _int(e['season']);
      final episode = _int(e['episode']);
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

  /// Trakt: history (`history.json`, one item per watch), watched totals
  /// (`watched-movies.json`, `watched-shows.json`) and the watchlist.
  void _readTrakt(
    List<Object?> items,
    List<WatchEvent> events,
    Set<WatchTarget> known,
    Set<String> slots,
    TrackerImportReport report,
  ) {
    void watch(WatchTarget t, DateTime at, String key, String? title) {
      // Already there from WeTrakr (which reads Trakt too)?
      if (!slots.add(_slot(t, at))) return;
      events.add(
        WatchEvent(
          // Stable: the same Trakt item imported again is the same event.
          id: 'trakt:$key',
          target: t,
          watched: true,
          at: at,
          device: 'Trakt',
          title: title,
        ),
      );
    }

    final seen = <WatchTarget>{};
    for (final item in items) {
      if (item is! Map) {
        report.skipped++;
        continue;
      }
      final movie = item['movie'];
      final show = item['show'];
      final episode = item['episode'];
      final movieId = movie is Map ? _tmdb(movie) : null;
      final showId = show is Map ? _tmdb(show) : null;
      if (item.containsKey('rated_at')) {
        // ratings-movies.json, ratings-shows.json (seasons and episodes
        // have no rating here).
        final type = item['type'];
        if (type == 'movie' && movieId != null) {
          _addRating(
            TmdbKind.movie,
            movieId,
            _int(item['rating']),
            _date(item['rated_at']),
            report,
          );
        } else if (type == 'show' && showId != null) {
          _addRating(
            TmdbKind.tv,
            showId,
            _int(item['rating']),
            _date(item['rated_at']),
            report,
          );
        }
      } else if (item.containsKey('watched_at')) {
        // One watch of the history.
        final at = _date(item['watched_at']);
        final hid = item['id'];
        if (at == null || hid == null) {
          report.skipped++;
        } else if (movie is Map && movieId != null) {
          final id = movieId;
          watch(WatchTarget.movie(id), at, 'h$hid', movie['title'] as String?);
          known.add(WatchTarget.movie(id));
        } else if (show is Map && episode is Map && showId != null) {
          final id = showId;
          final s = _int(episode['season']);
          final n = _int(episode['number']);
          if (s == null || n == null) {
            report.skipped++;
            continue;
          }
          final t = WatchTarget.episode(id, s, n);
          watch(t, at, 'h$hid', _episodeTitle(show, s, n));
          known.add(t);
          _follow(show, id, report);
        } else {
          report.skipped++;
        }
      } else if (item.containsKey('listed_at')) {
        // The watchlist.
        final work = movie is Map ? movie : show;
        final kind = movie is Map ? TmdbKind.movie : TmdbKind.tv;
        final id = work is Map ? _tmdb(work) : null;
        if (id == null || work is! Map || work['title'] is! String) {
          report.skipped++;
          continue;
        }
        _addToLibrary(
          LibraryEntry(
            kind: kind,
            tmdbId: id,
            status: LibraryStatus.watchlist,
            title: work['title'] as String,
            year: _int(work['year']),
            addedAt: _date(item['listed_at']) ?? DateTime.now(),
          ),
          report,
        );
      } else if (item.containsKey('last_watched_at') ||
          item.containsKey('plays')) {
        // Watched totals: one watch at the last date, for what the history
        // did not give.
        final at = _date(item['last_watched_at']);
        if (movie is Map && movieId != null) {
          final t = WatchTarget.movie(movieId);
          if (at != null && !known.contains(t) && seen.add(t)) {
            watch(t, at, 'w${t.key}', movie['title'] as String?);
          }
        } else if (show is Map && showId != null) {
          final id = showId;
          _follow(show, id, report);
          for (final season in (item['seasons'] as List?) ?? const []) {
            if (season is! Map) continue;
            final s = _int(season['number']);
            for (final e in (season['episodes'] as List?) ?? const []) {
              if (e is! Map) continue;
              final n = _int(e['number']);
              final when = _date(e['last_watched_at']) ?? at;
              if (s == null || n == null || when == null) {
                report.skipped++;
                continue;
              }
              final t = WatchTarget.episode(id, s, n);
              if (!known.contains(t) && seen.add(t)) {
                watch(t, when, 'w${t.key}', _episodeTitle(show, s, n));
              }
            }
          }
        } else {
          report.skipped++;
        }
      } else {
        report.skipped++;
      }
    }
  }

  /// WeTrakr: `tracklog.csv` (every watch, and the status of series and
  /// movies), `ratings.csv` (series and movies; those of episodes have
  /// no place here) and `favorites.csv`. The other files (notes, lists,
  /// profile) are not read.
  void _readWeTrakr(
    _WeTrakr csv,
    List<WatchEvent> events,
    Set<WatchTarget> known,
    Set<String> slots,
    TrackerImportReport report,
  ) {
    if (csv.isFavorites) {
      for (final r in csv.rows) {
        final kind = switch (r['type']) {
          'movie' => TmdbKind.movie,
          'show' => TmdbKind.tv,
          _ => null,
        };
        final id = _int(r['tmdb_id']);
        final title = r['title'] ?? '';
        if (kind == null || id == null || title.isEmpty) {
          report.skipped++;
          continue;
        }
        _addFavorite(kind, id, title, _date(r['created_at']), report);
      }
      return;
    }
    if (csv.isRatings) {
      for (final r in csv.rows) {
        final kind = switch (r['type']) {
          'movie' => TmdbKind.movie,
          'show' => TmdbKind.tv,
          _ => null,
        };
        final id = _int(r['tmdb_id']);
        if (kind == null || id == null) continue;
        _addRating(
          kind,
          id,
          _int(double.tryParse(r['rating'] ?? '')?.round()),
          _date(r['rated_at']) ??
              _date(r['created_at']) ??
              _date(r['updated_at']),
          report,
        );
      }
      return;
    }
    // Series and movies with a status first, so that their watched
    // episodes do not decide it.
    for (final r in csv.rows) {
      final type = r['type'];
      if (type != 'show' && type != 'movie') continue;
      final id = _int(r['tmdb_id']);
      final title = r['title'] ?? '';
      if (id == null || title.isEmpty) {
        report.skipped++;
        continue;
      }
      final status = switch ((type, r['status'])) {
        ('show', 'watched' || 'watching' || 'waiting') =>
          LibraryStatus.following,
        (_, 'dropped') => LibraryStatus.stopped,
        (_, 'planning') => LibraryStatus.watchlist,
        _ => null, // A movie watched is in the journal.
      };
      if (status != null) {
        _addToLibrary(
          LibraryEntry(
            kind: type == 'show' ? TmdbKind.tv : TmdbKind.movie,
            tmdbId: id,
            status: status,
            title: title,
            year: _int(r['year']),
            addedAt: _date(r['tracked_at']) ?? DateTime.now(),
          ),
          report,
        );
      }
      if (type == 'movie' && r['status'] == 'watched') {
        _weTrakrWatch(r, WatchTarget.movie(id), title, events, slots, report);
      }
    }
    for (final r in csv.rows) {
      if (r['type'] != 'episode' || r['status'] != 'watched') continue;
      final id = _int(r['show_tmdb_id']);
      final s = _int(r['season_number']);
      final n = _int(r['episode_number']);
      if (id == null || s == null || n == null) {
        report.skipped++;
        continue;
      }
      final show = r['show_title'] ?? '';
      if (show.isNotEmpty) _follow({'title': show}, id, report);
      _weTrakrWatch(
        r,
        WatchTarget.episode(id, s, n),
        show.isEmpty ? null : _episodeTitle({'title': show}, s, n),
        events,
        slots,
        report,
      );
    }
  }

  void _weTrakrWatch(
    Map<String, String> r,
    WatchTarget t,
    String? title,
    List<WatchEvent> events,
    Set<String> slots,
    TrackerImportReport report,
  ) {
    // Without its date, the day WeTrakr last touched it.
    final at = _date(r['tracked_at']) ?? _date(r['updated_at']);
    if (at == null) {
      report.skipped++;
      return;
    }
    // Already there from Trakt, or a line given twice?
    if (!slots.add(_slot(t, at))) return;
    events.add(
      WatchEvent(
        // Stable: the same line imported again is the same event (WeTrakr
        // ids are only unique within a type).
        id: 'wetrakr:${r['type']}:${r['wetrakr_id']}:${at.toUtc().toIso8601String()}',
        target: t,
        watched: true,
        at: at,
        device: 'WeTrakr',
        title: title,
      ),
    );
  }

  /// A series watched on Trakt is followed here (unless already in the
  /// library).
  void _follow(Map<Object?, Object?> show, int id, TrackerImportReport r) {
    final title = show['title'];
    if (title is! String) return;
    _addToLibrary(
      LibraryEntry(
        kind: TmdbKind.tv,
        tmdbId: id,
        status: LibraryStatus.following,
        title: title,
        year: _int(show['year']),
        addedAt: DateTime.now(),
      ),
      r,
    );
  }

  /// A rating from 1 to 10, unless the work already has one here.
  void _addRating(
    TmdbKind kind,
    int id,
    int? value,
    DateTime? at,
    TrackerImportReport report,
  ) {
    if (value == null || value < 1 || value > 10) {
      report.skipped++;
      return;
    }
    if (rating(kind, id) != null) return;
    setRating(kind, id, value, at: at);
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

/// The same watch, whatever the service it came from: the target and the
/// minute.
String _slot(WatchTarget t, DateTime at) =>
    '${t.key}@${at.toUtc().millisecondsSinceEpoch ~/ 60000}';

/// A CSV file of a WeTrakr export this app reads; the others are ignored.
class _WeTrakr {
  _WeTrakr(this.rows, {this.isRatings = false, this.isFavorites = false});

  final List<Map<String, String>> rows;
  final bool isRatings;
  final bool isFavorites;

  static _WeTrakr? read(List<int> bytes) {
    final table = _parseCsv(utf8.decode(bytes, allowMalformed: true));
    if (table.isEmpty) return null;
    final header = table.first;
    final isLog = header.contains('tracked_at') && header.contains('status');
    final isRatings =
        !isLog && header.contains('rating') && header.contains('tmdb_id');
    // Only works: the other files with these columns name lists, notes
    // or episodes.
    final isFavorites =
        !isLog &&
        !isRatings &&
        header.contains('tmdb_id') &&
        header.contains('created_at') &&
        !header.contains('show_title') &&
        !header.contains('list_name');
    if (!isLog && !isRatings && !isFavorites) return null;
    return _WeTrakr(
      [
        for (final row in table.skip(1))
          if (row.length > 1 || row.first.isNotEmpty)
            {
              for (var i = 0; i < header.length && i < row.length; i++)
                header[i]: row[i],
            },
      ],
      isRatings: isRatings,
      isFavorites: isFavorites,
    );
  }
}

/// RFC 4180: quoted cells may hold commas, quotes and line breaks.
List<List<String>> _parseCsv(String text) {
  if (text.startsWith('\uFEFF')) text = text.substring(1);
  final rows = <List<String>>[];
  var row = <String>[];
  final cell = StringBuffer();
  var quoted = false;
  for (var i = 0; i < text.length; i++) {
    final c = text[i];
    if (quoted) {
      if (c == '"') {
        if (i + 1 < text.length && text[i + 1] == '"') {
          cell.write('"');
          i++;
        } else {
          quoted = false;
        }
      } else {
        cell.write(c);
      }
    } else if (c == '"') {
      quoted = true;
    } else if (c == ',') {
      row.add(cell.toString());
      cell.clear();
    } else if (c == '\n' || c == '\r') {
      if (c == '\r' && i + 1 < text.length && text[i + 1] == '\n') i++;
      row.add(cell.toString());
      cell.clear();
      rows.add(row);
      row = <String>[];
    } else {
      cell.write(c);
    }
  }
  if (cell.isNotEmpty || row.isNotEmpty) {
    row.add(cell.toString());
    rows.add(row);
  }
  return rows;
}

/// Reading order: Trakt history, then the rest, then Trakt totals.
int _rank(Object? doc) {
  if (doc is List && doc.isNotEmpty && doc.first is Map) {
    final first = doc.first as Map;
    if (first.containsKey('watched_at')) return 0;
    if (first.containsKey('last_watched_at') || first.containsKey('plays')) {
      return 2;
    }
  }
  return 1;
}

Object? _json(String name, List<int> bytes) {
  try {
    return jsonDecode(utf8.decode(bytes, allowMalformed: true));
  } on FormatException {
    throw TrackerImportException('« $name » n’est pas un fichier JSON.');
  }
}

int? _int(Object? v) => switch (v) {
  int() => v,
  num() => v.toInt(),
  String() => int.tryParse(v),
  _ => null,
};

int? _tmdb(Map<Object?, Object?> work) {
  final ids = work['ids'];
  return ids is Map ? _int(ids['tmdb']) : null;
}

DateTime? _date(Object? v) => v is String ? DateTime.tryParse(v) : null;

String? _episodeTitle(Map<Object?, Object?> show, int s, int n) {
  final title = show['title'];
  if (title is! String) return null;
  final code =
      'S${s.toString().padLeft(2, '0')}E${n.toString().padLeft(2, '0')}';
  return '$title · $code';
}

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
