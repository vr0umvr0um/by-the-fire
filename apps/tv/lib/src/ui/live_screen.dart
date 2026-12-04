import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_ui/btf_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/providers.dart';
import 'focus_tile.dart';
import 'player_screen.dart';

/// Live TV: categories on the left, channels on the right (TV and desktop),
/// or categories then channels (phone).
class LiveScreen extends ConsumerStatefulWidget {
  const LiveScreen({super.key});

  @override
  ConsumerState<LiveScreen> createState() => _LiveScreenState();
}

/// The "all channels" pseudo-category.
const _all = '\u0000all';

class _LiveScreenState extends ConsumerState<LiveScreen> {
  String _category = _all;

  @override
  Widget build(BuildContext context) {
    final source = ref.watch(activeSourceProvider);
    ref.watch(catalogRevisionProvider);
    if (source == null) return const SizedBox.shrink();
    final store = ref.watch(catalogStoreProvider);
    final categories = [
      CategoryEntry(
        externalId: _all,
        name: 'Toutes les chaînes',
        languages: const {},
        itemCount: store.itemCount(source.id, ContentKind.live),
      ),
      ...store.categories(source.id, ContentKind.live),
    ];
    if (categories.first.itemCount == 0) {
      final status = ref.watch(importControllerProvider)[source.id];
      return Center(
        child: Text(
          status?.running ?? false
              ? 'Chargement des chaînes…'
              : 'Aucune chaîne dans cette source.',
        ),
      );
    }
    final wide =
        !ref.watch(formFactorProvider).isMobile ||
        MediaQuery.sizeOf(context).width >= 720;
    if (!wide) {
      return _CategoryList(
        categories: categories,
        selected: null,
        onSelect: (c) => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => Scaffold(
              appBar: AppBar(title: Text(c.name)),
              body: ChannelList(
                sourceId: source.id,
                categoryId: c.externalId == _all ? null : c.externalId,
              ),
            ),
          ),
        ),
      );
    }
    if (!categories.any((c) => c.externalId == _category)) _category = _all;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          width: 320,
          child: FocusTraversalGroup(
            child: _CategoryList(
              categories: categories,
              selected: _category,
              onSelect: (c) => setState(() => _category = c.externalId),
            ),
          ),
        ),
        const VerticalDivider(width: 1),
        Expanded(
          child: FocusTraversalGroup(
            child: ChannelList(
              key: ValueKey(_category),
              sourceId: source.id,
              categoryId: _category == _all ? null : _category,
            ),
          ),
        ),
      ],
    );
  }
}

class _CategoryList extends StatelessWidget {
  const _CategoryList({
    required this.categories,
    required this.selected,
    required this.onSelect,
  });

  final List<CategoryEntry> categories;
  final String? selected;
  final ValueChanged<CategoryEntry> onSelect;

  @override
  Widget build(BuildContext context) {
    return ListView.builder(
      padding: const EdgeInsets.all(8),
      itemCount: categories.length,
      itemBuilder: (context, i) {
        final c = categories[i];
        return FocusTile(
          autofocus: i == 0,
          selected: c.externalId == selected,
          onTap: () => onSelect(c),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  c.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Text(
                '${c.itemCount}',
                style: const TextStyle(color: BtfColors.smoke, fontSize: 12),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Channels of one category (or all of them), loaded page by page: a list
/// of tens of thousands of channels opens instantly.
class ChannelList extends ConsumerStatefulWidget {
  const ChannelList({super.key, required this.sourceId, this.categoryId});

  final int sourceId;
  final String? categoryId;

  @override
  ConsumerState<ChannelList> createState() => _ChannelListState();
}

class _ChannelListState extends ConsumerState<ChannelList> {
  static const _rowHeight = 68.0;

  @override
  Widget build(BuildContext context) {
    ref.watch(catalogRevisionProvider);
    final playlist = LivePlaylist(
      ref.watch(catalogStoreProvider),
      widget.sourceId,
      widget.categoryId,
    );
    return ListView.builder(
      padding: const EdgeInsets.all(8),
      itemExtent: _rowHeight,
      itemCount: playlist.length,
      itemBuilder: (context, i) {
        final item = playlist[i];
        if (item == null) return const SizedBox.shrink();
        return FocusTile(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => PlayerScreen(playlist: playlist, index: i),
            ),
          ),
          child: ChannelRow(item: item, number: i + 1),
        );
      },
    );
  }
}

class ChannelRow extends StatelessWidget {
  const ChannelRow({super.key, required this.item, required this.number});

  final CatalogItem item;
  final int number;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        SizedBox(
          width: 44,
          child: Text(
            '$number',
            style: const TextStyle(color: BtfColors.smoke, fontSize: 12),
          ),
        ),
        ChannelLogo(url: item.logo, size: 48),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(item.title, maxLines: 1, overflow: TextOverflow.ellipsis),
              const SizedBox(height: 2),
              Row(children: [...itemTags(item)]),
            ],
          ),
        ),
      ],
    );
  }
}

/// Language and quality tags of an entry.
Iterable<Widget> itemTags(CatalogItem item) sync* {
  for (final l in item.audio) {
    yield InfoTag(l == multiLanguage ? 'MULTI' : l.toUpperCase());
  }
  for (final l in item.subtitles) {
    yield InfoTag('ST ${l.toUpperCase()}');
  }
  for (final q in item.quality) {
    yield InfoTag(q, strong: true);
  }
}

class ChannelLogo extends StatelessWidget {
  const ChannelLogo({super.key, required this.url, required this.size});

  final String? url;
  final double size;

  @override
  Widget build(BuildContext context) {
    final fallback = Icon(
      Icons.live_tv,
      size: size * 0.6,
      color: BtfColors.smoke,
    );
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return SizedBox.square(
      dimension: size,
      child: url == null || url!.isEmpty
          ? fallback
          : Image.network(
              url!,
              fit: BoxFit.contain,
              cacheWidth: (size * dpr).round(),
              errorBuilder: (_, _, _) => fallback,
            ),
    );
  }
}
