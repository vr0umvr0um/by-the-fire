import '../store/catalog_store.dart';
import '../tmdb/tmdb_client.dart';
import 'library.dart';
import 'ratings.dart';

/// The works the advice starts from: the best rated first, then the
/// series finished or followed and the films seen, most recent first.
List<(int, String)> likedWorks(CatalogStore store, TmdbKind kind) {
  final ratings = store.ratings(kind);
  final library = {for (final e in store.library(kind: kind)) e.tmdbId: e};
  String? title(int id) =>
      library[id]?.title ??
      (kind == TmdbKind.movie
          ? store.seenMovies().where((m) => m.tmdbId == id).firstOrNull?.title
          : null);
  final out = <(int, String)>[];
  void add(int id) {
    final t = title(id);
    if (t != null && !out.any((w) => w.$1 == id)) out.add((id, t));
  }

  final rated = ratings.entries.where((r) => r.value >= 7).toList()
    ..sort((a, b) => b.value.compareTo(a.value));
  for (final r in rated) {
    add(r.key);
  }
  if (kind == TmdbKind.movie) {
    for (final m in store.seenMovies()) {
      if ((ratings[m.tmdbId] ?? 10) >= 7) add(m.tmdbId);
    }
  } else {
    for (final e in library.values) {
      if (e.status == LibraryStatus.following &&
          (ratings[e.tmdbId] ?? 10) >= 7) {
        add(e.tmdbId);
      }
    }
  }
  return out;
}
