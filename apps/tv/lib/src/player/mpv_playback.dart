import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import 'playback.dart';

/// mpv (media_kit), on Windows.
class MpvPlayback implements Playback {
  MpvPlayback() : _player = Player() {
    _video = VideoController(_player);
    final native = _player.platform;
    if (native is NativePlayer) {
      // Subtitles only come on by themselves when forced. Older mpv builds
      // lack the option: they keep their own choice.
      native.setProperty('subs-fallback', 'no').catchError((_) {});
    }
  }

  final Player _player;
  late final VideoController _video;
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
  Future<void> open(
    String url, {
    Duration? start,
    Map<String, String> headers = const {},
    String? proxy,
  }) async {
    final native = _player.platform;
    if (native is NativePlayer) {
      await native.setProperty(
        'http-proxy',
        proxy == null ? '' : 'http://$proxy',
      );
    }
    await _player.open(Media(url, start: start, httpHeaders: headers));
  }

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
  Future<void> setDeinterlace(bool on) async {
    final native = _player.platform;
    if (native is NativePlayer) {
      await native
          .setProperty('deinterlace', on ? 'yes' : 'no')
          .catchError((_) {});
    }
  }

  @override
  Future<void> setPassthrough(bool on) async {
    final native = _player.platform;
    if (native is NativePlayer) {
      await native
          .setProperty('audio-spdif', on ? 'ac3,eac3,dts' : '')
          .catchError((_) {});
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
  Widget view({SubtitleLook look = const SubtitleLook()}) => Stack(
    fit: StackFit.expand,
    children: [
      // media_kit's own subtitle view keeps its first position: a change of
      // look would wait for the next film.
      Video(
        controller: _video,
        controls: NoVideoControls,
        fill: Colors.black,
        subtitleViewConfiguration: const SubtitleViewConfiguration(
          visible: false,
        ),
      ),
      SubtitleText(this, look),
    ],
  );

  @override
  Future<void> dispose() async {
    await _frameRate?.close();
    await _player.dispose();
  }
}
