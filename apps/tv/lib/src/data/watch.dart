import 'dart:io';

import 'package:btf_catalog/btf_catalog.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../platform/form_factor.dart';
import 'providers.dart';

/// How this device signs the journal: `TV`, `Téléphone` or `PC`, with the
/// machine name when it has one.
final deviceNameProvider = Provider<String>((ref) {
  final kind = switch (ref.watch(formFactorProvider)) {
    FormFactor.tv => 'TV',
    FormFactor.mobile => 'Téléphone',
    FormFactor.desktop => 'PC',
  };
  String host;
  try {
    host = Platform.localHostname;
  } on Object {
    host = '';
  }
  return host.isEmpty || host == 'localhost' ? kind : '$kind · $host';
});

/// The journal entry of a movie, if TMDB knows it.
WatchTarget? movieTarget(CatalogItem movie) {
  final id = movie.tmdb?.id;
  return id == null || movie.kind != ContentKind.movie
      ? null
      : WatchTarget.movie(id);
}

/// The journal entry of an episode of [series] (any version of it, or one
/// of its M3U episodes), if TMDB knows the series.
WatchTarget? episodeTarget(CatalogItem series, int? season, int? episode) {
  final id = series.tmdb?.id;
  if (id == null || season == null || episode == null) return null;
  return WatchTarget.episode(id, season, episode);
}

/// Whether a movie or an episode counts as watched: the journal has the
/// last word, else the playback position (works without a TMDB entry).
bool isWatched(
  Map<WatchTarget, bool> journal,
  WatchTarget? target,
  PlaybackProgress? progress,
) {
  if (target != null) {
    final state = journal[target];
    if (state != null) return state;
  }
  return progress?.finished ?? false;
}

/// Marks by hand, from the detail page. The playback position follows;
/// without a TMDB entry, it is the only trace (no journal entry).
void setWatched(
  WidgetRef ref, {
  required bool watched,
  WatchTarget? target,
  String? title,
  int? sourceId,
  ContentKind? kind,
  String? externalId,
  String? groupKey,
  String? label,
  String? parentId,
}) {
  final store = ref.read(catalogStoreProvider);
  if (target != null) {
    store.logWatch(
      target,
      device: ref.read(deviceNameProvider),
      watched: watched,
      title: title,
    );
  }
  if (sourceId != null && kind != null && externalId != null) {
    // Watched: out of "continue watching" too.
    if (watched) {
      store.saveProgress(
        PlaybackProgress(
          sourceId: sourceId,
          kind: kind,
          externalId: externalId,
          groupKey: groupKey ?? externalId,
          label: label,
          parentId: parentId,
          position: const Duration(minutes: 1),
          duration: const Duration(minutes: 1),
          updatedAt: DateTime.now(),
        ),
      );
    } else if (!watched) {
      store.clearProgress(sourceId, kind, externalId);
    }
  }
  ref.read(userDataRevisionProvider.notifier).bump();
}
