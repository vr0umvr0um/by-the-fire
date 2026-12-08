import 'dart:async';
import 'dart:typed_data';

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

  Future<void> _set(String property, String value) async {
    final native = _player.platform;
    if (native is NativePlayer) {
      await native.setProperty(property, value).catchError((_) {});
    }
  }

  Future<String?> _get(String property) async {
    final native = _player.platform;
    if (native is! NativePlayer) return null;
    try {
      final value = await native.getProperty(property);
      return value.isEmpty ? null : value;
    } catch (_) {
      return null;
    }
  }

  @override
  bool get tunable => true;

  @override
  Duration subtitleDelay = Duration.zero;

  @override
  Duration audioDelay = Duration.zero;

  @override
  Future<void> setSubtitleDelay(Duration delay) {
    subtitleDelay = delay;
    return _set('sub-delay', '${delay.inMilliseconds / 1000}');
  }

  @override
  Future<void> setAudioDelay(Duration delay) {
    audioDelay = delay;
    return _set('audio-delay', '${delay.inMilliseconds / 1000}');
  }

  @override
  Future<void> setNormalize(bool on) =>
      _set('af', on ? 'lavfi=[dynaudnorm]' : '');

  @override
  Future<StreamDetails> details() async {
    int? whole(String? v) => v == null ? null : double.tryParse(v)?.round();
    return StreamDetails(
      width: _player.state.width,
      height: _player.state.height,
      fps: double.tryParse(await _get('container-fps') ?? ''),
      video: await _get('video-format'),
      videoBitrate: whole(await _get('video-bitrate')),
      audio: await _get('audio-codec-name'),
      channels: whole(await _get('audio-params/channel-count')),
      audioBitrate: whole(await _get('audio-bitrate')),
    );
  }

  @override
  Future<Uint8List?> screenshot() => _player.screenshot();

  @override
  Widget view({SubtitleLook look = const SubtitleLook()}) => Video(
    controller: _video,
    controls: NoVideoControls,
    fill: Colors.black,
    subtitleViewConfiguration: SubtitleViewConfiguration(
      textScaler: TextScaler.linear(look.scale),
      style: TextStyle(
        height: 1.4,
        fontSize: 32,
        color: Colors.white,
        backgroundColor: look.band ? const Color(0xaa000000) : null,
        shadows: look.band ? null : subtitleOutline,
      ),
    ),
  );

  @override
  Future<void> dispose() async {
    _stats?.stop();
    await _frameRate?.close();
    await _player.dispose();
  }
}
