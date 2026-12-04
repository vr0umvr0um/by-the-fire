import 'dart:io';
import 'dart:isolate';

import 'package:btf_catalog/btf_catalog.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../platform/form_factor.dart';
import 'import_runner.dart';
import 'source_secrets.dart';

/// Set in `main` once the device is known.
final formFactorProvider = Provider<FormFactor>(
  (ref) => throw UnimplementedError('formFactorProvider not overridden'),
);

/// Path of the catalog database, set in `main`. Null in tests: the catalog
/// is then in memory and every query runs on the UI isolate.
final dbPathProvider = Provider<String?>((ref) => null);

/// UI-side connection to the catalog (reads, small writes). Imports use
/// their own connection in a background isolate.
final catalogStoreProvider = Provider<CatalogStore>((ref) {
  final path = ref.watch(dbPathProvider);
  final store = path == null
      ? CatalogStore.inMemory()
      : CatalogStore.open(path);
  ref.onDispose(store.close);
  return store;
});

final sourceSecretsProvider = Provider<SourceSecrets>((ref) => SourceSecrets());

/// Bumped each time imported data changes: lists watching it reload.
final catalogRevisionProvider = NotifierProvider<CatalogRevision, int>(
  CatalogRevision.new,
);

class CatalogRevision extends Notifier<int> {
  @override
  int build() => 0;

  void bump() => state++;
}

/// Bumped when favorites or playback progress change (cheaper than a
/// catalog reload).
final userDataRevisionProvider = NotifierProvider<CatalogRevision, int>(
  CatalogRevision.new,
);

/// Languages shown first (versions, search). From the device language,
/// French otherwise.
final preferredLanguagesProvider = Provider<List<String>>((ref) {
  final device = Platform.localeName.split(RegExp('[_-]')).first.toLowerCase();
  return {if (device.length == 2) device, 'fr'}.toList();
});

/// Kind of the "Séries" tab: Xtream lists series, M3U lists episodes.
ContentKind seriesKindOf(CatalogSource source) =>
    source.kind == SourceKind.xtream ? ContentKind.series : ContentKind.episode;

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
  final client = XtreamClient(credentials, retries: 1);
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
      }
    }
  }

  /// Refreshes the sources whose data is older than [maxAge].
  void refreshStale() {
    final store = ref.read(catalogStoreProvider);
    final now = DateTime.now();
    for (final source in ref.read(sourcesProvider)) {
      final last = store.lastRefresh(source.id, ContentKind.live);
      if (last == null || now.difference(last) > maxAge) refresh(source.id);
    }
  }
}

String kindLabel(ContentKind kind) => switch (kind) {
  ContentKind.live => 'Direct',
  ContentKind.movie => 'Films',
  ContentKind.series => 'Séries',
  ContentKind.episode => 'Épisodes',
};

/// Works of a list (one id per work), computed off the UI isolate: on a
/// huge playlist this groups more than a hundred thousand entries.
final workIdsProvider = FutureProvider.autoDispose
    .family<List<int>, (int, ContentKind, String?)>((ref, key) async {
      ref.watch(catalogRevisionProvider);
      final (sourceId, kind, categoryId) = key;
      final path = ref.watch(dbPathProvider);
      if (path == null) {
        return ref
            .read(catalogStoreProvider)
            .workIds(sourceId, kind, categoryId: categoryId);
      }
      return Isolate.run(() {
        final store = CatalogStore.open(path);
        try {
          return store.workIds(sourceId, kind, categoryId: categoryId);
        } finally {
          store.close();
        }
      });
    });
