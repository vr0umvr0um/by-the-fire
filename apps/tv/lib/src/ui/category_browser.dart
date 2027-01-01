import 'dart:async';

import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_ui/btf_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/providers.dart';
import 'focus_tile.dart';
import 'remote_focus.dart';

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
  const BrowseCategory(this.key, this.name, {this.count, this.icon, this.tag});

  final String key;
  final String name;
  final int? count;
  final IconData? icon;

  /// The language the provider writes before the name.
  final String? tag;

  /// The provider category id, or null for a pseudo-category.
  String? get categoryId => key.startsWith('\u0000') ? null : key;
}

/// The name of a provider's category without its language, and not in
/// capitals: « FR| FILMS D'ACTION HD » is (FR, Films d'Action HD).
(String?, String) tidyCategory(String name) {
  final m = RegExp(r'^\s*(?:\[([A-Z]{2,5})\]|([A-Z]{2,5})\s*\|)\s*(\S.*)$')
      .firstMatch(name);
  final bare = (m?[3] ?? name).trim();
  final tidy = bare != bare.toUpperCase()
      ? bare
      : bare.replaceAllMapped(RegExp(r"[^\s'’\-/&.|]+"), (w) {
          final word = w[0]!;
          if (w.start > 0 && _smallWords.contains(word)) {
            return word.toLowerCase();
          }
          // HD, 4K, TF1, NBA.
          if (word.length <= 3 && !_smallWords.contains(word) ||
              word.contains(RegExp('[0-9+]'))) {
            return word;
          }
          return word[0] + word.substring(1).toLowerCase();
        });
  return (m?[1] ?? m?[2], tidy);
}

const _smallWords = {
  ...{'D', 'L', 'DE', 'DU', 'DES', 'LA', 'LE', 'LES', 'ET', 'EN', 'À', 'AU'},
  ...{'AUX', 'UN', 'UNE', 'OF', 'THE', 'AND', 'FOR', 'POUR', 'SUR', 'PAR'},
};

/// The provider's categories for the menu: the name alone, and its language
/// beside it when there are several. A name given by the user stays as is.
List<BrowseCategory> providerCategories(List<CategoryEntry> categories) {
  final names = [
    for (final c in categories)
      c.originalName == null ? tidyCategory(c.name) : (null, c.name),
  ];
  final several = {for (final (tag, _) in names) ?tag}.length > 1;
  return [
    for (final (i, c) in categories.indexed)
      BrowseCategory(
        c.externalId,
        names[i].$2,
        count: c.itemCount,
        tag: several ? names[i].$1 : null,
      ),
  ];
}

/// 'true': among the posters or the channels, the categories leave the
/// screen rather than keep a band.
const hideCategoriesKey = 'tv.hideCategories';

/// Direct, Films and Séries: true while the channels or the posters are
/// looked through, the menus beside them reduced.
final browsingProvider = NotifierProvider<Browsing, bool>(Browsing.new);

class Browsing extends Notifier<bool> {
  @override
  bool build() => false;

  void set(bool browsing) => state = browsing;
}

/// Sets [browsingProvider] to [browsing] when the remote, the keyboard or
/// the mouse comes to [child], or a finger scrolls it.
class BrowsingArea extends ConsumerWidget {
  const BrowsingArea({super.key, required this.browsing, required this.child});

  final bool browsing;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    void set() => ref.read(browsingProvider.notifier).set(browsing);
    return NotificationListener<UserScrollNotification>(
      onNotification: (_) {
        set();
        return false;
      },
      child: MouseRegion(
        // Not onEnter: it also comes when a screen closes over a still mouse.
        onHover: (_) => set(),
        child: Focus(
          canRequestFocus: false,
          skipTraversal: true,
          onFocusChange: (entered) {
            if (entered) set();
          },
          // The mouse may have gone elsewhere since the focus came.
          onKeyEvent: (_, event) {
            if (event is KeyDownEvent) set();
            return KeyEventResult.ignored;
          },
          child: child,
        ),
      ),
    );
  }
}

/// Adds [width], out of the screen on the right while the menus are whole,
/// to the padding of the screen: the filters and messages stay in sight.
class CroppedRight extends StatelessWidget {
  const CroppedRight(this.width, {super.key, required this.child});

  final double width;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    return MediaQuery(
      data: media.copyWith(
        padding: media.padding + EdgeInsets.only(right: width),
      ),
      child: child,
    );
  }
}

/// How long the menus take to reduce; no time when the animations are off.
Duration menuMotion(BuildContext context) =>
    MediaQuery.disableAnimationsOf(context)
    ? Duration.zero
    : const Duration(milliseconds: 150);

/// Category menu and its content: side by side on TV and Windows, one after
/// the other on a phone.
class CategoryBrowser extends ConsumerStatefulWidget {
  const CategoryBrowser({
    super.key,
    required this.categories,
    required this.builder,
    this.reduces = false,
  });

  /// The menu is reduced while the content is looked through.
  final bool reduces;

  final List<BrowseCategory> categories;
  final Widget Function(BuildContext context, BrowseCategory category) builder;

  @override
  ConsumerState<CategoryBrowser> createState() => _CategoryBrowserState();
}

class _CategoryBrowserState extends ConsumerState<CategoryBrowser> {
  String _selected = allKey;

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

  static const _menuWidth = 300.0;

  /// Hidden, it keeps one pixel for « Left » to reach.
  double get _reducedWidth =>
      ref.read(catalogStoreProvider).setting(hideCategoriesKey) == 'true'
      ? 1
      : 48;

  /// From the reduced menu: the whole one, on the category shown.
  void _openMenu(String current) {
    ref.read(browsingProvider.notifier).set(false);
    final chosen = _nodeOf(current);
    final node = chosen.context != null
        ? chosen
        : _nodes.values.where((n) => n.context != null).firstOrNull;
    node?.requestFocus();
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
    final reduced = widget.reduces && ref.watch(browsingProvider);
    final menuWidth = reduced ? _reducedWidth : _menuWidth;
    final motion = menuMotion(context);
    final menu = BrowsingArea(
      browsing: false,
      child: Pane(
        entry: () => _nodeOf(current.key),
        child: Focus(
          canRequestFocus: false,
          skipTraversal: true,
          onFocusChange: (entered) {
            final keys =
                FocusManager.instance.highlightMode ==
                FocusHighlightMode.traditional;
            final chosen = _nodeOf(current.key);
            if (entered && keys && !chosen.hasFocus && chosen.context != null) {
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
    );
    final content = BrowsingArea(
      browsing: true,
      child: Pane(
        child: KeyedSubtree(
          key: ValueKey(current.key),
          child: widget.builder(context, current),
        ),
      ),
    );
    return LayoutBuilder(
      builder: (context, box) => Stack(
        children: [
          AnimatedPositioned(
            duration: motion,
            left: menuWidth - _menuWidth,
            top: 0,
            bottom: 0,
            width: _menuWidth,
            child: menu,
          ),
          if (reduced)
            Positioned(
              left: 0,
              top: 0,
              bottom: 0,
              width: _reducedWidth,
              child: _ReducedMenu(
                hidden: _reducedWidth == 1,
                current: current,
                onOpen: () => _openMenu(current.key),
              ),
            ),
          // As wide as with the reduced menu, and only moved: the posters
          // keep their size and their place in the list.
          AnimatedPositioned(
            duration: motion,
            left: menuWidth,
            top: 0,
            bottom: 0,
            width: box.maxWidth - (widget.reduces ? _reducedWidth : _menuWidth),
            child: Row(
              children: [
                const VerticalDivider(width: 1),
                Expanded(
                  child: CroppedRight(
                    widget.reduces && !reduced ? _menuWidth - _reducedWidth : 0,
                    child: content,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The category shown, written upwards; the focus, the mouse or a tap opens
/// the whole menu.
class _ReducedMenu extends StatelessWidget {
  const _ReducedMenu({
    required this.current,
    required this.hidden,
    required this.onOpen,
  });

  final BrowseCategory current;
  final bool hidden;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) => MouseRegion(
    // onHover, as in BrowsingArea.
    onHover: (_) => onOpen(),
    child: Focus(
      onFocusChange: (focused) {
        if (focused) onOpen();
      },
      child: Semantics(
        button: true,
        label: 'Catégories, ${current.name}',
        excludeSemantics: true,
        onTap: onOpen,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onOpen,
          child: ColoredBox(
            color: BtfColors.night,
            child: hidden
                ? const SizedBox.expand()
                : Padding(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    child: Column(
                      children: [
                        Icon(
                          current.icon ?? Icons.menu,
                          size: 20,
                          color: BtfColors.rose,
                        ),
                        const SizedBox(height: 12),
                        Expanded(
                          child: RotatedBox(
                            quarterTurns: 3,
                            child: Text(
                              current.name,
                              textAlign: TextAlign.end,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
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
        final tile = FocusTile(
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
              if (c.tag case final tag?) InfoTag(tag),
              if (c.count != null)
                Text(
                  '${c.count}',
                  style: const TextStyle(color: BtfColors.blush, fontSize: 12),
                ),
            ],
          ),
        );
        // The lists of the app, then the categories of the provider.
        if (i == 0 ||
            c.categoryId == null ||
            categories[i - 1].categoryId != null) {
          return tile;
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Divider(height: 17, indent: 12, endIndent: 12),
            tile,
          ],
        );
      },
    );
  }
}
