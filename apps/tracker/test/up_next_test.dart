import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_tracker/src/data.dart';
import 'package:btf_tracker/src/up_next_screen.dart';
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
    expect(titles(s.finished), ['Finie']);
    expect(titles(s.waiting), ['En attente']);
    expect((s.episodes, s.minutes), (8, 200));
    expect(formatMinutes(s.minutes), '3 h 20');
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
}
