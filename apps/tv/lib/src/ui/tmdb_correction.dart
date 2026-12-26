import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_ui/btf_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/providers.dart';
import 'edit_actions.dart';
import 'screen_message.dart';

/// Lets the user choose the right TMDB entry for a work, or none. Applies
/// to every version of the work shown.
Future<void> showTmdbCorrection(
  BuildContext context,
  WidgetRef ref,
  CatalogItem lead,
  List<CatalogItem> versions,
) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  final key = await ref.read(tmdbControllerProvider.notifier).key();
  if (!context.mounted) return;
  if (key == null) {
    messenger?.showSnackBar(
      const SnackBar(
        content: Text('Ajoute d’abord une clé TMDB dans Réglages → TMDB.'),
      ),
    );
    return;
  }
  final result = await showDialog<_Choice>(
    context: context,
    builder: (context) => _TmdbSearchDialog(
      apiKey: key,
      kind: lead.kind == ContentKind.movie ? TmdbKind.movie : TmdbKind.tv,
      language: ref.read(preferredLanguagesProvider).first,
      initial: lead.originalName ?? lead.title,
      year: lead.year,
      manual: ref.read(catalogStoreProvider).hasManualMatch(lead.groupKey),
      current: lead.tmdb?.id,
    ),
  );
  if (result == null) return;
  final store = ref.read(catalogStoreProvider);
  final keys = {for (final v in versions) v.groupKey};
  switch (result) {
    case _Pick(:final candidate):
      applyEdit(
        ref,
        messenger,
        candidate == null
            ? 'Fiche TMDB retirée'
            : 'Fiche TMDB : ${candidate.title}',
        store.setManualMatch(keys, candidate),
      );
    case _Automatic():
      applyEdit(
        ref,
        messenger,
        'Reconnaissance automatique rétablie',
        store.clearManualMatch(keys),
      );
      await ref.read(tmdbControllerProvider.notifier).start();
  }
}

sealed class _Choice {
  const _Choice();
}

class _Pick extends _Choice {
  const _Pick(this.candidate);
  final TmdbCandidate? candidate;
}

class _Automatic extends _Choice {
  const _Automatic();
}

class _TmdbSearchDialog extends StatefulWidget {
  const _TmdbSearchDialog({
    required this.apiKey,
    required this.kind,
    required this.language,
    required this.initial,
    required this.year,
    required this.manual,
    this.current,
  });

  /// The entry chosen today, marked in the results.
  final int? current;

  final String apiKey;
  final TmdbKind kind;
  final String language;
  final String initial;
  final int? year;
  final bool manual;

  @override
  State<_TmdbSearchDialog> createState() => _TmdbSearchDialogState();
}

class _TmdbSearchDialogState extends State<_TmdbSearchDialog> {
  late final _query = TextEditingController(text: widget.initial);
  late final _client = TmdbClient(
    widget.apiKey,
    language: widget.language,
    retries: 1,
  );
  List<TmdbCandidate>? _results;
  String? _error;
  bool _searching = false;

  @override
  void initState() {
    super.initState();
    _search();
  }

  @override
  void dispose() {
    _client.close();
    _query.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final query = _query.text.trim();
    if (query.isEmpty) return;
    setState(() {
      _searching = true;
      _error = null;
    });
    try {
      final results = await _client.search(widget.kind, query);
      if (!mounted) return;
      // The provider's year first: it is most often the right one.
      results.sort((a, b) {
        final ya = a.year == widget.year ? 0 : 1;
        final yb = b.year == widget.year ? 0 : 1;
        return ya != yb ? ya - yb : b.popularity.compareTo(a.popularity);
      });
      setState(() => _results = results);
    } on TmdbException catch (e) {
      if (mounted) {
        setState(
          () => _error = e.isAuthError
              ? 'Clé TMDB refusée. Vérifie-la dans les Réglages.'
              : 'TMDB ne répond pas. Réessaie plus tard.',
        );
      }
    } finally {
      if (mounted) setState(() => _searching = false);
    }
  }

  /// A work neither French nor English also gets its English title.
  Future<void> _choose(TmdbCandidate c) async {
    var chosen = c;
    try {
      chosen = await _client.withEnglish(widget.kind, c);
    } on TmdbException {
      // Kept without it: the automatic pass will not fix a manual match,
      // but the original title still shows.
    }
    if (mounted) Navigator.pop(context, _Pick(chosen));
  }

  @override
  Widget build(BuildContext context) {
    final results = _results;
    return AlertDialog(
      title: const Text('Choisir la fiche TMDB'),
      content: SizedBox(
        width: 560,
        height: 480,
        child: Column(
          children: [
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _query,
                    textInputAction: TextInputAction.search,
                    onSubmitted: (_) => _search(),
                    decoration: InputDecoration(
                      labelText: 'Titre',
                      suffixIcon: ClearFieldButton(_query),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton(
                  tooltip: 'Rechercher',
                  icon: const Icon(Icons.search),
                  onPressed: _search,
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (_searching) const LinearProgressIndicator(),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.all(8),
                child: Text(
                  _error!,
                  style: const TextStyle(color: BtfColors.error),
                ),
              ),
            Expanded(
              child: results == null
                  ? const SizedBox.shrink()
                  : results.isEmpty
                  ? const ScreenMessage('Aucun résultat.')
                  : ListView.builder(
                      itemCount: results.length,
                      itemBuilder: (context, i) {
                        final c = results[i];
                        return ListTile(
                          autofocus: i == 0,
                          leading: SizedBox(
                            width: 40,
                            child: c.poster == null
                                ? const Icon(Icons.movie_outlined)
                                : Image.network(
                                    '${TmdbInfo.imageBase}/w92${c.poster}',
                                    fit: BoxFit.cover,
                                    errorBuilder: (_, _, _) =>
                                        const Icon(Icons.movie_outlined),
                                  ),
                          ),
                          title: Text(
                            c.year == null ? c.title : '${c.title} (${c.year})',
                          ),
                          trailing: c.id == widget.current
                              ? const Text(
                                  'Fiche actuelle',
                                  style: TextStyle(color: BtfColors.rose),
                                )
                              : null,
                          subtitle: c.originalTitle == c.title
                              ? null
                              : Text(
                                  c.originalTitle,
                                  style: const TextStyle(
                                    color: BtfColors.blush,
                                    fontStyle: FontStyle.italic,
                                  ),
                                ),
                          onTap: () => _choose(c),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
      actions: [
        if (widget.manual)
          TextButton(
            onPressed: () => Navigator.pop(context, const _Automatic()),
            child: const Text('Reconnaissance automatique'),
          ),
        TextButton(
          onPressed: () => Navigator.pop(context, const _Pick(null)),
          child: const Text('Aucune fiche'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Annuler'),
        ),
      ],
    );
  }
}
