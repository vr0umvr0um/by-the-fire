import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_common/btf_common.dart';
import 'package:btf_ui/btf_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

/// « Disponible dans ta playlist »: the index the IPTV shares by the
/// synchronisation.
final availabilityProvider =
    Provider<Map<(TmdbKind, int), List<PlaylistVersion>>>((ref) {
      ref.watch(userDataRevisionProvider);
      return ref.watch(catalogStoreProvider).availability();
    });

/// The link « Regarder » opens in By The Fire TV.
Uri watchUri(TmdbKind kind, int id, {int? season, int? episode}) => Uri(
  scheme: 'bythefire',
  host: 'open',
  path: '/watch',
  queryParameters: {
    'kind': kind.name,
    'tmdb': '$id',
    if (season != null) 's': '$season',
    if (episode != null) 'e': '$episode',
  },
);

/// Opening a link: the system, replaced in the tests.
final linkOpenerProvider = Provider<Future<bool> Function(Uri)>(
  (ref) =>
      (uri) => launchUrl(uri, mode: LaunchMode.externalApplication),
);

/// « Dans ta playlist · FR, EN », or nothing.
String? availabilityLine(List<PlaylistVersion>? versions) {
  if (versions == null || versions.isEmpty) return null;
  final languages = {
    for (final v in versions) ...v.languages.map(languageLabel),
  };
  final where = versions.length == 1
      ? 'Dans ta playlist « ${versions.single.source} »'
      : 'Dans tes playlists';
  return languages.isEmpty ? where : '$where · ${languages.join(', ')}';
}

/// The line under the title of a work in the playlist, with « Regarder ».
class PlaylistBar extends ConsumerWidget {
  const PlaylistBar({
    super.key,
    required this.kind,
    required this.id,
    this.episode,
  });

  final TmdbKind kind;
  final int id;

  /// For a series: the episode « Regarder » goes to.
  final ShowEpisode? episode;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final line = availabilityLine(ref.watch(availabilityProvider)[(kind, id)]);
    if (line == null) return const SizedBox.shrink();
    final e = episode;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: Wrap(
        spacing: 12,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.live_tv, size: 18, color: BtfColors.rose),
              const SizedBox(width: 6),
              Flexible(child: Text(line)),
            ],
          ),
          FilledButton.icon(
            icon: const Icon(Icons.play_arrow),
            label: Text(e == null ? 'Regarder' : 'Regarder ${e.code}'),
            onPressed: () async {
              final ok = await ref.read(linkOpenerProvider)(
                watchUri(kind, id, season: e?.season, episode: e?.number),
              );
              if (!ok && context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text(
                      'By The Fire TV n’est pas installée sur ce téléphone.',
                    ),
                  ),
                );
              }
            },
          ),
        ],
      ),
    );
  }
}

/// A small mark in the lists: the playlist has it.
class PlaylistMark extends ConsumerWidget {
  const PlaylistMark({
    super.key,
    required this.kind,
    required this.id,
    this.languages = false,
  });

  final TmdbKind kind;
  final int id;

  /// « FR, EN » next to the mark.
  final bool languages;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final versions = ref.watch(availabilityProvider)[(kind, id)];
    final line = availabilityLine(versions);
    if (line == null) return const SizedBox.shrink();
    const icon = Icon(Icons.live_tv, size: 18, color: BtfColors.rose);
    final codes = {
      for (final v in versions!) ...v.languages.map(languageLabel),
    };
    return Tooltip(
      message: line,
      child: !languages || codes.isEmpty
          ? icon
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                icon,
                const SizedBox(width: 4),
                Text(
                  codes.join(', '),
                  style: const TextStyle(fontSize: 12, color: BtfColors.blush),
                ),
              ],
            ),
    );
  }
}
