import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

import 'exo_playback.dart';
import 'mpv_playback.dart';

export 'package:media_kit/media_kit.dart'
    show AudioTrack, PlayerState, PlayerStream, SubtitleTrack, Track, Tracks;

/// Setting: 'mpv' to play with the former player on Android (a stream or
/// a device the Android player does not suit).
const playerEngineKey = 'tv.video.engine';

/// What the player screens need from a video player. Two of them:
///
/// - On Android, the system's own player (ExoPlayer). Its images go
///   straight to the screen, each one on time: no stutter. The picture
///   lies behind the app, which leaves the player screen see-through.
/// - Elsewhere (Windows), or when chosen in the settings, mpv.
abstract class Playback {
  /// The player for this device. [bufferSize] and [compatible] (the older
  /// way of drawing the picture) concern mpv only.
  factory Playback({
    required bool mpv,
    required int bufferSize,
    bool compatible = false,
  }) => Platform.isAndroid && !mpv
      ? ExoPlayback()
      : MpvPlayback(bufferSize: bufferSize, compatible: compatible);

  PlayerState get state;
  PlayerStream get stream;

  /// Images a second of the video that plays, told again with each video.
  Stream<double> get frameRate;

  /// The picture lies behind the app: the screen must leave it visible
  /// (no background of its own).
  bool get behind;

  Future<void> open(String url, {Duration? start});
  Future<void> play();
  Future<void> pause();
  Future<void> playOrPause();
  Future<void> seek(Duration position);

  /// 0 to 100.
  Future<void> setVolume(double volume);
  Future<void> setRate(double rate);
  Future<void> setAudioTrack(AudioTrack track);
  Future<void> setSubtitleTrack(SubtitleTrack track);

  /// The picture and its subtitles, filling the space given.
  Widget view();

  Future<void> dispose();
}
