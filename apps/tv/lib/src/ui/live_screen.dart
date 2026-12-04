import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_ui/btf_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/providers.dart';
import 'category_browser.dart';
import 'edit_actions.dart';
import 'focus_tile.dart';
import 'player_screen.dart';

/// Live TV: categories on the left, channels on the right (TV and desktop),
/// or categories then channels (phone).
class LiveScreen extends ConsumerWidget {
  const LiveScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final source = ref.watch(activeSourceProvider);
    ref.watch(catalogRevisionProvider);
    ref.watch(userDataRevisionProvider);
    if (source == null) return const SizedBox.shrink();
    final store = ref.watch(catalogStoreProvider);
    final total = store.itemCount(source.id, ContentKind.live);
    if (total == 0) {
      final status = ref.watch(importControllerProvider)[source.id];
      return Center(
        child: Text(
          status?.running ?? false
              ? 'Chargement des chaînes…'
              : 'Aucune chaîne dans cette source.',
        ),
      );
    }
    final favorites = store.favoriteChannels(source.id).length;
    return CategoryBrowser(
      categories: [
        if (favorites > 0)
          BrowseCategory(
            favoritesKey,
            'Favoris',
            count: favorites,
            icon: Icons.star,
          ),
        for (final g in store.customGroups(ContentKind.live))
          if (g.itemCount > 0)
            BrowseCategory(
              groupKey(g.id),
              g.name,
              count: g.itemCount,
              icon: Icons.folder_special,
            ),
        BrowseCategory(allKey, 'Toutes les chaînes', count: total),
        for (final c in store.categories(source.id, ContentKind.live))
          BrowseCategory(c.externalId, c.name, count: c.itemCount),
      ],
      builder: (context, c) =>
          ChannelList(sourceId: source.id, categoryKey: c.key),
    );
  }
}

/// Channels of one category, all of them, or the favorites, loaded page by
/// page: a list of tens of thousands of channels opens instantly.
class ChannelList extends ConsumerWidget {
  const ChannelList({
    super.key,
    required this.sourceId,
    this.categoryKey = allKey,
  });

  final int sourceId;
  final String categoryKey;

  static const _rowHeight = 68.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(catalogRevisionProvider);
    final store = ref.watch(catalogStoreProvider);
    final LivePlaylist playlist;
    final group = groupIdOf(categoryKey);
    if (categoryKey == favoritesKey) {
      ref.watch(userDataRevisionProvider);
      playlist = LivePlaylist.of(store.favoriteChannels(sourceId));
    } else if (group != null) {
      playlist = LivePlaylist.of([
        for (final i in store.groupItems(group))
          if (!i.hidden) i,
      ]);
    } else {
      playlist = LivePlaylist(
        store,
        sourceId,
        categoryKey == allKey ? null : categoryKey,
      );
    }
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
          onLongPress: () => showChannelActions(
            context,
            ref,
            item,
            groupId: group,
            movable: categoryKey != favoritesKey && categoryKey != allKey,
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
            style: const TextStyle(color: BtfColors.blush, fontSize: 12),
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
      color: BtfColors.blush,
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
