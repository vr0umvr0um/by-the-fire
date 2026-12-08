import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_common/btf_common.dart';
import 'package:btf_ui/btf_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'data.dart';
import 'empty_state.dart';
import 'playlist.dart';
import 'poster.dart';
import 'work_screen.dart';

/// Order of the series to watch, within each section.
enum UpNextSort {
  recent('Dernier vu'),
  airDate('Sortie de l’épisode'),
  left('Épisodes restants'),
  title('Titre');

  const UpNextSort(this.label);
  final String label;
}

/// Settings of this device only: the order, and the series pinned on top.
const upNextSortKey = 'tracker.upNext.sort';
const upNextPinnedKey = 'tracker.upNext.pinned';

/// A series not watched for this long goes to « Pas vue depuis longtemps ».
const dormantAfter = Duration(days: 30);

/// The series followed, laid out in the screen's sections.
class UpNextSections {
  const UpNextSections({
    this.resume,
    this.pinned = const [],
    this.oneLeft = const [],
    this.behind = const [],
    this.dormant = const [],
    this.coming = const [],
    this.waiting = const [],
    this.finished = const [],
    this.episodes = 0,
    this.minutes = 0,
  });

  /// The series watched last, when its next episode is out: « Continuer ».
  final UpNext? resume;
  final List<UpNext> pinned;

  /// One episode out and not watched.
  final List<UpNext> oneLeft;

  /// Several: « En retard ».
  final List<UpNext> behind;

  /// Not watched for [dormantAfter].
  final List<UpNext> dormant;

  /// Coming, by date: « Demain », « Cette semaine »…
  final List<(String, List<UpNext>)> coming;

  /// Up to date, more to come (date unknown).
  final List<UpNext> waiting;
  final List<UpNext> finished;

  /// Out and not watched yet, in every series; and their length.
  final int episodes;
  final int minutes;
}

UpNextSections arrangeUpNext(
  List<UpNext> items, {
  required DateTime now,
  UpNextSort sort = UpNextSort.recent,
  Set<int> pinned = const {},
}) {
  final today = DateTime(now.year, now.month, now.day);
  bool ready(UpNext i) => i.progress?.nextAvailable(now) ?? false;

  int compare(UpNext a, UpNext b) {
    switch (sort) {
      case UpNextSort.recent:
        final x = a.lastWatched, y = b.lastWatched;
        if (x != y) {
          if (x == null) return 1;
          if (y == null) return -1;
          return y.compareTo(x);
        }
      case UpNextSort.airDate:
        final x = a.progress?.next?.airDate, y = b.progress?.next?.airDate;
        if (x != y) {
          if (x == null) return 1;
          if (y == null) return -1;
          return y.compareTo(x);
        }
      case UpNextSort.left:
        final c = (a.progress?.toWatch ?? 0).compareTo(
          b.progress?.toWatch ?? 0,
        );
        if (c != 0) return c;
      case UpNextSort.title:
        break;
    }
    return a.entry.title.toLowerCase().compareTo(b.entry.title.toLowerCase());
  }

  List<UpNext> sorted(Iterable<UpNext> list) => [...list]..sort(compare);

  var episodes = 0, minutes = 0;
  for (final i in items.where(ready)) {
    episodes += i.progress!.toWatch;
    minutes += i.progress!.minutesToWatch;
  }

  final readyOnes = items.where(ready).toList();
  UpNext? resume;
  for (final i in readyOnes) {
    final at = i.lastWatched;
    if (at == null || now.difference(at) > dormantAfter) continue;
    if (resume == null || at.isAfter(resume.lastWatched!)) resume = i;
  }

  final pins = <UpNext>[];
  final oneLeft = <UpNext>[];
  final behind = <UpNext>[];
  final dormant = <UpNext>[];
  final coming = <(DateTime, UpNext)>[];
  final waiting = <UpNext>[];
  final finished = <UpNext>[];
  for (final i in items) {
    if (identical(i, resume)) continue;
    final p = i.progress;
    if (pinned.contains(i.entry.tmdbId) && !(p?.finished ?? false)) {
      pins.add(i);
    } else if (ready(i)) {
      final at = i.lastWatched;
      if (at != null && now.difference(at) > dormantAfter) {
        dormant.add(i);
      } else if (p!.toWatch > 1) {
        behind.add(i);
      } else {
        oneLeft.add(i);
      }
    } else if (p?.next?.airDate case final day?) {
      coming.add((day, i));
    } else if (p != null && p.finished) {
      finished.add(i);
    } else {
      waiting.add(i);
    }
  }

  coming.sort((a, b) => a.$1.compareTo(b.$1));
  final groups = <String, List<UpNext>>{};
  for (final (day, i) in coming) {
    final days = DateTime(
      day.year,
      day.month,
      day.day,
    ).difference(today).inDays;
    final label = switch (days) {
      <= 1 => 'Demain',
      <= 7 => 'Cette semaine',
      <= 31 => 'Ce mois-ci',
      _ => 'Plus tard',
    };
    (groups[label] ??= []).add(i);
  }

  return UpNextSections(
    resume: resume,
    pinned: sorted(pins),
    oneLeft: sorted(oneLeft),
    behind: sorted(behind),
    dormant: sorted(dormant),
    coming: [for (final e in groups.entries) (e.key, e.value)],
    waiting: sorted(waiting),
    finished: sorted(finished),
    episodes: episodes,
    minutes: minutes,
  );
}

/// `9 h`, `1 h 20`, `45 min`.
String formatMinutes(int minutes) {
  if (minutes < 60) return '$minutes min';
  final h = minutes ~/ 60, m = minutes % 60;
  return m == 0 ? '$h h' : '$h h ${m.toString().padLeft(2, '0')}';
}

/// The first episode of a later season, out or announced.
bool _newSeason(ShowEpisode? next) =>
    next != null && next.number == 1 && next.season > 1;

/// The next episode of every series followed, in sections: to watch now,
/// then coming, then up to date.
class UpNextScreen extends ConsumerStatefulWidget {
  const UpNextScreen({super.key});

  @override
  ConsumerState<UpNextScreen> createState() => _UpNextScreenState();
}

class _UpNextScreenState extends ConsumerState<UpNextScreen> {
  /// « À jour » stays folded until opened.
  bool _showUpToDate = false;

  UpNextSort get _sort {
    final saved = ref.read(catalogStoreProvider).setting(upNextSortKey);
    return UpNextSort.values.where((s) => s.name == saved).firstOrNull ??
        UpNextSort.recent;
  }

  Set<int> get _pinned => {
    for (final id
        in (ref.read(catalogStoreProvider).setting(upNextPinnedKey) ?? '')
            .split(','))
      ?int.tryParse(id),
  };

  void _setSort(UpNextSort sort) {
    ref.read(catalogStoreProvider).setSetting(upNextSortKey, sort.name);
    setState(() {});
  }

  void _togglePin(UpNext item) {
    final pins = _pinned;
    final id = item.entry.tmdbId;
    final pinned = !pins.remove(id);
    if (pinned) pins.add(id);
    ref
        .read(catalogStoreProvider)
        .setSetting(upNextPinnedKey, pins.isEmpty ? null : pins.join(','));
    setState(() {});
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            pinned
                ? '${item.entry.title} épinglée en haut'
                : '${item.entry.title} n’est plus épinglée',
          ),
        ),
      );
  }

  Future<void> _actions(UpNext item) async {
    final pinned = _pinned.contains(item.entry.tmdbId);
    final chosen = await showModalBottomSheet<bool>(
      context: context,
      builder: (context) => SafeArea(
        child: ListTile(
          leading: Icon(pinned ? Icons.push_pin : Icons.push_pin_outlined),
          title: Text(pinned ? 'Ne plus épingler' : 'Épingler en haut'),
          onTap: () => Navigator.pop(context, true),
        ),
      ),
    );
    if (chosen == true && mounted) _togglePin(item);
  }

  @override
  Widget build(BuildContext context) {
    final list = ref.watch(upNextProvider);
    final body = list.when(
      loading: () => const SkeletonList(),
      error: (_, _) => const EmptyState(
        icon: Icons.cloud_off,
        title: 'La liste n’a pas pu être lue.',
        text: 'Tire vers le bas pour réessayer.',
      ),
      data: (items) {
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
        final s = arrangeUpNext(
          items,
          now: DateTime.now(),
          sort: _sort,
          pinned: _pinned,
        );
        Widget tile(UpNext i) => _Swipe(
          i,
          child: _UpNextTile(
            i,
            pinned: s.pinned.contains(i),
            onLongPress: () => _actions(i),
          ),
        );
        final upToDate = s.waiting.length + s.finished.length;
        return ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            _Summary(sections: s, sort: _sort, onSort: _setSort),
            if (s.resume case final r?)
              _ResumeCard(r, onLongPress: () => _actions(r)),
            if (s.pinned.isNotEmpty) ...[
              const _Header('Épinglées'),
              for (final i in s.pinned) tile(i),
            ],
            if (s.oneLeft.isNotEmpty) ...[
              const _Header('Un épisode à voir'),
              for (final i in s.oneLeft) tile(i),
            ],
            if (s.behind.isNotEmpty) ...[
              const _Header('En retard'),
              for (final i in s.behind) tile(i),
            ],
            if (s.dormant.isNotEmpty) ...[
              const _Header('Pas vue depuis longtemps'),
              for (final i in s.dormant) tile(i),
            ],
            if (s.coming.isNotEmpty) ...[
              const _Header('Bientôt'),
              for (final (label, group) in s.coming) ...[
                _SubHeader(label),
                for (final i in group) tile(i),
              ],
            ],
            if (upToDate > 0) ...[
              ListTile(
                title: Text(
                  'À jour ($upToDate)',
                  style: Theme.of(context).textTheme.titleMedium
                      ?.copyWith(color: BtfColors.rose),
                ),
                trailing: Icon(
                  _showUpToDate ? Icons.expand_less : Icons.expand_more,
                ),
                onTap: () => setState(() => _showUpToDate = !_showUpToDate),
              ),
              if (_showUpToDate) ...[
                if (s.waiting.isNotEmpty) ...[
                  const _SubHeader('En attente de la suite'),
                  for (final i in s.waiting) tile(i),
                ],
                if (s.finished.isNotEmpty) ...[
                  const _SubHeader('Terminées'),
                  for (final i in s.finished) tile(i),
                ],
              ],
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

/// « 12 épisodes à voir · 9 h » and the order of the lists.
class _Summary extends StatelessWidget {
  const _Summary({
    required this.sections,
    required this.sort,
    required this.onSort,
  });

  final UpNextSections sections;
  final UpNextSort sort;
  final ValueChanged<UpNextSort> onSort;

  @override
  Widget build(BuildContext context) {
    final n = sections.episodes;
    final text = n == 0
        ? 'Rien à voir pour l’instant'
        : '$n épisode${n > 1 ? 's' : ''} à voir'
              '${sections.minutes > 0 ? ' · ${formatMinutes(sections.minutes)}' : ''}';
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 4, 0),
      child: Row(
        children: [
          Expanded(
            child: Text(text, style: const TextStyle(color: BtfColors.blush)),
          ),
          PopupMenuButton<UpNextSort>(
            tooltip: 'Trier : ${sort.label}',
            icon: const Icon(Icons.sort),
            initialValue: sort,
            onSelected: onSort,
            itemBuilder: (_) => [
              for (final s in UpNextSort.values)
                CheckedPopupMenuItem(
                  value: s,
                  checked: s == sort,
                  child: Text(s.label),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// The series watched last, in large: one tap to go on.
class _ResumeCard extends ConsumerWidget {
  const _ResumeCard(this.item, {required this.onLongPress});

  final UpNext item;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final next = item.progress!.next!;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Card(
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => _openWork(context, item),
          onLongPress: onLongPress,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                Poster(item.entry.poster, width: 72),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Continuer',
                        style: TextStyle(color: BtfColors.rose, fontSize: 12),
                      ),
                      Text(
                        item.entry.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      Text(
                        '${next.code}${next.name == null ? '' : ' · ${next.name}'}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: BtfColors.blush),
                      ),
                    ],
                  ),
                ),
                IconButton.filled(
                  tooltip: 'Marquer ${next.code} vu',
                  icon: const Icon(Icons.check),
                  onPressed: () => markNextWatched(context, ref, item),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

void _openWork(BuildContext context, UpNext item) => Navigator.of(context).push(
  MaterialPageRoute<void>(
    builder: (_) => WorkScreen(
      kind: TmdbKind.tv,
      id: item.entry.tmdbId,
      title: item.entry.title,
    ),
  ),
);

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
    if (show == null || next == null || !next.airedBy(DateTime.now())) {
      return child;
    }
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

class _SubHeader extends StatelessWidget {
  const _SubHeader(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
    child: Text(
      text,
      style: const TextStyle(color: BtfColors.blush, fontSize: 13),
    ),
  );
}

class _UpNextTile extends ConsumerWidget {
  const _UpNextTile(this.item, {this.pinned = false, this.onLongPress});

  final UpNext item;
  final bool pinned;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = item.progress;
    final next = p?.next;
    final show = item.show;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final String line;
    if (show == null) {
      line = 'Détails indisponibles (TMDB injoignable ou sans clé).';
    } else if (next == null) {
      line = p!.finished ? 'Terminée' : 'À jour : ${p.watched} épisodes vus';
    } else if (next.airedBy(now)) {
      line = '${next.code}${next.name == null ? '' : ' · ${next.name}'}';
    } else if (next.airDate case final day?) {
      final days = day.difference(today).inDays;
      line =
          '${next.code} · ${days <= 1 ? 'demain' : 'dans $days jours'}'
          ' (${formatDay(day)})';
    } else {
      line = '${next.code} : date à venir';
    }
    final left = p?.toWatch ?? 0;
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      leading: Poster(item.entry.poster, width: 44),
      title: Row(
        children: [
          if (pinned)
            const Padding(
              padding: EdgeInsets.only(right: 4),
              child: Icon(Icons.push_pin, size: 16, color: BtfColors.rose),
            ),
          Expanded(child: Text(item.entry.title)),
          PlaylistMark(kind: TmdbKind.tv, id: item.entry.tmdbId),
        ],
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_newSeason(next))
            Container(
              margin: const EdgeInsets.only(bottom: 4),
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: BtfColors.rose.withValues(alpha: 0.2),
                borderRadius: BorderRadius.circular(4),
              ),
              child: Text(
                next!.airedBy(now) ? 'Nouvelle saison' : 'Saison annoncée',
                style: const TextStyle(fontSize: 11, color: BtfColors.rose),
              ),
            ),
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
      onTap: () => _openWork(context, item),
      onLongPress: onLongPress,
    );
  }
}
