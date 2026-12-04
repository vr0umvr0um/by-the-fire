/// Kinds of catalog entries.
enum ContentKind {
  live,
  movie,
  series,

  /// A single episode, only for M3U sources (Xtream episodes are loaded on
  /// demand with the series details).
  episode;

  static ContentKind byName(String name) =>
      ContentKind.values.firstWhere((k) => k.name == name);
}

enum SourceKind { xtream, m3u }

/// A playlist the user added.
class CatalogSource {
  const CatalogSource({
    required this.id,
    required this.kind,
    required this.name,
    required this.url,
    this.uid,
  });

  final int id;
  final SourceKind kind;
  final String name;

  /// The same source on every device (synchronisation).
  final String? uid;

  /// Server base URL (Xtream) or playlist location (M3U). Never contains the
  /// password: credentials are kept outside the catalog database.
  final String url;
}
