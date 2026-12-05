import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_common/btf_common.dart';
import 'package:btf_ui/btf_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'data.dart';
import 'poster.dart';
import 'work_screen.dart';

/// Days shown before and after today.
const calendarPast = 7;
const calendarAhead = 90;

/// The episodes of the series followed, day by day: last week, then the
/// coming three months.
final calendarProvider = FutureProvider<List<CalendarEpisode>>((ref) async {
  // Loads the descriptions of the series followed (kept, or from TMDB).
  await ref.watch(upNextProvider.future);
  final today = DateTime.now();
  return ref
      .watch(catalogStoreProvider)
      .calendar(
        today.subtract(const Duration(days: calendarPast)),
        today.add(const Duration(days: calendarAhead)),
      );
});

const _weekdays = [
  'lundi',
  'mardi',
  'mercredi',
  'jeudi',
  'vendredi',
  'samedi',
  'dimanche',
];

/// « Aujourd'hui », « Demain », « Hier », else « jeudi 10 décembre ».
String calendarDayLabel(DateTime day, DateTime now) {
  final today = DateTime(now.year, now.month, now.day);
  final d = DateTime(day.year, day.month, day.day);
  // Whole days, safe across a change of hour.
  final diff = DateTime.utc(
    d.year,
    d.month,
    d.day,
  ).difference(DateTime.utc(today.year, today.month, today.day)).inDays;
  return switch (diff) {
    0 => 'Aujourd’hui',
    1 => 'Demain',
    -1 => 'Hier',
    _ => '${_weekdays[d.weekday - 1]} ${formatDay(d, now: now)}',
  };
}

class CalendarScreen extends ConsumerWidget {
  const CalendarScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final list = ref.watch(calendarProvider);
    return list.when(
      skipLoadingOnReload: true,
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (_, _) => const _Empty('Le calendrier n’a pas pu être lu.'),
      data: (items) {
        if (items.isEmpty) {
          return const _Empty(
            'Aucun épisode de tes séries suivies cette semaine ni dans les '
            'trois mois qui viennent.',
          );
        }
        final now = DateTime.now();
        final children = <Widget>[];
        DateTime? day;
        for (final c in items) {
          if (day == null || !DateUtils.isSameDay(day, c.day)) {
            day = c.day;
            children.add(_Header(calendarDayLabel(day, now)));
          }
          children.add(_CalendarTile(c, now));
        }
        return ListView(
          padding: const EdgeInsets.only(bottom: 24),
          children: children,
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

class _CalendarTile extends ConsumerWidget {
  const _CalendarTile(this.item, this.now);

  final CalendarEpisode item;
  final DateTime now;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final e = item.episode;
    final Widget? trailing;
    if (item.watched) {
      trailing = const Tooltip(
        message: 'Vu',
        child: Icon(Icons.check_circle, color: BtfColors.rose),
      );
    } else if (e.airedBy(now)) {
      trailing = IconButton.filledTonal(
        tooltip: 'Marquer ${e.code} vu',
        icon: const Icon(Icons.check),
        onPressed: () {
          final tracker = ref.read(trackerProvider);
          tracker.markEpisodes(item.show, [e]);
          ScaffoldMessenger.of(context)
            ..hideCurrentSnackBar()
            ..showSnackBar(
              SnackBar(
                content: Text('${item.entry.title} · ${e.code} vu'),
                action: SnackBarAction(
                  label: 'Annuler',
                  onPressed: () =>
                      tracker.markEpisodes(item.show, [e], watched: false),
                ),
              ),
            );
        },
      );
    } else {
      trailing = null;
    }
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      leading: Poster(item.entry.poster, width: 44),
      title: Text(item.entry.title),
      subtitle: Text('${e.code}${e.name == null ? '' : ' · ${e.name}'}'),
      trailing: trailing,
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
