import 'package:btf_catalog/btf_catalog.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/providers.dart';
import 'work_screen.dart';

/// « Regarder » in the tracker app opens
/// `bythefire://open/watch?kind=tv&tmdb=1396&s=1&e=2`; Android gives the
/// app the route `/watch?kind=tv&tmdb=1396&s=1&e=2`.
class WatchLink {
  const WatchLink(this.kind, this.tmdbId, {this.season, this.episode});

  final TmdbKind kind;
  final int tmdbId;
  final int? season;
  final int? episode;

  static WatchLink? parse(String? route) {
    if (route == null) return null;
    final uri = Uri.tryParse(route);
    if (uri == null || uri.path != '/watch') return null;
    final q = uri.queryParameters;
    final kind = TmdbKind.values.asNameMap()[q['kind']];
    final id = int.tryParse(q['tmdb'] ?? '');
    if (kind == null || id == null) return null;
    return WatchLink(
      kind,
      id,
      season: int.tryParse(q['s'] ?? ''),
      episode: int.tryParse(q['e'] ?? ''),
    );
  }
}

/// The route of a link of the tracker; null for any other name.
Route<void>? watchLinkRoute(RouteSettings settings) {
  final link = WatchLink.parse(settings.name);
  if (link == null) return null;
  return MaterialPageRoute<void>(
    settings: settings,
    builder: (_) => WatchLinkScreen(link),
  );
}

/// The work of the link in the source shown: its screen, on the season of
/// the episode; else why not.
class WatchLinkScreen extends ConsumerWidget {
  const WatchLinkScreen(this.link, {super.key});

  final WatchLink link;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(catalogRevisionProvider);
    final source = ref.watch(activeSourceProvider);
    final item = source == null
        ? null
        : ref
              .watch(catalogStoreProvider)
              .itemForTmdb(source.id, link.kind, link.tmdbId);
    if (item != null) {
      return WorkScreen(item: item, initialSeason: link.season);
    }
    return Scaffold(
      appBar: AppBar(title: const Text('Regarder')),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                source == null
                    ? 'Ajoute d’abord une source.'
                    : 'Ce titre n’est pas dans « ${source.name} ». Choisis '
                          'une autre source dans les Réglages, ou attends '
                          'qu’il arrive dans la playlist.',
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 16),
              FilledButton(
                autofocus: true,
                onPressed: () => Navigator.of(context).maybePop(),
                child: const Text('Retour'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
