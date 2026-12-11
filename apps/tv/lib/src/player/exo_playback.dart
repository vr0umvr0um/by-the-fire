import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'playback.dart';

/// Android's own player (ExoPlayer, in MainActivity's VideoPlayers). Its
/// picture is a surface behind the app: [view] only draws the subtitles,
/// over a see-through screen.
class ExoPlayback implements Playback {
  ExoPlayback() : _id = _nextId++ {
    _subscription = _events.where((e) => e['id'] == _id).listen(_onEvent);
    _created = _call('create');
  }

  static const _channel = MethodChannel('app.bythefire.tv/exo');
  static final Stream<Map<Object?, Object?>> _events =
      const EventChannel('app.bythefire.tv/exo/events')
          .receiveBroadcastStream()
          .map((e) => e as Map<Object?, Object?>)
          .asBroadcastStream();
  static int _nextId = 1;

  final int _id;
  late final StreamSubscription<Map<Object?, Object?>> _subscription;
  late final Future<void> _created;
  bool _disposed = false;

  PlayerState _state = const PlayerState(
    tracks: Tracks(audio: [], subtitle: []),
  );

  final _playing = StreamController<bool>.broadcast();
  final _completed = StreamController<bool>.broadcast();
  final _position = StreamController<Duration>.broadcast();
  final _duration = StreamController<Duration>.broadcast();
  final _volume = StreamController<double>.broadcast();
  final _rate = StreamController<double>.broadcast();
  final _buffering = StreamController<bool>.broadcast();
  final _track = StreamController<Track>.broadcast();
  final _tracks = StreamController<Tracks>.broadcast();
  final _width = StreamController<int?>.broadcast();
  final _height = StreamController<int?>.broadcast();
  final _subtitle = StreamController<List<String>>.broadcast();
  final _error = StreamController<String>.broadcast();
  final _frameRate = StreamController<double>.broadcast();

  @override
  PlayerState get state => _state;

  @override
  late final PlayerStream stream = PlayerStream(
    const Stream.empty(),
    _playing.stream,
    _completed.stream,
    _position.stream,
    _duration.stream,
    _volume.stream,
    _rate.stream,
    const Stream.empty(),
    _buffering.stream,
    const Stream.empty(),
    const Stream.empty(),
    const Stream.empty(),
    const Stream.empty(),
    const Stream.empty(),
    const Stream.empty(),
    const Stream.empty(),
    const Stream.empty(),
    const Stream.empty(),
    _track.stream,
    _tracks.stream,
    _width.stream,
    _height.stream,
    _subtitle.stream,
    const Stream.empty(),
    _error.stream,
  );

  @override
  Stream<double> get frameRate => _frameRate.stream;

  @override
  bool get behind => true;

  Future<void> _call(String method, [Map<String, Object?>? args]) async {
    try {
      await _channel.invokeMethod<void>(method, {'id': _id, ...?args});
    } on PlatformException catch (e) {
      if (!_disposed) _error.add(e.message ?? e.code);
    } on MissingPluginException {
      // Tests, or an app shell without the player.
    }
  }

  Future<void> _send(String method, [Map<String, Object?>? args]) async {
    await _created;
    if (!_disposed) await _call(method, args);
  }

  void _onEvent(Map<Object?, Object?> e) {
    if (_disposed) return;
    switch (e['type']) {
      case 'state':
        final playing = e['playing'] as bool;
        final completed = e['completed'] as bool;
        final buffering = e['buffering'] as bool;
        final duration = Duration(milliseconds: e['duration'] as int);
        final rate = (e['rate'] as num).toDouble();
        final volume = (e['volume'] as num).toDouble();
        if (playing != _state.playing) _playing.add(playing);
        if (completed != _state.completed) _completed.add(completed);
        if (buffering != _state.buffering) _buffering.add(buffering);
        if (duration != _state.duration) _duration.add(duration);
        if (rate != _state.rate) _rate.add(rate);
        if (volume != _state.volume) _volume.add(volume);
        _state = _state.copyWith(
          playing: playing,
          completed: completed,
          buffering: buffering,
          duration: duration,
          rate: rate,
          volume: volume,
        );
      case 'position':
        final position = Duration(milliseconds: e['position'] as int);
        _state = _state.copyWith(position: position);
        _position.add(position);
      case 'tracks':
        List<Map<Object?, Object?>> list(String key) =>
            (e[key] as List<Object?>).cast<Map<Object?, Object?>>();
        final audio = [
          for (final t in list('audio'))
            AudioTrack(
              t['id'] as String,
              t['title'] as String?,
              t['language'] as String?,
            ),
        ];
        final subtitle = [
          for (final t in list('subtitle'))
            SubtitleTrack(
              t['id'] as String,
              t['title'] as String?,
              t['language'] as String?,
            ),
        ];
        final audioId = e['audioSelected'] as String?;
        final subtitleId = e['subtitleSelected'] as String?;
        // With "auto" and "no" first, as mpv gives them: the screens skip
        // these two.
        final tracks = Tracks(
          audio: [AudioTrack.auto(), AudioTrack.no(), ...audio],
          subtitle: [SubtitleTrack.auto(), SubtitleTrack.no(), ...subtitle],
        );
        final track = Track(
          audio:
              audio.where((t) => t.id == audioId).firstOrNull ??
              AudioTrack.auto(),
          subtitle:
              subtitle.where((t) => t.id == subtitleId).firstOrNull ??
              SubtitleTrack.no(),
        );
        _state = _state.copyWith(tracks: tracks, track: track);
        _tracks.add(tracks);
        _track.add(track);
      case 'size':
        final width = e['width'] as int?, height = e['height'] as int?;
        _state = _state.copyWith(width: width, height: height);
        _width.add(width);
        _height.add(height);
      case 'fps':
        _frameRate.add((e['fps'] as num).toDouble());
      case 'cues':
        final lines = (e['text'] as List<Object?>).cast<String>();
        _state = _state.copyWith(subtitle: lines);
        _subtitle.add(lines);
      case 'error':
        _error.add(e['message'] as String);
    }
  }

  @override
  Future<void> open(
    String url, {
    Duration? start,
    Map<String, String> headers = const {},
  }) {
    _state = _state.copyWith(
      position: start ?? Duration.zero,
      duration: Duration.zero,
      completed: false,
      subtitle: const ['', ''],
      tracks: const Tracks(audio: [], subtitle: []),
      track: const Track(),
    );
    return _send('open', {
      'url': url,
      'start': start?.inMilliseconds ?? 0,
      'headers': headers,
    });
  }

  @override
  Future<void> play() => _send('play');

  @override
  Future<void> pause() => _send('pause');

  @override
  Future<void> playOrPause() => _state.playing ? pause() : play();

  @override
  Future<void> seek(Duration position) {
    _state = _state.copyWith(position: position);
    _position.add(position);
    return _send('seek', {'position': position.inMilliseconds});
  }

  @override
  Future<void> setVolume(double volume) => _send('volume', {'volume': volume});

  @override
  Future<void> setRate(double rate) => _send('rate', {'rate': rate});

  @override
  Future<void> setAudioTrack(AudioTrack track) =>
      _send('audioTrack', {'track': track.id});

  @override
  Future<void> setSubtitleTrack(SubtitleTrack track) =>
      _send('subtitleTrack', {'track': track.id});

  @override
  bool get tunable => false;

  @override
  Duration get subtitleDelay => Duration.zero;

  @override
  Duration get audioDelay => Duration.zero;

  @override
  Future<void> setSubtitleDelay(Duration delay) async {}

  @override
  Future<void> setAudioDelay(Duration delay) async {}

  @override
  Future<void> setNormalize(bool on) async {}

  @override
  Future<StreamDetails> details() async {
    await _created;
    Map<Object?, Object?>? d;
    try {
      d = await _channel.invokeMethod<Map<Object?, Object?>>('details', {
        'id': _id,
      });
    } on PlatformException {
      d = null;
    } on MissingPluginException {
      d = null;
    }
    int? whole(Object? v) => v is num && v > 0 ? v.round() : null;
    return StreamDetails(
      width: _state.width,
      height: _state.height,
      fps: (d?['fps'] as num?)?.toDouble(),
      video: d?['video'] as String?,
      videoBitrate: whole(d?['videoBitrate']),
      audio: d?['audio'] as String?,
      channels: whole(d?['channels']),
      audioBitrate: whole(d?['audioBitrate']),
    );
  }

  @override
  Future<Uint8List?> screenshot() async => null;

  @override
  Widget view({SubtitleLook look = const SubtitleLook()}) =>
      _ExoSubtitles(this, look);

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    await _created;
    _disposed = true;
    await _call('dispose');
    await _subscription.cancel();
    for (final c in [
      _playing,
      _completed,
      _position,
      _duration,
      _volume,
      _rate,
      _buffering,
      _track,
      _tracks,
      _width,
      _height,
      _subtitle,
      _error,
      _frameRate,
    ]) {
      await c.close();
    }
  }
}

/// The subtitles of [ExoPlayback], at the bottom of the picture, white with
/// a dark outline or band.
class _ExoSubtitles extends StatelessWidget {
  const _ExoSubtitles(this.playback, this.look);

  final ExoPlayback playback;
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
              constraints.maxHeight * 0.06,
            ),
            child: Text(
              text,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: size,
                color: Colors.white,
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
