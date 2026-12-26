import 'dart:convert';

import '../store/catalog_store.dart';
import '../tmdb/tmdb_client.dart';
import '../tmdb/tmdb_show.dart';
import 'watch_journal.dart';

/// Where a work stands in the library.
enum LibraryStatus {
  /// « À voir »: a series or a movie to start one day.
  watchlist,

  /// A series being watched: its next episode is in « À suivre ».
  following,

  /// A series given up: kept, but out of « À suivre ».
  stopped,
}

/// A work of the tracker's library, chosen from TMDB (whatever the
/// playlists hold). Shared by every device.
class LibraryEntry {
  const LibraryEntry({
    required this.kind,
    required this.tmdbId,
    required this.status,
    required this.title,
    required this.addedAt,
    this.originalTitle,
    this.year,
    this.poster,
  });

  final TmdbKind kind;
  final int tmdbId;
  final LibraryStatus status;
  final String title;
  final String? originalTitle;
  final int? year;

  /// TMDB poster path (`/abc.jpg`).
  final String? poster;
  final DateTime addedAt;

  String? get posterUrl =>
      poster == null ? null : 'https://image.tmdb.org/t/p/w342$poster';

  LibraryEntry copyWith({LibraryStatus? status}) => LibraryEntry(
    kind: kind,
    tmdbId: tmdbId,
    status: status ?? this.status,
    title: title,
    originalTitle: originalTitle,
    year: year,
    poster: poster,
    addedAt: addedAt,
  );
}

/// A movie the journal says was watched.
class SeenMovie {
  const SeenMovie({
    required this.tmdbId,
    required this.title,
    required this.at,
    required this.times,
  });

  final int tmdbId;
  final String? title;

  /// Last time it was watched.
  final DateTime at;
  final int times;
}

/// Where the user is in a series.
class ShowProgress {
  const ShowProgress({
    required this.watched,
    required this.aired,
    required this.total,
    required this.next,
    required this.ended,
    this.toWatch = 0,
    this.minutesToWatch = 0,
  });

  /// Episodes watched (specials left out).
  final int watched;

  /// Episodes already shown somewhere.
  final int aired;

  /// Episodes known, announced ones included.
  final int total;

  /// The episode after the last one watched, aired or not; null when none
  /// is known yet.
  final ShowEpisode? next;

  /// The series will have no more episodes.
  final bool ended;

  /// Episodes already shown from [next] on, not watched yet.
  final int toWatch;

  /// Their length, as far as TMDB knows it.
  final int minutesToWatch;

  /// The next episode can be watched now.
  bool nextAvailable(DateTime now) => next?.airedBy(now) ?? false;

  /// Everything was watched and no more is coming.
  bool get finished => ended && next == null && watched > 0;
}

/// An episode of a followed series on a given day: the calendar.
class CalendarEpisode {
  const CalendarEpisode(
    this.entry,
    this.show,
    this.episode, {
    this.watched = false,
  });

  final LibraryEntry entry;
  final TmdbShow show;
  final ShowEpisode episode;
  final bool watched;

  DateTime get day => episode.airDate!;
}

final _decodedShows =
    Expando<Map<int, ({TmdbShow show, DateTime fetchedAt})>>();

/// The tracker's library: « À voir » and series followed; and
/// the TMDB descriptions of series kept for offline use.
extension TrackerLibrary on CatalogStore {
  List<LibraryEntry> library({TmdbKind? kind, LibraryStatus? status}) => [
    for (final r in db.select(
      'SELECT * FROM library WHERE (?1 IS NULL OR kind = ?1) '
      'AND (?2 IS NULL OR status = ?2) ORDER BY added_at DESC',
      [kind?.name, status?.name],
    ))
      _entry(r),
  ];

  LibraryEntry? libraryEntry(TmdbKind kind, int tmdbId) {
    final rows = db.select(
      'SELECT * FROM library WHERE kind = ? AND tmdb_id = ?',
      [kind.name, tmdbId],
    );
    return rows.isEmpty ? null : _entry(rows.first);
  }

  /// Nothing to discover: in the library, or a movie already seen.
  bool keptOrSeen(TmdbKind kind, int tmdbId) =>
      libraryEntry(kind, tmdbId) != null ||
      kind == TmdbKind.movie &&
          (watchState(WatchTarget.movie(tmdbId)) ?? false);

  /// Adds [entry], or replaces the one of the same work.
  void putInLibrary(LibraryEntry entry) => db.execute(
    'INSERT OR REPLACE INTO library (kind, tmdb_id, status, title, '
    'original_title, year, poster, added_at) '
    'VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
    [
      entry.kind.name,
      entry.tmdbId,
      entry.status.name,
      entry.title,
      entry.originalTitle,
      entry.year,
      entry.poster,
      entry.addedAt.millisecondsSinceEpoch,
    ],
  );

  /// A series started on a device: « Je regarde » in the tracker. One
  /// already followed or given up stays as it is. True when it changed.
  bool followSeries(
    int tmdbId, {
    required String title,
    String? originalTitle,
    int? year,
    String? poster,
  }) {
    final old = libraryEntry(TmdbKind.tv, tmdbId);
    if (old != null && old.status != LibraryStatus.watchlist) return false;
    putInLibrary(
      old?.copyWith(status: LibraryStatus.following) ??
          LibraryEntry(
            kind: TmdbKind.tv,
            tmdbId: tmdbId,
            status: LibraryStatus.following,
            title: title,
            originalTitle: originalTitle,
            year: year,
            poster: poster,
            addedAt: DateTime.now(),
          ),
    );
    return true;
  }

  void removeFromLibrary(TmdbKind kind, int tmdbId) => db.execute(
    'DELETE FROM library WHERE kind = ? AND tmdb_id = ?',
    [kind.name, tmdbId],
  );

  /// Forgets every watch of a movie, or of the episodes of a series, here
  /// and, through the synchronisation, everywhere.
  void deleteWatchesOf(TmdbKind kind, int tmdbId) {
    db.execute('DELETE FROM watch_events WHERE tmdb_id = ? AND target LIKE ?', [
      tmdbId,
      kind == TmdbKind.tv ? 'episode:%' : 'movie:%',
    ]);
    if (kind == TmdbKind.tv) setSetting('tracker.rewatch.$tmdbId', null);
  }

  /// Movies watched, most recent first.
  List<SeenMovie> seenMovies() {
    final last = <int, ({bool watched, DateTime at, String? title})>{};
    final times = <int, int>{};
    for (final r in db.select(
      "SELECT tmdb_id, watched, at, title FROM watch_events "
      "WHERE target LIKE 'movie:%' ORDER BY at, id",
    )) {
      final id = r['tmdb_id'] as int;
      final watched = r['watched'] == 1;
      if (watched) times[id] = (times[id] ?? 0) + 1;
      last[id] = (
        watched: watched,
        at: DateTime.fromMillisecondsSinceEpoch(r['at'] as int),
        title: (r['title'] as String?) ?? last[id]?.title,
      );
    }
    return [
      for (final MapEntry(:key, :value) in last.entries)
        if (value.watched)
          SeenMovie(
            tmdbId: key,
            title: value.title,
            at: value.at,
            times: times[key] ?? 1,
          ),
    ]..sort((a, b) => b.at.compareTo(a.at));
  }

  static const specialsKey = 'tracker.specials';

  /// Specials (season 0) count in the progression: next episode, episodes
  /// left, statistics. A setting of this device.
  bool get withSpecials => setting(specialsKey) == 'true';

  set withSpecials(bool on) {
    setSetting(specialsKey, on ? 'true' : null);
    // Decoded again, with or without them.
    _decodedShows[this]?.clear();
  }

  /// The series' description kept from TMDB, and when it was read. Decoded
  /// once: the home screen asks for every series of the list.
  ({TmdbShow show, DateTime fetchedAt})? cachedShow(int tmdbId) {
    final decoded = _decodedShows[this] ??= {};
    if (decoded[tmdbId] case final kept?) return kept;
    final rows = db.select(
      'SELECT json, fetched_at FROM tmdb_shows WHERE tmdb_id = ?',
      [tmdbId],
    );
    if (rows.isEmpty) return null;
    return decoded[tmdbId] = (
      show: TmdbShow.fromJson(
        (jsonDecode(rows.first['json'] as String) as Map).cast(),
        withSpecials: withSpecials,
      ),
      fetchedAt: DateTime.fromMillisecondsSinceEpoch(
        rows.first['fetched_at'] as int,
      ),
    );
  }

  void cacheShow(TmdbShow show, {required String language, DateTime? at}) {
    db.execute(
      'INSERT OR REPLACE INTO tmdb_shows (tmdb_id, language, json, '
      'fetched_at) VALUES (?, ?, ?, ?)',
      [
        show.id,
        language,
        jsonEncode(show.toJson()),
        (at ?? DateTime.now()).millisecondsSinceEpoch,
      ],
    );
    _decodedShows[this]?.remove(show.id);
  }

  /// The release days kept, and when they were read, by movie.
  Map<int, ({DateTime? released, DateTime fetchedAt})> filmReleases() => {
    for (final r in db.select('SELECT * FROM film_releases'))
      r['tmdb_id'] as int: (
        released: DateTime.tryParse(r['released'] as String? ?? ''),
        fetchedAt: DateTime.fromMillisecondsSinceEpoch(r['fetched_at'] as int),
      ),
  };

  void keepFilmRelease(int tmdbId, DateTime? released) =>
      db.execute('INSERT OR REPLACE INTO film_releases VALUES (?, ?, ?)', [
        tmdbId,
        released?.toIso8601String(),
        DateTime.now().millisecondsSinceEpoch,
      ]);

  /// Episodes of [showId] the journal says were watched.
  Set<WatchTarget> watchedEpisodes(int showId) => {
    for (final MapEntry(:key, :value) in watchStates(showId).entries)
      if (value && key.isEpisode) key,
  };

  /// With [rewatch], a series seen and watched again goes on from there.
  ShowProgress showProgress(
    TmdbShow show, {
    bool rewatch = false,
    DateTime? at,
  }) {
    final watched = watchedEpisodes(show.id);
    final now = at ?? DateTime.now();
    final episodes = show.episodes;
    bool seen(ShowEpisode e) =>
        watched.contains(WatchTarget.episode(show.id, e.season, e.number));
    // The next one is after the furthest watched: an episode skipped
    // before it is not brought back.
    final last = episodes.lastIndexWhere(seen);
    ShowEpisode? next;
    var toWatch = 0;
    var minutes = 0;
    for (var i = last + 1; i < episodes.length; i++) {
      final e = episodes[i];
      if (seen(e)) continue;
      next ??= e;
      if (e.airedBy(now)) {
        toWatch++;
        minutes += e.runtime ?? 0;
      }
    }
    if (rewatch && toWatch == 0) {
      if (_nextAgain(show, now) case final again?) {
        next = again;
        for (final e in episodes.skip(episodes.indexOf(again))) {
          if (!e.airedBy(now)) break;
          toWatch++;
          minutes += e.runtime ?? 0;
        }
      }
    }
    return ShowProgress(
      watched: episodes.where(seen).length,
      aired: episodes.where((e) => e.airedBy(now)).length,
      total: episodes.length,
      next: next,
      ended: show.ended,
      toWatch: toWatch,
      minutesToWatch: minutes,
    );
  }

  /// Marks [episodes] of [show] watched (or not) in the journal, in one go:
  /// now, [at], or with [onRelease] each on its air day (at noon, so the
  /// day is the same in every time zone).
  void markEpisodes(
    TmdbShow show,
    Iterable<ShowEpisode> episodes, {
    required String device,
    bool watched = true,
    DateTime? at,
    bool onRelease = false,
  }) {
    final now = DateTime.now();
    DateTime when(ShowEpisode e) => switch ((onRelease, e.airDate, at)) {
      (true, final d?, _) => DateTime(d.year, d.month, d.day, 12),
      (_, _, final a?) => a,
      _ => now,
    };
    mergeWatchEvents([
      for (final e in episodes)
        if (WatchTarget.episode(show.id, e.season, e.number) case final t)
          newWatchEvent(
            t,
            device: device,
            watched: watched,
            title: '${show.title} · ${e.code}',
            at: watchedAt(t, when(e), watched: watched),
          ),
    ]);
  }

  /// Times each episode of [showId] was watched (rewatches included).
  Map<WatchTarget, int> episodeWatchCounts(int showId) => {
    for (final r in db.select(
      'SELECT target, COUNT(*) AS n FROM watch_events '
      'WHERE watched = 1 AND target LIKE ? GROUP BY target',
      ['episode:$showId:%'],
    ))
      ?WatchTarget.parse(r['target'] as String): r['n'] as int,
  };

  /// A series watched again: the time it is (2 for the second), kept on
  /// this device; null when it is not being watched again.
  int? rewatchRound(int showId) =>
      int.tryParse(setting('tracker.rewatch.$showId') ?? '');

  /// Null to stop: only an episode seen again after [at] (now) then makes
  /// it a rewatch.
  void setRewatchRound(int showId, int? round, {DateTime? at}) => setSetting(
    'tracker.rewatch.$showId',
    round?.toString() ??
        '$_stopped${(at ?? DateTime.now()).millisecondsSinceEpoch}',
  );

  static const _stopped = 'stopped:';

  /// When the last rewatch of [showId] was stopped (epoch ms); 0 if never.
  int _rewatchStopped(int showId) {
    final saved = setting('tracker.rewatch.$showId') ?? '';
    return saved.startsWith(_stopped)
        ? int.tryParse(saved.substring(_stopped.length)) ?? 0
        : 0;
  }

  /// Starts watching [show] again: the next time is one more than the
  /// fewest times an episode was seen.
  int startRewatch(TmdbShow show, {DateTime? now}) {
    final counts = episodeWatchCounts(show.id);
    final aired = show.episodes.where((e) => e.airedBy(now ?? DateTime.now()));
    var fewest = 0;
    for (final (i, e) in aired.indexed) {
      final n = counts[WatchTarget.episode(show.id, e.season, e.number)] ?? 0;
      if (i == 0 || n < fewest) fewest = n;
    }
    final round = fewest + 1 < 2 ? 2 : fewest + 1;
    setRewatchRound(show.id, round);
    return round;
  }

  /// The next episode of a rewatch: the first aired one seen fewer than
  /// [round] times; null when the round is over.
  ShowEpisode? rewatchNext(TmdbShow show, int round, DateTime now) {
    final counts = episodeWatchCounts(show.id);
    for (final e in show.episodes) {
      if (!e.airedBy(now)) break;
      final n = counts[WatchTarget.episode(show.id, e.season, e.number)] ?? 0;
      if (n < round) return e;
    }
    return null;
  }

  /// How long after its last episode a series is still being watched again.
  static const rewatchFor = Duration(days: 30);

  /// The next episode of a series watched again: of the round started by
  /// hand, else the one after the last watched when it was not the first
  /// time.
  ShowEpisode? _nextAgain(TmdbShow show, DateTime now) {
    if (rewatchRound(show.id) case final round?) {
      return rewatchNext(show, round, now);
    }
    final seen = {
      for (final r in db.select(
        'SELECT target, MAX(at) AS at, COUNT(*) AS n FROM watch_events '
        'WHERE watched = 1 AND target LIKE ? GROUP BY target',
        ['episode:${show.id}:%'],
      ))
        r['target'] as String: (at: r['at'] as int, times: r['n'] as int),
    };
    final episodes = show.episodes;
    var last = -1;
    var at = 0;
    var times = 0;
    for (final (i, e) in episodes.indexed) {
      final s = seen[WatchTarget.episode(show.id, e.season, e.number).key];
      if (s != null && s.at >= at) (last, at, times) = (i, s.at, s.times);
    }
    if (times < 2 ||
        at <= _rewatchStopped(show.id) ||
        last + 1 >= episodes.length ||
        now.difference(DateTime.fromMillisecondsSinceEpoch(at)) > rewatchFor) {
      return null;
    }
    final next = episodes[last + 1];
    return next.airedBy(now) ? next : null;
  }

  /// The episodes up to [last] (included) not yet watched: « tout
  /// jusqu'ici ».
  List<ShowEpisode> unwatchedUpTo(TmdbShow show, ShowEpisode last) {
    final watched = watchedEpisodes(show.id);
    final out = <ShowEpisode>[];
    for (final e in show.episodes) {
      if (!watched.contains(WatchTarget.episode(show.id, e.season, e.number))) {
        out.add(e);
      }
      if (e.season == last.season && e.number == last.number) break;
    }
    return out;
  }

  /// Episodes of the series followed airing from [from] to [to] (days,
  /// both included), by date, from the kept TMDB descriptions.
  List<CalendarEpisode> calendar(DateTime from, DateTime to) {
    final first = DateTime(from.year, from.month, from.day);
    final last = DateTime(to.year, to.month, to.day);
    final out = <CalendarEpisode>[];
    for (final entry in library(
      kind: TmdbKind.tv,
      status: LibraryStatus.following,
    )) {
      final show = cachedShow(entry.tmdbId)?.show;
      if (show == null) continue;
      final watched = watchedEpisodes(show.id);
      for (final e in show.episodes) {
        final d = e.airDate;
        if (d == null || d.isBefore(first) || d.isAfter(last)) continue;
        out.add(
          CalendarEpisode(
            entry,
            show,
            e,
            watched: watched.contains(
              WatchTarget.episode(show.id, e.season, e.number),
            ),
          ),
        );
      }
    }
    return out..sort((a, b) {
      final d = a.day.compareTo(b.day);
      return d != 0 ? d : a.entry.title.compareTo(b.entry.title);
    });
  }

  LibraryEntry _entry(Map<String, Object?> r) {
    final kind = TmdbKind.values.byName(r['kind'] as String);
    final id = r['tmdb_id'] as int;
    // The title given when it was added may be in another language.
    final read = kind == TmdbKind.tv ? cachedShow(id)?.show.title : null;
    return LibraryEntry(
      kind: kind,
      tmdbId: id,
      status:
          LibraryStatus.values.asNameMap()[r['status']] ??
          LibraryStatus.watchlist,
      title: read == null || read.isEmpty ? r['title'] as String : read,
      originalTitle: r['original_title'] as String?,
      year: r['year'] as int?,
      poster: r['poster'] as String?,
      addedAt: DateTime.fromMillisecondsSinceEpoch(r['added_at'] as int),
    );
  }
}
