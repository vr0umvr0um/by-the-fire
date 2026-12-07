import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../platform/playback_stats.dart';
import '../ui/player_extras.dart' show videoConfiguration;
import 'playback.dart';

/// mpv (media_kit): Windows, and Android when chosen in the settings.
class MpvPlayback implements Playback {
  MpvPlayback({required int bufferSize, required bool compatible})
    : _player = Player(
        configuration: PlayerConfiguration(bufferSize: bufferSize),
      ) {
    _video = VideoController(
      _player,
      configuration: videoConfiguration(compatible: compatible),
    );
    _stats = PlaybackStats.start(_player);
    final native = _player.platform;
    if (native is NativePlayer) {
      // Subtitles only come on by themselves when forced. Older mpv builds
      // lack the option: they keep their own choice.
      native.setProperty('subs-fallback', 'no').catchError((_) {});
    }
  }

  final Player _player;
  late final VideoController _video;
  PlaybackStats? _stats;
  StreamController<double>? _frameRate;

  @override
  PlayerState get state => _player.state;

  @override
  PlayerStream get stream => _player.stream;

  @override
  bool get behind => false;

  @override
  Stream<double> get frameRate {
    final existing = _frameRate;
    if (existing != null) return existing.stream;
    final controller = _frameRate = StreamController<double>.broadcast();
    final native = _player.platform;
    if (native is NativePlayer) {
      native
          .observeProperty('container-fps', (value) async {
            final fps = double.tryParse(value);
            if (fps != null && !controller.isClosed) controller.add(fps);
          })
          .catchError((Object _) {});
    }
    return controller.stream;
  }

  @override
  Future<void> open(String url, {Duration? start}) =>
      _player.open(Media(url, start: start));

  @override
  Future<void> play() => _player.play();

  @override
  Future<void> pause() => _player.pause();

  @override
  Future<void> playOrPause() => _player.playOrPause();

  @override
  Future<void> seek(Duration position) => _player.seek(position);

  @override
  Future<void> setVolume(double volume) => _player.setVolume(volume);

  @override
  Future<void> setRate(double rate) => _player.setRate(rate);

  @override
  Future<void> setAudioTrack(AudioTrack track) => _player.setAudioTrack(track);

  @override
  Future<void> setSubtitleTrack(SubtitleTrack track) =>
      _player.setSubtitleTrack(track);

  @override
  Widget view() =>
      Video(controller: _video, controls: NoVideoControls, fill: Colors.black);

  @override
  Future<void> dispose() async {
    _stats?.stop();
    await _frameRate?.close();
    await _player.dispose();
  }
}
