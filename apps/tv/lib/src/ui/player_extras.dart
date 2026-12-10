import 'dart:async';

import 'dart:io';

import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_ui/btf_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/providers.dart';
import '../platform/form_factor.dart';
import '../player/playback.dart';
import 'fullscreen.dart';

/// What the channel player and the VOD player share around the picture:
/// full screen, the small window (Windows) and the sleep timer.
mixin PlayerChrome<T extends ConsumerStatefulWidget> on ConsumerState<T> {
  Playback get player;
  CatalogStore get store;

  /// Shows the controls, for a while unless [keep].
  void showOverlay({bool keep = false});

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
        borderRadius: BorderRadius.circular(14),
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

/// Windows: the current image saved in Images\By The Fire, named after
/// [title] and the time. The file's path; null when nothing was saved.
Future<String?> saveScreenshot(Playback player, String title) async {
  final bytes = await player.screenshot();
  final home = Platform.environment['USERPROFILE'];
  if (bytes == null || bytes.isEmpty || home == null) return null;
  final dir = Directory('$home\\Pictures\\By The Fire');
  await dir.create(recursive: true);
  final name = title.replaceAll(RegExp(r'[\\/:*?"<>|]'), ' ').trim();
  final t = DateTime.now();
  final stamp =
      '${t.year}-${twoDigits(t.month)}-${twoDigits(t.day)} '
      '${twoDigits(t.hour)}h${twoDigits(t.minute)}m${twoDigits(t.second)}s';
  final file = File('${dir.path}\\$name $stamp.jpg');
  await file.writeAsBytes(bytes);
  return file.path;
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

  static final _style = ButtonStyle(
    side: WidgetStateProperty.resolveWith(
      (states) => states.contains(WidgetState.focused)
          ? const BorderSide(color: BtfColors.rose, width: 3)
          : null,
    ),
  );

  @override
  Widget build(BuildContext context) => Theme(
    data: Theme.of(context).copyWith(
      iconButtonTheme: IconButtonThemeData(style: _style),
      textButtonTheme: TextButtonThemeData(style: _style),
    ),
    child: child,
  );
}
