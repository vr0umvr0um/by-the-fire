import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_tv/src/ui/followed_screen.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  FollowedWork work(
    TmdbKind kind,
    int id,
    String title, {
    int? year,
    bool isNew = false,
    bool available = false,
  }) => FollowedWork(
    entry: LibraryEntry(
      kind: kind,
      tmdbId: id,
      status: LibraryStatus.watchlist,
      title: title,
      year: year,
      addedAt: DateTime(2026),
    ),
    isNew: isNew,
    item: available
        ? CatalogItem(
            id: id,
            sourceId: 1,
            kind: kind == TmdbKind.movie
                ? ContentKind.movie
                : ContentKind.series,
            externalId: '$id',
            title: title,
            rawName: title,
            audio: const {},
            subtitles: const {},
            quality: const {},
            position: id,
            groupKey: '$id',
          )
        : null,
  );

  final works = [
    work(TmdbKind.movie, 1, 'Été 85', year: 2020, available: true),
    work(TmdbKind.tv, 2, 'Breaking Bad', year: 2008, isNew: true),
    work(TmdbKind.tv, 3, 'Arcane', year: 2021, available: true),
  ];
  List<String> titles(FollowedFilter f, [Map<int, int> watched = const {}]) => [
    for (final w in filterFollowed(works, f, watched: watched)) w.entry.title,
  ];

  test('search ignores accents', () {
    expect(titles(const FollowedFilter(query: 'ete')), ['Été 85']);
  });

  test('chips narrow by kind, playlist, news and progress', () {
    expect(titles(const FollowedFilter(kind: TmdbKind.tv)), [
      'Breaking Bad',
      'Arcane',
    ]);
    expect(titles(const FollowedFilter(available: false)), ['Breaking Bad']);
    expect(titles(const FollowedFilter(newOnly: true)), ['Breaking Bad']);
    expect(titles(const FollowedFilter(started: true), {3: 4}), ['Arcane']);
    expect(titles(const FollowedFilter(started: false), {3: 4}), [
      'Breaking Bad',
    ]);
  });

  test('sorts by title or year; the choice is kept, not the words', () {
    expect(titles(const FollowedFilter(sort: FollowedSort.title)), [
      'Arcane',
      'Breaking Bad',
      'Été 85',
    ]);
    expect(titles(const FollowedFilter(sort: FollowedSort.year)), [
      'Arcane',
      'Été 85',
      'Breaking Bad',
    ]);
    final kept = FollowedFilter.fromJson(
      const FollowedFilter(
        query: 'x',
        kind: TmdbKind.movie,
        sort: FollowedSort.year,
      ).toJson(),
    );
    expect(kept.kind, TmdbKind.movie);
    expect(kept.sort, FollowedSort.year);
    expect(kept.query, '');
  });
}
