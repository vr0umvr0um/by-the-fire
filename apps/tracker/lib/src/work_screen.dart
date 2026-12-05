import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_common/btf_common.dart';
import 'package:btf_ui/btf_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import 'data.dart';
import 'playlist.dart';
import 'poster.dart';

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
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: kind == TmdbKind.tv
          ? _Series(id: id, entry: entry, candidate: candidate)
          : _Movie(id: id, entry: entry, candidate: candidate),
    );
  }
}

/// Backdrop, poster, titles, facts, summary, trailer and cast.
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
  });

  final TmdbKind kind;
  final int id;
  final String title;
  final String? original;
  final int? year;
  final String? poster;
  final String? overview;
  final String? extra;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final sheet = ref.watch(sheetProvider((kind, id))).value;
    final facts = [
      ...?sheet?.genres.take(3),
      if (sheet?.runtime case final m?)
        kind == TmdbKind.tv ? '$m min par épisode' : _runtime(m),
    ].join(' · ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (sheet?.backdropUrl case final url?)
          AspectRatio(
            aspectRatio: 16 / 9,
            child: ShaderMask(
              shaderCallback: (r) => const LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Colors.white, Colors.transparent],
                stops: [0.55, 1],
              ).createShader(r),
              blendMode: BlendMode.dstIn,
              child: Image.network(
                url,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => const SizedBox.shrink(),
              ),
            ),
          ),
        Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _titleRow(text),
              if (facts.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(facts, style: const TextStyle(color: BtfColors.blush)),
              ],
              if (overview != null) ...[
                const SizedBox(height: 12),
                Text(overview!),
              ],
              if (sheet?.trailerUrl case final url?) ...[
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  icon: const Icon(Icons.play_circle_outline),
                  label: const Text('Bande-annonce'),
                  onPressed: () =>
                      launchUrl(url, mode: LaunchMode.externalApplication),
                ),
              ],
            ],
          ),
        ),
        if (sheet != null && sheet.cast.isNotEmpty) _Cast(sheet.cast),
      ],
    );
  }

  Widget _titleRow(TextTheme text) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Poster(poster, width: 100),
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
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
        child: Text(
          'Distribution',
          style: Theme.of(context).textTheme.titleMedium
              ?.copyWith(color: BtfColors.rose),
        ),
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
            return SizedBox(
              width: 80,
              child: Column(
                children: [
                  CircleAvatar(
                    radius: 34,
                    backgroundColor: BtfColors.dusk,
                    foregroundImage: c.photo == null
                        ? null
                        : NetworkImage(
                            'https://image.tmdb.org/t/p/w185${c.photo}',
                          ),
                    child: const Icon(Icons.person, color: BtfColors.blush),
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
            );
          },
        ),
      ),
      const SizedBox(height: 8),
    ],
  );
}

/// The user's rating out of 10.
class _RatingTile extends ConsumerWidget {
  const _RatingTile({required this.kind, required this.id});

  final TmdbKind kind;
  final int id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(userDataRevisionProvider);
    final rating = ref.watch(catalogStoreProvider).rating(kind, id);
    return ListTile(
      leading: Icon(
        rating == null ? Icons.star_border : Icons.star,
        color: rating == null ? null : BtfColors.rose,
      ),
      title: Text(rating == null ? 'Noter' : 'Ma note : $rating/10'),
      onTap: () async {
        final chosen = await showDialog<int>(
          context: context,
          builder: (context) => _RatingDialog(rating),
        );
        // 0: « Retirer la note ».
        if (chosen != null) {
          ref.read(trackerProvider).rate(kind, id, chosen == 0 ? null : chosen);
        }
      },
    );
  }
}

class _RatingDialog extends StatelessWidget {
  const _RatingDialog(this.rating);

  final int? rating;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Ma note'),
    content: Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (var n = 1; n <= 10; n++)
          ChoiceChip(
            label: Text('$n'),
            selected: rating == n,
            onSelected: (_) => Navigator.of(context).pop(n),
          ),
      ],
    ),
    actions: [
      if (rating != null)
        TextButton(
          onPressed: () => Navigator.of(context).pop(0),
          child: const Text('Retirer la note'),
        ),
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Annuler'),
      ),
    ],
  );
}

/// The user's note on a work of the library.
class _NoteTile extends ConsumerWidget {
  const _NoteTile(this.entry);

  final LibraryEntry entry;

  @override
  Widget build(BuildContext context, WidgetRef ref) => ListTile(
    leading: const Icon(Icons.edit_note),
    title: Text(entry.note ?? 'Ajouter une note'),
    onTap: () async {
      final note = await showDialog<String>(
        context: context,
        builder: (context) => _NoteDialog(entry.note),
      );
      if (note != null) ref.read(trackerProvider).setNote(entry, note);
    },
  );
}

class _NoteDialog extends StatefulWidget {
  const _NoteDialog(this.note);

  final String? note;

  @override
  State<_NoteDialog> createState() => _NoteDialogState();
}

class _NoteDialogState extends State<_NoteDialog> {
  late final _text = TextEditingController(text: widget.note);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Note'),
    content: TextField(
      controller: _text,
      autofocus: true,
      maxLines: 4,
      minLines: 2,
      decoration: const InputDecoration(hintText: 'Ce que tu en penses…'),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Annuler'),
      ),
      FilledButton(
        onPressed: () => Navigator.of(context).pop(_text.text.trim()),
        child: const Text('Enregistrer'),
      ),
    ],
  );
}

class _Series extends ConsumerWidget {
  const _Series({required this.id, this.entry, this.candidate});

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
    return ListView(
      padding: const EdgeInsets.only(bottom: 32),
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
              : progress.finished
              ? 'Terminée'
              : '${progress.watched}/${progress.total} épisodes vus'
                    '${show!.ended ? ' · série finie' : ''}',
        ),
        PlaylistBar(
          kind: TmdbKind.tv,
          id: id,
          episode: switch (progress?.next) {
            final next? when next.airedBy(now) => next,
            _ => null,
          },
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              for (final (status, label) in const [
                (LibraryStatus.following, 'Je regarde'),
                (LibraryStatus.watchlist, 'À voir'),
                (LibraryStatus.stopped, 'Arrêtée'),
              ])
                ChoiceChip(
                  label: Text(label),
                  selected: entry?.status == status,
                  onSelected: (_) => put(status),
                ),
              if (entry != null)
                TextButton.icon(
                  icon: const Icon(Icons.bookmark_remove_outlined),
                  label: const Text('Retirer'),
                  onPressed: () => tracker.remove(TmdbKind.tv, id),
                ),
            ],
          ),
        ),
        _RatingTile(kind: TmdbKind.tv, id: id),
        if (entry != null) _NoteTile(entry!),
        if (show == null)
          Padding(
            padding: const EdgeInsets.all(16),
            child: async.isLoading
                ? const Center(child: CircularProgressIndicator())
                : const Text(
                    'Les saisons n’ont pas pu être lues : vérifie ta '
                    'connexion et ta clé TMDB (Réglages).',
                  ),
          ),
        for (final season in seasons)
          _SeasonTile(
            show: show!,
            season: season,
            seen: seen,
            now: now,
            isNext: progress?.next?.season == season.number,
          ),
      ],
    );
  }
}

class _SeasonTile extends ConsumerWidget {
  const _SeasonTile({
    required this.show,
    required this.season,
    required this.seen,
    required this.now,
    required this.isNext,
  });

  final TmdbShow show;
  final ShowSeason season;
  final bool Function(ShowEpisode) seen;
  final DateTime now;
  final bool isNext;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tracker = ref.read(trackerProvider);
    final aired = season.episodes.where((e) => e.airedBy(now)).toList();
    final watched = season.episodes.where(seen).length;
    final all = aired.isNotEmpty && aired.every(seen);
    return ExpansionTile(
      initiallyExpanded: isNext,
      leading: Checkbox(
        tristate: true,
        value: all
            ? true
            : watched == 0
            ? false
            : null,
        onChanged: aired.isEmpty
            ? null
            : (_) => all
                  ? tracker.markEpisodes(
                      show,
                      season.episodes.where(seen),
                      watched: false,
                    )
                  : tracker.markEpisodes(show, aired.where((e) => !seen(e))),
      ),
      title: Text(season.name),
      subtitle: Text(
        '$watched/${season.episodes.length} vus'
        '${season.airDate != null && season.airDate!.isAfter(now) ? ' · dès le ${formatDay(season.airDate!)}' : ''}',
      ),
      children: [
        for (final e in season.episodes)
          ListTile(
            dense: true,
            leading: Checkbox(
              value: seen(e),
              onChanged: e.airedBy(now) || seen(e)
                  ? (v) => tracker.markEpisodes(show, [e], watched: v ?? false)
                  : null,
            ),
            title: Text('É${e.number}${e.name == null ? '' : ' · ${e.name}'}'),
            subtitle: e.airDate == null
                ? const Text('Date à venir')
                : Text(
                    e.airedBy(now)
                        ? 'Diffusé le ${formatDay(e.airDate!)}'
                        : 'Le ${formatDay(e.airDate!)}',
                  ),
            onLongPress: season.isSpecials || !e.airedBy(now)
                ? null
                : () => _upToHere(context, ref, e),
            trailing: season.isSpecials || !e.airedBy(now)
                ? null
                : IconButton(
                    tooltip: 'Tout vu jusqu’ici',
                    icon: const Icon(Icons.done_all),
                    onPressed: () => _upToHere(context, ref, e),
                  ),
          ),
      ],
    );
  }

  void _upToHere(BuildContext context, WidgetRef ref, ShowEpisode e) {
    final store = ref.read(catalogStoreProvider);
    final episodes = store
        .unwatchedUpTo(show, e)
        .where((x) => x.airedBy(now))
        .toList();
    ref.read(trackerProvider).markEpisodes(show, episodes);
    ScaffoldMessenger.of(context)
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
                  onPressed: () => ref
                      .read(trackerProvider)
                      .markEpisodes(show, episodes, watched: false),
                ),
        ),
      );
  }
}

class _Movie extends ConsumerWidget {
  const _Movie({required this.id, this.entry, this.candidate});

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
    final times = store.watchCount(target(id));
    final last = store.lastWatched(target(id));
    final title = movie?.title ?? entry?.title ?? '';
    return ListView(
      padding: const EdgeInsets.only(bottom: 32),
      children: [
        _Header(
          kind: TmdbKind.movie,
          id: id,
          title: title,
          original: movie?.originalTitle ?? entry?.originalTitle,
          year: movie?.year ?? entry?.year,
          poster: movie?.poster ?? entry?.poster,
          overview: movie?.overview,
          extra: watched && last != null
              ? 'Vu le ${formatDay(last)}${times > 1 ? ' · $times fois' : ''}'
              : null,
        ),
        PlaylistBar(kind: TmdbKind.movie, id: id),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              FilledButton.tonalIcon(
                icon: const Icon(Icons.check),
                label: Text(watched ? 'Vu encore une fois' : 'Marquer vu'),
                onPressed: () => tracker.markMovie(id, title),
              ),
              if (watched)
                TextButton(
                  onPressed: () => tracker.markMovie(id, title, watched: false),
                  child: const Text('Pas vu finalement'),
                ),
              FilterChip(
                label: const Text('Dans ma liste'),
                selected: entry != null,
                onSelected: (on) => on
                    ? tracker.put(
                        TmdbKind.movie,
                        id,
                        status: LibraryStatus.watchlist,
                        title: title,
                        originalTitle: movie?.originalTitle,
                        year: movie?.year,
                        poster: movie?.poster,
                      )
                    : tracker.remove(TmdbKind.movie, id),
              ),
            ],
          ),
        ),
        _RatingTile(kind: TmdbKind.movie, id: id),
        if (entry != null) _NoteTile(entry!),
      ],
    );
  }
}

/// « 2 h 28 » or « 95 min ».
String _runtime(int minutes) => minutes < 60
    ? '$minutes min'
    : '${minutes ~/ 60} h ${(minutes % 60).toString().padLeft(2, '0')}';
