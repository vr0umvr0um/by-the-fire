import '../store/catalog_store.dart';
import '../tmdb/tmdb_client.dart';

/// The user's ratings out of 10, for movies and series (whether in the
/// library or only in the journal). Shared by every device.
extension TrackerRatings on CatalogStore {
  /// 1 to 10; null when not rated.
  int? rating(TmdbKind kind, int tmdbId) {
    final rows = db.select(
      'SELECT rating FROM ratings WHERE kind = ? AND tmdb_id = ?',
      [kind.name, tmdbId],
    );
    return rows.isEmpty ? null : rows.first['rating'] as int;
  }

  /// Every rating of [kind], by TMDB id.
  Map<int, int> ratings(TmdbKind kind) => {
    for (final r in db.select(
      'SELECT tmdb_id, rating FROM ratings WHERE kind = ?',
      [kind.name],
    ))
      r['tmdb_id'] as int: r['rating'] as int,
  };

  /// Rates the work (1 to 10), or with null takes the rating away.
  void setRating(TmdbKind kind, int tmdbId, int? rating, {DateTime? at}) {
    if (rating == null) {
      db.execute('DELETE FROM ratings WHERE kind = ? AND tmdb_id = ?', [
        kind.name,
        tmdbId,
      ]);
      return;
    }
    if (rating < 1 || rating > 10) {
      throw ArgumentError.value(rating, 'rating', 'from 1 to 10');
    }
    db.execute(
      'INSERT OR REPLACE INTO ratings (kind, tmdb_id, rating, rated_at) '
      'VALUES (?, ?, ?, ?)',
      [
        kind.name,
        tmdbId,
        rating,
        (at ?? DateTime.now()).millisecondsSinceEpoch,
      ],
    );
  }
}
