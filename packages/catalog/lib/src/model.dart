enum ContentKind {
  live,
  movie,
  series,

  /// A single episode: played and downloaded, never in the catalog (loaded
  /// on demand with the series details).
  episode;

  static ContentKind byName(String name) =>
      ContentKind.values.firstWhere((k) => k.name == name);
}

/// A playlist the user added.
class CatalogSource {
  const CatalogSource({
    required this.id,
    required this.name,
    required this.url,
    this.uid,
  });

  final int id;
  final String name;

  /// The same source on every device (synchronisation).
  final String? uid;

  /// Server base URL. Never contains the password: credentials are kept
  /// outside the catalog database.
  final String url;
}
