import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_ui/btf_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/providers.dart';
import 'works_screen.dart' show PosterGrid;

/// An actor or a director, with the films and series TMDB knows of them;
/// null offline or without a TMDB key.
final personProvider = FutureProvider.autoDispose.family<TmdbPersonSheet?, int>(
  (ref, id) => askTmdb(ref, null, (client) => client.person(id)),
);

/// People of TMDB whose name matches; empty offline or without a TMDB key.
final peopleSearchProvider = FutureProvider.autoDispose
    .family<List<TmdbPerson>, String>(
      (ref, query) =>
          askTmdb(ref, const [], (client) => client.searchPeople(query)),
    );

/// [ask] in the user's language; [fallback] offline or without a key.
Future<T> askTmdb<T>(
  Ref ref,
  T fallback,
  Future<T> Function(TmdbClient client) ask,
) async {
  final language = ref.watch(preferredLanguagesProvider).first;
  final apiKey = await ref.read(tmdbControllerProvider.notifier).key();
  if (apiKey == null) return fallback;
  final client = TmdbClient(apiKey, language: language, retries: 1);
  try {
    return await ask(client);
  } on Object {
    return fallback;
  } finally {
    client.close();
  }
}

/// The films or the series of [sheet] the playlist has, the newest first;
/// undated ones at the end.
List<CatalogItem> personWorks(
  CatalogStore store,
  int sourceId,
  TmdbPersonSheet sheet,
  TmdbKind kind,
) {
  final undated = DateTime(0);
  final credits =
      [
        for (final c in sheet.credits)
          if (c.kind == kind) c,
      ]..sort(
        (a, b) =>
            (b.work.released ?? undated).compareTo(a.work.released ?? undated),
      );
  final out = <CatalogItem>[];
  for (final c in credits) {
    final item = store.itemForTmdb(sourceId, c.kind, c.work.id);
    if (item != null && !out.any((o) => o.groupKey == item.groupKey)) {
      out.add(item);
    }
  }
  return out;
}

/// A person of the cast: what the playlist has of them.
class PersonScreen extends ConsumerWidget {
  const PersonScreen({super.key, required this.id, required this.name});

  final int id;
  final String name;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(personProvider(id));
    final source = ref.watch(activeSourceProvider);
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
    final Widget body;
    if (async.isLoading) {
      body = SkeletonPosterGrid(
        width: ref.watch(formFactorProvider).isMobile ? 120.0 : 170.0,
      );
    } else if (async.value case final sheet? when source != null) {
      final store = ref.watch(catalogStoreProvider);
      final films = personWorks(store, source.id, sheet, TmdbKind.movie);
      final series = personWorks(store, source.id, sheet, TmdbKind.tv);
      List<Widget> section(
        String label,
        List<CatalogItem> works, {
        bool autofocus = true,
      }) => [
        if (works.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: Text(
              '$label · ${works.length}',
              style: Theme.of(context).textTheme.titleMedium
                  ?.copyWith(color: BtfColors.rose),
            ),
          ),
          PosterGrid(
            count: works.length,
            itemAt: (i) => works[i],
            inList: true,
            autofocus: autofocus,
          ),
        ],
      ];
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Header(sheet: sheet, inPlaylist: films.length + series.length),
          Expanded(
            child: films.isEmpty && series.isEmpty
                ? message('Rien de $name dans ta playlist pour l’instant.')
                : ListView(
                    children: [
                      ...section('Films', films),
                      ...section('Séries', series, autofocus: films.isEmpty),
                    ],
                  ),
          ),
        ],
      );
    } else {
      body = message(
        'Impossible de lire cette fiche : vérifie ta connexion et ta clé '
        'TMDB (Réglages → TMDB).',
      );
    }
    return Scaffold(
      appBar: AppBar(title: Text(name)),
      body: body,
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.sheet, required this.inPlaylist});

  final TmdbPersonSheet sheet;
  final int inPlaylist;

  @override
  Widget build(BuildContext context) {
    final person = sheet.person;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CircleAvatar(
            radius: 40,
            backgroundColor: BtfColors.dusk,
            foregroundImage: person.photoUrl == null
                ? null
                : NetworkImage(person.photoUrl!),
            child: const Icon(Icons.person, color: BtfColors.blush),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(switch (inPlaylist) {
                  0 => '${sheet.credits.length} films et séries sur TMDB',
                  final n =>
                    '$n dans ta playlist, sur ${sheet.credits.length} '
                        'films et séries',
                }, style: const TextStyle(color: BtfColors.blush)),
                if (sheet.biography case final bio?) ...[
                  const SizedBox(height: 8),
                  Text(bio, maxLines: 4, overflow: TextOverflow.ellipsis),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
