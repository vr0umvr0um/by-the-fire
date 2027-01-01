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
import '../data/source_setup.dart' show unreachableReason;
import 'downloads_screen.dart';
import 'edit_actions.dart';
import 'focus_tile.dart';
import 'followed_screen.dart' show readShow;
import 'home_rows.dart' show CardRow, CardTile;
import 'live_screen.dart';
import 'person_screen.dart';
import 'player_extras.dart' show sleepLabel;
import 'screen_message.dart';
import 'tmdb_correction.dart';
import 'vod_player_screen.dart';
import 'work_showcase.dart';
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

void openWork(BuildContext context, CatalogItem item) =>
    Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => WorkScreen(item: item)));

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
  /// Selected version of a series.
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
        body: const ScreenMessage('Ce titre n’est plus disponible.'),
      );
    }
    final categories = store.categoryNames(_item.sourceId, _item.kind);
    final journal = versions.first.tmdb == null
        ? const <WatchTarget, bool>{}
        : store.watchStates(versions.first.tmdb!.id);
    final lead = versions.first;
    final favorite = store.isFavorite(
      _item.sourceId,
      _item.kind,
      _item.groupKey,
    );

    final ({String? plot, String? original, String? genre, double? rating})
    info;
    final tv = ref.watch(formFactorProvider).isTv;
    Widget? body;
    // On a TV, in the header: what one most often came for.
    Widget? play;
    switch (_item.kind) {
      case ContentKind.movie:
        final details = ref
            .watch(movieDetailsProvider((source.id, lead.externalId)))
            .value;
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
        if (tv) play = _moviePlay(store, versions);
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
        final series = _XtreamSeries(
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
        body = series;
        if (tv) play = series.play(context, ref);
      case ContentKind.live || ContentKind.episode:
        info = (plot: null, original: null, genre: null, rating: null);
    }

    final mobile = ref.watch(formFactorProvider).isMobile;
    final sheet = switch (lead.tmdb) {
      final t? => ref.watch(tmdbSheetProvider((_listKind(lead), t.id))).value,
      null => null,
    };
    final header = _Header(
      play: play,
      tv: tv,
      trailer: sheet?.trailerUrl,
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
    final page = ListView(
      padding: EdgeInsets.fromLTRB(20, tv ? 0 : 20, 20, 20),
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
    );
    final scaffold = Scaffold(
      backgroundColor: tv ? Colors.transparent : null,
      // The same title as the header: TMDB's, in the user's language.
      appBar: AppBar(
        backgroundColor: tv ? Colors.transparent : null,
        title: Text(lead.renamed ? lead.title : lead.tmdb?.title ?? lead.title),
      ),
      body: page,
    );
    if (!tv) return scaffold;
    return ColoredBox(
      color: Theme.of(context).scaffoldBackgroundColor,
      child: Stack(
        fit: StackFit.expand,
        children: [WorkBackdrop(lead.tmdb?.backdropUrl), scaffold],
      ),
    );
  }

  /// The version left in the middle last, else the first one (the user's
  /// languages come first).
  Widget _moviePlay(CatalogStore store, List<CatalogItem> versions) {
    final saved = store.progressOfWork(_item.sourceId, _item.groupKey);
    PlaybackProgress? begun;
    var version = versions.first;
    for (final v in versions) {
      final p = saved[v.externalId];
      if (p == null || !p.resumable) continue;
      if (begun == null || p.updatedAt.isAfter(begun.updatedAt)) {
        begun = p;
        version = v;
      }
    }
    return _PlayButton(
      begun == null ? 'Lire' : 'Reprendre à ${formatPlayTime(begun.position)}',
      onPressed: () => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) =>
              VodPlayerScreen(queue: [movieEntry(version)], index: 0),
        ),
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
            // Watched: a version left in the middle is not to be resumed.
            for (final p in saved.values) {
              if (watched ? target == null : !p.finished) {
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
              image: Poster.of(item),
              title: item.renamed ? item.title : item.tmdb?.title ?? item.title,
              line: (item.tmdb?.year ?? item.year)?.toString(),
              onTap: () => openWork(context, item),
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
    this.tv = false,
    this.play,
    this.inList,
    this.onList,
    this.myRating,
    this.onRate,
    this.trailer,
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
  final String? original;
  final String? genre;
  final double? rating;
  final String? plot;
  final bool favorite;
  final VoidCallback onFavorite;
  final VoidCallback onEdit;
  final bool compact;

  /// Icons alone, their name under the one focused.
  final bool tv;

  /// Before the other buttons.
  final Widget? play;

  @override
  Widget build(BuildContext context) {
    final facts = [
      if ((item.tmdb?.year ?? item.year) != null)
        '${item.tmdb?.year ?? item.year}',
      ?genre,
      // 0 and a perfect 10 are placeholders of the provider (or a handful
      // of votes), not ratings.
      if (rating != null && rating! > 0 && rating! < 10)
        '★ ${rating!.toStringAsFixed(1).replaceAll('.', ',')}',
    ].join(' · ');
    Widget action(
      IconData icon,
      String label,
      VoidCallback? onPressed, {
      bool on = false,
    }) => tv
        ? _IconAction(icon, label, onPressed, on: on)
        : OutlinedButton.icon(
            icon: Icon(icon, color: on ? BtfColors.rose : null),
            label: Text(label),
            onPressed: onPressed,
          );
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
          // Short lines: read from a couch.
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: Text(
              plot!,
              maxLines: tv ? 5 : 8,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            ?play,
            action(
              favorite ? Icons.star : Icons.star_border,
              favorite ? 'Dans mes favoris' : 'Ajouter aux favoris',
              onFavorite,
              on: favorite,
            ),
            if (inList case final inList?) ...[
              action(
                inList ? Icons.bookmark : Icons.bookmark_border,
                inList ? 'Dans ma liste' : 'Ajouter à ma liste',
                onList,
                on: inList,
              ),
              action(
                myRating == null ? Icons.thumb_up_outlined : Icons.thumb_up,
                myRating == null ? 'Noter' : 'Ma note : $myRating/10',
                onRate,
                on: myRating != null,
              ),
            ],
            if (trailer case final url?)
              action(
                Icons.smart_display_outlined,
                'Bande-annonce',
                () => _openTrailer(context, url),
              ),
            action(Icons.edit_outlined, 'Modifier', onEdit),
          ],
        ),
      ],
    );
    final poster = SizedBox(
      width: compact ? 110 : 200,
      child: AspectRatio(
        aspectRatio: 2 / 3,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: Poster.of(item),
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

Future<void> _openTrailer(BuildContext context, Uri url) async {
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
          'Impossible d’ouvrir la bande-annonce : ni SmartTube, ni YouTube, '
          'ni navigateur sur cet appareil.',
        ),
      ),
    );
  }
}

/// « Lire », « Reprendre… »: large, and where the remote arrives.
class _PlayButton extends StatelessWidget {
  const _PlayButton(
    this.label, {
    required this.onPressed,
    this.icon = Icons.play_arrow,
  });

  final String label;
  final IconData icon;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(maxWidth: 420),
    child: FilledButton.icon(
      autofocus: true,
      style: FilledButton.styleFrom(
        minimumSize: const Size(160, 48),
        textStyle: Theme.of(context).textTheme.titleMedium,
      ).merge(focusRing),
      icon: Icon(icon, size: 28),
      label: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
      onPressed: onPressed,
    ),
  );
}

/// An icon whose name is written under it when the remote is on it.
class _IconAction extends StatefulWidget {
  const _IconAction(this.icon, this.label, this.onPressed, {required this.on});

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final bool on;

  @override
  State<_IconAction> createState() => _IconActionState();
}

class _IconActionState extends State<_IconAction> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onFocusChange: (focused) => setState(() => _focused = focused),
        child: IconButton(
          constraints: const BoxConstraints.tightFor(width: 48, height: 48),
          tooltip: widget.label,
          icon: Icon(widget.icon, color: widget.on ? BtfColors.rose : null),
          onPressed: widget.onPressed,
        ),
      ),
      SizedBox(
        width: 48,
        height: MediaQuery.textScalerOf(context).scale(20),
        child: _focused
            ? OverflowBox(
                maxWidth: double.infinity,
                child: ExcludeSemantics(
                  child: Text(
                    widget.label,
                    style: const TextStyle(
                      color: BtfColors.blush,
                      fontSize: 12,
                    ),
                  ),
                ),
              )
            : null,
      ),
    ],
  );
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);
  final String text;

  @override
  Widget build(BuildContext context) =>
      SectionTitle(text, padding: const EdgeInsets.only(bottom: 8));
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
      // On a TV, the focus starts on « Lire », above.
      autofocus: i == 0 && downloads,
      trailing: downloads ? DownloadButton(movieEntry(v)) : null,
      onPlay: (resume) => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) =>
              VodPlayerScreen(queue: [movieEntry(v)], index: 0, resume: resume),
        ),
      ),
    );
    // The first ones (the user's languages come first) and those begun; the
    // others folded when there are many, so that the page stays short.
    final folded = {
      if (versions.length > 4)
        for (final v in versions.skip(3))
          if (!(saved[v.externalId]?.resumable ?? false)) v,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SectionTitle(
          versions.length == 1 ? 'Version' : '${versions.length} versions',
        ),
        for (final (i, v) in versions.indexed)
          if (!folded.contains(v)) tile(i, v),
        if (folded.isNotEmpty)
          ExpansionTile(
            tilePadding: const EdgeInsets.symmetric(horizontal: 12),
            title: Text(
              folded.length == 1
                  ? '1 autre version'
                  : '${folded.length} autres versions',
            ),
            children: [
              for (final (i, v) in versions.indexed)
                if (folded.contains(v)) tile(i, v),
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
      child: LayoutBuilder(
        builder: (context, box) {
          final narrow = box.maxWidth < 480;
          final resume = resumable
              ? Text(
                  'Reprendre à ${formatPlayTime(progress!.position)}',
                  style: const TextStyle(color: BtfColors.rose),
                )
              : null;
          final restart = resumable
              ? TextButton(
                  onPressed: () => onPlay(false),
                  child: const Text('Depuis le début'),
                )
              : null;
          final line = Row(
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
                            if (narrow) ?resume,
                          ],
                        ),
                      ),
                      if (!narrow) ?resume,
                      if (!resumable && watched)
                        const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.check, color: BtfColors.blush, size: 18),
                            SizedBox(width: 4),
                            Text(
                              'Vu',
                              style: TextStyle(color: BtfColors.blush),
                            ),
                          ],
                        ),
                    ],
                  ),
                ),
              ),
              if (!narrow && restart != null) ...[
                const SizedBox(width: 8),
                restart,
              ],
              ?trailing,
            ],
          );
          if (!narrow || restart == null) return line;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [line, restart],
          );
        },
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

typedef _SeriesPlan = ({
  Map<String, PlaybackProgress> saved,
  PlaybackProgress? lastWatched,
  ({int index, bool resume})? next,
  int shown,
  TmdbEpisode? Function(SeriesEpisode) tmdbOf,
  List<VodEntry> queue,
});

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
    final tv = ref.watch(formFactorProvider).isTv;
    final children = <Widget>[..._versionPicker(focus: !tv)];
    switch (details) {
      case AsyncData(value: final d?) when d.seasons.isNotEmpty:
        children.addAll(_episodes(context, ref, current, d));
      case AsyncData():
        children.add(const Text('Aucun épisode chez le fournisseur.'));
      case AsyncError(:final error):
        children.add(
          Text(
            'Épisodes indisponibles, serveur injoignable : '
            '${unreachableReason(error)}.',
            style: const TextStyle(color: BtfColors.error),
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

  List<Widget> _versionPicker({required bool focus}) => [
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
                autofocus: focus && i == version,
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
            autofocus: focus && i == version,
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

  /// « Reprendre », « Épisode suivant » or the first episode, for the header.
  Widget? play(BuildContext context, WidgetRef ref) {
    final current = versions[version.clamp(0, versions.length - 1)];
    switch (details) {
      case AsyncData(value: final d?) when d.seasons.isNotEmpty:
        final (:next, :queue, saved: _, lastWatched: _, shown: _, tmdbOf: _) =
            _plan(ref, current, d);
        final index = next?.index ?? 0;
        final what = next == null
            ? 'Lire'
            : next.resume
            ? 'Reprendre'
            : 'Épisode suivant';
        return _PlayButton(
          '$what · ${queue[index].subtitle}',
          onPressed: () => _open(context, queue, index),
        );
      case AsyncData():
        return null;
      case AsyncError():
        return _PlayButton(
          'Réessayer',
          icon: Icons.refresh,
          onPressed: () => ref.invalidate(
            seriesDetailsProvider((current.sourceId, current.externalId)),
          ),
        );
      default:
        return _PlayButton('Chargement…', onPressed: () {});
    }
  }

  void _open(
    BuildContext context,
    List<VodEntry> queue,
    int index, {
    bool resume = true,
  }) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) =>
          VodPlayerScreen(queue: queue, index: index, resume: resume),
    ),
  );

  /// What was seen, what comes next and the season shown.
  _SeriesPlan _plan(WidgetRef ref, CatalogItem current, SeriesDetails d) {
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
      lastPlayed: lastWatched?.externalId,
    );
    // Default season: the one of the next episode, else of the last one
    // played.
    final shown = season != null && d.seasons.containsKey(season)
        ? season!
        : next != null
        ? episodes[next.index].season
        : seasons.firstWhere(
            (s) => d.seasons[s]!.any((e) => e.id == lastWatched?.externalId),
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
    return (
      saved: saved,
      lastWatched: lastWatched,
      next: next,
      shown: shown,
      tmdbOf: tmdbOf,
      queue: queue,
    );
  }

  List<Widget> _episodes(
    BuildContext context,
    WidgetRef ref,
    CatalogItem current,
    SeriesDetails d,
  ) {
    final tv = ref.watch(formFactorProvider).isTv;
    final seasons = d.seasons.keys.toList();
    final (:saved, :lastWatched, :next, :shown, :tmdbOf, :queue) = _plan(
      ref,
      current,
      d,
    );
    String titleOf(SeriesEpisode e) => tmdbOf(e)?.name ?? e.title;
    int indexOf(SeriesEpisode e) =>
        queue.indexWhere((q) => q.externalId == e.id);
    VodEntry entryOf(SeriesEpisode e) => queue[indexOf(e)];
    bool seen(VodEntry q) => isWatched(journal, q.watch, saved[q.externalId]);
    void play(int index, {bool resume = true}) =>
        _open(context, queue, index, resume: resume);
    return [
      if (next != null && !tv) ...[
        Align(
          alignment: Alignment.centerLeft,
          child: FocusTile(
            autofocus: versions.length == 1,
            selected: true,
            onTap: () => play(next.index),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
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
          watched: seen(entryOf(e)),
          trailing: ref.watch(formFactorProvider).isTv
              ? null
              : DownloadButton(entryOf(e)),
          onActions: (watched) => _episodeActions(
            context,
            ref,
            entry: entryOf(e),
            watched: watched,
            season: [for (final x in d.seasons[shown]!) entryOf(x)],
            upTo: queue.sublist(0, indexOf(e) + 1),
            isWatched: seen,
            onPlayFromStart: () => play(indexOf(e), resume: false),
          ),
          autofocus:
              !tv &&
              versions.length == 1 &&
              seasons.length == 1 &&
              next == null &&
              (lastWatched == null ? i == 0 : e.id == lastWatched.externalId),
          onPlay: (resume) => play(indexOf(e), resume: resume),
        ),
    ];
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
    final ok = await confirm(
      context,
      title: 'Série entièrement vue ?',
      text: 'Tous les épisodes déjà sortis seront marqués comme vus.',
      action: 'Marquer vue',
    );
    if (!ok || !context.mounted) return;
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
/// seen; everything seen, the one after [lastPlayed] (watched again). Null
/// when nothing was seen yet, or everything was, up to the end.
({int index, bool resume})? nextEpisode(
  List<String> ids,
  List<bool> seen,
  String? inProgress, {
  String? lastPlayed,
}) {
  if (inProgress != null) {
    final i = ids.indexOf(inProgress);
    if (i >= 0) return (index: i, resume: true);
  }
  final last = seen.lastIndexOf(true);
  if (last < 0) return null;
  final i = seen.indexOf(false, last + 1);
  if (i >= 0) return (index: i, resume: false);
  final again = lastPlayed == null ? 0 : ids.indexOf(lastPlayed) + 1;
  return again > 0 && again < ids.length ? (index: again, resume: false) : null;
}

/// « Saison 2 », « Saison 2 · 3 à voir » once started, « Saison 1 ✓ » when
/// every episode is seen.
String seasonLabel(int season, List<bool> seen) {
  final left = seen.where((s) => !s).length;
  if (seen.isNotEmpty && left == 0) return 'Saison $season ✓';
  if (left < seen.length) return 'Saison $season · $left à voir';
  return 'Saison $season';
}
