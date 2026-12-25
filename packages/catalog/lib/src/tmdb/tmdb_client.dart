import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../util/lenient.dart';
import 'tmdb_show.dart';

enum TmdbKind { movie, tv }

/// What the statistics need of a work, and its poster.
class TmdbFacts {
  const TmdbFacts({
    this.runtime,
    this.genres = const [],
    this.poster,
    this.cast = const [],
  });

  /// Minutes (of an episode, for a series).
  final int? runtime;
  final List<String> genres;

  /// TMDB poster path (`/abc.jpg`).
  final String? poster;

  /// The first actors billed, for « Acteurs les plus vus ».
  final List<TmdbCastMember> cast;
}

/// A search result or a detail, reduced to what the catalog keeps.
class TmdbCandidate {
  const TmdbCandidate({
    required this.id,
    required this.title,
    required this.originalTitle,
    this.year,
    this.released,
    this.poster,
    this.backdrop,
    this.overview,
    this.rating,
    this.popularity = 0,
    this.originalLanguage,
    this.englishTitle,
    this.genreIds = const [],
  });

  factory TmdbCandidate.fromJson(TmdbKind kind, Map<String, Object?> j) {
    final movie = kind == TmdbKind.movie;
    final title = asString(movie ? j['title'] : j['name']) ?? '';
    final date = asString(movie ? j['release_date'] : j['first_air_date']);
    String? text(Object? v) {
      final s = asString(v)?.trim();
      return s == null || s.isEmpty ? null : s;
    }

    return TmdbCandidate(
      id: asInt(j['id']) ?? 0,
      title: title,
      originalTitle:
          asString(movie ? j['original_title'] : j['original_name']) ?? title,
      year: date != null && date.length >= 4
          ? int.tryParse(date.substring(0, 4))
          : null,
      released: date == null ? null : DateTime.tryParse(date),
      poster: text(j['poster_path']),
      backdrop: text(j['backdrop_path']),
      overview: text(j['overview']),
      rating: asDouble(j['vote_average']),
      popularity: asDouble(j['popularity']) ?? 0,
      originalLanguage: text(j['original_language']),
      genreIds: [
        for (final g in (j['genre_ids'] as List? ?? const [])) ?asInt(g),
        for (final g in (j['genres'] as List? ?? const []))
          if (g is Map) ?asInt(g['id']),
      ],
    );
  }

  /// TMDB genres.
  final List<int> genreIds;

  /// Language the work was made in (ISO 639-1), e.g. `ja`.
  final String? originalLanguage;

  /// English title, looked up when the work is neither French nor English.
  final String? englishTitle;

  /// Whether the original title is shown as is (French or English work).
  bool get originalIsReadable => isReadableLanguage(originalLanguage);

  TmdbCandidate withEnglishTitle(String? title) => TmdbCandidate(
    id: id,
    title: this.title,
    originalTitle: originalTitle,
    year: year,
    released: released,
    poster: poster,
    backdrop: backdrop,
    overview: overview,
    rating: rating,
    popularity: popularity,
    originalLanguage: originalLanguage,
    englishTitle: title,
    genreIds: genreIds,
  );

  final int id;
  final String title;
  final String originalTitle;
  final int? year;

  /// Release day (movie) or first air day (series), as TMDB gives it.
  final DateTime? released;
  final String? poster;
  final String? backdrop;
  final String? overview;
  final double? rating;
  final double popularity;
}

class TmdbCastMember {
  const TmdbCastMember({
    required this.name,
    this.id,
    this.character,
    this.photo,
  });

  /// TMDB person id: opens the person's films and series.
  final int? id;
  final String name;
  final String? character;

  /// TMDB profile path (`/abc.jpg`).
  final String? photo;
}

/// What the sheet of a work shows besides its summary.
class TmdbSheet {
  const TmdbSheet({
    this.backdrop,
    this.genres = const [],
    this.runtime,
    this.cast = const [],
    this.trailer,
    this.voteAverage,
    this.voteCount,
    this.released,
    this.makers = const [],
    this.networks = const [],
    this.collection,
    this.certification,
  });

  /// [country]: whose age rating is shown (the American one otherwise).
  factory TmdbSheet.fromJson(
    TmdbKind kind,
    Map<String, Object?> j, {
    String country = 'FR',
  }) {
    final runtimes = j['episode_run_time'];
    final runtime = kind == TmdbKind.movie
        ? asInt(j['runtime'])
        : runtimes is List && runtimes.isNotEmpty
        ? asInt(runtimes.first)
        : null;
    final credits = j['credits'];
    final videos = j['videos'];
    final clips = [
      if (videos is Map)
        for (final v in (videos['results'] as List? ?? const []))
          if (v is Map && v['site'] == 'YouTube' && asString(v['key']) != null)
            v,
    ];
    // An official trailer first, then any trailer, then a teaser.
    int rank(Map<Object?, Object?> v) =>
        (v['type'] == 'Trailer'
            ? 0
            : v['type'] == 'Teaser'
            ? 2
            : 4) +
        (v['official'] == true ? 0 : 1);
    clips.sort((a, b) => rank(a).compareTo(rank(b)));
    final trailer = clips.isEmpty || rank(clips.first) >= 4
        ? null
        : asString(clips.first['key']);
    TmdbCastMember? person(Object? c) => c is Map && asString(c['name']) != null
        ? TmdbCastMember(
            id: asInt(c['id']),
            name: asString(c['name'])!,
            photo: asString(c['profile_path']),
          )
        : null;
    final makers = kind == TmdbKind.movie
        ? [
            if (credits is Map)
              for (final c in (credits['crew'] as List? ?? const []))
                if (c is Map && c['job'] == 'Director') ?person(c),
          ]
        : [for (final c in (j['created_by'] as List? ?? const [])) ?person(c)];
    // Age rating: the country's, else the American one.
    String? ratingOf(String country) {
      final results = switch (j[kind == TmdbKind.movie
          ? 'release_dates'
          : 'content_ratings']) {
        {'results': final List r} => r,
        _ => const [],
      };
      for (final r in results) {
        if (r is! Map || r['iso_3166_1'] != country) continue;
        if (kind == TmdbKind.tv) return asString(r['rating']);
        for (final d in (r['release_dates'] as List? ?? const [])) {
          if (d is Map && (asString(d['certification']) ?? '').isNotEmpty) {
            return asString(d['certification']);
          }
        }
      }
      return null;
    }

    final votes = asInt(j['vote_count']);
    final date = asString(
      j[kind == TmdbKind.movie ? 'release_date' : 'first_air_date'],
    );
    return TmdbSheet(
      voteAverage: votes == null || votes == 0
          ? null
          : (j['vote_average'] as num?)?.toDouble(),
      voteCount: votes == null || votes == 0 ? null : votes,
      released: date == null ? null : DateTime.tryParse(date),
      makers: makers,
      networks: [
        for (final n in (j['networks'] as List? ?? const []))
          if (n is Map) ?asString(n['name']),
      ],
      collection: switch (j['belongs_to_collection']) {
        {'id': final int id, 'name': final String name} => (id: id, name: name),
        _ => null,
      },
      certification: ratingOf(country) ?? ratingOf('US'),
      backdrop: asString(j['backdrop_path']),
      genres: [
        for (final g in (j['genres'] as List? ?? const []))
          if (g case {'name': final String name}) frenchGenre(name),
      ],
      runtime: runtime == null || runtime <= 0 ? null : runtime,
      cast: [
        if (credits is Map)
          for (final c in (credits['cast'] as List? ?? const []).take(12))
            if (c is Map && asString(c['name']) != null)
              TmdbCastMember(
                id: asInt(c['id']),
                name: asString(c['name'])!,
                character: asString(c['character']),
                photo: asString(c['profile_path']),
              ),
      ],
      trailer: trailer,
    );
  }

  final String? backdrop;
  final List<String> genres;

  /// Minutes (of an episode, for a series).
  final int? runtime;
  final List<TmdbCastMember> cast;

  /// YouTube key of the trailer.
  final String? trailer;

  /// TMDB's average out of 10 and its number of votes; null without votes.
  final double? voteAverage;
  final int? voteCount;

  /// Release day of a movie, first air day of a series.
  final DateTime? released;

  /// Directors of a movie, creators of a series.
  final List<TmdbCastMember> makers;

  /// Channels or platforms a series is made for.
  final List<String> networks;

  /// The saga a movie belongs to.
  final ({int id, String name})? collection;

  /// Age rating (« 12 », « TV-14 »).
  final String? certification;

  String? get backdropUrl =>
      backdrop == null ? null : 'https://image.tmdb.org/t/p/w780$backdrop';

  Uri? get trailerUrl => trailer == null
      ? null
      : Uri.https('www.youtube.com', '/watch', {'v': trailer});
}

/// [name] in French: TMDB leaves some series genres in English.
String frenchGenre(String name) => switch (name) {
  'Kids' => 'Enfants',
  'Reality' => 'Téléréalité',
  'Soap' => 'Feuilleton',
  'War & Politics' => 'Guerre & Politique',
  'Action & Adventure' => 'Action & Aventure',
  'News' => 'Actualités',
  'Talk' => 'Talk-show',
  _ => name,
};

/// TMDB genres as kept in the catalog, `,28,12,`: each id between commas,
/// for `instr()`.
String genreIdsColumn(List<int> ids) => ',${ids.join(',')},';

/// Original titles shown as they are; others are shown in English.
bool isReadableLanguage(String? language) =>
    language == null || language == 'fr' || language == 'en';

/// Title shown under a poster: the original one for a French or English
/// work, else the English one (« Spirited Away », not « 千と千尋の神隠し »).
String? shownOriginalTitle(
  String? original,
  String? language,
  String? english,
) => !isReadableLanguage(language) && english != null && english.isNotEmpty
    ? english
    : original;

/// One episode as TMDB describes it. A name TMDB has not translated
/// ("Épisode 3") counts as none.
class TmdbEpisode {
  const TmdbEpisode({this.name, this.overview, this.still});

  factory TmdbEpisode.fromJson(Map<Object?, Object?> j) {
    String? text(Object? v) =>
        v is String && v.trim().isNotEmpty ? v.trim() : null;
    final name = text(j['name']);
    return TmdbEpisode(
      name: name == null || _generic.hasMatch(name) ? null : name,
      overview: text(j['overview']),
      still: text(j['still_path']),
    );
  }

  static final _generic = RegExp(
    r'^(?:[ée]pisod[eio]o?|folge|capitulo|cap[íi]tulo)\s*\d+$',
    caseSensitive: false,
  );

  final String? name;
  final String? overview;
  final String? still;

  String? get stillUrl => still == null ? null : '$_imageBase/w300$still';
}

const _imageBase = 'https://image.tmdb.org/t/p';

class TmdbException implements Exception {
  const TmdbException(this.message, {this.statusCode});
  final String message;
  final int? statusCode;

  bool get isAuthError => statusCode == 401;

  @override
  String toString() => 'TmdbException(${statusCode ?? '-'}): $message';
}

/// Minimal TMDB client (API v3). Accepts an API key or a read access
/// token; the key never appears in error messages.
class TmdbClient {
  TmdbClient(
    this.key, {
    HttpClient? httpClient,
    Uri? baseUrl,
    this.language = 'fr',
    this.retries = 3,
  }) : _http = httpClient ?? (HttpClient()..connectionTimeout = _timeout),
       _base = baseUrl ?? Uri.parse('https://api.themoviedb.org/3');

  static const _timeout = Duration(seconds: 15);

  final String key;

  /// Language of titles, summaries and posters (`fr`, `en`, `fr-FR`…).
  final String language;
  final int retries;
  final HttpClient _http;
  final Uri _base;

  /// Read access tokens (v4) are long JWTs; API keys are 32 hex chars.
  bool get _bearer => key.length > 40;

  /// Checks the key. Throws [TmdbException] (401) if TMDB refuses it.
  Future<void> check() => _get('/configuration');

  Future<List<TmdbCandidate>> search(
    TmdbKind kind,
    String query, {
    int? year,
    String? language,
  }) async {
    final json = await _get('/search/${kind.name}', {
      'query': query,
      'include_adult': 'false',
      'language': language ?? this.language,
      if (year != null)
        kind == TmdbKind.movie ? 'year' : 'first_air_date_year': '$year',
    });
    final results = json['results'];
    return [
      if (results is List)
        for (final r in results.whereType<Map<Object?, Object?>>())
          TmdbCandidate.fromJson(kind, r.cast()),
    ];
  }

  /// Adds the English title to a work that is neither French nor English
  /// (one more request, unless the client already speaks English).
  Future<TmdbCandidate> withEnglish(TmdbKind kind, TmdbCandidate c) async {
    if (c.originalIsReadable || c.englishTitle != null) return c;
    if (language.startsWith('en')) return c.withEnglishTitle(c.title);
    final english = await details(kind, c.id, language: 'en');
    return c.withEnglishTitle(english?.title);
  }

  Future<TmdbCandidate?> details(
    TmdbKind kind,
    int id, {
    String? language,
  }) async {
    try {
      final json = await _get('/${kind.name}/$id', {
        'language': language ?? this.language,
      });
      return TmdbCandidate.fromJson(kind, json);
    } on TmdbException catch (e) {
      if (e.statusCode == 404) return null;
      rethrow;
    }
  }

  /// Running time (of an episode, for a series) and genres; null when
  /// TMDB does not know the work.
  Future<TmdbFacts?> facts(TmdbKind kind, int id, {String? language}) async {
    try {
      // A series: the actors of every season, not only the last one's.
      final credits = kind == TmdbKind.movie ? 'credits' : 'aggregate_credits';
      final j = await _get('/${kind.name}/$id', {
        'language': language ?? this.language,
        'append_to_response': credits,
      });
      final cast = (j[credits] as Map?)?['cast'];
      final runtimes = j['episode_run_time'];
      final runtime = kind == TmdbKind.movie
          ? asInt(j['runtime'])
          : runtimes is List && runtimes.isNotEmpty
          ? asInt(runtimes.first)
          : null;
      return TmdbFacts(
        runtime: runtime == null || runtime <= 0 ? null : runtime,
        genres: [
          for (final g in (j['genres'] as List? ?? const []))
            if (g case {'name': final String name}) frenchGenre(name),
        ],
        poster: asString(j['poster_path']),
        cast: [
          if (cast is List)
            for (final c in cast.take(10))
              if (c is Map && asString(c['name']) != null)
                TmdbCastMember(
                  id: asInt(c['id']),
                  name: asString(c['name'])!,
                  photo: asString(c['profile_path']),
                ),
        ],
      );
    } on TmdbException catch (e) {
      if (e.statusCode == 404) return const TmdbFacts();
      rethrow;
    }
  }

  /// The richer sheet of a work: backdrop, genres, running time, cast and
  /// trailer. Null when TMDB does not know it.
  Future<TmdbSheet?> sheet(TmdbKind kind, int id, {String? language}) async {
    final lang = language ?? this.language;
    try {
      final j = await _get('/${kind.name}/$id', {
        'language': lang,
        'append_to_response':
            'credits,videos,'
            '${kind == TmdbKind.movie ? 'release_dates' : 'content_ratings'}',
        // Trailers in the app's language, else in English.
        'include_video_language': '${lang.split('-').first},en,null',
      });
      final parts = lang.split('-');
      return TmdbSheet.fromJson(
        kind,
        j,
        country: parts.length > 1 ? parts[1].toUpperCase() : 'FR',
      );
    } on TmdbException catch (e) {
      if (e.statusCode == 404) return null;
      rethrow;
    }
  }

  /// Episodes of one season of a series, by number, in [language] (else
  /// the client's). Empty when TMDB does not know the season.
  Future<Map<int, TmdbEpisode>> season(
    int tvId,
    int number, {
    String? language,
  }) async {
    try {
      final json = await _get('/tv/$tvId/season/$number', {
        'language': language ?? this.language,
      });
      return {
        for (final e in (json['episodes'] as List? ?? const []))
          if (e case {'episode_number': final int n})
            n: TmdbEpisode.fromJson(e),
      };
    } on TmdbException catch (e) {
      if (e.statusCode == 404) return const {};
      rethrow;
    }
  }

  /// A series with every season and its episodes (air dates included),
  /// in [language] (else the client's). Null when TMDB does not know it.
  Future<TmdbShow?> show(int id, {String? language}) async {
    final lang = language ?? this.language;
    try {
      final json = {
        ...await _get('/tv/$id', {'language': lang}),
      };
      final numbers = [
        for (final s in (json['seasons'] as List? ?? const []))
          if (s case {'season_number': final int n}) n,
      ];
      // TMDB appends at most 20 parts to one answer.
      for (var i = 0; i < numbers.length; i += 20) {
        final part = numbers.skip(i).take(20);
        final seasons = await _get('/tv/$id', {
          'language': lang,
          'append_to_response': [for (final n in part) 'season/$n'].join(','),
        });
        for (final n in part) {
          json['season/$n'] = seasons['season/$n'];
        }
      }
      return TmdbShow.fromJson(json);
    } on TmdbException catch (e) {
      if (e.statusCode == 404) return null;
      rethrow;
    }
  }

  Future<Map<String, Object?>> _get(
    String path, [
    Map<String, String> query = const {},
  ]) async {
    final uri = _base.replace(
      pathSegments: [
        ..._base.pathSegments,
        ...path.split('/').where((s) => s.isNotEmpty),
      ],
      queryParameters: {...query, if (!_bearer) 'api_key': key},
    );
    var attempt = 0;
    while (true) {
      attempt++;
      try {
        final request = await _http.getUrl(uri).timeout(_timeout);
        request.headers.set(HttpHeaders.acceptHeader, 'application/json');
        if (_bearer) {
          request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $key');
        }
        final response = await request.close().timeout(_timeout);
        final body = await response
            .transform(utf8.decoder)
            .join()
            .timeout(_timeout);
        final status = response.statusCode;
        if (status == 200) {
          final decoded = jsonDecode(body);
          return decoded is Map ? decoded.cast() : const {};
        }
        if ((status == 429 || status >= 500) && attempt <= retries) {
          final wait = int.tryParse(
            response.headers.value('retry-after') ?? '',
          );
          await Future<void>.delayed(
            Duration(milliseconds: wait != null ? wait * 1000 : 800 * attempt),
          );
          continue;
        }
        throw TmdbException(
          status == 401 ? 'Clé TMDB refusée' : 'HTTP $status on $path',
          statusCode: status,
        );
      } on TmdbException {
        rethrow;
      } on Exception catch (e) {
        if (attempt > retries) {
          throw TmdbException('${e.runtimeType} on $path');
        }
        await Future<void>.delayed(Duration(milliseconds: 800 * attempt));
      }
    }
  }

  /// Series, films and people at once, the most relevant first.
  Future<List<TmdbSearchHit>> searchAll(String query) async {
    final json = await _get('/search/multi', {
      'query': query,
      'include_adult': 'false',
      'language': language,
    });
    return [
      for (final r in _results(json))
        if (r['adult'] != true)
          switch (r['media_type']) {
            'movie' => TmdbSearchHit(
              kind: TmdbKind.movie,
              work: TmdbCandidate.fromJson(TmdbKind.movie, r),
            ),
            'tv' => TmdbSearchHit(
              kind: TmdbKind.tv,
              work: TmdbCandidate.fromJson(TmdbKind.tv, r),
            ),
            'person' => TmdbSearchHit(person: TmdbPerson.fromJson(r)),
            _ => null,
          },
    ].nonNulls.toList();
  }

  /// People (actors, directors…) by name, the best known first.
  Future<List<TmdbPerson>> searchPeople(String query) async {
    final json = await _get('/search/person', {
      'query': query,
      'include_adult': 'false',
      'language': language,
    });
    return [for (final r in _results(json)) TmdbPerson.fromJson(r)]
      ..sort((a, b) => b.popularity.compareTo(a.popularity));
  }

  /// The films of a saga, in release order; empty when TMDB does not know
  /// it.
  Future<List<TmdbCandidate>> collection(int id) async {
    try {
      final j = await _get('/collection/$id', {'language': language});
      final far = DateTime(9999);
      return [
        for (final p in (j['parts'] as List? ?? const []))
          if (p is Map) TmdbCandidate.fromJson(TmdbKind.movie, p.cast()),
      ]..sort((a, b) => (a.released ?? far).compareTo(b.released ?? far));
    } on TmdbException catch (e) {
      if (e.statusCode == 404) return const [];
      rethrow;
    }
  }

  /// A person, with the films and series they played in or directed.
  /// Null when TMDB does not know them.
  Future<TmdbPersonSheet?> person(int id) async {
    try {
      final j = await _get('/person/$id', {
        'language': language,
        'append_to_response': 'combined_credits',
      });
      return TmdbPersonSheet.fromJson(j);
    } on TmdbException catch (e) {
      if (e.statusCode == 404) return null;
      rethrow;
    }
  }

  /// What TMDB advises to those who liked this work.
  Future<List<TmdbCandidate>> recommendations(TmdbKind kind, int id) async {
    try {
      return _works(
        kind,
        await _get('/${kind.name}/$id/recommendations', {'language': language}),
      );
    } on TmdbException catch (e) {
      if (e.statusCode == 404) return const [];
      rethrow;
    }
  }

  /// Works close to this one (same genres, same keywords).
  Future<List<TmdbCandidate>> similar(TmdbKind kind, int id) async {
    try {
      return _works(
        kind,
        await _get('/${kind.name}/$id/similar', {'language': language}),
      );
    } on TmdbException catch (e) {
      if (e.statusCode == 404) return const [];
      rethrow;
    }
  }

  /// What everyone watches: this week, or today.
  Future<List<TmdbCandidate>> trending(
    TmdbKind kind, {
    bool today = false,
  }) async => _works(
    kind,
    await _get('/trending/${kind.name}/${today ? 'day' : 'week'}', {
      'language': language,
    }),
  );

  /// The most popular works, in [region] (ISO 3166-1, e.g. `FR`).
  Future<List<TmdbCandidate>> popular(
    TmdbKind kind, {
    String region = 'FR',
  }) async => _works(
    kind,
    await _get('/${kind.name}/popular', {
      'language': language,
      'region': region,
    }),
  );

  /// Films soon in cinemas in [region]; series airing this week.
  Future<List<TmdbCandidate>> upcoming(
    TmdbKind kind, {
    String region = 'FR',
  }) async => _works(
    kind,
    await _get(kind == TmdbKind.movie ? '/movie/upcoming' : '/tv/on_the_air', {
      'language': language,
      'region': region,
    }),
  );

  /// Works of some genres and years, the most popular first.
  Future<List<TmdbCandidate>> discover(
    TmdbKind kind, {
    Set<int> genres = const {},
    int? fromYear,
    int? toYear,
    int? maxRuntime,
  }) {
    final date = kind == TmdbKind.movie
        ? 'primary_release_date'
        : 'first_air_date';
    return _get('/discover/${kind.name}', {
      'language': language,
      'sort_by': 'popularity.desc',
      'include_adult': 'false',
      // Not the obscure ones: a handful of votes says nothing.
      'vote_count.gte': '50',
      if (genres.isNotEmpty) 'with_genres': genres.join(','),
      if (fromYear != null) '$date.gte': '$fromYear-01-01',
      if (toYear != null) '$date.lte': '$toYear-12-31',
      if (maxRuntime != null) 'with_runtime.lte': '$maxRuntime',
    }).then((json) => _works(kind, json));
  }

  /// The genres TMDB knows for films or series, in the client's language.
  Future<List<TmdbGenre>> genres(TmdbKind kind) async {
    final json = await _get('/genre/${kind.name}/list', {'language': language});
    return [
      for (final g in (json['genres'] as List? ?? const []))
        if (g is Map && asInt(g['id']) != null && asString(g['name']) != null)
          TmdbGenre(
            id: asInt(g['id'])!,
            name: frenchGenre(asString(g['name'])!),
          ),
    ];
  }

  static Iterable<Map<String, Object?>> _results(Map<String, Object?> json) {
    final results = json['results'];
    return results is List
        ? results.whereType<Map<Object?, Object?>>().map((r) => r.cast())
        : const [];
  }

  static List<TmdbCandidate> _works(TmdbKind kind, Map<String, Object?> json) =>
      [
        for (final r in _results(json))
          if (r['adult'] != true) TmdbCandidate.fromJson(kind, r),
      ];

  void close() => _http.close(force: true);
}

/// One answer of a search in everything: a work, or a person.
class TmdbSearchHit {
  const TmdbSearchHit({this.kind, this.work, this.person});

  final TmdbKind? kind;
  final TmdbCandidate? work;
  final TmdbPerson? person;
}

class TmdbGenre {
  const TmdbGenre({required this.id, required this.name});

  final int id;
  final String name;
}

/// An actor, a director…
class TmdbPerson {
  const TmdbPerson({
    required this.id,
    required this.name,
    this.photo,
    this.department,
    this.knownFor = const [],
    this.popularity = 0,
  });

  factory TmdbPerson.fromJson(Map<String, Object?> j) => TmdbPerson(
    id: asInt(j['id']) ?? 0,
    name: asString(j['name']) ?? '',
    photo: asString(j['profile_path']),
    department: asString(j['known_for_department']),
    knownFor: [
      for (final w in (j['known_for'] as List? ?? const []))
        if (w is Map) ?asString(w['title'] ?? w['name']),
    ],
    popularity: asDouble(j['popularity']) ?? 0,
  );

  final int id;
  final String name;

  /// TMDB profile path (`/abc.jpg`).
  final String? photo;

  /// `Acting`, `Directing`…
  final String? department;

  /// Titles the person is best known for.
  final List<String> knownFor;
  final double popularity;

  String? get photoUrl =>
      photo == null ? null : 'https://image.tmdb.org/t/p/w185$photo';
}

/// One work of a person: the role played, or the job (« Réalisation »).
class TmdbCredit {
  const TmdbCredit({
    required this.kind,
    required this.work,
    this.role,
    this.crew = false,
  });

  final TmdbKind kind;
  final TmdbCandidate work;
  final String? role;

  /// Directed or created, rather than played in.
  final bool crew;
}

/// A person and their works, the most popular first, once each.
class TmdbPersonSheet {
  const TmdbPersonSheet({
    required this.person,
    this.biography,
    this.birthday,
    this.credits = const [],
  });

  factory TmdbPersonSheet.fromJson(Map<String, Object?> j) {
    final credits = j['combined_credits'];
    final byWork = <(TmdbKind, int), TmdbCredit>{};
    void add(Object? c, String? role, {bool crew = false}) {
      if (c is! Map || c['adult'] == true) return;
      final kind = switch (c['media_type']) {
        'movie' => TmdbKind.movie,
        'tv' => TmdbKind.tv,
        _ => null,
      };
      if (kind == null) return;
      final work = TmdbCandidate.fromJson(kind, c.cast());
      // Talk shows and award nights: a guest appearance, not a role.
      final self =
          role != null &&
          RegExp(
            r'^(self|himself|herself|lui-même|elle-même)\b',
            caseSensitive: false,
          ).hasMatch(role);
      if (work.id == 0 || self) return;
      byWork.putIfAbsent((
        kind,
        work.id,
      ), () => TmdbCredit(kind: kind, work: work, role: role, crew: crew));
    }

    if (credits is Map) {
      for (final c in (credits['cast'] as List? ?? const [])) {
        add(c, c is Map ? asString(c['character']) : null);
      }
      for (final c in (credits['crew'] as List? ?? const [])) {
        if (c is Map && const {'Director', 'Creator'}.contains(c['job'])) {
          add(
            c,
            c['job'] == 'Director' ? 'Réalisation' : 'Création',
            crew: true,
          );
        }
      }
    }
    final list = byWork.values.toList()
      ..sort((a, b) => b.work.popularity.compareTo(a.work.popularity));
    final bio = asString(j['biography'])?.trim();
    return TmdbPersonSheet(
      person: TmdbPerson.fromJson(j),
      biography: bio == null || bio.isEmpty ? null : bio,
      birthday: asString(j['birthday']),
      credits: list,
    );
  }

  final TmdbPerson person;
  final String? biography;

  /// `1974-11-11`.
  final String? birthday;
  final List<TmdbCredit> credits;
}
