import 'dart:async';

import 'package:btf_ui/btf_ui.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'player_extras.dart';

/// Brightness of this window (Android), 0 to 1; null elsewhere or unknown.
/// Set back to the system's when the player closes.
class ScreenBrightness {
  static const _channel = MethodChannel('app.bythefire.tv/device');

  static Future<double?> get() async {
    try {
      return await _channel.invokeMethod<double>('getBrightness');
    } on Object {
      return null; // Not Android, or an older build of the activity.
    }
  }

  /// [value] 0 to 1; null gives the screen back to the system setting.
  static Future<void> set(double? value) async {
    try {
      await _channel.invokeMethod<void>('setBrightness', {'value': value});
    } on Object {
      // Not Android: nothing to do.
    }
  }
}

/// A phone's player: turns the screen upright or sideways however the phone
/// is held, or keeps it as it is now (lying in bed), until let go or the
/// player closes.
class OrientationLock extends StatefulWidget {
  const OrientationLock({super.key});

  @override
  State<OrientationLock> createState() => _OrientationLockState();
}

class _OrientationLockState extends State<OrientationLock> {
  bool _locked = false;

  @override
  void dispose() {
    if (_locked) SystemChrome.setPreferredOrientations(const []);
    super.dispose();
  }

  void _hold({required bool landscape}) {
    SystemChrome.setPreferredOrientations(
      landscape
          ? const [
              DeviceOrientation.landscapeLeft,
              DeviceOrientation.landscapeRight,
            ]
          : const [DeviceOrientation.portraitUp],
    );
    setState(() => _locked = true);
  }

  void _release() {
    SystemChrome.setPreferredOrientations(const []);
    setState(() => _locked = false);
  }

  @override
  Widget build(BuildContext context) {
    final landscape =
        MediaQuery.orientationOf(context) == Orientation.landscape;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          tooltip: landscape
              ? 'Passer à la verticale'
              : 'Passer à l’horizontale',
          icon: Icon(
            landscape
                ? Icons.stay_current_portrait
                : Icons.stay_current_landscape,
          ),
          onPressed: () => _hold(landscape: !landscape),
        ),
        IconButton(
          tooltip: _locked
              ? 'Libérer l’orientation'
              : 'Verrouiller l’orientation',
          icon: Icon(
            _locked ? Icons.screen_lock_rotation : Icons.screen_rotation,
          ),
          onPressed: _locked ? _release : () => _hold(landscape: landscape),
        ),
      ],
    );
  }
}

/// A phone's player in a pocket or a child's hands: once locked by a
/// [TouchLockButton] below, touches do nothing but show « Déverrouiller »
/// for a moment. Keys and the remote are not locked.
class TouchLock extends StatefulWidget {
  const TouchLock({super.key, required this.child});

  final Widget child;

  @override
  State<TouchLock> createState() => _TouchLockState();
}

class _TouchLockState extends State<TouchLock> {
  bool _locked = false;
  bool _keyShown = false;
  Timer? _hideKey;

  @override
  void dispose() {
    _hideKey?.cancel();
    super.dispose();
  }

  void _lock() => setState(() => _locked = true);

  void _showKey() {
    _hideKey?.cancel();
    setState(() => _keyShown = true);
    _hideKey = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _keyShown = false);
    });
  }

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      widget.child,
      if (_locked)
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _showKey,
          child: _keyShown
              ? Center(
                  child: IconButton.filled(
                    iconSize: 32,
                    tooltip: 'Déverrouiller',
                    icon: const Icon(Icons.lock_open),
                    onPressed: () {
                      _hideKey?.cancel();
                      setState(() => _locked = _keyShown = false);
                    },
                  ),
                )
              : null,
        ),
    ],
  );
}

/// Locks the [TouchLock] around it.
class TouchLockButton extends StatelessWidget {
  const TouchLockButton({super.key});

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: 'Verrouiller l’écran tactile',
    icon: const Icon(Icons.lock_outline),
    onPressed: () =>
        context.findAncestorStateOfType<_TouchLockState>()?._lock(),
  );
}

/// The volume, 0 to 100, as a vertical bar on the right of the player.
class VolumeBar extends StatelessWidget {
  const VolumeBar({super.key, required this.volume});

  final double volume;

  @override
  Widget build(BuildContext context) {
    final level = (volume / 100).clamp(0.0, 1.0);
    return Align(
      alignment: const Alignment(0.92, 0),
      child: IgnorePointer(
        child: Container(
          width: 52,
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(
            color: BtfColors.night.withValues(alpha: 0.85),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                level == 0 ? Icons.volume_off : Icons.volume_up,
                color: BtfColors.rose,
                size: 20,
              ),
              const SizedBox(height: 8),
              Container(
                width: 6,
                height: 140,
                alignment: Alignment.bottomCenter,
                decoration: BoxDecoration(
                  color: BtfColors.dusk,
                  borderRadius: BorderRadius.circular(4),
                ),
                child: FractionallySizedBox(
                  heightFactor: level,
                  child: Container(
                    decoration: BoxDecoration(
                      color: BtfColors.rose,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Text('${volume.round()} %', style: const TextStyle(fontSize: 12)),
            ],
          ),
        ),
      ),
    );
  }
}

/// The mouse wheel over a player (Windows): 5 % of volume a notch, shown
/// on a [VolumeBar] for a moment.
class WheelVolume extends StatefulWidget {
  const WheelVolume({
    super.key,
    required this.volume,
    required this.setVolume,
    required this.child,
  });

  /// Volume of the player, 0 to 100.
  final double Function() volume;
  final void Function(double volume) setVolume;
  final Widget child;

  @override
  State<WheelVolume> createState() => _WheelVolumeState();
}

class _WheelVolumeState extends State<WheelVolume> {
  double? _shown;
  Timer? _hide;

  @override
  void dispose() {
    _hide?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerSignal: (event) {
      if (event is! PointerScrollEvent || event.scrollDelta.dy == 0) return;
      final step = event.scrollDelta.dy < 0 ? 5 : -5;
      final volume = (widget.volume() + step).clamp(0, 100).toDouble();
      widget.setVolume(volume);
      _hide?.cancel();
      _hide = Timer(const Duration(milliseconds: 900), () {
        if (mounted) setState(() => _shown = null);
      });
      setState(() => _shown = volume);
    },
    child: Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        if (_shown case final volume?) VolumeBar(volume: volume),
      ],
    ),
  );
}

/// Touch gestures of a player on a phone or a tablet:
/// - slide up or down on the left: brightness; on the right: volume;
/// - with [onZap] (live TV), a quick slide in the middle changes channel;
/// - with [onSeekBy] (movies, series), slide sideways to move in time, and
///   double tap on the left or the right: [seekStep] back or forward;
/// - double tap in the middle: [onDoubleTap] (pause).
/// A small pill shows what changes.
class PlayerGestures extends StatefulWidget {
  const PlayerGestures({
    super.key,
    required this.volume,
    required this.setVolume,
    required this.child,
    this.onSeekBy,
    this.seekStep = const Duration(seconds: 10),
    this.position,
    this.duration,
    this.onZap,
    this.onDoubleTap,
  });

  /// Volume of the player, 0 to 100.
  final double Function() volume;
  final void Function(double volume) setVolume;
  final Widget child;
  final void Function(Duration delta)? onSeekBy;
  final Duration seekStep;

  /// For the pill while sliding sideways: where the slide would land.
  final Duration Function()? position;
  final Duration Function()? duration;

  /// +1: next channel, -1: previous one.
  final void Function(int step)? onZap;
  final VoidCallback? onDoubleTap;

  @override
  State<PlayerGestures> createState() => _PlayerGesturesState();
}

enum _Drag { brightness, volume, zap, seek }

class _PlayerGesturesState extends State<PlayerGestures> {
  _Drag? _drag;
  double _value = 0;
  Duration _seek = Duration.zero;
  bool _brightnessChanged = false;
  Offset? _doubleTapAt;

  ({IconData icon, String text})? _pill;
  Timer? _pillTimer;

  /// The volume shown on a [VolumeBar] beside the pill, while it changes.
  double? _barVolume;

  @override
  void dispose() {
    _pillTimer?.cancel();
    // The screen gets its own brightness back.
    if (_brightnessChanged) unawaited(ScreenBrightness.set(null));
    super.dispose();
  }

  void _show(IconData icon, String text, {bool stay = false, double? volume}) {
    _pillTimer?.cancel();
    setState(() {
      _pill = (icon: icon, text: text);
      _barVolume = volume;
    });
    if (!stay) {
      _pillTimer = Timer(const Duration(milliseconds: 900), () {
        if (mounted) {
          setState(() {
            _pill = null;
            _barVolume = null;
          });
        }
      });
    }
  }

  /// Left third, middle, right third (left and right halves without zap).
  _Drag _zone(double x, double width) {
    if (widget.onZap == null) {
      return x < width / 2 ? _Drag.brightness : _Drag.volume;
    }
    if (x < width / 3) return _Drag.brightness;
    if (x > width * 2 / 3) return _Drag.volume;
    return _Drag.zap;
  }

  Future<void> _verticalStart(DragStartDetails d, double width) async {
    final drag = _zone(d.localPosition.dx, width);
    _drag = drag;
    if (drag == _Drag.volume) {
      _value = widget.volume() / 100;
    } else if (drag == _Drag.brightness) {
      _value = 0.5;
      final now = await ScreenBrightness.get();
      if (now != null && _drag == _Drag.brightness) _value = now;
    }
  }

  void _verticalUpdate(DragUpdateDetails d, double height) {
    final drag = _drag;
    if (drag == null || drag == _Drag.zap || drag == _Drag.seek) return;
    // The whole height of the screen goes from 0 to 100 %.
    _value = (_value - d.delta.dy / (height * 0.8)).clamp(0.0, 1.0);
    final percent = (_value * 100).round();
    if (drag == _Drag.volume) {
      widget.setVolume(_value * 100);
      _show(
        _value == 0 ? Icons.volume_off : Icons.volume_up,
        'Volume $percent %',
        stay: true,
        volume: _value * 100,
      );
    } else {
      _brightnessChanged = true;
      ScreenBrightness.set(_value.clamp(0.01, 1.0));
      _show(Icons.brightness_6, 'Luminosité $percent %', stay: true);
    }
  }

  void _verticalEnd(DragEndDetails d) {
    final drag = _drag;
    _drag = null;
    if (drag == _Drag.zap) {
      final v = d.primaryVelocity ?? 0;
      if (v.abs() > 300) widget.onZap?.call(v < 0 ? 1 : -1);
      return;
    }
    if (_pill != null) _show(_pill!.icon, _pill!.text, volume: _barVolume);
  }

  void _horizontalUpdate(DragUpdateDetails d, double width) {
    _drag = _Drag.seek;
    // The whole width of the screen: a minute and a half.
    _seek += Duration(milliseconds: (d.delta.dx / width * 90000).round());
    final seconds = _seek.inSeconds;
    final target = _target();
    _show(
      seconds < 0 ? Icons.fast_rewind : Icons.fast_forward,
      '${seconds < 0 ? '−' : '+'}${formatPlayTime(_seek.abs())}'
      '${target == null ? '' : '  ·  ${formatPlayTime(target)}'}',
      stay: true,
    );
  }

  Duration? _target() {
    final position = widget.position?.call();
    final duration = widget.duration?.call();
    if (position == null || duration == null || duration == Duration.zero) {
      return null;
    }
    final t = position + _seek;
    if (t < Duration.zero) return Duration.zero;
    return t > duration ? duration : t;
  }

  void _horizontalEnd(DragEndDetails _) {
    if (_seek.inSeconds != 0) widget.onSeekBy?.call(_seek);
    _seek = Duration.zero;
    _drag = null;
    if (_pill != null) _show(_pill!.icon, _pill!.text);
  }

  void _doubleTap(double width) {
    final x = _doubleTapAt?.dx;
    final seek = widget.onSeekBy;
    if (seek != null && x != null && x < width / 3) {
      seek(-widget.seekStep);
      _show(
        seekIcon(widget.seekStep, forward: false),
        '−${widget.seekStep.inSeconds} s',
      );
    } else if (seek != null && x != null && x > width * 2 / 3) {
      seek(widget.seekStep);
      _show(
        seekIcon(widget.seekStep, forward: true),
        '+${widget.seekStep.inSeconds} s',
      );
    } else {
      widget.onDoubleTap?.call();
    }
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final pill = _pill;
        return GestureDetector(
          behavior: HitTestBehavior.translucent,
          onVerticalDragStart: (d) => _verticalStart(d, box.maxWidth),
          onVerticalDragUpdate: (d) => _verticalUpdate(d, box.maxHeight),
          onVerticalDragEnd: _verticalEnd,
          onHorizontalDragUpdate: widget.onSeekBy == null
              ? null
              : (d) => _horizontalUpdate(d, box.maxWidth),
          onHorizontalDragEnd: widget.onSeekBy == null ? null : _horizontalEnd,
          onDoubleTapDown: (d) => _doubleTapAt = d.localPosition,
          onDoubleTap: widget.onSeekBy == null && widget.onDoubleTap == null
              ? null
              : () => _doubleTap(box.maxWidth),
          child: Stack(
            fit: StackFit.expand,
            children: [
              widget.child,
              if (_barVolume case final volume?) VolumeBar(volume: volume),
              if (pill != null)
                Align(
                  alignment: const Alignment(0, -0.6),
                  child: IgnorePointer(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: BtfColors.night.withValues(alpha: 0.85),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(pill.icon, color: BtfColors.rose),
                          const SizedBox(width: 8),
                          Text(
                            pill.text,
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}
