import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_ui/btf_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/providers.dart';
import '../data/watch.dart';
import 'category_browser.dart';
import 'edit_actions.dart';
import 'focus_tile.dart';
import 'screen_message.dart';
import 'vod_player_screen.dart';
import 'work_screen.dart';
import 'work_showcase.dart';

/// The films of [ids] one after the other, in this order.
List<VodEntry> movieQueue(CatalogStore store, List<int> ids) => [
  for (final v in store.itemsByIds(ids)) movieEntry(v),
];

/// Poster size: 'small', 'large', 'xlarge', or unset for the usual one.
const posterSizeKey = 'tv.posterSize';

/// 'false': no title under the posters of the lists.
const posterTitlesKey = 'tv.posterTitles';

/// Films or Séries tab: categories, then a grid of posters, one per work.
class WorksScreen extends ConsumerWidget {
  const WorksScreen({super.key, required this.series});

  /// Séries tab rather than Films.
  final bool series;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final source = ref.watch(activeSourceProvider);
    ref.watch(catalogRevisionProvider);
    ref.watch(userDataRevisionProvider);
    if (source == null) return const SizedBox.shrink();
    final kind = series ? ContentKind.series : ContentKind.movie;
    final store = ref.watch(catalogStoreProvider);
    if (!store.hasItems(source.id, kind, includeHidden: true)) {
      final running =
          ref.watch(importControllerProvider)[source.id]?.running ?? false;
      return ScreenMessage(
        running
            ? 'Chargement…'
            : series
            ? 'Aucune série dans cette source.'
            : 'Aucun film dans cette source.',
      );
    }
    final progressKind = series ? ContentKind.episode : ContentKind.movie;
    final started = store
        .continueWatching(source.id)
        .where((p) => p.kind == progressKind)
        .length;
    final favorites = store.favoriteWorkIds(source.id, kind).length;
    return CategoryBrowser(
      reduces: true,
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
      builder: (context, c) {
        final list = _WorkList(sourceId: source.id, kind: kind, category: c);
        return ref.watch(formFactorProvider).isTv
            ? WorkShowcase(
                title: c.name,
                rowHeight: (width) =>
                    PosterGrid.delegate(context).rows(width - 24).height + 12,
                child: list,
              )
            : list;
      },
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
        return _grid(ref, ref.watch(newWorkIdsProvider((sourceId, kind))));
    }
    final ids = ref.watch(
      shownWorkIdsProvider((sourceId, kind, category.categoryId)),
    );
    final order = ref.watch(workOrderProvider);
    final setOrder = ref.read(workOrderProvider.notifier);
    final unseen = ref.watch(unseenOnlyProvider);
    return _FilteredList(
      filters: [
        FocusTile(
          onTap: setOrder.nextSort,
          child: Text('Tri : ${order.sort.label}'),
        ),
        FocusTile(
          selected: unseen,
          onTap: ref.read(unseenOnlyProvider.notifier).toggle,
          child: Text(switch ((unseen, kind == ContentKind.movie)) {
            (false, true) => 'Vus et non vus',
            (false, false) => 'Vues et non vues',
            (true, true) => 'Non vus',
            (true, false) => 'Jamais commencées',
          }),
        ),
        FocusTile(
          selected: order.minRating != null,
          onTap: setOrder.nextRating,
          child: Text(switch (order.minRating) {
            null => 'Toutes les notes',
            final r => 'Note TMDB ${r.round()} et plus',
          }),
        ),
        FocusTile(
          selected: order.decade != null,
          onTap: setOrder.nextDecade,
          child: Text(switch (order.decade) {
            null => 'Toutes les années',
            final d => 'Années ${d >= 2000 ? d : d % 100}',
          }),
        ),
        FocusTile(
          selected: order.language != null,
          onTap: setOrder.nextLanguage,
          child: Text(switch (order.language) {
            null => 'Toutes les langues',
            final l => languageLabel(l),
          }),
        ),
        FocusTile(
          selected: order.genre != null,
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
        if (unseen ||
            order.minRating != null ||
            order.decade != null ||
            order.language != null ||
            order.genre != null)
          FocusTile(
            key: const ValueKey('clear'),
            onTap: () {
              setOrder.clearFilters();
              ref.read(unseenOnlyProvider.notifier).clear();
            },
            child: const Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.filter_alt_off_outlined, size: 18),
                SizedBox(width: 8),
                Text('Tout effacer'),
              ],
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
              (final n, true) => '${groupDigits(n)} films',
              (final n, false) => '${groupDigits(n)} séries',
            }, style: const TextStyle(color: BtfColors.blush)),
          ),
      ],
      list: _grid(ref, ids, key: _gridKey),
    );
  }

  Widget _grid(WidgetRef ref, AsyncValue<List<int>> ids, {Key? key}) =>
      switch (ids) {
        AsyncData(:final value) => _PagedGrid(
          ref.read(catalogStoreProvider),
          value,
          key: key,
        ),
        AsyncError() => const ScreenMessage(
          'Impossible de lire cette liste. Mets la source à jour dans les '
          'Réglages.',
        ),
        _ => SkeletonPosterGrid(
          width: ref.watch(formFactorProvider).isMobile ? 120.0 : 170.0,
        ),
      };
}

/// The filters above the list. On a TV, on one line, and out of the way from
/// the second row of posters on.
class _FilteredList extends ConsumerStatefulWidget {
  const _FilteredList({required this.filters, required this.list});

  final List<Widget> filters;
  final Widget list;

  @override
  ConsumerState<_FilteredList> createState() => _FilteredListState();
}

class _FilteredListState extends ConsumerState<_FilteredList> {
  bool _hidden = false;

  /// Before the list scrolls to the poster: measured once the room is made.
  bool _workFocused(WorkFocused focused) {
    final columns = PosterGrid.delegate(context)
        .rows(context.size!.width - 24)
        .columns;
    final hidden = focused.index >= columns;
    if (hidden != _hidden) setState(() => _hidden = hidden);
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final tv = ref.watch(formFactorProvider).isTv;
    final right = 12 + MediaQuery.paddingOf(context).right;
    return HeaderAbove(
      header: tv && _hidden
          ? const SizedBox(width: double.infinity)
          : tv
          ? SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: EdgeInsets.fromLTRB(12, 4, right, 0),
              child: Row(spacing: 8, children: widget.filters),
            )
          : Container(
              alignment: AlignmentDirectional.centerStart,
              padding: EdgeInsets.fromLTRB(12, 8, right, 0),
              child: Wrap(
                spacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: widget.filters,
              ),
            ),
      body: NotificationListener<WorkFocused>(
        onNotification: _workFocused,
        child: widget.list,
      ),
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
    final (:columns, :height) = PosterGrid.delegate(context)
        .rows(size.width - 24);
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
      'xlarge' => 1.6,
      _ => 1.0,
    };
    return base * scale;
  }

  static bool titles(BuildContext context) =>
      ProviderScope.containerOf(context)
          .read(catalogStoreProvider)
          .setting(posterTitlesKey) !=
      'false';

  static PosterGridDelegate delegate(BuildContext context) =>
      PosterGridDelegate(
        maxCrossAxisExtent: tileWidth(context),
        caption: titles(context)
            ? MediaQuery.textScalerOf(context).scale(48)
            : 0,
      );

  final ScrollController? controller;
  final int count;
  final CatalogItem? Function(int index) itemAt;
  final double? Function(int index)? progressAt;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (count == 0) {
      return const ScreenMessage('Rien ici pour l’instant.');
    }
    final mobile = ref.watch(formFactorProvider).isMobile;
    ref.watch(userDataRevisionProvider);
    final store = ref.watch(catalogStoreProvider);
    final titles = PosterGrid.titles(context);
    // How far the works begun are, by source.
    final begun = <int, Map<String, double>>{};
    double? begunAt(CatalogItem item) => (begun[item.sourceId] ??= {
      for (final p in store.continueWatching(item.sourceId, limit: 200))
        p.groupKey: p.fraction,
    })[item.groupKey];
    return GridView.builder(
      controller: controller,
      shrinkWrap: inList,
      physics: inList ? const NeverScrollableScrollPhysics() : null,
      padding: const EdgeInsets.all(12),
      gridDelegate: delegate(context),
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
          progress: progressAt?.call(i) ?? begunAt(item),
          showTitle: titles,
          onFocused: () => WorkFocused(item, i, count).dispatch(context),
          watched: switch (movieTarget(item)) {
            final t? => store.watchState(t) ?? false,
            null => false,
          },
          autofocus: autofocus && i == 0 && !mobile,
          onTap: () => openWork(context, item),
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
    this.showTitle = true,
    this.onLongPress,
    this.onFocused,
  });

  final CatalogItem item;
  final VoidCallback onTap;
  final VoidCallback? onFocused;

  /// The title and the year under the poster.
  final bool showTitle;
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
      onFocused: onFocused,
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
                    Poster.of(item),
                    if (watched) ...[
                      ColoredBox(
                        color: BtfColors.night.withValues(alpha: 0.45),
                      ),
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
                    ],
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
                            borderRadius: BorderRadius.circular(4),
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
          if (showTitle) ...[
            const SizedBox(height: 4),
            _PosterTitle(item.originalTitle),
            if ((item.tmdb?.year ?? item.year) case final year?)
              Text(
                '$year',
                style: const TextStyle(fontSize: 11, color: BtfColors.blush),
              ),
          ],
        ],
      ),
    );
  }
}

/// The original title, as soon as TMDB knows it. On a TV, one line, and a
/// second one when the poster has the focus.
class _PosterTitle extends ConsumerWidget {
  const _PosterTitle(this.title);

  final String title;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Text(
    title,
    maxLines:
        ref.watch(formFactorProvider).isTv &&
            !(Focus.maybeOf(context)?.hasFocus ?? false)
        ? 1
        : 2,
    overflow: TextOverflow.ellipsis,
    style: const TextStyle(fontSize: 12, height: 1.2),
  );
}

/// A poster, or the title on a plain card when there is none.
class Poster extends StatelessWidget {
  const Poster({
    super.key,
    required this.url,
    required this.title,
    this.year,
    this.series = false,
  });

  Poster.of(CatalogItem item, {super.key})
    : url = item.poster,
      title = item.title,
      year = item.tmdb?.year ?? item.year,
      series = item.kind == ContentKind.series;

  final String? url;
  final String title;
  final int? year;
  final bool series;

  @override
  Widget build(BuildContext context) {
    final icon = series ? Icons.tv : Icons.movie_outlined;
    // The title in big posters; too small to read it, the icon alone.
    final fallback = ColoredBox(
      color: BtfColors.dusk,
      child: LayoutBuilder(
        builder: (context, box) => Center(
          child: box.maxWidth < 80
              ? Icon(icon, size: box.maxWidth * 0.5, color: BtfColors.blush)
              : Padding(
                  padding: const EdgeInsets.all(8),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(icon, size: 28, color: BtfColors.blush),
                      const SizedBox(height: 8),
                      Flexible(
                        child: Text(
                          title,
                          textAlign: TextAlign.center,
                          maxLines: 4,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                      if (year != null)
                        Text(
                          '$year',
                          style: const TextStyle(
                            fontSize: 12,
                            color: BtfColors.blush,
                          ),
                        ),
                    ],
                  ),
                ),
        ),
      ),
    );
    if (url == null || url!.isEmpty) return fallback;
    final fade = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 150);
    return LayoutBuilder(
      builder: (context, box) => Image.network(
        url!,
        fit: BoxFit.cover,
        cacheWidth: (box.maxWidth * MediaQuery.devicePixelRatioOf(context))
            .round()
            .clamp(1, 600),
        frameBuilder: (_, image, frame, atOnce) => atOnce
            ? image
            : AnimatedOpacity(
                opacity: frame == null ? 0 : 1,
                duration: fade,
                child: image,
              ),
        errorBuilder: (_, _, _) => fallback,
      ),
    );
  }
}
