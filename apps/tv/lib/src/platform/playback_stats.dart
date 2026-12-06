import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';

/// Android: every 5 s while a video plays, the player's counters go to the
/// system log (`adb logcat -s flutter`), to see why a picture stutters on
/// a given TV: images late or dropped, their rate, the network buffer.
class PlaybackStats {
  PlaybackStats._(this._native) {
    _timer = Timer.periodic(const Duration(seconds: 5), (_) => _log());
  }

  final NativePlayer _native;
  late final Timer _timer;
  bool _busy = false;

  static const _properties = [
    'current-vo',
    'hwdec-current',
    'container-fps',
    'estimated-vf-fps',
    'display-fps',
    'video-sync',
    'frame-drop-count',
    'decoder-frame-drop-count',
    'vo-delayed-frame-count',
    'mistimed-frame-count',
    'vsync-jitter',
    'avsync',
    'demuxer-cache-duration',
  ];

  static PlaybackStats? start(Player player) {
    final native = player.platform;
    if (!Platform.isAndroid || native is! NativePlayer) return null;
    return PlaybackStats._(native);
  }

  Future<void> _log() async {
    if (_busy) return;
    _busy = true;
    try {
      final values = <String>[];
      for (final p in _properties) {
        values.add('$p=${await _native.getProperty(p)}');
      }
      debugPrint('btf-video ${values.join(' ')}');
    } on Object {
      // The player is closing.
    } finally {
      _busy = false;
    }
  }

  void stop() => _timer.cancel();
}
