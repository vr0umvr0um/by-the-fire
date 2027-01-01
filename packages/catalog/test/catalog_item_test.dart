import 'package:btf_catalog/btf_catalog.dart';
import 'package:test/test.dart';

CatalogItem _item({
  ContentKind kind = ContentKind.movie,
  TmdbInfo? tmdb,
  String? originalName,
}) => CatalogItem(
  id: 1,
  sourceId: 1,
  kind: kind,
  externalId: '1',
  title: 'Alien VF',
  rawName: 'FR| Alien VF',
  audio: const {},
  subtitles: const {},
  quality: const {},
  position: 0,
  groupKey: 'alien',
  tmdb: tmdb,
  originalName: originalName,
);

void main() {
  const tmdb = TmdbInfo(id: 348, title: 'Alien, le huitième passager');

  test('the title shown: the personal one, TMDB’s, the provider’s', () {
    expect(_item().shownTitle, 'Alien VF');
    expect(_item(tmdb: tmdb).shownTitle, 'Alien, le huitième passager');
    expect(_item(tmdb: tmdb, originalName: 'x').shownTitle, 'Alien VF');
  });

  test('a movie is a movie for TMDB, a series a series', () {
    expect(_item().tmdbKind, TmdbKind.movie);
    expect(_item(kind: ContentKind.series).tmdbKind, TmdbKind.tv);
  });
}
