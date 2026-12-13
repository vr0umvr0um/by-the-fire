import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_ui/btf_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/providers.dart';
import 'works_screen.dart' show PosterGrid;

/// An actor or a director, with the films and series TMDB knows of them;
/// null offline or without a TMDB key.
final personProvider = FutureProvider.autoDispose.family<TmdbPersonSheet?, int>(
  (ref, id) async {
    final language = ref.watch(preferredLanguagesProvider).first;
    final apiKey = await ref.read(tmdbControllerProvider.notifier).key();
    if (apiKey == null) return null;
    final client = TmdbClient(apiKey, language: language, retries: 1);
    try {
      return await client.person(id);
    } on Object {
      return null;
    } finally {
      client.close();
    }
  },
);

/// People of TMDB whose name matches; empty offline or without a TMDB key.
final peopleSearchProvider = FutureProvider.autoDispose
    .family<List<TmdbPerson>, String>((ref, query) async {
      final language = ref.watch(preferredLanguagesProvider).first;
      final apiKey = await ref.read(tmdbControllerProvider.notifier).key();
      if (apiKey == null) return const [];
      final client = TmdbClient(apiKey, language: language, retries: 1);
      try {
        return await client.searchPeople(query);
      } on Object {
        return const [];
      } finally {
        client.close();
      }
    });

/// The works of [sheet] the playlist has, the most popular first.
List<CatalogItem> personWorks(
  CatalogStore store,
  int sourceId,
  TmdbPersonSheet sheet,
) {
  final out = <CatalogItem>[];
  for (final c in sheet.credits) {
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
      body = const Center(child: CircularProgressIndicator());
    } else if (async.value case final sheet? when source != null) {
      final works = personWorks(
        ref.watch(catalogStoreProvider),
        source.id,
        sheet,
      );
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Header(sheet: sheet, inPlaylist: works.length),
          Expanded(
            child: works.isEmpty
                ? message('Rien de $name dans ta playlist pour l’instant.')
                : PosterGrid(count: works.length, itemAt: (i) => works[i]),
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
