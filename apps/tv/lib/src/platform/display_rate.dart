import 'dart:io';

import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';

/// Setting: 'false' when the screen keeps its refresh rate while a video
/// plays.
const matchRateKey = 'tv.video.matchRate';

/// Android TV: the screen's refresh rate follows the video that plays.
///
/// French channels show 25 or 50 images a second. On a 60 Hz screen, some
/// images then stay longer than others and motion jerks, as if at 30
/// images a second. At 50 Hz each image stays as long as the next.
class DisplayRate {
  DisplayRate._(this._player);

  static const _channel = MethodChannel('app.bythefire.tv/device');

  final Player _player;
  double? _fps;
  bool _left = false;

  /// Follows [player] from now on, when [enabled] and on Android.
  static DisplayRate? follow(Player player, {required bool enabled}) {
    if (!enabled || !Platform.isAndroid) return null;
    final rate = DisplayRate._(player);
    rate._start();
    return rate;
  }

  Future<void> _start() async {
    final native = _player.platform;
    if (native is! NativePlayer) return;
    try {
      // Told again with each new video (next episode, other channel).
      await native.observeProperty(
        'container-fps',
        (value) async => _set(double.tryParse(value)),
      );
    } on Object {
      // A player closed at once: nothing to follow.
    }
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
