import 'dart:io';

import 'package:btf_catalog/btf_catalog.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:media_kit_video/media_kit_video.dart';

const _window = MethodChannel('bythefire/window');

/// Android: the keys of the players' media session (VideoPlayers.kt).
const _session = MethodChannel('app.bythefire.tv/keys');

/// Setting, Windows: the screen the players fill, 1, 2…; none for the one
/// the window is on.
const fullscreenScreenKey = 'tv.window.screen';

/// Windows: how many screens there are; 1 when unknown.
Future<int> screenCount() async {
  if (!Platform.isWindows) return 1;
  try {
    return await _window.invokeMethod<int>('screens') ?? 1;
  } on MissingPluginException {
    return 1;
  }
}

/// Fills the screen with the window, or puts it back where it was. On
/// Windows the app's own runner does it (media_kit's version moves the
/// window when the taskbar is not at the bottom), on [screen] (1, 2…) if
/// given.
Future<void> setFullscreen(bool on, {int? screen}) async {
  if (Platform.isWindows) {
    try {
      await _window.invokeMethod<void>('setFullscreen', {
        'on': on,
        'screen': ?screen,
      });
      return;
    } on MissingPluginException {
      // An older runner: media_kit's version below.
    }
  }
  await (on ? defaultEnterNativeFullscreen() : defaultExitNativeFullscreen());
}

int _playersOverBars = 0;

/// Phone: the clock and the system's icons leave the picture while a player
/// is open. Counted: a reminder can open a player over another.
void hideSystemBars() {
  if (_playersOverBars++ > 0) return;
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
}

/// The player that called [hideSystemBars] leaves.
void showSystemBars() {
  if (--_playersOverBars > 0) return;
  SystemChrome.setEnabledSystemUIMode(
    SystemUiMode.manual,
    overlays: SystemUiOverlay.values,
  );
}

/// Setting: "x,y,width,height", where the small window was last left and
/// its size.
const pipPlaceKey = 'tv.window.pip';

/// Windows: a small window over the others, where it was left last time
/// (else in the corner of the screen), or the window as it was.
Future<void> setWindowPip(bool on, CatalogStore store) async {
  final at = store.setting(pipPlaceKey)?.split(',').map(int.tryParse).toList();
  final left = await _window.invokeMethod<List<Object?>>('setPip', {
    'on': on,
    if (at case [final x?, final y?, ...]) ...{'x': x, 'y': y},
    if (at case [_, _, final w?, final h?]) ...{'width': w, 'height': h},
  });
  if (left case [final int x, final int y, final int w, final int h]) {
    store.tryWrite(() => store.setSetting(pipPlaceKey, '$x,$y,$w,$h'));
  }
}

void Function(String key)? _mediaKey;

/// While a player is open, the media keys (`playPause`, `next`, `previous`,
/// `stop`) go to [onKey]: even when another window has the focus (Windows),
/// and those of a headset (Android). The last player opened has them.
void holdMediaKeys(void Function(String key) onKey) {
  final windows = defaultTargetPlatform == TargetPlatform.windows;
  if (!windows && defaultTargetPlatform != TargetPlatform.android) return;
  _mediaKey = onKey;
  (windows ? _window : _session).setMethodCallHandler((call) async {
    if (call.method == 'mediaKey') _mediaKey?.call(call.arguments as String);
  });
  if (windows) _setMediaKeys(true);
}

/// The player of [onKey] leaves: the media keys go back to Windows, unless
/// another player has them since.
void releaseMediaKeys(void Function(String key) onKey) {
  if (_mediaKey != onKey) return;
  _mediaKey = null;
  if (defaultTargetPlatform == TargetPlatform.windows) _setMediaKeys(false);
}

Future<void> _setMediaKeys(bool on) async {
  try {
    await _window.invokeMethod<void>('setMediaKeys', on);
  } on MissingPluginException {
    // An older runner: the keys work only with the focus.
  }
}

/// Windows, in the small window: the mouse held down moves it.
Future<void> startWindowDrag() => _window.invokeMethod<void>('startDrag');

/// Windows, in the small window: the mouse held down on [edge] (`left`,
/// `topRight`…) resizes it.
Future<void> startWindowResize(String edge) =>
    _window.invokeMethod<void>('startResize', edge);

/// The player's controls in the small window: the buttons show on hover,
/// and the mouse moves the window from anywhere else.
class SmallWindowControls extends StatelessWidget {
  const SmallWindowControls({
    super.key,
    required this.visible,
    required this.onExpand,
    this.playing,
    this.playingNow = false,
    this.onPlayPause,
  });

  final bool visible;
  final VoidCallback onExpand;

  /// Null for a channel: there is nothing to pause.
  final Stream<bool>? playing;
  final bool playingNow;
  final VoidCallback? onPlayPause;

  @override
  Widget build(BuildContext context) {
    final playing = this.playing;
    const band = 6.0;
    Widget edge(
      String name,
      MouseCursor cursor, {
      double? left,
      double? top,
      double? right,
      double? bottom,
      double? width,
      double? height,
    }) => Positioned(
      left: left,
      top: top,
      right: right,
      bottom: bottom,
      width: width,
      height: height,
      child: MouseRegion(
        cursor: cursor,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onPanStart: (_) => startWindowResize(name),
        ),
      ),
    );
    final moves = GestureDetector(
      behavior: HitTestBehavior.translucent,
      onPanStart: (_) => startWindowDrag(),
      child: AnimatedOpacity(
        opacity: visible ? 1 : 0,
        duration: const Duration(milliseconds: 150),
        child: IgnorePointer(
          ignoring: !visible,
          child: Stack(
            children: [
              if (playing != null && onPlayPause != null)
                Center(
                  child: StreamBuilder<bool>(
                    stream: playing,
                    initialData: playingNow,
                    builder: (context, on) => IconButton.filledTonal(
                      iconSize: 32,
                      tooltip: on.data! ? 'Pause' : 'Lecture',
                      icon: Icon(on.data! ? Icons.pause : Icons.play_arrow),
                      onPressed: onPlayPause,
                    ),
                  ),
                ),
              Positioned(
                top: 6,
                right: 6,
                child: IconButton.filledTonal(
                  tooltip: 'Agrandir',
                  icon: const Icon(Icons.open_in_full),
                  onPressed: onExpand,
                ),
              ),
            ],
          ),
        ),
      ),
    );
    return Stack(
      children: [
        Positioned.fill(child: moves),
        // The corners after the sides: they win where both meet.
        edge(
          'left',
          SystemMouseCursors.resizeLeft,
          left: 0,
          top: 0,
          bottom: 0,
          width: band,
        ),
        edge(
          'right',
          SystemMouseCursors.resizeRight,
          right: 0,
          top: 0,
          bottom: 0,
          width: band,
        ),
        edge(
          'top',
          SystemMouseCursors.resizeUp,
          left: 0,
          right: 0,
          top: 0,
          height: band,
        ),
        edge(
          'bottom',
          SystemMouseCursors.resizeDown,
          left: 0,
          right: 0,
          bottom: 0,
          height: band,
        ),
        for (final (name, cursor, l, t) in const [
          ('topLeft', SystemMouseCursors.resizeUpLeft, true, true),
          ('topRight', SystemMouseCursors.resizeUpRight, false, true),
          ('bottomLeft', SystemMouseCursors.resizeDownLeft, true, false),
          ('bottomRight', SystemMouseCursors.resizeDownRight, false, false),
        ])
          edge(
            name,
            cursor,
            left: l ? 0 : null,
            right: l ? null : 0,
            top: t ? 0 : null,
            bottom: t ? null : 0,
            width: band * 2,
            height: band * 2,
          ),
      ],
    );
  }
}

/// Calls [onDoubleClick] on a mouse double click. Read from the raw pointer
/// events: the gesture detector of the players missed the double clicks
/// of Windows, and made every single click wait for a second one.
class MouseDoubleClick extends StatefulWidget {
  const MouseDoubleClick({
    super.key,
    required this.onDoubleClick,
    required this.child,
  });

  final VoidCallback? onDoubleClick;
  final Widget child;

  @override
  State<MouseDoubleClick> createState() => _MouseDoubleClickState();
}

class _MouseDoubleClickState extends State<MouseDoubleClick> {
  static const _delay = Duration(milliseconds: 500);
  static const _slop = 24.0;

  Duration? _lastAt;
  Offset? _lastPosition;

  void _onDown(PointerDownEvent e) {
    if (e.kind != PointerDeviceKind.mouse ||
        e.buttons != kPrimaryMouseButton ||
        widget.onDoubleClick == null) {
      return;
    }
    final lastAt = _lastAt, lastPosition = _lastPosition;
    if (lastAt != null &&
        lastPosition != null &&
        e.timeStamp - lastAt <= _delay &&
        (e.position - lastPosition).distance <= _slop) {
      _lastAt = null;
      widget.onDoubleClick!();
      return;
    }
    _lastAt = e.timeStamp;
    _lastPosition = e.position;
  }

  @override
  Widget build(BuildContext context) =>
      Listener(onPointerDown: _onDown, child: widget.child);
}
