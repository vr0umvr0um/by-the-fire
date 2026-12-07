import '../store/catalog_store.dart';
import '../tmdb/tmdb_client.dart';

/// A work the user loves, in the library or not.
class FavoriteWork {
  const FavoriteWork({
    required this.kind,
    required this.tmdbId,
    required this.title,
    required this.addedAt,
  });

  final TmdbKind kind;
  final int tmdbId;
  final String title;
  final DateTime addedAt;
}

/// The tracker's favorite series and movies. Shared by every device.
extension TrackerFavorites on CatalogStore {
  bool isTrackerFavorite(TmdbKind kind, int tmdbId) => db.select(
    'SELECT 1 FROM tracker_favorites WHERE kind = ? AND tmdb_id = ?',
    [kind.name, tmdbId],
  ).isNotEmpty;

  /// The favorites, of [kind] when given, the newest first.
  List<FavoriteWork> trackerFavorites({TmdbKind? kind}) => [
    for (final r in db.select(
      'SELECT * FROM tracker_favorites '
      '${kind == null ? '' : 'WHERE kind = ? '}ORDER BY added_at DESC',
      [?kind?.name],
    ))
      FavoriteWork(
        kind: TmdbKind.values.byName(r['kind'] as String),
        tmdbId: r['tmdb_id'] as int,
        title: r['title'] as String,
        addedAt: DateTime.fromMillisecondsSinceEpoch(r['added_at'] as int),
      ),
  ];

  /// Adds the work to the favorites, or takes it away.
  void setTrackerFavorite(
    TmdbKind kind,
    int tmdbId, {
    required String title,
    required bool favorite,
    DateTime? at,
  }) {
    if (!favorite) {
      db.execute(
        'DELETE FROM tracker_favorites WHERE kind = ? AND tmdb_id = ?',
        [kind.name, tmdbId],
      );
      return;
    }
    db.execute(
      'INSERT OR REPLACE INTO tracker_favorites (kind, tmdb_id, title, '
      'added_at) VALUES (?, ?, ?, ?)',
      [kind.name, tmdbId, title, (at ?? DateTime.now()).millisecondsSinceEpoch],
    );
  }
}
