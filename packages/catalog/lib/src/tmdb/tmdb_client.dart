import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../util/lenient.dart';

enum TmdbKind { movie, tv }

/// A search result or a detail, reduced to what the catalog keeps.
class TmdbCandidate {
  const TmdbCandidate({
    required this.id,
    required this.title,
    required this.originalTitle,
    this.year,
    this.poster,
    this.backdrop,
    this.overview,
    this.rating,
    this.popularity = 0,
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
      poster: text(j['poster_path']),
      backdrop: text(j['backdrop_path']),
      overview: text(j['overview']),
      rating: asDouble(j['vote_average']),
      popularity: asDouble(j['popularity']) ?? 0,
    );
  }

  final int id;
  final String title;
  final String originalTitle;
  final int? year;
  final String? poster;
  final String? backdrop;
  final String? overview;
  final double? rating;
  final double popularity;
}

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

  void close() => _http.close(force: true);
}
