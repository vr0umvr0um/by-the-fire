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
  );

  static Set<String> split(String s) =>
      s.isEmpty ? const {} : s.split(',').toSet();
}

const itemColumns = '''
  id, source_id, kind, external_id, title, raw_name, audio, subtitles,
  quality, position, category_external_id, year, logo, container, url, epg_id,
  group_key, season, episode, rating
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
      'SELECT $itemColumns FROM items WHERE source_id = ? AND kind = ?'
      '${categoryId == null ? '' : ' AND category_external_id = ?'} '
      'ORDER BY position LIMIT ? OFFSET ?',
      [sourceId, kind.name, ?categoryId, limit, offset],
    ))
      CatalogItem.fromRow(r),
  ];

  CatalogItem? item(int id) {
    final rows = db.select('SELECT $itemColumns FROM items WHERE id = ?', [id]);
    return rows.isEmpty ? null : CatalogItem.fromRow(rows.first);
  }
}
