import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_common/btf_common.dart';
import 'package:btf_ui/btf_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import 'data.dart';
import 'playlist.dart';
import 'person_screen.dart';
import 'poster.dart';
import 'work_card.dart';

void openWork(
  BuildContext context,
  TmdbKind kind,
  int id,
  String title, {
  TmdbCandidate? candidate,
}) => Navigator.of(context).push(
  MaterialPageRoute<void>(
    builder: (_) =>
        WorkScreen(kind: kind, id: id, title: title, candidate: candidate),
  ),
);

/// A series or a movie: its place in the library, its note, and for a
/// series every season and episode to mark.
class WorkScreen extends ConsumerWidget {
  const WorkScreen({
    super.key,
    required this.kind,
    required this.id,
    required this.title,
    this.candidate,
  });

  final TmdbKind kind;
  final int id;
  final String title;

  /// What the search found, shown while the details load.
  final TmdbCandidate? candidate;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(userDataRevisionProvider);
    final store = ref.watch(catalogStoreProvider);
    final entry = store.libraryEntry(kind, id);
    final favorite = store.isTrackerFavorite(kind, id);
    // TMDB's title, in the app's language, once read: the one passed may
    // come from an import in another language.
    final tmdbTitle = kind == TmdbKind.tv
        ? ref.watch(showProvider(id)).value?.title
        : ref.watch(movieProvider(id)).value?.title;
    final bar = AppBar(
      title: Text(tmdbTitle ?? title),
      actions: [
        IconButton(
          tooltip: favorite ? 'Retirer des favoris' : 'Ajouter aux favoris',
          icon: Icon(
            favorite ? Icons.favorite : Icons.favorite_border,
            color: favorite ? BtfColors.rose : null,
          ),
          onPressed: () => ref
              .read(trackerProvider)
              .setFavorite(kind, id, entry?.title ?? title, !favorite),
        ),
      ],
    );
    return kind == TmdbKind.tv
        ? _Series(bar: bar, id: id, entry: entry, candidate: candidate)
        : _Movie(bar: bar, id: id, entry: entry, candidate: candidate);
  }
}

/// Poster, titles, facts, summary, trailer and cast.
class _Header extends ConsumerWidget {
  const _Header({
    required this.kind,
    required this.id,
    required this.title,
    this.original,
    this.year,
    this.poster,
    this.overview,
    this.extra,
    this.more = const [],
  });

  final TmdbKind kind;
  final int id;
  final String title;
  final String? original;
  final int? year;
  final String? poster;
  final String? overview;
  final String? extra;

  /// Facts added after TMDB's (seasons, episodes, time left).
  final List<String> more;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final sheet = ref.watch(sheetProvider((kind, id))).value;
    final facts = [
      if (kind == TmdbKind.movie)
        if (sheet?.released case final d?) 'Sortie le ${formatDay(d)}',
      ...?sheet?.genres.take(3),
      if (sheet?.runtime case final m?)
        kind == TmdbKind.tv ? '$m min par épisode' : formatMinutes(m),
      ...?sheet?.networks.take(2),
      ...more,
      if (sheet?.certification case final c? when c.isNotEmpty) _age(c),
    ].join(' · ');
    const blush = TextStyle(color: BtfColors.blush);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _titleRow(text, [
                if (facts.isNotEmpty) Text(facts, style: blush),
                if (sheet?.voteAverage case final avg?)
                  Text(
                    'TMDB ★ ${avg.toStringAsFixed(1).replaceAll('.', ',')}'
                    ' · ${_thousands(sheet!.voteCount!)} votes',
                    style: blush,
                  ),
              ]),
              if (sheet != null && sheet.makers.isNotEmpty)
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      kind == TmdbKind.movie ? 'Réalisation :' : 'Création :',
                      style: blush,
                    ),
                    for (final m in sheet.makers.take(3))
                      TextButton(
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                        ),
                        onPressed: m.id == null
                            ? null
                            : () => Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) =>
                                      PersonScreen(id: m.id!, name: m.name),
                                ),
                              ),
                        child: Text(m.name),
                      ),
                  ],
                ),
              if (overview != null) ...[
                const SizedBox(height: 12),
                _Overview(overview!),
              ],
              if (sheet?.trailerUrl case final url?)
                TextButton.icon(
                  style: TextButton.styleFrom(padding: EdgeInsets.zero),
                  icon: const Icon(Icons.play_circle_outline),
                  label: const Text('Bande-annonce'),
                  onPressed: () =>
                      launchUrl(url, mode: LaunchMode.externalApplication),
                ),
            ],
          ),
        ),
        if (sheet != null && sheet.cast.isNotEmpty) _Cast(sheet.cast),
      ],
    );
  }

  Widget _titleRow(TextTheme text, List<Widget> facts) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Poster(poster, width: 110),
      const SizedBox(width: 16),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: text.titleLarge),
            if (original != null && original != title)
              Text(original!, style: text.bodySmall),
            const SizedBox(height: 4),
            Text(
              [?year?.toString(), ?extra].join(' · '),
              style: const TextStyle(color: BtfColors.blush),
            ),
            for (final fact in facts) ...[const SizedBox(height: 4), fact],
          ],
        ),
      ),
    ],
  );
}

/// The main actors, side by side.
class _Cast extends StatelessWidget {
  const _Cast(this.cast);

  final List<TmdbCastMember> cast;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      SectionTitle(
        'Distribution',
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      ),
      SizedBox(
        height: 100 + 50 * MediaQuery.textScalerOf(context).scale(1),
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          itemCount: cast.length,
          separatorBuilder: (_, _) => const SizedBox(width: 12),
          itemBuilder: (context, i) {
            final c = cast[i];
            return InkWell(
              borderRadius: BorderRadius.circular(6),
              onTap: c.id == null
                  ? null
                  : () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => PersonScreen(id: c.id!, name: c.name),
                      ),
                    ),
              child: SizedBox(
                width: 80,
                child: Column(
                  children: [
                    PersonAvatar(
                      c.photo == null
                          ? null
                          : 'https://image.tmdb.org/t/p/w185${c.photo}',
                      radius: 34,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      c.name,
                      maxLines: 2,
                      textAlign: TextAlign.center,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12),
                    ),
                    if (c.character != null)
                      Text(
                        c.character!,
                        maxLines: 1,
                        textAlign: TextAlign.center,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 11,
                          color: BtfColors.blush,
                        ),
                      ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
      const SizedBox(height: 8),
    ],
  );
}

/// The summary on four lines, whole once touched.
class _Overview extends StatefulWidget {
  const _Overview(this.text);

  final String text;

  @override
  State<_Overview> createState() => _OverviewState();
}

class _OverviewState extends State<_Overview> {
  static const _lines = 4;
  bool _whole = false;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final painter = TextPainter(
        text: TextSpan(
          text: widget.text,
          style: DefaultTextStyle.of(context).style,
        ),
        maxLines: _lines,
        textDirection: TextDirection.ltr,
        textScaler: MediaQuery.textScalerOf(context),
      )..layout(maxWidth: box.maxWidth);
      final long = painter.didExceedMaxLines;
      painter.dispose();
      if (!long) return Text(widget.text);
      void toggle() => setState(() => _whole = !_whole);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          GestureDetector(
            onTap: toggle,
            child: Text(
              widget.text,
              maxLines: _whole ? null : _lines,
              overflow: _whole ? null : TextOverflow.ellipsis,
            ),
          ),
          TextButton(
            style: TextButton.styleFrom(padding: EdgeInsets.zero),
            onPressed: toggle,
            child: Text(_whole ? 'Réduire' : 'Lire la suite'),
          ),
        ],
      );
    },
  );
}

/// The actions of a sheet, at the bottom: under the thumb.
class _ActionBar extends StatelessWidget {
  const _ActionBar(this.actions);

  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => Material(
    color: BtfColors.dusk,
    child: SafeArea(
      top: false,
      child: MediaQuery.withClampedTextScaling(
        maxScaleFactor: 1.3,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [for (final a in actions) Expanded(child: a)],
        ),
      ),
    ),
  );
}

/// An icon and its name, like the tabs of the first screen.
class _BarAction extends StatelessWidget {
  const _BarAction(this.icon, this.label, this.onTap, {this.selected = false});

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool selected;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: selected,
    child: InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              decoration: BoxDecoration(
                color: selected ? BtfColors.violet : null,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(
                icon,
                color: selected ? Colors.white : BtfColors.blush,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              label,
              maxLines: 2,
              textAlign: TextAlign.center,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                height: 1.2,
                color: selected ? Colors.white : BtfColors.blush,
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

/// The user's rating out of 10.
class _RatingAction extends ConsumerWidget {
  const _RatingAction({required this.kind, required this.id});

  final TmdbKind kind;
  final int id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(userDataRevisionProvider);
    final rating = ref.watch(catalogStoreProvider).rating(kind, id);
    return _BarAction(
      rating == null ? Icons.star_border : Icons.star,
      rating == null ? 'Noter' : 'Ma note : $rating/10',
      () => rateWork(context, ref, kind, id),
      selected: rating != null,
    );
  }
}

/// Asks for a rating out of 10, from the sheet or a poster held down.
Future<void> rateWork(
  BuildContext context,
  WidgetRef ref,
  TmdbKind kind,
  int id,
) async {
  final rating = ref.read(catalogStoreProvider).rating(kind, id);
  final messenger = ScaffoldMessenger.of(context);
  final chosen = await askRating(context, rating);
  if (chosen == null) return;
  // 0: « Retirer la note ».
  final tracker = ref.read(trackerProvider)
    ..rate(kind, id, chosen == 0 ? null : chosen);
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(chosen == 0 ? 'Note retirée' : 'Noté $chosen/10'),
        action: SnackBarAction(
          label: 'Annuler',
          onPressed: () => tracker.rate(kind, id, rating),
        ),
      ),
    );
}

/// The day something was watched: on its release day, or [at] (null: now).
typedef WatchDay = ({bool onRelease, DateTime? at});

/// « Vu quand ? », asked each time something is marked watched: today, the
/// day it came out ([released], the earliest one for several episodes), or
/// another day. Not asked for what came out today or has no date. Null when
/// cancelled.
Future<WatchDay?> askWatchDay(
  BuildContext context, {
  DateTime? released,
  bool episodes = false,
  bool several = false,
}) async {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  if (released == null || !released.isBefore(today)) {
    return (onRelease: false, at: null);
  }
  final releaseLabel = several
      ? 'À leur date de diffusion'
      : episodes
      ? 'À sa date de diffusion (${formatDay(released)})'
      : 'À sa date de sortie (${formatDay(released)})';
  final choice = await showDialog<int>(
    context: context,
    builder: (context) => SimpleDialog(
      title: const Text('Vu quand ?'),
      children: [
        for (final (i, label) in [
          (0, 'Aujourd’hui'),
          (1, releaseLabel),
          (2, 'Un autre jour…'),
        ])
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, i),
            child: Text(label),
          ),
      ],
    ),
  );
  switch (choice) {
    case 0:
      return (onRelease: false, at: null);
    case 1:
      return (onRelease: true, at: null);
    case 2 when context.mounted:
      final day = await showDatePicker(
        context: context,
        helpText: 'Vu le',
        initialDate: today,
        firstDate: released,
        lastDate: now,
      );
      // Noon: the day stays the same whatever the time zone.
      return day == null
          ? null
          : (onRelease: false, at: DateTime(day.year, day.month, day.day, 12));
    default:
      return null;
  }
}

/// Marks [episodes] watched on the day asked; false when cancelled.
Future<bool> markEpisodesAsked(
  BuildContext context,
  WidgetRef ref,
  TmdbShow show,
  List<ShowEpisode> episodes,
) async {
  if (episodes.isEmpty) return false;
  final dates = [for (final e in episodes) ?e.airDate]..sort();
  final day = await askWatchDay(
    context,
    released: dates.firstOrNull,
    episodes: true,
    several: episodes.length > 1,
  );
  if (day == null) return false;
  ref
      .read(trackerProvider)
      .markEpisodes(show, episodes, at: day.at, onRelease: day.onRelease);
  return true;
}

/// [markEpisodesAsked], then says how many, with « Annuler ».
Future<void> _markSeveral(
  BuildContext context,
  WidgetRef ref,
  TmdbShow show,
  List<ShowEpisode> episodes,
) async {
  final tracker = ref.read(trackerProvider);
  final messenger = ScaffoldMessenger.of(context);
  if (episodes.isNotEmpty &&
      !await markEpisodesAsked(context, ref, show, episodes)) {
    return;
  }
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(
          episodes.length == 1
              ? '1 épisode marqué vu'
              : '${episodes.length} épisodes marqués vus',
        ),
        action: episodes.isEmpty
            ? null
            : SnackBarAction(
                label: 'Annuler',
                onPressed: () =>
                    tracker.markEpisodes(show, episodes, watched: false),
              ),
      ),
    );
}

/// Removes a work and its history; asks first when it was [seen], since
/// that cannot be undone.
Future<void> _remove(
  BuildContext context,
  Tracker tracker,
  TmdbKind kind,
  int id, {
  required bool seen,
}) async {
  if (seen) {
    final sure = await confirm(
      context,
      title: kind == TmdbKind.tv
          ? 'Retirer cette série ?'
          : 'Retirer ce film ?',
      text:
          'Son historique de visionnage sera supprimé sur tous tes appareils.',
      action: 'Retirer',
      careful: true,
    );
    if (!sure) return;
  }
  tracker.remove(kind, id);
}

class _Series extends ConsumerWidget {
  const _Series({
    required this.bar,
    required this.id,
    this.entry,
    this.candidate,
  });

  final PreferredSizeWidget bar;
  final int id;
  final LibraryEntry? entry;
  final TmdbCandidate? candidate;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final store = ref.watch(catalogStoreProvider);
    final async = ref.watch(showProvider(id));
    final show = async.value;
    final tracker = ref.read(trackerProvider);
    final watched = store.watchedEpisodes(id);
    bool seen(ShowEpisode e) =>
        watched.contains(WatchTarget.episode(id, e.season, e.number));
    final progress = show == null ? null : store.showProgress(show);
    final now = DateTime.now();
    // Watched again: the next one is the first seen fewer times.
    final round = store.rewatchRound(id);
    final rewatchNext = show == null || round == null
        ? null
        : store.rewatchNext(show, round, now);

    void put(LibraryStatus status) => tracker.put(
      TmdbKind.tv,
      id,
      status: status,
      title: show?.title ?? candidate?.title ?? entry?.title ?? '',
      originalTitle: show?.originalTitle ?? candidate?.originalTitle,
      year: show?.year ?? candidate?.year,
      poster: show?.poster ?? candidate?.poster,
    );

    final seasons = [
      ...?show?.seasons.where((s) => !s.isSpecials),
      ...?show?.seasons.where((s) => s.isSpecials),
    ];
    final finished = progress?.finished ?? false;
    final page = CustomScrollView(
      slivers: [
        SliverList.list(
          children: [
            _Header(
              kind: TmdbKind.tv,
              id: id,
              title: show?.title ?? candidate?.title ?? entry?.title ?? '',
              original: show?.originalTitle ?? candidate?.originalTitle,
              year: show?.year ?? candidate?.year,
              poster: show?.poster ?? candidate?.poster ?? entry?.poster,
              overview: show?.overview ?? candidate?.overview,
              extra: progress == null
                  ? null
                  : round != null
                  ? 'Revue pour la ${round}e fois'
                  : progress.finished
                  ? 'Terminée'
                  : '${progress.watched}/${progress.total} épisodes vus'
                        '${show!.ended ? ' · série finie' : ''}',
              more: [
                if (show != null) ...[
                  switch (show.seasons.where((s) => !s.isSpecials).length) {
                    1 => '1 saison',
                    final n => '$n saisons',
                  },
                  '${show.episodes.length} épisodes',
                ],
                if (progress != null &&
                    progress.minutesToWatch > 0 &&
                    round == null)
                  'reste ${formatMinutes(progress.minutesToWatch)}',
              ],
            ),
            PlaylistBar(
              kind: TmdbKind.tv,
              id: id,
              episode: switch (progress?.next) {
                final next? when next.airedBy(now) => next,
                _ => null,
              },
            ),
            _moreActions(
              context,
              ref,
              show: show,
              finished: finished,
              round: round,
              rewatched: rewatchNext == null,
              seen: watched.isNotEmpty,
            ),
            if (show == null)
              Padding(
                padding: const EdgeInsets.all(16),
                child: async.isLoading
                    ? const SkeletonList(count: 4, leading: 0)
                    : const Text(
                        'Les saisons n’ont pas pu être lues : vérifie ta '
                        'connexion et ta clé TMDB (Réglages).',
                      ),
              ),
            if (show != null && rewatchNext != null)
              _NextEpisode(
                show: show,
                episode: rewatchNext,
                label: 'À revoir ensuite',
              )
            else if (show != null && progress != null && round == null)
              if (progress.next case final next?
                  when next.airedBy(now) && !progress.finished)
                _NextEpisode(show: show, episode: next),
          ],
        ),
        if (show != null && seasons.isNotEmpty)
          _SeasonBrowser(
            show: show,
            seasons: seasons,
            seen: seen,
            now: now,
            initial:
                rewatchNext?.season ??
                progress?.next?.season ??
                seasons.first.number,
          ),
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: _Related(kind: TmdbKind.tv, id: id),
          ),
        ),
      ],
    );
    return Scaffold(
      appBar: bar,
      body: page,
      bottomNavigationBar: _ActionBar([
        for (final (status, icon, label) in [
          (
            LibraryStatus.following,
            round == null && finished
                ? Icons.check_circle_outline
                : Icons.play_circle_outline,
            round == null && finished ? 'Terminée' : 'Je regarde',
          ),
          (LibraryStatus.watchlist, Icons.bookmark_border, 'À voir'),
          (LibraryStatus.stopped, Icons.stop_circle_outlined, 'Arrêtée'),
        ])
          _BarAction(
            icon,
            label,
            () => put(status),
            selected: entry?.status == status,
          ),
        _RatingAction(kind: TmdbKind.tv, id: id),
      ]),
    );
  }

  /// What is done once in a while: removed, watched again.
  Widget _moreActions(
    BuildContext context,
    WidgetRef ref, {
    required TmdbShow? show,
    required bool finished,
    required int? round,
    required bool rewatched,
    required bool seen,
  }) {
    final store = ref.read(catalogStoreProvider);
    final tracker = ref.read(trackerProvider);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (entry != null)
            TextButton.icon(
              icon: const Icon(Icons.bookmark_remove_outlined),
              label: const Text('Retirer'),
              onPressed: () =>
                  _remove(context, tracker, TmdbKind.tv, id, seen: seen),
            ),
          if (show != null && round == null && finished)
            TextButton.icon(
              icon: const Icon(Icons.replay),
              label: const Text('Revoir la série'),
              onPressed: () {
                store.startRewatch(show);
                tracker.put(
                  TmdbKind.tv,
                  id,
                  status: LibraryStatus.following,
                  title: show.title,
                  originalTitle: show.originalTitle,
                  year: show.year,
                  poster: show.poster,
                );
              },
            ),
          if (round != null)
            TextButton.icon(
              icon: const Icon(Icons.stop_circle_outlined),
              label: Text(
                rewatched ? 'Fin du revisionnage' : 'Arrêter de la revoir',
              ),
              onPressed: () {
                store.setRewatchRound(id, null);
                ref.read(userDataRevisionProvider.notifier).bump();
              },
            ),
        ],
      ),
    );
  }
}

/// « Prochain épisode »: the one to watch now, marked in one touch.
class _NextEpisode extends ConsumerWidget {
  const _NextEpisode({
    required this.show,
    required this.episode,
    this.label = 'Prochain épisode',
  });

  final TmdbShow show;
  final ShowEpisode episode;
  final String label;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Card(
    margin: const EdgeInsets.fromLTRB(16, 12, 16, 4),
    clipBehavior: Clip.antiAlias,
    child: Row(
      children: [
        _Still(episode.stillUrl, width: 120),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: const TextStyle(color: BtfColors.rose, fontSize: 12),
                ),
                Text(
                  '${episode.code}'
                  '${episode.name == null ? '' : ' · ${episode.name}'}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ),
        IconButton(
          tooltip: 'Marquer ${episode.code} vu',
          icon: const Icon(Icons.check_circle_outline),
          onPressed: () => markEpisodesAsked(context, ref, show, [episode]),
        ),
      ],
    ),
  );
}

/// The seasons as tabs, in sight while the chosen one's episodes scroll.
class _SeasonBrowser extends ConsumerStatefulWidget {
  const _SeasonBrowser({
    required this.show,
    required this.seasons,
    required this.seen,
    required this.now,
    required this.initial,
  });

  final TmdbShow show;
  final List<ShowSeason> seasons;
  final bool Function(ShowEpisode) seen;
  final DateTime now;

  /// Season number shown first: the one of the next episode.
  final int initial;

  @override
  ConsumerState<_SeasonBrowser> createState() => _SeasonBrowserState();
}

class _SeasonBrowserState extends ConsumerState<_SeasonBrowser> {
  late int _number = widget.initial;

  @override
  Widget build(BuildContext context) {
    final seen = widget.seen;
    final now = widget.now;
    final show = widget.show;
    final season = widget.seasons.firstWhere(
      (s) => s.number == _number,
      orElse: () => widget.seasons.first,
    );
    final tracker = ref.read(trackerProvider);
    final aired = season.episodes.where((e) => e.airedBy(now)).toList();
    final watched = season.episodes.where(seen).length;
    final all = aired.isNotEmpty && aired.every(seen);
    final unseen = [
      for (final e in show.episodes)
        if (e.airedBy(now) && !seen(e)) e,
    ];
    return SliverMainAxisGroup(
      slivers: [
        PinnedHeaderSliver(
          child: ColoredBox(
            color: Theme.of(context).scaffoldBackgroundColor,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
              child: Row(
                children: [
                  for (final s in widget.seasons)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        avatar: s.episodes.isNotEmpty && s.episodes.every(seen)
                            ? const Icon(Icons.check, size: 16)
                            : null,
                        label: Text(s.name),
                        selected: s.number == season.number,
                        onSelected: (_) => setState(() => _number = s.number),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
        SliverList.list(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 8, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '$watched/${season.episodes.length} vus'
                      '${season.airDate != null && season.airDate!.isAfter(now) ? ' · dès le ${formatDay(season.airDate!)}' : ''}',
                      style: const TextStyle(color: BtfColors.blush),
                    ),
                  ),
                  if (aired.isNotEmpty)
                    TextButton.icon(
                      icon: Icon(all ? Icons.remove_done : Icons.done_all),
                      label: Text(
                        all ? 'Saison non vue' : 'Toute la saison vue',
                      ),
                      onPressed: () => all
                          ? tracker.markEpisodes(
                              show,
                              season.episodes.where(seen),
                              watched: false,
                            )
                          : markEpisodesAsked(context, ref, show, [
                              ...aired.where((e) => !seen(e)),
                            ]),
                    ),
                ],
              ),
            ),
            if (unseen.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 8, 8),
                child: Align(
                  alignment: Alignment.centerRight,
                  child: OutlinedButton.icon(
                    icon: const Icon(Icons.done_all),
                    label: const Text('Série entièrement vue'),
                    onPressed: () => _markSeveral(context, ref, show, unseen),
                  ),
                ),
              ),
            for (final e in season.episodes)
              _EpisodeCard(
                show: show,
                episode: e,
                seen: seen(e),
                now: now,
                special: season.isSpecials,
              ),
          ],
        ),
      ],
    );
  }
}

/// An episode: image, title, date, length and summary.
class _EpisodeCard extends ConsumerWidget {
  const _EpisodeCard({
    required this.show,
    required this.episode,
    required this.seen,
    required this.now,
    this.special = false,
  });

  final TmdbShow show;
  final ShowEpisode episode;
  final bool seen;
  final DateTime now;
  final bool special;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final e = episode;
    void upToHere() => _upToHere(context, ref);
    final aired = e.airedBy(now);
    final tracker = ref.read(trackerProvider);
    final facts = [
      if (e.airDate == null)
        'Date à venir'
      else if (aired)
        'Diffusé le ${formatDay(e.airDate!)}'
      else
        'Le ${formatDay(e.airDate!)}',
      if (e.runtime != null && e.runtime! > 0) '${e.runtime} min',
      if (seen)
        if (ref
                .read(catalogStoreProvider)
                .lastWatched(WatchTarget.episode(show.id, e.season, e.number))
            case final last?)
          'vu le ${formatDay(last)}',
    ].join(' · ');
    return Card(
      margin: const EdgeInsets.fromLTRB(16, 4, 16, 4),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onLongPress: special || !aired ? null : upToHere,
        onSecondaryTap: special || !aired ? null : upToHere,
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: _Still(e.stillUrl, width: 112),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'É${e.number}${e.name == null ? '' : ' · ${e.name}'}',
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    Text(
                      facts,
                      style: const TextStyle(
                        fontSize: 12,
                        color: BtfColors.blush,
                      ),
                    ),
                    if (e.overview != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          e.overview!,
                          maxLines: 4,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                  ],
                ),
              ),
              Column(
                children: [
                  Checkbox(
                    value: seen,
                    onChanged: aired || seen
                        ? (v) => v ?? false
                              ? markEpisodesAsked(context, ref, show, [e])
                              : tracker.markEpisodes(show, [e], watched: false)
                        : null,
                  ),
                  if (!special && aired)
                    IconButton(
                      tooltip: 'Tout vu jusqu’ici',
                      icon: const Icon(Icons.done_all, size: 20),
                      onPressed: upToHere,
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _upToHere(BuildContext context, WidgetRef ref) => _markSeveral(
    context,
    ref,
    show,
    ref
        .read(catalogStoreProvider)
        .unwatchedUpTo(show, episode)
        .where((x) => x.airedBy(now))
        .toList(),
  );
}

/// An episode's image, 16:9.
class _Still extends StatelessWidget {
  const _Still(this.url, {required this.width});

  final String? url;
  final double width;

  @override
  Widget build(BuildContext context) {
    final fallback = Container(
      color: BtfColors.dusk,
      alignment: Alignment.center,
      child: const Icon(Icons.tv, color: BtfColors.blush),
    );
    final image = url == null
        ? fallback
        : Image.network(
            url!,
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => fallback,
          );
    return SizedBox(width: width, height: width * 9 / 16, child: image);
  }
}

class _Movie extends ConsumerWidget {
  const _Movie({
    required this.bar,
    required this.id,
    this.entry,
    this.candidate,
  });

  final PreferredSizeWidget bar;
  final int id;
  final LibraryEntry? entry;
  final TmdbCandidate? candidate;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final store = ref.watch(catalogStoreProvider);
    final movie = ref.watch(movieProvider(id)).value ?? candidate;
    final tracker = ref.read(trackerProvider);
    const target = WatchTarget.movie;
    final watched = store.watchState(target(id)) ?? false;
    final days = store.watchedDays(target(id));
    final title = movie?.title ?? entry?.title ?? '';
    final page = ListView(
      padding: const EdgeInsets.only(bottom: 16),
      children: [
        _Header(
          kind: TmdbKind.movie,
          id: id,
          title: title,
          original: movie?.originalTitle ?? entry?.originalTitle,
          year: movie?.year ?? entry?.year,
          poster: movie?.poster ?? entry?.poster,
          overview: movie?.overview,
          extra: watched && days.isNotEmpty ? _seenOn(days) : null,
        ),
        PlaylistBar(kind: TmdbKind.movie, id: id),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (watched)
                TextButton(
                  onPressed: () => tracker.markMovie(id, title, watched: false),
                  child: const Text('Pas vu finalement'),
                ),
              if (entry == null && days.isNotEmpty)
                TextButton.icon(
                  icon: const Icon(Icons.bookmark_remove_outlined),
                  label: const Text('Retirer'),
                  onPressed: () =>
                      _remove(context, tracker, TmdbKind.movie, id, seen: true),
                ),
              if (days.isNotEmpty)
                TextButton.icon(
                  icon: const Icon(Icons.edit_calendar_outlined),
                  label: const Text('Dates'),
                  onPressed: () => showModalBottomSheet<void>(
                    context: context,
                    builder: (_) => _WatchDates(target(id)),
                  ),
                ),
              ChoiceChip(
                label: const Text('Abandonné'),
                selected: entry?.status == LibraryStatus.stopped,
                onSelected: (on) => tracker.put(
                  TmdbKind.movie,
                  id,
                  status: on ? LibraryStatus.stopped : LibraryStatus.watchlist,
                  title: title,
                  originalTitle: movie?.originalTitle,
                  year: movie?.year,
                  poster: movie?.poster,
                ),
              ),
            ],
          ),
        ),
        _Saga(id),
        _Related(kind: TmdbKind.movie, id: id),
      ],
    );
    return Scaffold(
      appBar: bar,
      body: page,
      bottomNavigationBar: _ActionBar([
        // The list first: most films are saved before being seen.
        if (entry == null)
          _BarAction(
            Icons.bookmark_add_outlined,
            'Ajouter à ma liste',
            () => tracker.put(
              TmdbKind.movie,
              id,
              status: LibraryStatus.watchlist,
              title: title,
              originalTitle: movie?.originalTitle,
              year: movie?.year,
              poster: movie?.poster,
            ),
          )
        else
          _BarAction(
            Icons.bookmark_added,
            'Dans ma liste',
            () => _remove(
              context,
              tracker,
              TmdbKind.movie,
              id,
              seen: days.isNotEmpty,
            ),
            selected: true,
          ),
        _BarAction(
          Icons.check,
          watched ? 'Vu encore une fois' : 'Marquer vu',
          () async {
            final r = movie?.released;
            final day = await askWatchDay(context, released: r);
            if (day == null) return;
            tracker.markMovie(
              id,
              title,
              at: day.onRelease && r != null
                  ? DateTime(r.year, r.month, r.day, 12)
                  : day.at,
            );
          },
          selected: watched,
        ),
        _RatingAction(kind: TmdbKind.movie, id: id),
      ]),
    );
  }
}

/// « Vu le 8 décembre, le 12 mars 2024 », the three latest; « · 5 fois »
/// beyond.
/// The days a film was seen on: each one changed or deleted.
class _WatchDates extends ConsumerWidget {
  const _WatchDates(this.target);

  final WatchTarget target;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(userDataRevisionProvider);
    final tracker = ref.read(trackerProvider);
    final watches = ref.read(catalogStoreProvider).watches(target);
    return SafeArea(
      child: ListView(
        shrinkWrap: true,
        children: [
          const ListTile(title: Text('Vu le')),
          for (final w in watches)
            ListTile(
              title: Text(formatDay(w.at)),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    icon: const Icon(Icons.edit_calendar_outlined),
                    tooltip: 'Changer le ${formatDay(w.at)}',
                    onPressed: () async {
                      final day = await showDatePicker(
                        context: context,
                        helpText: 'Vu le',
                        initialDate: w.at,
                        firstDate: DateTime(1900),
                        lastDate: DateTime.now(),
                      );
                      if (day == null) return;
                      tracker.moveWatch(
                        w.id,
                        DateTime(day.year, day.month, day.day, 12),
                      );
                    },
                  ),
                  IconButton(
                    icon: const Icon(Icons.delete_outline),
                    tooltip: 'Supprimer le ${formatDay(w.at)}',
                    onPressed: () => tracker.deleteWatch(w.id),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

String _seenOn(List<DateTime> days) =>
    'Vu ${days.take(3).map((d) => 'le ${formatDay(d)}').join(', ')}'
    '${days.length > 3 ? ' · ${days.length} fois' : ''}';

/// « 15 000 », a narrow space between thousands.
String _thousands(int n) =>
    '$n'.replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => '\u202f');

/// « 12+ » for a French rating, « Tous publics » for U, else as it is.
String _age(String rating) => switch (rating) {
  'U' => 'Tous publics',
  _ when int.tryParse(rating) != null => '$rating+',
  _ => rating,
};

/// The other films of the movie's saga, in order; a check on those seen.
class _Saga extends ConsumerWidget {
  const _Saga(this.id);

  final int id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final saga = ref
        .watch(sheetProvider((TmdbKind.movie, id)))
        .value
        ?.collection;
    if (saga == null) return const SizedBox.shrink();
    final parts = ref.watch(collectionProvider(saga.id)).value ?? const [];
    final seen = {for (final m in ref.watch(seenMoviesProvider)) m.tmdbId};
    final count = parts.where((p) => seen.contains(p.id)).length;
    return WorkRow(
      title: parts.isEmpty
          ? saga.name
          : '${saga.name} · $count sur ${parts.length} vus',
      kind: TmdbKind.movie,
      works: [
        for (final p in parts)
          if (p.id != id) p,
      ],
    );
  }
}

/// « Recommandés » and « Titres similaires », from TMDB: what to watch
/// after this one.
class _Related extends ConsumerWidget {
  const _Related({required this.kind, required this.id});

  final TmdbKind kind;
  final int id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final related = ref.watch(relatedProvider((kind, id))).value;
    if (related == null) return const SizedBox.shrink();
    final (advised, similar) = related;
    final shown = {for (final w in advised) w.id};
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        WorkRow(title: 'Recommandés', kind: kind, works: advised),
        WorkRow(
          title: kind == TmdbKind.tv ? 'Séries similaires' : 'Films similaires',
          kind: kind,
          // Not twice the same poster.
          works: [
            for (final w in similar)
              if (!shown.contains(w.id)) w,
          ],
        ),
      ],
    );
  }
}
