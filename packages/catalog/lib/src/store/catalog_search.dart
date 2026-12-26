import 'package:sqlite3/sqlite3.dart';

import '../model.dart';
import '../parsing/language_table.dart';
import '../parsing/normalize.dart';
import 'catalog_browse.dart';
import 'catalog_store.dart';

/// One playable version of a search result (a language, a quality…).
class SearchVersion {
  const SearchVersion({
    required this.itemId,
    required this.sourceId,
    required this.rawName,
    required this.audio,
    required this.subtitles,
    required this.quality,
    this.categoryName,
  });

  final int itemId;
  final int sourceId;
  final String rawName;
  final Set<String> audio;
  final Set<String> subtitles;
  final Set<String> quality;
  final String? categoryName;
}

/// One work (film, series, channel), with all its versions grouped together
/// whatever the category or platform they come from.
class SearchResult {
  SearchResult({
    required this.groupKey,
    required this.kind,
    required this.title,
    this.year,
    this.logo,
  });

  final String groupKey;
  final ContentKind kind;
  final String title;
  final int? year;
  String? logo;

  /// Original title, once TMDB knows the work.
  String? originalTitle;
  final versions = <SearchVersion>[];

  /// Every audio language available across versions.
  Set<String> get languages => {for (final v in versions) ...v.audio};

  /// Every subtitle language available across versions.
  Set<String> get subtitleLanguages => {
    for (final v in versions) ...v.subtitles,
  };

  bool hasAnyLanguage(Set<String> wanted) => versions.any(
    (v) =>
        v.audio.any(wanted.contains) ||
        v.subtitles.any(wanted.contains) ||
        v.audio.contains(multiLanguage),
  );

  @override
  String toString() =>
      '$title${year == null ? '' : ' ($year)'} [${kind.name}] '
      'audio=${languages.join(',')} subs=${subtitleLanguages.join(',')} '
      'versions=${versions.length}';
}

extension CatalogSearch on CatalogStore {
  /// Searches titles in every source and category. Results are grouped by
  /// work; [languages] keeps only works available in one of them (MULTI
  /// versions always match); [preferredLanguages] come first.
  List<SearchResult> search(
    String query, {
    Set<ContentKind>? kinds,
    Set<String>? languages,
    List<String> preferredLanguages = const [],
    int limit = 50,
  }) {
    final words = foldDiacritics(query)
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .toList();
    if (words.isEmpty) return [];

    final kindFilter = kinds == null || kinds.isEmpty
        ? ''
        : ' AND i.kind IN (${List.filled(kinds.length, '?').join(',')})';
    final kindArgs = [for (final k in kinds ?? <ContentKind>{}) k.name];
    const columns = '''
      i.id, i.source_id, i.kind, i.raw_name,
      COALESCE(ie.name, i.title) AS title, i.year, i.audio,
      i.subtitles, i.quality, i.logo, i.group_key,
      COALESCE(ce.name, c.name) AS category_name, ie.name AS edited_name,
      m.tmdb_id, m.poster, m.title AS tmdb_title,
      CASE WHEN m.original_language IS NOT NULL
        AND m.original_language NOT IN ('fr', 'en')
        AND COALESCE(m.english_title, '') <> ''
        THEN m.english_title ELSE m.original_title END AS original_title
    ''';
    const join =
        '''
      LEFT JOIN categories c ON c.source_id = i.source_id AND c.kind = i.kind
        AND c.external_id = i.category_external_id
      LEFT JOIN tmdb_matches m ON m.group_key = i.group_key
      $editJoins
    ''';

    // The trigram index needs at least 3 characters per word; shorter words
    // are checked afterwards on the title.
    final long = words.where((w) => w.length >= 3).toList();
    final short = words.where((w) => w.length < 3).toList();
    final rowLimit = limit * 40;
    final rows = long.isNotEmpty
        ? db.select(
            'SELECT $columns FROM items_fts f JOIN items i ON i.id = f.rowid '
            '$join WHERE items_fts MATCH ? AND $visibleItem$kindFilter '
            'ORDER BY f.rank LIMIT $rowLimit',
            [
              long.map((w) => '"${w.replaceAll('"', '""')}"').join(' AND '),
              ...kindArgs,
            ],
          )
        : db.select(
            'SELECT $columns FROM items i $join '
            'WHERE i.title LIKE ? ESCAPE \'\\\' AND $visibleItem$kindFilter '
            'ORDER BY length(i.title) LIMIT $rowLimit',
            ['${_escapeLike(query.trim())}%', ...kindArgs],
          );

    // Titles TMDB recognised as one work are one result.
    String tmdbKey(Row r) =>
        '${r['kind'] == 'movie' ? 'movie' : 'series'}:tmdb:${r['tmdb_id']}';

    final groups = <String, SearchResult>{};
    // Works found by their TMDB title only: key, TMDB id.
    final byTitle = <String, int>{};
    final seen = <int>{};
    void add(Row r) {
      if (!seen.add(r['id'] as int)) return;
      final key = r['tmdb_id'] == null ? r['group_key'] as String : tmdbKey(r);
      final result = groups.putIfAbsent(
        key,
        () => SearchResult(
          groupKey: key,
          kind: ContentKind.byName(r['kind'] as String),
          title: byTitle.containsKey(key) && r['edited_name'] == null
              ? (r['tmdb_title'] ?? r['title']) as String
              : r['title'] as String,
          year: r['year'] as int?,
        ),
      );
      final poster = r['poster'] as String?;
      result.logo ??= poster != null
          ? '${TmdbInfo.imageBase}/w185$poster'
          : r['logo'] as String?;
      result.originalTitle ??= r['edited_name'] != null
          ? r['title'] as String
          : r['original_title'] as String?;
      result.versions.add(
        SearchVersion(
          itemId: r['id'] as int,
          sourceId: r['source_id'] as int,
          rawName: r['raw_name'] as String,
          audio: _split(r['audio'] as String),
          subtitles: _split(r['subtitles'] as String),
          quality: _split(r['quality'] as String),
          categoryName: r['category_name'] as String?,
        ),
      );
    }

    for (final r in rows) {
      if (short.isNotEmpty) {
        final folded = foldDiacritics(r['title'] as String);
        if (!short.every(folded.contains)) continue;
      }
      add(r);
    }

    // The playlist may name a work in another language than the app shows.
    final start = foldDiacritics(query.trim());
    if (long.isNotEmpty) {
      byTitle.addAll(
        _worksByTitle(words, start, except: groups.keys.toSet(), limit: limit),
      );
    }

    // A work found by one of its titles brings its versions under other
    // titles ("god" finds The Godfather, Le Parrain and Der Pate).
    final tmdbIds = {
      for (final r in rows) ?r['tmdb_id'] as int?,
      ...byTitle.values,
    };
    if (tmdbIds.isNotEmpty) {
      for (final r in db.select(
        'SELECT $columns FROM items i $join '
        'WHERE m.tmdb_id IN (${List.filled(tmdbIds.length, '?').join(',')})'
        ' AND $visibleItem'
        " AND i.kind IN ('movie', 'series')$kindFilter",
        [...tmdbIds, ...kindArgs],
      )) {
        final key = tmdbKey(r);
        if (groups.containsKey(key) || byTitle.containsKey(key)) add(r);
      }
    }

    var results = groups.values.toList();
    if (languages != null && languages.isNotEmpty) {
      results = results.where((g) => g.hasAnyLanguage(languages)).toList();
    }
    // Titles that begin with the search first ("dune": Dune (1984), even
    // without a version in the user's language, before Planet Dune); then
    // the user's languages; the index's relevance order inside each part.
    bool begins(SearchResult g) =>
        foldDiacritics(g.title).startsWith(start) ||
        foldDiacritics(g.originalTitle ?? '').startsWith(start);
    final preferred = preferredLanguages.toSet();
    int rank(SearchResult g) =>
        (begins(g) ? 0 : 2) +
        (preferred.isEmpty || g.hasAnyLanguage(preferred) ? 0 : 1);
    final ranks = {for (final g in results) g: rank(g)};
    results = [
      for (var r = 0; r < 4; r++) ...results.where((g) => ranks[g] == r),
    ];
    return results.take(limit).toList();
  }

  /// The works whose TMDB title has all [words] (without accents), those
  /// beginning with [start] first: their key (`movie:tmdb:238`) and TMDB id.
  Map<String, int> _worksByTitle(
    List<String> words,
    String start, {
    required Set<String> except,
    required int limit,
  }) {
    // « co » is in « cœur », which its pattern does not see: short words are
    // checked on the title only.
    final long = words.where((w) => w.length >= 3);
    final beginning = <String, int>{};
    final others = <String, int>{};
    for (final r in db.select(
      'SELECT group_key, tmdb_id, title FROM tmdb_matches '
      "WHERE tmdb_id IS NOT NULL${' AND title GLOB ?' * long.length}",
      [for (final w in long) foldedGlob(w)],
    )) {
      final title = foldDiacritics(r['title'] as String);
      if (!words.every(title.contains)) continue;
      final id = r['tmdb_id'] as int;
      final kind = (r['group_key'] as String).split(':').first;
      final key = '$kind:tmdb:$id';
      if (except.contains(key)) continue;
      (title.startsWith(start) ? beginning : others)[key] = id;
    }
    return Map.fromEntries(
      [...beginning.entries, ...others.entries].take(limit),
    );
  }

  static Set<String> _split(String s) =>
      s.isEmpty ? const {} : s.split(',').toSet();

  static String _escapeLike(String s) =>
      s.replaceAll('\\', '\\\\').replaceAll('%', '\\%').replaceAll('_', '\\_');
}
