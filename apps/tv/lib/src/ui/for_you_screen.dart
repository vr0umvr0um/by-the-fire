import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_ui/btf_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/providers.dart';
import 'home_rows.dart' show CardRow, CardTile;
import 'work_screen.dart';
import 'works_screen.dart' show Poster;

/// « Pour toi »: what to watch next, among what the playlist has.
class ForYouScreen extends ConsumerWidget {
  const ForYouScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final width = ref.watch(formFactorProvider).isMobile ? 110.0 : 150.0;
    Widget message(String text) => Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Text(
          text,
          textAlign: TextAlign.center,
          style: const TextStyle(color: BtfColors.blush),
        ),
      ),
    );
    final async = ref.watch(forYouProvider);
    if (!async.hasValue) {
      return async.hasError
          ? message(
              'Impossible de lire les conseils : vérifie ta connexion et ta clé '
              'TMDB (Réglages → TMDB).',
            )
          : SkeletonPosterGrid(width: width);
    }
    return switch (async.value) {
      null => message('Ajoute d’abord une clé TMDB dans Réglages → TMDB.'),
      final rows when rows.isEmpty => message(
        'Rien à proposer dans ta playlist pour l’instant. Note des films et '
        'des séries dans le Tracker : les conseils partent de ce que tu as aimé.',
      ),
      final rows => ListView(
        padding: const EdgeInsets.only(bottom: 16),
        children: [
          for (final (:title, :items) in rows)
            CardRow(
              title: title,
              cards: [
                for (final item in items)
                  CardTile(
                    width: width,
                    image: Poster(url: item.poster, title: item.title),
                    title: item.tmdb?.title ?? item.title,
                    line: item.year?.toString(),
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => WorkScreen(item: item),
                      ),
                    ),
                  ),
              ],
            ),
        ],
      ),
    };
  }
}

/// A list TMDB gives: its title in « Pour toi », and the works in it.
typedef ForYouList = ({String title, TmdbKind kind, List<TmdbCandidate> works});

/// A row of « Pour toi »: the works of the playlist only.
typedef ForYouRow = ({String title, List<CatalogItem> items});

/// [lists] reduced to what the playlist has, less what is already in the
/// list of the tracker or seen; the rows left empty are dropped.
List<ForYouRow> forYouRows(
  CatalogStore store,
  int sourceId,
  List<ForYouList> lists,
) => [
  for (final (:title, :kind, :works) in lists)
    if (_available(store, sourceId, kind, works) case final items
        when items.isNotEmpty)
      (title: title, items: items),
];

List<CatalogItem> _available(
  CatalogStore store,
  int sourceId,
  TmdbKind kind,
  List<TmdbCandidate> works,
) {
  final out = <CatalogItem>[];
  for (final w in works) {
    if (store.libraryEntry(kind, w.id) != null) continue;
    if (kind == TmdbKind.movie &&
        (store.watchState(WatchTarget.movie(w.id)) ?? false)) {
      continue;
    }
    final item = store.itemForTmdb(sourceId, kind, w.id);
    if (item != null && !out.any((o) => o.groupKey == item.groupKey)) {
      out.add(item);
    }
  }
  return out;
}

/// « Pour toi »: [forYouListsProvider] reduced to the playlist, again each
/// time the list or what is seen changes, without asking TMDB again.
final forYouProvider = FutureProvider<List<ForYouRow>?>((ref) async {
  ref.watch(userDataRevisionProvider);
  ref.watch(catalogRevisionProvider);
  final source = ref.watch(activeSourceProvider);
  if (source == null) return const [];
  final lists = await ref.watch(forYouListsProvider.future);
  if (lists == null) return null;
  return forYouRows(ref.read(catalogStoreProvider), source.id, lists);
});

/// After the works liked, then what is watched this week and what is
/// popular, films and series; null without a TMDB key.
final forYouListsProvider = FutureProvider<List<ForYouList>?>((ref) async {
  final key = await ref.read(tmdbControllerProvider.notifier).key();
  if (key == null) return null;
  final store = ref.read(catalogStoreProvider);
  final client = TmdbClient(
    key,
    language: ref.read(preferredLanguagesProvider).first,
    retries: 1,
  );
  Future<List<TmdbCandidate>> safe(Future<List<TmdbCandidate>> get) async {
    try {
      return await get;
    } on Object {
      return const [];
    }
  }

  String films(TmdbKind kind) => kind == TmdbKind.movie ? 'Films' : 'Séries';
  try {
    final liked = [
      for (final kind in TmdbKind.values)
        for (final (id, title) in likedWorks(store, kind).take(3))
          (kind, id, title),
    ];
    return await Future.wait([
      for (final (kind, id, title) in liked)
        safe(client.recommendations(kind, id)).then(
          (w) => (title: 'Parce que tu as aimé $title', kind: kind, works: w),
        ),
      for (final kind in TmdbKind.values)
        safe(client.trending(kind)).then(
          (w) => (title: '${films(kind)} tendances', kind: kind, works: w),
        ),
      for (final kind in TmdbKind.values)
        safe(client.popular(kind)).then(
          (w) => (title: '${films(kind)} populaires', kind: kind, works: w),
        ),
    ]);
  } finally {
    client.close();
  }
});
