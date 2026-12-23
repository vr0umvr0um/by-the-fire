import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

import 'exo_playback.dart';
import 'mpv_playback.dart';

export 'package:media_kit/media_kit.dart'
    show AudioTrack, PlayerState, PlayerStream, SubtitleTrack, Track, Tracks;

/// What the player screens need from a video player. Two of them:
///
/// - On Android, the system's own player (ExoPlayer). Its images go
///   straight to the screen, each one on time: no stutter. The picture
///   lies behind the app, which leaves the player screen see-through.
/// - On Windows, mpv.
abstract class Playback {
  /// The player for this device.
  factory Playback() => Platform.isAndroid ? ExoPlayback() : MpvPlayback();

  PlayerState get state;
  PlayerStream get stream;

  /// Images a second of the video that plays, told again with each video.
  Stream<double> get frameRate;

  /// The picture lies behind the app: the screen must leave it visible
  /// (no background of its own).
  bool get behind;

  /// [headers]: User-Agent and Referer of the source, if set; [proxy]: its
  /// HTTP proxy (`host:port`).
  Future<void> open(
    String url, {
    Duration? start,
    Map<String, String> headers = const {},
    String? proxy,
  });
  Future<void> play();
  Future<void> pause();
  Future<void> playOrPause();
  Future<void> seek(Duration position);

  /// 0 to 100.
  Future<void> setVolume(double volume);
  Future<void> setRate(double rate);
  Future<void> setAudioTrack(AudioTrack track);
  Future<void> setSubtitleTrack(SubtitleTrack track);

  /// Interlaced channels (50i) without combs; mpv only, ExoPlayer leaves
  /// it to the device.
  Future<void> setDeinterlace(bool on);

  /// Dolby and DTS sent as they are to the amplifier; mpv only, ExoPlayer
  /// does it by itself when the HDMI output says it can.
  Future<void> setPassthrough(bool on);

  /// What plays: codecs, picture, bit rates; empty until known.
  Future<StreamDetails> details();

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

/// Subtitles [scale] times their usual size, on a dark band or outlined,
/// [lift] of the picture's height above its bottom, in [color].
class SubtitleLook {
  const SubtitleLook({
    this.scale = 1,
    this.band = false,
    this.lift = 0.06,
    this.color = 0xffffffff,
  });

  final double scale;
  final bool band;
  final double lift;
  final int color;

  static const scales = [0.8, 1.0, 1.25, 1.5];
  static const lifts = [0.06, 0.15, 0.25];

  /// White, yellow, light blue.
  static const colors = [0xffffffff, 0xffffe94d, 0xff8fd8ff];
  static const scaleKey = 'tv.subtitles.scale';
  static const bandKey = 'tv.subtitles.band';
  static const liftKey = 'tv.subtitles.lift';
  static const colorKey = 'tv.subtitles.color';
}

/// The subtitles of [playback] over its picture, drawn the same way by
/// both players.
class SubtitleText extends StatelessWidget {
  const SubtitleText(this.playback, this.look, {super.key});

  final Playback playback;
  final SubtitleLook look;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => StreamBuilder<List<String>>(
      stream: playback.stream.subtitle,
      initialData: playback.state.subtitle,
      builder: (context, snapshot) {
        final text = (snapshot.data ?? const [])
            .where((l) => l.trim().isNotEmpty)
            .join('\n');
        if (text.isEmpty) return const SizedBox.expand();
        final size =
            (constraints.maxHeight * 0.05).clamp(16.0, 48.0) * look.scale;
        return Align(
          alignment: Alignment.bottomCenter,
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              32,
              0,
              32,
              constraints.maxHeight * look.lift,
            ),
            child: Text(
              text,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: size,
                color: Color(look.color),
                height: 1.25,
                backgroundColor: look.band ? const Color(0xaa000000) : null,
                shadows: look.band ? null : subtitleOutline,
              ),
            ),
          ),
        );
      },
    ),
  );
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

  /// A radio: the sound is known and there is no picture.
  bool get audioOnly => audio != null && video == null && (width ?? 0) == 0;

  /// « 4K », « Full HD », « HD » or « SD »; null until the picture is known.
  /// Either side is enough, with some margin: a film often comes without
  /// its black bands (1916 × 796 is Full HD).
  String? get quality {
    final w = width ?? 0, h = height ?? 0;
    if (w <= 0 || h <= 0) return null;
    if (w >= 3600 || h >= 2100) return '4K';
    if (w >= 1800 || h >= 1060) return 'Full HD';
    if (w >= 1200 || h >= 700) return 'HD';
    return 'SD';
  }

  /// For the player's bar: the quality, « 5.1 » or « 7.1 », « 50 i/s » and
  /// above.
  List<String> get badges {
    final f = fps;
    return [
      ?quality,
      if (channels == 6) '5.1',
      if (channels == 8) '7.1',
      if (f != null && f >= 48) '${f.round()} i/s',
    ];
  }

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
