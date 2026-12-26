import 'dart:async';

import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_ui/btf_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/providers.dart';
import '../platform/android_apps.dart';
import 'focus_tile.dart';
import 'live_screen.dart';
import 'person_screen.dart';
import 'player_screen.dart';
import 'screen_message.dart';
import 'work_screen.dart';
import 'works_screen.dart';

/// Search in every category and every source: one line per work, with
/// every language it exists in.
class SearchScreen extends ConsumerStatefulWidget {
  const SearchScreen({super.key, this.dictate = false});

  /// Listens to the remote's microphone as it opens.
  final bool dictate;

  @override
  ConsumerState<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends ConsumerState<SearchScreen> {
  final _query = TextEditingController();
  Timer? _debounce;
  List<SearchResult> _results = const [];
  ContentKind? _kind;

  /// The words of the last search, not of each key typed.
  String _searched = '';

  /// The results of [_searched] are not there yet.
  bool _searching = false;

  /// Opening the tab puts the cursor in the field: one can type at once.
  /// (autofocus alone does nothing while the menu keeps the focus.)
  final _field = FocusNode();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !ref.read(formFactorProvider).isMobile) {
        _field.requestFocus();
      }
      if (mounted && widget.dictate) _listen();
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _field.dispose();
    _query.dispose();
    super.dispose();
  }

  /// With « Tout », the results by kind: the kind of the best one first,
  /// then the people of TMDB.
  Widget _resultList(List<TmdbPerson> people) {
    final rows = <Object>[];
    if (_kind == null) {
      final groups = <String, List<SearchResult>>{};
      for (final r in _results) {
        final label = switch (r.kind) {
          ContentKind.live => 'Chaînes',
          ContentKind.movie => 'Films',
          ContentKind.series || ContentKind.episode => 'Séries',
        };
        (groups[label] ??= []).add(r);
      }
      for (final MapEntry(:key, :value) in groups.entries) {
        rows
          ..add('$key · ${value.length}')
          ..addAll(value);
      }
    } else {
      rows.addAll(_results);
    }
    if (people.isNotEmpty) {
      rows
        ..add('Personnes · ${people.length}')
        ..addAll(people);
    }
    return ListView.builder(
      padding: const EdgeInsets.all(8),
      itemCount: rows.length,
      itemBuilder: (context, i) => switch (rows[i]) {
        final SearchResult r => _ResultTile(
          result: r,
          onTap: () => _open(r),
          onLongPress: r.kind == ContentKind.live && r.versions.length > 1
              ? () => _chooseCopy(r)
              : null,
        ),
        final TmdbPerson p => _PersonTile(
          person: p,
          onTap: () {
            _remember(_query.text.trim());
            Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => PersonScreen(id: p.id, name: p.name),
              ),
            );
          },
        ),
        final header => Padding(
          padding: const EdgeInsets.fromLTRB(8, 12, 8, 4),
          child: Text(
            '$header',
            style: const TextStyle(
              color: BtfColors.blush,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      },
    );
  }

  Future<void> _search() async {
    _debounce?.cancel();
    final text = _query.text.trim();
    final kind = _kind;
    final path = ref.read(dbPathProvider);
    final languages = ref.read(preferredLanguagesProvider);
    const limit = 80;
    if (text.isEmpty || path == null) {
      setState(() {
        _searched = text;
        _searching = false;
        _results = ref
            .read(catalogStoreProvider)
            .search(
              text,
              kinds: {?kind},
              preferredLanguages: languages,
              limit: limit,
            );
      });
      return;
    }
    setState(() {
      _searched = text;
      _searching = true;
    });
    var results = const <SearchResult>[];
    try {
      results = await searchInIsolate(
        path,
        text,
        kinds: {?kind},
        languages: languages,
        limit: limit,
      );
    } finally {
      // Other words, or another kind, may have been asked for since.
      if (mounted && _searched == text && _kind == kind) {
        setState(() {
          _searching = false;
          _results = results;
        });
      }
    }
  }

  /// Fills the field with what the remote's microphone heard.
  Future<void> _listen() async {
    final String? heard;
    try {
      heard = await recognizeSpeech();
    } on SpeechUnavailable {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(
            content: Text('Pas de reconnaissance vocale sur cet appareil.'),
          ),
        );
      }
      return;
    }
    final text = heard?.trim() ?? '';
    if (!mounted || text.isEmpty) return;
    _query.text = text;
    _search();
  }

  /// The copies of a channel (same name, other quality or category), to
  /// play a given one.
  Future<void> _chooseCopy(SearchResult r) async {
    final store = ref.read(catalogStoreProvider);
    final copies = [
      for (final v in r.versions)
        if (store.item(v.itemId) case final item?) (v, item),
    ];
    final chosen = await showDialog<CatalogItem>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('${r.title} : ${copies.length} copies'),
        content: SizedBox(
          width: 520,
          height: 420,
          child: ListView(
            children: [
              for (final (i, (v, item)) in copies.indexed)
                ListTile(
                  autofocus: i == 0,
                  leading: ChannelLogo(url: item.logo, size: 36),
                  title: Text(v.rawName),
                  subtitle: Text(
                    [
                      ?v.categoryName,
                      if (item.epgId?.isNotEmpty ?? false) 'avec guide',
                    ].join(' · '),
                    style: const TextStyle(color: BtfColors.blush),
                  ),
                  onTap: () => Navigator.pop(context, item),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Annuler'),
          ),
        ],
      ),
    );
    if (chosen != null) _open(r, copy: chosen);
  }

  static const _recentKey = 'tv.search.recent';

  /// The last words that led to a result opened, the latest first.
  List<String> _recent() => [
    for (final w
        in (ref.read(catalogStoreProvider).setting(_recentKey) ?? '').split(
          '\n',
        ))
      if (w.isNotEmpty) w,
  ];

  void _remember(String words) {
    final key = foldDiacritics(words.toLowerCase());
    ref
        .read(catalogStoreProvider)
        .setSetting(
          _recentKey,
          [
            words,
            for (final w in _recent())
              if (foldDiacritics(w.toLowerCase()) != key) w,
          ].take(8).join('\n'),
        );
  }

  void _open(SearchResult r, {CatalogItem? copy}) {
    final store = ref.read(catalogStoreProvider);
    if (_query.text.trim() case final words when words.isNotEmpty) {
      _remember(words);
    }
    if (r.kind == ContentKind.live) {
      // Of the copies of a channel, the first one with a guide.
      CatalogItem? pick(SearchResult c) {
        if (identical(c, r) && copy != null) return copy;
        CatalogItem? first;
        for (final v in c.versions.take(12)) {
          final item = store.item(v.itemId);
          if (item == null) continue;
          first ??= item;
          if (item.epgId?.isNotEmpty ?? false) return item;
        }
        return first;
      }

      final results = _results.where((x) => x.kind == ContentKind.live);
      final channels = <CatalogItem>[];
      var index = 0;
      for (final c in results) {
        final item = pick(c);
        if (item == null) continue;
        if (identical(c, r)) index = channels.length;
        channels.add(item);
      }
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) =>
              PlayerScreen(playlist: LivePlaylist.of(channels), index: index),
        ),
      );
      return;
    }
    final item = store.item(r.versions.first.itemId);
    if (item == null) return;
    Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => WorkScreen(item: item)));
  }

  @override
  Widget build(BuildContext context) {
    final people = _kind == null && _searched.length >= 3
        ? (ref.watch(peopleSearchProvider(_searched)).value ?? const [])
              .take(5)
              .toList()
        : const <TmdbPerson>[];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          // Down leaves the field for the filters and the results (remote,
          // keyboard): a one-line field would keep it.
          child: CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
                  _field.focusInDirection(TraversalDirection.down),
            },
            child: TextField(
              controller: _query,
              focusNode: _field,
              textInputAction: TextInputAction.search,
              onChanged: (_) {
                _debounce?.cancel();
                _debounce = Timer(const Duration(milliseconds: 250), _search);
              },
              onSubmitted: (_) => _search(),
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search),
                hintText: 'Titre d’un film, d’une série, d’une chaîne…',
                border: const OutlineInputBorder(),
                suffixIcon: ClearFieldButton(_query, onCleared: _search),
              ),
            ),
          ),
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            children: [
              if (ref.read(formFactorProvider).isTv)
                Padding(
                  padding: const EdgeInsets.all(4),
                  child: FocusTile(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 6,
                    ),
                    onTap: _listen,
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.mic_none, size: 20),
                        SizedBox(width: 6),
                        Text('Dicter'),
                      ],
                    ),
                  ),
                ),
              for (final (kind, label) in [
                (null, 'Tout'),
                (ContentKind.movie, 'Films'),
                (ContentKind.series, 'Séries'),
                (ContentKind.live, 'Chaînes'),
              ])
                Padding(
                  padding: const EdgeInsets.all(4),
                  child: FocusTile(
                    selected: _kind == kind,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 6,
                    ),
                    onTap: () {
                      setState(() => _kind = kind);
                      _search();
                    },
                    child: Text(label),
                  ),
                ),
            ],
          ),
        ),
        Expanded(
          child: ref.read(formFactorProvider).isTv
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _keyboard(),
                    Expanded(child: _body(people)),
                  ],
                )
              : _body(people),
        ),
      ],
    );
  }

  /// A letter typed with the on-screen keys; null takes the last one back.
  void _type(String? key) {
    final text = _query.text;
    if (key != null) {
      _query.text = '$text$key';
    } else if (text.isNotEmpty) {
      _query.text = text.substring(0, text.length - 1);
    }
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 250), _search);
  }

  /// A-Z and 0-9 for the remote: no system keyboard to open and close.
  Widget _keyboard() {
    Widget key(Widget label, VoidCallback onTap, {String? tooltip}) {
      final tile = FocusTile(
        padding: EdgeInsets.zero,
        onTap: onTap,
        child: Center(child: label),
      );
      return Padding(
        padding: const EdgeInsets.all(2),
        child: SizedBox.square(
          dimension: 40,
          child: tooltip == null
              ? tile
              : Tooltip(message: tooltip, child: tile),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
      child: SizedBox(
        width: 6 * 44,
        child: Wrap(
          children: [
            for (final c in 'ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789'.split(''))
              key(Text(c), () => _type(c.toLowerCase())),
            key(
              const Icon(Icons.space_bar, size: 20),
              () => _type(' '),
              tooltip: 'Espace',
            ),
            key(
              const Icon(Icons.backspace_outlined, size: 20),
              () => _type(null),
              tooltip: 'Effacer une lettre',
            ),
          ],
        ),
      ),
    );
  }

  Widget _body(List<TmdbPerson> people) {
    return _results.isEmpty && _query.text.trim().isEmpty
        ? _recentSearches()
        : _results.isEmpty && people.isEmpty && _searching
        ? const SizedBox.shrink()
        : _results.isEmpty && people.isEmpty
        ? ScreenMessage(switch (_kind) {
            null => 'Aucun résultat.',
            ContentKind.movie => 'Aucun film. Essaie « Tout ».',
            ContentKind.live => 'Aucune chaîne. Essaie « Tout ».',
            _ => 'Aucune série. Essaie « Tout ».',
          })
        : _resultList(people);
  }

  Widget _recentSearches() {
    final recent = _recent();
    if (recent.isEmpty) {
      return const ScreenMessage(
        'Cherche dans toutes les catégories et toutes les langues.',
      );
    }
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text(
          'Dernières recherches',
          style: TextStyle(color: BtfColors.blush),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final w in recent)
              FocusTile(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 6,
                ),
                onTap: () {
                  _query.text = w;
                  _search();
                },
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.history, size: 18),
                    const SizedBox(width: 6),
                    Text(w),
                  ],
                ),
              ),
          ],
        ),
      ],
    );
  }
}

/// An actor or a director: opens what the playlist has of them.
class _PersonTile extends StatelessWidget {
  const _PersonTile({required this.person, required this.onTap});

  final TmdbPerson person;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    const icon = Icon(Icons.person, color: BtfColors.blush);
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: FocusTile(
        onTap: onTap,
        child: Row(
          children: [
            ClipOval(
              child: SizedBox.square(
                dimension: 48,
                child: person.photo == null
                    ? const ColoredBox(color: BtfColors.dusk, child: icon)
                    : Image.network(
                        'https://image.tmdb.org/t/p/w185${person.photo}',
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => icon,
                      ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    person.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (person.knownFor.isNotEmpty)
                    Text(
                      person.knownFor.take(3).join(', '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: BtfColors.blush,
                        fontSize: 12,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ResultTile extends StatelessWidget {
  const _ResultTile({
    required this.result,
    required this.onTap,
    this.onLongPress,
  });

  final SearchResult result;
  final VoidCallback onTap;

  /// A channel with several copies: choose which one to play.
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final r = result;
    final live = r.kind == ContentKind.live;
    final kindLabel = switch (r.kind) {
      ContentKind.live => 'Chaîne',
      ContentKind.movie => 'Film',
      ContentKind.series || ContentKind.episode => 'Série',
    };
    final languages = [for (final l in r.languages) languageLabel(l)]..sort();
    final subtitles = [for (final l in r.subtitleLanguages) languageLabel(l)]
      ..sort();
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: FocusTile(
        onTap: onTap,
        onLongPress: onLongPress,
        child: Row(
          children: [
            SizedBox(
              width: 48,
              height: live ? 48 : 72,
              child: live
                  ? ChannelLogo(url: r.logo, size: 48)
                  : ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: Poster(url: r.logo, title: r.title),
                    ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    r.year == null ? r.title : '${r.title} (${r.year})',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (r.originalTitle != null &&
                      normalizeTitle(r.originalTitle!) !=
                          normalizeTitle(r.title))
                    Text(
                      r.originalTitle!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: BtfColors.blush,
                        fontStyle: FontStyle.italic,
                        fontSize: 12,
                      ),
                    ),
                  const SizedBox(height: 4),
                  Wrap(
                    runSpacing: 4,
                    children: [
                      InfoTag(kindLabel, strong: true),
                      for (final l in languages) InfoTag(l),
                      for (final l in subtitles) InfoTag('ST $l'),
                    ],
                  ),
                ],
              ),
            ),
            if (r.versions.length > 1)
              Text(
                '${r.versions.length} ${live ? 'copies' : 'versions'}',
                style: const TextStyle(color: BtfColors.blush, fontSize: 12),
              ),
          ],
        ),
      ),
    );
  }
}
