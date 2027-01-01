import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

/// A part of the screen the arrows of the remote move in: the menu, the
/// categories, a list, a row of cards.
///
/// Up and Down never leave it for the part beside, only for another [row] or
/// for what is around it. Left and Right go to the part beside, on its
/// [entry], else where the focus was there, else on the first element in
/// sight.
class Pane extends StatefulWidget {
  const Pane({super.key, required this.child, this.entry, this.row = false});

  final FocusNode? Function()? entry;

  /// One of several rows, one above the other.
  final bool row;
  final Widget child;

  @override
  State<Pane> createState() => _PaneState();
}

class _PaneState extends State<Pane> {
  late final _policy = _PanePolicy();
  final _node = FocusNode(canRequestFocus: false, skipTraversal: true);
  FocusNode? _last;

  static _PaneState? of(FocusNode node) =>
      node.context?.findAncestorStateOfType<_PaneState>();

  _PaneState? get _parent => context.findAncestorStateOfType<_PaneState>();

  bool holds(FocusNode node) => node.ancestors.contains(_node);

  Rect get rect => _node.rect;

  FocusNode entryFor(FocusNode target) {
    for (final node in [widget.entry?.call(), _last]) {
      if (node != null && (node.context?.mounted ?? false) && holds(node)) {
        return node;
      }
    }
    return firstShown(_node) ?? target;
  }

  @override
  void dispose() {
    _node.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FocusTraversalGroup(
    policy: _policy,
    child: Focus.withExternalFocusNode(focusNode: _node, child: widget.child),
  );
}

/// What sits above a list (filters, a search field): never where the focus
/// arrives from beside.
class PaneHeader extends StatelessWidget {
  const PaneHeader({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => child;
}

/// The first element under [parent] wholly in sight, from the top then from
/// the left, those of a [PaneHeader] aside.
FocusNode? firstShown(FocusNode parent) {
  final area = parent.rect.inflate(1);
  FocusNode? first;
  for (final node in parent.traversalDescendants) {
    final rect = node.rect;
    if (node is FocusScopeNode ||
        !area.contains(rect.topLeft) ||
        node.context?.findAncestorWidgetOfExactType<PaneHeader>() != null) {
      continue;
    }
    final best = first?.rect;
    if (best == null ||
        rect.top < best.top - 1 ||
        (rect.top < best.top + 1 && rect.left < best.left)) {
      first = node;
    }
  }
  return first;
}

/// What the arrow pressed last did.
class _Move {
  FocusNode? from;
  TraversalDirection? direction;
  bool crossed = false;
  bool refused = false;
}

class _PanePolicy extends ReadingOrderTraversalPolicy {
  final _move = _Move();

  static bool _sideways(TraversalDirection d) =>
      d == TraversalDirection.left || d == TraversalDirection.right;

  /// The largest part [to] is in without [from]; null in the same one.
  static _PaneState? _entered(FocusNode from, FocusNode to) {
    _PaneState? entered;
    for (
      var pane = _PaneState.of(to);
      pane != null && !pane.holds(from);
      pane = pane._parent
    ) {
      entered = pane;
    }
    return entered;
  }

  static bool _allowed(
    FocusNode from,
    _PaneState pane,
    TraversalDirection direction,
  ) {
    if (!_sideways(direction)) {
      return pane.widget.row || _PaneState.of(from) == pane._parent;
    }
    if (pane.widget.row) return false;
    final here = from.rect;
    return direction == TraversalDirection.left
        ? pane.rect.left < here.left
        : pane.rect.right > here.right;
  }

  /// [from] is where the focus comes back to in every part it leaves.
  static void _enter(FocusNode from, FocusNode to, _PaneState pane) {
    for (
      var left = _PaneState.of(from);
      left != null && !left.holds(to);
      left = left._parent
    ) {
      left._last = from;
    }
    pane.entryFor(to).requestFocus();
  }

  @override
  TraversalRequestFocusCallback get requestFocusCallback => _request;

  void _request(
    FocusNode node, {
    ScrollPositionAlignmentPolicy? alignmentPolicy,
    double? alignment,
    Duration? duration,
    Curve? curve,
  }) {
    final _Move(:from, :direction) = _move;
    if (from != null && direction != null) {
      final pane = _entered(from, node);
      if (pane != null) {
        if (_allowed(from, pane, direction)) {
          _move.crossed = true;
          _enter(from, node, pane);
        } else {
          _move.refused = true;
        }
        return;
      }
      // Nothing beside at this height: not an element above or below.
      if (_sideways(direction) &&
          (node.rect.bottom <= from.rect.top ||
              node.rect.top >= from.rect.bottom)) {
        _move.refused = true;
        return;
      }
    }
    FocusTraversalPolicy.defaultTraversalRequestFocusCallback(
      node,
      alignmentPolicy: alignmentPolicy,
      alignment: alignment,
      duration: duration,
      curve: curve,
    );
  }

  @override
  bool inDirection(FocusNode currentNode, TraversalDirection direction) {
    _move
      ..from = currentNode
      ..direction = direction
      ..crossed = false
      ..refused = false;
    final scope = currentNode.nearestScope!;
    var moved = super.inDirection(currentNode, direction);
    _move.from = null;
    if (_move.crossed || _move.refused) invalidateScopeData(scope);
    if (_move.refused) moved = false;
    if (moved || !_sideways(direction)) return moved;
    // Nothing at this height: the part beside all the same.
    for (final node in scope.traversalDescendants) {
      final pane = _entered(currentNode, node);
      if (pane != null && _allowed(currentNode, pane, direction)) {
        _enter(currentNode, node, pane);
        return true;
      }
    }
    return false;
  }
}

/// On a TV, what has the focus is always wholly in sight, with room for its
/// border; the title of its row too, and the top of the page when it fits.
class RevealFocus extends StatefulWidget {
  const RevealFocus({super.key, required this.child});

  final Widget child;

  @override
  State<RevealFocus> createState() => _RevealFocusState();
}

class _RevealFocusState extends State<RevealFocus> {
  FocusNode? _shown;

  /// Where the focus was, for when its element goes away.
  Rect? _place;
  FocusScopeNode? _page;

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addListener(_changed);
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    final node = FocusManager.instance.primaryFocus;
    if (node == _shown) return;
    _shown = node;
    // Once the screen has made room for what the focus changed.
    SchedulerBinding.instance
      ..addPostFrameCallback((_) => _reveal(node))
      ..ensureVisualUpdate();
  }

  /// The element removed had the focus: the nearest one takes it.
  void _recover(FocusScopeNode page, Rect place) {
    FocusNode? nearest;
    var best = double.infinity;
    for (final node in page.traversalDescendants) {
      if (node is FocusScopeNode) continue;
      final distance = (node.rect.center - place.center).distanceSquared;
      if (distance < best) (nearest, best) = (node, distance);
    }
    nearest?.requestFocus();
  }

  void _reveal(FocusNode? node) {
    final place = _place;
    if (mounted &&
        node is FocusScopeNode &&
        node == _page &&
        place != null &&
        node == FocusManager.instance.primaryFocus) {
      return _recover(node, place);
    }
    final context = node?.context;
    if (!mounted ||
        node is FocusScopeNode ||
        context == null ||
        !context.mounted ||
        node != FocusManager.instance.primaryFocus) {
      return;
    }
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return;
    _place = node!.rect;
    _page = node.nearestScope;
    if (Scrollable.maybeOf(context) == null) return;
    final duration = MediaQuery.disableAnimationsOf(this.context)
        ? Duration.zero
        : const Duration(milliseconds: 120);
    final row = _PaneState.of(node);
    if (row != null && row.widget.row) {
      row.context.findRenderObject()?.showOnScreen(duration: duration);
    }
    box.showOnScreen(
      rect: (Offset.zero & box.size).inflate(12),
      duration: duration,
    );
    final page = Scrollable.maybeOf(context, axis: Axis.vertical);
    final view = page?.context.findRenderObject();
    if (page == null || view is! RenderBox) return;
    final position = page.position;
    final bottom =
        box.localToGlobal(Offset(0, box.size.height), ancestor: view).dy +
        position.pixels;
    if (position.pixels > 0 && bottom + 12 <= position.viewportDimension) {
      duration == Duration.zero
          ? position.jumpTo(0)
          : position.animateTo(0, duration: duration, curve: Curves.ease);
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
