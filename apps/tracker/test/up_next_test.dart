import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_tracker/src/data.dart';
import 'package:btf_tracker/src/up_next_screen.dart';
import 'package:btf_ui/btf_ui.dart';
import 'package:flutter_test/flutter_test.dart';

final now = DateTime(2026, 12, 8, 20);

UpNext item(
  int id,
  String title, {
  DateTime? next,
  int toWatch = 1,
  int runtime = 0,
  DateTime? lastWatched,
  bool ended = false,
  bool noNext = false,
}) => UpNext(
  LibraryEntry(
    kind: TmdbKind.tv,
    tmdbId: id,
    status: LibraryStatus.following,
    title: title,
    addedAt: DateTime(2026),
  ),
  null,
  ShowProgress(
    watched: 1,
    aired: 1 + toWatch,
    total: 10,
    next: noNext
        ? null
        : ShowEpisode(season: 1, number: 2, airDate: next ?? DateTime(2026)),
    ended: ended,
    toWatch: toWatch,
    minutesToWatch: toWatch * runtime,
  ),
  lastWatched: lastWatched,
);

List<String> titles(List<UpNext> list) => [for (final i in list) i.entry.title];

void main() {
  test('the series watched last is « Continuer », the others by section', () {
    final s = arrangeUpNext([
      item(1, 'Ancienne', lastWatched: now.subtract(const Duration(days: 40))),
      item(2, 'Hier', lastWatched: now.subtract(const Duration(days: 1))),
      item(3, 'Avant-hier', lastWatched: now.subtract(const Duration(days: 2))),
      item(4, 'Retard', toWatch: 5, runtime: 40),
      item(5, 'Demain', next: DateTime(2026, 12, 9), toWatch: 0),
      item(6, 'Bientôt', next: DateTime(2026, 12, 12), toWatch: 0),
      item(7, 'Loin', next: DateTime(2027, 6, 1), toWatch: 0),
      item(8, 'Finie', noNext: true, ended: true, toWatch: 0),
      item(9, 'En attente', noNext: true, toWatch: 0),
    ], now: now);
    expect(s.resume?.entry.title, 'Hier');
    expect(titles(s.oneLeft), ['Avant-hier']);
    expect(titles(s.behind), ['Retard']);
    expect(titles(s.dormant), ['Ancienne']);
    expect(
      [for (final (label, g) in s.coming) '$label: ${titles(g)}'],
      ['Demain: [Demain]', 'Cette semaine: [Bientôt]', 'Plus tard: [Loin]'],
    );
    expect((s.episodes, s.minutes), (8, 200));
    expect(formatMinutes(s.minutes), '3 h 20');
  });

  test('« À suivre » keeps the series watched last in its section', () {
    final s = arrangeUpNext(
      [
        item(1, 'Avant-hier', lastWatched: now.subtract(Duration(days: 2))),
        item(2, 'Hier', lastWatched: now.subtract(Duration(days: 1))),
      ],
      now: now,
      resumeApart: false,
    );
    expect(s.resume, isNull);
    expect(titles(s.oneLeft), ['Hier', 'Avant-hier']);
  });

  test('sorted by choice; a pinned series goes on top', () {
    Duration days(int n) => Duration(days: n);
    final items = [
      item(1, 'A', toWatch: 4, lastWatched: now.subtract(days(1))),
      item(2, 'B', toWatch: 2, lastWatched: now.subtract(days(9))),
      item(3, 'C', toWatch: 3, lastWatched: now.subtract(days(3))),
      item(4, 'D', toWatch: 2),
    ];
    List<String> behind(UpNextSort sort) =>
        titles(arrangeUpNext(items, now: now, sort: sort).behind);
    // A, watched last, is « Continuer ».
    expect(behind(UpNextSort.recent), ['C', 'B', 'D']);
    expect(behind(UpNextSort.left), ['B', 'D', 'C']);
    expect(behind(UpNextSort.title), ['B', 'C', 'D']);

    final pinned = arrangeUpNext(items, now: now, pinned: {3});
    expect(pinned.resume?.entry.title, 'A');
    expect(titles(pinned.pinned), ['C']);
    expect(titles(pinned.behind), ['B', 'D']);
  });

  test('what is known of the next episode', () {
    final show = TmdbShow.fromJson({
      'id': 1,
      'name': 'Série',
      'status': 'Ended',
      'seasons': [
        {'season_number': 1},
        {'season_number': 2},
      ],
      'season/1': {
        'season_number': 1,
        'episodes': [
          {'episode_number': 1, 'air_date': '2026-11-01', 'runtime': 50},
          {'episode_number': 2, 'air_date': '2026-12-05', 'runtime': 45},
        ],
      },
      'season/2': {
        'season_number': 2,
        'episodes': [
          {'episode_number': 1, 'air_date': '2026-12-08'},
        ],
      },
    });
    final [e1, e2, s2] = show.episodes;
    expect(episodeFacts(show, e1, now), '50 min');
    expect(
      episodeFacts(show, e2, now),
      '45 min · Sorti il y a 3 jours · Fin de saison',
    );
    expect(
      episodeFacts(show, s2, now),
      'Sorti aujourd’hui · Dernier épisode de la série',
    );
    expect(isNewEpisode(e1, now), isFalse);
    expect(isNewEpisode(e2, now), isTrue);
  });

  test('a series paused or put off rests apart', () {
    final s = arrangeUpNext(
      [
        item(1, 'Pause', toWatch: 3),
        item(2, 'Demain', toWatch: 3),
        item(3, 'Hier', toWatch: 3),
      ],
      now: now,
      paused: {1},
      postponed: {2: DateTime(2026, 12, 9), 3: DateTime(2026, 12, 7)},
    );
    expect(titles(s.paused), ['Demain', 'Pause']);
    expect(titles(s.behind), ['Hier']);
    expect(s.episodes, 3);
    final days = readPostponed('2:2026-12-09,x,4:non');
    expect(days, {2: DateTime(2026, 12, 9)});
    expect(writePostponed(days), '2:2026-12-09');
    expect(readIds('1,,3'), {1, 3});
  });

  test('films: out first, then to come by date', () {
    WatchlistFilm film(int id, DateTime? released, {int? year}) => (
      entry: LibraryEntry(
        kind: TmdbKind.movie,
        tmdbId: id,
        status: LibraryStatus.watchlist,
        title: 'Film $id',
        year: year,
        addedAt: DateTime(2026),
      ),
      released: released,
    );
    final (out, soon) = arrangeFilms([
      film(1, DateTime(2027, 3, 1)),
      film(2, DateTime(2020, 1, 1)),
      film(3, DateTime(2026, 12, 9)),
      film(4, null, year: 2010),
    ], now: now);
    expect([for (final f in out) f.entry.tmdbId], [2, 4]);
    expect([for (final f in soon) f.entry.tmdbId], [3, 1]);
    expect(filmLine(soon.first, now), 'Sort demain');
    expect(filmLine(soon.last, now), startsWith('Sort le 1er mars 2027'));
    expect(filmLine(out.first, now), 'Sorti en 2020');
    expect(filmLine(out.last, now), 'Sorti en 2010');
  });

  test('« Précédemment » after three weeks away, with a summary', () {
    final show = TmdbShow.fromJson({
      'id': 9,
      'name': 'Trois',
      'seasons': [
        {'season_number': 1},
      ],
      'season/1': {
        'season_number': 1,
        'episodes': [
          {'episode_number': 1, 'overview': 'Le début.'},
          {'episode_number': 2, 'overview': ''},
          {'episode_number': 3},
        ],
      },
    });
    final [e1, e2, e3] = show.episodes;
    final away = now.subtract(const Duration(days: 22));
    final lately = now.subtract(const Duration(days: 3));
    expect(previouslyOn(show, e2, away, now)?.number, 1);
    expect(previouslyOn(show, e2, lately, now), isNull);
    expect(previouslyOn(show, e3, away, now), isNull); // No summary.
    expect(previouslyOn(show, e1, away, now), isNull); // Nothing before.
  });
}
