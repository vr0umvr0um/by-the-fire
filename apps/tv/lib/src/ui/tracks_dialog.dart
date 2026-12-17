import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_ui/btf_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/providers.dart';
import '../player/playback.dart';
import 'focus_tile.dart';
import 'player_extras.dart';

/// Audio and subtitle track choice, usable with the remote.
class TracksDialog extends StatelessWidget {
  const TracksDialog({
    super.key,
    required this.player,
    this.extra = const [],
    this.speed = false,
    this.sleepAt,
    this.onSleep,
    this.onAudio,
    this.onSubtitle,
  });

  final Playback player;

  /// Options shown above the tracks (favorite…).
  final List<Widget> extra;

  /// Offers the playback speed (movies and episodes, not live).
  final bool speed;

  /// When the sleep timer stops the playback; null when it is off.
  final DateTime? sleepAt;

  /// Sets (or, with null, turns off) the sleep timer; null hides it.
  final ValueChanged<Duration?>? onSleep;

  /// Told the language of the track chosen ([TrackPreference.none] for no
  /// subtitles), to play the next episodes with it.
  final ValueChanged<String>? onAudio;
  final ValueChanged<String>? onSubtitle;

  static const speeds = [0.75, 1.0, 1.25, 1.5, 2.0];

  /// `1×`, `1,25×`.
  static String speedLabel(double rate) =>
      '${rate.toString().replaceFirst(RegExp(r'\.0$'), '').replaceAll('.', ',')}×';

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
          title: _Title(player),
          content: SizedBox(
            width: 420,
            child: ListView(
              shrinkWrap: true,
              children: [
                ...extra,
                const _Header('Audio'),
                if (audio.isEmpty) const Text('Une seule piste audio.'),
                for (final (i, t) in audio.indexed)
                  tile(_label(t.title, t.language, t.id), t.id == audioId, () {
                    player.setAudioTrack(t);
                    if (t.language case final l?) onAudio?.call(l);
                  }, autofocus: extra.isEmpty && i == 0),
                const _Header('Sous-titres'),
                tile('Aucun', subtitleId == 'no', () {
                  player.setSubtitleTrack(SubtitleTrack.no());
                  onSubtitle?.call(TrackPreference.none);
                }, autofocus: extra.isEmpty && audio.isEmpty),
                for (final t in subs)
                  tile(
                    _label(t.title, t.language, t.id),
                    t.id == subtitleId,
                    () {
                      player.setSubtitleTrack(t);
                      if (t.language case final l?) onSubtitle?.call(l);
                    },
                  ),
                const _LookOptions(),
                if (speed) ...[
                  const _Header('Vitesse'),
                  StreamBuilder<double>(
                    stream: player.stream.rate,
                    initialData: player.state.rate,
                    builder: (context, _) => Wrap(
                      spacing: 4,
                      runSpacing: 4,
                      children: [
                        for (final s in speeds)
                          FocusTile(
                            selected: (player.state.rate - s).abs() < 0.01,
                            onTap: () => player.setRate(s),
                            child: Text(
                              speedLabel(s),
                              style: TextStyle(
                                color: (player.state.rate - s).abs() < 0.01
                                    ? BtfColors.rose
                                    : null,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
                if (onSleep != null) ...[
                  _Header(
                    sleepAt == null
                        ? 'Mise en veille'
                        : 'Mise en veille · arrêt à ${formatClock(sleepAt!)}',
                  ),
                  tile('Désactivée', sleepAt == null, () {
                    onSleep!(null);
                    Navigator.of(context).pop();
                  }),
                  for (final d in SleepTimer.choices)
                    tile('Dans ${sleepLabel(d)}', false, () {
                      onSleep!(d);
                      Navigator.of(context).pop();
                    }),
                ],
                _Details(player),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// The subtitles' look, kept in the settings.
final subtitleLookProvider =
    NotifierProvider<SubtitleLookSetting, SubtitleLook>(
      SubtitleLookSetting.new,
    );

class SubtitleLookSetting extends Notifier<SubtitleLook> {
  @override
  SubtitleLook build() {
    final store = ref.watch(catalogStoreProvider);
    T? known<T>(List<T> values, T? value) =>
        values.contains(value) ? value : null;
    return SubtitleLook(
      scale: double.tryParse(store.setting(SubtitleLook.scaleKey) ?? '') ?? 1,
      band: store.setting(SubtitleLook.bandKey) == 'true',
      lift:
          known(
            SubtitleLook.lifts,
            double.tryParse(store.setting(SubtitleLook.liftKey) ?? ''),
          ) ??
          SubtitleLook.lifts.first,
      color:
          known(
            SubtitleLook.colors,
            int.tryParse(store.setting(SubtitleLook.colorKey) ?? ''),
          ) ??
          SubtitleLook.colors.first,
    );
  }

  void set({double? scale, bool? band, double? lift, int? color}) {
    final store = ref.read(catalogStoreProvider);
    final next = SubtitleLook(
      scale: scale ?? state.scale,
      band: band ?? state.band,
      lift: lift ?? state.lift,
      color: color ?? state.color,
    );
    store
      ..setSetting(SubtitleLook.scaleKey, '${next.scale}')
      ..setSetting(SubtitleLook.bandKey, '${next.band}')
      ..setSetting(SubtitleLook.liftKey, '${next.lift}')
      ..setSetting(SubtitleLook.colorKey, '${next.color}');
    state = next;
  }
}

class _LookOptions extends ConsumerWidget {
  const _LookOptions();

  static const _names = ['Petits', 'Normaux', 'Grands', 'Très grands'];
  static const _heights = ['En bas', 'Plus haut', 'Haut'];
  static const _colors = ['Blancs', 'Jaunes', 'Bleu clair'];

  /// One line of choices; the chosen one in rose.
  static Widget _choices<T>(
    List<T> values,
    List<String> names,
    bool Function(T) chosen,
    void Function(T) pick,
  ) => Wrap(
    spacing: 4,
    runSpacing: 4,
    children: [
      for (final (i, v) in values.indexed)
        FocusTile(
          selected: chosen(v),
          onTap: () => pick(v),
          child: Text(
            names[i],
            style: TextStyle(
              color: chosen(v) ? BtfColors.rose : null,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
    ],
  );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final look = ref.watch(subtitleLookProvider);
    final setting = ref.read(subtitleLookProvider.notifier);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _Header('Aspect des sous-titres'),
        _choices(
          SubtitleLook.scales,
          _names,
          (s) => (look.scale - s).abs() < 0.01,
          (s) => setting.set(scale: s),
        ),
        const SizedBox(height: 4),
        _choices(
          SubtitleLook.lifts,
          _heights,
          (l) => l == look.lift,
          (l) => setting.set(lift: l),
        ),
        const SizedBox(height: 4),
        _choices(
          SubtitleLook.colors,
          _colors,
          (c) => c == look.color,
          (c) => setting.set(color: c),
        ),
        _Toggle(
          label: 'Fond sombre derrière le texte',
          on: look.band,
          onTap: () => setting.set(band: !look.band),
        ),
      ],
    );
  }
}

class _Toggle extends StatelessWidget {
  const _Toggle({required this.label, required this.on, required this.onTap});

  final String label;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => FocusTile(
    selected: on,
    onTap: onTap,
    child: Row(
      children: [
        Icon(
          on ? Icons.check_box : Icons.check_box_outline_blank,
          size: 18,
          color: on ? BtfColors.rose : BtfColors.blush,
        ),
        const SizedBox(width: 12),
        Expanded(child: Text(label)),
      ],
    ),
  );
}

/// « Options », then the badges of what plays (Full HD, 5.1, 50 i/s).
class _Title extends StatelessWidget {
  const _Title(this.player);

  final Playback player;

  @override
  Widget build(BuildContext context) => FutureBuilder<StreamDetails>(
    future: player.details(),
    builder: (context, snapshot) => Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        const Text('Options'),
        const SizedBox(width: 12),
        for (final b in snapshot.data?.badges ?? const <String>[])
          InfoTag(b, strong: true),
      ],
    ),
  );
}

/// « Flux »: what plays, read when the options open.
class _Details extends StatelessWidget {
  const _Details(this.player);

  final Playback player;

  @override
  Widget build(BuildContext context) => FutureBuilder<StreamDetails>(
    future: player.details(),
    builder: (context, snapshot) {
      final lines = snapshot.data?.lines ?? const [];
      if (lines.isEmpty) return const SizedBox.shrink();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _Header('Flux'),
          for (final l in lines)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
              child: Text(l, style: const TextStyle(color: BtfColors.blush)),
            ),
        ],
      );
    },
  );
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
