import 'dart:async';

import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_ui/btf_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/providers.dart';
import 'focus_tile.dart';
import 'live_screen.dart';
import 'player_screen.dart';
import 'work_screen.dart';
import 'works_screen.dart';

/// Search in every category and every source: one line per work, with
/// every language it exists in.
class SearchScreen extends ConsumerStatefulWidget {
  const SearchScreen({super.key});

  @override
  ConsumerState<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends ConsumerState<SearchScreen> {
  final _query = TextEditingController();
  Timer? _debounce;
  List<SearchResult> _results = const [];
  ContentKind? _kind;

  @override
  void dispose() {
    _debounce?.cancel();
    _query.dispose();
    super.dispose();
  }

  void _search() {
    final text = _query.text.trim();
    final kinds = switch (_kind) {
      null => null,
      ContentKind.series => {ContentKind.series, ContentKind.episode},
      final k => {k},
    };
    setState(
      () => _results = text.isEmpty
          ? const []
          : ref
                .read(catalogStoreProvider)
                .search(
                  text,
                  kinds: kinds,
                  preferredLanguages: ref.read(preferredLanguagesProvider),
                  limit: 80,
                ),
    );
  }

  void _open(SearchResult r) {
    final store = ref.read(catalogStoreProvider);
    if (r.kind == ContentKind.live) {
      // Of the copies of a channel, the first one with a guide.
      CatalogItem? pick(SearchResult c) {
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
    final mobile = ref.watch(formFactorProvider).isMobile;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: TextField(
            controller: _query,
            autofocus: !mobile,
            textInputAction: TextInputAction.search,
            onChanged: (_) {
              _debounce?.cancel();
              _debounce = Timer(const Duration(milliseconds: 250), _search);
            },
            onSubmitted: (_) => _search(),
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search),
              hintText: 'Titre d’un film, d’une série, d’une chaîne…',
              border: OutlineInputBorder(),
            ),
          ),
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            children: [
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
          child: _results.isEmpty
              ? Center(
                  child: Text(
                    _query.text.trim().isEmpty
                        ? 'Cherche dans toutes les catégories et toutes les langues.'
                        : 'Aucun résultat.',
                    style: const TextStyle(color: BtfColors.blush),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.all(8),
                  itemCount: _results.length,
                  itemBuilder: (context, i) => _ResultTile(
                    result: _results[i],
                    onTap: () => _open(_results[i]),
                  ),
                ),
        ),
      ],
    );
  }
}

class _ResultTile extends StatelessWidget {
  const _ResultTile({required this.result, required this.onTap});

  final SearchResult result;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final r = result;
    final live = r.kind == ContentKind.live;
    final kindLabel = switch (r.kind) {
      ContentKind.live => 'Chaîne',
      ContentKind.movie => 'Film',
      ContentKind.series || ContentKind.episode => 'Série',
    };
    final languages = [
      for (final l in r.languages)
        l == multiLanguage ? 'MULTI' : l.toUpperCase(),
    ]..sort();
    final subtitles = [for (final l in r.subtitleLanguages) l.toUpperCase()]
      ..sort();
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: FocusTile(
        onTap: onTap,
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
                '${r.versions.length} versions',
                style: const TextStyle(color: BtfColors.blush, fontSize: 12),
              ),
          ],
        ),
      ),
    );
  }
}
