import 'dart:async';

import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_ui/btf_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/providers.dart';
import '../platform/display_rate.dart';
import '../platform/form_factor.dart';
import '../platform/player_window.dart';
import '../player/playback.dart';
import 'focus_tile.dart';
import 'fullscreen.dart';

/// Setting: how far the arrows, the buttons and a double tap jump in a
/// film or an episode, in seconds.
const seekStepKey = 'tv.vod.step';
const seekSteps = [5, 10, 30, 60];

Duration seekStepOf(CatalogStore store) => Duration(
  seconds: switch (int.tryParse(store.setting(seekStepKey) ?? '')) {
    final s? when seekSteps.contains(s) => s,
    _ => 10,
  },
);

/// Setting: how long the player's bar stays without a key pressed, in
/// seconds.
const overlayDelayKey = 'tv.player.overlay';
const overlayDelays = [2, 4, 8, 15];

Duration overlayDelayOf(CatalogStore store) => Duration(
  seconds: switch (int.tryParse(store.setting(overlayDelayKey) ?? '')) {
    final s? when overlayDelays.contains(s) => s,
    _ => 4,
  },
);

/// The icon of a jump of [step]: « 10 » in a round arrow, or a double
/// arrow past 30 s.
IconData seekIcon(Duration step, {required bool forward}) =>
    switch (step.inSeconds) {
      5 => forward ? Icons.forward_5 : Icons.replay_5,
      10 => forward ? Icons.forward_10 : Icons.replay_10,
      30 => forward ? Icons.forward_30 : Icons.replay_30,
      _ => forward ? Icons.fast_forward : Icons.fast_rewind,
    };

/// What the channel player and the VOD player share around the picture:
/// full screen, the small window (Windows), picture in picture (phone), the
/// media keys and the sleep timer.
mixin PlayerChrome<T extends ConsumerStatefulWidget> on ConsumerState<T> {
  Playback get player;
  CatalogStore get store;

  /// Shows the controls, for a while unless [keep].
  void showOverlay({bool keep = false});

  /// A media key: `playPause`, `next`, `previous` or `stop`.
  void onMediaKey(String key);

  DisplayRate? _rate;
  PlayerWindow? _window;
  bool _phone = false;

  /// Phone: in the system's small picture, without controls.
  bool inPip = false;

  /// To call from `initState`, before anything is opened.
  void attachChrome() {
    final formFactor = ref.read(formFactorProvider);
    // On a TV, the screen's refresh rate follows the video (Réglages).
    _rate = DisplayRate.follow(
      player,
      enabled: formFactor.isTv && store.setting(matchRateKey) != 'false',
    );
    _window = PlayerWindow.follow(
      player,
      pip: formFactor.isMobile,
      onPip: (on) {
        if (mounted) setState(() => inPip = on);
      },
    );
    player.setDeinterlace(store.setting(deinterlaceKey) == 'true');
    player.setPassthrough(store.setting(passthroughKey) == 'true');
    holdMediaKeys(onMediaKey);
    _phone = formFactor.isMobile;
    if (_phone) hideSystemBars();
  }

  /// To call from `dispose`, before the player goes.
  void detachChrome() {
    sleepTimer.cancel();
    releaseMediaKeys(onMediaKey);
    if (_phone) showSystemBars();
    if (isFullscreen) setFullscreen(false);
    if (isSmall) setWindowPip(false, store);
    _rate?.leave();
    _window?.leave();
  }

  bool isFullscreen = false;

  /// Windows: shrunk into a small window over the others.
  bool isSmall = false;

  late final sleepTimer = SleepTimer(
    onWarn: () {
      if (mounted) setState(() => sleepWarning = true);
    },
    onSleep: () {
      player.pause();
      if (mounted) Navigator.of(context).maybePop();
    },
  );
  bool sleepWarning = false;

  void setSleep(Duration? after) {
    sleepTimer.set(after);
    setState(() => sleepWarning = false);
  }

  Future<void> toggleFullscreen() async {
    if (ref.read(formFactorProvider) != FormFactor.desktop) return;
    if (isSmall) return toggleSmall();
    setState(() => isFullscreen = !isFullscreen);
    await setFullscreen(
      isFullscreen,
      screen: int.tryParse(store.setting(fullscreenScreenKey) ?? ''),
    );
    // The controls in sight (and clickable) right after the change.
    if (mounted) showOverlay();
  }

  /// Windows: the player in a small window over the others, or back.
  Future<void> toggleSmall() async {
    if (ref.read(formFactorProvider) != FormFactor.desktop) return;
    setState(() {
      isSmall = !isSmall;
      isFullscreen = false;
    });
    await setWindowPip(isSmall, store);
    if (mounted) showOverlay();
  }
}

/// The player's controls over the picture. Hidden, their buttons cannot
/// take the focus.
class PlayerControls extends StatelessWidget {
  const PlayerControls({super.key, required this.visible, required this.child});

  final bool visible;
  final Widget child;

  @override
  Widget build(BuildContext context) => AnimatedOpacity(
    opacity: visible ? 1 : 0,
    duration: const Duration(milliseconds: 200),
    child: IgnorePointer(
      ignoring: !visible,
      child: ExcludeFocus(
        excluding: !visible,
        child: RemoteButtons(child: child),
      ),
    ),
  );
}

/// « Chargement… » or an error, in the middle of the picture.
class PlayerStatus extends StatelessWidget {
  const PlayerStatus(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Center(
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
      decoration: BoxDecoration(
        color: Colors.black54,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(text, textAlign: TextAlign.center),
    ),
  );
}

/// Stops the playback after a while (falling asleep in front of a
/// series): a warning a minute before, then [onSleep].
class SleepTimer {
  SleepTimer({required this.onWarn, required this.onSleep});

  final VoidCallback onWarn;
  final VoidCallback onSleep;

  static const choices = [
    Duration(minutes: 15),
    Duration(minutes: 30),
    Duration(minutes: 60),
    Duration(minutes: 90),
  ];
  static const _warning = Duration(minutes: 1);

  Timer? _warn;
  Timer? _sleep;

  /// When the playback stops; null when the timer is off.
  DateTime? get at => _at;
  DateTime? _at;

  void set(Duration? after) {
    cancel();
    if (after == null) return;
    _at = DateTime.now().add(after);
    if (after > _warning) _warn = Timer(after - _warning, onWarn);
    _sleep = Timer(after, () {
      _at = null;
      onSleep();
    });
  }

  void cancel() {
    _warn?.cancel();
    _sleep?.cancel();
    _at = null;
  }
}

/// Windows: mpv removes the combs of interlaced channels.
const deinterlaceKey = 'tv.deinterlace';

/// Windows: mpv leaves Dolby and DTS to the amplifier.
const passthroughKey = 'tv.passthrough';

/// "30 min" or "1 h 30".
String sleepLabel(Duration d) {
  final h = d.inHours, m = d.inMinutes % 60;
  if (h == 0) return '$m min';
  return m == 0 ? '$h h' : '$h h ${m.toString().padLeft(2, '0')}';
}

/// A message over the picture with its choices (next episode, sleep
/// warning). Buttons for touch and mouse; the remote uses OK and Back.
class PlayerBanner extends StatelessWidget {
  const PlayerBanner({
    super.key,
    required this.text,
    this.hint,
    this.actions = const [],
  });

  final String text;

  /// The remote keys, e.g. "OK : lire maintenant · Retour : annuler".
  final String? hint;
  final List<(String, VoidCallback)> actions;

  @override
  Widget build(BuildContext context) => Align(
    alignment: const Alignment(0, 0.55),
    child: Container(
      constraints: const BoxConstraints(maxWidth: 520),
      margin: const EdgeInsets.symmetric(horizontal: 24),
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 10),
      decoration: BoxDecoration(
        color: BtfColors.night.withValues(alpha: 0.92),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: BtfColors.rose, width: 1.5),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            text,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
          ),
          if (hint != null) ...[
            const SizedBox(height: 4),
            Text(
              hint!,
              textAlign: TextAlign.center,
              style: const TextStyle(color: BtfColors.blush, fontSize: 13),
            ),
          ],
          if (actions.isNotEmpty)
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 8,
              children: [
                for (final (label, onTap) in actions)
                  ExcludeFocus(
                    child: TextButton(onPressed: onTap, child: Text(label)),
                  ),
              ],
            ),
        ],
      ),
    ),
  );
}

/// « Passer le générique », opening or closing: leaves on its own after
/// five seconds, as with « Rester ».
class SkipBanner extends StatefulWidget {
  const SkipBanner({
    super.key,
    required this.text,
    this.hint,
    required this.onSkip,
    required this.onStay,
  });

  final String text;
  final String? hint;
  final VoidCallback onSkip;
  final VoidCallback onStay;

  @override
  State<SkipBanner> createState() => _SkipBannerState();
}

class _SkipBannerState extends State<SkipBanner> {
  late final Timer _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer(const Duration(seconds: 5), () => widget.onStay());
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PlayerBanner(
    text: widget.text,
    hint: widget.hint,
    actions: [
      ('Passer le générique', widget.onSkip),
      ('Rester', widget.onStay),
    ],
  );
}

/// A clearer message than the player's raw error, without the address
/// (it may hold the credentials).
String playbackErrorMessage(String? error, {required bool live}) {
  final e = (error ?? '').toLowerCase();
  const retry = 'OK pour réessayer.';
  if (e.contains('401') || e.contains('403') || e.contains('forbidden')) {
    return 'Le fournisseur refuse l’accès (abonnement expiré ou trop '
        'd’écrans en même temps ?). $retry';
  }
  if (e.contains('404') || e.contains('not found')) {
    return live
        ? 'Cette chaîne n’existe plus chez le fournisseur. $retry'
        : 'Ce titre n’existe plus chez le fournisseur. $retry';
  }
  if (e.contains('timed out') ||
      e.contains('timeout') ||
      e.contains('connection refused') ||
      e.contains('could not resolve') ||
      e.contains('network')) {
    return 'Le serveur ne répond pas : vérifie la connexion Internet. $retry';
  }
  if (e.contains('codec') || e.contains('decoder') || e.contains('format')) {
    return 'Format vidéo non pris en charge par cet appareil. $retry';
  }
  return live ? 'Flux indisponible. $retry' : 'Lecture impossible. $retry';
}

/// Asks for a time to go to in a film or an episode (« 1:23:00 »). Null
/// when left.
Future<Duration?> askPlayTime(BuildContext context) =>
    showDialog<Duration>(context: context, builder: (_) => const _PlayTime());

class _PlayTime extends StatefulWidget {
  const _PlayTime();

  @override
  State<_PlayTime> createState() => _PlayTimeState();
}

class _PlayTimeState extends State<_PlayTime> {
  final _text = TextEditingController();
  bool _wrong = false;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _go() {
    final at = parsePlayTime(_text.text);
    if (at == null) {
      setState(() => _wrong = true);
    } else {
      Navigator.of(context).pop(at);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Aller à'),
    content: TextField(
      controller: _text,
      autofocus: true,
      keyboardType: TextInputType.datetime,
      decoration: InputDecoration(
        hintText: '1:23:00',
        errorText: _wrong ? 'Exemples : 1:23:00, 45:10, 1h05, 45' : null,
      ),
      onSubmitted: (_) => _go(),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Annuler'),
      ),
      FilledButton(onPressed: _go, child: const Text('Aller')),
    ],
  );
}

/// Back in a player: Escape or Backspace on a computer, Back on a remote.
final playerBackKeys = {
  LogicalKeyboardKey.escape,
  LogicalKeyboardKey.backspace,
  LogicalKeyboardKey.browserBack,
  LogicalKeyboardKey.goBack,
};

/// The buttons of a player bar: a rose ring when the remote is on them.
class RemoteButtons extends StatelessWidget {
  const RemoteButtons({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Theme(
    data: Theme.of(context).copyWith(
      iconButtonTheme: IconButtonThemeData(style: focusRing),
      textButtonTheme: TextButtonThemeData(style: focusRing),
    ),
    child: child,
  );
}
