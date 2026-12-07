import 'package:sqlite3/sqlite3.dart';

import '../model.dart';
import '../tmdb/tmdb_client.dart';
import 'catalog_store.dart';

/// A category as shown in a menu.
class CategoryEntry {
  const CategoryEntry({
    required this.externalId,
    required this.name,
    required this.languages,
    required this.itemCount,
    this.originalName,
    this.hidden = false,
    this.position = 0,
    this.edited = false,
  });

  final String externalId;

  /// Changed by the user (name, visibility or place): "Rétablir" has
  /// something to undo.
  final bool edited;

  /// Name shown: the personal one if renamed, else the provider's.
  final String name;

  /// Provider name, when renamed.
  final String? originalName;
  final bool hidden;

  /// Effective position (personal order, else the provider's).
  final int position;
  final Set<String> languages;
  final int itemCount;

  bool get renamed => originalName != null;
}

/// What TMDB knows about a work (see `TmdbMatcher`).
class TmdbInfo {
  const TmdbInfo({
    required this.id,
    this.title,
    this.originalTitle,
    this.originalLanguage,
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

  /// Original title, or the English one when the work is neither French
  /// nor English.
  final String? originalTitle;

  /// Language the work was made in (ISO 639-1).
  final String? originalLanguage;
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
    this.originalName,
    this.hidden = false,
    this.providerEpgId,
    this.providerAudio = const {},
    this.edited = false,
    this.archiveDays,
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
            originalTitle: shownOriginalTitle(
              r['match_original_title'] as String?,
              r['match_original_language'] as String?,
              r['match_english_title'] as String?,
            ),
            originalLanguage: r['match_original_language'] as String?,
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
    originalName: r['edited_name'] == null
        ? null
        : r['provider_title'] as String,
    hidden: (r['hidden'] as int? ?? 0) != 0,
    edited: (r['edited'] as int? ?? 0) != 0,
    providerEpgId: r['provider_epg_id'] as String?,
    providerAudio: split(r['provider_audio'] as String? ?? ''),
    archiveDays: r['archive_days'] as int?,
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

  /// Title under the poster: the original title when TMDB knows it,
  /// unless the entry was renamed by hand.
  String get originalTitle =>
      originalName != null ? title : tmdb?.originalTitle ?? title;

  /// Cleaned provider title, when the entry was renamed by hand.
  final String? originalName;

  /// Hidden by hand (only the playlist editor lists hidden entries).
  final bool hidden;

  /// Changed by the user (name, visibility, place or guide channel):
  /// "Rétablir" has something to undo.
  final bool edited;

  bool get renamed => originalName != null;
  final String? categoryExternalId;
  final int? year;
  final String? logo;
  final String? container;

  /// Direct URL (M3U). Null for Xtream: built from the id and credentials.
  final String? url;

  /// Guide channel id: the one chosen by hand, else the provider's.
  final String? epgId;

  /// Guide channel id given by the provider.
  final String? providerEpgId;

  /// Audio languages found in the provider's name; [audio] holds the ones
  /// corrected by hand, if any.
  final Set<String> providerAudio;

  /// Days of replay the provider keeps for a live channel; null without.
  final int? archiveDays;

  /// Whether [programmeStart] can still be replayed at [now].
  bool canReplay(DateTime programmeStart, DateTime now) =>
      archiveDays != null &&
      programmeStart.isBefore(now) &&
      now.difference(programmeStart) < Duration(days: archiveDays!);

  /// Key of the channel's programmes in the guide.
  String get epgKey => epgId != null && epgId!.isNotEmpty
      ? epgId!.toLowerCase()
      : 'stream:$externalId';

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
    originalName: originalName,
    hidden: hidden,
    providerEpgId: providerEpgId,
    providerAudio: providerAudio,
    archiveDays: archiveDays,
  );

  static Set<String> split(String s) =>
      s.isEmpty ? const {} : s.split(',').toSet();
}

/// Words naming the home country of a language in category names.
const _homeWords = <String, List<String>>{
  'fr': ['FRANCE', 'FRENCH', 'FRANCAIS'],
  'en': ['UK', 'US', 'USA', 'ENGLISH'],
  'de': ['GERMANY', 'GERMAN', 'DEUTSCH'],
  'es': ['SPAIN', 'ESPANA', 'SPANISH'],
  'it': ['ITALY', 'ITALIA', 'ITALIAN'],
  'pt': ['PORTUGAL', 'PORTUGUESE'],
  'nl': ['NETHERLANDS', 'DUTCH'],
  'ar': ['ARABIC', 'ARAB'],
  'tr': ['TURKEY', 'TURKISH'],
};

/// An item and its TMDB match. Filter with `i.` columns.
const itemSelect =
    '''
  SELECT i.id, i.source_id, i.kind, i.external_id,
    COALESCE(ie.name, i.title) AS title, i.title AS provider_title,
    ie.name AS edited_name, COALESCE(ie.hidden, 0) AS hidden, i.raw_name,
    ie.external_id IS NOT NULL AS edited,
    COALESCE(ie.audio, i.audio) AS audio, i.audio AS provider_audio,
    i.subtitles, i.quality,
    COALESCE(ie.position, i.position) AS position, i.category_external_id,
    i.year, i.logo, i.container, i.url,
    COALESCE(ie.epg_id, i.epg_id) AS epg_id, i.epg_id AS provider_epg_id,
    i.group_key, i.season,
    i.episode, i.rating, i.archive_days,
    m.tmdb_id AS match_tmdb_id, m.title AS match_title,
    m.original_title AS match_original_title, m.year AS match_year,
    m.original_language AS match_original_language,
    m.english_title AS match_english_title,
    m.poster AS match_poster, m.backdrop AS match_backdrop,
    m.overview AS match_overview, m.rating AS match_rating
  FROM items i LEFT JOIN tmdb_matches m ON m.group_key = i.group_key
  $editJoins
''';

/// Personal edits of an item (`ie`) and of its category (`ce`).
const editJoins = '''
  LEFT JOIN item_edits ie ON ie.source_id = i.source_id
    AND ie.kind = i.kind AND ie.external_id = i.external_id
  LEFT JOIN category_edits ce ON ce.source_id = i.source_id
    AND ce.kind = i.kind AND ce.external_id = i.category_external_id
''';

/// Leaves out entries hidden by hand, and those of hidden categories.
const visibleItem =
    '(ie.hidden IS NULL OR ie.hidden = 0) '
    'AND (ce.hidden IS NULL OR ce.hidden = 0)';

/// Personal order of an entry, else the provider's.
const itemOrder = 'COALESCE(ie.position, i.position), i.id';

/// Read queries used by the menus. They are fast enough to run on the UI
/// isolate (indexed, paged).
extension CatalogBrowse on CatalogStore {
  /// SQL rank of a category `c` (with its edits `e`): "FR | FILMS" before
  /// "VIP | …" for a French user, and among them the language's own country
  /// first ("EU | FRANCE" before "AF | SENEGAL"). Never over an order chosen
  /// by hand (then every category has a position of its own).
  String categoryRank() {
    final langs = [
      for (final l in preferredLanguages)
        if (RegExp(r'^[a-z]{2,3}$').hasMatch(l)) l,
    ];
    final preferred = langs.isEmpty
        ? '0'
        : 'e.position IS NULL AND (${[for (final l in langs) "instr(',' || c.languages || ',', ',$l,') > 0"].join(' OR ')})';
    final homeTokens = {
      for (final l in langs) ...[l.toUpperCase(), ...?_homeWords[l]],
    };
    final home = homeTokens.isEmpty
        ? '0'
        : '$preferred AND (${[for (final t in homeTokens) "(' ' || upper(c.name) || ' ') GLOB '*[^A-Z]$t[^A-Z]*'"].join(' OR ')})';
    return 'CASE WHEN $home THEN 0 WHEN $preferred THEN 1 ELSE 2 END';
  }

  /// A `WITH` clause naming `cr`: for each category id, `k`, its place in
  /// the menu ([categoryRank], then position). Computed once, then joined.
  String categoryOrderWith(int sourceId, ContentKind kind) =>
      '''
  WITH cr AS MATERIALIZED (SELECT c.external_id AS id,
      (${categoryRank()}) * 100000000 + COALESCE(e.position, c.position) AS k
    FROM categories c
    LEFT JOIN category_edits e ON e.source_id = c.source_id
      AND e.kind = c.kind AND e.external_id = c.external_id
    WHERE c.source_id = $sourceId AND c.kind = '${kind.name}')
''';

  /// Categories of a kind, in the personal order, with their entry count.
  /// Empty and hidden categories are left out, unless [includeHidden]
  /// (playlist editor), which also counts hidden entries.
  List<CategoryEntry> categories(
    int sourceId,
    ContentKind kind, {
    bool includeHidden = false,
  }) {
    return [
      for (final r in db.select(
        '''
      SELECT c.external_id, c.name, c.languages, e.name AS edited_name,
        (e.external_id IS NOT NULL OR EXISTS (SELECT 1 FROM items i
          JOIN item_edits ie ON ie.source_id = i.source_id
            AND ie.kind = i.kind AND ie.external_id = i.external_id
          WHERE i.source_id = c.source_id AND i.kind = c.kind
            AND i.category_external_id = c.external_id)) AS edited,
        COALESCE(e.hidden, 0) AS hidden,
        COALESCE(e.position, c.position) AS p,
        (SELECT COUNT(*) FROM items i
          LEFT JOIN item_edits ie ON ie.source_id = i.source_id
            AND ie.kind = i.kind AND ie.external_id = i.external_id
          WHERE i.source_id = c.source_id AND i.kind = c.kind
            AND i.category_external_id = c.external_id
            ${includeHidden ? '' : 'AND (ie.hidden IS NULL OR ie.hidden = 0)'}
        ) AS n
      FROM categories c
      LEFT JOIN category_edits e ON e.source_id = c.source_id
        AND e.kind = c.kind AND e.external_id = c.external_id
      WHERE c.source_id = ? AND c.kind = ?
        ${includeHidden ? '' : 'AND (e.hidden IS NULL OR e.hidden = 0)'}
      ORDER BY ${categoryRank()}, p, c.id
      ''',
        [sourceId, kind.name],
      ))
        if (includeHidden || (r['n'] as int) > 0)
          CategoryEntry(
            externalId: r['external_id'] as String,
            name: _spaces((r['edited_name'] ?? r['name']) as String),
            originalName: r['edited_name'] == null
                ? null
                : _spaces(r['name'] as String),
            hidden: (r['hidden'] as int) != 0,
            position: r['p'] as int,
            edited: (r['edited'] as int) != 0,
            languages: CatalogItem.split(r['languages'] as String),
            itemCount: r['n'] as int,
          ),
    ];
  }

  /// Number of entries of a kind, in one category or in all of them.
  /// Hidden entries count only with [includeHidden].
  int itemCount(
    int sourceId,
    ContentKind kind, {
    String? categoryId,
    bool includeHidden = false,
  }) =>
      db
              .select(
                'SELECT COUNT(*) FROM items i $editJoins '
                'WHERE i.source_id = ? AND i.kind = ?'
                '${categoryId == null ? '' : ' AND i.category_external_id = ?'}'
                '${includeHidden ? '' : ' AND $visibleItem'}',
                [sourceId, kind.name, ?categoryId],
              )
              .first
              .columnAt(0)
          as int;

  /// One page of entries, in the personal order. Hidden entries are listed
  /// only with [includeHidden]. Without a category, the entries of every
  /// category, in the menu's order of categories.
  List<CatalogItem> items(
    int sourceId,
    ContentKind kind, {
    String? categoryId,
    bool includeHidden = false,
    int offset = 0,
    int limit = 100,
  }) {
    if (categoryId != null) {
      return _categoryItems(
        sourceId,
        kind,
        categoryId,
        includeHidden: includeHidden,
        offset: offset,
        limit: limit,
      );
    }
    // One query per category is far quicker than sorting the whole list.
    final page = <CatalogItem>[];
    var skip = offset;
    for (final c in categories(sourceId, kind, includeHidden: includeHidden)) {
      if (page.length >= limit) break;
      if (c.hidden && !includeHidden) continue;
      if (skip >= c.itemCount) {
        skip -= c.itemCount;
        continue;
      }
      page.addAll(
        _categoryItems(
          sourceId,
          kind,
          c.externalId,
          includeHidden: includeHidden,
          offset: skip,
          limit: limit - page.length,
        ),
      );
      skip = 0;
    }
    // Last, entries whose category the provider left out of its list.
    if (page.length < limit) {
      page.addAll([
        for (final r in db.select(
          '$itemSelect WHERE i.source_id = ? AND i.kind = ?'
          '${includeHidden ? '' : ' AND $visibleItem'} '
          'AND NOT EXISTS (SELECT 1 FROM categories c '
          'WHERE c.source_id = i.source_id AND c.kind = i.kind '
          'AND c.external_id = i.category_external_id) '
          'ORDER BY $itemOrder LIMIT ? OFFSET ?',
          [sourceId, kind.name, limit - page.length, skip],
        ))
          CatalogItem.fromRow(r),
      ]);
    }
    return page;
  }

  List<CatalogItem> _categoryItems(
    int sourceId,
    ContentKind kind,
    String categoryId, {
    required bool includeHidden,
    required int offset,
    required int limit,
  }) => [
    for (final r in db.select(
      '$itemSelect WHERE i.source_id = ? AND i.kind = ?'
      ' AND i.category_external_id = ?'
      '${includeHidden ? '' : ' AND $visibleItem'} '
      'ORDER BY $itemOrder LIMIT ? OFFSET ?',
      [sourceId, kind.name, categoryId, limit, offset],
    ))
      CatalogItem.fromRow(r),
  ];

  CatalogItem? item(int id) {
    final rows = db.select('$itemSelect WHERE i.id = ?', [id]);
    return rows.isEmpty ? null : CatalogItem.fromRow(rows.first);
  }
}

/// "[FR]  FAMILLE" as "[FR] FAMILLE": providers' stray spaces.
String _spaces(String name) => name.replaceAll(_runOfSpaces, ' ').trim();
final _runOfSpaces = RegExp(r'\s{2,}');
