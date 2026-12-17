import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_common/btf_common.dart';
import 'package:btf_ui/btf_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'poster.dart';
import 'work_screen.dart';

/// The films seen and, for each series, the episodes seen in a row the
/// same day.
typedef HistoryLine = ({DateTime day, List<WatchEvent> events});

/// [events] (most recent first) as the lines of « Historique ».
List<HistoryLine> historyLines(List<WatchEvent> events) {
  final lines = <HistoryLine>[];
  for (final e in events) {
    final at = e.at.toLocal();
    final day = DateTime(at.year, at.month, at.day);
    if (lines.lastOrNull case final last?
        when last.day == day &&
            e.target.isEpisode &&
            last.events.first.target.isEpisode &&
            last.events.first.target.tmdbId == e.target.tmdbId) {
      last.events.add(e);
    } else {
      lines.add((day: day, events: [e]));
    }
  }
  return lines;
}

/// « Historique »: everything watched, day by day, the most recent first.
class HistoryScreen extends ConsumerWidget {
  const HistoryScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(userDataRevisionProvider);
    final store = ref.watch(catalogStoreProvider);
    final lines = historyLines(store.watchedHistory());
    final library = {for (final e in store.library()) (e.kind, e.tmdbId): e};
    return Scaffold(
      appBar: AppBar(title: const Text('Historique')),
      body: lines.isEmpty
          ? const Center(
              child: Padding(
                padding: EdgeInsets.all(32),
                child: Text(
                  'Rien de vu pour l’instant : les films et les épisodes '
                  'marqués vus apparaîtront ici.',
                  textAlign: TextAlign.center,
                ),
              ),
            )
          : ListView.builder(
              padding: const EdgeInsets.only(bottom: 32),
              itemCount: lines.length,
              itemBuilder: (context, i) {
                final (:day, :events) = lines[i];
                final target = events.first.target;
                final kind = target.isEpisode ? TmdbKind.tv : TmdbKind.movie;
                final tile = _HistoryTile(
                  events: events,
                  kind: kind,
                  entry: library[(kind, target.tmdbId)],
                );
                if (i > 0 && lines[i - 1].day == day) return tile;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                      child: Text(
                        formatDay(day),
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(color: BtfColors.rose),
                      ),
                    ),
                    tile,
                  ],
                );
              },
            ),
    );
  }
}

class _HistoryTile extends StatelessWidget {
  const _HistoryTile({required this.events, required this.kind, this.entry});

  final List<WatchEvent> events;
  final TmdbKind kind;
  final LibraryEntry? entry;

  @override
  Widget build(BuildContext context) {
    final id = events.first.target.tmdbId;
    // `Breaking Bad · S01E02`: the name of the series comes first.
    final name = events.first.title;
    final title =
        entry?.title ??
        (kind == TmdbKind.tv ? name?.split(' · ').first : name) ??
        'Titre inconnu';
    final episodes = [
      for (final e in events)
        if (e.target case WatchTarget(:final season?, :final episode?))
          (season, episode),
    ]..sort((a, b) => a.$1 == b.$1 ? a.$2 - b.$2 : a.$1 - b.$1);
    String code((int, int) e) => 'S${twoDigits(e.$1)}E${twoDigits(e.$2)}';
    return ListTile(
      leading: Poster(entry?.poster, width: 36),
      title: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: Text(switch (episodes) {
        [] => 'Film',
        [final one] => code(one),
        _ =>
          '${episodes.length} épisodes · ${code(episodes.first)} à '
              '${code(episodes.last)}',
      }),
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => WorkScreen(kind: kind, id: id, title: title),
        ),
      ),
    );
  }
}
