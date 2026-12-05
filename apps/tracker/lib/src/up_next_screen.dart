import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_ui/btf_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'data.dart';
import 'playlist.dart';
import 'poster.dart';
import 'work_screen.dart';

/// The next episode of every series followed: to watch now, then coming.
class UpNextScreen extends ConsumerWidget {
  const UpNextScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final list = ref.watch(upNextProvider);
    return list.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (_, _) => const _Empty('La liste n’a pas pu être lue.'),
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
          return const _Empty(
            'Aucune série suivie pour l’instant.\n'
            'Cherche une série et choisis « Je regarde ».',
          );
        }
        return ListView(
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            if (ready.isNotEmpty) ...[
              const _Header('À regarder'),
              for (final i in ready) _UpNextTile(i),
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
  }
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

class _Empty extends StatelessWidget {
  const _Empty(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(32),
      child: Text(text, textAlign: TextAlign.center),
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
              onPressed: () {
                ref.read(trackerProvider).markEpisodes(show, [next]);
                ScaffoldMessenger.of(context)
                  ..hideCurrentSnackBar()
                  ..showSnackBar(
                    SnackBar(
                      content: Text('${item.entry.title} · ${next.code} vu'),
                      action: SnackBarAction(
                        label: 'Annuler',
                        onPressed: () => ref.read(trackerProvider).markEpisodes(
                          show,
                          [next],
                          watched: false,
                        ),
                      ),
                    ),
                  );
              },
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
