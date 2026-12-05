import 'dart:async';

import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_ui/btf_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../data/providers.dart';
import '../data/watch.dart';
import '../platform/form_factor.dart';
import 'fullscreen.dart';
import 'player_gestures.dart';
import 'tracks_dialog.dart';

/// A movie or an episode to play.
class VodEntry {
  const VodEntry({
    required this.sourceId,
    required this.kind,
    required this.externalId,
    required this.groupKey,
    required this.title,
    this.subtitle,
    this.container,
    this.url,
    this.parentId,
    this.watch,
  });

  final int sourceId;

  /// [ContentKind.movie] or [ContentKind.episode].
  final ContentKind kind;
  final String externalId;

  /// The work: the movie, or the series of an episode.
  final String groupKey;
  final String title;

  /// Episode code and name, version…
  final String? subtitle;
  final String? container;

  /// Direct URL (M3U). Null for Xtream: built from the credentials.
  final String? url;

  /// Xtream series id of an episode.
  final String? parentId;

  /// Its TMDB identity, to log it in the journal once watched.
  final WatchTarget? watch;
}

/// Full-screen player for movies and episodes.
///
/// Remote / keyboard: left-right seek 10 s (fast-forward / rewind keys 30
/// s), OK or space pause, up-down show the bar, menu (or T) tracks, N next
/// episode, F full screen (Windows). The position is saved as you watch
/// and offered again next time.
class VodPlayerScreen extends ConsumerStatefulWidget {
  const VodPlayerScreen({
    super.key,
    required this.queue,
    required this.index,
    this.resume = true,
  });

  /// The movie, or the episodes that follow each other.
  final List<VodEntry> queue;
  final int index;

  /// Start where it was left.
  final bool resume;

  @override
  ConsumerState<VodPlayerScreen> createState() => _VodPlayerScreenState();
}

class _VodPlayerScreenState extends ConsumerState<VodPlayerScreen> {
  final _player = Player(
    configuration: const PlayerConfiguration(bufferSize: 64 * 1024 * 1024),
  );
  late final _video = VideoController(_player);
  final _subscriptions = <StreamSubscription<Object?>>[];

  // Read once: dispose() saves the position and may not use ref.
  late final CatalogStore _store;
  late final CatalogRevision _userData;

  late int _index = widget.index;
  VodEntry get _entry => widget.queue[_index];

  bool _overlay = true;
  Timer? _overlayTimer;
  String? _status;
  bool _failed = false;
  bool _fullscreen = false;
  DateTime _lastSave = DateTime.fromMillisecondsSinceEpoch(0);

  /// Logged in the journal during this playback of the current entry.
  bool _logged = false;

  /// The journal was busy: not tried again before this time.
  DateTime _logRetry = DateTime.fromMillisecondsSinceEpoch(0);
  late final double _threshold;
  late final String _device;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;

  @override
  void initState() {
    super.initState();
    _store = ref.read(catalogStoreProvider);
    _userData = ref.read(userDataRevisionProvider.notifier);
    _threshold = _store.watchThreshold;
    _device = ref.read(deviceNameProvider);
    _subscriptions
      ..add(
        _player.stream.position.listen((p) {
          _position = p;
          _logIfWatched();
          if (DateTime.now().difference(_lastSave).inSeconds >= 10) _save();
        }),
      )
      ..add(_player.stream.duration.listen((d) => _duration = d))
      ..add(
        _player.stream.buffering.listen((b) {
          if (mounted && !_failed) {
            setState(() => _status = b ? 'Chargement…' : null);
          }
        }),
      )
      ..add(
        _player.stream.error.listen((_) {
          if (!mounted) return;
          setState(() {
            _failed = true;
            _status = 'Lecture impossible. OK pour réessayer.';
          });
          _showOverlay(keep: true);
        }),
      )
      ..add(
        _player.stream.completed.listen((done) {
          if (!done || _duration == Duration.zero) return;
          _position = _duration;
          _logIfWatched();
          _save(wait: const Duration(seconds: 1));
          if (_index + 1 < widget.queue.length) _open(_index + 1);
        }),
      );
    _open(_index, resume: widget.resume);
  }

  @override
  void dispose() {
    _save(wait: const Duration(seconds: 1));
    for (final s in _subscriptions) {
      s.cancel();
    }
    _overlayTimer?.cancel();
    if (_fullscreen) setFullscreen(false);
    _player.dispose();
    super.dispose();
  }

  Future<void> _open(int index, {bool resume = true}) async {
    if (index != _index) _save(wait: const Duration(seconds: 1));
    setState(() {
      _index = index;
      _logged = false;
      _failed = false;
      _status = 'Chargement…';
      _position = Duration.zero;
      _duration = Duration.zero;
    });
    _showOverlay();
    final entry = _entry;
    final url = await _urlOf(entry);
    if (!mounted || _index != index) return;
    if (url == null) {
      setState(() => _status = 'Identifiants introuvables pour cette source');
      return;
    }
    final saved = _store.progress(entry.sourceId, entry.kind, entry.externalId);
    final start = resume && saved != null && saved.resumable
        ? saved.position - const Duration(seconds: 5)
        : null;
    await _player.open(Media(url.toString(), start: start));
  }

  Future<Uri?> _urlOf(VodEntry e) async {
    if (e.url != null) return Uri.tryParse(e.url!);
    final credentials = await ref.read(
      xtreamCredentialsProvider(e.sourceId).future,
    );
    return credentials?.streamUrl(e.kind, e.externalId, container: e.container);
  }

  /// Saves where the playback is. Never waits for the database: if an
  /// import or the TMDB matching is writing, it is tried again later.
  void _save({Duration wait = const Duration(milliseconds: 200)}) {
    if (_duration < const Duration(minutes: 1) ||
        _position < const Duration(seconds: 5)) {
      return;
    }
    final e = _entry;
    final progress = PlaybackProgress(
      sourceId: e.sourceId,
      kind: e.kind,
      externalId: e.externalId,
      groupKey: e.groupKey,
      label: [e.title, ?e.subtitle].join(' · '),
      parentId: e.parentId,
      position: _position,
      duration: _duration,
      updatedAt: DateTime.now(),
    );
    final saved = _store.tryWrite(
      () => _store.saveProgress(progress),
      wait: wait,
    );
    // Busy: a new try in a few seconds rather than in 10.
    _lastSave = saved
        ? DateTime.now()
        : DateTime.now().subtract(const Duration(seconds: 7));
    if (!saved) return;
    // Lists showing the progress refresh after the current frame.
    Future.microtask(_userData.bump);
  }

  /// Past the threshold, the movie or episode goes to the journal: once per
  /// playback, and not again if it was logged in the last hours (watching
  /// the end twice is not a rewatch).
  void _logIfWatched() {
    final target = _entry.watch;
    if (_logged || target == null || _duration < const Duration(minutes: 1)) {
      return;
    }
    if (_position.inMilliseconds < _duration.inMilliseconds * _threshold ||
        DateTime.now().isBefore(_logRetry)) {
      return;
    }
    _logged = true;
    final last = _store.lastWatched(target);
    if (_store.watchState(target) == true &&
        last != null &&
        DateTime.now().difference(last) < const Duration(hours: 6)) {
      return;
    }
    final e = _entry;
    final logged = _store.tryWrite(
      () => _store.logWatch(
        target,
        device: _device,
        title: [e.title, if (target.isEpisode) _code(target)].join(' · '),
      ),
      wait: const Duration(seconds: 1),
    );
    // Busy: tried again a few seconds later.
    if (!logged) {
      _logged = false;
      _logRetry = DateTime.now().add(const Duration(seconds: 5));
      return;
    }
    Future.microtask(_userData.bump);
  }

  static String _code(WatchTarget t) =>
      'S${t.season.toString().padLeft(2, '0')}'
      'E${t.episode.toString().padLeft(2, '0')}';

  void _seekBy(Duration delta) {
    if (_duration == Duration.zero) return;
    var target = _position + delta;
    if (target < Duration.zero) target = Duration.zero;
    if (target > _duration) target = _duration - const Duration(seconds: 1);
    _player.seek(target);
    _showOverlay();
  }

  void _showOverlay({bool keep = false}) {
    _overlayTimer?.cancel();
    if (mounted) setState(() => _overlay = true);
    if (!keep && _player.state.playing) {
      _overlayTimer = Timer(const Duration(seconds: 4), () {
        if (mounted && _player.state.playing) setState(() => _overlay = false);
      });
    }
  }

  Future<void> _togglePlay() async {
    if (_failed) {
      await _open(_index);
      return;
    }
    await _player.playOrPause();
    _showOverlay(keep: !_player.state.playing);
  }

  Future<void> _toggleFullscreen() async {
    if (ref.read(formFactorProvider) != FormFactor.desktop) return;
    setState(() => _fullscreen = !_fullscreen);
    await setFullscreen(_fullscreen);
    // The controls in sight (and clickable) right after the change.
    if (mounted) _showOverlay();
  }

  Future<void> _showTracks() async {
    _overlayTimer?.cancel();
    await showDialog<void>(
      context: context,
      builder: (_) => TracksDialog(player: _player),
    );
    if (mounted) _showOverlay();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final repeatable = {
      LogicalKeyboardKey.arrowLeft: const Duration(seconds: -10),
      LogicalKeyboardKey.arrowRight: const Duration(seconds: 10),
      LogicalKeyboardKey.mediaRewind: const Duration(seconds: -30),
      LogicalKeyboardKey.mediaFastForward: const Duration(seconds: 30),
    }[key];
    if (repeatable != null) {
      _seekBy(repeatable);
      return KeyEventResult.handled;
    }
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (key == LogicalKeyboardKey.select ||
        key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.space ||
        key == LogicalKeyboardKey.mediaPlayPause ||
        key == LogicalKeyboardKey.mediaPlay ||
        key == LogicalKeyboardKey.mediaPause) {
      _togglePlay();
    } else if (key == LogicalKeyboardKey.arrowUp ||
        key == LogicalKeyboardKey.arrowDown ||
        key == LogicalKeyboardKey.info) {
      _showOverlay();
    } else if (key == LogicalKeyboardKey.contextMenu ||
        key == LogicalKeyboardKey.keyT) {
      _showTracks();
    } else if ((key == LogicalKeyboardKey.keyN ||
            key == LogicalKeyboardKey.mediaTrackNext) &&
        _index + 1 < widget.queue.length) {
      _open(_index + 1, resume: false);
    } else if (key == LogicalKeyboardKey.keyF ||
        key == LogicalKeyboardKey.f11) {
      _toggleFullscreen();
    } else if (key == LogicalKeyboardKey.escape && _fullscreen) {
      _toggleFullscreen();
    } else if (key == LogicalKeyboardKey.escape ||
        key == LogicalKeyboardKey.backspace ||
        key == LogicalKeyboardKey.browserBack ||
        key == LogicalKeyboardKey.goBack) {
      // Back: Escape on a computer, Back on a remote.
      Navigator.of(context).maybePop();
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    // Touch and mouse need buttons; the remote has its own keys.
    final mobile = !ref.watch(formFactorProvider).isTv;
    final desktop = ref.watch(formFactorProvider) == FormFactor.desktop;
    final hasNext = _index + 1 < widget.queue.length;
    return Scaffold(
      backgroundColor: Colors.black,
      body: Focus(
        autofocus: true,
        onKeyEvent: _onKey,
        child: MouseRegion(
          onHover: (_) => _showOverlay(),
          // A double click fills the screen on a computer; a double tap
          // pauses on a phone.
          child: MouseDoubleClick(
            onDoubleClick: desktop ? _toggleFullscreen : null,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () =>
                  _overlay ? setState(() => _overlay = false) : _showOverlay(),
              // Phone and tablet: brightness, volume, time (PlayerGestures).
              child: _touchGestures(
                touch: mobile && !desktop,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Video(
                      controller: _video,
                      controls: NoVideoControls,
                      fill: Colors.black,
                    ),
                    if (_status != null)
                      Center(
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 20,
                            vertical: 12,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.black54,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(_status!),
                        ),
                      ),
                    AnimatedOpacity(
                      opacity: _overlay ? 1 : 0,
                      duration: const Duration(milliseconds: 200),
                      child: IgnorePointer(
                        ignoring: !_overlay,
                        child: _VodOverlay(
                          player: _player,
                          entry: _entry,
                          showButtons: mobile,
                          hasNext: hasNext,
                          onClose: () => Navigator.of(context).maybePop(),
                          onPlayPause: _togglePlay,
                          onSeekBy: _seekBy,
                          onTracks: _showTracks,
                          onNext: () => _open(_index + 1, resume: false),
                          fullscreen: _fullscreen,
                          onFullscreen: desktop ? _toggleFullscreen : null,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _touchGestures({required bool touch, required Widget child}) => touch
      ? PlayerGestures(
          volume: () => _player.state.volume,
          setVolume: _player.setVolume,
          onSeekBy: _seekBy,
          position: () => _position,
          duration: () => _duration,
          onDoubleTap: _togglePlay,
          child: child,
        )
      : child;
}

class _VodOverlay extends StatelessWidget {
  const _VodOverlay({
    required this.player,
    required this.entry,
    required this.showButtons,
    required this.hasNext,
    required this.onClose,
    required this.onPlayPause,
    required this.onSeekBy,
    required this.onTracks,
    required this.onNext,
    this.fullscreen = false,
    this.onFullscreen,
  });

  final Player player;
  final VodEntry entry;
  final bool showButtons;
  final bool hasNext;
  final VoidCallback onClose;
  final VoidCallback onPlayPause;
  final ValueChanged<Duration> onSeekBy;
  final VoidCallback onTracks;
  final VoidCallback onNext;
  final bool fullscreen;

  /// Null where the window cannot fill the screen (TV, phone).
  final VoidCallback? onFullscreen;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Colors.black54, Colors.transparent, Colors.black87],
          stops: [0, 0.4, 1],
        ),
      ),
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 12, 24, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  if (showButtons)
                    IconButton(
                      icon: const Icon(Icons.arrow_back),
                      onPressed: onClose,
                    ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          entry.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        if (entry.subtitle != null)
                          Text(
                            entry.subtitle!,
                            style: const TextStyle(color: BtfColors.blush),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
              const Spacer(),
              StreamBuilder<Duration>(
                stream: player.stream.position,
                builder: (context, _) {
                  final position = player.state.position;
                  final duration = player.state.duration;
                  final max = duration.inMilliseconds.toDouble();
                  return Column(
                    children: [
                      ExcludeFocus(
                        child: Slider(
                          value: position.inMilliseconds
                              .clamp(0, max <= 0 ? 0 : max)
                              .toDouble(),
                          max: max <= 0 ? 1 : max,
                          activeColor: BtfColors.rose,
                          onChanged: max <= 0
                              ? null
                              : (v) => player.seek(
                                  Duration(milliseconds: v.round()),
                                ),
                        ),
                      ),
                      Row(
                        children: [
                          Text(formatDuration(position)),
                          const Spacer(),
                          Text(
                            duration == Duration.zero
                                ? ''
                                : '-${formatDuration(duration - position)}',
                            style: const TextStyle(color: BtfColors.blush),
                          ),
                        ],
                      ),
                    ],
                  );
                },
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (showButtons) ...[
                    IconButton(
                      iconSize: 32,
                      icon: const Icon(Icons.replay_10),
                      onPressed: () => onSeekBy(const Duration(seconds: -10)),
                    ),
                    StreamBuilder<bool>(
                      stream: player.stream.playing,
                      builder: (context, _) => IconButton(
                        iconSize: 48,
                        icon: Icon(
                          player.state.playing
                              ? Icons.pause_circle
                              : Icons.play_circle,
                        ),
                        onPressed: onPlayPause,
                      ),
                    ),
                    IconButton(
                      iconSize: 32,
                      icon: const Icon(Icons.forward_10),
                      onPressed: () => onSeekBy(const Duration(seconds: 10)),
                    ),
                  ] else
                    StreamBuilder<bool>(
                      stream: player.stream.playing,
                      builder: (context, _) => Icon(
                        player.state.playing ? Icons.pause : Icons.play_arrow,
                        size: 32,
                      ),
                    ),
                  const SizedBox(width: 24),
                  IconButton(
                    tooltip: 'Pistes audio et sous-titres',
                    icon: const Icon(Icons.subtitles_outlined),
                    onPressed: onTracks,
                  ),
                  if (hasNext)
                    TextButton.icon(
                      icon: const Icon(Icons.skip_next),
                      label: const Text('Épisode suivant'),
                      onPressed: onNext,
                    ),
                  if (onFullscreen != null)
                    IconButton(
                      tooltip: fullscreen
                          ? 'Quitter le plein écran'
                          : 'Plein écran',
                      icon: Icon(
                        fullscreen ? Icons.fullscreen_exit : Icons.fullscreen,
                      ),
                      onPressed: onFullscreen,
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// `1:52:10` or `42:05`.
String formatDuration(Duration d) {
  String two(int n) => n.toString().padLeft(2, '0');
  final h = d.inHours, m = d.inMinutes % 60, s = d.inSeconds % 60;
  return h > 0 ? '$h:${two(m)}:${two(s)}' : '$m:${two(s)}';
}
