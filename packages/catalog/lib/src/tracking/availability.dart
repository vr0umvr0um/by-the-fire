import 'dart:convert';

import '../store/catalog_browse.dart';
import '../store/catalog_store.dart';
import '../store/catalog_works.dart';
import '../tmdb/tmdb_client.dart';
import 'library.dart';

/// A work of the library in a playlist: which one, in which languages.
class PlaylistVersion {
  const PlaylistVersion(this.source, this.languages);

  /// The source's name.
  final String source;

  /// Audio languages of its versions (codes), sorted.
  final List<String> languages;
}

/// « Disponible dans ta playlist » (step 8.5): the IPTV tells which works
/// of the library its playlists have, and in which languages; the index
/// travels with the synchronisation, so the tracker shows it.
///
/// Each device computes the index of its own sources at every
/// synchronisation; that of the sources it does not have is kept as
/// received (table `availability`).
extension PlaylistAvailability on CatalogStore {
  /// The works of the library [sourceId] has, with their audio languages.
  Map<(TmdbKind, int), List<String>> libraryAvailability(int sourceId) {
    final wanted = {for (final e in library()) (e.kind, e.tmdbId)};
    if (wanted.isEmpty) return const {};
    final out = <(TmdbKind, int), List<String>>{};
    for (final r in db.select(
      'SELECT m.tmdb_id AS t, '
      "CASE WHEN i.kind = 'movie' THEN 'movie' ELSE 'tv' END AS k, "
      "GROUP_CONCAT(DISTINCT i.audio) AS a "
      'FROM items i JOIN tmdb_matches m ON m.group_key = i.group_key '
      '$editJoins '
      "WHERE i.source_id = ? AND i.kind IN ('movie', 'series', 'episode') "
      'AND m.tmdb_id IS NOT NULL AND $visibleItem '
      'GROUP BY m.tmdb_id, k',
      [sourceId],
    )) {
      final key = (TmdbKind.values.byName(r['k'] as String), r['t'] as int);
      if (!wanted.contains(key)) continue;
      out[key] = {
        for (final l in ((r['a'] as String?) ?? '').split(','))
          if (l.isNotEmpty) l,
      }.toList()..sort();
    }
    return out;
  }

  /// Where the library's works can be watched: by work, the playlists
  /// that have them (from the index, and this device's own sources).
  Map<(TmdbKind, int), List<PlaylistVersion>> availability() {
    final out = <(TmdbKind, int), List<PlaylistVersion>>{};
    final local = <String>{};
    for (final s in db.select('SELECT id, uid, name FROM sources')) {
      local.add(s['uid'] as String);
      for (final MapEntry(:key, :value) in libraryAvailability(
        s['id'] as int,
      ).entries) {
        out
            .putIfAbsent(key, () => [])
            .add(PlaylistVersion(s['name'] as String, value));
      }
    }
    for (final r in db.select('SELECT * FROM availability')) {
      if (local.contains(r['source_uid'])) continue;
      out
          .putIfAbsent((
            TmdbKind.values.byName(r['kind'] as String),
            r['tmdb_id'] as int,
          ), () => [])
          .add(
            PlaylistVersion(
              r['name'] as String,
              (jsonDecode(r['languages'] as String) as List).cast<String>(),
            ),
          );
    }
    return out;
  }

  /// The work [tmdbId] in [sourceId] (the version its page shows first, an
  /// episode for a series); null when absent.
  CatalogItem? itemForTmdb(int sourceId, TmdbKind kind, int tmdbId) {
    final versions = db.select(
      // From the TMDB id: the source may have tens of thousands of items.
      '$itemSelect WHERE i.id IN (SELECT i.id '
      'FROM tmdb_matches m CROSS JOIN items i ON i.group_key = m.group_key '
      '$editJoins '
      'WHERE i.source_id = ? AND m.tmdb_id = ? AND $visibleItem AND '
      "i.kind ${kind == TmdbKind.movie ? "= 'movie'" : "IN ('series', 'episode')"})",
      [sourceId, tmdbId],
    );
    final first = orderVersions(
      versions.map(CatalogItem.fromRow),
      preferredLanguages,
    ).firstOrNull;
    // Again by its id: it may borrow the poster of another version.
    return first == null ? null : itemsByIds([first.id]).firstOrNull;
  }
}
