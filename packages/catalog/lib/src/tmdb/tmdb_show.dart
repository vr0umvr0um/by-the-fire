import '../util/lenient.dart';

/// One episode of a series as the tracker needs it: its place, its name
/// and when it airs.
class ShowEpisode {
  const ShowEpisode({
    required this.season,
    required this.number,
    this.name,
    this.airDate,
    this.runtime,
    this.overview,
    this.still,
  });

  factory ShowEpisode.fromJson(Map<String, Object?> j) => ShowEpisode(
    season: asInt(j['season_number']) ?? 0,
    number: asInt(j['episode_number']) ?? 0,
    name: asString(j['name']),
    airDate: _date(j['air_date']),
    runtime: asInt(j['runtime']),
    overview: asString(j['overview']),
    still: asString(j['still_path']),
  );

  final int season;
  final int number;
  final String? name;

  /// Day it airs (or aired), as TMDB gives it; null when not announced.
  final DateTime? airDate;

  /// Minutes.
  final int? runtime;

  /// What happens in it (hidden until seen, against spoilers).
  final String? overview;

  /// TMDB image of the episode (`/abc.jpg`).
  final String? still;

  String? get stillUrl =>
      still == null ? null : 'https://image.tmdb.org/t/p/w300$still';

  /// `S01E02`.
  String get code =>
      'S${season.toString().padLeft(2, '0')}'
      'E${number.toString().padLeft(2, '0')}';

  /// Already shown somewhere: its day has come.
  /// Compares the days field by field: building a local DateTime here made
  /// the progress of the series of the list take 150 ms.
  bool airedBy(DateTime now) => switch (airDate) {
    null => false,
    final d when d.year != now.year => d.year < now.year,
    final d when d.month != now.month => d.month < now.month,
    final d => d.day <= now.day,
  };

  Map<String, Object?> toJson() => {
    'season_number': season,
    'episode_number': number,
    'name': name,
    'air_date': airDate == null ? null : _day(airDate!),
    'runtime': runtime,
    'overview': overview,
    'still_path': still,
  };
}

class ShowSeason {
  const ShowSeason({
    required this.number,
    required this.name,
    required this.episodes,
    this.airDate,
    this.poster,
  });

  factory ShowSeason.fromJson(Map<String, Object?> j) {
    final number = asInt(j['season_number']) ?? 0;
    return ShowSeason(
      number: number,
      name:
          asString(j['name']) ??
          (number == 0 ? 'Épisodes spéciaux' : 'Saison $number'),
      airDate: _date(j['air_date']),
      poster: asString(j['poster_path']),
      episodes: [
        for (final e in (j['episodes'] as List? ?? const []))
          if (e is Map)
            ShowEpisode.fromJson({'season_number': number, ...e.cast()}),
      ]..sort((a, b) => a.number.compareTo(b.number)),
    );
  }

  final int number;
  final String name;
  final DateTime? airDate;
  final String? poster;
  final List<ShowEpisode> episodes;

  /// Season 0: specials, left out of the progression.
  bool get isSpecials => number == 0;

  Map<String, Object?> toJson() => {
    'season_number': number,
    'name': name,
    'air_date': airDate == null ? null : _day(airDate!),
    'poster_path': poster,
    'episodes': [for (final e in episodes) e.toJson()],
  };
}

/// A series as TMDB describes it, with every season's episodes and their
/// air dates: what the tracker's progression and calendar are made of.
class TmdbShow {
  const TmdbShow({
    required this.id,
    required this.title,
    required this.originalTitle,
    required this.seasons,
    this.year,
    this.poster,
    this.backdrop,
    this.overview,
    this.status,
    this.originalLanguage,
    this.withSpecials = false,
  });

  /// From `/tv/{id}` with its seasons appended (`season/1`…).
  factory TmdbShow.fromJson(
    Map<String, Object?> j, {
    bool withSpecials = false,
  }) {
    final first = asString(j['first_air_date']);
    final seasons = <ShowSeason>[];
    for (final s in (j['seasons'] as List? ?? const [])) {
      if (s is! Map) continue;
      final number = asInt(s['season_number']);
      // The full season (with its episodes) when it was appended.
      final full = j['season/$number'];
      seasons.add(
        ShowSeason.fromJson(
          full is Map ? {...s.cast(), ...full.cast()} : s.cast(),
        ),
      );
    }
    seasons.sort((a, b) => a.number.compareTo(b.number));
    return TmdbShow(
      id: asInt(j['id']) ?? 0,
      title: asString(j['name']) ?? '',
      originalTitle: asString(j['original_name']) ?? asString(j['name']) ?? '',
      year: first != null && first.length >= 4
          ? int.tryParse(first.substring(0, 4))
          : null,
      poster: asString(j['poster_path']),
      backdrop: asString(j['backdrop_path']),
      overview: asString(j['overview']),
      status: asString(j['status']),
      originalLanguage: asString(j['original_language']),
      seasons: seasons,
      withSpecials: withSpecials,
    );
  }

  /// Specials (season 0) count in the progression, as the user chose.
  final bool withSpecials;

  final int id;
  final String title;
  final String originalTitle;
  final int? year;
  final String? poster;
  final String? backdrop;
  final String? overview;

  /// TMDB's: `Returning Series`, `Ended`, `Canceled`, `In Production`…
  final String? status;
  final String? originalLanguage;
  final List<ShowSeason> seasons;

  /// No more episodes will come.
  bool get ended => status == 'Ended' || status == 'Canceled';

  /// The episodes that count in the progression, in order. Specials are
  /// left out, unless [withSpecials]: then each comes before the first
  /// episode aired after it, those without a date at the end.
  List<ShowEpisode> get episodes {
    final regular = [
      for (final s in seasons)
        if (!s.isSpecials) ...s.episodes,
    ];
    if (!withSpecials) return regular;
    final specials = [
      for (final s in seasons)
        if (s.isSpecials) ...s.episodes,
    ];
    final undated = [
      for (final e in specials)
        if (e.airDate == null) e,
    ];
    final dated = [
      for (final e in specials)
        if (e.airDate != null) e,
    ]..sort((a, b) => a.airDate!.compareTo(b.airDate!));
    final out = <ShowEpisode>[];
    var i = 0;
    for (final e in regular) {
      while (i < dated.length &&
          e.airDate != null &&
          dated[i].airDate!.isBefore(e.airDate!)) {
        out.add(dated[i++]);
      }
      out.add(e);
    }
    return [...out, ...dated.skip(i), ...undated];
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'name': title,
    'original_name': originalTitle,
    'first_air_date': year?.toString(),
    'poster_path': poster,
    'backdrop_path': backdrop,
    'overview': overview,
    'status': status,
    'original_language': originalLanguage,
    'seasons': [for (final s in seasons) s.toJson()],
    for (final s in seasons) 'season/${s.number}': s.toJson(),
  };
}

DateTime? _date(Object? v) {
  final s = asString(v);
  if (s == null || s.length < 10) return null;
  return DateTime.tryParse(s.substring(0, 10));
}

String _day(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}'
    '-${d.day.toString().padLeft(2, '0')}';
