import 'package:sqlite3/sqlite3.dart';

import '../model.dart';
import 'catalog_store.dart';

/// A category as shown in a menu.
class CategoryEntry {
  const CategoryEntry({
    required this.externalId,
    required this.name,
    required this.languages,
    required this.itemCount,
  });

  final String externalId;
  final String name;
  final Set<String> languages;
  final int itemCount;
}

/// What TMDB knows about a work (see `TmdbMatcher`).
class TmdbInfo {
  const TmdbInfo({
    required this.id,
    this.title,
    this.originalTitle,
    this.year,
    this.poster,
    this.backdrop,
    this.overview,
    this.rating,
  });

  static const imageBase = 'https://image.tmdb.org/t/p';

  final int id;

  /// Title in the preferred language.
  final String? title;
  final String? originalTitle;
  final int? year;

  /// Image paths, e.g. `/abc.jpg`: see [posterUrl] and [backdropUrl].
  final String? poster;
  final String? backdrop;
  final String? overview;
  final double? rating;

  String? get posterUrl => poster == null ? null : '$imageBase/w342$poster';
  String? get backdropUrl =>
      backdrop == null ? null : '$imageBase/w1280$backdrop';
}

/// One catalog entry, with what the UI and the player need.
class CatalogItem {
  const CatalogItem({
    required this.id,
    required this.sourceId,
    required this.kind,
    required this.externalId,
    required this.title,
    required this.rawName,
    required this.audio,
    required this.subtitles,
    required this.quality,
    required this.position,
    required this.groupKey,
    this.categoryExternalId,
    this.season,
    this.episode,
    this.rating,
    this.year,
    this.logo,
    this.container,
    this.url,
    this.epgId,
    this.tmdb,
  });

  factory CatalogItem.fromRow(Row r) => CatalogItem(
    id: r['id'] as int,
    sourceId: r['source_id'] as int,
    kind: ContentKind.byName(r['kind'] as String),
    externalId: r['external_id'] as String,
    title: r['title'] as String,
    rawName: r['raw_name'] as String,
    audio: split(r['audio'] as String),
    subtitles: split(r['subtitles'] as String),
    quality: split(r['quality'] as String),
    position: r['position'] as int,
    groupKey: r['group_key'] as String,
    season: r['season'] as int?,
    episode: r['episode'] as int?,
    rating: (r['rating'] as num?)?.toDouble(),
    tmdb: r['match_tmdb_id'] == null
        ? null
        : TmdbInfo(
            id: r['match_tmdb_id'] as int,
            title: r['match_title'] as String?,
            originalTitle: r['match_original_title'] as String?,
            year: r['match_year'] as int?,
            poster: r['match_poster'] as String?,
            backdrop: r['match_backdrop'] as String?,
            overview: r['match_overview'] as String?,
            rating: (r['match_rating'] as num?)?.toDouble(),
          ),
    categoryExternalId: r['category_external_id'] as String?,
    year: r['year'] as int?,
    logo: r['logo'] as String?,
    container: r['container'] as String?,
    url: r['url'] as String?,
    epgId: r['epg_id'] as String?,
  );

  final int id;
  final int sourceId;
  final ContentKind kind;
  final String externalId;
  final String title;
  final String rawName;
  final Set<String> audio;
  final Set<String> subtitles;
  final Set<String> quality;
  final int position;

  /// Same value for every version of one work (see `groupKeyFor`).
  final String groupKey;
  final int? season;
  final int? episode;
  final double? rating;

  /// TMDB match of the work, once found.
  final TmdbInfo? tmdb;

  /// Poster to show: TMDB's (clean, in the preferred language), else the
  /// provider's.
  String? get poster => tmdb?.posterUrl ?? logo;

  /// Title under the poster: the original title when TMDB knows it.
  String get originalTitle => tmdb?.originalTitle ?? title;
  final String? categoryExternalId;
  final int? year;
  final String? logo;
  final String? container;

  /// Direct URL (M3U). Null for Xtream: built from the id and credentials.
  final String? url;
  final String? epgId;

  CatalogItem withLogo(String logo) => CatalogItem(
    id: id,
    sourceId: sourceId,
    kind: kind,
    externalId: externalId,
    title: title,
    rawName: rawName,
    audio: audio,
    subtitles: subtitles,
    quality: quality,
    position: position,
    groupKey: groupKey,
    categoryExternalId: categoryExternalId,
    season: season,
    episode: episode,
    rating: rating,
    year: year,
    logo: logo,
    container: container,
    url: url,
    epgId: epgId,
    tmdb: tmdb,
  );

  static Set<String> split(String s) =>
      s.isEmpty ? const {} : s.split(',').toSet();
}

/// An item and its TMDB match. Filter with `i.` columns.
const itemSelect = '''
  SELECT i.id, i.source_id, i.kind, i.external_id, i.title, i.raw_name,
    i.audio, i.subtitles, i.quality, i.position, i.category_external_id,
    i.year, i.logo, i.container, i.url, i.epg_id, i.group_key, i.season,
    i.episode, i.rating,
    m.tmdb_id AS match_tmdb_id, m.title AS match_title,
    m.original_title AS match_original_title, m.year AS match_year,
    m.poster AS match_poster, m.backdrop AS match_backdrop,
    m.overview AS match_overview, m.rating AS match_rating
  FROM items i LEFT JOIN tmdb_matches m ON m.group_key = i.group_key
''';

/// Read queries used by the menus. They are fast enough to run on the UI
/// isolate (indexed, paged).
extension CatalogBrowse on CatalogStore {
  /// Categories of a kind, in provider order, with their entry count.
  /// Empty categories are left out.
  List<CategoryEntry> categories(int sourceId, ContentKind kind) => [
    for (final r in db.select(
      '''
      SELECT c.external_id, c.name, c.languages, COUNT(i.id) AS n
      FROM categories c
      JOIN items i ON i.source_id = c.source_id AND i.kind = c.kind
        AND i.category_external_id = c.external_id
      WHERE c.source_id = ? AND c.kind = ?
      GROUP BY c.id
      ORDER BY c.position
      ''',
      [sourceId, kind.name],
    ))
      CategoryEntry(
        externalId: r['external_id'] as String,
        name: r['name'] as String,
        languages: CatalogItem.split(r['languages'] as String),
        itemCount: r['n'] as int,
      ),
  ];

  /// Number of entries of a kind, in one category or in all of them.
  int itemCount(int sourceId, ContentKind kind, {String? categoryId}) =>
      db
              .select(
                'SELECT COUNT(*) FROM items WHERE source_id = ? AND kind = ?'
                '${categoryId == null ? '' : ' AND category_external_id = ?'}',
                [sourceId, kind.name, ?categoryId],
              )
              .first
              .columnAt(0)
          as int;

  /// One page of entries, in provider order.
  List<CatalogItem> items(
    int sourceId,
    ContentKind kind, {
    String? categoryId,
    int offset = 0,
    int limit = 100,
  }) => [
    for (final r in db.select(
      '$itemSelect WHERE i.source_id = ? AND i.kind = ?'
      '${categoryId == null ? '' : ' AND i.category_external_id = ?'} '
      'ORDER BY i.position LIMIT ? OFFSET ?',
      [sourceId, kind.name, ?categoryId, limit, offset],
    ))
      CatalogItem.fromRow(r),
  ];

  CatalogItem? item(int id) {
    final rows = db.select('$itemSelect WHERE i.id = ?', [id]);
    return rows.isEmpty ? null : CatalogItem.fromRow(rows.first);
  }
}
