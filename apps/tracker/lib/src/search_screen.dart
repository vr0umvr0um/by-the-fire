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

/// The works of [hits] from [year] and of [genre] (a TMDB id); people
/// only when neither is asked.
List<TmdbSearchHit> filterHits(
  List<TmdbSearchHit> hits, {
  int? year,
  int? genre,
}) => [
  for (final h in hits)
    if (h.work case final w?
        when (year == null || w.year == year) &&
            (genre == null || w.genreIds.contains(genre)))
      h
    else if (h.work == null && year == null && genre == null)
      h,
];

const _firstYear = 1870;
int _lastYear(DateTime now) => now.year + 5;

/// A year typed in the filter, or null when it is not one.
int? parseYear(String text, {DateTime? now}) {
  final year = int.tryParse(text.trim());
  final last = _lastYear(now ?? DateTime.now());
  return year != null && year >= _firstYear && year <= last ? year : null;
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
  int? _year;

  /// A TMDB genre of [_kind].
  int? _genre;

  bool get _filtering =>
      _mode != SearchMode.people && (_year != null || _genre != null);

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final query = _query.text.trim();
    // Without a title, the filters alone: the most popular of them.
    final discover = query.isEmpty && _kind != null && _filtering;
    if (query.isEmpty && !discover) return;
    final generation = ++_generation;
    setState(() {
      _searching = true;
      _error = null;
    });
    String? error;
    List<TmdbSearchHit>? results;
    try {
      final (year, genre) = (_year, _genre);
      results = await withTmdbFrom(
        ref,
        (c) async => switch (_mode) {
          SearchMode.all => filterHits(await c.searchAll(query), year: year),
          SearchMode.people => [
            for (final p in await c.searchPeople(query))
              TmdbSearchHit(person: p),
          ],
          SearchMode.tv || SearchMode.movie => filterHits(
            [
              for (final w
                  in discover
                      ? await c.discover(
                          _kind!,
                          genres: {?genre},
                          fromYear: year,
                          toYear: year,
                        )
                      : await c.search(_kind!, query, year: year))
                TmdbSearchHit(kind: _kind, work: w),
            ],
            year: year,
            genre: genre,
          ),
        },
      );
      if (results == null) {
        error = 'Ajoute ta clé TMDB dans les Réglages pour chercher.';
      }
    } on TmdbException catch (e) {
      error = e.isAuthError
          ? 'Clé TMDB refusée. Vérifie-la dans les Réglages.'
          : 'TMDB ne répond pas. Réessaie plus tard.';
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

  Future<void> _pickYear() async {
    final year = await showDialog<int>(
      context: context,
      builder: (_) => _YearDialog(_year),
    );
    if (year == null || !mounted) return;
    setState(() => _year = year);
    _search();
  }

  Future<void> _pickGenre(List<TmdbGenre> genres) async {
    final genre = await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      builder: (context) => ListView(
        shrinkWrap: true,
        children: [
          for (final g in genres)
            ListTile(
              title: Text(g.name),
              selected: g.id == _genre,
              onTap: () => Navigator.of(context).pop(g.id),
            ),
        ],
      ),
    );
    if (genre == null || !mounted) return;
    setState(() => _genre = genre);
    _search();
  }

  @override
  Widget build(BuildContext context) {
    final library = {
      for (final e in ref.watch(libraryProvider)) (e.kind, e.tmdbId): e,
    };
    final results = _results;
    final kind = _kind;
    final genres = kind == null
        ? const <TmdbGenre>[]
        : ref.watch(genresProvider(kind)).value ?? const <TmdbGenre>[];
    final genreName = genres.where((g) => g.id == _genre).firstOrNull?.name;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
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
                      setState(() {
                        // Series and films do not share their genres.
                        if (mode != _mode) _genre = null;
                        _mode = mode;
                      });
                      _search();
                    },
                  ),
                ),
            ],
          ),
        ),
        if (_mode != SearchMode.people)
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                InputChip(
                  avatar: const Icon(Icons.event, size: 18),
                  label: Text(_year == null ? 'Année' : 'Année $_year'),
                  selected: _year != null,
                  showCheckmark: false,
                  onPressed: _pickYear,
                  onDeleted: _year == null
                      ? null
                      : () {
                          setState(() => _year = null);
                          _search();
                        },
                ),
                if (genres.isNotEmpty) ...[
                  const SizedBox(width: 6),
                  InputChip(
                    avatar: const Icon(Icons.theater_comedy_outlined, size: 18),
                    label: Text(genreName ?? 'Genre'),
                    selected: _genre != null,
                    showCheckmark: false,
                    onPressed: () => _pickGenre(genres),
                    onDeleted: _genre == null
                        ? null
                        : () {
                            setState(() => _genre = null);
                            _search();
                          },
                  ),
                ],
              ],
            ),
          ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              _error!,
              style: const TextStyle(color: BtfColors.error),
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

/// Asks for a year of release.
class _YearDialog extends StatefulWidget {
  const _YearDialog(this.year);

  final int? year;

  @override
  State<_YearDialog> createState() => _YearDialogState();
}

class _YearDialogState extends State<_YearDialog> {
  late final _field = TextEditingController(text: widget.year?.toString());
  String? _error;

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  void _submit() {
    final year = parseYear(_field.text);
    if (year != null) return Navigator.of(context).pop(year);
    setState(
      () => _error =
          'Tape une année entre $_firstYear et ${_lastYear(DateTime.now())}.',
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Année de sortie'),
    content: TextField(
      controller: _field,
      autofocus: true,
      keyboardType: TextInputType.number,
      maxLength: 4,
      decoration: InputDecoration(
        hintText: 'Par exemple 2008',
        errorText: _error,
        errorMaxLines: 3,
      ),
      onChanged: (_) {
        if (_error != null) setState(() => _error = null);
      },
      // Keeps the keyboard when the year has to be typed again.
      onEditingComplete: _submit,
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Annuler'),
      ),
      FilledButton(onPressed: _submit, child: const Text('Filtrer')),
    ],
  );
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
    onTap: () => openWork(context, kind, work.id, work.title, candidate: work),
  );
}

class _PersonTile extends StatelessWidget {
  const _PersonTile(this.person);

  final TmdbPerson person;

  @override
  Widget build(BuildContext context) => ListTile(
    leading: PersonAvatar(person.photoUrl),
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
