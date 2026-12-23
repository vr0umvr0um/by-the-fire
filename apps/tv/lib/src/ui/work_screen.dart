import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_ui/btf_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../data/providers.dart';
import '../data/watch.dart';
import '../platform/android_apps.dart';
import '../data/downloads.dart';
import '../data/following_episode.dart';
import 'downloads_screen.dart';
import 'edit_actions.dart';
import 'focus_tile.dart';
import 'followed_screen.dart' show readShow;
import 'home_rows.dart' show CardRow, CardTile;
import 'live_screen.dart';
import 'person_screen.dart';
import 'player_extras.dart' show sleepLabel;
import 'tmdb_correction.dart';
import 'vod_player_screen.dart';
import 'works_screen.dart';

/// What TMDB advises after a work, then the works like it; empty offline
/// or without a TMDB key.
final similarWorksProvider = FutureProvider.autoDispose
    .family<List<TmdbCandidate>, (TmdbKind, int)>(
      (ref, key) => askTmdb(ref, const [], (client) async {
        final lists = await Future.wait([
          client.recommendations(key.$1, key.$2),
          client.similar(key.$1, key.$2),
        ]);
        return [...lists[0], ...lists[1]];
      }),
    );

/// The films of a saga (TMDB id), in release order; empty offline or
/// without a TMDB key.
final sagaProvider = FutureProvider.autoDispose
    .family<List<TmdbCandidate>, int>(
      (ref, id) => askTmdb(ref, const [], (client) => client.collection(id)),
    );

/// The [works] the playlist has, in this order, once each.
List<CatalogItem> worksInPlaylist(
  CatalogStore store,
  int sourceId,
  TmdbKind kind,
  Iterable<TmdbCandidate> works,
) => [
  for (final id in {for (final w in works) w.id})
    ?store.itemForTmdb(sourceId, kind, id),
];

/// Detail of a movie or a series: every version (language, quality), and
/// for a series its seasons and episodes.
class WorkScreen extends ConsumerStatefulWidget {
  const WorkScreen({super.key, required this.item, this.initialSeason});

  /// Any version of the work.
  final CatalogItem item;

  /// For a series: the season to show first (« Regarder » in the tracker).
  final int? initialSeason;

  @override
  ConsumerState<WorkScreen> createState() => _WorkScreenState();
}

class _WorkScreenState extends ConsumerState<WorkScreen> {
  /// Selected version of an Xtream series.
  int _version = 0;
  late int? _season = widget.initialSeason;

  CatalogItem get _item => widget.item;

  /// « Ajouter à ma liste »: the work goes to « Suivie » and to the
  /// tracker app; again, it leaves.
  void _toggleList(CatalogItem item) {
    final tmdb = item.tmdb;
    if (tmdb == null) return;
    final store = ref.read(catalogStoreProvider);
    final kind = _listKind(item);
    final inList = store.libraryEntry(kind, tmdb.id) != null;
    if (inList) {
      store.removeFromLibrary(kind, tmdb.id);
    } else {
      store.putInLibrary(
        LibraryEntry(
          kind: kind,
          tmdbId: tmdb.id,
          status: LibraryStatus.watchlist,
          title: tmdb.title ?? item.title,
          originalTitle: tmdb.originalTitle,
          year: tmdb.year,
          poster: tmdb.poster,
          addedAt: DateTime.now(),
        ),
      );
    }
    ref.read(userDataRevisionProvider.notifier).bump();
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(inList ? 'Retiré de ma liste' : 'Ajouté à ma liste'),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(userDataRevisionProvider);
    ref.watch(catalogRevisionProvider);
    final store = ref.watch(catalogStoreProvider);
    final sources = ref.watch(sourcesProvider);
    final source = sources.where((s) => s.id == _item.sourceId).firstOrNull;
    final versions = orderVersions(
      store.versions(_item.sourceId, _item.kind, _item.groupKey),
      ref.watch(preferredLanguagesProvider),
    );
    if (source == null || versions.isEmpty) {
      return Scaffold(
        appBar: AppBar(),
        body: const Center(child: Text('Ce titre n’est plus disponible.')),
      );
    }
    final categories = store.categoryNames(_item.sourceId, _item.kind);
    final journal = versions.first.tmdb == null
        ? const <WatchTarget, bool>{}
        : store.watchStates(versions.first.tmdb!.id);
    final xtream = source.kind == SourceKind.xtream;
    final lead = versions.first;
    final favorite = store.isFavorite(
      _item.sourceId,
      _item.kind,
      _item.groupKey,
    );

    final ({String? plot, String? original, String? genre, double? rating})
    info;
    Widget? body;
    switch (_item.kind) {
      case ContentKind.movie:
        final details = xtream
            ? ref
                  .watch(movieDetailsProvider((source.id, lead.externalId)))
                  .value
            : null;
        info = (
          plot: lead.tmdb?.overview ?? details?.plot,
          original: lead.tmdb?.originalTitle ?? details?.originalTitle,
          genre: details?.genre,
          rating: lead.tmdb?.rating ?? details?.rating ?? lead.rating,
        );
        body = _MovieVersions(
          versions: versions,
          categories: categories,
          journal: journal,
        );
      case ContentKind.series:
        final version = versions[_version.clamp(0, versions.length - 1)];
        final details = ref.watch(
          seriesDetailsProvider((source.id, version.externalId)),
        );
        info = (
          plot: lead.tmdb?.overview ?? details.value?.plot,
          original: lead.tmdb?.originalTitle,
          genre: details.value?.genre,
          rating: lead.tmdb?.rating ?? details.value?.rating ?? lead.rating,
        );
        body = _XtreamSeries(
          versions: versions,
          categories: categories,
          version: _version,
          onVersion: (v) => setState(() {
            _version = v;
            _season = null;
          }),
          details: details,
          season: _season,
          onSeason: (s) => setState(() => _season = s),
          journal: journal,
        );
      case ContentKind.episode:
        info = (
          plot: lead.tmdb?.overview,
          original: lead.tmdb?.originalTitle,
          genre: null,
          rating: lead.tmdb?.rating,
        );
        body = _M3uEpisodes(versions: versions, journal: journal);
      case ContentKind.live:
        info = (plot: null, original: null, genre: null, rating: null);
    }

    final mobile = ref.watch(formFactorProvider).isMobile;
    final sheet = switch (lead.tmdb) {
      final t? => ref.watch(tmdbSheetProvider((_listKind(lead), t.id))).value,
      null => null,
    };
    final header = _Header(
      trailer: sheet?.trailerUrl,
      cast: sheet?.cast ?? const [],
      item: lead,
      original: info.original,
      genre: info.genre,
      rating: info.rating,
      plot: info.plot,
      favorite: favorite,
      onFavorite: () {
        store.setFavorite(
          _item.sourceId,
          _item.kind,
          _item.groupKey,
          !favorite,
        );
        ref.read(userDataRevisionProvider.notifier).bump();
      },
      onEdit: () => _edit(lead, versions),
      compact: mobile,
      inList: switch (lead.tmdb) {
        final t? => store.libraryEntry(_listKind(lead), t.id) != null,
        null => null,
      },
      onList: () => _toggleList(lead),
      myRating: switch (lead.tmdb) {
        final t? => store.rating(_listKind(lead), t.id),
        null => null,
      },
      onRate: () => _rate(lead),
    );
    return Scaffold(
      // The same title as the header: TMDB's, in the user's language.
      appBar: AppBar(
        title: Text(lead.renamed ? lead.title : lead.tmdb?.title ?? lead.title),
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          header,
          const SizedBox(height: 24),
          ?body,
          if (sheet != null) _Cast(sheet.cast),
          if (sheet != null && lead.tmdb != null)
            _Related(
              sourceId: source.id,
              kind: _listKind(lead),
              tmdbId: lead.tmdb!.id,
              saga: sheet.collection,
            ),
        ],
      ),
    );
  }

  Future<void> _rate(CatalogItem lead) async {
    final id = lead.tmdb?.id;
    if (id == null) return;
    final kind = _listKind(lead);
    final store = ref.read(catalogStoreProvider);
    final chosen = await askRating(context, store.rating(kind, id));
    if (chosen == null || !mounted) return;
    store.setRating(kind, id, chosen == 0 ? null : chosen);
    ref.read(userDataRevisionProvider.notifier).bump();
  }

  /// Name, visibility and TMDB entry of the whole work (every version).
  Future<void> _edit(CatalogItem lead, List<CatalogItem> versions) {
    final store = ref.read(catalogStoreProvider);
    final messenger = ScaffoldMessenger.maybeOf(context);
    final navigator = Navigator.of(context);
    final what = lead.kind == ContentKind.movie ? 'ce film' : 'cette série';
    final target = movieTarget(lead);
    final saved = store.progressOfWork(lead.sourceId, lead.groupKey);
    final watched =
        lead.kind == ContentKind.movie &&
        isWatched(
          target == null ? const {} : store.watchStates(target.tmdbId),
          target,
          saved.values.where((p) => p.finished).firstOrNull,
        );
    // The title of the page, not the provider's.
    final title = lead.renamed ? lead.title : lead.tmdb?.title ?? lead.title;
    return showActions(context, title, [
      if (lead.kind == ContentKind.movie)
        EditAction(
          watched ? Icons.remove_done : Icons.done_all,
          watched ? 'Marquer comme non vu' : 'Marquer comme vu',
          () {
            if (target == null && watched) {
              for (final p in saved.values) {
                store.clearProgress(p.sourceId, p.kind, p.externalId);
              }
            }
            setWatched(
              ref,
              watched: !watched,
              target: target,
              title: lead.title,
              sourceId: lead.sourceId,
              kind: ContentKind.movie,
              externalId: lead.externalId,
              groupKey: lead.groupKey,
              label: lead.title,
            );
            if (target == null) {
              messenger?.showSnackBar(
                const SnackBar(
                  content: Text(
                    'Sans fiche TMDB, ce visionnage reste dans cette '
                    'playlist et n’entre pas dans le journal.',
                  ),
                ),
              );
            }
          },
        ),
      EditAction(Icons.edit_outlined, 'Renommer', () async {
        final name = await askName(
          context,
          title: 'Renommer $what',
          initial: lead.title,
          original: lead.originalName ?? lead.tmdb?.title ?? lead.title,
        );
        if (name == null) return;
        applyEdit(ref, messenger, 'Renommé', store.renameItems(versions, name));
      }),
      EditAction(Icons.travel_explore, 'Corriger la fiche TMDB', () {
        showTmdbCorrection(context, ref, lead, versions);
      }),
      EditAction(Icons.visibility_off_outlined, 'Masquer $what', () {
        applyEdit(
          ref,
          messenger,
          '${lead.title} masqué',
          store.setItemsHidden(versions, true),
        );
        navigator.pop();
      }),
      if (versions.any((v) => v.renamed))
        EditAction(Icons.restore, 'Rétablir le nom d’origine', () {
          applyEdit(ref, messenger, 'Rétabli', store.resetItems(versions));
        }),
    ]);
  }
}

TmdbKind _listKind(CatalogItem item) =>
    item.kind == ContentKind.movie ? TmdbKind.movie : TmdbKind.tv;

/// « Distribution »: each actor opens what the playlist has of them.
class _Cast extends StatelessWidget {
  const _Cast(this.cast);

  final List<TmdbCastMember> cast;

  @override
  Widget build(BuildContext context) {
    final people = [
      for (final c in cast)
        if (c.id != null) c,
    ];
    if (people.isEmpty) return const SizedBox.shrink();
    const icon = ColoredBox(
      color: BtfColors.dusk,
      child: Center(child: Icon(Icons.person, color: BtfColors.blush)),
    );
    return CardRow(
      title: 'Distribution',
      cards: [
        for (final c in people)
          CardTile(
            width: 110,
            image: c.photo == null
                ? icon
                : Image.network(
                    'https://image.tmdb.org/t/p/w185${c.photo}',
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) => icon,
                  ),
            title: c.name,
            line: c.character,
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => PersonScreen(id: c.id!, name: c.name),
              ),
            ),
          ),
      ],
    );
  }
}

/// The saga of a film, then « Titres similaires »: what the playlist has.
class _Related extends ConsumerWidget {
  const _Related({
    required this.sourceId,
    required this.kind,
    required this.tmdbId,
    required this.saga,
  });

  final int sourceId;
  final TmdbKind kind;
  final int tmdbId;
  final ({int id, String name})? saga;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final store = ref.watch(catalogStoreProvider);
    final sagaFilms = saga == null
        ? const <TmdbCandidate>[]
        : ref.watch(sagaProvider(saga!.id)).value ?? const [];
    final similar =
        ref.watch(similarWorksProvider((kind, tmdbId))).value ?? const [];
    final known = {tmdbId, for (final w in sagaFilms) w.id};
    final width = ref.watch(formFactorProvider).isMobile ? 110.0 : 150.0;
    Widget row(String title, Iterable<TmdbCandidate> works) {
      final items = worksInPlaylist(store, sourceId, kind, works);
      if (items.isEmpty) return const SizedBox.shrink();
      return CardRow(
        title: title,
        cards: [
          for (final item in items)
            CardTile(
              width: width,
              image: Poster(url: item.poster, title: item.title),
              title: item.renamed ? item.title : item.tmdb?.title ?? item.title,
              line: (item.tmdb?.year ?? item.year)?.toString(),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => WorkScreen(item: item)),
              ),
            ),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (saga != null)
          row(saga!.name, sagaFilms.where((w) => w.id != tmdbId)),
        row('Titres similaires', similar.where((w) => !known.contains(w.id))),
      ],
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({
    required this.item,
    required this.favorite,
    required this.onFavorite,
    required this.onEdit,
    required this.compact,
    this.inList,
    this.onList,
    this.myRating,
    this.onRate,
    this.trailer,
    this.cast = const [],
    this.original,
    this.genre,
    this.rating,
    this.plot,
  });

  final CatalogItem item;

  /// In « Suivie »; null when TMDB does not know the work.
  final bool? inList;
  final VoidCallback? onList;

  /// Out of 10, shared with the tracker; null when not rated.
  final int? myRating;
  final VoidCallback? onRate;

  /// YouTube page of the trailer (TMDB), opened in SmartTube when there,
  /// else in the YouTube app or the browser.
  final Uri? trailer;
  final List<TmdbCastMember> cast;
  final String? original;
  final String? genre;
  final double? rating;
  final String? plot;
  final bool favorite;
  final VoidCallback onFavorite;
  final VoidCallback onEdit;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final facts = [
      if ((item.tmdb?.year ?? item.year) != null)
        '${item.tmdb?.year ?? item.year}',
      ?genre,
      // 0 and a perfect 10 are placeholders of the provider (or a handful
      // of votes), not ratings.
      if (rating != null && rating! > 0 && rating! < 10)
        '★ ${rating!.toStringAsFixed(1)}',
    ].join(' · ');
    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          item.renamed ? item.title : item.tmdb?.title ?? item.title,
          style: Theme.of(context).textTheme.headlineSmall,
        ),
        if (original != null &&
            normalizeTitle(original!) !=
                normalizeTitle(
                  item.renamed ? item.title : item.tmdb?.title ?? item.title,
                ))
          Text(
            original!,
            style: const TextStyle(
              color: BtfColors.blush,
              fontStyle: FontStyle.italic,
            ),
          ),
        if (facts.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(facts, style: const TextStyle(color: BtfColors.blush)),
        ],
        if (plot != null) ...[
          const SizedBox(height: 12),
          Text(plot!, maxLines: 8, overflow: TextOverflow.ellipsis),
        ],
        // The main actors, each with their role: read at a glance.
        if (cast.isNotEmpty) ...[
          const SizedBox(height: 10),
          Text.rich(
            TextSpan(
              children: [
                const TextSpan(
                  text: 'Avec ',
                  style: TextStyle(color: BtfColors.blush),
                ),
                TextSpan(
                  text: [
                    for (final c in cast.take(6))
                      c.character == null || c.character!.isEmpty
                          ? c.name
                          : '${c.name} (${c.character})',
                  ].join(', '),
                ),
              ],
            ),
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
          ),
        ],
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton.icon(
              icon: Icon(
                favorite ? Icons.star : Icons.star_border,
                color: favorite ? BtfColors.rose : null,
              ),
              label: Text(
                favorite ? 'Dans mes favoris' : 'Ajouter aux favoris',
              ),
              onPressed: onFavorite,
            ),
            if (inList != null)
              OutlinedButton.icon(
                icon: Icon(
                  inList! ? Icons.bookmark : Icons.bookmark_border,
                  color: inList! ? BtfColors.rose : null,
                ),
                label: Text(inList! ? 'Dans ma liste' : 'Ajouter à ma liste'),
                onPressed: onList,
              ),
            if (inList != null)
              OutlinedButton.icon(
                icon: Icon(
                  myRating == null ? Icons.thumb_up_outlined : Icons.thumb_up,
                  color: myRating == null ? null : BtfColors.rose,
                ),
                label: Text(
                  myRating == null ? 'Noter' : 'Ma note : $myRating/10',
                ),
                onPressed: onRate,
              ),
            if (trailer case final url?)
              OutlinedButton.icon(
                icon: const Icon(Icons.smart_display_outlined),
                label: const Text('Bande-annonce'),
                onPressed: () async {
                  final opened =
                      await openInSmartTube(url) ||
                      await launchUrl(
                        url,
                        mode: LaunchMode.externalApplication,
                      ).catchError((Object _) => false);
                  if (!opened && context.mounted) {
                    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                      const SnackBar(
                        content: Text(
                          'Impossible d’ouvrir la bande-annonce : ni '
                          'SmartTube, ni YouTube, ni navigateur sur cet '
                          'appareil.',
                        ),
                      ),
                    );
                  }
                },
              ),
            OutlinedButton.icon(
              icon: const Icon(Icons.edit_outlined),
              label: const Text('Modifier'),
              onPressed: onEdit,
            ),
          ],
        ),
      ],
    );
    final poster = SizedBox(
      width: compact ? 110 : 200,
      child: AspectRatio(
        aspectRatio: 2 / 3,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: Poster(url: item.poster, title: item.title),
        ),
      ),
    );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        poster,
        const SizedBox(width: 20),
        Expanded(child: text),
      ],
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Text(text, style: Theme.of(context).textTheme.titleMedium),
  );
}

/// One line per version of a movie; the first one has the focus.
class _MovieVersions extends ConsumerWidget {
  const _MovieVersions({
    required this.versions,
    required this.categories,
    required this.journal,
  });

  final List<CatalogItem> versions;
  final Map<String, String> categories;
  final Map<WatchTarget, bool> journal;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final store = ref.watch(catalogStoreProvider);
    final saved = store.progressOfWork(
      versions.first.sourceId,
      versions.first.groupKey,
    );
    final target = movieTarget(versions.first);
    // Watched in any version, or according to the journal.
    final watched = isWatched(
      journal,
      target,
      saved.values.where((p) => p.finished).firstOrNull,
    );
    final downloads = !ref.watch(formFactorProvider).isTv;
    Widget tile(int i, CatalogItem v) => _VersionTile(
      item: v,
      category: categories[v.categoryExternalId],
      progress: saved[v.externalId],
      watched: watched,
      autofocus: i == 0,
      trailing: downloads ? DownloadButton(movieEntry(v)) : null,
      onPlay: (resume) => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) =>
              VodPlayerScreen(queue: [movieEntry(v)], index: 0, resume: resume),
        ),
      ),
    );
    final shown = versions.length > 4 ? 3 : versions.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SectionTitle(
          versions.length == 1 ? 'Version' : '${versions.length} versions',
        ),
        // The first ones (the user's languages come first); the others
        // folded when there are many, so that the page stays short.
        for (final (i, v) in versions.take(shown).indexed) tile(i, v),
        if (versions.length > shown)
          ExpansionTile(
            tilePadding: const EdgeInsets.symmetric(horizontal: 12),
            title: Text(
              versions.length - shown == 1
                  ? '1 autre version'
                  : '${versions.length - shown} autres versions',
            ),
            children: [
              for (final (i, v) in versions.skip(shown).indexed)
                tile(shown + i, v),
            ],
          ),
      ],
    );
  }
}

/// A film to play: its title as on its page, not the provider's.
VodEntry movieEntry(CatalogItem v) => VodEntry(
  sourceId: v.sourceId,
  kind: ContentKind.movie,
  externalId: v.externalId,
  groupKey: v.groupKey,
  title: v.renamed ? v.title : v.tmdb?.title ?? v.title,
  subtitle: versionLabel(v),
  container: v.container,
  url: v.url,
  watch: movieTarget(v),
);

class _VersionTile extends StatelessWidget {
  const _VersionTile({
    required this.item,
    required this.onPlay,
    this.category,
    this.progress,
    this.watched = false,
    this.autofocus = false,
    this.trailing,
  });

  /// The download button, on phones and computers.
  final Widget? trailing;
  final CatalogItem item;
  final String? category;
  final PlaybackProgress? progress;
  final bool watched;
  final bool autofocus;

  /// Called with true to resume where it was left.
  final ValueChanged<bool> onPlay;

  @override
  Widget build(BuildContext context) {
    final resumable = progress?.resumable ?? false;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        children: [
          Expanded(
            child: FocusTile(
              autofocus: autofocus,
              onTap: () => onPlay(true),
              child: Row(
                children: [
                  const Icon(Icons.play_arrow, color: BtfColors.rose),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(children: [...itemTags(item)]),
                        if (category != null)
                          Text(
                            category!,
                            style: const TextStyle(
                              color: BtfColors.blush,
                              fontSize: 12,
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (resumable)
                    Text(
                      'Reprendre à ${formatPlayTime(progress!.position)}',
                      style: const TextStyle(color: BtfColors.rose),
                    )
                  else if (watched)
                    const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.check, color: BtfColors.blush, size: 18),
                        SizedBox(width: 4),
                        Text('Vu', style: TextStyle(color: BtfColors.blush)),
                      ],
                    ),
                ],
              ),
            ),
          ),
          if (resumable) ...[
            const SizedBox(width: 8),
            TextButton(
              onPressed: () => onPlay(false),
              child: const Text('Depuis le début'),
            ),
          ],
          ?trailing,
        ],
      ),
    );
  }
}

/// Languages, subtitles and quality of a version, and its category.
class _VersionLabel extends StatelessWidget {
  const _VersionLabel({required this.item, required this.category});

  final CatalogItem item;
  final String? category;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Wrap(children: [...itemTags(item)]),
      if (category case final c?)
        Text(
          c,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(color: BtfColors.blush, fontSize: 12),
        ),
    ],
  );
}

/// Xtream series: choice of version, then seasons and episodes, loaded from
/// the provider when the page opens.
class _XtreamSeries extends ConsumerWidget {
  const _XtreamSeries({
    required this.versions,
    required this.categories,
    required this.version,
    required this.onVersion,
    required this.details,
    required this.season,
    required this.onSeason,
    required this.journal,
  });

  final List<CatalogItem> versions;
  final Map<String, String> categories;
  final Map<WatchTarget, bool> journal;
  final int version;
  final ValueChanged<int> onVersion;
  final AsyncValue<SeriesDetails?> details;
  final int? season;
  final ValueChanged<int> onSeason;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final current = versions[version.clamp(0, versions.length - 1)];
    final children = <Widget>[
      // Like a movie: one line per version, with its languages, subtitles,
      // quality and category; the chosen one shows its episodes.
      _SectionTitle(
        versions.length == 1 ? 'Version' : '${versions.length} versions',
      ),
      // Many versions: side by side, so that the episodes stay in sight.
      if (versions.length > 3)
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final (i, v) in versions.indexed)
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 260),
                child: FocusTile(
                  autofocus: i == version,
                  selected: i == version,
                  onTap: () => onVersion(i),
                  child: _VersionLabel(
                    item: v,
                    category: categories[v.categoryExternalId],
                  ),
                ),
              ),
          ],
        )
      else
        for (final (i, v) in versions.indexed)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: FocusTile(
              autofocus: i == version,
              selected: i == version,
              onTap: () => onVersion(i),
              child: Row(
                children: [
                  Icon(
                    i == version
                        ? Icons.radio_button_checked
                        : Icons.radio_button_unchecked,
                    color: BtfColors.rose,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _VersionLabel(
                      item: v,
                      category: categories[v.categoryExternalId],
                    ),
                  ),
                ],
              ),
            ),
          ),
      const SizedBox(height: 20),
    ];
    switch (details) {
      case AsyncData(value: final d?) when d.seasons.isNotEmpty:
        final seasons = d.seasons.keys.toList();
        final store = ref.watch(catalogStoreProvider);
        final saved = store.progressOfWork(current.sourceId, current.groupKey);
        final lastWatched = saved.values
            .where((p) => p.parentId == current.externalId)
            .fold<PlaybackProgress?>(
              null,
              (a, b) => a == null || b.updatedAt.isAfter(a.updatedAt) ? b : a,
            );
        final episodes = [for (final s in seasons) ...d.seasons[s]!];
        // Seen here or marked in the tracker (the journal).
        final next = nextEpisode(
          [for (final e in episodes) e.id],
          [
            for (final e in episodes)
              isWatched(
                journal,
                episodeTarget(current, e.season, e.number),
                saved[e.id],
              ),
          ],
          lastWatched?.resumable ?? false ? lastWatched!.externalId : null,
        );
        // Default season: the one of the next episode, else of the last one
        // played.
        final shown = season != null && d.seasons.containsKey(season)
            ? season!
            : next != null
            ? episodes[next.index].season
            : seasons.firstWhere(
                (s) =>
                    d.seasons[s]!.any((e) => e.id == lastWatched?.externalId),
                orElse: () => seasons.first,
              );
        // Titles and summaries in the user's language, from TMDB, when the
        // provider has them only in English.
        final tmdbId = current.tmdb?.id;
        final translated = tmdbId == null
            ? const <int, TmdbEpisode>{}
            : ref.watch(tmdbSeasonProvider((tmdbId, shown))).value ??
                  const <int, TmdbEpisode>{};
        TmdbEpisode? tmdbOf(SeriesEpisode e) =>
            e.season == shown ? translated[e.number] : null;
        String titleOf(SeriesEpisode e) => tmdbOf(e)?.name ?? e.title;
        final queue = [
          for (final s in seasons)
            for (final e in d.seasons[s]!)
              VodEntry(
                sourceId: current.sourceId,
                kind: ContentKind.episode,
                externalId: e.id,
                groupKey: current.groupKey,
                title: current.title,
                subtitle: '${e.code} · ${titleOf(e)}',
                container: e.container,
                parentId: current.externalId,
                watch: episodeTarget(current, e.season, e.number),
              ),
        ];
        VodEntry entryOf(SeriesEpisode e) =>
            queue.firstWhere((q) => q.externalId == e.id);
        bool seen(VodEntry q) =>
            isWatched(journal, q.watch, saved[q.externalId]);
        void play(int index, {bool resume = true}) =>
            Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) =>
                    VodPlayerScreen(queue: queue, index: index, resume: resume),
              ),
            );
        children.addAll([
          if (next != null) ...[
            Align(
              alignment: Alignment.centerLeft,
              child: FocusTile(
                autofocus: versions.length == 1,
                selected: true,
                onTap: () => play(next.index),
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 10,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.play_arrow, color: BtfColors.rose),
                    const SizedBox(width: 8),
                    Text(
                      '${next.resume ? 'Reprendre' : 'Épisode suivant'} · '
                      '${queue[next.index].subtitle}',
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
          ],
          _AllWatchedButton(series: current, entries: queue, isWatched: seen),
          if (seasons.length > 1) ...[
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final s in seasons)
                  _Chip(
                    label: seasonLabel(s, [
                      for (final e in d.seasons[s]!) seen(entryOf(e)),
                    ]),
                    selected: s == shown,
                    autofocus: false,
                    onTap: () => onSeason(s),
                  ),
              ],
            ),
            const SizedBox(height: 16),
          ],
          for (final (i, e) in d.seasons[shown]!.indexed)
            _EpisodeTile(
              code: e.code,
              title: titleOf(e),
              plot: tmdbOf(e)?.overview ?? e.plot,
              // TMDB first: the provider's address is often dead.
              image: tmdbOf(e)?.stillUrl ?? e.image,
              duration: e.duration,
              progress: saved[e.id],
              watched: isWatched(journal, entryOf(e).watch, saved[e.id]),
              trailing: ref.watch(formFactorProvider).isTv
                  ? null
                  : DownloadButton(entryOf(e)),
              onActions: (watched) => _episodeActions(
                context,
                ref,
                entry: entryOf(e),
                watched: watched,
                season: [for (final x in d.seasons[shown]!) entryOf(x)],
                upTo: queue.sublist(
                  0,
                  queue.indexWhere((q) => q.externalId == e.id) + 1,
                ),
                isWatched: (q) =>
                    isWatched(journal, q.watch, saved[q.externalId]),
                onPlayFromStart: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => VodPlayerScreen(
                      queue: queue,
                      index: queue.indexWhere((q) => q.externalId == e.id),
                      resume: false,
                    ),
                  ),
                ),
              ),
              autofocus:
                  versions.length == 1 &&
                  seasons.length == 1 &&
                  next == null &&
                  (lastWatched == null
                      ? i == 0
                      : e.id == lastWatched.externalId),
              onPlay: (resume) => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => VodPlayerScreen(
                    queue: queue,
                    index: queue.indexWhere((q) => q.externalId == e.id),
                    resume: resume,
                  ),
                ),
              ),
            ),
        ]);
      case AsyncData():
        children.add(const Text('Aucun épisode chez le fournisseur.'));
      case AsyncError(:final error):
        children.add(
          Text(
            'Épisodes indisponibles : $error',
            style: const TextStyle(color: Colors.redAccent),
          ),
        );
      default:
        children.add(const SkeletonList(count: 4, leading: 0));
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    );
  }
}

/// M3U series: the episodes are catalog entries, every version listed.
class _M3uEpisodes extends ConsumerWidget {
  const _M3uEpisodes({required this.versions, required this.journal});

  final List<CatalogItem> versions;
  final Map<WatchTarget, bool> journal;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final episodes = [...versions]
      ..sort((a, b) {
        final s = (a.season ?? 0).compareTo(b.season ?? 0);
        if (s != 0) return s;
        return (a.episode ?? 0).compareTo(b.episode ?? 0);
      });
    final store = ref.watch(catalogStoreProvider);
    final saved = store.progressOfWork(
      versions.first.sourceId,
      versions.first.groupKey,
    );
    final queue = [
      for (final e in episodes) playlistEpisode(e, versions.first),
    ];
    bool watchedOf(VodEntry q) =>
        isWatched(journal, q.watch, saved[q.externalId]);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SectionTitle('${episodes.length} épisodes'),
        _AllWatchedButton(
          series: versions.first,
          entries: queue,
          isWatched: watchedOf,
        ),
        for (final (i, e) in episodes.indexed)
          _EpisodeTile(
            code: episodeCode(e),
            title: versionLabel(e),
            progress: saved[e.externalId],
            watched: watchedOf(queue[i]),
            trailing: ref.watch(formFactorProvider).isTv
                ? null
                : DownloadButton(queue[i]),
            onActions: (watched) => _episodeActions(
              context,
              ref,
              entry: queue[i],
              watched: watched,
              season: [
                for (final (j, x) in episodes.indexed)
                  if (x.season == e.season) queue[j],
              ],
              upTo: queue.sublist(0, i + 1),
              isWatched: watchedOf,
              onPlayFromStart: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) =>
                      VodPlayerScreen(queue: queue, index: i, resume: false),
                ),
              ),
            ),
            autofocus: i == 0,
            onPlay: (resume) => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) =>
                    VodPlayerScreen(queue: queue, index: i, resume: resume),
              ),
            ),
          ),
      ],
    );
  }
}

/// « Série entièrement vue »: every episode at once, those TMDB knows and
/// the playlist lacks included. Gone once everything is watched.
class _AllWatchedButton extends ConsumerWidget {
  const _AllWatchedButton({
    required this.series,
    required this.entries,
    required this.isWatched,
  });

  final CatalogItem series;
  final List<VodEntry> entries;
  final bool Function(VodEntry) isWatched;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (entries.every(isWatched)) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Align(
        alignment: Alignment.centerLeft,
        child: OutlinedButton.icon(
          icon: const Icon(Icons.done_all),
          label: const Text('Série entièrement vue'),
          onPressed: () => _mark(context, ref),
        ),
      ),
    );
  }

  Future<void> _mark(BuildContext context, WidgetRef ref) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Série entièrement vue ?'),
        content: const Text(
          'Tous les épisodes déjà sortis seront marqués comme vus.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Annuler'),
          ),
          FilledButton(
            autofocus: true,
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Marquer vue'),
          ),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    final store = ref.read(catalogStoreProvider);
    final revision = ref.read(userDataRevisionProvider.notifier);
    final device = ref.read(deviceNameProvider);
    final tmdb = series.tmdb;
    final show = tmdb == null ? null : await readShow(ref, tmdb.id);
    final now = DateTime.now();
    if (tmdb != null) {
      final states = store.watchStates(tmdb.id);
      final title = tmdb.title ?? series.title;
      store
        ..mergeWatchEvents([
          for (final t in {
            for (final q in entries) ?q.watch,
            for (final e in show?.episodes ?? const <ShowEpisode>[])
              if (e.airedBy(now))
                WatchTarget.episode(tmdb.id, e.season, e.number),
          })
            if (states[t] != true)
              newWatchEvent(
                t,
                device: device,
                title:
                    '$title · S${twoDigits(t.season!)}'
                    'E${twoDigits(t.episode!)}',
                at: now,
              ),
        ])
        ..followSeries(
          tmdb.id,
          title: title,
          originalTitle: tmdb.originalTitle,
          year: tmdb.year,
          poster: tmdb.poster,
        );
    }
    // The position: the only trace without a TMDB entry, else only to take
    // an episode begun out of « Continuer ».
    final saved = store.progressOfWork(series.sourceId, series.groupKey);
    for (final q in entries) {
      if (q.watch != null && !(saved[q.externalId]?.resumable ?? false)) {
        continue;
      }
      store.saveProgress(
        PlaybackProgress(
          sourceId: q.sourceId,
          kind: q.kind,
          externalId: q.externalId,
          groupKey: q.groupKey,
          label: [q.title, ?q.subtitle].join(' · '),
          parentId: q.parentId,
          position: const Duration(minutes: 1),
          duration: const Duration(minutes: 1),
          updatedAt: now,
        ),
      );
    }
    revision.bump();
  }
}

class _EpisodeTile extends StatelessWidget {
  const _EpisodeTile({
    required this.code,
    required this.title,
    required this.onPlay,
    required this.onActions,
    this.plot,
    this.image,
    this.duration,
    this.progress,
    this.watched = false,
    this.autofocus = false,
    this.trailing,
  });

  final Duration? duration;

  /// The download button, on phones and computers.
  final Widget? trailing;

  /// Opens the episode menu (play from the start, mark watched…).
  final ValueChanged<bool> onActions;
  final bool watched;
  final String code;
  final String title;
  final String? plot;
  final String? image;
  final PlaybackProgress? progress;
  final bool autofocus;
  final ValueChanged<bool> onPlay;

  @override
  Widget build(BuildContext context) {
    final p = progress;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: FocusTile(
        autofocus: autofocus,
        onTap: () => onPlay(true),
        onLongPress: () => onActions(watched),
        child: Row(
          children: [
            if (image != null)
              Padding(
                padding: const EdgeInsets.only(right: 12),
                child: SizedBox(
                  width: 120,
                  height: 68,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: Poster(url: image, title: code),
                  ),
                ),
              ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    [
                      code,
                      title,
                      if (duration case final d? when d.inMinutes > 0)
                        sleepLabel(d),
                    ].join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (plot != null)
                    Text(
                      plot!,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: BtfColors.blush,
                        fontSize: 12,
                      ),
                    ),
                  if (p != null) ...[
                    const SizedBox(height: 4),
                    LinearProgressIndicator(
                      value: p.fraction,
                      minHeight: 3,
                      color: p.finished ? BtfColors.blush : BtfColors.rose,
                    ),
                  ],
                ],
              ),
            ),
            if (watched)
              const Padding(
                padding: EdgeInsets.only(left: 12),
                child: Icon(Icons.check, color: BtfColors.blush),
              ),
            ?trailing,
          ],
        ),
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({
    required this.label,
    required this.selected,
    required this.onTap,
    this.autofocus = false,
  });

  final String label;
  final bool selected;
  final bool autofocus;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => FocusTile(
    autofocus: autofocus,
    selected: selected,
    onTap: onTap,
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
    child: Text(label),
  );
}

/// Menu of an episode: play from the start, mark it (or the season, or every
/// episode up to it) watched or not.
Future<void> _episodeActions(
  BuildContext context,
  WidgetRef ref, {
  required VodEntry entry,
  required bool watched,
  required List<VodEntry> season,
  required List<VodEntry> upTo,
  required bool Function(VodEntry) isWatched,
  required VoidCallback onPlayFromStart,
}) {
  final messenger = ScaffoldMessenger.maybeOf(context);
  void mark(Iterable<VodEntry> entries, bool value) {
    if (entries.any((q) => q.watch == null)) {
      messenger?.showSnackBar(
        const SnackBar(
          content: Text(
            'Sans fiche TMDB, ce visionnage reste dans cette playlist et '
            'n’entre pas dans le journal.',
          ),
        ),
      );
    }
    for (final q in entries) {
      if (isWatched(q) == value) continue;
      setWatched(
        ref,
        watched: value,
        target: q.watch,
        title: [q.title, ?q.subtitle?.split(' · ').first].join(' · '),
        sourceId: q.sourceId,
        kind: q.kind,
        externalId: q.externalId,
        groupKey: q.groupKey,
        label: [q.title, ?q.subtitle].join(' · '),
        parentId: q.parentId,
      );
    }
  }

  return showActions(context, entry.subtitle ?? entry.title, [
    EditAction(Icons.replay, 'Lire depuis le début', onPlayFromStart),
    EditAction(
      watched ? Icons.remove_done : Icons.done,
      watched ? 'Marquer comme non vu' : 'Marquer comme vu',
      () => mark([entry], !watched),
    ),
    if (upTo.length > 1)
      EditAction(
        Icons.playlist_add_check,
        'Vu jusqu’ici',
        () => mark(upTo, true),
      ),
    if (season.any((q) => !isWatched(q)))
      EditAction(Icons.done_all, 'Marquer la saison comme vue', () {
        mark(season, true);
      })
    else
      EditAction(Icons.remove_done, 'Marquer la saison comme non vue', () {
        mark(season, false);
      }),
    if (!ref.read(formFactorProvider).isTv)
      EditAction(Icons.download_outlined, 'Télécharger la saison', () {
        ref.read(downloadsProvider.notifier).add(season);
        messenger?.showSnackBar(
          SnackBar(
            content: Text(
              '${season.length} épisode${season.length > 1 ? 's' : ''} '
              'ajouté${season.length > 1 ? 's' : ''} aux téléchargements',
            ),
          ),
        );
      }),
  ]);
}

/// The episode to play next among [ids], in order: the one left in the
/// middle ([inProgress]), else the first not [seen] after the last one
/// seen. Null when nothing was seen yet, or everything was.
({int index, bool resume})? nextEpisode(
  List<String> ids,
  List<bool> seen,
  String? inProgress,
) {
  if (inProgress != null) {
    final i = ids.indexOf(inProgress);
    if (i >= 0) return (index: i, resume: true);
  }
  final last = seen.lastIndexOf(true);
  if (last < 0) return null;
  final i = seen.indexOf(false, last + 1);
  return i < 0 ? null : (index: i, resume: false);
}

/// « Saison 2 », « Saison 2 · 3 à voir » once started, « Saison 1 ✓ » when
/// every episode is seen.
String seasonLabel(int season, List<bool> seen) {
  final left = seen.where((s) => !s).length;
  if (seen.isNotEmpty && left == 0) return 'Saison $season ✓';
  if (left < seen.length) return 'Saison $season · $left à voir';
  return 'Saison $season';
}
