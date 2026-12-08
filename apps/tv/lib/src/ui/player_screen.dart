import 'dart:async';

import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_ui/btf_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/guide.dart';
import '../data/providers.dart';
import '../platform/display_rate.dart';
import '../platform/form_factor.dart';
import '../platform/player_window.dart';
import '../player/playback.dart';
import 'focus_tile.dart';
import 'fullscreen.dart';
import 'player_extras.dart';
import 'player_gestures.dart';
import 'live_screen.dart';
import 'tracks_dialog.dart';

/// Bumped when a channel is watched: « Récentes » follows, without a
/// synchronisation (the list stays on the device).
final recentChannelsRevisionProvider = NotifierProvider<CatalogRevision, int>(
  CatalogRevision.new,
);

/// Setting: the app opens on the last channel watched.
const resumeChannelKey = 'tv.live.resume';

/// The channels the player zaps through.
abstract class LivePlaylist {
  LivePlaylist._();

  /// One category (or all channels), read from the catalog page by page.
  factory LivePlaylist(CatalogStore store, int sourceId, String? categoryId) =
      _CategoryPlaylist;

  /// A fixed list: favorites, search results.
  factory LivePlaylist.of(List<CatalogItem> items) = _FixedPlaylist;

  int get length;
  CatalogItem? operator [](int index);
}

class _FixedPlaylist extends LivePlaylist {
  _FixedPlaylist(this._items) : super._();
  final List<CatalogItem> _items;

  @override
  int get length => _items.length;

  @override
  CatalogItem? operator [](int index) =>
      index < 0 || index >= _items.length ? null : _items[index];
}

class _CategoryPlaylist extends LivePlaylist {
  _CategoryPlaylist(this._store, this.sourceId, this.categoryId) : super._();

  final CatalogStore _store;
  final int sourceId;
  final String? categoryId;

  static const _pageSize = 100;
  final _pages = <int, List<CatalogItem>>{};

  @override
  late final int length = _store.itemCount(
    sourceId,
    ContentKind.live,
    categoryId: categoryId,
  );

  @override
  CatalogItem? operator [](int index) {
    if (index < 0 || index >= length) return null;
    final page = _pages.putIfAbsent(
      index ~/ _pageSize,
      () => _store.items(
        sourceId,
        ContentKind.live,
        categoryId: categoryId,
        offset: index ~/ _pageSize * _pageSize,
        limit: _pageSize,
      ),
    );
    final i = index % _pageSize;
    return i < page.length ? page[i] : null;
  }
}

/// Full-screen live player.
///
/// Remote / keyboard: up-down or channel keys zap, OK shows the info,
/// digits jump to a channel number, menu (or T) opens the audio and
/// subtitle tracks (and the sleep timer), R or a lone 0 goes back to the
/// previous channel, the red key (or S) adds to the favorites, F toggles full
/// screen (Windows). Touch: tap for the info, swipe up or down to zap.
class PlayerScreen extends ConsumerStatefulWidget {
  const PlayerScreen({super.key, required this.playlist, required this.index});

  final LivePlaylist playlist;
  final int index;

  @override
  ConsumerState<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends ConsumerState<PlayerScreen> {
  static const _maxRetries = 5;

  late final _player = Playback(
    mpv: ref.read(catalogStoreProvider).setting(playerEngineKey) == 'mpv',
    bufferSize: 32 * 1024 * 1024,
    compatible:
        ref.read(catalogStoreProvider).setting(compatibleVideoKey) == 'true',
  );
  DisplayRate? _rate;
  PlayerWindow? _window;

  // Read once: dispose() puts the window back and may not use ref.
  late final CatalogStore _store;

  /// Shrunk into a small window over other apps (phone).
  bool _inPip = false;

  /// The player itself, and the first button of its bar: Left or Right
  /// goes into the bar (Up and Down change channel), Back out of it.
  final _rootFocus = FocusNode(debugLabel: 'Direct');
  final _barFocus = FocusNode(debugLabel: 'Favori');
  final _subscriptions = <StreamSubscription<Object?>>[];

  late int _index = widget.index;
  int? _previousIndex;
  CatalogItem? _item;
  Uri? _url;

  bool _overlay = true;
  Timer? _overlayTimer;
  String? _status;
  int _retries = 0;
  Timer? _retryTimer;
  Timer? _healthyTimer;
  bool _fullscreen = false;

  /// Windows: shrunk into a small window over the others.
  bool _small = false;

  String _digits = '';

  /// What was typed, zeros included: a lone 0 goes back to the previous
  /// channel.
  String _typed = '';
  Timer? _digitsTimer;

  /// The player's last error, to say why when it gives up.
  String? _lastError;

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
    if (_store.setting(normalizeKey) == 'true') {
      _player.setNormalize(true);
    }
    _subscriptions
      ..add(
        _player.stream.error.listen((error) {
          _lastError = error;
          _onFailure();
        }),
      )
      ..add(
        _player.stream.completed.listen((done) {
          if (done) _onFailure(); // A live stream never ends on its own.
        }),
      )
      ..add(
        _player.stream.buffering.listen((buffering) {
          if (!mounted || _retryTimer?.isActive == true) return;
          setState(() => _status = buffering ? 'Chargement…' : null);
        }),
      );
    holdMediaKeys(_onMediaKey);
    _open(_index);
  }

  void _onMediaKey(String key) {
    switch (key) {
      case 'playPause':
        _player.playOrPause();
      case 'next':
        _zap(1);
      case 'previous':
        _zap(-1);
      case 'stop':
        Navigator.of(context).maybePop();
    }
  }

  @override
  void dispose() {
    for (final s in _subscriptions) {
      s.cancel();
    }
    _overlayTimer?.cancel();
    _retryTimer?.cancel();
    _healthyTimer?.cancel();
    _digitsTimer?.cancel();
    _sleep.cancel();
    releaseMediaKeys(_onMediaKey);
    if (_fullscreen) setFullscreen(false);
    if (_small) setWindowPip(false, _store);
    _rate?.leave();
    _window?.leave();
    _player.dispose();
    _rootFocus.dispose();
    _barFocus.dispose();
    super.dispose();
  }

  Future<void> _open(int index, {bool retry = false}) async {
    final item = widget.playlist[index];
    if (item == null) return;
    if (!retry) {
      ref
          .read(catalogStoreProvider)
          .recordChannel(item.sourceId, item.externalId);
      ref.read(recentChannelsRevisionProvider.notifier).bump();
      if (index != _index) _previousIndex = _index;
      _retries = 0;
      _lastError = null;
      _retryTimer?.cancel();
    }
    setState(() {
      _index = index;
      _item = item;
      _status = retry ? _status : 'Chargement…';
    });
    _showOverlay();
    final url = await _urlOf(item);
    if (!mounted || _index != index) return;
    if (url == null) {
      setState(() => _status = 'Identifiants introuvables pour cette source');
      return;
    }
    _url = url;
    await _player.open(url.toString());
    // Once a stream has played for a while, a later cut starts a fresh
    // series of reconnection attempts.
    _healthyTimer?.cancel();
    _healthyTimer = Timer(const Duration(seconds: 20), () => _retries = 0);
  }

  Future<Uri?> _urlOf(CatalogItem item) async {
    if (item.url != null) return Uri.tryParse(item.url!);
    final credentials = await ref.read(
      xtreamCredentialsProvider(item.sourceId).future,
    );
    return credentials?.streamUrl(
      ContentKind.live,
      item.externalId,
      container: item.container,
    );
  }

  void _onFailure() {
    if (!mounted || _url == null || _retryTimer?.isActive == true) return;
    _healthyTimer?.cancel();
    if (_retries >= _maxRetries) {
      setState(() => _status = playbackErrorMessage(_lastError, live: true));
      _showOverlay(keep: true);
      return;
    }
    _retries++;
    setState(() => _status = 'Reconnexion ($_retries/$_maxRetries)…');
    _showOverlay(keep: true);
    _retryTimer = Timer(
      Duration(seconds: 2 * _retries),
      () => _open(_index, retry: true),
    );
  }

  void _zap(int delta) {
    final length = widget.playlist.length;
    if (length == 0) return;
    _open((_index + delta) % length);
  }

  void _showOverlay({bool keep = false}) {
    _overlayTimer?.cancel();
    setState(() => _overlay = true);
    if (!keep) {
      _overlayTimer = Timer(const Duration(seconds: 4), () {
        if (!mounted) return;
        setState(() => _overlay = false);
        if (!_rootFocus.hasPrimaryFocus) _rootFocus.requestFocus();
      });
    }
  }

  void _toggleOverlay() {
    if (_overlay) {
      _overlayTimer?.cancel();
      setState(() => _overlay = false);
    } else {
      _showOverlay();
    }
  }

  void _onOk() {
    if (_retries >= _maxRetries) {
      _open(_index);
    } else {
      _toggleOverlay();
    }
  }

  void _typeDigit(int digit) {
    _digitsTimer?.cancel();
    _typed = '$_typed$digit';
    setState(() => _digits = _typed.replaceFirst(RegExp('^0+'), ''));
    _digitsTimer = Timer(const Duration(milliseconds: 1500), () {
      final number = int.tryParse(_digits);
      final lastChannel = _typed == '0';
      _typed = '';
      setState(() => _digits = '');
      if (lastChannel) {
        _back();
      } else if (number != null &&
          number >= 1 &&
          number <= widget.playlist.length) {
        _open(number - 1);
      }
    });
  }

  /// Back to the channel watched before this one.
  void _back() {
    if (_previousIndex != null) _open(_previousIndex!);
  }

  void _toggleFavorite() {
    final item = _item;
    if (item == null) return;
    final store = ref.read(catalogStoreProvider);
    final favorite = !store.isFavorite(
      item.sourceId,
      ContentKind.live,
      item.externalId,
    );
    store.setFavorite(
      item.sourceId,
      ContentKind.live,
      item.externalId,
      favorite,
    );
    ref.read(userDataRevisionProvider.notifier).bump();
    setState(() {});
    _showOverlay();
  }

  void _setSleep(Duration? after) {
    _sleep.set(after);
    setState(() => _sleepWarning = false);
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
      if (event is KeyDownEvent &&
          (key == LogicalKeyboardKey.goBack ||
              key == LogicalKeyboardKey.escape ||
              key == LogicalKeyboardKey.browserBack ||
              key == LogicalKeyboardKey.backspace)) {
        _rootFocus.requestFocus();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    if (event is KeyDownEvent &&
        (key == LogicalKeyboardKey.arrowLeft ||
            key == LogicalKeyboardKey.arrowRight)) {
      // Into the bar: favorite, tracks, previous channel.
      _showOverlay();
      _barFocus.requestFocus();
      return KeyEventResult.handled;
    }
    if (_sleepWarning &&
        event is KeyDownEvent &&
        (_ok.contains(key) || key == LogicalKeyboardKey.escape)) {
      _setSleep(null);
      return KeyEventResult.handled;
    }
    final digit = _digitKeys[key];
    if (digit != null && event is KeyDownEvent) {
      _typeDigit(digit);
      return KeyEventResult.handled;
    }
    if (_zapUp.contains(key)) {
      _zap(-1);
    } else if (_zapDown.contains(key)) {
      _zap(1);
    } else if (event is! KeyDownEvent) {
      return KeyEventResult.ignored; // No auto-repeat for the other keys.
    } else if (_ok.contains(key)) {
      _onOk();
    } else if (key == LogicalKeyboardKey.contextMenu ||
        key == LogicalKeyboardKey.keyT) {
      _showTracks();
    } else if (key == LogicalKeyboardKey.keyL ||
        key == LogicalKeyboardKey.guide) {
      _showChannels();
    } else if (key == LogicalKeyboardKey.keyR ||
        key == LogicalKeyboardKey.mediaLast) {
      _back();
    } else if (key == LogicalKeyboardKey.colorF0Red ||
        key == LogicalKeyboardKey.keyS) {
      // Red key (or S): the channel goes to the favorites, or leaves them.
      _toggleFavorite();
    } else if (key == LogicalKeyboardKey.keyF ||
        key == LogicalKeyboardKey.f11) {
      _toggleFullscreen();
    } else if (key == LogicalKeyboardKey.keyC &&
        ref.read(formFactorProvider) == FormFactor.desktop) {
      _screenshot();
    } else if (key == LogicalKeyboardKey.escape && (_fullscreen || _small)) {
      _toggleFullscreen();
    } else if (key == LogicalKeyboardKey.escape ||
        key == LogicalKeyboardKey.backspace ||
        key == LogicalKeyboardKey.browserBack ||
        key == LogicalKeyboardKey.goBack) {
      // Back: Escape on a computer, Back on a remote.
      Navigator.of(context).maybePop();
    } else if (key == LogicalKeyboardKey.mediaPlayPause ||
        key == LogicalKeyboardKey.space) {
      _player.playOrPause();
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  /// The channels in a panel on the right, over the picture: the current
  /// one in sight, OK plays the chosen one.
  Future<void> _showChannels() async {
    _overlayTimer?.cancel();
    final playlist = widget.playlist;
    const extent = 52.0;
    final chosen = await showGeneralDialog<int>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Fermer',
      barrierColor: Colors.black26,
      pageBuilder: (context, _, _) => Align(
        alignment: Alignment.centerRight,
        child: Material(
          color: BtfColors.night.withValues(alpha: 0.94),
          child: SizedBox(
            width: 360,
            height: double.infinity,
            child: ListView.builder(
              controller: ScrollController(
                initialScrollOffset: ((_index - 4) * extent).clamp(
                  0,
                  double.infinity,
                ),
              ),
              itemExtent: extent,
              itemCount: playlist.length,
              itemBuilder: (context, i) {
                final item = playlist[i];
                return FocusTile(
                  autofocus: i == _index,
                  selected: i == _index,
                  onTap: () => Navigator.of(context).pop(i),
                  child: Text(
                    '${i + 1}   ${item?.title ?? ''}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: i == _index ? BtfColors.rose : null,
                      fontWeight: i == _index ? FontWeight.w600 : null,
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
    if (!mounted) return;
    if (chosen != null && chosen != _index) {
      _open(chosen);
    } else {
      _showOverlay();
    }
  }

  Future<void> _screenshot() async {
    final path = await saveScreenshot(_player, _item?.title ?? 'Direct');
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

  Future<void> _showTracks() async {
    _overlayTimer?.cancel();
    await showDialog<void>(
      context: context,
      builder: (_) => TracksDialog(
        player: _player,
        sleepAt: _sleep.at,
        onSleep: _setSleep,
        extra: [
          if (_item != null)
            FavoriteOption(kind: ContentKind.live, item: _item!),
        ],
      ),
    );
    if (mounted) _showOverlay();
  }

  @override
  Widget build(BuildContext context) {
    // Touch and mouse need buttons; the remote has its own keys.
    final mobile = !ref.watch(formFactorProvider).isTv;
    final desktop = ref.watch(formFactorProvider) == FormFactor.desktop;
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
          child: MouseDoubleClick(
            onDoubleClick: desktop ? _toggleFullscreen : null,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _toggleOverlay,
              // A quick slide up or down changes channel; on a phone, only
              // in the middle (PlayerGestures: brightness on the left,
              // volume on the right).
              onVerticalDragEnd: mobile && !desktop
                  ? null
                  : (d) {
                      final v = d.primaryVelocity ?? 0;
                      if (v.abs() > 300) _zap(v < 0 ? 1 : -1);
                    },
              child: _touchGestures(
                touch: mobile && !desktop,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    _player.view(look: ref.watch(subtitleLookProvider)),
                    if (_digits.isNotEmpty)
                      Positioned(
                        top: 32,
                        right: 40,
                        child: Text(
                          _digits,
                          style: const TextStyle(
                            fontSize: 56,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                            shadows: [Shadow(blurRadius: 8)],
                          ),
                        ),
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
                      opacity: _overlay && !_inPip && !_small ? 1 : 0,
                      duration: const Duration(milliseconds: 200),
                      child: IgnorePointer(
                        ignoring: !_overlay || _inPip || _small,
                        // Hidden, its buttons cannot take the focus.
                        child: ExcludeFocus(
                          excluding: !_overlay || _inPip || _small,
                          child: RemoteButtons(
                            child: _InfoOverlay(
                              barFocus: _barFocus,
                              remoteHint: !mobile,
                              item: _item,
                              number: _index + 1,
                              total: widget.playlist.length,
                              showButtons: mobile,
                              onPrevious: () => _zap(-1),
                              onNext: () => _zap(1),
                              onTracks: _showTracks,
                              onChannels: _showChannels,
                              favorite:
                                  _item != null &&
                                  ref
                                      .read(catalogStoreProvider)
                                      .isFavorite(
                                        _item!.sourceId,
                                        ContentKind.live,
                                        _item!.externalId,
                                      ),
                              onFavorite: _toggleFavorite,
                              onBack: _previousIndex == null ? null : _back,
                              onClose: () => Navigator.of(context).maybePop(),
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
                      ),
                    if (_sleepWarning && !_small)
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
          onZap: _zap,
          child: child,
        )
      : child;
}

final _zapUp = {
  LogicalKeyboardKey.arrowUp,
  LogicalKeyboardKey.channelUp,
  LogicalKeyboardKey.pageUp,
  LogicalKeyboardKey.mediaTrackPrevious,
};
final _zapDown = {
  LogicalKeyboardKey.arrowDown,
  LogicalKeyboardKey.channelDown,
  LogicalKeyboardKey.pageDown,
  LogicalKeyboardKey.mediaTrackNext,
};
final _ok = {
  LogicalKeyboardKey.select,
  LogicalKeyboardKey.enter,
  LogicalKeyboardKey.numpadEnter,
  LogicalKeyboardKey.info,
  LogicalKeyboardKey.keyI,
};
final _digitKeys = {
  LogicalKeyboardKey.digit0: 0,
  LogicalKeyboardKey.digit1: 1,
  LogicalKeyboardKey.digit2: 2,
  LogicalKeyboardKey.digit3: 3,
  LogicalKeyboardKey.digit4: 4,
  LogicalKeyboardKey.digit5: 5,
  LogicalKeyboardKey.digit6: 6,
  LogicalKeyboardKey.digit7: 7,
  LogicalKeyboardKey.digit8: 8,
  LogicalKeyboardKey.digit9: 9,
  LogicalKeyboardKey.numpad0: 0,
  LogicalKeyboardKey.numpad1: 1,
  LogicalKeyboardKey.numpad2: 2,
  LogicalKeyboardKey.numpad3: 3,
  LogicalKeyboardKey.numpad4: 4,
  LogicalKeyboardKey.numpad5: 5,
  LogicalKeyboardKey.numpad6: 6,
  LogicalKeyboardKey.numpad7: 7,
  LogicalKeyboardKey.numpad8: 8,
  LogicalKeyboardKey.numpad9: 9,
};

class _InfoOverlay extends StatelessWidget {
  /// The first button of the bar, where Left and Right lead.
  final FocusNode barFocus;

  /// Says how to reach the buttons with a remote.
  final bool remoteHint;

  const _InfoOverlay({
    required this.barFocus,
    this.remoteHint = false,
    required this.item,
    required this.number,
    required this.total,
    required this.showButtons,
    required this.onPrevious,
    required this.onNext,
    required this.onTracks,
    required this.onChannels,
    required this.favorite,
    required this.onFavorite,
    required this.onBack,
    required this.onClose,
    this.fullscreen = false,
    this.onFullscreen,
    this.onSmall,
  });

  final CatalogItem? item;
  final int number;
  final int total;
  final bool showButtons;
  final VoidCallback onPrevious;
  final VoidCallback onNext;
  final VoidCallback onTracks;
  final VoidCallback onChannels;
  final bool favorite;
  final VoidCallback onFavorite;

  /// Back to the previous channel; null before any zap.
  final VoidCallback? onBack;
  final VoidCallback onClose;
  final bool fullscreen;

  /// Null where the window cannot fill the screen (TV, phone).
  final VoidCallback? onFullscreen;

  /// Null where the window cannot shrink (TV, phone).
  final VoidCallback? onSmall;

  @override
  Widget build(BuildContext context) {
    final item = this.item;
    // A phone held upright: the buttons go under the channel.
    final narrow = MediaQuery.sizeOf(context).width < 600;
    final info = <Widget>[
      ChannelLogo(url: item?.logo, size: 64),
      const SizedBox(width: 20),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '$number / $total',
              style: const TextStyle(
                color: BtfColors.rose,
                fontWeight: FontWeight.w600,
              ),
            ),
            Text(
              item?.title ?? '',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            if (item != null) ...[
              const SizedBox(height: 4),
              Wrap(children: [...itemTags(item)]),
              _NowNext(item: item),
            ],
            if (remoteHint)
              const Text(
                '← → : boutons · Retour : quitter les boutons',
                style: TextStyle(color: BtfColors.blush, fontSize: 12),
              ),
          ],
        ),
      ),
    ];
    final buttons = <Widget>[
      if (showButtons) ...[
        IconButton(
          icon: const Icon(Icons.keyboard_arrow_up),
          onPressed: onPrevious,
        ),
        IconButton(
          icon: const Icon(Icons.keyboard_arrow_down),
          onPressed: onNext,
        ),
      ],
      if (onBack != null)
        IconButton(
          tooltip: 'Chaîne précédente (0 ou R)',
          icon: const Icon(Icons.history),
          onPressed: onBack,
        ),
      IconButton(
        focusNode: barFocus,
        tooltip: favorite
            ? 'Retirer des favoris (touche rouge ou S)'
            : 'Ajouter aux favoris (touche rouge ou S)',
        icon: Icon(
          favorite ? Icons.star : Icons.star_border,
          color: favorite ? BtfColors.rose : null,
        ),
        onPressed: onFavorite,
      ),
      IconButton(
        tooltip: 'Pistes audio et sous-titres',
        icon: const Icon(Icons.subtitles_outlined),
        onPressed: onTracks,
      ),
      IconButton(
        tooltip: 'Liste des chaînes (L ou Guide)',
        icon: const Icon(Icons.format_list_numbered),
        onPressed: onChannels,
      ),
      if (onSmall != null)
        IconButton(
          tooltip: "Image dans l'image",
          icon: const Icon(Icons.picture_in_picture_alt),
          onPressed: onSmall,
        ),
      if (onFullscreen != null)
        IconButton(
          tooltip: fullscreen ? 'Quitter le plein écran' : 'Plein écran',
          icon: Icon(fullscreen ? Icons.fullscreen_exit : Icons.fullscreen),
          onPressed: onFullscreen,
        ),
    ];
    return Column(
      children: [
        if (showButtons)
          Align(
            alignment: Alignment.topLeft,
            child: SafeArea(
              child: IconButton(
                icon: const Icon(Icons.arrow_back),
                onPressed: onClose,
              ),
            ),
          ),
        const Spacer(),
        Container(
          width: double.infinity,
          padding: narrow
              ? const EdgeInsets.fromLTRB(16, 32, 16, 16)
              : const EdgeInsets.fromLTRB(32, 48, 32, 28),
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Colors.transparent, Colors.black87],
            ),
          ),
          child: SafeArea(
            top: false,
            child: narrow
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Row(children: info),
                      Row(mainAxisSize: MainAxisSize.min, children: buttons),
                    ],
                  )
                : Row(children: [...info, ...buttons]),
          ),
        ),
      ],
    );
  }
}

/// What is on the channel now (with its progress) and next.
class _NowNext extends ConsumerWidget {
  const _NowNext({required this.item});

  final CatalogItem item;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(guideRevisionProvider);
    final now = ref.watch(clockProvider);
    final (:current, :next) = ref.read(epgServiceProvider).nowNext(item, now);
    if (current == null && next == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (current != null) ...[
            Text(
              '${formatClock(current.start)} – ${formatClock(current.stop)}  '
              '${current.title}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 16),
            ),
            const SizedBox(height: 4),
            SizedBox(
              width: 320,
              child: LinearProgressIndicator(
                value: current.progress(now),
                minHeight: 3,
                backgroundColor: Colors.white24,
              ),
            ),
            if (current.description case final d?) ...[
              const SizedBox(height: 4),
              Text(
                d,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: BtfColors.blush, fontSize: 13),
              ),
            ],
          ],
          if (next != null) ...[
            const SizedBox(height: 6),
            Text(
              'À suivre · ${formatClock(next.start)}  ${next.title}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: BtfColors.blush),
            ),
          ],
        ],
      ),
    );
  }
}
