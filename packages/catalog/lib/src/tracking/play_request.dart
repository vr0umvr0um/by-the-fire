import '../store/catalog_store.dart';
import '../tmdb/tmdb_client.dart';

/// « Lire sur la TV »: an episode or a movie chosen on the phone, that the
/// TV offers to play once the synchronisation brings it. One at a time.
class PlayRequest {
  const PlayRequest({
    required this.kind,
    required this.tmdbId,
    required this.title,
    required this.at,
    this.season,
    this.episode,
  });

  final TmdbKind kind;
  final int tmdbId;

  /// « Breaking Bad · S01E02 ».
  final String title;
  final DateTime at;
  final int? season;
  final int? episode;
}

extension PlayRequests on CatalogStore {
  PlayRequest? playRequest() {
    final rows = db.select('SELECT * FROM play_request');
    if (rows.isEmpty) return null;
    final r = rows.first;
    final kind = TmdbKind.values.asNameMap()[r['kind']];
    if (kind == null) return null;
    return PlayRequest(
      kind: kind,
      tmdbId: r['tmdb_id'] as int,
      title: r['title'] as String,
      at: DateTime.fromMillisecondsSinceEpoch(r['at'] as int),
      season: r['season'] as int?,
      episode: r['episode'] as int?,
    );
  }

  /// Replaces the request there was; null takes it back (played, refused).
  void setPlayRequest(PlayRequest? r) {
    db.execute('DELETE FROM play_request');
    if (r == null) return;
    db.execute(
      'INSERT INTO play_request (kind, tmdb_id, season, episode, title, at) '
      'VALUES (?, ?, ?, ?, ?, ?)',
      [
        r.kind.name,
        r.tmdbId,
        r.season,
        r.episode,
        r.title,
        r.at.millisecondsSinceEpoch,
      ],
    );
  }
}
