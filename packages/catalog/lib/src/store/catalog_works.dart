import '../model.dart';
import '../parsing/language_table.dart';
import '../parsing/normalize.dart';
import 'catalog_browse.dart';
import 'catalog_store.dart';

/// Where a movie or an episode was left.
class PlaybackProgress {
  const PlaybackProgress({
    required this.sourceId,
    required this.kind,
    required this.externalId,
    required this.groupKey,
    required this.position,
    required this.duration,
    required this.updatedAt,
    this.label,
    this.parentId,
  });

  final int sourceId;

  /// `movie` or `episode` (Xtream episodes are not catalog items).
  final ContentKind kind;
  final String externalId;

  /// Work it belongs to: the movie, or the series of an episode.
  final String groupKey;

  /// What to show in "continue watching", e.g. `S01E02 · Pilot`.
  final String? label;

  /// Xtream series id of an episode.
  final String? parentId;
  final Duration position;
  final Duration duration;
  final DateTime updatedAt;

  double get fraction => duration.inMilliseconds <= 0
      ? 0
      : (position.inMilliseconds / duration.inMilliseconds).clamp(0, 1);

  /// Seen to the end (credits included).
  bool get finished => fraction >= PlaybackProgress.finishedAt;

  /// Worth offering to resume.
  bool get resumable => !finished && position >= const Duration(seconds: 30);

  static const finishedAt = 0.9;
}

/// The order of a list of works: the menu's, or the newest added, best
/// rated or most recent first.
enum WorkSort {
  menu('Ordre du fournisseur'),
  added('Ajout récent'),
  rating('Note TMDB'),
  year('Année'),
  title('A-Z');

  const WorkSort(this.label);
  final String label;
}

/// Movies and series shown as works: one tile per work whatever its
/// languages, qualities and categories, with every version behind it.
extension CatalogWorks on CatalogStore {
  /// One item id per work (its first version), in the menu's order or by
  /// [sort]; with [minRating], only the works rated that much (TMDB, else
  /// the provider); with [decade] (1990), only the works of those ten years;
  /// with [language], only those with a version in it; with [genre], only
  /// those of this TMDB genre. On a huge list this takes a fraction of a
  /// second: call it off the UI isolate.
  List<int> workIds(
    int sourceId,
    ContentKind kind, {
    String? categoryId,
    WorkSort sort = WorkSort.menu,
    double? minRating,
    int? decade,
    String? language,
    int? genre,
  }) {
    final having = [
      if (minRating != null) 'r >= ?',
      if (decade != null) 'y >= ? AND y < ?',
      // One version at least in this language.
      if (language != null) "MAX(instr(',' || i.audio || ',', ?)) > 0",
      if (genre != null) 'MAX(instr(m.genre_ids, ?)) > 0',
    ];
    final rows = db.select(
      // Titles TMDB recognised as the same work (e.g. "Le Parrain" and
      // "The Godfather") make one tile.
      // Across categories, the works follow the menu's order of categories.
      'SELECT i.id, MIN(${categoryId == null ? 'COALESCE((${categoryRank()}) * 100000000 + COALESCE(e.position, c.position), 999999999) * 10000000 + ' : ''}'
      // MIN() alone picks the row of i.id (SQLite's bare column): the
      // sort keys are averages over the versions.
      'i.position) AS p, AVG(i.added_at) AS a, '
      '${sort == WorkSort.title ? '$_shownTitle AS t, ' : ''}'
      'AVG(COALESCE(m.rating, i.rating)) AS r, '
      'AVG(COALESCE(m.year, i.year)) AS y FROM items i '
      'LEFT JOIN tmdb_matches m ON m.group_key = i.group_key $editJoins'
      // Joined by its index: a precomputed table of ranks would be read
      // through once per entry.
      '${categoryId == null ? 'LEFT JOIN categories c ON c.source_id = i.source_id '
                'AND c.kind = i.kind AND c.external_id = i.category_external_id '
                'LEFT JOIN category_edits e ON e.source_id = c.source_id '
                'AND e.kind = c.kind AND e.external_id = c.external_id ' : ''}'
      'WHERE i.source_id = ? AND i.kind = ? AND $visibleItem'
      '${categoryId == null ? '' : ' AND i.category_external_id = ?'} '
      'GROUP BY COALESCE(m.tmdb_id, i.group_key) '
      '${having.isEmpty ? '' : 'HAVING ${having.join(' AND ')} '}'
      'ORDER BY ${switch (sort) {
        WorkSort.menu => 'p',
        WorkSort.added => 'a IS NULL, a DESC, p',
        WorkSort.rating => 'r IS NULL, r DESC, p',
        WorkSort.year => 'y IS NULL, y DESC, p',
        WorkSort.title => 'p',
      }}',
      [
        sourceId,
        kind.name,
        ?categoryId,
        ?minRating,
        if (decade != null) ...[decade, decade + 10],
        if (language != null) ',$language,',
        if (genre != null) ',$genre,',
      ],
    );
    if (sort != WorkSort.title) return [for (final r in rows) r['id'] as int];
    // Sorted here: SQLite puts « Été » after « Z ».
    final keyed = [
      for (final (i, r) in rows.indexed)
        (foldDiacritics(r['t'] as String? ?? ''), i, r['id'] as int),
    ]..sort((a, b) => a.$1 != b.$1 ? a.$1.compareTo(b.$1) : a.$2 - b.$2);
    return [for (final k in keyed) k.$3];
  }

  /// The title under a work's poster (see `CatalogItem.originalTitle`).
  static const _shownTitle =
      "COALESCE(ie.name, CASE WHEN m.tmdb_id IS NULL THEN NULL "
      "WHEN m.original_language NOT IN ('fr', 'en') "
      "AND COALESCE(m.english_title, '') <> '' THEN m.english_title "
      'ELSE m.original_title END, i.title)';

  /// Works the provider added last (« Nouveautés »), newest first; one id
  /// per work, like [workIds]. Empty when the provider gives no dates.
  List<int> newWorkIds(int sourceId, ContentKind kind, {int limit = 120}) => [
    for (final r in db.select(
      // A bare column with MAX(): SQLite takes it from the newest row.
      'SELECT i.id, MAX(i.added_at) AS a FROM items i '
      'LEFT JOIN tmdb_matches m ON m.group_key = i.group_key $editJoins'
      'WHERE i.source_id = ? AND i.kind = ? AND i.added_at IS NOT NULL '
      'AND $visibleItem '
      'GROUP BY COALESCE(m.tmdb_id, i.group_key) ORDER BY a DESC LIMIT ?',
      [sourceId, kind.name, limit],
    ))
      r['id'] as int,
  ];

  /// Whether the provider dates the entries of [kind] (Xtream does).
  bool hasAddedDates(int sourceId, ContentKind kind) => db.select(
    'SELECT 1 FROM items WHERE source_id = ? AND kind = ? '
    'AND added_at IS NOT NULL LIMIT 1',
    [sourceId, kind.name],
  ).isNotEmpty;

  /// Every entry of the films watched, or of the series with an episode
  /// watched. The journal has the last word on the works it knows, the
  /// playback positions on the others.
  Set<int> seenItemIds(int sourceId, ContentKind kind) {
    final movie = kind == ContentKind.movie;
    return {
      for (final r in db.select(
        '''
        WITH last AS (
          SELECT tmdb_id, watched, ROW_NUMBER() OVER (
            PARTITION BY target ORDER BY at DESC, id DESC) AS n
          FROM watch_events WHERE target LIKE ?3
        ), journal AS (
          SELECT tmdb_id, MAX(watched) AS seen FROM last WHERE n = 1
          GROUP BY tmdb_id
        ), played AS (
          SELECT p.group_key, m.tmdb_id FROM progress p
          LEFT JOIN tmdb_matches m ON m.group_key = p.group_key
          WHERE p.source_id = ?1 AND p.kind = ?4 AND p.duration_ms > 0
            AND p.position_ms >= ?5 * p.duration_ms
            AND (m.tmdb_id IS NULL
              OR m.tmdb_id NOT IN (SELECT tmdb_id FROM journal))
        ), seen AS (
          SELECT m.group_key FROM journal j
          JOIN tmdb_matches m ON m.tmdb_id = j.tmdb_id WHERE j.seen = 1
          UNION SELECT group_key FROM played
          UNION SELECT m.group_key FROM played p
          JOIN tmdb_matches m ON m.tmdb_id = p.tmdb_id
        )
        SELECT i.id FROM seen CROSS JOIN items i
          ON i.source_id = ?1 AND i.kind = ?2 AND i.group_key = seen.group_key
        ''',
        [
          sourceId,
          kind.name,
          movie ? 'movie:%' : 'episode:%',
          movie ? ContentKind.movie.name : ContentKind.episode.name,
          PlaybackProgress.finishedAt,
        ],
      ))
        r['id'] as int,
    };
  }

  /// Favorite works, most recently added first.
  List<int> favoriteWorkIds(int sourceId, ContentKind kind) => [
    for (final r in db.select(
      '''
      SELECT i.id, MIN(i.position) AS p, f.added_at
      FROM favorites f
      JOIN items i ON i.source_id = f.source_id AND i.kind = f.kind
        AND i.group_key = f.key
      WHERE f.source_id = ? AND f.kind = ?
      GROUP BY f.key ORDER BY f.added_at DESC
      ''',
      [sourceId, kind.name],
    ))
      r['id'] as int,
  ];

  /// Items by id, in the order given. A work whose first version has no
  /// poster borrows the poster of another version.
  List<CatalogItem> itemsByIds(List<int> ids) {
    if (ids.isEmpty) return const [];
    final byId = <int, CatalogItem>{
      for (final part in _parts(ids))
        for (final r in db.select(
          '$itemSelect WHERE i.id IN (${_marks(part.length)})',
          part,
        ))
          r['id'] as int: CatalogItem.fromRow(r),
    };
    final missing = byId.values
        .where((i) => i.logo == null || i.logo!.isEmpty)
        .toList();
    if (missing.isNotEmpty) {
      final logos = <String, String>{
        for (final part in _parts(missing))
          for (final r in db.select(
            // `+`: through group_key, not through the whole source.
            'SELECT group_key, MAX(logo) AS logo FROM items '
            'WHERE +source_id = ? AND group_key IN (${_marks(part.length)}) '
            "AND logo IS NOT NULL AND logo <> '' GROUP BY group_key",
            [part.first.sourceId, ...part.map((i) => i.groupKey)],
          ))
            r['group_key'] as String: r['logo'] as String,
      };
      for (final item in missing) {
        final logo = logos[item.groupKey];
        if (logo != null) byId[item.id] = item.withLogo(logo);
      }
    }
    return [for (final id in ids) ?byId[id]];
  }

  /// SQLite takes at most 32 766 values in one query, and a big playlist
  /// has more works than that: asked for by parts.
  static const _part = 900;

  static Iterable<List<T>> _parts<T>(List<T> all) sync* {
    for (var i = 0; i < all.length; i += _part) {
      yield all.sublist(i, i + _part < all.length ? i + _part : all.length);
    }
  }

  static String _marks(int n) => List.filled(n, '?').join(',');

  /// Every version of a work, from every category. Hidden versions are
  /// listed only with [includeHidden].
  List<CatalogItem> versions(
    int sourceId,
    ContentKind kind,
    String groupKey, {
    bool includeHidden = false,
  }) => [
    for (final r in db.select(
      // Two indexed lookups: an OR between them reads the whole source.
      '$itemSelect WHERE i.id IN ('
      'SELECT id FROM items WHERE source_id = ?1 AND kind = ?2 '
      'AND group_key = ?3 '
      'UNION SELECT v.id FROM tmdb_matches o '
      'CROSS JOIN tmdb_matches s ON s.tmdb_id = o.tmdb_id '
      'CROSS JOIN items v ON v.source_id = ?1 AND v.kind = ?2 '
      'AND v.group_key = s.group_key '
      'WHERE o.group_key = ?3) '
      '${includeHidden ? '' : 'AND $visibleItem '}'
      'ORDER BY i.position',
      [sourceId, kind.name, groupKey],
    ))
      CatalogItem.fromRow(r),
  ];

  /// Category names of a kind, by external id.
  Map<String, String> categoryNames(int sourceId, ContentKind kind) => {
    for (final r in db.select(
      'SELECT c.external_id, COALESCE(e.name, c.name) AS name '
      'FROM categories c LEFT JOIN category_edits e '
      'ON e.source_id = c.source_id AND e.kind = c.kind '
      'AND e.external_id = c.external_id '
      'WHERE c.source_id = ? AND c.kind = ?',
      [sourceId, kind.name],
    ))
      r['external_id'] as String: r['name'] as String,
  };

  void saveProgress(PlaybackProgress p) => db.execute(
    '''
    INSERT INTO progress (source_id, kind, external_id, group_key, label,
      parent_id, position_ms, duration_ms, updated_at)
    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
    ON CONFLICT (source_id, kind, external_id) DO UPDATE SET
      group_key = excluded.group_key, label = excluded.label,
      parent_id = excluded.parent_id, position_ms = excluded.position_ms,
      duration_ms = excluded.duration_ms, updated_at = excluded.updated_at
    ''',
    [
      p.sourceId,
      p.kind.name,
      p.externalId,
      p.groupKey,
      p.label,
      p.parentId,
      p.position.inMilliseconds,
      p.duration.inMilliseconds,
      p.updatedAt.millisecondsSinceEpoch,
    ],
  );

  PlaybackProgress? progress(int sourceId, ContentKind kind, String id) {
    final rows = db.select(
      'SELECT * FROM progress WHERE source_id = ? AND kind = ? '
      'AND external_id = ?',
      [sourceId, kind.name, id],
    );
    return rows.isEmpty ? null : _progress(rows.first);
  }

  /// Forgets where a movie or an episode was left.
  void clearProgress(int sourceId, ContentKind kind, String id) => db.execute(
    'DELETE FROM progress WHERE source_id = ? AND kind = ? AND external_id = ?',
    [sourceId, kind.name, id],
  );

  /// Forgets every position, of every source: « En cours » empties, on
  /// the other devices too after the next sync. The journal stays.
  void clearAllProgress() => db.execute('DELETE FROM progress');

  /// Progress of every episode of a series (or every version of a movie,
  /// under whatever name the provider gives it), by external id.
  Map<String, PlaybackProgress> progressOfWork(int sourceId, String groupKey) =>
      {
        for (final r in db.select(
          // TMDB numbers films and series apart: same kind only.
          'SELECT * FROM progress WHERE source_id = ?1 AND group_key IN ('
          'SELECT ?2 UNION SELECT s.group_key FROM tmdb_matches o '
          'JOIN tmdb_matches s ON s.tmdb_id = o.tmdb_id '
          "AND substr(s.group_key, 1, instr(s.group_key, ':')) = "
          "substr(?2, 1, instr(?2, ':')) "
          'WHERE o.group_key = ?2)',
          [sourceId, groupKey],
        ))
          r['external_id'] as String: _progress(r),
      };

  /// Movies and episodes started but not finished, most recent first; one
  /// entry per work. Series given up (« Arrêtée ») are left out.
  List<PlaybackProgress> continueWatching(int sourceId, {int limit = 30}) =>
      lastPlayed(
        sourceId,
        limit: limit * 4,
      ).where((p) => p.resumable).take(limit).toList();

  /// What was played last of each work, most recent first, finished or not.
  /// Series given up are left out. Reads [limit] positions.
  List<PlaybackProgress> lastPlayed(int sourceId, {int limit = 120}) {
    final seen = <String>{};
    final out = <PlaybackProgress>[];
    for (final r in db.select(
      'SELECT * FROM progress WHERE source_id = ? AND NOT ('
      "kind = 'episode' AND group_key IN (SELECT m.group_key "
      'FROM tmdb_matches m JOIN library l ON l.tmdb_id = m.tmdb_id '
      "WHERE l.kind = 'tv' AND l.status = 'stopped')) "
      'ORDER BY updated_at DESC LIMIT ?',
      [sourceId, limit],
    )) {
      final p = _progress(r);
      if (seen.add(p.groupKey)) out.add(p);
    }
    return out;
  }

  static PlaybackProgress _progress(Map<String, Object?> r) => PlaybackProgress(
    sourceId: r['source_id']! as int,
    kind: ContentKind.byName(r['kind']! as String),
    externalId: r['external_id']! as String,
    groupKey: r['group_key']! as String,
    label: r['label'] as String?,
    parentId: r['parent_id'] as String?,
    position: Duration(milliseconds: r['position_ms']! as int),
    duration: Duration(milliseconds: r['duration_ms']! as int),
    updatedAt: DateTime.fromMillisecondsSinceEpoch(r['updated_at']! as int),
  );

  /// [key] is the group key of a movie or series, or the external id of a
  /// channel.
  bool isFavorite(int sourceId, ContentKind kind, String key) => db.select(
    'SELECT 1 FROM favorites WHERE source_id = ? AND kind = ? AND key = ?',
    [sourceId, kind.name, key],
  ).isNotEmpty;

  void setFavorite(int sourceId, ContentKind kind, String key, bool favorite) {
    if (favorite) {
      db.execute(
        'INSERT OR IGNORE INTO favorites (source_id, kind, key, added_at) '
        'VALUES (?, ?, ?, ?)',
        [sourceId, kind.name, key, DateTime.now().millisecondsSinceEpoch],
      );
    } else {
      db.execute(
        'DELETE FROM favorites WHERE source_id = ? AND kind = ? AND key = ?',
        [sourceId, kind.name, key],
      );
    }
  }

  /// Favorite channels, in the order they were added.
  List<CatalogItem> favoriteChannels(int sourceId) => [
    for (final r in db.select(
      '$itemSelect JOIN favorites f ON i.source_id = f.source_id '
      'AND i.kind = f.kind AND i.external_id = f.key '
      "WHERE f.source_id = ? AND f.kind = 'live' AND $visibleItem "
      'ORDER BY f.added_at',
      [sourceId],
    ))
      CatalogItem.fromRow(r),
  ];
}

/// Versions in the order of the detail page: preferred languages first,
/// then MULTI, then English (most often the original, and the one with
/// subtitles), then the others; inside each, best quality first.
List<CatalogItem> orderVersions(
  Iterable<CatalogItem> versions,
  List<String> preferredLanguages,
) {
  int languageRank(CatalogItem v) {
    for (final (i, l) in preferredLanguages.indexed) {
      if (v.audio.contains(l)) return i;
    }
    if (v.audio.contains(multiLanguage)) return preferredLanguages.length;
    if (v.audio.contains('en')) return preferredLanguages.length + 1;
    return preferredLanguages.length + 2;
  }

  int qualityRank(CatalogItem v) => switch (v.quality) {
    final q when q.contains('4K') => 0,
    final q when q.contains('FHD') => 1,
    final q when q.contains('HD') => 2,
    final q when q.contains('SD') => 4,
    _ => 3,
  };

  return versions.toList()..sort((a, b) {
    final l = languageRank(a).compareTo(languageRank(b));
    if (l != 0) return l;
    final q = qualityRank(a).compareTo(qualityRank(b));
    return q != 0 ? q : a.position.compareTo(b.position);
  });
}
