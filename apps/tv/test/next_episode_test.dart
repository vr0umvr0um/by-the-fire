import 'package:btf_tv/src/ui/work_screen.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const ids = ['1', '2', '3', '4'];

  test('nothing seen: no « Continuer »', () {
    expect(nextEpisode(ids, [false, false, false, false], null), isNull);
  });

  test('an episode left in the middle is resumed', () {
    expect(nextEpisode(ids, [true, false, false, false], '3'), (
      index: 2,
      resume: true,
    ));
  });

  test('the first unseen after the last seen comes next', () {
    expect(nextEpisode(ids, [true, true, false, false], null), (
      index: 2,
      resume: false,
    ));
    // An episode skipped earlier does not pull back.
    expect(nextEpisode(ids, [true, false, true, false], null), (
      index: 3,
      resume: false,
    ));
  });

  test('everything seen: nothing next', () {
    expect(nextEpisode(ids, [true, true, true, true], null), isNull);
    // Watched again: the one after the last played, until the end.
    expect(
      nextEpisode(ids, [true, true, true, true], null, lastPlayed: ids[1]),
      (index: 2, resume: false),
    );
    expect(
      nextEpisode(ids, [true, true, true, true], null, lastPlayed: ids[3]),
      isNull,
    );
  });

  test('season labels say what is left', () {
    expect(seasonLabel(1, [false, false]), 'Saison 1');
    expect(seasonLabel(2, [true, false, false]), 'Saison 2 · 2 à voir');
    expect(seasonLabel(3, [true, true]), 'Saison 3 ✓');
  });
}
