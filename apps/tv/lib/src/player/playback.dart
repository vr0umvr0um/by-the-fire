import 'dart:io';
import 'dart:typed_data';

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

  /// mpv only: subtitle and sound shifts, even loudness. The Android player
  /// has none of them.
  bool get tunable;
  Duration get subtitleDelay;
  Duration get audioDelay;
  Future<void> setSubtitleDelay(Duration delay);
  Future<void> setAudioDelay(Duration delay);
  Future<void> setNormalize(bool on);

  /// What plays: codecs, picture, bit rates; empty until known.
  Future<StreamDetails> details();

  /// The current image as a JPEG; null when the player cannot give it.
  Future<Uint8List?> screenshot();

  /// The picture and its subtitles, filling the space given.
  Widget view({SubtitleLook look = const SubtitleLook()});

  Future<void> dispose();
}

/// A dark outline: white subtitles readable on any image.
const subtitleOutline = [
  Shadow(blurRadius: 3),
  Shadow(offset: Offset(1.5, 1.5), blurRadius: 2),
  Shadow(offset: Offset(-1.5, -1.5), blurRadius: 2),
];

/// Subtitles [scale] times their usual size, on a dark band or outlined.
class SubtitleLook {
  const SubtitleLook({this.scale = 1, this.band = false});

  final double scale;
  final bool band;

  static const scales = [0.8, 1.0, 1.25, 1.5];
  static const scaleKey = 'tv.subtitles.scale';
  static const bandKey = 'tv.subtitles.band';
}

/// The stream as the player reads it.
class StreamDetails {
  const StreamDetails({
    this.width,
    this.height,
    this.fps,
    this.video,
    this.videoBitrate,
    this.audio,
    this.channels,
    this.audioBitrate,
  });

  final int? width;
  final int? height;
  final double? fps;

  /// Codec names, short ("h264", "aac") or as a MIME type ("video/avc").
  final String? video;
  final String? audio;

  /// Bits a second.
  final int? videoBitrate;
  final int? audioBitrate;
  final int? channels;

  /// « Image : 1920 × 1080 · 25 i/s », « Vidéo : H.264 · 4,2 Mb/s »,
  /// « Son : AAC · 6 canaux · 192 kb/s »: the lines known.
  List<String> get lines {
    String? codec(String? name) {
      if (name == null || name.isEmpty) return null;
      final short = name.split('/').last.toLowerCase();
      return switch (short) {
        'avc' || 'h264' => 'H.264',
        'hevc' || 'h265' => 'H.265',
        'mp4a-latm' || 'aac' => 'AAC',
        'ac3' => 'Dolby Digital',
        'eac3' || 'e-ac3' => 'Dolby Digital+',
        _ => short.toUpperCase(),
      };
    }

    String? rate(int? bits) {
      if (bits == null || bits <= 0) return null;
      if (bits >= 1000000) {
        return '${(bits / 1000000).toStringAsFixed(1).replaceAll('.', ',')} Mb/s';
      }
      return '${(bits / 1000).round()} kb/s';
    }

    String? join(String label, List<String?> parts) {
      final known = parts.nonNulls.toList();
      return known.isEmpty ? null : '$label : ${known.join(' · ')}';
    }

    final f = fps;
    return [
      ?join('Image', [
        if (width != null && height != null && width! > 0) '$width × $height',
        if (f != null && f > 0)
          '${f.toStringAsFixed(f == f.roundToDouble() ? 0 : 2).replaceAll('.', ',')} i/s',
      ]),
      ?join('Vidéo', [codec(video), rate(videoBitrate)]),
      ?join('Son', [
        codec(audio),
        if (channels != null && channels! > 0)
          channels == 1 ? '1 canal' : '$channels canaux',
        rate(audioBitrate),
      ]),
    ];
  }
}
