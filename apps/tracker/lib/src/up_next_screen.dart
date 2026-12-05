import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_ui/btf_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'data.dart';
import 'empty_state.dart';
import 'playlist.dart';
import 'poster.dart';
import 'work_screen.dart';

/// The next episode of every series followed: to watch now, then coming.
class UpNextScreen extends ConsumerWidget {
  const UpNextScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final list = ref.watch(upNextProvider);
    final body = list.when(
      loading: () => const SkeletonList(),
      error: (_, _) => const EmptyState(
        icon: Icons.cloud_off,
        title: 'La liste n’a pas pu être lue.',
        text: 'Tire vers le bas pour réessayer.',
      ),
      data: (items) {
        final now = DateTime.now();
        final ready = [
          for (final i in items)
            if (i.progress?.nextAvailable(now) ?? false) i,
        ];
        final coming =
            [
              for (final i in items)
                if (i.progress?.next case final next?
                    when !next.airedBy(now) && next.airDate != null)
                  i,
            ]..sort(
              (a, b) => a.progress!.next!.airDate!.compareTo(
                b.progress!.next!.airDate!,
              ),
            );
        final rest = [
          for (final i in items)
            if (!ready.contains(i) && !coming.contains(i)) i,
        ];
        if (items.isEmpty) {
          return EmptyState(
            icon: Icons.live_tv,
            title: 'Aucune série suivie pour l’instant.',
            text:
                'Cherche une série et choisis « Je regarde » : son prochain '
                'épisode arrivera ici.',
            action: (
              'Chercher une série',
              () =>
                  ref.read(trackerTabProvider.notifier).show(TrackerTab.search),
            ),
          );
        }
        return ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            if (ready.isNotEmpty) ...[
              const _Header('À regarder'),
              for (final i in ready) _Swipe(i, child: _UpNextTile(i)),
            ],
            if (coming.isNotEmpty) ...[
              const _Header('Bientôt'),
              for (final i in coming) _UpNextTile(i),
            ],
            if (rest.isNotEmpty) ...[
              const _Header('À jour'),
              for (final i in rest) _UpNextTile(i),
            ],
          ],
        );
      },
    );
    return RefreshIndicator(
      onRefresh: ref.read(trackerProvider).refresh,
      child: body,
    );
  }
}

/// Swiping a series to the right marks its next episode watched (with a
/// way back), as the check button does.
class _Swipe extends ConsumerWidget {
  const _Swipe(this.item, {required this.child});

  final UpNext item;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final show = item.show;
    final next = item.progress?.next;
    if (show == null || next == null) return child;
    return Dismissible(
      key: ValueKey('swipe ${item.entry.tmdbId} ${next.code}'),
      direction: DismissDirection.startToEnd,
      background: Container(
        color: BtfColors.rose.withValues(alpha: 0.25),
        alignment: Alignment.centerLeft,
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Row(
          children: [
            const Icon(Icons.check, color: BtfColors.rose),
            const SizedBox(width: 12),
            Text('${next.code} vu'),
          ],
        ),
      ),
      // The tile stays: it moves on to the following episode.
      confirmDismiss: (_) async {
        markNextWatched(context, ref, item);
        return false;
      },
      child: child,
    );
  }
}

/// Marks the next episode of [item] watched, with « Annuler ».
void markNextWatched(BuildContext context, WidgetRef ref, UpNext item) {
  final show = item.show;
  final next = item.progress?.next;
  if (show == null || next == null) return;
  // Kept: the tile moves on to the next episode (and away) at once.
  final tracker = ref.read(trackerProvider)..markEpisodes(show, [next]);
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text('${item.entry.title} · ${next.code} vu'),
        action: SnackBarAction(
          label: 'Annuler',
          onPressed: () => tracker.markEpisodes(show, [next], watched: false),
        ),
      ),
    );
}

class _Header extends StatelessWidget {
  const _Header(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
    child: Text(
      text,
      style: Theme.of(context).textTheme.titleMedium
          ?.copyWith(color: BtfColors.rose),
    ),
  );
}

class _UpNextTile extends ConsumerWidget {
  const _UpNextTile(this.item);

  final UpNext item;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = item.progress;
    final next = p?.next;
    final show = item.show;
    final now = DateTime.now();
    final String line;
    if (show == null) {
      line = 'Détails indisponibles (TMDB injoignable ou sans clé).';
    } else if (next == null) {
      line = p!.finished ? 'Terminée' : 'À jour : ${p.watched} épisodes vus';
    } else if (next.airedBy(now)) {
      line = '${next.code}${next.name == null ? '' : ' · ${next.name}'}';
    } else if (next.airDate != null) {
      line = '${next.code} le ${formatDay(next.airDate!)}';
    } else {
      line = '${next.code} : date à venir';
    }
    final left = p == null ? 0 : p.aired - p.watched;
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      leading: Poster(item.entry.poster, width: 44),
      title: Row(
        children: [
          Expanded(child: Text(item.entry.title)),
          PlaylistMark(kind: TmdbKind.tv, id: item.entry.tmdbId),
        ],
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(line),
          if (p != null && p.total > 0) ...[
            const SizedBox(height: 6),
            LinearProgressIndicator(
              value: p.watched / p.total,
              color: BtfColors.rose,
              backgroundColor: BtfColors.dusk,
            ),
            const SizedBox(height: 2),
            Text(
              left > 1
                  ? '${p.watched}/${p.total} · encore $left'
                  : '${p.watched}/${p.total}',
              style: const TextStyle(fontSize: 12, color: BtfColors.blush),
            ),
          ],
        ],
      ),
      trailing: show != null && next != null && next.airedBy(now)
          ? IconButton.filledTonal(
              tooltip: 'Marquer ${next.code} vu',
              icon: const Icon(Icons.check),
              onPressed: () => markNextWatched(context, ref, item),
            )
          : null,
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => WorkScreen(
            kind: TmdbKind.tv,
            id: item.entry.tmdbId,
            title: item.entry.title,
          ),
        ),
      ),
    );
  }
}
