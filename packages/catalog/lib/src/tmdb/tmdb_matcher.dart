import 'dart:async';
import 'dart:collection';

import '../parsing/language_table.dart';
import '../parsing/normalize.dart';
import '../store/catalog_store.dart';
import '../tracking/watch_journal.dart';
import 'tmdb_client.dart';

/// A work waiting for its TMDB match.
class TmdbQuery {
  const TmdbQuery({
    required this.groupKey,
    required this.kind,
    required this.title,
    this.year,
    this.language,
    this.id,
  });

  final String groupKey;
  final TmdbKind kind;
  final String title;
  final int? year;

  /// Audio language of one version (ISO 639-1), to search a translated
  /// title in its own language.
  final String? language;

  /// TMDB id found before, for a work to describe again.
  final int? id;

  /// [id], or the one given by the provider (`movie:tmdb:603`).
  int? get knownId {
    if (id != null) return id;
    final m = RegExp(r':tmdb:(\d+)$').firstMatch(groupKey);
    return m == null ? null : int.parse(m[1]!);
  }
}

class TmdbMatchProgress {
  const TmdbMatchProgress(
    this.done,
    this.total,
    this.matched, {
    this.refreshing = 0,
  });
  final int done;
  final int total;
  final int matched;

  /// The first [refreshing] of [total] are works already matched whose
  /// language and English title are completed (nothing new is found).
  final int refreshing;
}

/// Finds the TMDB entry of every movie and series of the catalog, in the
/// background, and keeps the result by group key: done once, then only for
/// new titles. Titles without a match are tried again after [retryAfter].
class TmdbMatcher {
  TmdbMatcher({
    required this.store,
    required this.client,
    this.onProgress,
    this.concurrency = 4,
    this.requestsPerSecond = 20,
    this.retryAfter = const Duration(days: 30),
    this.batchSize = 100,
  });

  final CatalogStore store;
  final TmdbClient client;
  final void Function(TmdbMatchProgress progress)? onProgress;
  final int concurrency;
  final int requestsPerSecond;
  final Duration retryAfter;
  final int batchSize;

  bool _cancelled = false;
  void cancel() => _cancelled = true;

  /// Works with no match yet (or an old miss), in provider order.
  List<TmdbQuery> pending({int? limit}) {
    final retryBefore = DateTime.now()
        .subtract(retryAfter)
        .millisecondsSinceEpoch;
    return [
      for (final r in store.db.select(
        '''
        SELECT i.group_key, i.kind, MIN(i.title) AS title, MAX(i.year) AS year,
          MIN(i.audio) AS audio, MIN(i.position) AS p, MAX(m.tmdb_id) AS id
        FROM items i LEFT JOIN tmdb_matches m ON m.group_key = i.group_key
        WHERE i.kind IN ('movie', 'series', 'episode')
          AND (m.group_key IS NULL
            OR (m.tmdb_id IS NULL AND m.manual = 0 AND m.checked_at < ?)
            -- To describe again: found before the genres were kept, or
            -- see [_describeAgain].
            OR (m.tmdb_id IS NOT NULL AND m.manual = 0
              AND m.genre_ids IS NULL))
        GROUP BY i.group_key ORDER BY p
        ${limit == null ? '' : 'LIMIT $limit'}
        ''',
        [retryBefore],
      ))
        TmdbQuery(
          groupKey: r['group_key'] as String,
          kind: r['kind'] == 'movie' ? TmdbKind.movie : TmdbKind.tv,
          title: r['title'] as String,
          year: r['year'] as int?,
          language: _languageOf(r['audio'] as String),
          id: r['id'] as int?,
        ),
    ];
  }

  static String? _languageOf(String audio) {
    for (final l in audio.split(',')) {
      if (l.length == 2 && l != multiLanguage) return l;
    }
    return null;
  }

  /// Works matched before the original language was kept: their language
  /// and English title are asked for once (id, kind).
  List<(int, TmdbKind)> pendingLanguages() => [
    for (final r in store.db.select('''
      SELECT m.tmdb_id, MAX(i.kind = 'movie') AS movie
      FROM tmdb_matches m JOIN items i ON i.group_key = m.group_key
      WHERE m.tmdb_id IS NOT NULL AND m.original_language IS NULL
      GROUP BY m.tmdb_id, i.kind = 'movie'
    '''))
      (r['tmdb_id'] as int, r['movie'] == 1 ? TmdbKind.movie : TmdbKind.tv),
  ];

  /// Works found by their title in another language were kept with that
  /// title and summary: described again, once, in the client's language.
  void _describeAgain() {
    const key = 'tmdb.ownLanguage';
    if (store.setting(key) != null) return;
    store.db.execute(
      'UPDATE tmdb_matches SET genre_ids = NULL WHERE manual = 0 '
      'AND tmdb_id IS NOT NULL AND title IS NOT original_title '
      'AND NOT EXISTS (SELECT 1 FROM items i '
      'WHERE i.group_key = tmdb_matches.group_key AND instr(i.audio, ?))',
      [client.language.split('-').first],
    );
    store.setSetting(key, 'true');
  }

  /// Matches every pending work. Returns how many were found.
  Future<int> run({int? limit}) async {
    _describeAgain();
    final queue = Queue.of(pending(limit: limit));
    final languages = Queue.of(limit == null ? pendingLanguages() : const []);
    final total = queue.length + languages.length;
    final refreshing = languages.length;
    var done = 0, matched = 0;
    final batch = <(TmdbQuery, TmdbCandidate?)>[];
    final interval = Duration(microseconds: 1000000 ~/ requestsPerSecond);
    var nextSlot = DateTime.now();

    Future<void> throttle() async {
      final now = DateTime.now();
      final slot = nextSlot.isAfter(now) ? nextSlot : now;
      nextSlot = slot.add(interval);
      final wait = slot.difference(now);
      if (wait > Duration.zero) await Future<void>.delayed(wait);
    }

    void flush() {
      if (batch.isEmpty) return;
      _save(batch);
      batch.clear();
      onProgress?.call(
        TmdbMatchProgress(done, total, matched, refreshing: refreshing),
      );
    }

    Future<void> worker() async {
      while (queue.isNotEmpty && !_cancelled) {
        final q = queue.removeFirst();
        TmdbCandidate? found;
        try {
          found = await match(q, throttle);
        } on TmdbException catch (e) {
          if (e.isAuthError) {
            _cancelled = true;
            rethrow;
          }
          continue; // Network trouble: tried again on the next run.
        }
        done++;
        if (found != null) matched++;
        batch.add((q, found));
        if (batch.length >= batchSize) flush();
      }
    }

    final englishBatch = <(int, TmdbKind, TmdbCandidate?)>[];
    void flushLanguages() {
      if (englishBatch.isEmpty) return;
      _saveLanguages(englishBatch);
      englishBatch.clear();
      onProgress?.call(
        TmdbMatchProgress(done, total, matched, refreshing: refreshing),
      );
    }

    Future<void> languageWorker() async {
      while (languages.isNotEmpty && !_cancelled) {
        final (id, kind) = languages.removeFirst();
        TmdbCandidate? english;
        try {
          await throttle();
          english = await client.details(kind, id, language: 'en');
        } on TmdbException catch (e) {
          if (e.isAuthError) {
            _cancelled = true;
            rethrow;
          }
          continue;
        }
        done++;
        englishBatch.add((id, kind, english));
        if (englishBatch.length >= batchSize) flushLanguages();
      }
    }

    // English titles of works already matched first: one request each,
    // and they show at once; then the new matches.
    try {
      await Future.wait([
        for (var i = 0; i < concurrency; i++) languageWorker(),
      ]);
    } finally {
      flushLanguages();
    }
    try {
      await Future.wait([for (var i = 0; i < concurrency; i++) worker()]);
    } finally {
      flush();
    }
    return matched;
  }

  void _saveLanguages(List<(int, TmdbKind, TmdbCandidate?)> results) {
    final db = store.db;
    db.execute('BEGIN');
    try {
      // EXISTS, not IN (SELECT …): the kind is checked on the rows of this
      // id only, through the group key index, instead of listing every item
      // (2 s per row on a big catalog, the database locked meanwhile).
      final update = db.prepare('''
        UPDATE tmdb_matches SET original_language = ?, english_title = ?
        WHERE tmdb_id = ? AND EXISTS (SELECT 1 FROM items i
          WHERE i.group_key = tmdb_matches.group_key AND (i.kind = 'movie') = ?)
      ''');
      for (final (id, kind, c) in results) {
        update.execute([
          // Unknown to TMDB now: '' so that it is not asked again.
          c?.originalLanguage ?? '',
          c?.title,
          id,
          kind == TmdbKind.movie ? 1 : 0,
        ]);
      }
      update.close();
      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    }
  }

  /// Best TMDB entry for [q], or null.
  Future<TmdbCandidate?> match(
    TmdbQuery q, [
    Future<void> Function()? throttle,
  ]) async {
    final found = await _find(q, throttle);
    if (found == null || found.originalIsReadable) return found;
    await throttle?.call();
    return client.withEnglish(q.kind, found);
  }

  Future<TmdbCandidate?> _find(
    TmdbQuery q,
    Future<void> Function()? throttle,
  ) async {
    final id = q.knownId;
    if (id != null) {
      await throttle?.call();
      return client.details(q.kind, id);
    }
    final attempts = [
      (client.language, q.year),
      if (q.language != null && !client.language.startsWith(q.language!))
        (q.language, q.year),
      if (q.year != null) (client.language, null),
    ];
    for (final (language, year) in attempts) {
      await throttle?.call();
      final results = await client.search(
        q.kind,
        q.title,
        year: year,
        language: language,
      );
      final best = pick(results, q.title, q.year);
      if (best == null) continue;
      if (language == client.language) return best;
      await throttle?.call();
      return await client.details(q.kind, best.id) ?? best;
    }
    return null;
  }

  /// The result whose title (translated or original) is the one searched,
  /// with a compatible year; the most popular if several. A strict rule:
  /// no poster is better than a wrong one.
  static TmdbCandidate? pick(
    List<TmdbCandidate> results,
    String title,
    int? year,
  ) {
    final wanted = normalizeTitle(title);
    bool sameTitle(TmdbCandidate c) =>
        normalizeTitle(c.title) == wanted ||
        normalizeTitle(c.originalTitle) == wanted;
    bool yearOk(TmdbCandidate c) =>
        year == null || c.year == null || (c.year! - year).abs() <= 1;
    final strict = results.where((c) => sameTitle(c) && yearOk(c)).toList()
      ..sort((a, b) => b.popularity.compareTo(a.popularity));
    if (strict.isNotEmpty) return strict.first;
    // A title written differently (subtitle, punctuation) but the only
    // result of that exact year among very few.
    if (year != null && results.length <= 3) {
      final sameYear = results.where((c) => c.year == year).toList();
      if (sameYear.length == 1 &&
          _shareWord(normalizeTitle(sameYear.single.title), wanted)) {
        return sameYear.single;
      }
    }
    return null;
  }

  static bool _shareWord(String a, String b) {
    final words = {...a.split(' ').where((w) => w.length >= 4)};
    return b.split(' ').any(words.contains);
  }

  void _save(List<(TmdbQuery, TmdbCandidate?)> results) {
    final db = store.db;
    final now = DateTime.now().millisecondsSinceEpoch;
    db.execute('BEGIN');
    try {
      final insert = db.prepare('''
        INSERT INTO tmdb_matches (group_key, tmdb_id, title,
          original_title, year, poster, backdrop, overview, rating, checked_at,
          original_language, english_title, genre_ids)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT (group_key) DO UPDATE SET tmdb_id = excluded.tmdb_id,
          title = excluded.title, original_title = excluded.original_title,
          year = excluded.year, poster = excluded.poster,
          backdrop = excluded.backdrop, overview = excluded.overview,
          rating = excluded.rating, checked_at = excluded.checked_at,
          original_language = excluded.original_language,
          english_title = excluded.english_title,
          genre_ids = excluded.genre_ids
        -- A correction made by hand is never overwritten.
        WHERE manual = 0
      ''');
      for (final (q, c) in results) {
        if (c == null) {
          // A work found before, looked up again for its genres: kept as
          // it was, with no genre.
          db.execute(
            "UPDATE tmdb_matches SET genre_ids = ',' WHERE group_key = ? "
            'AND tmdb_id IS NOT NULL',
            [q.groupKey],
          );
          if (db.updatedRows > 0) continue;
        }
        insert.execute([
          q.groupKey,
          c?.id,
          c?.title,
          c?.originalTitle,
          c?.year,
          c?.poster,
          c?.backdrop,
          c?.overview,
          c?.rating,
          now,
          c?.originalLanguage,
          c?.englishTitle,
          c == null ? null : genreIdsColumn(c.genreIds),
        ]);
      }
      insert.close();
      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    }
  }
}
