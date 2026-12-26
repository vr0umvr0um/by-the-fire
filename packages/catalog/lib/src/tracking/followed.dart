import '../store/catalog_browse.dart';
import '../store/catalog_store.dart';
import '../store/catalog_works.dart';
import '../tmdb/tmdb_client.dart';
import '../tmdb/tmdb_show.dart';
import 'library.dart';
import 'watch_journal.dart';

/// A work of « Suivie »: what the user wants to watch, and whether the
/// playlist has it.
class FollowedWork {
  const FollowedWork({
    required this.entry,
    this.item,
    this.isNew = false,
    this.next,
    this.newEpisode = false,
    this.watching = false,
  });

  final LibraryEntry entry;

  /// The work in the playlist (its first version); null when the playlist
  /// does not have it yet.
  final CatalogItem? item;

  bool get available => item != null;

  /// Arrived in the playlist lately, after being in the list.
  final bool isNew;

  /// For a series: the next episode to watch, if TMDB told it.
  final ShowEpisode? next;

  /// For a series under way: an episode not seen came out lately.
  final bool newEpisode;

  /// A series « Je regarde » with an episode seen already.
  final bool watching;
}

/// « Suivie »: the list of the tracker app, matched to a source.
extension Followed on CatalogStore {
  /// How long « Nouveau » and « Nouvel épisode » stay.
  static const newFor = Duration(days: 14);

  /// The works of the list for [sourceId]: news first, then those the
  /// playlist has, then the others; most recently added first in each.
  /// A movie watched leaves; a series leaves once all is seen, and comes
  /// back with new episodes. Series given up are left out.
  List<FollowedWork> followedWorks(int sourceId, {DateTime? now}) {
    final at = now ?? DateTime.now();
    final available = _availableWorks(sourceId);
    final entries = library();
    // Only the works of the list: the playlist may have tens of thousands.
    final items = {
      for (final i in itemsByIds([
        for (final e in entries) ?available[(e.kind, e.tmdbId)],
      ]))
        i.id: i,
    };
    final out = <FollowedWork>[];
    for (final entry in entries) {
      if (entry.status == LibraryStatus.stopped) continue;
      ShowEpisode? next;
      var newEpisode = false;
      var watching = false;
      if (entry.kind == TmdbKind.movie) {
        if (watchState(WatchTarget.movie(entry.tmdbId)) ?? false) continue;
      } else if (cachedShow(entry.tmdbId)?.show case final show?) {
        final progress = showProgress(show, rewatch: true, at: at);
        if (progress.finished) continue;
        next = progress.next;
        watching =
            entry.status == LibraryStatus.following && progress.watched > 0;
        newEpisode =
            progress.watched > 0 &&
            next != null &&
            next.airedBy(at) &&
            at.difference(next.airDate!) < newFor;
      }
      final id = available[(entry.kind, entry.tmdbId)];
      final item = id == null ? null : items[id];
      final isNew = _noteAvailability(sourceId, entry, item != null, at);
      out.add(
        FollowedWork(
          entry: entry,
          item: item,
          isNew: isNew,
          next: next,
          newEpisode: item != null && newEpisode,
          watching: watching,
        ),
      );
    }
    int rank(FollowedWork w) => w.isNew || w.newEpisode
        ? 0
        : w.available
        ? 1
        : 2;
    // library() is already newest first; the sort keeps that order.
    final ranked = out.indexed.toList()
      ..sort((a, b) {
        final r = rank(a.$2).compareTo(rank(b.$2));
        return r != 0 ? r : a.$1.compareTo(b.$1);
      });
    return [for (final (_, w) in ranked) w];
  }

  /// The first version in the source of each work of the list, by kind and
  /// TMDB id. Read from the list: the source may have tens of thousands.
  Map<(TmdbKind, int), int> _availableWorks(int sourceId) => {
    for (final r in db.select(
      'SELECT l.tmdb_id AS t, l.kind AS k, '
      'i.id AS id, MIN(COALESCE(ie.position, i.position)) AS p '
      'FROM library l '
      'CROSS JOIN tmdb_matches m ON m.tmdb_id = l.tmdb_id '
      'CROSS JOIN items i ON i.group_key = m.group_key '
      '$editJoins '
      "WHERE i.source_id = ? AND i.kind IN ('movie', 'series') "
      "AND l.kind = CASE WHEN i.kind = 'movie' THEN 'movie' ELSE 'tv' END "
      'AND $visibleItem '
      'GROUP BY l.kind, l.tmdb_id',
      [sourceId],
    ))
      (TmdbKind.values.byName(r['k'] as String), r['t'] as int): r['id'] as int,
  };

  /// Keeps what was seen; returns whether the work arrived lately.
  bool _noteAvailability(
    int sourceId,
    LibraryEntry entry,
    bool available,
    DateTime at,
  ) {
    final key = [sourceId, entry.kind.name, entry.tmdbId];
    final rows = db.select(
      'SELECT available, since, arrived FROM followed_state '
      'WHERE source_id = ? AND kind = ? AND tmdb_id = ?',
      key,
    );
    final now = at.millisecondsSinceEpoch;
    if (rows.isEmpty) {
      // First look: already there is not news.
      db.execute(
        'INSERT INTO followed_state (source_id, kind, tmdb_id, available, '
        'since, arrived) VALUES (?, ?, ?, ?, ?, 0)',
        [...key, available ? 1 : 0, now],
      );
      return false;
    }
    final r = rows.first;
    final was = r['available'] == 1;
    if (was != available) {
      db.execute(
        'UPDATE followed_state SET available = ?, since = ?, arrived = ? '
        'WHERE source_id = ? AND kind = ? AND tmdb_id = ?',
        [available ? 1 : 0, now, available ? 1 : 0, ...key],
      );
      return available;
    }
    return available &&
        r['arrived'] == 1 &&
        now - (r['since'] as int) < newFor.inMilliseconds;
  }
}
