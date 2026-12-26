import 'dart:async';
import 'dart:io';

import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_common/btf_common.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// How the tracker signs the journal.
final deviceNameProvider = Provider<String>((ref) {
  String host;
  try {
    host = Platform.localHostname;
  } on Object {
    host = '';
  }
  return host.isEmpty || host == 'localhost'
      ? 'Téléphone'
      : 'Téléphone · $host';
});

/// The TMDB key (the user's, else the built-in one); null without.
final tmdbKeyProvider = FutureProvider<String?>(tmdbApiKey);

/// Language of TMDB titles and summaries.
final tmdbLanguageProvider = Provider<String>(
  (ref) => ref.watch(preferredLanguagesProvider).first,
);

/// Runs [run] with a TMDB client; null without a key.
Future<T?> withTmdb<T>(Ref ref, Future<T> Function(TmdbClient c) run) async {
  final key = await ref.watch(tmdbKeyProvider.future);
  if (key == null) return null;
  final client = TmdbClient(
    key,
    language: ref.watch(tmdbLanguageProvider),
    retries: 1,
  );
  try {
    return await run(client);
  } finally {
    client.close();
  }
}

final libraryProvider = Provider<List<LibraryEntry>>((ref) {
  ref.watch(userDataRevisionProvider);
  return ref.watch(catalogStoreProvider).library();
});

final seenMoviesProvider = Provider<List<SeenMovie>>((ref) {
  ref.watch(userDataRevisionProvider);
  return ref.watch(catalogStoreProvider).seenMovies();
});

/// A series' description is read again after this long.
const showRefresh = Duration(hours: 12);

/// A series with its seasons and episodes: kept on the device, read again
/// from TMDB twice a day. Offline, the kept one.
final showProvider = FutureProvider.family<TmdbShow?, int>((ref, id) async {
  final store = ref.read(catalogStoreProvider);
  final cached = store.cachedShow(id);
  if (cached != null &&
      DateTime.now().difference(cached.fetchedAt) < showRefresh) {
    return cached.show;
  }
  final language = ref.watch(tmdbLanguageProvider);
  try {
    final show = await withTmdb(ref, (c) => c.show(id));
    if (show == null) return cached?.show;
    store.cacheShow(show, language: language);
    // Read back: with the specials or not, as chosen.
    return store.cachedShow(id)?.show ?? show;
  } on Object {
    return cached?.show;
  }
});

/// A movie as TMDB describes it.
final movieProvider = FutureProvider.family<TmdbCandidate?, int>((
  ref,
  id,
) async {
  try {
    return await withTmdb<TmdbCandidate?>(
      ref,
      (c) => c.details(TmdbKind.movie, id),
    );
  } on Object {
    return null;
  }
});

/// Backdrop, genres, cast and trailer of a work; null offline or without
/// a TMDB key (the sheet then shows what it has).
final sheetProvider = FutureProvider.family<TmdbSheet?, (TmdbKind, int)>((
  ref,
  work,
) async {
  try {
    return await withTmdb<TmdbSheet?>(ref, (c) => c.sheet(work.$1, work.$2));
  } on Object {
    return null;
  }
});

/// The films of a saga, in release order; null offline or without a key.
final collectionProvider = FutureProvider.family<List<TmdbCandidate>?, int>((
  ref,
  id,
) async {
  try {
    return await withTmdb<List<TmdbCandidate>>(ref, (c) => c.collection(id));
  } on Object {
    return null;
  }
});

/// A series followed, and where the user is in it.
class UpNext {
  const UpNext(this.entry, this.show, this.progress, {this.lastWatched});

  final LibraryEntry entry;
  final TmdbShow? show;
  final ShowProgress? progress;

  /// When an episode of it was last marked watched.
  final DateTime? lastWatched;
}

/// Asks TMDB for [ids] a few at a time: hundreds at once keep every other
/// request waiting until it fails. Stops when a whole group gets nothing
/// (offline). Whether something was read.
Future<bool> _byFew(
  Ref ref,
  List<int> ids,
  Future<bool> Function(int id) read,
) async {
  var any = false;
  for (var i = 0; i < ids.length && ref.mounted; i += 6) {
    final few = await Future.wait(ids.skip(i).take(6).map(read));
    if (!few.contains(true)) break;
    any = true;
  }
  return any;
}

/// The series followed, with their next episode: those to watch now first
/// (most recently added first), then the coming ones by date. Those kept
/// on the device show at once; the old ones are read again behind.
final upNextProvider = FutureProvider<List<UpNext>>((ref) async {
  ref.watch(userDataRevisionProvider);
  final store = ref.watch(catalogStoreProvider);
  final followed = store.library(
    kind: TmdbKind.tv,
    status: LibraryStatus.following,
  );
  final now = DateTime.now();
  final kept = {
    for (final e in followed) e.tmdbId: ?store.cachedShow(e.tmdbId),
  };
  final shows = await Future.wait([
    for (final e in followed)
      if (kept[e.tmdbId] case final k?)
        Future.value(k.show)
      else
        ref.watch(showProvider(e.tmdbId).future),
  ]);
  final old = [
    for (final MapEntry(key: id, value: k) in kept.entries)
      if (now.difference(k.fetchedAt) >= showRefresh) id,
  ];
  unawaited(
    _byFew(ref, old, (id) async {
      final show = await ref.refresh(showProvider(id).future);
      return show != null &&
          store.cachedShow(id)?.fetchedAt != kept[id]?.fetchedAt;
    }).then((any) {
      if (any && ref.mounted) ref.invalidateSelf();
    }),
  );
  final last = store.lastEpisodeWatches();
  return [
    for (var i = 0; i < followed.length; i++)
      UpNext(
        followed[i],
        shows[i],
        shows[i] == null ? null : store.showProgress(shows[i]!, rewatch: true),
        lastWatched: last[followed[i].tmdbId],
      ),
  ];
});

/// A movie to watch, with its release day when TMDB answers.
typedef WatchlistFilm = ({LibraryEntry entry, DateTime? released});

/// A release day is read again after this long: once out, it hardly moves.
Duration _releaseRefresh(DateTime? released, DateTime now) =>
    released != null && released.isBefore(now)
    ? const Duration(days: 60)
    : const Duration(days: 1);

/// The movies of « À voir », for « À suivre ». Their release days are kept
/// on the device: only the new movies wait for TMDB.
final watchlistFilmsProvider = FutureProvider<List<WatchlistFilm>>((ref) async {
  ref.watch(userDataRevisionProvider);
  final store = ref.watch(catalogStoreProvider);
  final films = store.library(
    kind: TmdbKind.movie,
    status: LibraryStatus.watchlist,
  );
  Future<bool> read(int id) async {
    final movie = await ref.refresh(movieProvider(id).future);
    if (movie != null) store.keepFilmRelease(id, movie.released);
    return movie != null;
  }

  final before = store.filmReleases();
  final missing = [
    for (final e in films)
      if (!before.containsKey(e.tmdbId)) e.tmdbId,
  ];
  await _byFew(ref, missing, read);
  final kept = missing.isEmpty ? before : store.filmReleases();
  final now = DateTime.now();
  final old = [
    for (final e in films)
      if (kept[e.tmdbId] case final k?)
        if (now.difference(k.fetchedAt) >= _releaseRefresh(k.released, now))
          e.tmdbId,
  ];
  unawaited(
    _byFew(ref, old, read).then((any) {
      if (any && ref.mounted) ref.invalidateSelf();
    }),
  );
  return [
    for (final e in films) (entry: e, released: kept[e.tmdbId]?.released),
  ];
});

final trackerProvider = Provider<Tracker>(Tracker.new);

/// What the user does in the tracker; every change reaches the other
/// devices at the next synchronisation.
class Tracker {
  Tracker(this.ref);

  final Ref ref;

  CatalogStore get _store => ref.read(catalogStoreProvider);
  String get _device => ref.read(deviceNameProvider);
  void _changed() => ref.read(userDataRevisionProvider.notifier).bump();

  /// Puts a work in the library with [status] (or changes it).
  void put(
    TmdbKind kind,
    int id, {
    required String title,
    required LibraryStatus status,
    String? originalTitle,
    int? year,
    String? poster,
  }) {
    final old = _store.libraryEntry(kind, id);
    _store.putInLibrary(
      old?.copyWith(status: status) ??
          LibraryEntry(
            kind: kind,
            tmdbId: id,
            status: status,
            title: title,
            originalTitle: originalTitle,
            year: year,
            poster: poster,
            addedAt: DateTime.now(),
          ),
    );
    _changed();
  }

  void setFavorite(TmdbKind kind, int id, String title, bool favorite) {
    _store.setTrackerFavorite(kind, id, title: title, favorite: favorite);
    _changed();
  }

  /// Takes a work out of the library, with its watch history.
  void remove(TmdbKind kind, int id) {
    _store
      ..removeFromLibrary(kind, id)
      ..deleteWatchesOf(kind, id);
    _changed();
  }

  /// Pull to refresh: reads the series followed again from TMDB (new
  /// episodes, dates) and synchronises with the other devices.
  Future<void> refresh() async {
    final sync = ref.read(syncControllerProvider.notifier).sync();
    final key = await ref.read(tmdbKeyProvider.future);
    if (key != null) {
      final language = ref.read(tmdbLanguageProvider);
      final client = TmdbClient(key, language: language, retries: 1);
      final ids = [
        for (final e in _store.library(kind: TmdbKind.tv))
          if (e.status != LibraryStatus.stopped) e.tmdbId,
      ];
      try {
        for (var i = 0; i < ids.length; i += 6) {
          await Future.wait([
            for (final id in ids.skip(i).take(6))
              client
                  .show(id)
                  .then((show) {
                    if (show != null) {
                      _store.cacheShow(show, language: language);
                    }
                  })
                  .catchError((Object _) {}),
          ]);
        }
      } finally {
        client.close();
      }
      ref.invalidate(showProvider);
    }
    await sync;
    _changed();
  }

  /// « Lire sur la TV »: the TV offers [episode] of [show] once the
  /// synchronisation brings it there.
  void playOnTv(TmdbShow show, ShowEpisode episode) {
    _store.setPlayRequest(
      PlayRequest(
        kind: TmdbKind.tv,
        tmdbId: show.id,
        title: '${show.title} · ${episode.code}',
        at: DateTime.now(),
        season: episode.season,
        episode: episode.number,
      ),
    );
    _changed();
  }

  /// Rates a work out of 10, or takes the rating back (null).
  void rate(TmdbKind kind, int id, int? rating) {
    _store.setRating(kind, id, rating);
    _changed();
  }

  /// Marks episodes of [show] watched (or not), now, [at] another day, or
  /// with [onRelease] on their air day. A series not in the library yet is
  /// then followed.
  void markEpisodes(
    TmdbShow show,
    Iterable<ShowEpisode> episodes, {
    bool watched = true,
    DateTime? at,
    bool onRelease = false,
  }) {
    if (episodes.isEmpty) return;
    _store.markEpisodes(
      show,
      episodes,
      device: _device,
      watched: watched,
      at: at,
      onRelease: onRelease,
    );
    if (watched) {
      _store.followSeries(
        show.id,
        title: show.title,
        originalTitle: show.originalTitle,
        year: show.year,
        poster: show.poster,
      );
    }
    _changed();
  }

  /// Marks a movie watched (once more) or takes the last time back. A
  /// movie watched leaves « À voir » (its entry and note stay).
  void markMovie(int id, String title, {bool watched = true, DateTime? at}) {
    _store.logWatch(
      WatchTarget.movie(id),
      device: _device,
      watched: watched,
      title: title,
      at: at,
    );
    _changed();
  }

  void moveWatch(String id, DateTime at) {
    _store.moveWatch(id, at);
    _changed();
  }

  void deleteWatch(String id) {
    _store.deleteWatch(id);
    _changed();
  }
}

/// [withTmdb] from a widget.
Future<T?> withTmdbFrom<T>(
  WidgetRef ref,
  Future<T> Function(TmdbClient c) run,
) async {
  final key = await ref.read(tmdbKeyProvider.future);
  if (key == null) return null;
  final client = TmdbClient(
    key,
    language: ref.read(tmdbLanguageProvider),
    retries: 1,
  );
  try {
    return await run(client);
  } finally {
    client.close();
  }
}

/// The place shown at the bottom of the screen (an empty list leads to
/// « Rechercher »).
final trackerTabProvider = NotifierProvider<TrackerTab, int>(TrackerTab.new);

class TrackerTab extends Notifier<int> {
  static const home = 0, upNext = 1, library = 2, search = 3;

  @override
  int build() => home;

  void show(int tab) => state = tab;
}

/// What everyone watches this week; empty offline or without a key.
final trendingProvider = FutureProvider.family<List<TmdbCandidate>, TmdbKind>((
  ref,
  kind,
) async {
  try {
    return await withTmdb(ref, (c) => c.trending(kind)) ?? const [];
  } on Object {
    return const [];
  }
});

/// What TMDB advises after a work, and the works like it; null offline or
/// without a key.
final relatedProvider =
    FutureProvider.family<
      (List<TmdbCandidate>, List<TmdbCandidate>)?,
      (TmdbKind, int)
    >((ref, key) async {
      final (kind, id) = key;
      try {
        return await withTmdb(ref, (c) async {
          final lists = await Future.wait([
            c.recommendations(kind, id),
            c.similar(kind, id),
          ]);
          return (
            [
              for (final w in lists[0])
                if (w.id != id) w,
            ],
            [
              for (final w in lists[1])
                if (w.id != id) w,
            ],
          );
        });
      } on Object {
        return null;
      }
    });
