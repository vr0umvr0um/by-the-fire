import 'dart:async';
import 'dart:math';

import 'package:btf_ui/btf_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/providers.dart';
import 'remote_focus.dart';

/// OK on a remote, a keyboard or a gamepad.
final okKeys = {
  LogicalKeyboardKey.select,
  LogicalKeyboardKey.enter,
  LogicalKeyboardKey.numpadEnter,
  LogicalKeyboardKey.gameButtonA,
};

/// The border of what the remote is on.
const focusSide = BorderSide(color: BtfColors.rose, width: 4);

/// A button with that border when the remote is on it.
final focusRing = ButtonStyle(
  side: WidgetStateProperty.resolveWith(
    (states) => states.contains(WidgetState.focused) ? focusSide : null,
  ),
);

/// A clickable row or card that shows clearly when it has the focus
/// (remote control, keyboard): rose border, rose tint and a light zoom.
///
/// [onLongPress] opens a menu: long press (touch), right click (mouse), or
/// OK held down (remote, keyboard).
class FocusTile extends ConsumerStatefulWidget {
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
  ConsumerState<FocusTile> createState() => _FocusTileState();
}

class _FocusTileState extends ConsumerState<FocusTile> {
  bool _focused = false;

  /// A click or a touch brings the focus along: the rose border never stays
  /// on another tile than the one just chosen.
  FocusNode? _ownNode;
  FocusNode get _node => widget.focusNode ?? (_ownNode ??= FocusNode());

  void _take(VoidCallback? action) {
    if (action == null) return;
    if (!_node.hasFocus) _node.requestFocus();
    action();
  }

  @override
  void dispose() {
    _ownNode?.dispose();
    super.dispose();
  }

  /// 4 % on a card, at most 8 px more on a row as wide as the screen (it
  /// would look shifted). Measured when the focus comes: laid out by then.
  double _zoom = 0.04;

  /// OK is down; whether holding it already opened the menu.
  bool _pressed = false;
  bool _held = false;

  /// With a long-press action, OK opens on release, and holding it opens
  /// the menu instead.
  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (widget.onLongPress == null || !okKeys.contains(event.logicalKey)) {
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
      scale: _focused ? 1 + _zoom : 1,
      duration: const Duration(milliseconds: 120),
      child: _tile(radius),
    );
  }

  Widget _tile(BorderRadius radius) {
    final touch = ref.watch(formFactorProvider).isMobile;
    final child = widget.child;
    return Material(
      color: Color.alphaBlend(
        _focused ? BtfColors.rose.withValues(alpha: 0.18) : Colors.transparent,
        widget.selected
            ? BtfColors.violet.withValues(alpha: 0.45)
            : Colors.transparent,
      ),
      shape: RoundedRectangleBorder(
        borderRadius: radius,
        side: _focused ? focusSide : BorderSide.none,
      ),
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onKeyEvent: _onKey,
        child: Semantics(
          button: true,
          selected: widget.selected,
          child: InkWell(
            borderRadius: radius,
            focusNode: _node,
            autofocus: widget.autofocus,
            onTap: () => _take(widget.onTap),
            onLongPress: widget.onLongPress == null
                ? null
                : () => _take(widget.onLongPress),
            onSecondaryTap: widget.onLongPress == null
                ? null
                : () => _take(widget.onLongPress),
            onFocusChange: (f) {
              final box = context.findRenderObject() as RenderBox?;
              if (box != null && box.hasSize && box.size.width > 0) {
                _zoom = min(0.04, 8 / box.size.width);
              }
              setState(() => _focused = f);
              if (f) widget.onFocused?.call();
            },
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: touch ? kMinInteractiveDimension : 0,
              ),
              child: Padding(
                padding: widget.padding,
                // A bare text would stay at the top of the taller tile.
                child: touch && child is Text
                    ? Align(
                        alignment: AlignmentDirectional.centerStart,
                        widthFactor: 1,
                        heightFactor: 1,
                        child: child,
                      )
                    : child,
              ),
            ),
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

/// A [header] above a [body] (a toggle, day arrows): the arrows reach it
/// with « Up » from the body, but the focus coming from beside (« Right »
/// from the categories, at the height of the header) goes on down into
/// the body. Without it, the first category would always lead to the
/// header instead of the content.
class HeaderAbove extends StatefulWidget {
  const HeaderAbove({super.key, required this.header, required this.body});

  final Widget header;
  final Widget body;

  @override
  State<HeaderAbove> createState() => _HeaderAboveState();
}

class _HeaderAboveState extends State<HeaderAbove> {
  /// Whether the focus was already here before it reached the header.
  bool _inside = false;

  void _headerFocused(bool entered) {
    final keys =
        FocusManager.instance.highlightMode == FocusHighlightMode.traditional;
    if (!entered || _inside || !keys) return;
    scheduleMicrotask(() {
      if (mounted) firstShown(_body)?.requestFocus();
    });
  }

  final _body = FocusNode(canRequestFocus: false, skipTraversal: true);

  @override
  void dispose() {
    _body.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      // Known only after the header heard of it (see _headerFocused).
      onFocusChange: (inside) => scheduleMicrotask(() => _inside = inside),
      child: Column(
        children: [
          Focus(
            canRequestFocus: false,
            skipTraversal: true,
            onFocusChange: _headerFocused,
            child: PaneHeader(child: widget.header),
          ),
          Expanded(
            child: Focus.withExternalFocusNode(
              focusNode: _body,
              child: widget.body,
            ),
          ),
        ],
      ),
    );
  }
}

/// The [height] of a list row, more when the system enlarges the text.
double rowExtent(BuildContext context, double height) =>
    height * max(1, MediaQuery.textScalerOf(context).scale(1));
