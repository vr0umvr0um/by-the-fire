import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_ui/btf_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

import '../data/providers.dart';
import 'focus_tile.dart';

/// Audio and subtitle track choice, usable with the remote.
class TracksDialog extends StatelessWidget {
  const TracksDialog({super.key, required this.player, this.extra = const []});

  final Player player;

  /// Options shown above the tracks (favorite…).
  final List<Widget> extra;

  static String _label(String? title, String? language, String id) {
    final parts = [?language?.toUpperCase(), ?title];
    return parts.isEmpty ? 'Piste $id' : parts.join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<Track>(
      stream: player.stream.track,
      initialData: player.state.track,
      builder: (context, _) {
        final tracks = player.state.tracks;
        final current = player.state.track;
        final audio = tracks.audio.where((t) => t.id != 'auto' && t.id != 'no');
        final subs = tracks.subtitle.where(
          (t) => t.id != 'auto' && t.id != 'no',
        );
        // "auto" (nothing chosen yet): the player plays the first audio
        // track and shows no subtitles; say so instead of ticking nothing.
        final audioId = current.audio.id == 'auto' && audio.isNotEmpty
            ? audio.first.id
            : current.audio.id;
        final subtitleId = current.subtitle.id == 'auto'
            ? 'no'
            : current.subtitle.id;
        Widget tile(
          String label,
          bool selected,
          VoidCallback onTap, {
          bool autofocus = false,
        }) => FocusTile(
          autofocus: autofocus,
          selected: selected,
          onTap: onTap,
          child: Row(
            children: [
              Icon(
                selected ? Icons.radio_button_checked : Icons.radio_button_off,
                size: 18,
                color: selected ? BtfColors.rose : BtfColors.blush,
              ),
              const SizedBox(width: 12),
              Expanded(child: Text(label)),
            ],
          ),
        );
        return AlertDialog(
          title: const Text('Options'),
          content: SizedBox(
            width: 420,
            child: ListView(
              shrinkWrap: true,
              children: [
                ...extra,
                const _Header('Audio'),
                if (audio.isEmpty) const Text('Une seule piste audio.'),
                for (final (i, t) in audio.indexed)
                  tile(
                    _label(t.title, t.language, t.id),
                    t.id == audioId,
                    () => player.setAudioTrack(t),
                    autofocus: extra.isEmpty && i == 0,
                  ),
                const _Header('Sous-titres'),
                tile(
                  'Aucun',
                  subtitleId == 'no',
                  () => player.setSubtitleTrack(SubtitleTrack.no()),
                  autofocus: extra.isEmpty && audio.isEmpty,
                ),
                for (final t in subs)
                  tile(
                    _label(t.title, t.language, t.id),
                    t.id == subtitleId,
                    () => player.setSubtitleTrack(t),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _Header extends StatelessWidget {
  const _Header(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 12, 4, 6),
    child: Text(
      text,
      style: const TextStyle(
        color: BtfColors.rose,
        fontWeight: FontWeight.w600,
      ),
    ),
  );
}

/// "Add to favorites" line, for a channel (by its id) or a work (by its
/// group key).
class FavoriteOption extends ConsumerStatefulWidget {
  const FavoriteOption({
    super.key,
    required this.kind,
    required this.item,
    this.autofocus = true,
  });

  final ContentKind kind;
  final CatalogItem item;
  final bool autofocus;

  @override
  ConsumerState<FavoriteOption> createState() => _FavoriteOptionState();
}

class _FavoriteOptionState extends ConsumerState<FavoriteOption> {
  String get _key => widget.kind == ContentKind.live
      ? widget.item.externalId
      : widget.item.groupKey;

  @override
  Widget build(BuildContext context) {
    final store = ref.watch(catalogStoreProvider);
    ref.watch(userDataRevisionProvider);
    final favorite = store.isFavorite(widget.item.sourceId, widget.kind, _key);
    return FocusTile(
      autofocus: widget.autofocus,
      onTap: () {
        store.setFavorite(widget.item.sourceId, widget.kind, _key, !favorite);
        ref.read(userDataRevisionProvider.notifier).bump();
      },
      child: Row(
        children: [
          Icon(
            favorite ? Icons.star : Icons.star_border,
            size: 20,
            color: favorite ? BtfColors.rose : BtfColors.blush,
          ),
          const SizedBox(width: 12),
          Text(favorite ? 'Retirer des favoris' : 'Ajouter aux favoris'),
        ],
      ),
    );
  }
}
