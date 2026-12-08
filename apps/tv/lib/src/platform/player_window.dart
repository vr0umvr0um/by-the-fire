import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../player/playback.dart';

/// A player when the app goes to the background (Android):
/// - Home pauses it;
/// - on a phone, while it plays, Home shrinks it into a small window
///   instead (picture in picture), where it goes on; [onPip] says when that
///   window opens and closes. Its button plays and pauses; closing it
///   pauses the player.
class PlayerWindow {
  PlayerWindow._(this._player, this._onPip, {required bool pip}) {
    _current = this;
    _channel.setMethodCallHandler(_onCall);
    // Picture in picture keeps the app visible: only a real hide pauses.
    _lifecycle = AppLifecycleListener(onHide: () => _player.pause());
    if (pip) {
      _subscriptions
        ..add(_player.stream.playing.listen((_) => _update()))
        ..add(_player.stream.width.listen((_) => _update()))
        ..add(_player.stream.height.listen((_) => _update()));
      _update();
    }
  }

  static const _channel = MethodChannel('app.bythefire.tv/device');
  static PlayerWindow? _current;

  final Playback _player;
  final ValueChanged<bool> _onPip;
  late final AppLifecycleListener _lifecycle;
  final _subscriptions = <StreamSubscription<Object?>>[];
  String? _sent;

  /// Follows [player] from now on, on Android; [pip] on a phone only.
  static PlayerWindow? follow(
    Playback player, {
    required bool pip,
    required ValueChanged<bool> onPip,
  }) {
    if (!Platform.isAndroid) return null;
    return PlayerWindow._(player, onPip, pip: pip);
  }

  static Future<void> _onCall(MethodCall call) async {
    switch (call.method) {
      case 'pipChanged':
        _current?._onPip(call.arguments == true);
      case 'pipPlayPause':
        await _current?._player.playOrPause();
    }
  }

  void _update() {
    final state = _player.state;
    final args = {
      'width': state.width ?? 0,
      'height': state.height ?? 0,
      'playing': state.playing,
    };
    final key = args.toString();
    if (key == _sent) return;
    _sent = key;
    _setPip(args);
  }

  void leave() {
    for (final s in _subscriptions) {
      s.cancel();
    }
    _lifecycle.dispose();
    if (_current == this) _current = null;
    if (_sent != null) _setPip(const {});
  }

  static Future<void> _setPip(Map<String, Object?> args) async {
    try {
      await _channel.invokeMethod<void>('setPip', args);
    } on Object {
      // An older app shell: no picture in picture.
    }
  }
}
