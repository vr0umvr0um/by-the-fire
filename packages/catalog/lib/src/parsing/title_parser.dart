import 'language_table.dart';
import 'normalize.dart';

/// Where the detected language comes from, from most to least reliable.
enum LanguageSource {
  /// A tag in the title itself: "FR - …", "[VOSTFR]", a flag…
  title,

  /// The category name: "FR | FILMS", "ARABIC SERIES"…
  category,

  /// The writing system of the title (Arabic, Cyrillic, Hangul…).
  script,

  /// Nothing found.
  none,
}

/// A raw IPTV name split into a clean title and its tags.
class ParsedTitle {
  const ParsedTitle({
    required this.title,
    this.year,
    this.audio = const {},
    this.subtitles = const {},
    this.quality = const {},
    this.platform,
    this.season,
    this.episode,
    this.original = false,
    this.languageSource = LanguageSource.none,
  });

  /// Clean title, without language, quality or platform tags.
  final String title;
  final int? year;

  /// Audio languages (ISO 639-1); [multiLanguage] for MULTI releases.
  final Set<String> audio;

  /// Subtitle languages (ISO 639-1), e.g. `{'fr'}` for VOSTFR.
  final Set<String> subtitles;

  /// Canonical quality labels: 4K, FHD, HD, SD, HEVC, HDR…
  final Set<String> quality;

  /// Streaming platform label found in the name (NETFLIX, DISNEY+…).
  final String? platform;
  final int? season;
  final int? episode;

  /// True for an original-version tag (VO) without a known language.
  final bool original;
  final LanguageSource languageSource;

  bool get hasLanguage => audio.isNotEmpty || subtitles.isNotEmpty;

  /// Same result with [year] filled in when the name had none (Xtream gives
  /// a release date for series).
  ParsedTitle withFallbackYear(int? fallback) =>
      year != null || fallback == null
      ? this
      : ParsedTitle(
          title: title,
          year: fallback,
          audio: audio,
          subtitles: subtitles,
          quality: quality,
          platform: platform,
          season: season,
          episode: episode,
          original: original,
          languageSource: languageSource,
        );

  @override
  String toString() =>
      'ParsedTitle($title, year: $year, audio: $audio, subs: $subtitles, '
      'quality: $quality, platform: $platform, S$season E$episode, '
      'source: ${languageSource.name})';
}

/// Platform labels that providers put in front of titles.
const Set<String> platformTags = {
  'NETFLIX',
  'NF',
  'AMAZON',
  'AMZ',
  'PRIME',
  'DSNP',
  'DISNEY',
  'DISNEY+',
  'HBO',
  'HBOMAX',
  'HULU',
  'ATVP',
  'APPLETV',
  'APPLETV+',
  'PARAMOUNT+',
  'CANAL+',
  'MYCANAL',
  'CRUNCHYROLL',
  'STARZ',
  'SHOWTIME',
  'PEACOCK',
};

/// Parses IPTV names. Create one per import and reuse it: category results
/// are cached.
class TitleParser {
  /// [customTags] are user rules, e.g. `{'TRK': 'tr'}`: tag → ISO code.
  TitleParser({Map<String, String> customTags = const {}, int? currentYear})
    : _custom = {
        for (final e in customTags.entries) e.key.toUpperCase(): e.value,
      },
      _maxYear = (currentYear ?? DateTime.now().year) + 1;

  /// Bump when the built-in rules change, so that every entry is parsed
  /// again on the next refresh.
  static const rulesVersion = 6;

  final Map<String, String> _custom;
  final int _maxYear;

  /// Identifies the rules in use (built-in version and user rules). Part of
  /// each entry's change hash.
  String get signature {
    final keys = _custom.keys.toList()..sort();
    return 'v$rulesVersion;${keys.map((k) => '$k=${_custom[k]}').join(',')}';
  }

  final Map<String, ({Set<String> audio, Set<String> subtitles})>
  _categoryCache = {};

  static final _flag = RegExp(r'[\u{1F1E6}-\u{1F1FF}]{2}', unicode: true);
  static final _bracketGroup = RegExp(
    r'[\[\(\{]\s*([^\[\]\(\)\{\}]{1,40}?)\s*[\]\)\}]',
  );
  static final _pipeGroup = RegExp(r'\|\s*([^|]{1,24}?)\s*\|');
  static final _prefix = RegExp(
    r'^\s*([^\s:|•▎★»\-–—][^:|•▎★»–—]{0,24}?)\s*'
    r'(:|\||\s[-–—]+\s|[-–—]+\s|•|▎|★|»)\s*',
  );
  static final _providerCode = RegExp(r'^[A-Z0-9]{2,5}$');
  static final _episode = RegExp(
    r'\bS(\d{1,2})\s?E(\d{1,4})\b',
    caseSensitive: false,
  );
  static final _tokenSplit = RegExp(r'[\s/,&_\-]+');
  static final _categorySplit = RegExp(r'[^\p{L}\p{N}+]+', unicode: true);
  static final _spaces = RegExp(r'\s+');
  static final _edgeJunk = RegExp(r'^[\s\-–—:|•.,]+|[\s\-–—:|•.,]+$');
  static final _year = RegExp(r'^(19|20)\d\d$');
  static final _twentyFourSeven = RegExp(r'\b24/7\b');
  static final _hdot = RegExp(r'\bH\.(26[45])\b', caseSensitive: false);

  /// "MULTI-SUB", "MULTI SUBS", "MULTI-AUDIO", "MULTI-LANG": one word each.
  /// Common misspellings too: "MUTLI-SUB", "MULIT-SUB", "MULTI-UB".
  static final _multi = RegExp(
    r'\bMU(?:LTII?|TLI|LIT|LT)[\s\-_]*(SUBS?|UB|AUDIO|LANG|LANGUES?)\b',
    caseSensitive: false,
  );

  /// Parses an item [name]. [category] is used when the name has no
  /// language tag.
  ParsedTitle parse(String name, {String? category}) {
    final acc = _Accumulator();
    var s = name
        .replaceAllMapped(_hdot, (m) => 'H${m[1]}')
        .replaceAll(_twentyFourSeven, '247')
        .replaceAllMapped(
          _multi,
          (m) => m[1]!.toUpperCase().contains('UB') ? 'MULTISUB' : 'MULTI',
        )
        .trim();

    // 1. Flags anywhere.
    s = s.replaceAllMapped(_flag, (m) {
      final lang = flagCountries[_flagToCountry(m[0]!)];
      if (lang != null) acc.audio.add(lang);
      return ' ';
    });

    // 2. Bracket and pipe groups made only of tags: "[VOSTFR]", "|FR|".
    // "IN| TELUGU| Title": the language named says more than the country
    // code before it (India is not only Hindi).
    String? countryOnly;
    for (final group in [_bracketGroup, _pipeGroup]) {
      s = s.replaceAllMapped(group, (m) {
        final tags = _allTags(m[1]!);
        if (tags == null) return m[0]!;
        tags.forEach(acc.apply);
        // The code before stays a prefix of its own.
        final before = m.input.substring(0, m.start).trim();
        if (group != _pipeGroup || !_providerCode.hasMatch(before)) return ' ';
        if (tags.any((t) => t is _Lang)) countryOnly = before;
        return '| ';
      });
    }

    // 3. Leading prefixes: "FR - ", "4K-FR | ", "NETFLIX: ".
    for (var i = 0; i < 4; i++) {
      final m = _prefix.firstMatch(s);
      if (m == null) break;
      final tags = _allTags(m[1]!) ?? _providerLabel(m[1]!, m[2]!);
      if (tags == null) break;
      if (m[1]!.trim() != countryOnly) tags.forEach(acc.apply);
      s = s.substring(m.end);
    }

    // 4. Episode marker: "Show S01E02 …" → title "Show".
    final ep = _episode.firstMatch(s);
    if (ep != null) {
      acc.season = int.parse(ep[1]!);
      acc.episode = int.parse(ep[2]!);
      final before = s.substring(0, ep.start).replaceAll(_edgeJunk, '');
      if (before.isNotEmpty) s = before;
    }

    // 5. Trailing tags: "… 2019 VOSTFR 4K".
    var tokens = s.trim().split(_spaces);
    final allCaps = s.toUpperCase() == s;
    while (tokens.length > 1) {
      final last = tokens.last;
      if (RegExp(r'^[\-–—:|•]+$').hasMatch(last)) {
        tokens = tokens.sublist(0, tokens.length - 1);
        continue;
      }
      final tag = _classify(last);
      final allowed = switch (tag) {
        null => false,
        _Year() => acc.year == null,
        _Quality() || _Release() || _Original() => true,
        _Platform() || _Noise() => false,
        // Language words at the end only for mixed-case titles, so that
        // "THE ITALIAN" stays a title.
        _Lang(:final short) => !short && !allCaps && last == last.toUpperCase(),
      };
      if (!allowed) break;
      acc.apply(tag!);
      tokens = tokens.sublist(0, tokens.length - 1);
    }
    s = tokens.join(' ');

    // 6. Clean up.
    var title = s.replaceAll(_spaces, ' ').replaceAll(_edgeJunk, '').trim();
    if (title.isEmpty) title = name.trim();

    var source = acc.hasLanguage ? LanguageSource.title : LanguageSource.none;
    if (!acc.hasLanguage && category != null) {
      final fromCategory = _categoryLanguages(category);
      if (fromCategory.audio.isNotEmpty || fromCategory.subtitles.isNotEmpty) {
        acc.audio.addAll(fromCategory.audio);
        acc.subtitles.addAll(fromCategory.subtitles);
        source = LanguageSource.category;
      }
    }
    if (!acc.hasLanguage) {
      final fromScript = languageOfScript(title);
      if (fromScript != null) {
        acc.audio.add(fromScript);
        source = LanguageSource.script;
      }
    }

    return ParsedTitle(
      title: title,
      year: acc.year,
      audio: acc.audio,
      subtitles: acc.subtitles,
      quality: acc.quality,
      platform: acc.platform,
      season: acc.season,
      episode: acc.episode,
      original: acc.original,
      languageSource: source,
    );
  }

  /// Languages named in a category, audio and subtitles together:
  /// "FR | FILMS" → {fr}, "VOSTFR" → {fr}.
  Set<String> languagesOfCategory(String name) {
    final l = _categoryLanguages(name);
    return {...l.audio, ...l.subtitles};
  }

  /// Audio and subtitle languages named in a category. Cached.
  ({Set<String> audio, Set<String> subtitles}) _categoryLanguages(
    String name,
  ) => _categoryCache.putIfAbsent(name, () {
    final found = <String>{};
    final subtitles = <String>{};
    for (final m in _flag.allMatches(name)) {
      final lang = flagCountries[_flagToCountry(m[0]!)];
      if (lang != null) found.add(lang);
    }
    final tokens = name
        .split(_categorySplit)
        .where((t) => t.isNotEmpty)
        .toList();
    for (var i = 0; i < tokens.length; i++) {
      final tag = _classify(tokens[i]);
      switch (tag) {
        case _Lang(:final code, :final short):
          // Short codes only at the edges ("FR | FILMS", "FILMS EN"),
          // so that "IN CINEMA" is not Hindi; also right after a region
          // prefix ("AM | USA SPORTS").
          if (!short ||
              i == 0 ||
              i == tokens.length - 1 ||
              tokens.length <= 2 ||
              regionTags.contains(tokens[i - 1].toUpperCase())) {
            found.add(code);
          }
        case _Release(:final tag) when tag.language != null:
          (tag.kind == ReleaseTagKind.subtitles ? subtitles : found).add(
            tag.language!,
          );
        default:
          break;
      }
    }
    return (audio: found, subtitles: subtitles);
  });

  /// Language guessed from the writing system, when most letters use one
  /// non-Latin script.
  static String? languageOfScript(String text) {
    final counts = <String, int>{};
    var letters = 0;
    var kana = false;
    for (final rune in text.runes) {
      final lang = _scriptOf(rune);
      if (lang == null) {
        if (_isLatinLetter(rune)) letters++;
        continue;
      }
      letters++;
      if (lang == 'ja') kana = true;
      counts[lang] = (counts[lang] ?? 0) + 1;
    }
    if (counts.isEmpty || letters == 0) return null;
    // Han characters are shared by Chinese and Japanese.
    if (kana && counts.containsKey('zh')) {
      counts['ja'] = counts['ja']! + counts.remove('zh')!;
    }
    final best = counts.entries.reduce((a, b) => a.value >= b.value ? a : b);
    return best.value * 2 > letters ? best.key : null;
  }

  /// "CH| …", "SC| …", "OL-AL| …": short upper-case codes before a pipe
  /// are provider labels, never part of a title. Known tags among them are
  /// kept; unknown codes are dropped without a language.
  List<_Tag>? _providerLabel(String text, String separator) {
    if (separator != '|') return null;
    final tokens = text.split(_tokenSplit).where((t) => t.isNotEmpty);
    if (tokens.isEmpty || !tokens.every(_providerCode.hasMatch)) return null;
    return [for (final t in tokens) _classify(t) ?? const _Noise()];
  }

  /// Every token of [text] is a tag → the tags; otherwise null.
  List<_Tag>? _allTags(String text) {
    final tokens = text.split(_tokenSplit).where((t) => t.isNotEmpty);
    if (tokens.isEmpty) return null;
    final tags = <_Tag>[];
    for (final token in tokens) {
      final tag = _classify(token);
      if (tag == null) return null;
      tags.add(tag);
    }
    return tags;
  }

  _Tag? _classify(String token) {
    final upper = token.toUpperCase();
    final isUpper = token == upper;
    final custom = _custom[upper];
    if (custom != null && (isUpper || upper.length >= 4)) {
      return _Lang(custom, short: upper.length <= 3);
    }
    final release = releaseTags[upper];
    if (release != null && (isUpper || upper.length >= 4)) {
      return release.kind == ReleaseTagKind.original
          ? const _Original()
          : _Release(release);
    }
    final quality = qualityTags[upper];
    if (quality != null &&
        (isUpper || upper.length >= 3 || _startsWithDigit(upper))) {
      return _Quality(quality);
    }
    if (_year.hasMatch(token)) {
      final year = int.parse(token);
      return year <= _maxYear ? _Year(year) : null;
    }
    if (platformTags.contains(upper) && (isUpper || upper.length >= 4)) {
      return _Platform(upper);
    }
    if (isUpper && noiseTags.contains(upper)) return const _Noise();
    if (anyCaseNoiseTags.contains(upper)) return const _Noise();
    final word = languageWords[upper];
    if (word != null) return _Lang(word, short: false);
    if (isUpper && upper.length <= 3) {
      final code = languageCodes[upper];
      if (code != null) return _Lang(code, short: true);
    }
    return null;
  }

  static bool _startsWithDigit(String s) =>
      s.isNotEmpty && s.codeUnitAt(0) >= 0x30 && s.codeUnitAt(0) <= 0x39;

  static String _flagToCountry(String flag) =>
      String.fromCharCodes(flag.runes.map((r) => r - 0x1F1E6 + 0x41));

  static bool _isLatinLetter(int r) =>
      (r >= 0x41 && r <= 0x5A) ||
      (r >= 0x61 && r <= 0x7A) ||
      (r >= 0xC0 && r <= 0x24F);

  static String? _scriptOf(int r) {
    if (r >= 0x0600 && r <= 0x06FF) return 'ar';
    if (r >= 0x0400 && r <= 0x04FF) return 'ru';
    if (r >= 0x0370 && r <= 0x03FF) return 'el';
    if (r >= 0x0590 && r <= 0x05FF) return 'he';
    if (r >= 0x0900 && r <= 0x097F) return 'hi';
    if (r >= 0x0980 && r <= 0x09FF) return 'bn';
    if (r >= 0x0B80 && r <= 0x0BFF) return 'ta';
    if (r >= 0x0E00 && r <= 0x0E7F) return 'th';
    if ((r >= 0xAC00 && r <= 0xD7AF) || (r >= 0x1100 && r <= 0x11FF)) {
      return 'ko';
    }
    if (r >= 0x3040 && r <= 0x30FF) return 'ja';
    if (r >= 0x4E00 && r <= 0x9FFF) return 'zh';
    return null;
  }
}

/// Key that groups versions of the same work: same normalised title and
/// year, or same TMDB id when known.
String groupKeyFor({
  required String kind,
  required String title,
  int? year,
  int? tmdbId,
}) {
  if (tmdbId != null && tmdbId > 0) return '$kind:tmdb:$tmdbId';
  return '$kind:${normalizeTitle(title)}:${year ?? ''}';
}

class _Accumulator {
  final audio = <String>{};
  final subtitles = <String>{};
  final quality = <String>{};
  int? year;
  String? platform;
  int? season;
  int? episode;
  bool original = false;

  bool get hasLanguage => audio.isNotEmpty || subtitles.isNotEmpty;

  void apply(_Tag tag) {
    switch (tag) {
      case _Lang(:final code):
        audio.add(code);
      case _Release(:final tag):
        if (tag.kind == ReleaseTagKind.subtitles) {
          subtitles.add(tag.language!);
        } else {
          audio.add(tag.language!);
        }
      case _Original():
        original = true;
      case _Quality(:final label):
        quality.add(label);
      case _Year(:final value):
        year ??= value;
      case _Platform(:final name):
        platform ??= name;
      case _Noise():
        break;
    }
  }
}

sealed class _Tag {
  const _Tag();
}

class _Lang extends _Tag {
  const _Lang(this.code, {required this.short});
  final String code;
  final bool short;
}

class _Release extends _Tag {
  const _Release(this.tag);
  final ReleaseTag tag;
}

class _Original extends _Tag {
  const _Original();
}

class _Quality extends _Tag {
  const _Quality(this.label);
  final String label;
}

class _Year extends _Tag {
  const _Year(this.value);
  final int value;
}

class _Platform extends _Tag {
  const _Platform(this.name);
  final String name;
}

class _Noise extends _Tag {
  const _Noise();
}

final _separator = RegExp(
  // Three symbols or more at both ends, the same or not: "✦●✦ UEFA ✦●✦".
  r'^\s*[^\p{L}\p{N}\s]{3,}.*?[^\p{L}\p{N}\s]{3,}\s*$',
  unicode: true,
);
final _adultCategory = RegExp(
  r'(^|[^\p{L}])(XXX?|ADULTS?|FOR ADULTS?|18\s?\+|\+\s?18|PORN\w*|EROTI[CK]\w*)'
  r'($|[^\p{L}])',
  unicode: true,
  caseSensitive: false,
);

final _accountInfo = RegExp(
  r'^\s*(account|subscription)\s+info(rmation)?\s*$',
  caseSensitive: false,
);

/// A heading the provider slips among the channels: "✦✦✦ REPLAYS ✦✦✦",
/// "##### FRANCE #####", or its "Account Information" entry. Not a channel.
bool isSeparatorName(String name) =>
    _separator.hasMatch(name) || _accountInfo.hasMatch(name);

/// A category for adults only: hidden until the user shows it.
bool isAdultCategory(String name) => _adultCategory.hasMatch(name);
