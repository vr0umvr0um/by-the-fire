import 'dart:async';

import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_ui/btf_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../data/providers.dart';
import '../platform/form_factor.dart';
import 'focus_tile.dart';
import 'live_screen.dart';

/// The channels the player zaps through: one category (or all channels),
/// read from the catalog page by page.
class LivePlaylist {
  LivePlaylist(this._store, this.sourceId, this.categoryId);

  final CatalogStore _store;
  final int sourceId;
  final String? categoryId;

  static const _pageSize = 100;
  final _pages = <int, List<CatalogItem>>{};

  late final int length = _store.itemCount(
    sourceId,
    ContentKind.live,
    categoryId: categoryId,
  );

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
/// subtitle tracks, R goes back to the previous channel, F toggles full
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

  final _player = Player(
    configuration: const PlayerConfiguration(bufferSize: 32 * 1024 * 1024),
  );
  late final _video = VideoController(_player);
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

  String _digits = '';
  Timer? _digitsTimer;

  @override
  void initState() {
    super.initState();
    _subscriptions
      ..add(_player.stream.error.listen((_) => _onFailure()))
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
    _open(_index);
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
    if (_fullscreen) defaultExitNativeFullscreen();
    _player.dispose();
    super.dispose();
  }

  Future<void> _open(int index, {bool retry = false}) async {
    final item = widget.playlist[index];
    if (item == null) return;
    if (!retry) {
      if (index != _index) _previousIndex = _index;
      _retries = 0;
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
    await _player.open(Media(url.toString()));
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
      setState(() => _status = 'Flux indisponible. OK pour réessayer.');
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
        if (mounted) setState(() => _overlay = false);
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
    setState(() => _digits = '$_digits$digit'.replaceFirst(RegExp('^0+'), ''));
    _digitsTimer = Timer(const Duration(milliseconds: 1500), () {
      final number = int.tryParse(_digits);
      setState(() => _digits = '');
      if (number != null && number >= 1 && number <= widget.playlist.length) {
        _open(number - 1);
      }
    });
  }

  Future<void> _toggleFullscreen() async {
    if (ref.read(formFactorProvider) != FormFactor.desktop) return;
    _fullscreen = !_fullscreen;
    await (_fullscreen
        ? defaultEnterNativeFullscreen()
        : defaultExitNativeFullscreen());
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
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
    } else if (key == LogicalKeyboardKey.keyR ||
        key == LogicalKeyboardKey.mediaLast) {
      if (_previousIndex != null) _open(_previousIndex!);
    } else if (key == LogicalKeyboardKey.keyF ||
        key == LogicalKeyboardKey.f11) {
      _toggleFullscreen();
    } else if (key == LogicalKeyboardKey.escape && _fullscreen) {
      _toggleFullscreen();
    } else if (key == LogicalKeyboardKey.mediaPlayPause ||
        key == LogicalKeyboardKey.space) {
      _player.playOrPause();
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  Future<void> _showTracks() async {
    _overlayTimer?.cancel();
    await showDialog<void>(
      context: context,
      builder: (_) => _TracksDialog(player: _player),
    );
    if (mounted) _showOverlay();
  }

  @override
  Widget build(BuildContext context) {
    final mobile = ref.watch(formFactorProvider).isMobile;
    return Scaffold(
      backgroundColor: Colors.black,
      body: Focus(
        autofocus: true,
        onKeyEvent: _onKey,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _toggleOverlay,
          onDoubleTap: _toggleFullscreen,
          onVerticalDragEnd: (d) {
            final v = d.primaryVelocity ?? 0;
            if (v.abs() > 300) _zap(v < 0 ? 1 : -1);
          },
          child: Stack(
            fit: StackFit.expand,
            children: [
              Video(
                controller: _video,
                controls: NoVideoControls,
                fill: Colors.black,
              ),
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
                opacity: _overlay ? 1 : 0,
                duration: const Duration(milliseconds: 200),
                child: IgnorePointer(
                  ignoring: !_overlay,
                  child: _InfoOverlay(
                    item: _item,
                    number: _index + 1,
                    total: widget.playlist.length,
                    showButtons: mobile,
                    onPrevious: () => _zap(-1),
                    onNext: () => _zap(1),
                    onTracks: _showTracks,
                    onClose: () => Navigator.of(context).maybePop(),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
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
  const _InfoOverlay({
    required this.item,
    required this.number,
    required this.total,
    required this.showButtons,
    required this.onPrevious,
    required this.onNext,
    required this.onTracks,
    required this.onClose,
  });

  final CatalogItem? item;
  final int number;
  final int total;
  final bool showButtons;
  final VoidCallback onPrevious;
  final VoidCallback onNext;
  final VoidCallback onTracks;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final item = this.item;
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
          padding: const EdgeInsets.fromLTRB(32, 48, 32, 28),
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Colors.transparent, Colors.black87],
            ),
          ),
          child: SafeArea(
            top: false,
            child: Row(
              children: [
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
                          color: BtfColors.ember,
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
                        Row(children: [...itemTags(item)]),
                      ],
                    ],
                  ),
                ),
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
                IconButton(
                  tooltip: 'Pistes audio et sous-titres',
                  icon: const Icon(Icons.subtitles_outlined),
                  onPressed: onTracks,
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// Audio and subtitle track choice, usable with the remote.
class _TracksDialog extends StatelessWidget {
  const _TracksDialog({required this.player});

  final Player player;

  static String _label(String? title, String? language, String id) {
    final parts = [?language?.toUpperCase(), ?title];
    return parts.isEmpty ? 'Piste $id' : parts.join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<Track>(
      stream: player.stream.track,
      initialData: player.state.track,
      builder: (context, _) {
        final tracks = player.state.tracks;
        final current = player.state.track;
        final audio = tracks.audio.where((t) => t.id != 'auto' && t.id != 'no');
        final subs = tracks.subtitle.where(
          (t) => t.id != 'auto' && t.id != 'no',
        );
        Widget tile(
          String label,
          bool selected,
          VoidCallback onTap, {
          bool autofocus = false,
        }) => FocusTile(
          autofocus: autofocus,
          selected: selected,
          onTap: onTap,
          child: Row(
            children: [
              Icon(
                selected ? Icons.radio_button_checked : Icons.radio_button_off,
                size: 18,
                color: selected ? BtfColors.ember : BtfColors.smoke,
              ),
              const SizedBox(width: 12),
              Expanded(child: Text(label)),
            ],
          ),
        );
        return AlertDialog(
          title: const Text('Pistes'),
          content: SizedBox(
            width: 420,
            child: ListView(
              shrinkWrap: true,
              children: [
                const _Header('Audio'),
                if (audio.isEmpty) const Text('Une seule piste audio.'),
                for (final (i, t) in audio.indexed)
                  tile(
                    _label(t.title, t.language, t.id),
                    t.id == current.audio.id,
                    () => player.setAudioTrack(t),
                    autofocus: i == 0,
                  ),
                const _Header('Sous-titres'),
                tile(
                  'Aucun',
                  current.subtitle.id == 'no',
                  () => player.setSubtitleTrack(SubtitleTrack.no()),
                  autofocus: audio.isEmpty,
                ),
                for (final t in subs)
                  tile(
                    _label(t.title, t.language, t.id),
                    t.id == current.subtitle.id,
                    () => player.setSubtitleTrack(t),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _Header extends StatelessWidget {
  const _Header(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 12, 4, 6),
    child: Text(
      text,
      style: const TextStyle(
        color: BtfColors.ember,
        fontWeight: FontWeight.w600,
      ),
    ),
  );
}
