import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:media_kit_video/media_kit_video.dart';

const _window = MethodChannel('bythefire/window');

/// Fills the screen with the window, or puts it back where it was. On
/// Windows the app's own runner does it (media_kit's version moves the
/// window when the taskbar is not at the bottom).
Future<void> setFullscreen(bool on) async {
  if (Platform.isWindows) {
    try {
      await _window.invokeMethod<void>('setFullscreen', on);
      return;
    } on MissingPluginException {
      // An older runner: media_kit's version below.
    }
  }
  await (on ? defaultEnterNativeFullscreen() : defaultExitNativeFullscreen());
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
