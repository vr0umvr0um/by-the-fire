import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_ui/btf_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'data.dart';
import 'person_screen.dart';
import 'poster.dart';
import 'work_screen.dart';

/// What the search looks for.
enum SearchMode {
  all('Tout', Icons.travel_explore),
  tv('Séries', Icons.tv),
  movie('Films', Icons.movie_outlined),
  people('Acteurs', Icons.person_search_outlined);

  const SearchMode(this.label, this.icon);
  final String label;
  final IconData icon;
}

/// Any series, movie or person, from TMDB: to follow, to watch later, or
/// to mark watched.
class SearchScreen extends ConsumerStatefulWidget {
  const SearchScreen({super.key});

  @override
  ConsumerState<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends ConsumerState<SearchScreen> {
  final _query = TextEditingController();
  SearchMode _mode = SearchMode.all;
  List<TmdbSearchHit>? _results;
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
    List<TmdbSearchHit>? results;
    try {
      results = await withTmdbFrom(
        ref,
        (c) async => switch (_mode) {
          SearchMode.all => await c.searchAll(query),
          SearchMode.people => [
            for (final p in await c.searchPeople(query))
              TmdbSearchHit(person: p),
          ],
          SearchMode.tv || SearchMode.movie => [
            for (final w in await c.search(_kind!, query))
              TmdbSearchHit(kind: _kind, work: w),
          ],
        },
      );
      if (results == null) {
        error = 'Ajoute ta clé TMDB dans les Réglages pour chercher.';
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

  TmdbKind? get _kind => switch (_mode) {
    SearchMode.tv => TmdbKind.tv,
    SearchMode.movie => TmdbKind.movie,
    _ => null,
  };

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
              hintText: switch (_mode) {
                SearchMode.all => 'Série, film, acteur ou actrice',
                SearchMode.people => 'Nom d’un acteur, d’une actrice…',
                _ => 'Titre d’une série ou d’un film',
              },
              prefixIcon: const Icon(Icons.search),
              suffixIcon: _searching
                  ? const Padding(
                      padding: EdgeInsets.all(12),
                      child: SizedBox.square(
                        dimension: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    )
                  : ClearFieldButton(
                      _query,
                      onCleared: () => setState(() {
                        _results = null;
                        _error = null;
                      }),
                    ),
            ),
            onSubmitted: (_) => _search(),
          ),
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: [
              for (final mode in SearchMode.values)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    avatar: Icon(mode.icon, size: 18),
                    label: Text(mode.label),
                    selected: _mode == mode,
                    onSelected: (_) {
                      setState(() => _mode = mode);
                      _search();
                    },
                  ),
                ),
            ],
          ),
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
                    final hit = results[i];
                    if (hit.person case final p?) return _PersonTile(p);
                    return _WorkTile(
                      kind: hit.kind!,
                      work: hit.work!,
                      kept: library[(hit.kind!, hit.work!.id)] != null,
                      // Mixed results say which is which.
                      showKind: _mode == SearchMode.all,
                    );
                  },
                ),
        ),
      ],
    );
  }
}

class _WorkTile extends StatelessWidget {
  const _WorkTile({
    required this.kind,
    required this.work,
    required this.kept,
    this.showKind = false,
  });

  final TmdbKind kind;
  final TmdbCandidate work;
  final bool kept;
  final bool showKind;

  @override
  Widget build(BuildContext context) => ListTile(
    leading: Poster(work.poster, width: 40),
    title: Text(work.title),
    subtitle: Text(
      [
        if (showKind) kind == TmdbKind.tv ? 'Série' : 'Film',
        if (work.year != null) '${work.year}',
        if (work.originalTitle != work.title) work.originalTitle,
      ].join(' · '),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    ),
    trailing: kept
        ? const Icon(
            Icons.bookmark,
            color: BtfColors.rose,
            semanticLabel: 'Dans la bibliothèque',
          )
        : null,
    onTap: () => Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => WorkScreen(
          kind: kind,
          id: work.id,
          title: work.title,
          candidate: work,
        ),
      ),
    ),
  );
}

class _PersonTile extends StatelessWidget {
  const _PersonTile(this.person);

  final TmdbPerson person;

  @override
  Widget build(BuildContext context) => ListTile(
    leading: CircleAvatar(
      backgroundColor: BtfColors.dusk,
      foregroundImage: person.photoUrl == null
          ? null
          : NetworkImage(person.photoUrl!),
      child: const Icon(Icons.person, color: BtfColors.blush),
    ),
    title: Text(person.name),
    subtitle: Text(
      [
        switch (person.department) {
          'Acting' => 'Acteur ou actrice',
          'Directing' => 'Réalisation',
          'Writing' => 'Scénario',
          _ => 'Personne',
        },
        ...person.knownFor,
      ].join(' · '),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    ),
    onTap: () => Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PersonScreen(id: person.id, name: person.name),
      ),
    ),
  );
}
