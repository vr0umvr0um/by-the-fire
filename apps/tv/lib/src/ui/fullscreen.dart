import 'dart:io';

import 'package:flutter/services.dart';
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
