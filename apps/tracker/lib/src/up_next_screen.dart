import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_common/btf_common.dart';
import 'package:btf_ui/btf_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'data.dart';
import 'empty_state.dart';
import 'for_you_screen.dart';
import 'library_screen.dart';
import 'playlist.dart';
import 'poster.dart';
import 'stats_screen.dart';
import 'work_card.dart';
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

/// How the list is drawn.
enum UpNextView {
  list('Liste', Icons.view_agenda_outlined),
  compact('Compacte', Icons.view_headline),
  gallery('Galerie', Icons.grid_view);

  const UpNextView(this.label, this.icon);
  final String label;
  final IconData icon;
}

/// Settings of this device only: the order, the view, and the series
/// pinned on top.
const upNextViewKey = 'tracker.upNext.view';
const upNextSortKey = 'tracker.upNext.sort';
const upNextPinnedKey = 'tracker.upNext.pinned';

/// Series paused (ids), and put off until a day (`id:2026-12-15`).
const upNextPausedKey = 'tracker.upNext.paused';
const upNextPostponedKey = 'tracker.upNext.postponed';

/// `1,2,3` → {1, 2, 3}.
Set<int> readIds(String? value) => {
  for (final id in (value ?? '').split(',')) ?int.tryParse(id),
};

/// `1:2026-12-15,2:2027-01-01` → {1: 15 Dec, 2: 1 Jan}.
Map<int, DateTime> readPostponed(String? value) => {
  for (final part in (value ?? '').split(','))
    if (part.split(':') case [final id, final day]
        when int.tryParse(id) != null && DateTime.tryParse(day) != null)
      int.parse(id): DateTime.parse(day),
};

String writePostponed(Map<int, DateTime> days) => [
  for (final MapEntry(:key, :value) in days.entries)
    '$key:${value.toIso8601String().substring(0, 10)}',
].join(',');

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
    this.paused = const [],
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

  /// Paused, or put off until a day still to come.
  final List<UpNext> paused;

  /// Out and not watched yet, in every series; and their length.
  final int episodes;
  final int minutes;
}

UpNextSections arrangeUpNext(
  List<UpNext> items, {
  required DateTime now,
  UpNextSort sort = UpNextSort.recent,
  Set<int> pinned = const {},
  Set<int> paused = const {},
  Map<int, DateTime> postponed = const {},
}) {
  final today = DateTime(now.year, now.month, now.day);
  bool resting(UpNext i) =>
      paused.contains(i.entry.tmdbId) ||
      (postponed[i.entry.tmdbId]?.isAfter(today) ?? false);
  final rest = items.where(resting).toList();
  items = items.where((i) => !resting(i)).toList();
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
    paused: sorted(rest),
    episodes: episodes,
    minutes: minutes,
  );
}

/// The movies to watch: those out (newest added first), then those to
/// come, soonest first.
(List<WatchlistFilm>, List<WatchlistFilm>) arrangeFilms(
  List<WatchlistFilm> films, {
  required DateTime now,
}) {
  final today = DateTime(now.year, now.month, now.day);
  bool coming(WatchlistFilm f) => f.released?.isAfter(today) ?? false;
  return (
    [
      for (final f in films)
        if (!coming(f)) f,
    ],
    [
      for (final f in films)
        if (coming(f)) f,
    ]..sort((a, b) => a.released!.compareTo(b.released!)),
  );
}

/// « Sort le 12 mars 2027 », « Sorti en 2024 ».
String filmLine(WatchlistFilm f, DateTime now) {
  final day = f.released;
  final today = DateTime(now.year, now.month, now.day);
  if (day != null && day.isAfter(today)) {
    final days = day.difference(today).inDays;
    return days <= 1
        ? 'Sort demain'
        : 'Sort le ${formatDay(day)} · dans $days jours';
  }
  final year = day?.year ?? f.entry.year;
  return year == null ? '' : 'Sorti en $year';
}

/// The line of a series under its title: its next episode, or why none.
String upNextLine(UpNext item, DateTime now) {
  final p = item.progress;
  final next = p?.next;
  final today = DateTime(now.year, now.month, now.day);
  if (item.show == null) {
    return 'Détails indisponibles (TMDB injoignable ou sans clé).';
  }
  if (next == null) {
    return p!.finished ? 'Terminée' : 'À jour : ${p.watched} épisodes vus';
  }
  if (next.airedBy(now)) {
    return '${next.code}${next.name == null ? '' : ' · ${next.name}'}';
  }
  if (next.airDate case final day?) {
    final days = day.difference(today).inDays;
    return '${next.code} · ${days <= 1 ? 'demain' : 'dans $days jours'}'
        ' (${formatDay(day)})';
  }
  return '${next.code} : date à venir';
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

/// Out for a week at most.
bool isNewEpisode(ShowEpisode e, DateTime now) {
  final day = e.airDate;
  if (day == null || !e.airedBy(now)) return false;
  return DateTime(now.year, now.month, now.day).difference(day).inDays <= 7;
}

/// « 45 min · Sorti il y a 3 jours · Fin de saison », what is known of it.
String episodeFacts(TmdbShow show, ShowEpisode e, DateTime now) {
  final today = DateTime(now.year, now.month, now.day);
  final episodes = show.episodes;
  final at = episodes.indexWhere(
    (x) => x.season == e.season && x.number == e.number,
  );
  final lastOfSeason =
      at >= 0 &&
      (at == episodes.length - 1 || episodes[at + 1].season != e.season);
  final day = e.airDate;
  final ago = day == null || !e.airedBy(now)
      ? null
      : today.difference(day).inDays;
  return [
    if (e.runtime case final m? when m > 0) formatMinutes(m),
    switch (ago) {
      0 => 'Sorti aujourd’hui',
      1 => 'Sorti hier',
      final d? when d <= 30 => 'Sorti il y a $d jours',
      _ => null,
    },
    if (lastOfSeason && at == episodes.length - 1 && show.ended)
      'Dernier épisode de la série'
    else if (lastOfSeason)
      'Fin de saison',
  ].nonNulls.join(' · ');
}

/// A small mark: « Nouveau », « Nouvelle saison ».
class _Badge extends StatelessWidget {
  const _Badge(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(right: 6, bottom: 4),
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
    decoration: BoxDecoration(
      color: BtfColors.rose.withValues(alpha: 0.2),
      borderRadius: BorderRadius.circular(4),
    ),
    child: Text(
      text,
      style: const TextStyle(fontSize: 11, color: BtfColors.rose),
    ),
  );
}

/// Badges, facts and summary of the episode to watch next.
List<Widget> _episodeDetails(TmdbShow show, ShowEpisode next, DateTime now) {
  final facts = episodeFacts(show, next, now);
  final aired = next.airedBy(now);
  return [
    if (isNewEpisode(next, now) || _newSeason(next))
      Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Wrap(
          children: [
            if (_newSeason(next))
              _Badge(aired ? 'Nouvelle saison' : 'Saison annoncée'),
            if (isNewEpisode(next, now)) const _Badge('Nouveau'),
          ],
        ),
      ),
    if (aired && facts.isNotEmpty)
      Text(facts, style: const TextStyle(fontSize: 12, color: BtfColors.blush)),
    if (aired && next.overview != null)
      Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Text(
          next.overview!,
          maxLines: 4,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 12),
        ),
      ),
  ];
}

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
  bool _showPaused = false;
  bool _searching = false;
  String _query = '';

  /// « Dans ma playlist » only.
  bool _inPlaylist = false;

  UpNextView get _view {
    final saved = _store.setting(upNextViewKey);
    return UpNextView.values.where((v) => v.name == saved).firstOrNull ??
        UpNextView.list;
  }

  void _setView(UpNextView view) {
    _store.setSetting(upNextViewKey, view.name);
    setState(() {});
  }

  UpNextSort get _sort {
    final saved = ref.read(catalogStoreProvider).setting(upNextSortKey);
    return UpNextSort.values.where((s) => s.name == saved).firstOrNull ??
        UpNextSort.recent;
  }

  CatalogStore get _store => ref.read(catalogStoreProvider);

  Set<int> get _pinned => readIds(_store.setting(upNextPinnedKey));
  Set<int> get _paused => readIds(_store.setting(upNextPausedKey));
  Map<int, DateTime> get _postponed =>
      readPostponed(_store.setting(upNextPostponedKey));

  /// « Épinglée en haut » and the like.
  void _say(String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  void _setSort(UpNextSort sort) {
    _store.setSetting(upNextSortKey, sort.name);
    setState(() {});
  }

  void _setIds(String key, Set<int> ids) =>
      _store.setSetting(key, ids.isEmpty ? null : ids.join(','));

  void _togglePin(UpNext item) {
    final pins = _pinned;
    final id = item.entry.tmdbId;
    final pinned = !pins.remove(id);
    if (pinned) pins.add(id);
    _setIds(upNextPinnedKey, pins);
    setState(() {});
    _say(
      pinned
          ? '${item.entry.title} épinglée en haut'
          : '${item.entry.title} n’est plus épinglée',
    );
  }

  /// Paused, put off until [until], or back in the lists (both null).
  void _rest(UpNext item, {bool pause = false, DateTime? until}) {
    final id = item.entry.tmdbId;
    final paused = _paused..remove(id);
    final postponed = _postponed..remove(id);
    if (pause) paused.add(id);
    if (until != null) postponed[id] = until;
    _setIds(upNextPausedKey, paused);
    _store.setSetting(
      upNextPostponedKey,
      postponed.isEmpty ? null : writePostponed(postponed),
    );
    setState(() {});
    _say(switch ((pause, until)) {
      (true, _) => '${item.entry.title} en pause',
      (_, final day?) => '${item.entry.title} reportée au ${formatDay(day)}',
      _ => '${item.entry.title} reprise',
    });
  }

  /// Marks [episodes] watched [at] a day already chosen, else on the day
  /// asked.
  Future<void> _mark(
    UpNext item,
    List<ShowEpisode> episodes, {
    DateTime? at,
  }) async {
    final show = item.show;
    if (show == null || episodes.isEmpty) return;
    final tracker = ref.read(trackerProvider);
    if (at != null) {
      tracker.markEpisodes(show, episodes, at: at);
    } else if (!await markEpisodesAsked(context, ref, show, episodes) ||
        !mounted) {
      return;
    }
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            episodes.length == 1
                ? '${item.entry.title} · ${episodes.single.code} vu'
                : '${item.entry.title} · ${episodes.length} épisodes vus',
          ),
          action: SnackBarAction(
            label: 'Annuler',
            onPressed: () =>
                tracker.markEpisodes(show, episodes, watched: false),
          ),
        ),
      );
  }

  /// « Vu jusqu'à… »: the episodes out from the next one, to choose from.
  Future<void> _watchedUpTo(UpNext item) async {
    final show = item.show!;
    final next = item.progress!.next!;
    final now = DateTime.now();
    final from = show.episodes.indexWhere(
      (e) => e.season == next.season && e.number == next.number,
    );
    final out = [
      for (final e in show.episodes.skip(from))
        if (e.airedBy(now)) e,
    ];
    final last = await showDialog<ShowEpisode>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Vu jusqu’à'),
        children: [
          for (final e in out)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, e),
              child: Text('${e.code}${e.name == null ? '' : ' · ${e.name}'}'),
            ),
        ],
      ),
    );
    if (last != null && mounted) {
      _mark(item, _store.unwatchedUpTo(show, last));
    }
  }

  Future<void> _watchedOn(UpNext item) async {
    final next = item.progress!.next!;
    final now = DateTime.now();
    final day = await showDatePicker(
      context: context,
      helpText: '${next.code} vu le',
      initialDate: now,
      firstDate: next.airDate ?? DateTime(1950),
      lastDate: now,
    );
    if (day == null || !mounted) return;
    // Noon: the day stays the same whatever the time zone.
    _mark(item, [next], at: DateTime(day.year, day.month, day.day, 12));
  }

  Future<void> _actions(UpNext item) async {
    final id = item.entry.tmdbId;
    final pinned = _pinned.contains(id);
    final resting = _paused.contains(id) || _postponed.containsKey(id);
    final show = item.show;
    final next = item.progress?.next;
    final now = DateTime.now();
    final ready = show != null && next != null && next.airedBy(now);
    final season = ready
        ? [
            for (final e in show.episodes)
              if (e.season == next.season && e.airedBy(now)) e,
          ]
        : const <ShowEpisode>[];
    final today = DateTime(now.year, now.month, now.day);
    final chosen = await showModalBottomSheet<VoidCallback>(
      context: context,
      isScrollControlled: true,
      builder: (context) {
        Widget action(IconData icon, String label, VoidCallback run) =>
            ListTile(
              leading: Icon(icon),
              title: Text(label),
              onTap: () => Navigator.pop(context, run),
            );
        return SafeArea(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ListTile(
                  title: Text(
                    item.entry.title,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                action(
                  pinned ? Icons.push_pin : Icons.push_pin_outlined,
                  pinned ? 'Ne plus épingler' : 'Épingler en haut',
                  () => _togglePin(item),
                ),
                action(
                  Icons.star_border,
                  'Noter',
                  () => rateWork(this.context, ref, TmdbKind.tv, id),
                ),
                if (ready) ...[
                  action(Icons.tv, 'Lire ${next.code} sur la TV', () {
                    ref.read(trackerProvider).playOnTv(show, next);
                    _say(
                      'Envoyé : By The Fire TV le proposera à son '
                      'ouverture (ou d’ici 10 minutes).',
                    );
                  }),
                  action(
                    Icons.playlist_add_check,
                    'Vu jusqu’à…',
                    () => _watchedUpTo(item),
                  ),
                  action(
                    Icons.done_all,
                    'Toute la saison ${next.season} vue',
                    () => _mark(item, _store.unwatchedUpTo(show, season.last)),
                  ),
                  action(
                    Icons.event,
                    '${next.code} vu à une autre date…',
                    () => _watchedOn(item),
                  ),
                ],
                if (resting)
                  action(Icons.play_arrow, 'Reprendre', () => _rest(item))
                else ...[
                  action(
                    Icons.pause,
                    'Mettre en pause',
                    () => _rest(item, pause: true),
                  ),
                  action(
                    Icons.snooze,
                    'Reporter à demain',
                    () =>
                        _rest(item, until: today.add(const Duration(days: 1))),
                  ),
                  action(
                    Icons.next_week_outlined,
                    'Reporter d’une semaine',
                    () =>
                        _rest(item, until: today.add(const Duration(days: 7))),
                  ),
                ],
                action(Icons.stop_circle_outlined, 'Arrêter la série', () {
                  ref
                      .read(trackerProvider)
                      .put(
                        TmdbKind.tv,
                        id,
                        title: item.entry.title,
                        status: LibraryStatus.stopped,
                      );
                  _say('${item.entry.title} arrêtée');
                }),
              ],
            ),
          ),
        );
      },
    );
    if (chosen != null && mounted) chosen();
  }

  @override
  Widget build(BuildContext context) {
    final list = ref.watch(upNextProvider);
    final films = ref.watch(watchlistFilmsProvider).value ?? const [];
    final body = list.when(
      loading: () => const SkeletonList(),
      error: (_, _) => const EmptyState(
        icon: Icons.cloud_off,
        title: 'La liste n’a pas pu être lue.',
        text: 'Tire vers le bas pour réessayer.',
      ),
      data: (all) {
        if (all.isEmpty && films.isEmpty) {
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
        final now = DateTime.now();
        final available = ref.watch(availabilityProvider);
        final inPlaylist = _inPlaylist && available.isNotEmpty;
        bool shown(LibraryEntry e) =>
            libraryMatches(e, _query) &&
            (!inPlaylist || available.containsKey((e.kind, e.tmdbId)));
        final items = [
          for (final i in all)
            if (shown(i.entry)) i,
        ];
        final (out, soon) = arrangeFilms([
          for (final f in films)
            if (shown(f.entry)) f,
        ], now: now);
        final s = arrangeUpNext(
          items,
          now: now,
          sort: _sort,
          pinned: _pinned,
          paused: _paused,
          postponed: _postponed,
        );
        final view = _view;
        Widget tile(UpNext i, {DateTime? until}) => _Swipe(
          i,
          onLeft: () => _actions(i),
          child: view == UpNextView.compact
              ? _CompactTile(i, onLongPress: () => _actions(i))
              : _UpNextTile(
                  i,
                  pinned: s.pinned.contains(i),
                  until: until,
                  onLongPress: () => _actions(i),
                ),
        );
        List<Widget> series(List<UpNext> list, {bool resting = false}) =>
            view == UpNextView.gallery
            ? [
                _Gallery([
                  for (final i in list)
                    _GalleryCard(
                      poster: i.entry.poster,
                      title: i.entry.title,
                      line: i.progress?.next?.code ?? '',
                      onTap: () => _openWork(context, i),
                      onLongPress: () => _actions(i),
                    ),
                ]),
              ]
            : [
                for (final i in list)
                  tile(i, until: resting ? _postponed[i.entry.tmdbId] : null),
              ];
        List<Widget> movies(List<WatchlistFilm> list) =>
            view == UpNextView.gallery
            ? [
                _Gallery([
                  for (final f in list)
                    _GalleryCard(
                      poster: f.entry.poster,
                      title: f.entry.title,
                      line: filmLine(f, now),
                      onTap: () => _openFilm(context, f.entry),
                    ),
                ]),
              ]
            : [
                for (final f in list)
                  _FilmTile(f, compact: view == UpNextView.compact),
              ];
        final upToDate = s.waiting.length + s.finished.length;
        Widget fold(String label, bool open, VoidCallback toggle) => ListTile(
          title: Text(
            label,
            style: Theme.of(context).textTheme.titleMedium
                ?.copyWith(color: BtfColors.rose),
          ),
          trailing: Icon(open ? Icons.expand_less : Icons.expand_more),
          onTap: () => setState(toggle),
        );
        return ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            _Summary(
              sections: s,
              sort: _sort,
              onSort: _setSort,
              view: view,
              onView: _setView,
              searching: _searching,
              onSearch: () => setState(() {
                _searching = !_searching;
                if (!_searching) _query = '';
              }),
              inPlaylist: available.isEmpty ? null : _inPlaylist,
              onPlaylist: () => setState(() => _inPlaylist = !_inPlaylist),
            ),
            if (_searching)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                child: TextField(
                  autofocus: true,
                  decoration: const InputDecoration(
                    hintText: 'Chercher dans la liste',
                    prefixIcon: Icon(Icons.search),
                  ),
                  onChanged: (q) => setState(() => _query = q),
                ),
              ),
            if (s.resume case final r? when view != UpNextView.compact)
              _Swipe(
                r,
                onLeft: () => _actions(r),
                child: _ResumeCard(r, onLongPress: () => _actions(r)),
              ),
            if (s.resume case final r? when view == UpNextView.compact) ...[
              const _Header('Continuer'),
              tile(r),
            ],
            if (s.pinned.isNotEmpty) ...[
              const _Header('Épinglées'),
              ...series(s.pinned),
            ],
            if (s.oneLeft.isNotEmpty) ...[
              const _Header('Un épisode à voir'),
              ...series(s.oneLeft),
            ],
            if (s.behind.isNotEmpty) ...[
              const _Header('En retard'),
              ...series(s.behind),
            ],
            if (s.dormant.isNotEmpty) ...[
              const _Header('Pas vue depuis longtemps'),
              ...series(s.dormant),
            ],
            if (s.coming.isNotEmpty) ...[
              const _Header('Bientôt'),
              for (final (label, group) in s.coming) ...[
                _SubHeader(label),
                ...series(group),
              ],
            ],
            if (out.isNotEmpty || soon.isNotEmpty) ...[
              const _Header('Films à voir'),
              if (out.isNotEmpty) ...[
                const _SubHeader('Sortis'),
                ...movies(out),
              ],
              if (soon.isNotEmpty) ...[
                const _SubHeader('À venir'),
                ...movies(soon),
              ],
            ],
            if (upToDate > 0) ...[
              fold(
                'À jour ($upToDate)',
                _showUpToDate,
                () => _showUpToDate = !_showUpToDate,
              ),
              if (_showUpToDate) ...[
                if (s.waiting.isNotEmpty) ...[
                  const _SubHeader('En attente de la suite'),
                  ...series(s.waiting),
                ],
                if (s.finished.isNotEmpty) ...[
                  const _SubHeader('Terminées'),
                  ...series(s.finished),
                ],
              ],
            ],
            if (s.paused.isNotEmpty) ...[
              fold(
                'En pause (${s.paused.length})',
                _showPaused,
                () => _showPaused = !_showPaused,
              ),
              if (_showPaused) ...series(s.paused, resting: true),
            ],
            if (_query.isNotEmpty &&
                items.isEmpty &&
                out.isEmpty &&
                soon.isEmpty)
              Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  'Rien pour « $_query » ici.',
                  textAlign: TextAlign.center,
                ),
              ),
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

/// « 12 épisodes à voir · 9 h », and the tools of the list: search, the
/// playlist filter, the view and the order.
class _Summary extends StatelessWidget {
  const _Summary({
    required this.sections,
    required this.sort,
    required this.onSort,
    required this.view,
    required this.onView,
    required this.searching,
    required this.onSearch,
    required this.inPlaylist,
    required this.onPlaylist,
  });

  final UpNextSections sections;
  final UpNextSort sort;
  final ValueChanged<UpNextSort> onSort;
  final UpNextView view;
  final ValueChanged<UpNextView> onView;
  final bool searching;
  final VoidCallback onSearch;

  /// Null when no playlist says what it has.
  final bool? inPlaylist;
  final VoidCallback onPlaylist;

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
          IconButton(
            tooltip: searching ? 'Fermer la recherche' : 'Chercher',
            icon: Icon(searching ? Icons.search_off : Icons.search),
            onPressed: onSearch,
          ),
          if (inPlaylist case final on?)
            IconButton(
              tooltip: on ? 'Tout afficher' : 'Dans ma playlist seulement',
              isSelected: on,
              icon: const Icon(Icons.live_tv_outlined),
              selectedIcon: const Icon(Icons.live_tv, color: BtfColors.rose),
              onPressed: onPlaylist,
            ),
          PopupMenuButton<UpNextView>(
            tooltip: 'Affichage : ${view.label}',
            icon: Icon(view.icon),
            initialValue: view,
            onSelected: onView,
            itemBuilder: (_) => [
              for (final v in UpNextView.values)
                CheckedPopupMenuItem(
                  value: v,
                  checked: v == view,
                  child: Text(v.label),
                ),
            ],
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

/// « Cette semaine : 6 épisodes · 1 film · 5 h », to the statistics.
class _WeekLine extends StatelessWidget {
  const _WeekLine(this.week);

  final TrackerStats week;

  @override
  Widget build(BuildContext context) {
    final e = week.episodes, m = week.movies;
    final text = [
      if (e > 0) '$e épisode${e > 1 ? 's' : ''}',
      if (m > 0) '$m film${m > 1 ? 's' : ''}',
      formatDuration(week.minutes),
    ].join(' · ');
    return ListTile(
      dense: true,
      leading: const Icon(Icons.insights),
      title: Text('Cette semaine : $text'),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => Navigator.of(context)
          .push(MaterialPageRoute<void>(builder: (_) => const StatsScreen())),
    );
  }
}

/// Posters side by side.
class _Gallery extends StatelessWidget {
  const _Gallery(this.cards);

  final List<Widget> cards;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
    child: Wrap(spacing: 12, runSpacing: 12, children: cards),
  );
}

class _GalleryCard extends StatelessWidget {
  const _GalleryCard({
    required this.poster,
    required this.title,
    required this.line,
    required this.onTap,
    this.onLongPress,
  });

  final String? poster;
  final String title;
  final String line;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 100,
    child: MoreActions(
      onActions: onLongPress,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        borderRadius: BorderRadius.circular(6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Poster(poster, width: 100),
            const SizedBox(height: 4),
            Text(title, maxLines: 2, overflow: TextOverflow.ellipsis),
            if (line.isNotEmpty)
              Text(
                line,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12, color: BtfColors.blush),
              ),
          ],
        ),
      ),
    ),
  );
}

/// One line per series: its title, its next episode, the check.
class _CompactTile extends ConsumerWidget {
  const _CompactTile(this.item, {required this.onLongPress});

  final UpNext item;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final next = item.progress?.next;
    final now = DateTime.now();
    return ListTile(
      dense: true,
      visualDensity: VisualDensity.compact,
      title: Text(
        item.entry.title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(
        upNextLine(item, now),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: item.show != null && next != null && next.airedBy(now)
          ? IconButton(
              tooltip: 'Marquer ${next.code} vu',
              icon: const Icon(Icons.check_circle_outline),
              onPressed: () => markNextWatched(context, ref, item),
            )
          : null,
      onTap: () => _openWork(context, item),
      onLongPress: onLongPress,
    );
  }
}

/// A movie of « À voir »: out, or when.
class _FilmTile extends StatelessWidget {
  const _FilmTile(this.film, {this.compact = false});

  final WatchlistFilm film;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final line = filmLine(film, DateTime.now());
    return ListTile(
      dense: compact,
      visualDensity: compact ? VisualDensity.compact : null,
      leading: compact ? null : Poster(film.entry.poster, width: 44),
      title: Row(
        children: [
          Expanded(child: Text(film.entry.title)),
          PlaylistMark(
            kind: TmdbKind.movie,
            id: film.entry.tmdbId,
            languages: true,
          ),
        ],
      ),
      subtitle: line.isEmpty ? null : Text(line),
      onTap: () => _openFilm(context, film.entry),
    );
  }
}

void _openFilm(BuildContext context, LibraryEntry e) =>
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            WorkScreen(kind: TmdbKind.movie, id: e.tmdbId, title: e.title),
      ),
    );

/// The episode before [next], to be reminded of after three weeks without
/// the series ([lastWatched]); null sooner, or without its summary.
ShowEpisode? previouslyOn(
  TmdbShow show,
  ShowEpisode next,
  DateTime? lastWatched,
  DateTime now,
) {
  if (lastWatched == null ||
      now.difference(lastWatched) < const Duration(days: 21)) {
    return null;
  }
  final episodes = show.episodes;
  final i = episodes.indexWhere(
    (e) => e.season == next.season && e.number == next.number,
  );
  if (i < 1) return null;
  final before = episodes[i - 1];
  return before.overview?.isNotEmpty ?? false ? before : null;
}

/// The series watched last, in large: one tap to go on.
class _ResumeCard extends ConsumerWidget {
  const _ResumeCard(this.item, {this.onLongPress});

  final UpNext item;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = item.progress!;
    final next = p.next!;
    final show = item.show;
    final still = next.stillUrl;
    // On a wide window, the picture above would push the title off screen.
    final wide = MediaQuery.sizeOf(context).width >= 600;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Card(
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => _openWork(context, item),
          onLongPress: onLongPress,
          child: Flex(
            direction: wide ? Axis.horizontal : Axis.vertical,
            crossAxisAlignment: wide
                ? CrossAxisAlignment.start
                : CrossAxisAlignment.stretch,
            children: [
              if (still != null)
                SizedBox(
                  width: wide ? 300 : null,
                  child: AspectRatio(
                    aspectRatio: 16 / 9,
                    child: Image.network(
                      still,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) =>
                          const ColoredBox(color: BtfColors.dusk),
                    ),
                  ),
                ),
              Expanded(
                flex: wide ? 1 : 0,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (still == null) ...[
                        Poster(item.entry.poster, width: 72),
                        const SizedBox(width: 16),
                      ],
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Continuer',
                              style: TextStyle(
                                color: BtfColors.rose,
                                fontSize: 12,
                              ),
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
                            if (show != null)
                              ..._episodeDetails(show, next, DateTime.now()),
                            if (show != null)
                              if (previouslyOn(
                                    show,
                                    next,
                                    item.lastWatched,
                                    DateTime.now(),
                                  )
                                  case final before?)
                                Padding(
                                  padding: const EdgeInsets.only(top: 6),
                                  child: Text(
                                    'Précédemment, ${before.code} : '
                                    '${before.overview}',
                                    maxLines: 4,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 13),
                                  ),
                                ),
                            if (p.toWatch > 1)
                              Text(
                                'Encore ${p.toWatch} épisodes'
                                '${p.minutesToWatch > 0 ? ' · ${formatMinutes(p.minutesToWatch)}' : ''}',
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: BtfColors.blush,
                                ),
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
            ],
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
/// way back), as the check button does; to the left, its actions.
class _Swipe extends ConsumerWidget {
  const _Swipe(this.item, {required this.onLeft, required this.child});

  final UpNext item;
  final VoidCallback onLeft;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final show = item.show;
    final next = item.progress?.next;
    final markable =
        show != null && next != null && next.airedBy(DateTime.now());
    return Dismissible(
      key: ValueKey('swipe ${item.entry.tmdbId} ${next?.code}'),
      direction: markable
          ? DismissDirection.horizontal
          : DismissDirection.endToStart,
      background: Container(
        color: BtfColors.rose.withValues(alpha: 0.25),
        alignment: Alignment.centerLeft,
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Row(
          children: [
            const Icon(Icons.check, color: BtfColors.rose),
            const SizedBox(width: 12),
            if (next != null) Text('${next.code} vu'),
          ],
        ),
      ),
      secondaryBackground: Container(
        color: BtfColors.dusk,
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: const Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            Text('Pause, reporter, arrêter'),
            SizedBox(width: 12),
            Icon(Icons.more_horiz),
          ],
        ),
      ),
      // The tile stays: it moves on to the following episode.
      confirmDismiss: (direction) async {
        if (direction == DismissDirection.startToEnd) {
          markNextWatched(context, ref, item);
        } else {
          onLeft();
        }
        return false;
      },
      child: MoreActions(onActions: onLeft, child: child),
    );
  }
}

/// Marks the next episode of [item] watched, on the day asked, with
/// « Annuler ».
Future<void> markNextWatched(
  BuildContext context,
  WidgetRef ref,
  UpNext item,
) async {
  final show = item.show;
  final next = item.progress?.next;
  if (show == null || next == null) return;
  final messenger = ScaffoldMessenger.of(context);
  if (!await markEpisodesAsked(context, ref, show, [next])) return;
  final tracker = ref.read(trackerProvider);
  messenger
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

/// « Accueil »: the week, the series to go on with, what comes soon, what
/// to start. The whole list is in « À suivre ».
class TrackerAccueil extends ConsumerWidget {
  const TrackerAccueil({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final store = ref.watch(catalogStoreProvider);
    final all = ref.watch(upNextProvider).value ?? const <UpNext>[];
    final films = ref.watch(watchlistFilmsProvider).value ?? const [];
    final now = DateTime.now();
    final s = arrangeUpNext(
      all,
      now: now,
      sort: UpNextSort.recent,
      pinned: const {},
      paused: readIds(store.setting(upNextPausedKey)),
      postponed: readPostponed(store.setting(upNextPostponedKey)),
    );
    final (out, _) = arrangeFilms(films, now: now);
    final monday = DateTime(
      now.year,
      now.month,
      now.day,
    ).subtract(Duration(days: now.weekday - 1));
    final week = store.trackerStats(now: now, since: monday);
    final advice = ref.watch(forYouProvider(TmdbKind.tv)).value;
    final (adviceTitle, adviceWorks) = switch (advice) {
      ForYou(because: [(final liked, final works), ...]) => (
        'Parce que tu as aimé $liked',
        works,
      ),
      ForYou(:final trending) => ('Tendances de la semaine', trending),
      null => ('', const <TmdbCandidate>[]),
    };
    final suggestions = freshWorks(store, TmdbKind.tv, adviceWorks);
    final soon = [for (final (_, group) in s.coming) ...group].take(6).toList();
    if (s.resume == null &&
        soon.isEmpty &&
        out.isEmpty &&
        suggestions.isEmpty) {
      if (ref.watch(upNextProvider).isLoading ||
          ref.watch(watchlistFilmsProvider).isLoading) {
        return const SkeletonList();
      }
      return EmptyState(
        icon: Icons.live_tv,
        title: 'Rien à suivre pour l’instant.',
        text: 'Cherche une série ou un film pour commencer.',
        action: (
          'Rechercher',
          () => ref.read(trackerTabProvider.notifier).show(TrackerTab.search),
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: ref.read(trackerProvider).refresh,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          if (week.episodes + week.movies > 0) _WeekLine(week),
          if (s.resume case final r?) _ResumeCard(r),
          if (soon.isNotEmpty) ...[
            const _Header('Bientôt'),
            _Gallery([
              for (final i in soon)
                _GalleryCard(
                  poster: i.entry.poster,
                  title: i.entry.title,
                  line: i.progress?.next?.code ?? '',
                  onTap: () => _openWork(context, i),
                ),
            ]),
          ],
          if (out.isNotEmpty) ...[
            const _Header('Films à voir'),
            _Gallery([
              for (final f in out.take(6))
                _GalleryCard(
                  poster: f.entry.poster,
                  title: f.entry.title,
                  line: filmLine(f, now),
                  onTap: () => _openFilm(context, f.entry),
                ),
            ]),
          ],
          if (suggestions.isNotEmpty)
            WorkRow(title: adviceTitle, kind: TmdbKind.tv, works: suggestions),
        ],
      ),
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
  const _UpNextTile(
    this.item, {
    this.pinned = false,
    this.until,
    this.onLongPress,
  });

  final UpNext item;
  final bool pinned;

  /// Put off until this day.
  final DateTime? until;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = item.progress;
    final next = p?.next;
    final show = item.show;
    final now = DateTime.now();
    final line = upNextLine(item, now);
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
          PlaylistMark(
            kind: TmdbKind.tv,
            id: item.entry.tmdbId,
            languages: true,
          ),
        ],
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(line),
          if (until case final day?)
            Text(
              'Reportée au ${formatDay(day)}',
              style: const TextStyle(fontSize: 12, color: BtfColors.blush),
            ),
          if (show != null && next != null) ..._episodeDetails(show, next, now),
          if (p != null && p.total > 0) ...[
            const SizedBox(height: 6),
            LinearProgressIndicator(
              value: p.watched / p.total,
              color: BtfColors.rose,
              backgroundColor: BtfColors.dusk,
            ),
            const SizedBox(height: 2),
            Text(
              [
                '${p.watched}/${p.total}',
                if (left > 1) 'encore $left',
                if (left > 1 && p.minutesToWatch > 0)
                  formatMinutes(p.minutesToWatch),
              ].join(' · '),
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
