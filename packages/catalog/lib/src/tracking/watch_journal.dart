import 'dart:math';

import 'package:sqlite3/sqlite3.dart' show Row;

import '../store/catalog_store.dart';

/// What was watched, by its TMDB identity: a movie, or an episode of a
/// series (series id, season, episode). The same on every device and in
/// the tracker app, whatever the playlist.
class WatchTarget {
  const WatchTarget.movie(this.tmdbId) : season = null, episode = null;

  const WatchTarget.episode(this.tmdbId, int this.season, int this.episode);

  final int tmdbId;
  final int? season;
  final int? episode;

  bool get isEpisode => season != null;

  /// `movie:603` or `episode:1399:1:2`.
  String get key =>
      isEpisode ? 'episode:$tmdbId:$season:$episode' : 'movie:$tmdbId';

  static WatchTarget? parse(String key) {
    final p = key.split(':');
    final id = p.length > 1 ? int.tryParse(p[1]) : null;
    if (id == null) return null;
    if (p[0] == 'movie' && p.length == 2) return WatchTarget.movie(id);
    if (p[0] == 'episode' && p.length == 4) {
      final s = int.tryParse(p[2]);
      final e = int.tryParse(p[3]);
      if (s != null && e != null) return WatchTarget.episode(id, s, e);
    }
    return null;
  }

  @override
  bool operator ==(Object other) => other is WatchTarget && other.key == key;

  @override
  int get hashCode => key.hashCode;

  @override
  String toString() => key;
}

/// One entry of the journal: watched (or, to take it back, not watched),
/// when, and on which device. Entries are only ever added, so journals of
/// several devices merge without conflict.
class WatchEvent {
  const WatchEvent({
    required this.id,
    required this.target,
    required this.watched,
    required this.at,
    required this.device,
    this.title,
  });

  /// Random and unique: the same event read twice is kept once.
  final String id;
  final WatchTarget target;
  final bool watched;
  final DateTime at;
  final String device;

  /// What to show, e.g. `Breaking Bad · S01E02`.
  final String? title;
}

final _random = Random.secure();

String _newId() => [
  for (var i = 0; i < 16; i++)
    _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
].join();

/// A new journal entry (not yet saved: see [WatchJournal.mergeWatchEvents]).
WatchEvent newWatchEvent(
  WatchTarget target, {
  required String device,
  bool watched = true,
  String? title,
  DateTime? at,
}) => WatchEvent(
  id: _newId(),
  target: target,
  watched: watched,
  at: at ?? DateTime.now(),
  device: device,
  title: title,
);

/// Journal of what was watched, and small settings.
extension WatchJournal on CatalogStore {
  /// Share of a movie or an episode to watch before it counts as watched.
  static const defaultThreshold = 0.9;

  double get watchThreshold =>
      double.tryParse(setting('watch.threshold') ?? '') ?? defaultThreshold;

  set watchThreshold(double value) =>
      setSetting('watch.threshold', value.toString());

  String? setting(String key) {
    final rows = db.select('SELECT value FROM settings WHERE key = ?', [key]);
    return rows.isEmpty ? null : rows.first['value'] as String?;
  }

  void setSetting(String key, String? value) => value == null
      ? db.execute('DELETE FROM settings WHERE key = ?', [key])
      : db.execute(
          'INSERT INTO settings (key, value) VALUES (?, ?) '
          'ON CONFLICT (key) DO UPDATE SET value = excluded.value',
          [key, value],
        );

  /// Adds "watched" (or "not watched") to the journal.
  WatchEvent logWatch(
    WatchTarget target, {
    required String device,
    bool watched = true,
    String? title,
    DateTime? at,
  }) {
    final event = newWatchEvent(
      target,
      device: device,
      watched: watched,
      title: title,
      at: watched && at != null ? watchedAt(target, at) : at,
    );
    mergeWatchEvents([event]);
    return event;
  }

  /// [at], unless [target] was marked not watched later: then just after
  /// that. The last event says the state, so watched on an older day after
  /// being taken back would otherwise not count.
  DateTime watchedAt(WatchTarget target, DateTime at) {
    final last =
        db.select(
              'SELECT MAX(at) AS at FROM watch_events '
              'WHERE target = ? AND watched = 0',
              [target.key],
            ).first['at']
            as int?;
    if (last == null || at.millisecondsSinceEpoch > last) return at;
    return DateTime.fromMillisecondsSinceEpoch(last + 1000);
  }

  /// Adds events read elsewhere (another device); those already known are
  /// skipped. Returns how many were new.
  int mergeWatchEvents(Iterable<WatchEvent> events) {
    final insert = db.prepare(
      'INSERT OR IGNORE INTO watch_events '
      '(id, target, tmdb_id, watched, at, device, title) '
      'VALUES (?, ?, ?, ?, ?, ?, ?)',
    );
    var added = 0;
    db.execute('BEGIN');
    try {
      for (final e in events) {
        insert.execute([
          e.id,
          e.target.key,
          e.target.tmdbId,
          e.watched ? 1 : 0,
          e.at.millisecondsSinceEpoch,
          e.device,
          e.title,
        ]);
        added += db.updatedRows;
      }
      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    } finally {
      insert.close();
    }
    return added;
  }

  /// The last word of the journal on [target]: true (watched), false
  /// (taken back) or null (never marked).
  bool? watchState(WatchTarget target) {
    final rows = db.select(
      'SELECT watched FROM watch_events WHERE target = ? '
      'ORDER BY at DESC, id DESC LIMIT 1',
      [target.key],
    );
    return rows.isEmpty ? null : rows.first['watched'] == 1;
  }

  /// Times [target] was watched (rewatches included).
  int watchCount(WatchTarget target) =>
      db
              .select(
                'SELECT COUNT(*) FROM watch_events '
                'WHERE target = ? AND watched = 1',
                [target.key],
              )
              .first
              .columnAt(0)
          as int;

  /// Every time [target] was marked watched, the most recent first.
  List<DateTime> watchedDays(WatchTarget target) => [
    for (final r in db.select(
      'SELECT at FROM watch_events WHERE target = ? AND watched = 1 '
      'ORDER BY at DESC',
      [target.key],
    ))
      DateTime.fromMillisecondsSinceEpoch(r['at'] as int),
  ];

  DateTime? lastWatched(WatchTarget target) {
    final rows = db.select(
      'SELECT MAX(at) AS at FROM watch_events '
      'WHERE target = ? AND watched = 1',
      [target.key],
    );
    final at = rows.first['at'] as int?;
    return at == null ? null : DateTime.fromMillisecondsSinceEpoch(at);
  }

  /// When an episode of each series was last marked watched, by TMDB id.
  Map<int, DateTime> lastEpisodeWatches() => {
    for (final r in db.select(
      'SELECT tmdb_id, MAX(at) AS at FROM watch_events '
      "WHERE watched = 1 AND target LIKE 'episode:%' GROUP BY tmdb_id",
    ))
      r['tmdb_id'] as int: DateTime.fromMillisecondsSinceEpoch(r['at'] as int),
  };

  /// Journal state of every movie or episode of TMDB work [tmdbId]: for a
  /// series, the targets of its episodes.
  Map<WatchTarget, bool> watchStates(int tmdbId) {
    final out = <WatchTarget, bool>{};
    for (final r in db.select(
      'SELECT target, watched FROM watch_events WHERE tmdb_id = ? '
      'ORDER BY at, id',
      [tmdbId],
    )) {
      final t = WatchTarget.parse(r['target'] as String);
      if (t != null) out[t] = r['watched'] == 1;
    }
    return out;
  }

  /// The journal, most recent first; the whole of it with a [limit] of -1.
  List<WatchEvent> watchHistory({int limit = 200, int offset = 0}) => _events(
    db.select(
      'SELECT * FROM watch_events ORDER BY at DESC, id DESC '
      'LIMIT ? OFFSET ?',
      [limit, offset],
    ),
  );

  /// Every watch that still counts (not taken back since), most recent
  /// first.
  List<WatchEvent> watchedHistory() => _events(
    db.select(
      'SELECT * FROM watch_events e WHERE watched = 1 AND NOT EXISTS ('
      'SELECT 1 FROM watch_events b WHERE b.target = e.target '
      'AND b.watched = 0 AND (b.at, b.id) > (e.at, e.id)) '
      'ORDER BY at DESC, id DESC',
    ),
  );

  /// Every time [target] was marked watched, the most recent first.
  List<WatchEvent> watches(WatchTarget target) => _events(
    db.select(
      'SELECT * FROM watch_events WHERE target = ? AND watched = 1 '
      'ORDER BY at DESC, id DESC',
      [target.key],
    ),
  );

  /// Another day for a watch. The synchronisation passes it on.
  void moveWatch(String id, DateTime at) {
    final rows = db.select('SELECT target FROM watch_events WHERE id = ?', [
      id,
    ]);
    if (rows.isEmpty) return;
    final target = WatchTarget.parse(rows.first['target'] as String);
    if (target == null) return;
    db.execute('UPDATE watch_events SET at = ? WHERE id = ?', [
      watchedAt(target, at).millisecondsSinceEpoch,
      id,
    ]);
  }

  /// Forgets a watch, here and, through the synchronisation, everywhere.
  void deleteWatch(String id) =>
      db.execute('DELETE FROM watch_events WHERE id = ?', [id]);

  /// [watchHistory] without what came before the last [hideHistory].
  List<WatchEvent> shownHistory() {
    final since = int.tryParse(setting('history.hiddenUntil') ?? '') ?? 0;
    return [
      for (final e in watchHistory(limit: -1))
        if (e.at.millisecondsSinceEpoch > since) e,
    ];
  }

  /// Empties the history shown on this device. The journal is shared with
  /// the tracker and the other devices: nothing is deleted from it.
  void hideHistory() => setSetting(
    'history.hiddenUntil',
    '${DateTime.now().millisecondsSinceEpoch}',
  );

  /// The whole journal, oldest first.
  List<WatchEvent> allWatchEvents() =>
      _events(db.select('SELECT * FROM watch_events ORDER BY at, id'));

  List<WatchEvent> _events(Iterable<Row> rows) => [
    for (final r in rows)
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
}
