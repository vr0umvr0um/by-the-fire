import 'dart:async';
import 'dart:isolate';

import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_common/btf_common.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../platform/form_factor.dart';
import 'guide.dart';
import 'import_runner.dart';
import 'source_account.dart';
import 'source_secrets.dart';
import 'tmdb_runner.dart';

export 'package:btf_common/btf_common.dart';

/// Set in `main` once the device is known.
final formFactorProvider = Provider<FormFactor>(
  (ref) => throw UnimplementedError('formFactorProvider not overridden'),
);

final sourceSecretsProvider = Provider<SourceSecrets>((ref) => SourceSecrets());

/// Kind of the "Séries" tab: Xtream lists series, M3U lists episodes.
ContentKind seriesKindOf(CatalogSource source) =>
    source.kind == SourceKind.xtream ? ContentKind.series : ContentKind.episode;

/// An Xtream client with the User-Agent, Referer and proxy of the source.
XtreamClient xtreamClientOf(
  CatalogStore store,
  int sourceId,
  XtreamCredentials credentials, {
  int retries = 3,
}) => XtreamClient(
  credentials,
  retries: retries,
  userAgent: store.sourceUserAgent(sourceId) ?? defaultUserAgent,
  referer: store.sourceReferer(sourceId),
  proxy: store.sourceProxy(sourceId),
);

/// Opens an Xtream client for a source, runs [run] and closes it.
Future<T?> withXtream<T>(
  Ref ref,
  int sourceId,
  Future<T> Function(XtreamClient client) run,
) async {
  final credentials = await ref.read(
    xtreamCredentialsProvider(sourceId).future,
  );
  if (credentials == null) return null;
  final client = xtreamClientOf(
    ref.read(catalogStoreProvider),
    sourceId,
    credentials,
    retries: 1,
  );
  try {
    return await run(client);
  } finally {
    client.close();
  }
}

/// Episodes and details of an Xtream series (series external id).
final seriesDetailsProvider =
    FutureProvider.family<SeriesDetails?, (int, String)>(
      (ref, key) => withXtream(ref, key.$1, (c) => c.seriesInfo(key.$2)),
    );

/// Episodes of a series season as TMDB tells them, in the user's language
/// (TMDB series id, season number): titles and summaries the provider often
/// has only in English. Empty without a key or when TMDB cannot be reached.
final tmdbSeasonProvider = FutureProvider.autoDispose
    .family<Map<int, TmdbEpisode>, (int, int)>((ref, key) async {
      final language = ref.watch(preferredLanguagesProvider).first;
      final apiKey = await ref.read(tmdbControllerProvider.notifier).key();
      if (apiKey == null) return const {};
      final client = TmdbClient(apiKey, language: language, retries: 1);
      try {
        return await client.season(key.$1, key.$2);
      } on Object {
        return const {};
      } finally {
        client.close();
      }
    });

/// Cast and trailer of a work from TMDB (kind, TMDB id); null without a
/// key or when TMDB cannot be reached.
final tmdbSheetProvider = FutureProvider.autoDispose
    .family<TmdbSheet?, (TmdbKind, int)>((ref, key) async {
      final language = ref.watch(preferredLanguagesProvider).first;
      final apiKey = await ref.read(tmdbControllerProvider.notifier).key();
      if (apiKey == null) return null;
      final client = TmdbClient(apiKey, language: language, retries: 1);
      try {
        return await client.sheet(key.$1, key.$2);
      } on Object {
        return null;
      } finally {
        client.close();
      }
    });

/// Details of an Xtream movie (movie external id).
final movieDetailsProvider =
    FutureProvider.family<MovieDetails?, (int, String)>(
      (ref, key) => withXtream(ref, key.$1, (c) => c.movieInfo(key.$2)),
    );

final sourcesProvider = Provider<List<CatalogSource>>((ref) {
  ref.watch(catalogRevisionProvider);
  return ref.watch(catalogStoreProvider).sources();
});

/// The source shown in the menus. Defaults to the first one.
final activeSourceProvider = NotifierProvider<ActiveSource, CatalogSource?>(
  ActiveSource.new,
);

class ActiveSource extends Notifier<CatalogSource?> {
  int? _chosen;

  @override
  CatalogSource? build() {
    final sources = ref.watch(sourcesProvider);
    if (sources.isEmpty) return null;
    return sources.firstWhere(
      (s) => s.id == _chosen,
      orElse: () => sources.first,
    );
  }

  void select(int sourceId) {
    _chosen = sourceId;
    ref.invalidateSelf();
  }
}

/// Xtream credentials of a source, read once from secure storage.
final xtreamCredentialsProvider =
    FutureProvider.family<XtreamCredentials?, int>(
      (ref, sourceId) => ref.watch(sourceSecretsProvider).xtream(sourceId),
    );

/// Where an import stands, per source.
class ImportStatus {
  const ImportStatus({
    this.running = false,
    this.kind,
    this.count = 0,
    this.summary,
    this.error,
  });

  final bool running;
  final ContentKind? kind;
  final int count;
  final String? summary;
  final String? error;
}

final importControllerProvider =
    NotifierProvider<ImportController, Map<int, ImportStatus>>(
      ImportController.new,
    );

/// Setting: the hour (0-23) the sources are refreshed each day; unset, they
/// are when older than [ImportController.maxAge].
const refreshHourKey = 'tv.refresh.hour';

/// Whether a source read [last] must be read again [now]: past [hour]
/// today (or yesterday's, before it) when one is set, else after
/// [ImportController.maxAge].
bool sourceIsStale(DateTime? last, DateTime now, int? hour) {
  if (last == null) return true;
  if (hour == null) return now.difference(last) > ImportController.maxAge;
  var due = DateTime(now.year, now.month, now.day, hour);
  if (due.isAfter(now)) due = DateTime(now.year, now.month, now.day - 1, hour);
  return last.isBefore(due);
}

class ImportController extends Notifier<Map<int, ImportStatus>> {
  /// A source older than this is refreshed when the app starts.
  static const maxAge = Duration(hours: 12);

  @override
  Map<int, ImportStatus> build() => const {};

  bool isRunning(int sourceId) => state[sourceId]?.running ?? false;

  void _set(int sourceId, ImportStatus status) =>
      state = {...state, sourceId: status};

  /// Imports (or refreshes) a source in the background.
  Future<void> refresh(int sourceId) async {
    if (isRunning(sourceId)) return;
    _set(sourceId, const ImportStatus(running: true));
    final secrets = ref.read(sourceSecretsProvider);
    final xtream = await secrets.xtream(sourceId);
    final m3u = xtream == null ? await secrets.m3uLocation(sourceId) : null;
    // The subscription's end date, read again with each update.
    if (xtream != null) unawaited(checkAccount(ref, sourceId));
    if (xtream == null && m3u == null) {
      _set(
        sourceId,
        const ImportStatus(error: 'Identifiants introuvables sur cet appareil'),
      );
      return;
    }
    final revision = ref.read(catalogRevisionProvider.notifier);
    final events = ImportRunner.run(
      dbPath: ref.read(dbPathProvider)!,
      sourceId: sourceId,
      xtream: xtream,
      m3uLocation: m3u,
    );
    await for (final event in events) {
      switch (event) {
        case ImportCategoriesReady():
          revision.bump();
        case ImportProgressed(:final kind, :final count):
          _set(sourceId, ImportStatus(running: true, kind: kind, count: count));
        case ImportKindDone(:final kind, :final count):
          _set(sourceId, ImportStatus(running: true, kind: kind, count: count));
          revision.bump();
        case ImportFinished(:final summary, :final failures):
          if (failures.isEmpty) {
            ref
                .read(catalogStoreProvider)
                .setSetting(
                  rulesSettingKey(sourceId),
                  '${TitleParser.rulesVersion}',
                );
          }
          // New titles: look them up on TMDB once the import is written.
          Future.microtask(ref.read(tmdbControllerProvider.notifier).start);
          Future.microtask(
            () => ref
                .read(guideControllerProvider.notifier)
                .refreshStale(sourceId),
          );
          _set(
            sourceId,
            ImportStatus(
              summary: summary,
              error: failures.isEmpty
                  ? null
                  : failures.entries
                        .map((f) => '${kindLabel(f.key)} : ${f.value}')
                        .join('\n'),
            ),
          );
          revision.bump();
        case ImportCrashed(:final message):
          _set(sourceId, ImportStatus(error: message));
          Future.microtask(
            () => ref
                .read(guideControllerProvider.notifier)
                .refreshStale(sourceId),
          );
      }
    }
  }

  /// Refreshes the sources whose data is older than [maxAge], or was read
  /// with older title rules (an update that cleans titles better).
  void refreshStale() {
    final store = ref.read(catalogStoreProvider);
    final now = DateTime.now();
    final hour = int.tryParse(store.setting(refreshHourKey) ?? '');
    for (final source in ref.read(sourcesProvider)) {
      final last = store.lastRefresh(source.id, ContentKind.live);
      final rules = store.setting(rulesSettingKey(source.id));
      if (sourceIsStale(last, now, hour) ||
          rules != '${TitleParser.rulesVersion}') {
        refresh(source.id);
      }
    }
  }

  static String rulesSettingKey(int sourceId) => 'parser.rules.$sourceId';
}

String kindLabel(ContentKind kind) => switch (kind) {
  ContentKind.live => 'Direct',
  ContentKind.movie => 'Films',
  ContentKind.series => 'Séries',
  ContentKind.episode => 'Épisodes',
};

/// How the lists of films and series are ordered and filtered, for the
/// time the app is open.
typedef WorkOrderState = ({
  WorkSort sort,
  double? minRating,
  int? decade,
  String? language,
  int? genre,
});

final workOrderProvider = NotifierProvider<WorkOrder, WorkOrderState>(
  WorkOrder.new,
);

class WorkOrder extends Notifier<WorkOrderState> {
  static const ratings = [null, 6.0, 7.0, 8.0];
  static const decades = [null, 2020, 2010, 2000, 1990, 1980, 1970];

  @override
  WorkOrderState build() => (
    sort: WorkSort.menu,
    minRating: null,
    decade: null,
    language: null,
    genre: null,
  );

  static T _next<T>(List<T> values, T current) =>
      values[(values.indexOf(current) + 1) % values.length];

  void nextSort() => state = (
    sort: _next(WorkSort.values, state.sort),
    minRating: state.minRating,
    decade: state.decade,
    language: state.language,
    genre: state.genre,
  );

  void nextRating() => state = (
    sort: state.sort,
    minRating: _next(ratings, state.minRating),
    decade: state.decade,
    language: state.language,
    genre: state.genre,
  );

  void nextDecade() => state = (
    sort: state.sort,
    minRating: state.minRating,
    decade: _next(decades, state.decade),
    language: state.language,
    genre: state.genre,
  );

  /// All, then the user's languages.
  void nextLanguage() => state = (
    sort: state.sort,
    minRating: state.minRating,
    decade: state.decade,
    language: _next([
      null,
      ...ref.read(preferredLanguagesProvider),
    ], state.language),
    genre: state.genre,
  );

  /// A TMDB genre id, null for all.
  void setGenre(int? genre) => state = (
    sort: state.sort,
    minRating: state.minRating,
    decade: state.decade,
    language: state.language,
    genre: genre,
  );
}

/// Works of a list (one id per work), computed off the UI isolate: on a
/// huge playlist this groups more than a hundred thousand entries.
final workIdsProvider = FutureProvider.autoDispose
    .family<List<int>, (int, ContentKind, String?)>((ref, key) async {
      ref.watch(catalogRevisionProvider);
      // Two seconds for "all movies" of a huge playlist: kept a few minutes
      // after leaving it, so that coming back to a list is instant.
      final link = ref.keepAlive();
      Timer? release;
      ref
        ..onCancel(
          () => release = Timer(const Duration(minutes: 5), link.close),
        )
        ..onResume(() => release?.cancel())
        ..onDispose(() => release?.cancel());
      final (sourceId, kind, categoryId) = key;
      final (:sort, :minRating, :decade, :language, :genre) = ref.watch(
        workOrderProvider,
      );
      final path = ref.watch(dbPathProvider);
      if (path == null) {
        return ref
            .read(catalogStoreProvider)
            .workIds(
              sourceId,
              kind,
              categoryId: categoryId,
              sort: sort,
              minRating: minRating,
              decade: decade,
              language: language,
              genre: genre,
            );
      }
      // The isolate opens its own store: it needs the languages too, to put
      // the user's categories first.
      final languages = ref.watch(preferredLanguagesProvider);
      return _workIdsInIsolate(
        path,
        sourceId,
        kind,
        categoryId,
        languages,
        sort,
        minRating,
        decade,
        language,
        genre,
      );
    });

/// « Non vus » in the lists of films and series, for the time the app is
/// open.
final unseenOnlyProvider = NotifierProvider<UnseenOnly, bool>(UnseenOnly.new);

class UnseenOnly extends Notifier<bool> {
  @override
  bool build() => false;

  void toggle() => state = !state;
}

/// [workIdsProvider], less the works seen when « Non vus » is on: marking
/// one seen takes it out without computing the whole list again.
final shownWorkIdsProvider = Provider.autoDispose
    .family<AsyncValue<List<int>>, (int, ContentKind, String?)>((ref, key) {
      final ids = ref.watch(workIdsProvider(key));
      if (!ref.watch(unseenOnlyProvider)) return ids;
      ref.watch(userDataRevisionProvider);
      final seen = ref.watch(catalogStoreProvider).seenItemIds(key.$1, key.$2);
      return ids.whenData(
        (all) => [
          for (final id in all)
            if (!seen.contains(id)) id,
        ],
      );
    });

/// The visible categories of a source and their counts, for the channel,
/// film and series menus: kept while only favorites, progress or recent
/// channels change, read again when the catalog does (an edit of a
/// category bumps it too).
final categoriesProvider = Provider.autoDispose
    .family<List<CategoryEntry>, (int, ContentKind)>((ref, key) {
      ref.watch(catalogRevisionProvider);
      final (sourceId, kind) = key;
      return ref.watch(catalogStoreProvider).categories(sourceId, kind);
    });

/// Channels, films, series and episodes of a source, for its card in the
/// settings: off the UI isolate, again only when the catalog changes.
final sourceCountsProvider = FutureProvider.autoDispose
    .family<Map<ContentKind, int>, int>((ref, sourceId) async {
      ref.watch(catalogRevisionProvider);
      final path = ref.watch(dbPathProvider);
      if (path == null) {
        return ref.read(catalogStoreProvider).countsByKind(sourceId);
      }
      return Isolate.run(() {
        final store = CatalogStore.open(path);
        try {
          return store.countsByKind(sourceId);
        } finally {
          store.close();
        }
      });
    });

/// « Nouveautés »: the works the provider added last, off the UI isolate.
final newWorkIdsProvider = FutureProvider.autoDispose
    .family<List<int>, (int, ContentKind)>((ref, key) async {
      ref.watch(catalogRevisionProvider);
      final (sourceId, kind) = key;
      final path = ref.watch(dbPathProvider);
      if (path == null) {
        return ref.read(catalogStoreProvider).newWorkIds(sourceId, kind);
      }
      return Isolate.run(() {
        final store = CatalogStore.open(path);
        try {
          return store.newWorkIds(sourceId, kind);
        } finally {
          store.close();
        }
      });
    });

/// Top level: the closure sent to the isolate must not capture the
/// provider's state (a keep-alive link cannot be sent).
Future<List<int>> _workIdsInIsolate(
  String path,
  int sourceId,
  ContentKind kind,
  String? categoryId,
  List<String> languages,
  WorkSort sort,
  double? minRating,
  int? decade,
  String? language,
  int? genre,
) => Isolate.run(() {
  final store = CatalogStore.open(path)..preferredLanguages = languages;
  try {
    return store.workIds(
      sourceId,
      kind,
      categoryId: categoryId,
      sort: sort,
      minRating: minRating,
      decade: decade,
      language: language,
      genre: genre,
    );
  } finally {
    store.close();
  }
});

/// Where the TMDB matching stands.
class TmdbStatus {
  const TmdbStatus({
    this.hasKey = false,
    this.running = false,
    this.done = 0,
    this.total = 0,
    this.matched = 0,
    this.refreshing = 0,
    this.error,
    this.result,
  });

  final bool hasKey;
  final bool running;
  final int done;
  final int total;
  final int matched;

  /// The first [refreshing] of [total] complete works already matched.
  final int refreshing;
  final String? error;

  /// What the last search found, shown until the next one: without it a
  /// search with nothing new would end without a word.
  final String? result;

  TmdbStatus copyWith({
    bool? hasKey,
    bool? running,
    int? done,
    int? total,
    int? matched,
    int? refreshing,
    String? error,
    String? result,
  }) => TmdbStatus(
    hasKey: hasKey ?? this.hasKey,
    running: running ?? this.running,
    done: done ?? this.done,
    total: total ?? this.total,
    matched: matched ?? this.matched,
    refreshing: refreshing ?? this.refreshing,
    error: error,
    result: result,
  );
}

final tmdbControllerProvider = NotifierProvider<TmdbController, TmdbStatus>(
  TmdbController.new,
);

class TmdbController extends Notifier<TmdbStatus> {
  TmdbRunner? _runner;

  @override
  TmdbStatus build() {
    ref.onDispose(() => _runner?.stop());
    return const TmdbStatus(hasKey: builtInTmdbKey != '');
  }

  /// Key saved in the settings, else the one built into the release.
  Future<String?> key() async {
    final saved = await ref.read(sourceSecretsProvider).tmdbKey();
    return saved != null && saved.isNotEmpty
        ? saved
        : (builtInTmdbKey.isEmpty ? null : builtInTmdbKey);
  }

  /// Looks up the titles not matched yet. Does nothing without a key, or
  /// while an import of the catalog is running.
  Future<void> start() async {
    if (state.running) return;
    final path = ref.read(dbPathProvider);
    final key = await this.key();
    state = state.copyWith(hasKey: key != null);
    if (key == null || path == null) return;
    if (ref.read(importControllerProvider).values.any((s) => s.running)) {
      // Started again when the import finishes.
      state = state.copyWith(
        result: 'La recherche reprendra à la fin de la mise à jour.',
      );
      return;
    }
    state = state.copyWith(running: true, done: 0, total: 0, matched: 0);
    final runner = _runner = TmdbRunner.start(
      dbPath: path,
      key: key,
      language: ref.read(preferredLanguagesProvider).first,
    );
    final revision = ref.read(catalogRevisionProvider.notifier);
    var shown = 0;
    await for (final event in runner.events) {
      switch (event) {
        case TmdbProgressed(
          :final done,
          :final total,
          :final matched,
          :final refreshing,
        ):
          state = state.copyWith(
            done: done,
            total: total,
            matched: matched,
            refreshing: refreshing,
          );
          // Posters and merged works appear as the matching goes, without
          // reloading the lists too often.
          if (matched - shown >= 1000) {
            shown = matched;
            revision.bump();
          }
        case TmdbFinished(:final matched, :final total):
          state = state.copyWith(
            running: false,
            matched: matched,
            done: total,
            total: total,
            result: total == 0
                ? 'Aucun nouveau titre à reconnaître.'
                : 'Dernière recherche : $matched titres reconnus sur $total.',
          );
          if (matched > 0) revision.bump();
        case TmdbFailed(:final message):
          state = state.copyWith(running: false, error: message);
          if (state.matched > shown) revision.bump();
      }
    }
    _runner = null;
    if (state.running) state = state.copyWith(running: false);
  }

  void stop() {
    _runner?.stop();
    _runner = null;
    state = state.copyWith(running: false);
    ref.read(catalogRevisionProvider.notifier).bump();
  }

  /// Checks and saves a key (empty: forget it), then starts the matching.
  Future<String?> saveKey(String key) async {
    key = key.trim();
    if (key.isNotEmpty) {
      final client = TmdbClient(key);
      try {
        await client.check();
      } on TmdbException catch (e) {
        return e.isAuthError ? 'Clé refusée par TMDB.' : 'TMDB injoignable.';
      } finally {
        client.close();
      }
    }
    await ref.read(sourceSecretsProvider).saveTmdbKey(key);
    if (key.isEmpty && builtInTmdbKey.isEmpty) {
      stop();
      state = const TmdbStatus();
      return null;
    }
    unawaited(start());
    return null;
  }

  /// Matched titles in the catalog (for the settings).
  int matchedCount() =>
      ref
              .read(catalogStoreProvider)
              .db
              .select(
                'SELECT COUNT(*) FROM tmdb_matches WHERE tmdb_id IS NOT NULL',
              )
              .first
              .columnAt(0)
          as int;
}
