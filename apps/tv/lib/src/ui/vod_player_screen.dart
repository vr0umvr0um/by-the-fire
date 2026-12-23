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
import 'focus_tile.dart';
import 'fullscreen.dart';
import 'intro_skip.dart';
import 'player_extras.dart';
import 'player_gestures.dart';
import 'tracks_dialog.dart';

/// A movie or an episode to play.
/// « Film suivant » or « Épisode suivant », after the current video.
String nextLabel(VodEntry next) =>
    next.kind == ContentKind.movie ? 'Film suivant' : 'Épisode suivant';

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
/// timer. The position is saved as you watch and offered again next time.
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

class _VodPlayerScreenState extends ConsumerState<VodPlayerScreen>
    with PlayerChrome<VodPlayerScreen> {
  @override
  Playback get player => _player;
  @override
  CatalogStore get store => _store;

  late final _player = Playback();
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
  late final Duration _step;
  late final CatalogRevision _userData;

  late int _index = widget.index;
  VodEntry get _entry => widget.queue[_index];

  bool _overlay = true;
  Timer? _overlayTimer;
  String? _status;
  bool _failed = false;
  DateTime _lastSave = DateTime.fromMillisecondsSinceEpoch(0);

  /// Logged in the journal during this playback of the current entry.
  bool _logged = false;
  bool _nextAsked = false;

  /// Its series was put in « Je regarde » of the tracker.
  bool _followed = false;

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

  /// Opening credits of an episode: skipped up to their end, or that end
  /// to mark. Back hides « Passer le générique » for this episode.
  IntroOffer _intro = IntroOffer.none;
  bool _introDismissed = false;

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
    _player.setDeinterlace(_store.setting(deinterlaceKey) == 'true');
    _player.setPassthrough(_store.setting(passthroughKey) == 'true');
    _step = seekStepOf(_store);
    _userData = ref.read(userDataRevisionProvider.notifier);
    _threshold = _store.watchThreshold;
    _device = ref.read(deviceNameProvider);
    _subscriptions
      ..add(
        _player.stream.position.listen((p) {
          _position = p;
          _followIfStarted();
          _logIfWatched();
          _downloadNext();
          final credits =
              !_creditsDismissed &&
              _index + 1 < widget.queue.length &&
              _duration >= const Duration(minutes: 1) &&
              p.inMilliseconds >= _duration.inMilliseconds * _threshold &&
              p < _duration;
          if (credits != _credits && mounted) {
            setState(() => _credits = credits);
          }
          final intro = _entry.kind == ContentKind.episode
              ? introOffer(p, introEndOf(_store, _entry.groupKey))
              : IntroOffer.none;
          if (intro != _intro && mounted) setState(() => _intro = intro);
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
          _downloadNext();
          _save(wait: const Duration(seconds: 1), refresh: true);
          if (_index + 1 < widget.queue.length) _startCountdown();
        }),
      );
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
    sleepTimer.cancel();
    releaseMediaKeys(_onMediaKey);
    if (isFullscreen) setFullscreen(false);
    if (isSmall) setWindowPip(false, _store);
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

  void _skipIntro() {
    final end = introEndOf(_store, _entry.groupKey);
    if (end != null) _player.seek(end);
  }

  void _markIntroEnd() {
    rememberIntroEnd(_store, _entry.groupKey, _position);
    setState(() => _intro = IntroOffer.mark);
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      const SnackBar(
        content: Text('Fin du générique retenue pour cette série'),
      ),
    );
  }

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
      _intro = IntroOffer.none;
      _introDismissed = false;
      _tracksApplied = false;
      _index = index;
      _logged = false;
      _nextAsked = false;
      _followed = false;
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
    await _player.open(
      url.toString(),
      start: start,
      headers: _store.customSourceHeaders(entry.sourceId),
    );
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

  /// After 30 s of an episode, its series goes to « Je regarde ».
  void _followIfStarted() {
    final target = _entry.watch;
    if (_followed ||
        target == null ||
        !target.isEpisode ||
        _position < const Duration(seconds: 30)) {
      return;
    }
    _followed = true;
    final tmdb = _store
        .itemForTmdb(_entry.sourceId, TmdbKind.tv, target.tmdbId)
        ?.tmdb;
    final changed = _store.followSeries(
      target.tmdbId,
      title: tmdb?.title ?? _entry.title,
      originalTitle: tmdb?.originalTitle,
      year: tmdb?.year,
      poster: tmdb?.poster,
    );
    if (changed) Future.microtask(_userData.bump);
  }

  /// Past the threshold, a downloaded episode asks for the next one: once
  /// per playback.
  void _downloadNext() {
    if (_nextAsked ||
        _duration < const Duration(minutes: 1) ||
        _position.inMilliseconds < _duration.inMilliseconds * _threshold) {
      return;
    }
    _nextAsked = true;
    ref.read(downloadsProvider.notifier).watched(_entry).ignore();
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

  @override
  void showOverlay({bool keep = false}) => _showOverlay(keep: keep);

  void _showOverlay({bool keep = false}) {
    _overlayTimer?.cancel();
    if (mounted) setState(() => _overlay = true);
    if (!keep && _player.state.playing) {
      _overlayTimer = Timer(overlayDelayOf(_store), () {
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

  Future<void> _showTracks() async {
    _overlayTimer?.cancel();
    final e = _entry;
    var goTo = false;
    await showDialog<void>(
      context: context,
      builder: (dialog) => TracksDialog(
        player: _player,
        speed: true,
        extra: [
          FocusTile(
            autofocus: true,
            onTap: () {
              goTo = true;
              Navigator.of(dialog).pop();
            },
            child: const Row(
              children: [
                Icon(Icons.schedule, size: 18),
                SizedBox(width: 12),
                Text('Aller à un instant…'),
              ],
            ),
          ),
        ],
        sleepAt: sleepTimer.at,
        onSleep: setSleep,
        onAudio: (l) => _store.tryWrite(
          () => _store.setTrackPreference(e.sourceId, e.groupKey, audio: l),
        ),
        onSubtitle: (l) => _store.tryWrite(
          () => _store.setTrackPreference(e.sourceId, e.groupKey, subtitle: l),
        ),
      ),
    );
    if (goTo && mounted) {
      final at = await askPlayTime(context);
      if (at != null && mounted) _seekBy(at - _position);
    }
    if (mounted) _showOverlay();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    // A button of the bar has the focus: the arrows go from one to the
    // other and OK presses it; Back leaves the bar.
    if (!_rootFocus.hasPrimaryFocus) {
      _showOverlay();
      if (event is KeyDownEvent && playerBackKeys.contains(key)) {
        _rootFocus.requestFocus();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    // The countdown and the sleep warning answer OK and Back first.
    if ((_nextIn != null || sleepWarning) && event is KeyDownEvent) {
      final ok = _okKeys.contains(key) || key == LogicalKeyboardKey.keyN;
      final back = playerBackKeys.contains(key);
      if (_nextIn != null && ok) {
        _open(_index + 1);
        return KeyEventResult.handled;
      }
      if (_nextIn != null && back) {
        _cancelCountdown();
        return KeyEventResult.handled;
      }
      if (sleepWarning && (ok || back)) {
        setSleep(null);
        return KeyEventResult.handled;
      }
    }
    if (_intro == IntroOffer.skip &&
        !_introDismissed &&
        event is KeyDownEvent) {
      if (_okKeys.contains(key)) {
        _skipIntro();
        return KeyEventResult.handled;
      }
      if (playerBackKeys.contains(key)) {
        setState(() => _introDismissed = true);
        return KeyEventResult.handled;
      }
    }
    if (_credits && _nextIn == null && event is KeyDownEvent) {
      if (_okKeys.contains(key) || key == LogicalKeyboardKey.keyN) {
        _open(_index + 1, resume: false);
        return KeyEventResult.handled;
      }
      if (playerBackKeys.contains(key)) {
        _skipCreditsLater();
        return KeyEventResult.handled;
      }
    }
    final repeatable = {
      LogicalKeyboardKey.arrowLeft: -_step,
      LogicalKeyboardKey.arrowRight: _step,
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
      toggleFullscreen();
    } else if (key == LogicalKeyboardKey.escape && (isFullscreen || isSmall)) {
      toggleFullscreen();
    } else if (playerBackKeys.contains(key)) {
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
        child: TouchLock(
          child: MouseRegion(
            onHover: (_) => _showOverlay(),
            // A double click fills the screen on a computer; a double tap
            // pauses on a phone.
            child: MouseDoubleClick(
              onDoubleClick: desktop ? toggleFullscreen : null,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => _overlay
                    ? setState(() => _overlay = false)
                    : _showOverlay(),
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
                        opacity: _overlay && !_inPip && !isSmall ? 1 : 0,
                        duration: const Duration(milliseconds: 200),
                        child: IgnorePointer(
                          ignoring: !_overlay || _inPip || isSmall,
                          // Hidden, its buttons cannot take the focus.
                          child: ExcludeFocus(
                            excluding: !_overlay || _inPip || isSmall,
                            child: RemoteButtons(
                              child: _VodOverlay(
                                player: _player,
                                entry: _entry,
                                playFocus: _playFocus,
                                remoteHint: !mobile,
                                showButtons: true,
                                next: hasNext
                                    ? nextLabel(widget.queue[_index + 1])
                                    : null,
                                onClose: () => Navigator.of(context).maybePop(),
                                onPlayPause: _togglePlay,
                                onSeekBy: _seekBy,
                                step: _step,
                                onTracks: _showTracks,
                                onNext: () => _open(_index + 1, resume: false),
                                fullscreen: isFullscreen,
                                onFullscreen: desktop ? toggleFullscreen : null,
                                onSmall: desktop ? toggleSmall : null,
                                orientationLock: mobile && !desktop,
                                onMarkIntro: _intro == IntroOffer.mark
                                    ? _markIntroEnd
                                    : null,
                              ),
                            ),
                          ),
                        ),
                      ),
                      if (isSmall)
                        SmallWindowControls(
                          visible: _overlay,
                          onExpand: toggleSmall,
                          playing: _player.stream.playing,
                          playingNow: _player.state.playing,
                          onPlayPause: _togglePlay,
                        ),
                      if (_nextIn != null && !isSmall)
                        PlayerBanner(
                          text:
                              '${nextLabel(widget.queue[_index + 1])} '
                              'dans $_nextIn s',
                          hint: mobile ? null : 'OK : lire · Retour : annuler',
                          actions: [
                            ('Lire maintenant', () => _open(_index + 1)),
                            ('Annuler', _cancelCountdown),
                          ],
                        )
                      else if (_credits && !isSmall)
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
                      else if (_intro == IntroOffer.skip &&
                          !_introDismissed &&
                          !isSmall)
                        PlayerBanner(
                          text: 'Générique de début',
                          hint: mobile
                              ? null
                              : 'OK : passer le générique · Retour : rester',
                          actions: [
                            ('Passer le générique', _skipIntro),
                            (
                              'Rester',
                              () => setState(() => _introDismissed = true),
                            ),
                          ],
                        )
                      else if (sleepWarning)
                        PlayerBanner(
                          text: 'Mise en veille dans 1 min',
                          hint: mobile ? null : 'OK : continuer à regarder',
                          actions: [('Continuer', () => setSleep(null))],
                        ),
                    ],
                  ),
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
          seekStep: _step,
          position: () => _position,
          duration: () => _duration,
          onDoubleTap: _togglePlay,
          child: child,
        )
      : WheelVolume(
          volume: () => _player.state.volume,
          setVolume: _player.setVolume,
          child: child,
        );
}

class _VodOverlay extends StatelessWidget {
  const _VodOverlay({
    required this.player,
    required this.entry,
    required this.playFocus,
    required this.showButtons,
    this.orientationLock = false,
    this.remoteHint = false,
    required this.next,
    required this.onClose,
    required this.onPlayPause,
    required this.onSeekBy,
    required this.step,
    required this.onTracks,
    required this.onNext,
    this.fullscreen = false,
    this.onFullscreen,
    this.onSmall,
    this.onMarkIntro,
  });

  final Playback player;
  final VodEntry entry;
  final FocusNode playFocus;
  final bool showButtons;

  /// A phone: the button that keeps the screen as it is held.
  final bool orientationLock;

  /// Says how to reach the buttons with a remote.
  final bool remoteHint;

  /// « Film suivant » or « Épisode suivant »; null at the end of the queue.
  final String? next;
  final VoidCallback onClose;
  final VoidCallback onPlayPause;
  final ValueChanged<Duration> onSeekBy;

  /// How far the two jump buttons go.
  final Duration step;
  final VoidCallback onTracks;
  final VoidCallback onNext;
  final bool fullscreen;

  /// Null where the window cannot fill the screen (TV, phone).
  final VoidCallback? onFullscreen;

  /// Null where the window cannot shrink (TV, phone).
  final VoidCallback? onSmall;

  /// « Fin du générique » at this moment; null when it cannot be marked.
  final VoidCallback? onMarkIntro;

  /// Back, the title, the episode.
  Widget _title(BuildContext context) {
    return Row(
      children: [
        if (showButtons)
          IconButton(
            tooltip: 'Retour',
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
    );
  }

  /// Where the playback is, and what remains.
  Widget _seekBar() {
    return StreamBuilder<Duration>(
      stream: player.stream.position,
      builder: (context, _) {
        final position = player.state.position;
        final duration = player.state.duration;
        final max = duration.inMilliseconds.toDouble();
        final quality = StreamDetails(
          width: player.state.width,
          height: player.state.height,
        ).quality;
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
                    : (v) => player.seek(Duration(milliseconds: v.round())),
              ),
            ),
            Row(
              children: [
                Text(formatPlayTime(position)),
                if (quality != null) ...[
                  const SizedBox(width: 12),
                  InfoTag(quality, strong: true),
                ],
                const Spacer(),
                Text(
                  duration == Duration.zero
                      ? ''
                      : '-${formatPlayTime(duration - position)} · fin à '
                            '${formatClock(DateTime.now().add(duration - position))}',
                  style: const TextStyle(color: BtfColors.blush),
                ),
              ],
            ),
          ],
        );
      },
    );
  }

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
              _title(context),
              const Spacer(),
              _seekBar(),
              // Up to nine buttons: a bit smaller rather than cut on a phone.
              Center(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (showButtons) ...[
                        IconButton(
                          iconSize: 32,
                          tooltip: 'Reculer de ${step.inSeconds} s',
                          icon: Icon(seekIcon(step, forward: false)),
                          onPressed: () => onSeekBy(-step),
                        ),
                        StreamBuilder<bool>(
                          stream: player.stream.playing,
                          builder: (context, _) => IconButton(
                            focusNode: playFocus,
                            iconSize: 48,
                            tooltip: player.state.playing ? 'Pause' : 'Lecture',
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
                          tooltip: 'Avancer de ${step.inSeconds} s',
                          icon: Icon(seekIcon(step, forward: true)),
                          onPressed: () => onSeekBy(step),
                        ),
                      ] else
                        StreamBuilder<bool>(
                          stream: player.stream.playing,
                          builder: (context, _) => Icon(
                            player.state.playing
                                ? Icons.pause
                                : Icons.play_arrow,
                            size: 32,
                          ),
                        ),
                      SizedBox(width: narrow ? 8 : 24),
                      if (onMarkIntro case final mark?)
                        narrow
                            ? IconButton(
                                tooltip: 'Fin du générique',
                                icon: const Icon(Icons.flag_outlined),
                                onPressed: mark,
                              )
                            : TextButton.icon(
                                icon: const Icon(Icons.flag_outlined),
                                label: const Text('Fin du générique'),
                                onPressed: mark,
                              ),
                      IconButton(
                        tooltip: 'Pistes audio et sous-titres',
                        icon: const Icon(Icons.subtitles_outlined),
                        onPressed: onTracks,
                      ),
                      if (next case final next?)
                        narrow
                            ? IconButton(
                                tooltip: next,
                                icon: const Icon(Icons.skip_next),
                                onPressed: onNext,
                              )
                            : TextButton.icon(
                                icon: const Icon(Icons.skip_next),
                                label: Text(next),
                                onPressed: onNext,
                              ),
                      if (onSmall != null)
                        IconButton(
                          tooltip: "Image dans l'image",
                          icon: const Icon(Icons.picture_in_picture_alt),
                          onPressed: onSmall,
                        ),
                      if (orientationLock) ...[
                        const OrientationLock(),
                        const TouchLockButton(),
                      ],
                      if (onFullscreen != null)
                        IconButton(
                          tooltip: fullscreen
                              ? 'Quitter le plein écran'
                              : 'Plein écran',
                          icon: Icon(
                            fullscreen
                                ? Icons.fullscreen_exit
                                : Icons.fullscreen,
                          ),
                          onPressed: onFullscreen,
                        ),
                    ],
                  ),
                ),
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
