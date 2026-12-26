import 'package:btf_catalog/btf_catalog.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../ui/vod_player_screen.dart' show VodEntry;
import 'providers.dart';

/// The episode after an episode, in the same version when there is one;
/// null after the last. Asks the provider: throws when offline.
final followingEpisodeProvider = Provider<Future<VodEntry?> Function(VodEntry)>(
  (ref) => (e) async {
    final parent = e.parentId;
    if (parent == null) return null;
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

/// Languages, subtitles and quality.
String versionLabel(CatalogItem v) => [
  for (final l in v.audio) languageLabel(l),
  for (final l in v.subtitles) 'ST ${languageLabel(l)}',
  ...v.quality,
].join(' ');
