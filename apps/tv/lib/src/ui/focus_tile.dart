import 'package:btf_ui/btf_ui.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// A clickable row or card that shows clearly when it has the focus
/// (remote control, keyboard): rose border and a light zoom.
///
/// [onLongPress] opens a menu: long press (touch), right click (mouse), or
/// OK held down (remote, keyboard).
class FocusTile extends StatefulWidget {
  const FocusTile({
    super.key,
    required this.child,
    required this.onTap,
    this.onLongPress,
    this.selected = false,
    this.autofocus = false,
    this.focusNode,
    this.onFocused,
    this.padding = const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
  });

  final Widget child;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final bool selected;
  final bool autofocus;
  final FocusNode? focusNode;
  final VoidCallback? onFocused;
  final EdgeInsetsGeometry padding;

  @override
  State<FocusTile> createState() => _FocusTileState();
}

class _FocusTileState extends State<FocusTile> {
  bool _focused = false;

  /// OK is down; whether holding it already opened the menu.
  bool _pressed = false;
  bool _held = false;

  static final _okKeys = {
    LogicalKeyboardKey.select,
    LogicalKeyboardKey.enter,
    LogicalKeyboardKey.numpadEnter,
    LogicalKeyboardKey.gameButtonA,
  };

  /// With a long-press action, OK opens on release, and holding it opens
  /// the menu instead.
  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (widget.onLongPress == null || !_okKeys.contains(event.logicalKey)) {
      return KeyEventResult.ignored;
    }
    switch (event) {
      case KeyDownEvent():
        _pressed = true;
        _held = false;
      case KeyRepeatEvent():
        if (_pressed && !_held) {
          _held = true;
          widget.onLongPress!();
        }
      case KeyUpEvent():
        if (_pressed && !_held) widget.onTap();
        _pressed = false;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(10);
    return AnimatedScale(
      scale: _focused ? 1.02 : 1,
      duration: const Duration(milliseconds: 120),
      child: Material(
        color: widget.selected
            ? BtfColors.violet.withValues(alpha: 0.45)
            : Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(
            color: _focused ? BtfColors.rose : Colors.transparent,
            width: 3,
          ),
        ),
        child: Focus(
          canRequestFocus: false,
          skipTraversal: true,
          onKeyEvent: _onKey,
          child: InkWell(
            borderRadius: radius,
            focusNode: widget.focusNode,
            autofocus: widget.autofocus,
            onTap: widget.onTap,
            onLongPress: widget.onLongPress,
            onSecondaryTap: widget.onLongPress,
            onFocusChange: (f) {
              setState(() => _focused = f);
              if (f) widget.onFocused?.call();
            },
            child: Padding(padding: widget.padding, child: widget.child),
          ),
        ),
      ),
    );
  }
}

/// Small tag for a language or a quality.
class InfoTag extends StatelessWidget {
  const InfoTag(this.label, {super.key, this.strong = false});

  final String label;
  final bool strong;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(right: 4),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color: strong ? BtfColors.violet : Colors.white.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        label,
        style: const TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: Colors.white,
        ),
      ),
    );
  }
}
