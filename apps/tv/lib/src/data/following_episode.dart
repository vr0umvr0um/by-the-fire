import 'package:btf_catalog/btf_catalog.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../ui/vod_player_screen.dart' show VodEntry;
import 'providers.dart';
import 'watch.dart';

/// The episode after an episode, in the same version when there is one;
/// null after the last. Asks the provider (Xtream): throws when offline.
final followingEpisodeProvider = Provider<Future<VodEntry?> Function(VodEntry)>(
  (ref) => (e) async {
    final parent = e.parentId;
    if (parent == null) {
      return followingInPlaylist(ref.read(catalogStoreProvider), e);
    }
    final details = await withXtream(
      ref,
      e.sourceId,
      (c) => c.seriesInfo(parent),
    );
    return details == null ? null : followingInSeries(details, e);
  },
);

VodEntry? followingInSeries(SeriesDetails details, VodEntry e) {
  final episodes = [for (final s in details.seasons.values) ...s];
  final at = episodes.indexWhere((x) => x.id == e.externalId);
  if (at < 0 || at + 1 == episodes.length) return null;
  final next = episodes[at + 1];
  return VodEntry(
    sourceId: e.sourceId,
    kind: e.kind,
    externalId: next.id,
    groupKey: e.groupKey,
    title: e.title,
    subtitle: '${next.code} · ${next.title}',
    container: next.container,
    parentId: e.parentId,
    watch: switch (e.watch) {
      final t? => WatchTarget.episode(t.tmdbId, next.season, next.number),
      null => null,
    },
  );
}

/// M3U: the playlist lists every version of every episode.
VodEntry? followingInPlaylist(CatalogStore store, VodEntry e) {
  final all = store.versions(e.sourceId, e.kind, e.groupKey);
  final current = all.where((x) => x.externalId == e.externalId).firstOrNull;
  if (current == null) return null;
  int rank(CatalogItem x) => (x.season ?? 0) * 100000 + (x.episode ?? 0);
  final after = [
    for (final x in all)
      if (rank(x) > rank(current)) x,
  ]..sort((a, b) => rank(a).compareTo(rank(b)));
  if (after.isEmpty) return null;
  final candidates = after.where((x) => rank(x) == rank(after.first));
  final version = versionLabel(current);
  final next =
      candidates.where((x) => versionLabel(x) == version).firstOrNull ??
      candidates.first;
  return playlistEpisode(next, next);
}

/// An M3U episode to play; [series] knows the TMDB entry.
VodEntry playlistEpisode(CatalogItem e, CatalogItem series) => VodEntry(
  sourceId: e.sourceId,
  kind: ContentKind.episode,
  externalId: e.externalId,
  groupKey: e.groupKey,
  title: e.title,
  subtitle: '${episodeCode(e)} · ${versionLabel(e)}',
  url: e.url,
  watch: episodeTarget(series, e.season, e.episode),
);

/// `S01E02`.
String episodeCode(CatalogItem e) =>
    'S${(e.season ?? 0).toString().padLeft(2, '0')}'
    'E${(e.episode ?? 0).toString().padLeft(2, '0')}';

/// Languages, subtitles and quality.
String versionLabel(CatalogItem v) => [
  for (final l in v.audio) languageLabel(l),
  for (final l in v.subtitles) 'ST ${languageLabel(l)}',
  ...v.quality,
].join(' ');
