import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_ui/btf_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/providers.dart';
import '../data/watch.dart';
import 'category_browser.dart';
import 'edit_actions.dart';
import 'focus_tile.dart';
import 'vod_player_screen.dart';
import 'work_screen.dart';

/// The films of [ids] one after the other, in this order.
List<VodEntry> movieQueue(CatalogStore store, List<int> ids) => [
  for (final v in store.itemsByIds(ids)) movieEntry(v),
];

/// Films or Séries tab: categories, then a grid of posters, one per work.
/// Poster size: 'small', 'large', or unset for the usual one.
const posterSizeKey = 'tv.posterSize';

class WorksScreen extends ConsumerWidget {
  const WorksScreen({super.key, required this.series});

  /// Séries tab (Xtream series or M3U episodes) rather than Films.
  final bool series;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final source = ref.watch(activeSourceProvider);
    ref.watch(catalogRevisionProvider);
    ref.watch(userDataRevisionProvider);
    if (source == null) return const SizedBox.shrink();
    final kind = series ? seriesKindOf(source) : ContentKind.movie;
    final store = ref.watch(catalogStoreProvider);
    if (!store.hasItems(source.id, kind, includeHidden: true)) {
      final running =
          ref.watch(importControllerProvider)[source.id]?.running ?? false;
      return Center(
        child: Text(
          running
              ? 'Chargement…'
              : series
              ? 'Aucune série dans cette source.'
              : 'Aucun film dans cette source.',
        ),
      );
    }
    final progressKind = series ? ContentKind.episode : ContentKind.movie;
    final started = store
        .continueWatching(source.id)
        .where((p) => p.kind == progressKind)
        .length;
    final favorites = store.favoriteWorkIds(source.id, kind).length;
    return CategoryBrowser(
      categories: [
        if (started > 0)
          BrowseCategory(
            continueKey,
            'En cours',
            count: started,
            icon: Icons.play_circle_outline,
          ),
        if (favorites > 0)
          BrowseCategory(
            favoritesKey,
            'Favoris',
            count: favorites,
            icon: Icons.star,
          ),
        if (store.hasAddedDates(source.id, kind))
          const BrowseCategory(
            newKey,
            'Nouveautés',
            icon: Icons.fiber_new_outlined,
          ),
        BrowseCategory(allKey, series ? 'Toutes les séries' : 'Tous les films'),
        for (final c in ref.watch(categoriesProvider((source.id, kind))))
          BrowseCategory(c.externalId, c.name, count: c.itemCount),
      ],
      builder: (context, c) =>
          _WorkList(sourceId: source.id, kind: kind, category: c),
    );
  }
}

class _WorkList extends ConsumerWidget {
  const _WorkList({
    required this.sourceId,
    required this.kind,
    required this.category,
  });

  final int sourceId;
  final ContentKind kind;
  final BrowseCategory category;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final store = ref.watch(catalogStoreProvider);
    switch (category.key) {
      case continueKey:
        ref.watch(userDataRevisionProvider);
        final progressKind = kind == ContentKind.movie
            ? ContentKind.movie
            : ContentKind.episode;
        final entries = [
          for (final p in store.continueWatching(sourceId))
            if (p.kind == progressKind)
              if (store.versions(sourceId, kind, p.groupKey).firstOrNull
                  case final item?)
                (item, p.fraction),
        ];
        return PosterGrid(
          count: entries.length,
          itemAt: (i) => entries[i].$1,
          progressAt: (i) => entries[i].$2,
        );
      case favoritesKey:
        ref.watch(userDataRevisionProvider);
        return _PagedGrid(store, store.favoriteWorkIds(sourceId, kind));
      case newKey:
        return switch (ref.watch(newWorkIdsProvider((sourceId, kind)))) {
          AsyncData(:final value) => _PagedGrid(store, value),
          AsyncError() => const Center(
            child: Text(
              'Impossible de lire cette liste. Mets la source à jour dans les '
              'Réglages.',
              textAlign: TextAlign.center,
            ),
          ),
          _ => SkeletonPosterGrid(
            width: ref.watch(formFactorProvider).isMobile ? 120.0 : 170.0,
          ),
        };
    }
    final ids = ref.watch(
      shownWorkIdsProvider((sourceId, kind, category.categoryId)),
    );
    final order = ref.watch(workOrderProvider);
    final setOrder = ref.read(workOrderProvider.notifier);
    return HeaderAbove(
      header: Container(
        alignment: AlignmentDirectional.centerStart,
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
        child: Wrap(
          spacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            FocusTile(
              onTap: setOrder.nextSort,
              child: Text('Tri : ${order.sort.label}'),
            ),
            FocusTile(
              onTap: ref.read(unseenOnlyProvider.notifier).toggle,
              child: Text(switch ((
                ref.watch(unseenOnlyProvider),
                kind == ContentKind.movie,
              )) {
                (false, true) => 'Vus et non vus',
                (false, false) => 'Vues et non vues',
                (true, true) => 'Non vus',
                (true, false) => 'Jamais commencées',
              }),
            ),
            FocusTile(
              onTap: setOrder.nextRating,
              child: Text(switch (order.minRating) {
                null => 'Toutes les notes',
                final r => 'Note TMDB ${r.round()} et plus',
              }),
            ),
            FocusTile(
              onTap: setOrder.nextDecade,
              child: Text(switch (order.decade) {
                null => 'Toutes les années',
                final d => 'Années ${d >= 2000 ? d : d % 100}',
              }),
            ),
            FocusTile(
              onTap: setOrder.nextLanguage,
              child: Text(switch (order.language) {
                null => 'Toutes les langues',
                final l => languageLabel(l),
              }),
            ),
            FocusTile(
              onTap: () async {
                final picked = await _pickGenre(
                  context,
                  kind == ContentKind.movie ? movieGenres : seriesGenres,
                );
                if (picked != null) setOrder.setGenre(picked.$1);
              },
              child: Text(
                [
                      ...movieGenres,
                      ...seriesGenres,
                    ].where((g) => g.$1 == order.genre).firstOrNull?.$2 ??
                    'Tous les genres',
              ),
            ),
            // A category of films, not « Tous les films »: thousands at once.
            if (kind == ContentKind.movie && category.categoryId != null)
              if (ids case AsyncData(:final value) when value.isNotEmpty)
                FocusTile(
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => VodPlayerScreen(
                        queue: movieQueue(store, value),
                        index: 0,
                        resume: false,
                      ),
                    ),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.playlist_play, size: 18),
                      SizedBox(width: 8),
                      Text('Tout lire'),
                    ],
                  ),
                ),
            if (order.sort == WorkSort.title)
              FocusTile(
                onTap: () async {
                  final letter = await _pickLetter(context);
                  if (letter != null) _gridKey.currentState?.jumpTo(letter);
                },
                child: const Text('Aller à la lettre'),
              ),
            if (ids case AsyncData(:final value))
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Text(switch ((value.length, kind == ContentKind.movie)) {
                  (0, _) => 'Aucune œuvre',
                  (1, true) => '1 film',
                  (1, false) => '1 série',
                  (final n, true) => '$n films',
                  (final n, false) => '$n séries',
                }, style: const TextStyle(color: BtfColors.blush)),
              ),
          ],
        ),
      ),
      body: switch (ids) {
        AsyncData(:final value) => _PagedGrid(store, value, key: _gridKey),
        AsyncError() => const Center(
          child: Text(
            'Impossible de lire cette liste. Mets la source à jour dans les '
            'Réglages.',
            textAlign: TextAlign.center,
          ),
        ),
        _ => SkeletonPosterGrid(
          width: ref.watch(formFactorProvider).isMobile ? 120.0 : 170.0,
        ),
      },
    );
  }
}

/// TMDB genres of films and of series (ids fixed by TMDB), and « all ».
const movieGenres = <(int?, String)>[
  (null, 'Tous les genres'),
  (28, 'Action'),
  (12, 'Aventure'),
  (16, 'Animation'),
  (35, 'Comédie'),
  (80, 'Crime'),
  (99, 'Documentaire'),
  (18, 'Drame'),
  (10751, 'Familial'),
  (14, 'Fantastique'),
  (36, 'Histoire'),
  (27, 'Horreur'),
  (10402, 'Musique'),
  (9648, 'Mystère'),
  (10749, 'Romance'),
  (878, 'Science-fiction'),
  (53, 'Thriller'),
  (10752, 'Guerre'),
  (37, 'Western'),
];
const seriesGenres = <(int?, String)>[
  (null, 'Tous les genres'),
  (10759, 'Action et aventure'),
  (16, 'Animation'),
  (35, 'Comédie'),
  (80, 'Crime'),
  (99, 'Documentaire'),
  (18, 'Drame'),
  (10751, 'Familial'),
  (10762, 'Enfants'),
  (9648, 'Mystère'),
  (10764, 'Téléréalité'),
  (10765, 'Science-fiction et fantastique'),
  (10768, 'Guerre et politique'),
  (37, 'Western'),
];

/// The genre chosen, or null when the dialog is closed.
Future<(int?, String)?> _pickGenre(
  BuildContext context,
  List<(int?, String)> genres,
) => showDialog<(int?, String)>(
  context: context,
  builder: (context) => SimpleDialog(
    title: const Text('Genre'),
    children: [
      for (final (i, g) in genres.indexed)
        ListTile(
          autofocus: i == 0,
          title: Text(g.$2),
          onTap: () => Navigator.pop(context, g),
        ),
    ],
  ),
);

/// The grid of the list shown (one at a time), for « Aller à la lettre ».
final _gridKey = GlobalKey<_PagedGridState>();

/// « # » for the start, then A to Z; null when the dialog is closed.
Future<String?> _pickLetter(BuildContext context) => showDialog<String>(
  context: context,
  builder: (context) => AlertDialog(
    title: const Text('Aller à la lettre'),
    content: SizedBox(
      width: 420,
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          for (final (i, l) in [
            '#',
            for (var c = 0x41; c <= 0x5A; c++) String.fromCharCode(c),
          ].indexed)
            SizedBox(
              width: 48,
              child: FocusTile(
                autofocus: i == 0,
                onTap: () => Navigator.pop(context, l),
                child: Center(child: Text(l)),
              ),
            ),
        ],
      ),
    ),
  ),
);

/// Grid over a list of work ids; posters are read 60 at a time.
class _PagedGrid extends StatefulWidget {
  const _PagedGrid(this.store, this.ids, {super.key});

  final CatalogStore store;
  final List<int> ids;

  @override
  State<_PagedGrid> createState() => _PagedGridState();
}

class _PagedGridState extends State<_PagedGrid> {
  static const _page = 60;
  final _pages = <int, List<CatalogItem>>{};

  @override
  void didUpdateWidget(_PagedGrid old) {
    super.didUpdateWidget(old);
    if (old.ids != widget.ids) _pages.clear();
  }

  CatalogItem? _itemAt(int i) {
    final page = _pages.putIfAbsent(i ~/ _page, () {
      final start = i ~/ _page * _page;
      final end = (start + _page).clamp(0, widget.ids.length);
      return widget.store.itemsByIds(widget.ids.sublist(start, end));
    });
    final j = i % _page;
    return j < page.length ? page[j] : null;
  }

  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// Scrolls to the first work from [letter] on (« # »: the start), in a
  /// list sorted from A to Z. A binary search: a few pages read at most.
  void jumpTo(String letter) {
    var lo = 0;
    var hi = widget.ids.length;
    final key = letter == '#' ? '' : letter.toLowerCase();
    while (lo < hi) {
      final mid = (lo + hi) ~/ 2;
      final title = foldDiacritics(_itemAt(mid)?.originalTitle ?? '');
      if (title.compareTo(key) < 0) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    final size = context.size;
    if (size == null || !_scroll.hasClients) return;
    final (:columns, :height) = PosterGridDelegate(
      maxCrossAxisExtent: PosterGrid.tileWidth(context),
    ).rows(size.width - 24);
    _scroll.jumpTo(
      (lo ~/ columns * (height + 8)).clamp(0, _scroll.position.maxScrollExtent),
    );
  }

  @override
  Widget build(BuildContext context) => PosterGrid(
    count: widget.ids.length,
    itemAt: _itemAt,
    controller: _scroll,
  );
}

/// Posters with the title in small type below.
class PosterGrid extends ConsumerWidget {
  const PosterGrid({
    super.key,
    required this.count,
    required this.itemAt,
    this.progressAt,
    this.controller,
    this.inList = false,
    this.autofocus = true,
  });

  /// One section of a longer list, which does the scrolling.
  final bool inList;

  /// The first poster takes the focus (not on a phone).
  final bool autofocus;

  /// Width of a poster: smaller on a phone, times the size chosen in the
  /// settings.
  static double tileWidth(BuildContext context) {
    final container = ProviderScope.containerOf(context);
    final base = container.read(formFactorProvider).isMobile ? 120.0 : 170.0;
    final scale = switch (container
        .read(catalogStoreProvider)
        .setting(posterSizeKey)) {
      'small' => 0.8,
      'large' => 1.25,
      _ => 1.0,
    };
    return base * scale;
  }

  final ScrollController? controller;
  final int count;
  final CatalogItem? Function(int index) itemAt;
  final double? Function(int index)? progressAt;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (count == 0) {
      return const Center(child: Text('Rien ici pour l’instant.'));
    }
    final mobile = ref.watch(formFactorProvider).isMobile;
    ref.watch(userDataRevisionProvider);
    final store = ref.watch(catalogStoreProvider);
    final width = tileWidth(context);
    return GridView.builder(
      controller: controller,
      shrinkWrap: inList,
      physics: inList ? const NeverScrollableScrollPhysics() : null,
      padding: const EdgeInsets.all(12),
      gridDelegate: PosterGridDelegate(maxCrossAxisExtent: width),
      itemCount: count,
      itemBuilder: (context, i) {
        final item = itemAt(i);
        if (item == null) return const SizedBox.shrink();
        final tmdb = item.tmdb?.id;
        return PosterTile(
          item: item,
          rating: tmdb == null
              ? null
              : store.rating(
                  item.kind == ContentKind.movie ? TmdbKind.movie : TmdbKind.tv,
                  tmdb,
                ),
          progress: progressAt?.call(i),
          watched: switch (movieTarget(item)) {
            final t? => store.watchState(t) ?? false,
            null => false,
          },
          autofocus: autofocus && i == 0 && !mobile,
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => WorkScreen(item: item)),
          ),
          onLongPress: () => _actions(context, ref, item),
        );
      },
    );
  }
}

/// Long press, right click or OK held on a poster: what can be done without
/// opening the page.
Future<void> _actions(BuildContext context, WidgetRef ref, CatalogItem item) {
  final store = ref.read(catalogStoreProvider);
  final messenger = ScaffoldMessenger.maybeOf(context);
  final favorite = store.isFavorite(item.sourceId, item.kind, item.groupKey);
  final progress = store.progressOfWork(item.sourceId, item.groupKey);
  final started = progress.values.any((p) => !p.finished);
  void changed(String message) {
    ref.read(userDataRevisionProvider.notifier).bump();
    messenger?.showSnackBar(SnackBar(content: Text(message)));
  }

  return showActions(context, item.tmdb?.title ?? item.title, [
    EditAction(
      favorite ? Icons.star : Icons.star_border,
      favorite ? 'Retirer des favoris' : 'Ajouter aux favoris',
      () {
        store.setFavorite(item.sourceId, item.kind, item.groupKey, !favorite);
        changed(favorite ? 'Retiré des favoris' : 'Ajouté aux favoris');
      },
    ),
    // An abandoned film or series leaves « En cours » (its positions are
    // forgotten; the journal is not touched).
    if (started)
      EditAction(Icons.playlist_remove, 'Retirer de « En cours »', () {
        for (final p in progress.values) {
          store.clearProgress(p.sourceId, p.kind, p.externalId);
        }
        changed('Retiré de « En cours »');
      }),
  ]);
}

class PosterTile extends StatelessWidget {
  const PosterTile({
    super.key,
    required this.item,
    required this.onTap,
    this.progress,
    this.rating,
    this.watched = false,
    this.autofocus = false,
    this.onLongPress,
  });

  final CatalogItem item;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final double? progress;

  /// The user's rating in the tracker, out of 10.
  final int? rating;

  /// A movie of the journal: a check in the corner.
  final bool watched;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    return FocusTile(
      autofocus: autofocus,
      padding: const EdgeInsets.all(4),
      onTap: onTap,
      onLongPress: onLongPress,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Flexible(
            child: AspectRatio(
              aspectRatio: 2 / 3,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Poster(url: item.poster, title: item.title),
                    if (watched)
                      const Align(
                        alignment: Alignment.topRight,
                        child: Padding(
                          padding: EdgeInsets.all(4),
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: BtfColors.night,
                              shape: BoxShape.circle,
                            ),
                            child: Padding(
                              padding: EdgeInsets.all(3),
                              child: Icon(
                                Icons.check,
                                size: 16,
                                color: BtfColors.rose,
                              ),
                            ),
                          ),
                        ),
                      ),
                    if (rating != null)
                      Align(
                        alignment: Alignment.topLeft,
                        child: Container(
                          margin: const EdgeInsets.all(4),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: BtfColors.night,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            '★ $rating',
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: BtfColors.rose,
                            ),
                          ),
                        ),
                      ),
                    if (progress != null)
                      Align(
                        alignment: Alignment.bottomCenter,
                        child: LinearProgressIndicator(
                          value: progress,
                          minHeight: 4,
                          color: BtfColors.rose,
                          backgroundColor: Colors.black54,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            // The original title, as soon as TMDB knows it.
            item.originalTitle,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 12, height: 1.2),
          ),
          if ((item.tmdb?.year ?? item.year) != null)
            Text(
              '${item.tmdb?.year ?? item.year}',
              style: const TextStyle(fontSize: 11, color: BtfColors.blush),
            ),
        ],
      ),
    );
  }
}

/// A poster, or the title on a plain card when there is none.
class Poster extends StatelessWidget {
  const Poster({super.key, required this.url, required this.title});

  final String? url;
  final String title;

  @override
  Widget build(BuildContext context) {
    // The title in big posters; too small to read it, an icon.
    final fallback = ColoredBox(
      color: BtfColors.dusk,
      child: LayoutBuilder(
        builder: (context, box) => Center(
          child: box.maxWidth < 80
              ? Icon(
                  Icons.movie_outlined,
                  size: box.maxWidth * 0.5,
                  color: BtfColors.blush,
                )
              : Padding(
                  padding: const EdgeInsets.all(8),
                  child: Text(
                    title,
                    textAlign: TextAlign.center,
                    maxLines: 4,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: BtfColors.blush),
                  ),
                ),
        ),
      ),
    );
    if (url == null || url!.isEmpty) return fallback;
    return LayoutBuilder(
      builder: (context, box) => Image.network(
        url!,
        fit: BoxFit.cover,
        cacheWidth: (box.maxWidth * MediaQuery.devicePixelRatioOf(context))
            .round()
            .clamp(1, 600),
        errorBuilder: (_, _, _) => fallback,
      ),
    );
  }
}
