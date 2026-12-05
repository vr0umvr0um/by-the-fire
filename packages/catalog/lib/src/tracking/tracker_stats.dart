import 'dart:convert';

import '../store/catalog_store.dart';
import '../tmdb/tmdb_client.dart';
import '../tmdb/tmdb_show.dart';
import 'library.dart';
import 'tracker_transfer.dart';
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

/// What the journal says about the user's watching (step 8.5).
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
      'SELECT runtime, genres FROM tmdb_facts WHERE kind = ? AND tmdb_id = ?',
      [kind.name, id],
    );
    if (rows.isEmpty) return null;
    return TmdbFacts(
      runtime: rows.first['runtime'] as int?,
      genres: (jsonDecode(rows.first['genres'] as String) as List)
          .cast<String>(),
    );
  }

  void cacheFacts(TmdbKind kind, int id, TmdbFacts facts, {DateTime? at}) =>
      db.execute(
        'INSERT OR REPLACE INTO tmdb_facts (kind, tmdb_id, runtime, genres, '
        'fetched_at) VALUES (?, ?, ?, ?, ?)',
        [
          kind.name,
          id,
          facts.runtime,
          jsonEncode(facts.genres),
          (at ?? DateTime.now()).millisecondsSinceEpoch,
        ],
      );

  /// The works watched that TMDB was never asked about.
  List<(TmdbKind, int)> missingFacts() {
    final known = {
      for (final r in db.select('SELECT kind, tmdb_id FROM tmdb_facts'))
        (TmdbKind.values.byName(r['kind'] as String), r['tmdb_id'] as int),
    };
    final out = <(TmdbKind, int)>{};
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

  TrackerStats trackerStats({DateTime? now}) {
    final at = now ?? DateTime.now();
    final stats = TrackerStats();
    final months = <(int, int), MonthStats>{};
    for (var i = 11; i >= 0; i--) {
      final m = DateTime(at.year, at.month - i);
      months[(m.year, m.month)] = MonthStats(m);
    }
    final facts = <(TmdbKind, int), TmdbFacts?>{};
    final shows = <int, TmdbShow?>{};
    final genres = <String, int>{};
    final episodesByShow = <int, int>{};
    final titles = <int, String>{};

    for (final e in _views()) {
      final t = e.target;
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
      }
      final minutes = runtime ?? (t.isEpisode ? episodeGuess : movieGuess);
      stats.minutes += minutes;
      if (runtime != null) stats.knownMinutes += minutes;
      for (final g in f?.genres ?? const <String>[]) {
        genres[g] = (genres[g] ?? 0) + minutes;
      }
      final local = e.at.toLocal();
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
    stats.genres.addAll(
      (genres.entries.toList()..sort((a, b) => b.value.compareTo(a.value))).map(
        (e) => (e.key, e.value),
      ),
    );

    final library = {
      for (final e in this.library(kind: TmdbKind.tv)) e.tmdbId: e,
    };
    stats.seriesStarted = episodesByShow.length;
    for (final e in library.values) {
      if (e.status == LibraryStatus.following) stats.seriesFollowing++;
      final show = shows[e.tmdbId] ?? cachedShow(e.tmdbId)?.show;
      if (show != null && showProgress(show).finished) stats.seriesFinished++;
    }
    final top = episodesByShow.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    for (final e in top.take(5)) {
      final title = library[e.key]?.title ?? titles[e.key];
      if (title != null) stats.topSeries.add((title, e.value));
    }
    return stats;
  }
}
