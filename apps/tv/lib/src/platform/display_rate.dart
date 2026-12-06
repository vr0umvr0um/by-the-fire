import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import '../player/playback.dart';

/// Setting: 'false' when the screen keeps its refresh rate while a video
/// plays.
const matchRateKey = 'tv.video.matchRate';

/// Android TV: the screen's refresh rate follows the video that plays.
///
/// French channels show 25 or 50 images a second. On a 60 Hz screen, some
/// images then stay longer than others and motion jerks, as if at 30
/// images a second. At 50 Hz each image stays as long as the next.
class DisplayRate {
  DisplayRate._(Playback playback) {
    // Told again with each new video (next episode, other channel).
    _subscription = playback.frameRate.listen(_set);
  }

  static const _channel = MethodChannel('app.bythefire.tv/device');

  late final StreamSubscription<double> _subscription;
  double? _fps;
  bool _left = false;

  /// Follows [playback] from now on, when [enabled] and on Android.
  static DisplayRate? follow(Playback playback, {required bool enabled}) {
    if (!enabled || !Platform.isAndroid) return null;
    return DisplayRate._(playback);
  }

  Future<void> _set(double? fps) async {
    // Unknown for some live streams: the screen stays as it is.
    if (_left || fps == null || fps < 20 || fps > 121) return;
    if (_fps != null && (fps - _fps!).abs() < 0.01) return;
    _fps = fps;
    await _call('matchFrameRate', {'fps': fps});
  }

  /// Leaving the player: a slow rate (films) gives way to the usual one.
  void leave() {
    _left = true;
    _subscription.cancel();
    _call('leavePlayback');
  }

  static Future<void> _call(String method, [Map<String, Object?>? args]) async {
    try {
      await _channel.invokeMethod<void>(method, args);
    } on Object {
      // An older app shell or a screen with one mode: nothing changes.
    }
  }
}
