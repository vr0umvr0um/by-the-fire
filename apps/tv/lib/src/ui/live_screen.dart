import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_ui/btf_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/guide.dart';
import '../data/providers.dart';
import 'category_browser.dart';
import 'edit_actions.dart';
import 'focus_tile.dart';
import 'guide_grid.dart';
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
    ref.watch(recentChannelsRevisionProvider);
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
    final recent = store.recentChannels(source.id).length;
    return CategoryBrowser(
      categories: [
        if (favorites > 0)
          BrowseCategory(
            favoritesKey,
            'Favoris',
            count: favorites,
            icon: Icons.star,
          ),
        if (recent > 0)
          BrowseCategory(
            recentKey,
            'Récentes',
            count: recent,
            icon: Icons.history,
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
    } else if (categoryKey == recentKey) {
      ref.watch(recentChannelsRevisionProvider);
      playlist = LivePlaylist.of(store.recentChannels(sourceId));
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
    final movable =
        categoryKey != favoritesKey &&
        categoryKey != allKey &&
        categoryKey != recentKey;
    final guide = ref.watch(liveGuideModeProvider);
    return HeaderAbove(
      header: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
        child: Align(
          alignment: Alignment.centerRight,
          child: SegmentedButton<bool>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(
                value: false,
                icon: Icon(Icons.list),
                label: Text('Liste'),
              ),
              ButtonSegment(
                value: true,
                icon: Icon(Icons.calendar_view_week),
                label: Text('Guide'),
              ),
            ],
            selected: {guide},
            onSelectionChanged: (v) =>
                ref.read(liveGuideModeProvider.notifier).set(v.first),
          ),
        ),
      ),
      body: guide
          ? GuideGrid(
              playlist: playlist,
              onLongPress: (item) => showChannelActions(
                context,
                ref,
                item,
                groupId: group,
                movable: movable,
              ),
            )
          : _list(context, ref, playlist, group, movable),
    );
  }

  Widget _list(
    BuildContext context,
    WidgetRef ref,
    LivePlaylist playlist,
    int? group,
    bool movable,
  ) {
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
            movable: movable,
          ),
          child: ChannelRow(item: item, number: i + 1),
        );
      },
    );
  }
}

class ChannelRow extends ConsumerWidget {
  const ChannelRow({super.key, required this.item, required this.number});

  final CatalogItem item;
  final int number;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(guideRevisionProvider);
    final now = ref.watch(clockProvider);
    final current = ref.read(epgServiceProvider).nowNext(item, now).current;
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
              Row(
                children: [
                  Flexible(
                    child: Text(
                      item.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 8),
                  ...itemTags(item),
                ],
              ),
              if (current != null) ...[
                const SizedBox(height: 2),
                Text(
                  '${formatClock(current.start)} · ${current.title}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: BtfColors.blush, fontSize: 12),
                ),
                const SizedBox(height: 3),
                SizedBox(
                  width: 160,
                  child: LinearProgressIndicator(
                    value: current.progress(now),
                    minHeight: 2,
                    backgroundColor: BtfColors.dusk,
                  ),
                ),
              ],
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
    yield InfoTag(languageLabel(l));
  }
  for (final l in item.subtitles) {
    yield InfoTag('ST ${languageLabel(l)}');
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
