import 'package:sqlite3/sqlite3.dart';

import '../model.dart';
import '../sync/catalog_sync.dart' show syncKey;

/// Local catalog database (SQLite). One file per device; it can always be
/// rebuilt from the providers, so it is never synchronised.
///
/// The connection is synchronous: in the apps, imports run in a background
/// isolate with their own connection (WAL mode lets the UI read meanwhile).
class CatalogStore {
  CatalogStore._(this.db) {
    _configure();
    _migrate();
  }

  /// Opens (or creates) the catalog at [path].
  factory CatalogStore.open(String path) => CatalogStore._(sqlite3.open(path));

  /// In-memory catalog, for tests.
  factory CatalogStore.inMemory() => CatalogStore._(sqlite3.openInMemory());

  final Database db;

  /// Languages of the user (ISO 639-1), most wanted first: their
  /// categories come first until the user orders the list by hand.
  List<String> preferredLanguages = const [];

  static const schemaVersion = 26;

  static const _busyTimeoutMs = 10000;

  void _configure() {
    // The UI and the import isolate each hold a connection: wait for the
    // other one's write lock instead of failing at once.
    db.execute('PRAGMA busy_timeout = $_busyTimeoutMs');
    db.execute('PRAGMA journal_mode = WAL');
    db.execute('PRAGMA synchronous = NORMAL');
    db.execute('PRAGMA foreign_keys = ON');
    db.execute('PRAGMA temp_store = MEMORY');
    db.execute('PRAGMA cache_size = -32000'); // 32 MB
  }

  /// Runs a write that can wait for a later try (playback progress): if
  /// another connection holds the write lock (an import, the TMDB matching),
  /// gives up after [wait] and returns false instead of blocking the UI.
  bool tryWrite(
    void Function() write, {
    Duration wait = const Duration(milliseconds: 200),
  }) {
    db.execute('PRAGMA busy_timeout = ${wait.inMilliseconds}');
    try {
      write();
      return true;
    } on SqliteException catch (e) {
      if (e.resultCode == _sqliteBusy || e.resultCode == _sqliteLocked) {
        return false;
      }
      rethrow;
    } finally {
      db.execute('PRAGMA busy_timeout = $_busyTimeoutMs');
    }
  }

  static const _sqliteBusy = 5;
  static const _sqliteLocked = 6;

  void _migrate() {
    final version = db.select('PRAGMA user_version').first.columnAt(0) as int;
    if (version >= schemaVersion) return;
    db.execute('BEGIN');
    try {
      if (version < 1) _createV1();
      if (version < 2) _createV2();
      if (version < 3) _createV3();
      if (version < 4) _createV4();
      if (version < 5) _createV5();
      if (version < 6) _createV6();
      if (version < 7) _createV7();
      if (version < 8) _createV8();
      if (version < 9) _createV9();
      if (version < 10) _createV10();
      if (version < 11) _createV11();
      if (version < 12) _createV12();
      if (version < 13) _createV13();
      if (version < 14) _createV14();
      if (version < 15) _createV15();
      if (version < 16) _createV16();
      if (version < 17) _createV17();
      if (version < 19) _createV19();
      if (version < 20) _createV20();
      if (version < 21) _createV21();
      if (version < 22) _createV22();
      if (version < 23) _createV23();
      if (version < 24) _createV24();
      if (version < 25) _createV25();
      if (version < 26) _removeM3uSources();
      db.execute('PRAGMA user_version = $schemaVersion');
      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    }
  }

  void _createV1() {
    db.execute('''
        CREATE TABLE IF NOT EXISTS sources (
          id INTEGER PRIMARY KEY,
          kind TEXT NOT NULL,
          name TEXT NOT NULL,
          url TEXT NOT NULL,
          created_at INTEGER NOT NULL
        );
        CREATE TABLE IF NOT EXISTS refreshes (
          source_id INTEGER NOT NULL REFERENCES sources(id) ON DELETE CASCADE,
          kind TEXT NOT NULL,
          refreshed_at INTEGER NOT NULL,
          item_count INTEGER NOT NULL,
          PRIMARY KEY (source_id, kind)
        );
        CREATE TABLE IF NOT EXISTS categories (
          id INTEGER PRIMARY KEY,
          source_id INTEGER NOT NULL REFERENCES sources(id) ON DELETE CASCADE,
          kind TEXT NOT NULL,
          external_id TEXT NOT NULL,
          name TEXT NOT NULL,
          position INTEGER NOT NULL,
          languages TEXT NOT NULL DEFAULT '',
          UNIQUE (source_id, kind, external_id)
        );
        CREATE TABLE IF NOT EXISTS items (
          id INTEGER PRIMARY KEY,
          source_id INTEGER NOT NULL REFERENCES sources(id) ON DELETE CASCADE,
          kind TEXT NOT NULL,
          external_id TEXT NOT NULL,
          category_external_id TEXT,
          raw_name TEXT NOT NULL,
          title TEXT NOT NULL,
          year INTEGER,
          season INTEGER,
          episode INTEGER,
          audio TEXT NOT NULL DEFAULT '',
          subtitles TEXT NOT NULL DEFAULT '',
          quality TEXT NOT NULL DEFAULT '',
          platform TEXT,
          language_source TEXT NOT NULL,
          logo TEXT,
          container TEXT,
          url TEXT,
          epg_id TEXT,
          tmdb_id INTEGER,
          rating REAL,
          added_at INTEGER,
          position INTEGER NOT NULL,
          group_key TEXT NOT NULL,
          hash INTEGER NOT NULL,
          UNIQUE (source_id, kind, external_id)
        );
        CREATE INDEX IF NOT EXISTS items_browse
          ON items (source_id, kind, category_external_id, position);
        CREATE INDEX IF NOT EXISTS items_group ON items (group_key);
        CREATE VIRTUAL TABLE IF NOT EXISTS items_fts USING fts5 (
          title,
          content = '',
          contentless_delete = 1,
          tokenize = 'trigram remove_diacritics 1'
        );
      ''');
  }

  /// TMDB matches, by group key: they do not depend on the source and
  /// survive refreshes and source removal.
  void _createV3() {
    db.execute('''
      CREATE TABLE IF NOT EXISTS tmdb_matches (
        group_key TEXT PRIMARY KEY,
        tmdb_id INTEGER,
        title TEXT,
        original_title TEXT,
        year INTEGER,
        poster TEXT,
        backdrop TEXT,
        overview TEXT,
        rating REAL,
        checked_at INTEGER NOT NULL
      );
      CREATE INDEX IF NOT EXISTS tmdb_matches_id ON tmdb_matches (tmdb_id);
    ''');
  }

  /// Personal layer over the provider's playlist: renamed, hidden and
  /// moved categories and entries, custom groups, manual TMDB matches.
  /// Imports never touch these tables, so edits survive every refresh.
  void _createV4() {
    final hasManual = db
        .select('PRAGMA table_info(tmdb_matches)')
        .any((r) => r['name'] == 'manual');
    if (!hasManual) {
      db.execute(
        'ALTER TABLE tmdb_matches ADD COLUMN manual INTEGER NOT NULL DEFAULT 0',
      );
    }
    db.execute('''
      CREATE TABLE IF NOT EXISTS category_edits (
        source_id INTEGER NOT NULL REFERENCES sources(id) ON DELETE CASCADE,
        kind TEXT NOT NULL,
        external_id TEXT NOT NULL,
        name TEXT,
        hidden INTEGER NOT NULL DEFAULT 0,
        position INTEGER,
        PRIMARY KEY (source_id, kind, external_id)
      );
      CREATE TABLE IF NOT EXISTS item_edits (
        source_id INTEGER NOT NULL REFERENCES sources(id) ON DELETE CASCADE,
        kind TEXT NOT NULL,
        external_id TEXT NOT NULL,
        name TEXT,
        hidden INTEGER NOT NULL DEFAULT 0,
        position INTEGER,
        PRIMARY KEY (source_id, kind, external_id)
      );
      CREATE TABLE IF NOT EXISTS custom_groups (
        id INTEGER PRIMARY KEY,
        kind TEXT NOT NULL,
        name TEXT NOT NULL,
        position INTEGER NOT NULL,
        created_at INTEGER NOT NULL
      );
      CREATE TABLE IF NOT EXISTS custom_group_items (
        group_id INTEGER NOT NULL
          REFERENCES custom_groups(id) ON DELETE CASCADE,
        source_id INTEGER NOT NULL REFERENCES sources(id) ON DELETE CASCADE,
        kind TEXT NOT NULL,
        external_id TEXT NOT NULL,
        position INTEGER NOT NULL,
        PRIMARY KEY (group_id, source_id, kind, external_id)
      );
    ''');
  }

  /// Programme guide (EPG), and the guide channel chosen by hand for a
  /// channel. Programmes are keyed by guide channel id, in lower case.
  void _createV5() {
    final hasEpg = db
        .select('PRAGMA table_info(item_edits)')
        .any((r) => r['name'] == 'epg_id');
    if (!hasEpg) db.execute('ALTER TABLE item_edits ADD COLUMN epg_id TEXT');
    // Original language of a work, and its English title when the original
    // one is neither French nor English (filled in by the TMDB matcher).
    final tmdbColumns = {
      for (final r in db.select('PRAGMA table_info(tmdb_matches)')) r['name'],
    };
    for (final c in ['original_language', 'english_title']) {
      if (!tmdbColumns.contains(c)) {
        db.execute('ALTER TABLE tmdb_matches ADD COLUMN $c TEXT');
      }
    }
    db.execute('''
      CREATE TABLE IF NOT EXISTS epg_channels (
        source_id INTEGER NOT NULL REFERENCES sources(id) ON DELETE CASCADE,
        id TEXT NOT NULL,
        name TEXT NOT NULL,
        PRIMARY KEY (source_id, id)
      );
      CREATE TABLE IF NOT EXISTS epg_programmes (
        source_id INTEGER NOT NULL REFERENCES sources(id) ON DELETE CASCADE,
        channel TEXT NOT NULL,
        start INTEGER NOT NULL,
        stop INTEGER NOT NULL,
        title TEXT NOT NULL,
        description TEXT,
        generation INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY (source_id, channel, start)
      ) WITHOUT ROWID;
      CREATE TABLE IF NOT EXISTS epg_refreshes (
        source_id INTEGER PRIMARY KEY REFERENCES sources(id) ON DELETE CASCADE,
        refreshed_at INTEGER NOT NULL,
        programme_count INTEGER NOT NULL,
        channel_count INTEGER NOT NULL
      );
    ''');
  }

  /// Journal of what was watched, by TMDB identity (kept when a source is
  /// removed), and small settings.
  void _createV6() {
    db.execute('''
      CREATE TABLE IF NOT EXISTS watch_events (
        id TEXT PRIMARY KEY,
        target TEXT NOT NULL,
        tmdb_id INTEGER NOT NULL,
        watched INTEGER NOT NULL,
        at INTEGER NOT NULL,
        device TEXT NOT NULL,
        title TEXT
      );
      CREATE INDEX IF NOT EXISTS watch_events_target
        ON watch_events (target, at);
      CREATE INDEX IF NOT EXISTS watch_events_work
        ON watch_events (tmdb_id);
      CREATE INDEX IF NOT EXISTS watch_events_at ON watch_events (at);
      CREATE TABLE IF NOT EXISTS settings (
        key TEXT PRIMARY KEY,
        value TEXT
      );
    ''');
  }

  /// Synchronisation between devices: sources and custom groups
  /// get an identity shared by every device, and the state last agreed with
  /// the others is kept, to tell what changed here since.
  void _createV7() {
    for (final table in ['sources', 'custom_groups']) {
      final hasUid = db
          .select('PRAGMA table_info($table)')
          .any((r) => r['name'] == 'uid');
      if (!hasUid) {
        db.execute('ALTER TABLE $table ADD COLUMN uid TEXT');
        db.execute('UPDATE $table SET uid = $newUidSql WHERE uid IS NULL');
      }
    }
    db.execute('''
      CREATE UNIQUE INDEX IF NOT EXISTS sources_uid ON sources (uid);
      CREATE UNIQUE INDEX IF NOT EXISTS custom_groups_uid
        ON custom_groups (uid);
      CREATE TABLE IF NOT EXISTS sync_base (
        key TEXT PRIMARY KEY,
        value TEXT,
        at INTEGER NOT NULL
      );
    ''');
  }

  /// The tracker's library: works followed or to watch, chosen
  /// from TMDB whatever the playlists; and the TMDB descriptions of series
  /// (seasons, episodes, air dates), kept to work offline.
  void _createV8() {
    db.execute('''
      CREATE TABLE IF NOT EXISTS library (
        kind TEXT NOT NULL,
        tmdb_id INTEGER NOT NULL,
        status TEXT NOT NULL,
        title TEXT NOT NULL,
        original_title TEXT,
        year INTEGER,
        poster TEXT,
        added_at INTEGER NOT NULL,
        PRIMARY KEY (kind, tmdb_id)
      );
      CREATE TABLE IF NOT EXISTS tmdb_shows (
        tmdb_id INTEGER PRIMARY KEY,
        language TEXT NOT NULL,
        json TEXT NOT NULL,
        fetched_at INTEGER NOT NULL
      );
    ''');
  }

  /// What « Suivie » last saw of each work of the list in each source: it
  /// tells a work that just arrived in the playlist (« Nouveau »). Kept on
  /// this device only.
  void _createV9() {
    db.execute('''
      CREATE TABLE IF NOT EXISTS followed_state (
        source_id INTEGER NOT NULL REFERENCES sources(id) ON DELETE CASCADE,
        kind TEXT NOT NULL,
        tmdb_id INTEGER NOT NULL,
        available INTEGER NOT NULL,
        since INTEGER NOT NULL,
        arrived INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY (source_id, kind, tmdb_id)
      );
    ''');
  }

  /// Running time and genres of works from TMDB, for the statistics.
  /// Kept on this device only.
  void _createV10() {
    db.execute('''
      CREATE TABLE IF NOT EXISTS tmdb_facts (
        kind TEXT NOT NULL,
        tmdb_id INTEGER NOT NULL,
        runtime INTEGER,
        genres TEXT NOT NULL DEFAULT '[]',
        fetched_at INTEGER NOT NULL,
        PRIMARY KEY (kind, tmdb_id)
      );
    ''');
  }

  /// « Disponible dans ta playlist » of the sources this device does not
  /// have, as the synchronisation brought it (see PlaylistAvailability).
  void _createV11() {
    db.execute('''
      CREATE TABLE IF NOT EXISTS availability (
        source_uid TEXT NOT NULL,
        kind TEXT NOT NULL,
        tmdb_id INTEGER NOT NULL,
        name TEXT NOT NULL,
        languages TEXT NOT NULL DEFAULT '[]',
        PRIMARY KEY (source_uid, kind, tmdb_id)
      );
    ''');
  }

  /// The first actors of a work, read with its facts (« Acteurs les plus
  /// vus »). Null: kept before, read again once; the rest stays meanwhile.
  void _createV21() {
    final columns = db.select('PRAGMA table_info(tmdb_facts)');
    if (columns.any((c) => c['name'] == 'actors')) return;
    db.execute('ALTER TABLE tmdb_facts ADD COLUMN actors TEXT');
  }

  /// The copies of a channel by their guide id, asked for each row of the
  /// channel list.
  void _createV22() {
    db.execute(
      'CREATE INDEX IF NOT EXISTS items_epg ON items '
      "(source_id, lower(epg_id)) WHERE kind = 'live'",
    );
  }

  /// TMDB genres of a match (`,28,12,`), to filter the lists; null until
  /// the work is looked up again.
  void _createV24() {
    final columns = db.select('PRAGMA table_info(tmdb_matches)');
    if (columns.any((c) => c['name'] == 'genre_ids')) return;
    db.execute('ALTER TABLE tmdb_matches ADD COLUMN genre_ids TEXT');
  }

  /// The release day of the movies to watch, for « À suivre »; null when
  /// TMDB has none.
  void _createV25() {
    db.execute('''
      CREATE TABLE IF NOT EXISTS film_releases (
        tmdb_id INTEGER PRIMARY KEY,
        released TEXT,
        fetched_at INTEGER NOT NULL
      );
    ''');
  }

  /// The M3U sources of the versions up to 0.34.2: nothing reads them any more.
  void _removeM3uSources() {
    db.execute(
      'DELETE FROM items_fts WHERE rowid IN (SELECT i.id FROM items i '
      "JOIN sources s ON s.id = i.source_id WHERE s.kind = 'm3u')",
    );
    db.execute("DELETE FROM sources WHERE kind = 'm3u'");
  }

  /// Logos the guide gives for the channels of a source (guide channel id
  /// in lower case): shown when the playlist has none.
  void _createV23() {
    db.execute('''
      CREATE TABLE IF NOT EXISTS epg_icons (
        source_id INTEGER NOT NULL REFERENCES sources(id) ON DELETE CASCADE,
        channel TEXT NOT NULL,
        icon TEXT NOT NULL,
        PRIMARY KEY (source_id, channel)
      ) WITHOUT ROWID;
    ''');
  }

  /// The poster of a work, read with its facts: imported works (Trakt,
  /// WeTrakr) and movies only in the journal had none. The facts kept
  /// so far are read again, once, to get it.
  void _createV12() {
    final columns = db.select('PRAGMA table_info(tmdb_facts)');
    if (columns.any((c) => c['name'] == 'poster')) return;
    db.execute('ALTER TABLE tmdb_facts ADD COLUMN poster TEXT');
    db.execute('DELETE FROM tmdb_facts');
  }

  /// The user's ratings out of 10 (see TrackerRatings).
  void _createV13() {
    db.execute('''
      CREATE TABLE IF NOT EXISTS ratings (
        kind TEXT NOT NULL,
        tmdb_id INTEGER NOT NULL,
        rating INTEGER NOT NULL,
        rated_at INTEGER NOT NULL,
        PRIMARY KEY (kind, tmdb_id)
      );
    ''');
  }

  /// Days of replay a live channel keeps (Xtream « tv_archive »).
  void _createV14() {
    final has = db
        .select('PRAGMA table_info(items)')
        .any((r) => r['name'] == 'archive_days');
    if (!has) db.execute('ALTER TABLE items ADD COLUMN archive_days INTEGER');
  }

  /// Category of a guide programme (« Film », « Sport »…).
  void _createV15() {
    final has = db
        .select('PRAGMA table_info(epg_programmes)')
        .any((r) => r['name'] == 'category');
    if (!has) {
      db.execute('ALTER TABLE epg_programmes ADD COLUMN category TEXT');
    }
  }

  /// No more personal text on the works of the library.
  void _createV16() {
    final has = db
        .select('PRAGMA table_info(library)')
        .any((r) => r['name'] == 'note');
    if (has) db.execute('ALTER TABLE library DROP COLUMN note');
  }

  /// The tracker's favorite works (see TrackerFavorites).
  void _createV17() {
    db.execute('''
      CREATE TABLE IF NOT EXISTS tracker_favorites (
        kind TEXT NOT NULL,
        tmdb_id INTEGER NOT NULL,
        title TEXT NOT NULL,
        added_at INTEGER NOT NULL,
        PRIMARY KEY (kind, tmdb_id)
      );
    ''');
  }

  /// Version 18 kept a corrected audio language per entry; the feature is
  /// gone and so is its column.
  void _createV19() {
    final has = db
        .select('PRAGMA table_info(item_edits)')
        .any((r) => r['name'] == 'audio');
    if (has) db.execute('ALTER TABLE item_edits DROP COLUMN audio');
  }

  /// « Lire sur la TV » (see PlayRequests).
  void _createV20() {
    db.execute('''
      CREATE TABLE IF NOT EXISTS play_request (
        kind TEXT NOT NULL,
        tmdb_id INTEGER NOT NULL,
        season INTEGER,
        episode INTEGER,
        title TEXT NOT NULL,
        at INTEGER NOT NULL
      );
    ''');
  }

  /// SQL giving a random identity (32 hexadecimal digits).
  static const newUidSql = 'lower(hex(randomblob(16)))';

  /// Works, playback progress and favorites.
  void _createV2() {
    db.execute('''
      CREATE INDEX IF NOT EXISTS items_works
        ON items (source_id, kind, group_key, position);
      CREATE TABLE IF NOT EXISTS progress (
        source_id INTEGER NOT NULL REFERENCES sources(id) ON DELETE CASCADE,
        kind TEXT NOT NULL,
        external_id TEXT NOT NULL,
        group_key TEXT NOT NULL,
        label TEXT,
        parent_id TEXT,
        position_ms INTEGER NOT NULL,
        duration_ms INTEGER NOT NULL,
        updated_at INTEGER NOT NULL,
        PRIMARY KEY (source_id, kind, external_id)
      );
      CREATE INDEX IF NOT EXISTS progress_recent
        ON progress (source_id, updated_at);
      CREATE TABLE IF NOT EXISTS favorites (
        source_id INTEGER NOT NULL REFERENCES sources(id) ON DELETE CASCADE,
        kind TEXT NOT NULL,
        key TEXT NOT NULL,
        added_at INTEGER NOT NULL,
        PRIMARY KEY (source_id, kind, key)
      );
    ''');
  }

  /// Adds a source and returns its id. [uid]: its identity on the other
  /// devices, when it is one of theirs added here too.
  int addSource({required String name, required String url, String? uid}) {
    db.execute(
      'INSERT INTO sources (kind, name, url, created_at, uid) '
      "VALUES ('xtream', ?, ?, ?, COALESCE(?, $newUidSql))",
      [name, url, DateTime.now().millisecondsSinceEpoch, uid],
    );
    return db.lastInsertRowId;
  }

  /// Changes the name and the displayed address of a source. Its catalog,
  /// edits, favorites and progress stay attached to it.
  void updateSource(int id, {required String name, required String url}) =>
      db.execute('UPDATE sources SET name = ?, url = ? WHERE id = ?', [
        name,
        url,
        id,
      ]);

  List<CatalogSource> sources() => [
    for (final r in db.select('SELECT * FROM sources ORDER BY id'))
      CatalogSource(
        id: r['id'] as int,
        name: r['name'] as String,
        url: r['url'] as String,
        uid: r['uid'] as String?,
      ),
  ];

  /// Removes a source and everything imported from it.
  void removeSource(int sourceId) {
    final uid = db.select('SELECT uid FROM sources WHERE id = ?', [
      sourceId,
    ]).firstOrNull?['uid'];
    db.execute('BEGIN');
    try {
      // Tells the next synchronisation: a source missing here is otherwise
      // one this device never had.
      db.execute(
        'UPDATE sync_base SET value = NULL, at = MAX(at + 1, ?) WHERE key = ?',
        [
          DateTime.now().millisecondsSinceEpoch,
          syncKey('source', [uid]),
        ],
      );
      db.execute(
        'DELETE FROM items_fts WHERE rowid IN '
        '(SELECT id FROM items WHERE source_id = ?)',
        [sourceId],
      );
      db.execute('DELETE FROM sources WHERE id = ?', [sourceId]);
      // SQLite gives the id of the last source again to the next one.
      db.execute('DELETE FROM settings WHERE key LIKE ?', [
        'tracks.$sourceId.%',
      ]);
      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    }
  }

  /// When [kind] was last refreshed for [sourceId], or null.
  DateTime? lastRefresh(int sourceId, ContentKind kind) {
    final rows = db.select(
      'SELECT refreshed_at FROM refreshes WHERE source_id = ? AND kind = ?',
      [sourceId, kind.name],
    );
    if (rows.isEmpty) return null;
    return DateTime.fromMillisecondsSinceEpoch(rows.first.columnAt(0) as int);
  }

  int count({int? sourceId, ContentKind? kind}) {
    final where = <String>[];
    final args = <Object>[];
    if (sourceId != null) {
      where.add('source_id = ?');
      args.add(sourceId);
    }
    if (kind != null) {
      where.add('kind = ?');
      args.add(kind.name);
    }
    final sql =
        'SELECT COUNT(*) FROM items'
        '${where.isEmpty ? '' : ' WHERE ${where.join(' AND ')}'}';
    return db.select(sql, args).first.columnAt(0) as int;
  }

  /// The number of entries of each kind of [sourceId], in one pass.
  Map<ContentKind, int> countsByKind(int sourceId) {
    final counts = {for (final k in ContentKind.values) k: 0};
    for (final r in db.select(
      'SELECT kind, COUNT(*) AS n FROM items WHERE source_id = ? GROUP BY kind',
      [sourceId],
    )) {
      final kind = ContentKind.values.asNameMap()[r['kind']];
      if (kind != null) counts[kind] = r['n'] as int;
    }
    return counts;
  }

  void close() => db.close();
}
