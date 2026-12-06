import 'package:sqlite3/sqlite3.dart';

import '../model.dart';
import '../parsing/title_parser.dart';
import '../store/catalog_store.dart';

/// One entry ready to be written.
class ItemRecord {
  ItemRecord({
    required this.externalId,
    required this.rawName,
    required this.parsed,
    required this.hash,
    this.categoryExternalId,
    this.logo,
    this.container,
    this.url,
    this.epgId,
    this.tmdbId,
    this.rating,
    this.addedAt,
    this.archiveDays,
  });

  final String externalId;
  final String rawName;
  final ParsedTitle parsed;

  /// Hash of the provider data; unchanged hash = nothing to write.
  final int hash;
  final String? categoryExternalId;
  final String? logo;
  final String? container;
  final String? url;
  final String? epgId;
  final int? tmdbId;
  final double? rating;
  final int? addedAt;

  /// Days of replay of a live channel; null without replay.
  final int? archiveDays;
}

/// Counters of one import.
class KindImportStats {
  KindImportStats(this.kind);
  final ContentKind kind;
  int total = 0;
  int inserted = 0;
  int updated = 0;
  int moved = 0;
  int deleted = 0;
  Duration duration = Duration.zero;

  int get unchanged => total - inserted - updated - moved;
  bool get changed => inserted + updated + moved + deleted > 0;

  @override
  String toString() =>
      '${kind.name}: $total (new $inserted, changed $updated, moved $moved, '
      'removed $deleted) in ${duration.inMilliseconds} ms';
}

/// Writes the entries of one (source, kind) into the store, touching only
/// what changed since the previous import. Everything happens in one
/// transaction: if the import fails half-way, the previous data stays.
class KindWriter {
  /// With [ownTransaction] false, the caller opens and commits the
  /// transaction (used to write several kinds in one pass).
  KindWriter(this.store, this.sourceId, this.kind, {this.ownTransaction = true})
    : stats = KindImportStats(kind) {
    final db = store.db;
    for (final r in db.select(
      'SELECT id, external_id, hash, position FROM items '
      'WHERE source_id = ? AND kind = ?',
      [sourceId, kind.name],
    )) {
      _existing[r['external_id'] as String] = (
        id: r['id'] as int,
        hash: r['hash'] as int,
        position: r['position'] as int,
      );
    }
    if (ownTransaction) db.execute('BEGIN IMMEDIATE');
    _insert = db.prepare('''
      INSERT INTO items (source_id, kind, external_id, category_external_id,
        raw_name, title, year, season, episode, audio, subtitles, quality,
        platform, language_source, logo, container, url, epg_id, tmdb_id,
        rating, added_at, archive_days, position, group_key, hash)
      VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?,
        ?, ?, ?)
    ''');
    _update = db.prepare('''
      UPDATE items SET category_external_id = ?, raw_name = ?, title = ?,
        year = ?, season = ?, episode = ?, audio = ?, subtitles = ?,
        quality = ?, platform = ?, language_source = ?, logo = ?,
        container = ?, url = ?, epg_id = ?, tmdb_id = ?, rating = ?,
        added_at = ?, archive_days = ?, position = ?, group_key = ?, hash = ?
      WHERE id = ?
    ''');
    _move = db.prepare('UPDATE items SET position = ? WHERE id = ?');
    _ftsInsert = db.prepare(
      'INSERT INTO items_fts (rowid, title) VALUES (?, ?)',
    );
    _ftsDelete = db.prepare('DELETE FROM items_fts WHERE rowid = ?');
  }

  final CatalogStore store;
  final int sourceId;
  final ContentKind kind;
  final KindImportStats stats;
  final bool ownTransaction;
  final _existing = <String, ({int id, int hash, int position})>{};
  final _seen = <String>{};
  final _watch = Stopwatch()..start();
  late final PreparedStatement _insert;
  late final PreparedStatement _update;
  late final PreparedStatement _move;
  late final PreparedStatement _ftsInsert;
  late final PreparedStatement _ftsDelete;
  bool _done = false;

  void add(ItemRecord r) => addLazy(r.externalId, r.hash, () => r);

  /// Like [add], but [build] (which parses the title) only runs for new or
  /// changed entries: a refresh without changes parses nothing.
  void addLazy(String externalId, int hash, ItemRecord Function() build) {
    // Providers sometimes list the same id twice: keep the first.
    if (!_seen.add(externalId)) return;
    final position = stats.total++;
    final old = _existing[externalId];
    if (old != null && old.hash == hash) {
      if (old.position != position) {
        _move.execute([position, old.id]);
        stats.moved++;
      }
      return;
    }
    final r = build();
    final p = r.parsed;
    final values = <Object?>[
      r.categoryExternalId,
      r.rawName,
      p.title,
      p.year,
      p.season,
      p.episode,
      _join(p.audio),
      _join(p.subtitles),
      _join(p.quality),
      p.platform,
      p.languageSource.name,
      r.logo,
      r.container,
      r.url,
      r.epgId,
      r.tmdbId,
      r.rating,
      r.addedAt,
      r.archiveDays,
      position,
      groupKeyFor(
        kind: kind == ContentKind.episode ? 'series' : kind.name,
        title: p.title,
        year: kind == ContentKind.episode ? null : p.year,
        tmdbId: r.tmdbId,
      ),
      r.hash,
    ];
    if (old == null) {
      _insert.execute([sourceId, kind.name, r.externalId, ...values]);
      _ftsInsert.execute([store.db.lastInsertRowId, p.title]);
      stats.inserted++;
    } else {
      _update.execute([...values, old.id]);
      _ftsDelete.execute([old.id]);
      _ftsInsert.execute([old.id, p.title]);
      stats.updated++;
    }
  }

  /// Removes entries no longer listed by the provider and commits.
  KindImportStats commit() {
    final db = store.db;
    try {
      final gone = [
        for (final e in _existing.entries)
          if (!_seen.contains(e.key)) e.value.id,
      ];
      for (var i = 0; i < gone.length; i += 500) {
        final chunk = gone.sublist(i, (i + 500).clamp(0, gone.length));
        final marks = List.filled(chunk.length, '?').join(',');
        db.execute('DELETE FROM items_fts WHERE rowid IN ($marks)', chunk);
        db.execute('DELETE FROM items WHERE id IN ($marks)', chunk);
      }
      stats.deleted = gone.length;
      if (kind == ContentKind.live) _shareGuideIds();
      db.execute(
        'INSERT INTO refreshes (source_id, kind, refreshed_at, item_count) '
        'VALUES (?, ?, ?, ?) ON CONFLICT (source_id, kind) DO UPDATE SET '
        'refreshed_at = excluded.refreshed_at, '
        'item_count = excluded.item_count',
        [
          sourceId,
          kind.name,
          DateTime.now().millisecondsSinceEpoch,
          stats.total,
        ],
      );
      if (ownTransaction) db.execute('COMMIT');
    } catch (_) {
      rollback();
      rethrow;
    } finally {
      _dispose();
    }
    stats.duration = _watch.elapsed;
    return stats;
  }

  /// Copies of a channel (same name, e.g. eleven "TF1") often carry the
  /// guide id on some of them only: the others get it too, so that every
  /// copy shows its programmes.
  void _shareGuideIds() => store.db.execute(
    '''
    UPDATE items SET epg_id = (
      SELECT j.epg_id FROM items j
      WHERE j.source_id = items.source_id AND j.kind = 'live'
        AND j.group_key = items.group_key AND j.epg_id <> ''
      GROUP BY j.epg_id ORDER BY COUNT(*) DESC LIMIT 1)
    WHERE source_id = ? AND kind = 'live' AND (epg_id IS NULL OR epg_id = '')
      AND EXISTS (
        SELECT 1 FROM items j
        WHERE j.source_id = items.source_id AND j.kind = 'live'
          AND j.group_key = items.group_key AND j.epg_id <> '')
    ''',
    [sourceId],
  );

  /// Cancels everything written by this writer.
  void rollback() {
    if (_done) return;
    try {
      if (ownTransaction) store.db.execute('ROLLBACK');
    } finally {
      _dispose();
    }
  }

  void _dispose() {
    if (_done) return;
    _done = true;
    _insert.close();
    _update.close();
    _move.close();
    _ftsInsert.close();
    _ftsDelete.close();
  }

  static String _join(Set<String> values) =>
      values.isEmpty ? '' : (values.toList()..sort()).join(',');
}

/// Replaces the categories of one (source, kind), keeping their ids stable.
void writeCategories(
  CatalogStore store,
  int sourceId,
  ContentKind kind,
  List<({String id, String name})> categories,
  TitleParser parser, {
  bool ownTransaction = true,
}) {
  final db = store.db;
  if (ownTransaction) db.execute('BEGIN IMMEDIATE');
  try {
    final upsert = db.prepare('''
      INSERT INTO categories (source_id, kind, external_id, name, position,
        languages)
      VALUES (?, ?, ?, ?, ?, ?)
      ON CONFLICT (source_id, kind, external_id) DO UPDATE SET
        name = excluded.name, position = excluded.position,
        languages = excluded.languages
    ''');
    final ids = <String>[];
    for (var i = 0; i < categories.length; i++) {
      final c = categories[i];
      ids.add(c.id);
      final langs = parser.languagesOfCategory(c.name).toList()..sort();
      upsert.execute([sourceId, kind.name, c.id, c.name, i, langs.join(',')]);
    }
    upsert.close();
    // Adult categories start hidden, once: shown again by the user, they
    // stay shown (the settings remember it was done).
    for (final c in categories) {
      if (!isAdultCategory(c.name)) continue;
      final key = 'adult.hidden.$sourceId.${kind.name}.${c.id}';
      if (db.select('SELECT 1 FROM settings WHERE key = ?', [key]).isNotEmpty) {
        continue;
      }
      db.execute(
        'INSERT INTO category_edits (source_id, kind, external_id, hidden) '
        'VALUES (?, ?, ?, 1) ON CONFLICT (source_id, kind, external_id) '
        'DO UPDATE SET hidden = 1',
        [sourceId, kind.name, c.id],
      );
      db.execute('INSERT INTO settings (key, value) VALUES (?, ?)', [key, '1']);
    }
    final marks = List.filled(ids.length, '?').join(',');
    db.execute(
      'DELETE FROM categories WHERE source_id = ? AND kind = ?'
      '${ids.isEmpty ? '' : ' AND external_id NOT IN ($marks)'}',
      [sourceId, kind.name, ...ids],
    );
    if (ownTransaction) db.execute('COMMIT');
  } catch (_) {
    if (ownTransaction) db.execute('ROLLBACK');
    rethrow;
  }
}

/// Convenience for tests and tools.
extension ResultSetFirstInt on ResultSet {
  int get firstInt => first.columnAt(0) as int;
}
