import 'dart:async';

import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_ui/btf_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/providers.dart';
import 'edit_actions.dart';
import 'focus_tile.dart';
import 'work_screen.dart';
import 'works_screen.dart' show Poster;

/// The works of the list for the source shown.
final followedProvider = Provider<List<FollowedWork>>((ref) {
  ref.watch(catalogRevisionProvider);
  ref.watch(userDataRevisionProvider);
  final source = ref.watch(activeSourceProvider);
  if (source == null) return const [];
  return ref.watch(catalogStoreProvider).followedWorks(source.id);
});

/// A series' episodes are read again from TMDB after this long.
const _showRefresh = Duration(hours: 12);

/// Reads from TMDB the seasons of the series of the list (next episode,
/// finished or not), those not read lately. Returns whether one changed.
Future<bool> refreshFollowedShows(WidgetRef ref) async {
  final store = ref.read(catalogStoreProvider);
  final stale = [
    for (final e in store.library(kind: TmdbKind.tv))
      if (e.status != LibraryStatus.stopped)
        if (store.cachedShow(e.tmdbId) case final c
            when c == null ||
                DateTime.now().difference(c.fetchedAt) > _showRefresh)
          e.tmdbId,
  ];
  if (stale.isEmpty) return false;
  final key = await ref.read(tmdbControllerProvider.notifier).key();
  if (key == null) return false;
  final language = ref.read(preferredLanguagesProvider).first;
  final client = TmdbClient(key, language: language, retries: 1);
  var changed = false;
  try {
    for (final id in stale) {
      final show = await client.show(id);
      if (show == null) continue;
      store.cacheShow(show, language: language);
      changed = true;
    }
  } on Object {
    // Offline or TMDB down: the kept seasons do.
  } finally {
    client.close();
  }
  return changed;
}

/// « Suivie »: what the user wants to watch, from the tracker app or added
/// here. What the playlist has opens at once; the rest waits, greyed.
class FollowedScreen extends ConsumerStatefulWidget {
  const FollowedScreen({super.key});

  @override
  ConsumerState<FollowedScreen> createState() => _FollowedScreenState();
}

class _FollowedScreenState extends ConsumerState<FollowedScreen> {
  @override
  void initState() {
    super.initState();
    unawaited(
      refreshFollowedShows(ref).then((changed) {
        if (changed && mounted) {
          ref.read(userDataRevisionProvider.notifier).bump();
        }
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final works = ref.watch(followedProvider);
    final mobile = ref.watch(formFactorProvider).isMobile;
    if (works.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(32),
          child: Text(
            'Ta liste est vide.\n'
            'Ajoute des films et des séries avec « Ajouter à ma liste » sur '
            'leur page, ou depuis By The Fire Tracker sur ton téléphone.',
            textAlign: TextAlign.center,
          ),
        ),
      );
    }
    final width = mobile ? 120.0 : 170.0;
    return GridView.builder(
      padding: const EdgeInsets.all(12),
      gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: width,
        mainAxisExtent: width * 1.5 + 64,
        crossAxisSpacing: 8,
        mainAxisSpacing: 8,
      ),
      itemCount: works.length,
      itemBuilder: (context, i) =>
          _FollowedTile(work: works[i], autofocus: i == 0 && !mobile),
    );
  }
}

class _FollowedTile extends ConsumerWidget {
  const _FollowedTile({required this.work, this.autofocus = false});

  final FollowedWork work;
  final bool autofocus;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final item = work.item;
    final entry = work.entry;
    final badge = work.isNew
        ? 'Nouveau'
        : work.newEpisode
        ? 'Nouvel épisode'
        : null;
    final next = work.next;
    final now = DateTime.now();
    final line = !work.available
        ? 'Pas encore dans ta playlist'
        : next == null
        ? null
        : next.airedBy(now)
        ? 'À suivre : ${next.code}'
        : next.airDate == null
        ? null
        : '${next.code} le ${formatDay(next.airDate!)}';
    return FocusTile(
      autofocus: autofocus,
      padding: const EdgeInsets.all(4),
      onTap: () {
        if (item != null) {
          Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => WorkScreen(item: item)),
          );
        } else {
          ScaffoldMessenger.of(context)
            ..hideCurrentSnackBar()
            ..showSnackBar(
              SnackBar(
                content: Text(
                  '« ${entry.title} » n’est pas encore dans ta playlist : '
                  'il remontera en haut, marqué « Nouveau », dès qu’il y '
                  'sera.',
                ),
              ),
            );
        }
      },
      onLongPress: () => showActions(context, entry.title, [
        EditAction(Icons.bookmark_remove_outlined, 'Retirer de ma liste', () {
          ref
              .read(catalogStoreProvider)
              .removeFromLibrary(entry.kind, entry.tmdbId);
          ref.read(userDataRevisionProvider.notifier).bump();
        }),
      ]),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Opacity(
                    opacity: work.available ? 1 : 0.35,
                    child: Poster(
                      url: item?.poster ?? entry.posterUrl,
                      title: entry.title,
                    ),
                  ),
                  if (badge != null)
                    Align(
                      alignment: Alignment.topLeft,
                      child: Container(
                        margin: const EdgeInsets.all(4),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: BtfColors.violet,
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          badge,
                          style: const TextStyle(
                            fontSize: 11,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            item?.originalTitle ?? entry.originalTitle ?? entry.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12,
              height: 1.2,
              color: work.available ? null : BtfColors.blush,
            ),
          ),
          if (line != null)
            Text(
              line,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 11, color: BtfColors.blush),
            ),
        ],
      ),
    );
  }
}
