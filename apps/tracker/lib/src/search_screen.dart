import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_ui/btf_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'data.dart';
import 'poster.dart';
import 'work_screen.dart';

/// Any series or movie, from TMDB: to follow, to watch later, or to mark
/// watched.
class SearchScreen extends ConsumerStatefulWidget {
  const SearchScreen({super.key});

  @override
  ConsumerState<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends ConsumerState<SearchScreen> {
  final _query = TextEditingController();
  TmdbKind _kind = TmdbKind.tv;
  List<TmdbCandidate>? _results;
  bool _searching = false;
  String? _error;
  int _generation = 0;

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final query = _query.text.trim();
    if (query.isEmpty) return;
    final generation = ++_generation;
    setState(() {
      _searching = true;
      _error = null;
    });
    String? error;
    List<TmdbCandidate>? results;
    try {
      final kind = _kind;
      results = await withTmdbFrom(ref, (c) => c.search(kind, query));
      if (results == null) {
        error = 'Ajoute ta clé TMDB dans « Réglages » pour chercher.';
      }
    } on TmdbException catch (e) {
      error = e.isAuthError ? 'Clé TMDB refusée.' : 'TMDB injoignable.';
    }
    if (!mounted || generation != _generation) return;
    setState(() {
      _searching = false;
      _error = error;
      _results = results;
    });
  }

  @override
  Widget build(BuildContext context) {
    final library = {
      for (final e in ref.watch(libraryProvider)) (e.kind, e.tmdbId): e,
    };
    final results = _results;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: TextField(
            controller: _query,
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(
              hintText: 'Titre d’une série ou d’un film',
              prefixIcon: const Icon(Icons.search),
              suffixIcon: _searching
                  ? const Padding(
                      padding: EdgeInsets.all(12),
                      child: SizedBox.square(
                        dimension: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    )
                  : null,
            ),
            onSubmitted: (_) => _search(),
          ),
        ),
        SegmentedButton<TmdbKind>(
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
          onSelectionChanged: (s) {
            setState(() => _kind = s.first);
            _search();
          },
        ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              _error!,
              style: const TextStyle(color: Colors.redAccent),
            ),
          ),
        Expanded(
          child: results == null
              ? const SizedBox.shrink()
              : results.isEmpty
              ? const Center(child: Text('Aucun résultat.'))
              : ListView.builder(
                  itemCount: results.length,
                  itemBuilder: (context, i) {
                    final c = results[i];
                    final kind = _kind;
                    final kept = library[(kind, c.id)];
                    return ListTile(
                      leading: Poster(c.poster, width: 40),
                      title: Text(c.title),
                      subtitle: Text(
                        [
                          if (c.year != null) '${c.year}',
                          if (c.originalTitle != c.title) c.originalTitle,
                        ].join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: kept == null
                          ? null
                          : const Icon(
                              Icons.bookmark,
                              color: BtfColors.rose,
                              semanticLabel: 'Dans la bibliothèque',
                            ),
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => WorkScreen(
                            kind: kind,
                            id: c.id,
                            title: c.title,
                            candidate: c,
                          ),
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}
