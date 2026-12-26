import 'dart:convert';

import '../store/catalog_store.dart';
import '../tmdb/tmdb_client.dart';
import '../tmdb/tmdb_show.dart';
import 'library.dart';
import 'ratings.dart';
import 'watch_journal.dart';

/// One month of the statistics.
class MonthStats {
  MonthStats(this.month);

  /// First day of the month.
  final DateTime month;
  int episodes = 0;
  int movies = 0;
  int minutes = 0;
}

/// What the journal says about the user's watching.
class TrackerStats {
  /// Episodes and movies watched, rewatches included.
  int episodes = 0;
  int movies = 0;

  /// Time watched; [knownMinutes] of it from TMDB running times, the rest
  /// estimated ([episodeGuess], [movieGuess]).
  int minutes = 0;
  int knownMinutes = 0;

  /// The last twelve months, oldest first.
  final List<MonthStats> months = [];

  /// Minutes by genre, most watched first.
  final List<(String, int)> genres = [];

  /// Series with episodes watched, followed, and finished (all seen of a
  /// series that ended).
  int seriesStarted = 0;
  int seriesFollowing = 0;
  int seriesFinished = 0;

  /// Series with the most episodes watched (title, episodes).
  final List<(String, int)> topSeries = [];

  /// The actors of the most works watched, two at least.
  final List<({int id, String name, String? photo, int works})> topActors = [];

  /// Films seen, the best rated first, then the first seen (title, my
  /// rating or null).
  final List<(String, int?)> films = [];

  /// Films seen by decade of release (1990, count), oldest first; only
  /// those of the library, whose year is known.
  final List<(int, int)> filmsByDecade = [];

  /// Days with something watched.
  int activeDays = 0;

  /// Most days in a row with something watched.
  int longestStreak = 0;

  /// Minutes by day of the week (Monday first) and by hour, local time.
  final List<int> byWeekday = List.filled(7, 0);
  final List<int> byHour = List.filled(24, 0);

  /// Series all seen of which the last episode was watched in the period.
  final List<String> finishedSeries = [];

  /// The month watched the most; null when nothing was.
  MonthStats? get bestMonth {
    MonthStats? best;
    for (final m in months) {
      if (m.minutes > (best?.minutes ?? 0)) best = m;
    }
    return best;
  }

  bool get isEmpty => episodes == 0 && movies == 0;

  /// Share of the time known from TMDB (1 when nothing is estimated).
  double get knownShare => minutes == 0 ? 1 : knownMinutes / minutes;
}

/// Running times used when TMDB has none (minutes).
const episodeGuess = 40;
const movieGuess = 105;

/// The statistics of the tracker, from the journal and what TMDB says.
extension TrackerStatistics on CatalogStore {
  /// What TMDB said of a work, kept; null when never asked.
  TmdbFacts? cachedFacts(TmdbKind kind, int id) {
    final rows = db.select(
      'SELECT runtime, genres, poster, actors FROM tmdb_facts '
      'WHERE kind = ? AND tmdb_id = ?',
      [kind.name, id],
    );
    if (rows.isEmpty) return null;
    final actors = rows.first['actors'] as String?;
    return TmdbFacts(
      runtime: rows.first['runtime'] as int?,
      genres: (jsonDecode(rows.first['genres'] as String) as List)
          .cast<String>(),
      poster: rows.first['poster'] as String?,
      cast: [
        if (actors != null)
          for (final a in (jsonDecode(actors) as List).cast<Map>())
            TmdbCastMember(
              id: a['id'] as int?,
              name: a['name'] as String,
              photo: a['photo'] as String?,
            ),
      ],
    );
  }

  /// Keeps [facts]; their poster also goes to the library entry of the
  /// work when it has none (and so to the other devices).
  void cacheFacts(TmdbKind kind, int id, TmdbFacts facts, {DateTime? at}) {
    db.execute(
      'INSERT OR REPLACE INTO tmdb_facts (kind, tmdb_id, runtime, genres, '
      'poster, actors, fetched_at) VALUES (?, ?, ?, ?, ?, ?, ?)',
      [
        kind.name,
        id,
        facts.runtime,
        jsonEncode(facts.genres),
        facts.poster,
        jsonEncode([
          for (final a in facts.cast)
            {'id': a.id, 'name': a.name, 'photo': a.photo},
        ]),
        (at ?? DateTime.now()).millisecondsSinceEpoch,
      ],
    );
    if (facts.poster != null) {
      db.execute(
        'UPDATE library SET poster = ? '
        'WHERE kind = ? AND tmdb_id = ? AND poster IS NULL',
        [facts.poster, kind.name, id],
      );
    }
  }

  /// The poster of a work: its library entry's, else the one read with its
  /// facts (a movie only in the journal); null when unknown.
  String? posterOf(TmdbKind kind, int id) {
    final rows = db.select(
      'SELECT poster FROM library WHERE kind = ?1 AND tmdb_id = ?2 '
      'AND poster IS NOT NULL '
      'UNION ALL SELECT poster FROM tmdb_facts WHERE kind = ?1 '
      'AND tmdb_id = ?2 AND poster IS NOT NULL LIMIT 1',
      [kind.name, id],
    );
    return rows.isEmpty ? null : rows.first['poster'] as String?;
  }

  /// The works watched or in the library that TMDB was never asked about.
  List<(TmdbKind, int)> missingFacts() {
    final known = {
      for (final r in db.select(
        'SELECT kind, tmdb_id FROM tmdb_facts WHERE actors IS NOT NULL',
      ))
        (TmdbKind.values.byName(r['kind'] as String), r['tmdb_id'] as int),
    };
    final out = <(TmdbKind, int)>{};
    for (final e in library()) {
      final w = (e.kind, e.tmdbId);
      if (!known.contains(w)) out.add(w);
    }
    for (final e in _views()) {
      final w = (
        e.target.isEpisode ? TmdbKind.tv : TmdbKind.movie,
        e.target.tmdbId,
      );
      if (!known.contains(w)) out.add(w);
    }
    return out.toList();
  }

  /// Every watch still standing: a « not watched » takes back the last
  /// watch of its target before it.
  List<WatchEvent> _views() {
    final standing = <WatchTarget, List<WatchEvent>>{};
    for (final e in allWatchEvents()) {
      final list = standing.putIfAbsent(e.target, () => []);
      if (e.watched) {
        list.add(e);
      } else if (list.isNotEmpty) {
        list.removeLast();
      }
    }
    return [for (final l in standing.values) ...l];
  }

  /// Years with something in the journal, the latest first.
  List<int> watchYears() {
    final years = {for (final e in _views()) e.at.toLocal().year}.toList()
      ..sort((a, b) => b.compareTo(a));
    return years;
  }

  /// The statistics of everything watched; with [year], of that year only
  /// (« Mon année »), its months from January to December.
  /// [since]: only what was watched from that moment on (« cette semaine »).
  TrackerStats trackerStats({DateTime? now, int? year, DateTime? since}) {
    final at = now ?? DateTime.now();
    final stats = TrackerStats();
    final months = <(int, int), MonthStats>{};
    for (var i = 11; i >= 0; i--) {
      final m = year == null
          ? DateTime(at.year, at.month - i)
          : DateTime(year, 12 - i);
      months[(m.year, m.month)] = MonthStats(m);
    }
    final days = <(int, int, int)>{};
    final films = <int, String>{};
    final facts = <(TmdbKind, int), TmdbFacts?>{};
    final shows = <int, TmdbShow?>{};
    final genres = <String, int>{};
    final episodesByShow = <int, int>{};
    final titles = <int, String>{};

    for (final e in _views()) {
      final t = e.target;
      final local = e.at.toLocal();
      if (year != null && local.year != year) continue;
      if (since != null && local.isBefore(since)) continue;
      days.add((local.year, local.month, local.day));
      final kind = t.isEpisode ? TmdbKind.tv : TmdbKind.movie;
      final f = facts.putIfAbsent((
        kind,
        t.tmdbId,
      ), () => cachedFacts(kind, t.tmdbId));
      int? runtime;
      if (t.isEpisode) {
        stats.episodes++;
        episodesByShow[t.tmdbId] = (episodesByShow[t.tmdbId] ?? 0) + 1;
        if (e.title case final title? when title.contains(' · ')) {
          titles.putIfAbsent(
            t.tmdbId,
            () => title.substring(0, title.lastIndexOf(' · ')),
          );
        }
        final show = shows.putIfAbsent(
          t.tmdbId,
          () => cachedShow(t.tmdbId)?.show,
        );
        runtime = show?.episodes
            .where((x) => x.season == t.season && x.number == t.episode)
            .firstOrNull
            ?.runtime;
        runtime ??= f?.runtime;
      } else {
        stats.movies++;
        runtime = f?.runtime;
        films.putIfAbsent(t.tmdbId, () => e.title ?? '');
      }
      final minutes = runtime ?? (t.isEpisode ? episodeGuess : movieGuess);
      stats.minutes += minutes;
      stats.byWeekday[local.weekday - 1] += minutes;
      stats.byHour[local.hour] += minutes;
      if (runtime != null) stats.knownMinutes += minutes;
      for (final g in f?.genres ?? const <String>[]) {
        genres[g] = (genres[g] ?? 0) + minutes;
      }
      if (months[(local.year, local.month)] case final m?) {
        if (t.isEpisode) {
          m.episodes++;
        } else {
          m.movies++;
        }
        m.minutes += minutes;
      }
    }
    stats.months.addAll(months.values);
    stats.activeDays = days.length;
    stats.longestStreak = _longestStreak(days);
    stats.films.addAll(_byRating(films, ratings(TmdbKind.movie)));
    final years = {
      for (final e in this.library(kind: TmdbKind.movie)) e.tmdbId: ?e.year,
    };
    final decades = <int, int>{};
    for (final id in films.keys) {
      if (years[id] case final y?) {
        decades[y ~/ 10 * 10] = (decades[y ~/ 10 * 10] ?? 0) + 1;
      }
    }
    stats.filmsByDecade.addAll(
      (decades.entries.toList()..sort((a, b) => a.key.compareTo(b.key))).map(
        (e) => (e.key, e.value),
      ),
    );
    stats.genres.addAll(
      (genres.entries.toList()..sort((a, b) => b.value.compareTo(a.value))).map(
        (e) => (e.key, e.value),
      ),
    );

    final library = {
      for (final e in this.library(kind: TmdbKind.tv)) e.tmdbId: e,
    };
    stats.seriesStarted = episodesByShow.length;
    final lastSeen = lastEpisodeWatches();
    for (final e in library.values) {
      if (e.status == LibraryStatus.following) stats.seriesFollowing++;
      final show = shows[e.tmdbId] ?? cachedShow(e.tmdbId)?.show;
      if (show == null || !showProgress(show).finished) continue;
      stats.seriesFinished++;
      final last = lastSeen[e.tmdbId]?.toLocal();
      if (last != null &&
          (year == null || last.year == year) &&
          (since == null || !last.isBefore(since))) {
        stats.finishedSeries.add(e.title);
      }
    }
    stats.topActors.addAll(_topActors(facts.values));
    final top = episodesByShow.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    for (final e in top.take(5)) {
      final title = library[e.key]?.title ?? titles[e.key];
      if (title != null) stats.topSeries.add((title, e.value));
    }
    return stats;
  }
}

/// The most days in a row, of (year, month, day).
int _longestStreak(Set<(int, int, int)> days) {
  final sorted = [for (final (y, m, d) in days) DateTime.utc(y, m, d)]..sort();
  var longest = 0;
  for (var i = 0, run = 0; i < sorted.length; i++) {
    run = i > 0 && sorted[i].difference(sorted[i - 1]).inDays == 1
        ? run + 1
        : 1;
    if (run > longest) longest = run;
  }
  return longest;
}

/// The titled [films] with their rating, best first; the same rating keeps
/// the order they were seen.
List<(String, int?)> _byRating(Map<int, String> films, Map<int, int> ratings) {
  final seen = films.entries.where((f) => f.value.isNotEmpty).toList();
  final order = {for (final (i, f) in seen.indexed) f.key: i};
  seen.sort((a, b) {
    final r = (ratings[b.key] ?? -1).compareTo(ratings[a.key] ?? -1);
    return r != 0 ? r : order[a.key]!.compareTo(order[b.key]!);
  });
  return [for (final f in seen) (f.value, ratings[f.key])];
}

/// The ten actors in the most works, two at least.
List<({int id, String name, String? photo, int works})> _topActors(
  Iterable<TmdbFacts?> facts,
) {
  final actors = <int, ({String name, String? photo, int works})>{};
  for (final f in facts) {
    for (final a in f?.cast ?? const <TmdbCastMember>[]) {
      if (a.id case final id?) {
        final had = actors[id];
        actors[id] = (
          name: a.name,
          photo: had?.photo ?? a.photo,
          works: (had?.works ?? 0) + 1,
        );
      }
    }
  }
  final byWorks = actors.entries.where((e) => e.value.works >= 2).toList()
    ..sort((a, b) => b.value.works.compareTo(a.value.works));
  return [
    for (final MapEntry(key: id, :value) in byWorks.take(10))
      (id: id, name: value.name, photo: value.photo, works: value.works),
  ];
}
