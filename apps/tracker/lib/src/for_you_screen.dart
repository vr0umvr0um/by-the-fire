import 'dart:convert';

import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_common/btf_common.dart';
import 'package:btf_ui/btf_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'data.dart';
import 'empty_state.dart';
import 'work_card.dart';

/// What « Pour toi » shows for films or for series.
class ForYou {
  const ForYou({
    this.because = const [],
    this.trending = const [],
    this.popular = const [],
    this.upcoming = const [],
  });

  /// « Parce que tu as aimé X »: the work liked, and what TMDB advises.
  final List<(String, List<TmdbCandidate>)> because;
  final List<TmdbCandidate> trending;
  final List<TmdbCandidate> popular;
  final List<TmdbCandidate> upcoming;
}

/// The works the advice starts from: the best rated first, then the
/// series finished or followed and the films seen, most recent first.
List<(int, String)> likedWorks(CatalogStore store, TmdbKind kind) {
  final ratings = store.ratings(kind);
  final library = {for (final e in store.library(kind: kind)) e.tmdbId: e};
  String? title(int id) =>
      library[id]?.title ??
      (kind == TmdbKind.movie
          ? store.seenMovies().where((m) => m.tmdbId == id).firstOrNull?.title
          : null);
  final out = <(int, String)>[];
  void add(int id) {
    final t = title(id);
    if (t != null && !out.any((w) => w.$1 == id)) out.add((id, t));
  }

  final rated = ratings.entries.where((r) => r.value >= 7).toList()
    ..sort((a, b) => b.value.compareTo(a.value));
  for (final r in rated) {
    add(r.key);
  }
  if (kind == TmdbKind.movie) {
    for (final m in store.seenMovies()) {
      if ((ratings[m.tmdbId] ?? 10) >= 7) add(m.tmdbId);
    }
  } else {
    for (final e in library.values) {
      if (e.status == LibraryStatus.following &&
          (ratings[e.tmdbId] ?? 10) >= 7) {
        add(e.tmdbId);
      }
    }
  }
  return out;
}

/// « Pour toi » for films or series; null without a TMDB key.
final forYouProvider = FutureProvider.family<ForYou?, TmdbKind>((
  ref,
  kind,
) async {
  final store = ref.read(catalogStoreProvider);
  final liked = likedWorks(store, kind).take(4).toList();
  return withTmdb(ref, (c) async {
    Future<List<TmdbCandidate>> safe(
      Future<List<TmdbCandidate>> Function() get,
    ) async {
      try {
        return await get();
      } on TmdbException {
        return const [];
      }
    }

    final because = await Future.wait([
      for (final (id, _) in liked) safe(() => c.recommendations(kind, id)),
    ]);
    final lists = await Future.wait([
      safe(() => c.trending(kind)),
      safe(() => c.popular(kind)),
      safe(() => c.upcoming(kind)),
    ]);
    return ForYou(
      because: [
        for (var i = 0; i < liked.length; i++) (liked[i].$2, because[i]),
      ],
      trending: lists[0],
      popular: lists[1],
      upcoming: lists[2],
    );
  });
});

/// The genres TMDB knows, for the filter.
final genresProvider = FutureProvider.family<List<TmdbGenre>, TmdbKind>((
  ref,
  kind,
) async {
  try {
    return await withTmdb(ref, (c) => c.genres(kind)) ?? const [];
  } on Object {
    return const [];
  }
});

/// A decade of the filter: its first year; null for all.
typedef Decade = int?;

/// Works of a genre and a decade, the most popular first.
final discoverProvider =
    FutureProvider.family<List<TmdbCandidate>, (TmdbKind, int?, Decade)>((
      ref,
      query,
    ) async {
      final (kind, genre, decade) = query;
      try {
        return await withTmdb(
              ref,
              (c) => c.discover(
                kind,
                genres: {?genre},
                fromYear: decade,
                toYear: decade == null
                    ? null
                    : decade < 1980
                    ? 1979
                    : decade + 9,
              ),
            ) ??
            const [];
      } on Object {
        return const [];
      }
    });

/// Works the user said they are not interested in, on this device:
/// `tv:1396`, `movie:238`.
const hiddenKey = 'tracker.forYou.hidden';

Set<String> hiddenWorks(CatalogStore store) {
  final raw = store.setting(hiddenKey);
  if (raw == null) return {};
  try {
    return {...(jsonDecode(raw) as List).cast<String>()};
  } on Object {
    return {};
  }
}

/// Advice from what the user liked, and what everyone watches now.
class ForYouScreen extends ConsumerStatefulWidget {
  const ForYouScreen({super.key});

  @override
  ConsumerState<ForYouScreen> createState() => _ForYouScreenState();
}

class _ForYouScreenState extends ConsumerState<ForYouScreen> {
  TmdbKind _kind = TmdbKind.tv;
  int? _genre;
  Decade _decade;

  static const _decades = [
    (2020, 'Années 2020'),
    (2010, 'Années 2010'),
    (2000, 'Années 2000'),
    (1990, 'Années 90'),
    (1980, 'Années 80'),
    (1900, 'Avant 1980'),
  ];

  void _hide(TmdbCandidate work) {
    final store = ref.read(catalogStoreProvider);
    final hidden = hiddenWorks(store)..add('${_kind.name}:${work.id}');
    store.setSetting(hiddenKey, jsonEncode(hidden.toList()));
    setState(() {});
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('« ${work.title} » ne sera plus proposé.'),
          action: SnackBarAction(
            label: 'Annuler',
            onPressed: () {
              final again = hiddenWorks(store)
                ..remove('${_kind.name}:${work.id}');
              store.setSetting(hiddenKey, jsonEncode(again.toList()));
              if (mounted) setState(() {});
            },
          ),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(userDataRevisionProvider);
    final store = ref.watch(catalogStoreProvider);
    final kind = _kind;
    final hidden = hiddenWorks(store);
    final seen = kind == TmdbKind.movie
        ? {for (final m in store.seenMovies()) m.tmdbId}
        : const <int>{};
    // Not what is already kept or seen, nor what was turned down.
    List<TmdbCandidate> fresh(List<TmdbCandidate> works) => [
      for (final w in works)
        if (store.libraryEntry(kind, w.id) == null &&
            !seen.contains(w.id) &&
            !hidden.contains('${kind.name}:${w.id}'))
          w,
    ];
    final filtering = _genre != null || _decade != null;
    final async = ref.watch(forYouProvider(kind));
    final data = async.value;
    final genres = ref.watch(genresProvider(kind)).value ?? const [];

    final Widget body;
    if (filtering) {
      final found = ref.watch(discoverProvider((kind, _genre, _decade)));
      final works = fresh(found.value ?? const []);
      body = found.isLoading
          ? const SliverFillRemaining(
              child: Center(child: CircularProgressIndicator()),
            )
          : works.isEmpty
          ? const SliverFillRemaining(
              child: Center(child: Text('Rien de nouveau ici.')),
            )
          : SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
              sliver: SliverGrid.builder(
                gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 120,
                  mainAxisExtent:
                      120 * 1.5 +
                      44 * MediaQuery.textScalerOf(context).scale(1),
                  crossAxisSpacing: 10,
                  mainAxisSpacing: 12,
                ),
                itemCount: works.length,
                itemBuilder: (context, i) => LayoutBuilder(
                  builder: (context, box) => WorkCard(
                    kind: kind,
                    work: works[i],
                    width: box.maxWidth,
                    onHide: () => _hide(works[i]),
                  ),
                ),
              ),
            );
    } else if (data == null) {
      body = SliverFillRemaining(
        child: async.isLoading
            ? const Center(child: CircularProgressIndicator())
            : const EmptyState(
                icon: Icons.cloud_off,
                title: 'Rien à proposer pour l’instant.',
                text:
                    'Il faut une connexion et une clé TMDB (Réglages) pour '
                    'les recommandations et les tendances.',
              ),
      );
    } else {
      final movie = kind == TmdbKind.movie;
      body = SliverList.list(
        children: [
          for (final (title, works) in data.because)
            WorkRow(
              title: 'Parce que tu as aimé $title',
              kind: kind,
              works: fresh(works),
              onHide: _hide,
            ),
          if (data.because.isEmpty)
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 16, 16, 0),
              child: Text(
                'Note ce que tu as vu (★ sur une fiche) : des conseils '
                'faits pour toi apparaîtront ici.',
                style: TextStyle(color: BtfColors.blush),
              ),
            ),
          WorkRow(
            title: 'Tendances de la semaine',
            kind: kind,
            works: fresh(data.trending),
            onHide: _hide,
          ),
          WorkRow(
            title: 'Populaires en France',
            kind: kind,
            works: fresh(data.popular),
            onHide: _hide,
          ),
          WorkRow(
            title: movie ? 'Bientôt au cinéma' : 'En diffusion cette semaine',
            kind: kind,
            works: fresh(data.upcoming),
            onHide: _hide,
          ),
          const SizedBox(height: 24),
        ],
      );
    }

    return RefreshIndicator(
      onRefresh: () async {
        ref.invalidate(forYouProvider(kind));
        await ref.read(forYouProvider(kind).future);
      },
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: SegmentedButton<TmdbKind>(
                segments: const [
                  ButtonSegment(
                    value: TmdbKind.tv,
                    icon: Icon(Icons.tv),
                    label: Text('Séries'),
                  ),
                  ButtonSegment(
                    value: TmdbKind.movie,
                    icon: Icon(Icons.movie_outlined),
                    label: Text('Films'),
                  ),
                ],
                selected: {_kind},
                onSelectionChanged: (s) => setState(() {
                  _kind = s.first;
                  _genre = null;
                }),
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Row(
                children: [
                  for (final g in genres)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: FilterChip(
                        label: Text(g.name),
                        selected: _genre == g.id,
                        onSelected: (on) =>
                            setState(() => _genre = on ? g.id : null),
                      ),
                    ),
                ],
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
              child: Row(
                children: [
                  for (final (year, label) in _decades)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: FilterChip(
                        label: Text(label),
                        selected: _decade == year,
                        onSelected: (on) =>
                            setState(() => _decade = on ? year : null),
                      ),
                    ),
                ],
              ),
            ),
          ),
          body,
        ],
      ),
    );
  }
}
