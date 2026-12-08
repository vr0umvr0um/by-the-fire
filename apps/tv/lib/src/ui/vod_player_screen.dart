import 'dart:async';

import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_ui/btf_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/downloads.dart';
import '../data/providers.dart';
import '../data/watch.dart';
import '../platform/display_rate.dart';
import '../platform/form_factor.dart';
import '../platform/player_window.dart';
import '../player/playback.dart';
import 'fullscreen.dart';
import 'player_extras.dart';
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
/// episode (also offered 10 s after an episode ends), F full screen
/// (Windows). Options: tracks (remembered for the series), speed, sleep
/// timer. The position is saved as you watch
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
  late final _player = Playback(
    mpv: ref.read(catalogStoreProvider).setting(playerEngineKey) == 'mpv',
    bufferSize: 64 * 1024 * 1024,
    compatible:
        ref.read(catalogStoreProvider).setting(compatibleVideoKey) == 'true',
  );
  DisplayRate? _rate;
  PlayerWindow? _window;

  /// Shrunk into a small window over other apps (phone).
  bool _inPip = false;

  /// The player itself, and the first button of its bar: Down goes into
  /// the bar, Back out of it.
  final _rootFocus = FocusNode(debugLabel: 'Lecteur');
  final _playFocus = FocusNode(debugLabel: 'Lecture');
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

  /// Windows: shrunk into a small window over the others.
  bool _small = false;
  DateTime _lastSave = DateTime.fromMillisecondsSinceEpoch(0);

  /// Logged in the journal during this playback of the current entry.
  bool _logged = false;

  /// The journal was busy: not tried again before this time.
  DateTime _logRetry = DateTime.fromMillisecondsSinceEpoch(0);
  late final double _threshold;
  late final String _device;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;

  /// Seconds before the next episode starts on its own; null when no
  /// countdown runs.
  int? _nextIn;
  Timer? _nextTimer;
  static const _countdown = 10;

  /// Past the watched threshold with a next episode: « Passer le
  /// générique ». Back hides it for this episode.
  bool _credits = false;
  bool _creditsDismissed = false;

  late final _sleep = SleepTimer(
    onWarn: () {
      if (mounted) setState(() => _sleepWarning = true);
    },
    onSleep: () {
      _player.pause();
      if (mounted) Navigator.of(context).maybePop();
    },
  );
  bool _sleepWarning = false;

  /// The remembered languages were applied to the current entry.
  bool _tracksApplied = false;

  @override
  void initState() {
    super.initState();
    // On a TV, the screen's refresh rate follows the video (Réglages).
    _rate = DisplayRate.follow(
      _player,
      enabled:
          ref.read(formFactorProvider).isTv &&
          ref.read(catalogStoreProvider).setting(matchRateKey) != 'false',
    );
    _window = PlayerWindow.follow(
      _player,
      pip: ref.read(formFactorProvider).isMobile,
      onPip: (inPip) {
        if (mounted) setState(() => _inPip = inPip);
      },
    );
    _store = ref.read(catalogStoreProvider);
    _userData = ref.read(userDataRevisionProvider.notifier);
    _threshold = _store.watchThreshold;
    _device = ref.read(deviceNameProvider);
    _subscriptions
      ..add(
        _player.stream.position.listen((p) {
          _position = p;
          _logIfWatched();
          final credits =
              !_creditsDismissed &&
              _index + 1 < widget.queue.length &&
              _duration >= const Duration(minutes: 1) &&
              p.inMilliseconds >= _duration.inMilliseconds * _threshold &&
              p < _duration;
          if (credits != _credits && mounted) {
            setState(() => _credits = credits);
          }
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
        _player.stream.error.listen((error) {
          if (!mounted) return;
          setState(() {
            _failed = true;
            _status = playbackErrorMessage(error, live: false);
          });
          _showOverlay(keep: true);
        }),
      )
      ..add(_player.stream.tracks.listen(_applyTrackPreference))
      ..add(
        _player.stream.completed.listen((done) {
          if (!done || _duration == Duration.zero) return;
          _position = _duration;
          _logIfWatched();
          _save(wait: const Duration(seconds: 1), refresh: true);
          if (_index + 1 < widget.queue.length) _startCountdown();
        }),
      );
    if (_store.setting(normalizeKey) == 'true') _player.setNormalize(true);
    holdMediaKeys(_onMediaKey);
    _open(_index, resume: widget.resume);
  }

  void _onMediaKey(String key) {
    switch (key) {
      case 'playPause':
        _togglePlay();
      case 'next' when _index + 1 < widget.queue.length:
        _open(_index + 1, resume: false);
      case 'stop':
        Navigator.of(context).maybePop();
    }
  }

  Future<void> _screenshot() async {
    if (ref.read(formFactorProvider) != FormFactor.desktop) return;
    final e = _entry;
    final path = await saveScreenshot(
      _player,
      [e.title, ?e.subtitle].join(' '),
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          path == null
              ? 'Capture impossible avec ce lecteur'
              : 'Capture enregistrée dans Images › By The Fire',
        ),
      ),
    );
  }

  @override
  void dispose() {
    // Never long: leaving must feel instant (the position is also saved
    // every 10 s while playing).
    _save(refresh: true);
    _rootFocus.dispose();
    _playFocus.dispose();
    for (final s in _subscriptions) {
      s.cancel();
    }
    _overlayTimer?.cancel();
    _nextTimer?.cancel();
    _sleep.cancel();
    releaseMediaKeys(_onMediaKey);
    if (_fullscreen) setFullscreen(false);
    if (_small) setWindowPip(false, _store);
    _rate?.leave();
    _window?.leave();
    _player.dispose();
    super.dispose();
  }

  /// The end of an episode: the next one in [_countdown] seconds, unless
  /// cancelled.
  void _startCountdown() {
    _nextTimer?.cancel();
    setState(() => _nextIn = _countdown);
    _showOverlay(keep: true);
    _nextTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) return t.cancel();
      final left = (_nextIn ?? 0) - 1;
      if (left <= 0) {
        t.cancel();
        _open(_index + 1);
      } else {
        setState(() => _nextIn = left);
      }
    });
  }

  void _skipCreditsLater() => setState(() {
    _credits = false;
    _creditsDismissed = true;
  });

  void _cancelCountdown() {
    _nextTimer?.cancel();
    setState(() => _nextIn = null);
  }

  /// Plays the tracks in the languages last chosen for this work.
  void _applyTrackPreference(Tracks tracks) {
    // Only "auto" and "no" so far: the real tracks come a bit later.
    if (_tracksApplied || tracks.audio.length + tracks.subtitle.length <= 4) {
      return;
    }
    _tracksApplied = true;
    final e = _entry;
    final wanted = _store.trackPreference(e.sourceId, e.groupKey);
    if (wanted == null) return;
    final audio = tracks.audio.where((t) => t.id != 'auto' && t.id != 'no');
    final a = matchLanguage([for (final t in audio) t.language], wanted.audio);
    if (a != null) _player.setAudioTrack(audio.elementAt(a));
    if (wanted.subtitle == TrackPreference.none) {
      _player.setSubtitleTrack(SubtitleTrack.no());
      return;
    }
    final subs = tracks.subtitle.where((t) => t.id != 'auto' && t.id != 'no');
    final s = matchLanguage([
      for (final t in subs) t.language,
    ], wanted.subtitle);
    if (s != null) _player.setSubtitleTrack(subs.elementAt(s));
  }

  Future<void> _open(int index, {bool resume = true}) async {
    if (index != _index) {
      _save(wait: const Duration(seconds: 1), refresh: true);
    }
    _nextTimer?.cancel();
    setState(() {
      _nextIn = null;
      _credits = false;
      _creditsDismissed = false;
      _tracksApplied = false;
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
    await _player.open(url.toString(), start: start);
  }

  /// The downloaded file when there is one: played without network.
  Future<Uri?> _urlOf(VodEntry e) async {
    final file = ref.read(downloadsProvider.notifier).fileOf(e);
    if (file != null) return Uri.file(file.path);
    return ref.read(downloadUrlProvider)(e);
  }

  /// Saves where the playback is. Never waits for the database: if an
  /// import or the TMDB matching is writing, it is tried again later.
  /// [refresh]: the lists showing the progress are told, when leaving or
  /// at the end only. Every 10 s, they would be built again behind the
  /// player, and a small TV box pays that with a stutter of the video.
  void _save({
    Duration wait = const Duration(milliseconds: 200),
    bool refresh = false,
  }) {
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
    // Lists showing the progress refresh after the current frame.
    if (refresh) Future.microtask(_userData.bump);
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
        if (!mounted || !_player.state.playing) return;
        setState(() => _overlay = false);
        if (!_rootFocus.hasPrimaryFocus) _rootFocus.requestFocus();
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
    if (_small) return _toggleSmall();
    setState(() => _fullscreen = !_fullscreen);
    await setFullscreen(
      _fullscreen,
      screen: int.tryParse(_store.setting(fullscreenScreenKey) ?? ''),
    );
    // The controls in sight (and clickable) right after the change.
    if (mounted) _showOverlay();
  }

  Future<void> _showTracks() async {
    _overlayTimer?.cancel();
    final e = _entry;
    await showDialog<void>(
      context: context,
      builder: (_) => TracksDialog(
        player: _player,
        speed: true,
        sleepAt: _sleep.at,
        onSleep: _setSleep,
        onAudio: (l) => _store.tryWrite(
          () => _store.setTrackPreference(e.sourceId, e.groupKey, audio: l),
        ),
        onSubtitle: (l) => _store.tryWrite(
          () => _store.setTrackPreference(e.sourceId, e.groupKey, subtitle: l),
        ),
      ),
    );
    if (mounted) _showOverlay();
  }

  void _setSleep(Duration? after) {
    _sleep.set(after);
    setState(() => _sleepWarning = false);
  }

  /// Windows: the player in a small window over the others, or back.
  Future<void> _toggleSmall() async {
    if (ref.read(formFactorProvider) != FormFactor.desktop) return;
    setState(() {
      _small = !_small;
      _fullscreen = false;
    });
    await setWindowPip(_small, _store);
    if (mounted) _showOverlay();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    // A button of the bar has the focus: the arrows go from one to the
    // other and OK presses it; Back leaves the bar.
    if (!_rootFocus.hasPrimaryFocus) {
      _showOverlay();
      if (event is KeyDownEvent && _backKeys.contains(key)) {
        _rootFocus.requestFocus();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    // The countdown and the sleep warning answer OK and Back first.
    if ((_nextIn != null || _sleepWarning) && event is KeyDownEvent) {
      final ok = _okKeys.contains(key) || key == LogicalKeyboardKey.keyN;
      final back = _backKeys.contains(key);
      if (_nextIn != null && ok) {
        _open(_index + 1);
        return KeyEventResult.handled;
      }
      if (_nextIn != null && back) {
        _cancelCountdown();
        return KeyEventResult.handled;
      }
      if (_sleepWarning && (ok || back)) {
        _setSleep(null);
        return KeyEventResult.handled;
      }
    }
    if (_credits && _nextIn == null && event is KeyDownEvent) {
      if (_okKeys.contains(key) || key == LogicalKeyboardKey.keyN) {
        _open(_index + 1, resume: false);
        return KeyEventResult.handled;
      }
      if (_backKeys.contains(key)) {
        _skipCreditsLater();
        return KeyEventResult.handled;
      }
    }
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
    if (_okKeys.contains(key)) {
      _togglePlay();
    } else if (key == LogicalKeyboardKey.arrowDown) {
      // Into the bar: pause, ±10 s, tracks, next episode…
      _showOverlay();
      _playFocus.requestFocus();
    } else if (key == LogicalKeyboardKey.arrowUp ||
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
    } else if (key == LogicalKeyboardKey.keyC) {
      _screenshot();
    } else if (key == LogicalKeyboardKey.escape && (_fullscreen || _small)) {
      _toggleFullscreen();
    } else if (_backKeys.contains(key)) {
      // Back: Escape on a computer, Back on a remote.
      Navigator.of(context).maybePop();
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  static final _okKeys = {
    LogicalKeyboardKey.select,
    LogicalKeyboardKey.enter,
    LogicalKeyboardKey.numpadEnter,
    LogicalKeyboardKey.space,
    LogicalKeyboardKey.mediaPlayPause,
    LogicalKeyboardKey.mediaPlay,
    LogicalKeyboardKey.mediaPause,
  };
  static final _backKeys = {
    LogicalKeyboardKey.escape,
    LogicalKeyboardKey.backspace,
    LogicalKeyboardKey.browserBack,
    LogicalKeyboardKey.goBack,
  };

  @override
  Widget build(BuildContext context) {
    // Touch and mouse need buttons; the remote has its own keys.
    final mobile = !ref.watch(formFactorProvider).isTv;
    final desktop = ref.watch(formFactorProvider) == FormFactor.desktop;
    final hasNext = _index + 1 < widget.queue.length;
    return Scaffold(
      // The Android player's picture lies behind: see-through.
      backgroundColor: _player.behind ? Colors.transparent : Colors.black,
      body: Focus(
        focusNode: _rootFocus,
        autofocus: true,
        // Never reached with the arrows: it covers the whole screen and
        // would win over the next button of the bar.
        skipTraversal: true,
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
                    _player.view(look: ref.watch(subtitleLookProvider)),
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
                          child: Text(_status!, textAlign: TextAlign.center),
                        ),
                      ),
                    AnimatedOpacity(
                      opacity: _overlay && !_inPip && !_small ? 1 : 0,
                      duration: const Duration(milliseconds: 200),
                      child: IgnorePointer(
                        ignoring: !_overlay || _inPip || _small,
                        // Hidden, its buttons cannot take the focus.
                        child: ExcludeFocus(
                          excluding: !_overlay || _inPip || _small,
                          child: RemoteButtons(
                            child: _VodOverlay(
                              player: _player,
                              entry: _entry,
                              playFocus: _playFocus,
                              remoteHint: !mobile,
                              showButtons: true,
                              hasNext: hasNext,
                              onClose: () => Navigator.of(context).maybePop(),
                              onPlayPause: _togglePlay,
                              onSeekBy: _seekBy,
                              onTracks: _showTracks,
                              onNext: () => _open(_index + 1, resume: false),
                              fullscreen: _fullscreen,
                              onFullscreen: desktop ? _toggleFullscreen : null,
                              onSmall: desktop ? _toggleSmall : null,
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (_small)
                      SmallWindowControls(
                        visible: _overlay,
                        onExpand: _toggleSmall,
                        playing: _player.stream.playing,
                        playingNow: _player.state.playing,
                        onPlayPause: _togglePlay,
                      ),
                    if (_nextIn != null && !_small)
                      PlayerBanner(
                        text: 'Épisode suivant dans $_nextIn s',
                        hint: mobile ? null : 'OK : lire · Retour : annuler',
                        actions: [
                          ('Lire maintenant', () => _open(_index + 1)),
                          ('Annuler', _cancelCountdown),
                        ],
                      )
                    else if (_credits && !_small)
                      PlayerBanner(
                        text: 'Générique de fin',
                        hint: mobile
                            ? null
                            : 'OK : épisode suivant · Retour : rester',
                        actions: [
                          (
                            'Passer le générique',
                            () => _open(_index + 1, resume: false),
                          ),
                          ('Rester', _skipCreditsLater),
                        ],
                      )
                    else if (_sleepWarning)
                      PlayerBanner(
                        text: 'Mise en veille dans 1 min',
                        hint: mobile ? null : 'OK : continuer à regarder',
                        actions: [('Continuer', () => _setSleep(null))],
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
    required this.playFocus,
    required this.showButtons,
    this.remoteHint = false,
    required this.hasNext,
    required this.onClose,
    required this.onPlayPause,
    required this.onSeekBy,
    required this.onTracks,
    required this.onNext,
    this.fullscreen = false,
    this.onFullscreen,
    this.onSmall,
  });

  final Playback player;
  final VodEntry entry;
  final FocusNode playFocus;
  final bool showButtons;

  /// Says how to reach the buttons with a remote.
  final bool remoteHint;
  final bool hasNext;
  final VoidCallback onClose;
  final VoidCallback onPlayPause;
  final ValueChanged<Duration> onSeekBy;
  final VoidCallback onTracks;
  final VoidCallback onNext;
  final bool fullscreen;

  /// Null where the window cannot fill the screen (TV, phone).
  final VoidCallback? onFullscreen;

  /// Null where the window cannot shrink (TV, phone).
  final VoidCallback? onSmall;

  @override
  Widget build(BuildContext context) {
    // A phone held upright: the buttons must fit its width.
    final narrow = MediaQuery.sizeOf(context).width < 600;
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
                        focusNode: playFocus,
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
                  SizedBox(width: narrow ? 8 : 24),
                  IconButton(
                    tooltip: 'Pistes audio et sous-titres',
                    icon: const Icon(Icons.subtitles_outlined),
                    onPressed: onTracks,
                  ),
                  if (hasNext)
                    narrow
                        ? IconButton(
                            tooltip: 'Épisode suivant',
                            icon: const Icon(Icons.skip_next),
                            onPressed: onNext,
                          )
                        : TextButton.icon(
                            icon: const Icon(Icons.skip_next),
                            label: const Text('Épisode suivant'),
                            onPressed: onNext,
                          ),
                  if (onSmall != null)
                    IconButton(
                      tooltip: "Image dans l'image",
                      icon: const Icon(Icons.picture_in_picture_alt),
                      onPressed: onSmall,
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
              if (remoteHint)
                const Center(
                  child: Text(
                    '↓ : boutons · Retour : quitter les boutons',
                    style: TextStyle(color: BtfColors.blush, fontSize: 12),
                  ),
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
