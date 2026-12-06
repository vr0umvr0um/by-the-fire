import 'dart:async';

import 'package:btf_ui/btf_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/providers.dart';
import 'focus_tile.dart';

/// Pseudo-categories shown above the provider's.
const favoritesKey = '\u0000favorites';
const allKey = '\u0000all';
const continueKey = '\u0000continue';
const recentKey = '\u0000recent';
const newKey = '\u0000new';

/// Key of a custom group in the category menu.
String groupKey(int id) => '\u0000group:$id';

/// The custom group of a menu key, or null.
int? groupIdOf(String key) => key.startsWith('\u0000group:')
    ? int.tryParse(key.substring('\u0000group:'.length))
    : null;

/// A line of the category menu.
class BrowseCategory {
  const BrowseCategory(this.key, this.name, {this.count, this.icon});

  final String key;
  final String name;
  final int? count;
  final IconData? icon;

  /// The provider category id, or null for a pseudo-category.
  String? get categoryId => key.startsWith('\u0000') ? null : key;
}

/// Category menu and its content: side by side on TV and Windows, one after
/// the other on a phone.
class CategoryBrowser extends ConsumerStatefulWidget {
  const CategoryBrowser({
    super.key,
    required this.categories,
    required this.builder,
    this.initial = allKey,
  });

  final List<BrowseCategory> categories;
  final Widget Function(BuildContext context, BrowseCategory category) builder;
  final String initial;

  @override
  ConsumerState<CategoryBrowser> createState() => _CategoryBrowserState();
}

class _CategoryBrowserState extends ConsumerState<CategoryBrowser> {
  late String _selected = widget.initial;

  /// With the arrows (remote, keyboard), resting on a category opens it:
  /// "Right" then leads to its content, not to the one chosen before.
  Timer? _follow;

  /// One per category tile: the arrows coming back from the content land
  /// on the chosen category, not on the one beside.
  final _nodes = <String, FocusNode>{};
  FocusNode _nodeOf(String key) => _nodes[key] ??= FocusNode();

  @override
  void dispose() {
    _follow?.cancel();
    for (final node in _nodes.values) {
      node.dispose();
    }
    super.dispose();
  }

  void _focused(BrowseCategory c) {
    _follow?.cancel();
    if (c.key == _selected) return;
    _follow = Timer(const Duration(milliseconds: 350), () {
      if (mounted) setState(() => _selected = c.key);
    });
  }

  @override
  Widget build(BuildContext context) {
    final categories = widget.categories;
    final wide =
        !ref.watch(formFactorProvider).isMobile ||
        MediaQuery.sizeOf(context).width >= 720;
    if (!wide) {
      return CategoryList(
        categories: categories,
        selected: null,
        onSelect: (c) => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (context) => Scaffold(
              appBar: AppBar(title: Text(c.name)),
              body: widget.builder(context, c),
            ),
          ),
        ),
      );
    }
    final current = categories.firstWhere(
      (c) => c.key == _selected,
      orElse: () => categories.firstWhere(
        (c) => c.key == allKey,
        orElse: () => categories.first,
      ),
    );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          width: 300,
          child: FocusTraversalGroup(
            child: Focus(
              canRequestFocus: false,
              skipTraversal: true,
              onFocusChange: (entered) {
                final keys =
                    FocusManager.instance.highlightMode ==
                    FocusHighlightMode.traditional;
                final chosen = _nodeOf(current.key);
                if (entered &&
                    keys &&
                    !chosen.hasFocus &&
                    chosen.context != null) {
                  chosen.requestFocus();
                }
              },
              child: CategoryList(
                categories: categories,
                selected: current.key,
                nodeOf: _nodeOf,
                onSelect: (c) {
                  _follow?.cancel();
                  setState(() => _selected = c.key);
                },
                onFocused: _focused,
              ),
            ),
          ),
        ),
        const VerticalDivider(width: 1),
        Expanded(
          child: FocusTraversalGroup(
            child: KeyedSubtree(
              key: ValueKey(current.key),
              child: widget.builder(context, current),
            ),
          ),
        ),
      ],
    );
  }
}

class CategoryList extends StatelessWidget {
  const CategoryList({
    super.key,
    required this.categories,
    required this.selected,
    required this.onSelect,
    this.onFocused,
    this.nodeOf,
  });

  final List<BrowseCategory> categories;
  final String? selected;
  final ValueChanged<BrowseCategory> onSelect;
  final ValueChanged<BrowseCategory>? onFocused;
  final FocusNode Function(String key)? nodeOf;

  @override
  Widget build(BuildContext context) {
    return ListView.builder(
      padding: const EdgeInsets.all(8),
      itemCount: categories.length,
      itemBuilder: (context, i) {
        final c = categories[i];
        return FocusTile(
          autofocus: c.key == selected || (selected == null && i == 0),
          selected: c.key == selected,
          focusNode: nodeOf?.call(c.key),
          onTap: () => onSelect(c),
          onFocused: onFocused == null ? null : () => onFocused!(c),
          child: Row(
            children: [
              if (c.icon != null) ...[
                Icon(c.icon, size: 18, color: BtfColors.rose),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: Text(
                  c.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (c.count != null)
                Text(
                  '${c.count}',
                  style: const TextStyle(color: BtfColors.blush, fontSize: 12),
                ),
            ],
          ),
        );
      },
    );
  }
}
