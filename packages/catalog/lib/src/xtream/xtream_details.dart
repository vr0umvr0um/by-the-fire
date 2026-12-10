import '../util/lenient.dart';

/// Details of a movie (`get_vod_info`). Providers fill these fields very
/// unevenly: everything is optional.
class MovieDetails {
  const MovieDetails({
    this.originalTitle,
    this.plot,
    this.genre,
    this.cast,
    this.director,
    this.releaseDate,
    this.duration,
    this.backdrop,
    this.rating,
    this.tmdbId,
  });

  factory MovieDetails.fromJson(Map<String, Object?> json) {
    final info = _map(json['info']);
    return MovieDetails(
      originalTitle:
          asString(info['o_name']) ?? asString(info['original_name']),
      plot: asString(info['plot']) ?? asString(info['description']),
      genre: asString(info['genre']),
      cast: asString(info['cast']) ?? asString(info['actors']),
      director: asString(info['director']),
      releaseDate:
          asString(info['releasedate']) ?? asString(info['release_date']),
      duration: _duration(info),
      backdrop: _firstImage(info['backdrop_path']),
      rating: asDouble(info['rating']),
      tmdbId: asInt(info['tmdb_id']) ?? asInt(info['tmdb']),
    );
  }

  final String? originalTitle;
  final String? plot;
  final String? genre;
  final String? cast;
  final String? director;
  final String? releaseDate;
  final Duration? duration;
  final String? backdrop;
  final double? rating;
  final int? tmdbId;
}

/// One episode of an Xtream series.
class SeriesEpisode {
  const SeriesEpisode({
    required this.id,
    required this.season,
    required this.number,
    required this.title,
    this.container,
    this.plot,
    this.image,
    this.duration,
  });

  final String id;
  final int season;
  final int number;
  final String title;
  final String? container;
  final String? plot;
  final String? image;
  final Duration? duration;

  /// `S01E02`.
  String get code =>
      'S${season.toString().padLeft(2, '0')}'
      'E${number.toString().padLeft(2, '0')}';
}

/// Details and episodes of a series (`get_series_info`).
class SeriesDetails {
  const SeriesDetails({
    required this.seasons,
    this.plot,
    this.genre,
    this.cast,
    this.releaseDate,
    this.backdrop,
    this.rating,
    this.tmdbId,
  });

  factory SeriesDetails.fromJson(Map<String, Object?> json) {
    final info = _map(json['info']);
    final bySeason = <int, List<SeriesEpisode>>{};
    // `episodes` is a map {"1": [...], "2": [...]} or, on some servers, a
    // flat list.
    final raw = json['episodes'];
    final lists = switch (raw) {
      Map() => raw.values,
      List() => [raw],
      _ => const <Object?>[],
    };
    for (final list in lists) {
      if (list is! List) continue;
      for (final e in list.whereType<Map<Object?, Object?>>()) {
        final ep = e.cast<String, Object?>();
        final id = asString(ep['id']);
        if (id == null) continue;
        final epInfo = _map(ep['info']);
        final season = asInt(ep['season']) ?? 1;
        final number = asInt(ep['episode_num']) ?? 0;
        bySeason
            .putIfAbsent(season, () => [])
            .add(
              SeriesEpisode(
                id: id,
                season: season,
                number: number,
                title: episodeTitle(asString(ep['title'])) ?? 'Épisode $number',
                container: asString(ep['container_extension']),
                plot: asString(epInfo['plot']),
                image:
                    asString(epInfo['movie_image']) ??
                    asString(epInfo['cover_big']),
                duration: _duration(epInfo),
              ),
            );
      }
    }
    for (final list in bySeason.values) {
      list.sort((a, b) => a.number.compareTo(b.number));
    }
    return SeriesDetails(
      seasons: Map.fromEntries(
        bySeason.entries.toList()..sort((a, b) => a.key.compareTo(b.key)),
      ),
      plot: asString(info['plot']),
      genre: asString(info['genre']),
      cast: asString(info['cast']),
      releaseDate:
          asString(info['releaseDate']) ?? asString(info['release_date']),
      backdrop: _firstImage(info['backdrop_path']),
      rating: asDouble(info['rating']),
      tmdbId: asInt(info['tmdb']) ?? asInt(info['tmdb_id']),
    );
  }

  /// Episodes by season number, seasons and episodes in order.
  final Map<int, List<SeriesEpisode>> seasons;
  final String? plot;
  final String? genre;
  final String? cast;
  final String? releaseDate;
  final String? backdrop;
  final double? rating;
  final int? tmdbId;
}

Map<String, Object?> _map(Object? v) =>
    v is Map ? v.cast<String, Object?>() : const {};

String? _firstImage(Object? v) => switch (v) {
  List() => v.map(asString).nonNulls.firstOrNull,
  _ => asString(v),
};

Duration? _duration(Map<String, Object?> info) {
  final secs = asInt(info['duration_secs']);
  if (secs != null && secs > 0) return Duration(seconds: secs);
  final text = asString(info['duration']); // "01:52:10"
  if (text == null) return null;
  final parts = text.split(':').map(int.tryParse).toList();
  if (parts.length != 3 || parts.contains(null)) return null;
  return Duration(hours: parts[0]!, minutes: parts[1]!, seconds: parts[2]!);
}

final _episodeCode = RegExp(
  r'\bS\d{1,3}\s?E\d{1,4}\b|\b\d{1,2}x\d{1,3}\b',
  caseSensitive: false,
);
final _edge = RegExp(r'^[\s\-–—:|•.,]+|[\s\-–—:|•.,]+$');

/// The episode's own name: providers often write
/// "Show [MULTI-SUB] - S01E02 - Name"; only "Name" is kept. Null when
/// nothing is left (the caller shows "Épisode N").
String? episodeTitle(String? raw) {
  if (raw == null) return null;
  final codes = _episodeCode.allMatches(raw).toList();
  if (codes.isEmpty) return raw.trim().isEmpty ? null : raw.trim();
  final after = raw.substring(codes.last.end).replaceAll(_edge, '').trim();
  return after.isEmpty ? null : after;
}
