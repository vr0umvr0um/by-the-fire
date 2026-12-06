import 'dart:isolate';

import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_ui/btf_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/providers.dart';
import '../platform/save_download.dart';
import 'edit_actions.dart';
import 'focus_tile.dart';
import 'live_screen.dart';

/// The personal layer over the active source: categories, entries, custom
/// groups, M3U export. Hidden things are listed here (greyed), and only
/// here.
class PlaylistEditorScreen extends ConsumerStatefulWidget {
  const PlaylistEditorScreen({super.key});

  @override
  ConsumerState<PlaylistEditorScreen> createState() =>
      _PlaylistEditorScreenState();
}

enum _Tab { live, movies, series, groups }

class _PlaylistEditorScreenState extends ConsumerState<PlaylistEditorScreen> {
  _Tab _tab = _Tab.live;

  @override
  Widget build(BuildContext context) {
    final source = ref.watch(activeSourceProvider);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Modifier la playlist'),
        actions: [
          if (source != null)
            TextButton.icon(
              icon: const Icon(Icons.file_download_outlined),
              label: const Text('Exporter en M3U'),
              onPressed: () => _export(source),
            ),
        ],
      ),
      body: source == null
          ? const Center(child: Text('Aucune source.'))
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                  child: Wrap(
                    spacing: 8,
                    children: [
                      for (final (tab, label) in const [
                        (_Tab.live, 'Chaînes'),
                        (_Tab.movies, 'Films'),
                        (_Tab.series, 'Séries'),
                        (_Tab.groups, 'Mes groupes'),
                      ])
                        ChoiceChip(
                          label: Text(label),
                          selected: _tab == tab,
                          onSelected: (_) => setState(() => _tab = tab),
                        ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                  child: Text(
                    'Tes modifications restent sur cet appareil et survivent '
                    'aux mises à jour de la playlist.${switch (_tab) {
                      _Tab.live => ' OK maintenu (ou clic droit) sur une '
                          'chaîne, dans « Direct », ouvre aussi ces actions.',
                      _Tab.movies => ' Pour renommer ou masquer un film : '
                          'sa fiche, puis « Modifier ».',
                      _Tab.series => ' Pour renommer ou masquer une série : '
                          'sa fiche, puis « Modifier ».',
                      _Tab.groups => '',
                    }}',
                    style: const TextStyle(
                      color: BtfColors.blush,
                      fontSize: 12,
                    ),
                  ),
                ),
                Expanded(
                  child: FocusTraversalGroup(
                    child: switch (_tab) {
                      _Tab.live => _CategoryEditor(
                        source: source,
                        kind: ContentKind.live,
                      ),
                      _Tab.movies => _CategoryEditor(
                        source: source,
                        kind: ContentKind.movie,
                      ),
                      _Tab.series => _CategoryEditor(
                        source: source,
                        kind: seriesKindOf(source),
                      ),
                      _Tab.groups => const _GroupsEditor(),
                    },
                  ),
                ),
              ],
            ),
    );
  }

  Future<void> _export(CatalogSource source) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Exporter les chaînes en M3U'),
        content: const Text(
          'Le fichier reprend tes groupes, tes catégories renommées et '
          'réordonnées, sans ce que tu as masqué.\n\n'
          'Attention : les liens d’une source Xtream contiennent ton '
          'identifiant et ton mot de passe. Garde ce fichier pour toi.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Annuler'),
          ),
          FilledButton(
            autofocus: true,
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Exporter'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      final credentials = source.kind == SourceKind.xtream
          ? await ref.read(xtreamCredentialsProvider(source.id).future)
          : null;
      final path = ref.read(dbPathProvider);
      final sourceId = source.id;
      String build(CatalogStore store) => store.exportM3u(
        sourceId,
        (i) => i.url ?? credentials?.streamUrl(i.kind, i.externalId).toString(),
      );
      final m3u = path == null
          ? build(ref.read(catalogStoreProvider))
          : await Isolate.run(() {
              final store = CatalogStore.open(path);
              try {
                return build(store);
              } finally {
                store.close();
              }
            });
      final name = source.name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
      final where = await saveDownload('By The Fire - $name.m3u', m3u);
      messenger.showSnackBar(
        SnackBar(
          content: Text('Playlist enregistrée : $where'),
          duration: const Duration(seconds: 8),
        ),
      );
    } on Object catch (e) {
      messenger.showSnackBar(
        SnackBar(content: Text('Export impossible : ${e.runtimeType}')),
      );
    }
  }
}

/// The label a provider puts before its category names: "AR" for
/// "AR | ARAB SPORT", "EN" for "[EN] NETFLIX". Null without one.
String? categoryPrefix(String name) {
  final m = RegExp(r'^\s*(?:\[([^\]]{1,12})\]|([^|:\[\]]{1,12}?)\s*[|:])')
      .firstMatch(name);
  final prefix = (m?[1] ?? m?[2])?.trim().toUpperCase();
  return prefix == null || prefix.isEmpty ? null : prefix;
}

/// Categories of a kind, hidden ones included, and the hidden entries.
class _CategoryEditor extends ConsumerStatefulWidget {
  const _CategoryEditor({required this.source, required this.kind});

  final CatalogSource source;
  final ContentKind kind;

  @override
  ConsumerState<_CategoryEditor> createState() => _CategoryEditorState();
}

class _CategoryEditorState extends ConsumerState<_CategoryEditor> {
  String _filter = '';
  final _filterField = TextEditingController();

  @override
  void dispose() {
    _filterField.dispose();
    super.dispose();
  }

  CatalogSource get source => widget.source;
  ContentKind get kind => widget.kind;

  @override
  Widget build(BuildContext context) {
    ref.watch(catalogRevisionProvider);
    final store = ref.watch(catalogStoreProvider);
    final filter = _filter.trim().toLowerCase();
    // Empty categories are of no use: not listed.
    final all = [
      for (final c in store.categories(source.id, kind, includeHidden: true))
        if (c.itemCount > 0) c,
    ];
    final categories = [
      for (final c in all)
        if (filter.isEmpty ||
            c.name.toLowerCase().contains(filter) ||
            (c.originalName?.toLowerCase().contains(filter) ?? false))
          c,
    ];
    final hidden = store.hiddenItemCount(source.id, kind);
    if (all.isEmpty && hidden == 0) {
      return const Center(child: Text('Rien dans cette partie.'));
    }
    return ListView(
      padding: const EdgeInsets.all(8),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
          child: TextField(
            controller: _filterField,
            onChanged: (v) => setState(() => _filter = v),
            decoration: InputDecoration(
              prefixIcon: const Icon(Icons.search),
              hintText: 'Chercher une catégorie',
              isDense: true,
              suffixIcon: ClearFieldButton(
                _filterField,
                onCleared: () => setState(() => _filter = ''),
              ),
            ),
          ),
        ),
        if (hidden > 0)
          FocusTile(
            onTap: () => _open(
              context,
              _ItemsEditor(
                source: source,
                kind: kind,
                title: 'Masqués',
                hiddenOnly: true,
              ),
            ),
            child: Row(
              children: [
                const Icon(Icons.visibility_off_outlined, size: 18),
                const SizedBox(width: 8),
                const Expanded(child: Text('Éléments masqués')),
                Text('$hidden', style: const TextStyle(color: BtfColors.blush)),
              ],
            ),
          ),
        for (final (i, c) in categories.indexed)
          FocusTile(
            autofocus: i == 0 && hidden == 0,
            onTap: () => _actions(context, ref, c, all),
            onLongPress: () => _actions(context, ref, c, all),
            child: _NameRow(
              name: c.name,
              original: c.originalName,
              hidden: c.hidden,
              trailing: '${c.itemCount}',
            ),
          ),
      ],
    );
  }

  void _actions(
    BuildContext context,
    WidgetRef ref,
    CategoryEntry c,
    List<CategoryEntry> all,
  ) {
    final store = ref.read(catalogStoreProvider);
    final messenger = ScaffoldMessenger.maybeOf(context);
    void done(String message, Undo undo) =>
        applyEdit(ref, messenger, message, undo);
    // Place among all the categories (hidden ones included), as moved.
    final index = all.indexWhere((x) => x.externalId == c.externalId);
    // Every category with the same label: "AR | …", "[EN] …".
    final prefix = categoryPrefix(c.originalName ?? c.name);
    final family = prefix == null
        ? const <CategoryEntry>[]
        : [
            for (final x in all)
              if (categoryPrefix(x.originalName ?? x.name) == prefix) x,
          ];
    void setFamilyHidden(bool value) {
      final undos = [
        for (final x in family)
          if (x.hidden != value)
            store.setCategoryHidden(source.id, kind, x.externalId, value),
      ];
      done(
        value
            ? '${undos.length} catégories « $prefix » masquées'
            : '${undos.length} catégories « $prefix » affichées',
        () {
          for (final u in undos.reversed) {
            u();
          }
        },
      );
    }

    showActions(context, c.name, [
      EditAction(Icons.list, 'Voir le contenu', () {
        _open(
          context,
          _ItemsEditor(
            source: source,
            kind: kind,
            title: c.name,
            categoryId: c.externalId,
          ),
        );
      }),
      EditAction(Icons.edit_outlined, 'Renommer', () async {
        final name = await askName(
          context,
          title: 'Renommer la catégorie',
          initial: c.name,
          original: c.originalName ?? c.name,
        );
        if (name == null) return;
        done(
          'Catégorie renommée',
          store.renameCategory(source.id, kind, c.externalId, name),
        );
      }),
      EditAction(
        c.hidden ? Icons.visibility_outlined : Icons.visibility_off_outlined,
        c.hidden ? 'Afficher' : 'Masquer',
        () => done(
          c.hidden ? '${c.name} affichée' : '${c.name} masquée',
          store.setCategoryHidden(source.id, kind, c.externalId, !c.hidden),
        ),
      ),
      if (index > 0) ...[
        EditAction(Icons.vertical_align_top, 'Mettre en tête', () {
          done(
            'Catégorie mise en tête',
            store.moveCategoryToTop(source.id, kind, c.externalId),
          );
        }),
        EditAction(Icons.arrow_upward, 'Monter', () {
          done(
            'Catégorie déplacée',
            store.moveCategory(source.id, kind, c.externalId, -1),
          );
        }),
      ],
      if (index < all.length - 1)
        EditAction(Icons.arrow_downward, 'Descendre', () {
          done(
            'Catégorie déplacée',
            store.moveCategory(source.id, kind, c.externalId, 1),
          );
        }),
      if (c.edited)
        EditAction(Icons.restore, 'Rétablir l’original', () {
          done(
            '${c.originalName ?? c.name} rétablie',
            store.resetCategory(source.id, kind, c.externalId),
          );
        }),
      // Last, apart from the single ones: OK on a nearby action must never
      // hide hundreds of categories at once.
      if (family.length > 1 && family.any((x) => !x.hidden))
        EditAction(
          Icons.visibility_off,
          'Masquer les ${family.length} catégories « $prefix »',
          () => setFamilyHidden(true),
        ),
      if (family.length > 1 && family.any((x) => x.hidden))
        EditAction(
          Icons.visibility,
          'Afficher les ${family.length} catégories « $prefix »',
          () => setFamilyHidden(false),
        ),
    ]);
  }
}

/// Entries of one category (hidden ones included), or every hidden entry.
class _ItemsEditor extends ConsumerWidget {
  const _ItemsEditor({
    required this.source,
    required this.kind,
    required this.title,
    this.categoryId,
    this.hiddenOnly = false,
  });

  final CatalogSource source;
  final ContentKind kind;
  final String title;
  final String? categoryId;
  final bool hiddenOnly;

  static const _page = 100;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(catalogRevisionProvider);
    ref.watch(userDataRevisionProvider);
    final store = ref.watch(catalogStoreProvider);
    final List<CatalogItem> Function(int index) at;
    final int count;
    if (hiddenOnly) {
      final items = store.hiddenItems(source.id, kind);
      count = items.length;
      at = (i) => [items[i]];
    } else {
      count = store.itemCount(
        source.id,
        kind,
        categoryId: categoryId,
        includeHidden: true,
      );
      final pages = <int, List<CatalogItem>>{};
      at = (i) {
        final page = pages.putIfAbsent(
          i ~/ _page,
          () => store.items(
            source.id,
            kind,
            categoryId: categoryId,
            includeHidden: true,
            offset: i ~/ _page * _page,
            limit: _page,
          ),
        );
        return [if (i % _page < page.length) page[i % _page]];
      };
    }
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: count == 0
          ? const Center(child: Text('Vide.'))
          : ListView.builder(
              padding: const EdgeInsets.all(8),
              itemCount: count,
              itemExtent: 56,
              itemBuilder: (context, i) {
                final found = at(i);
                if (found.isEmpty) return const SizedBox.shrink();
                final item = found.single;
                void open() => kind == ContentKind.live
                    ? showChannelActions(
                        context,
                        ref,
                        item,
                        movable: !hiddenOnly,
                      )
                    : showActions(
                        context,
                        item.title,
                        itemActions(context, ref, item),
                      );
                return FocusTile(
                  autofocus: i == 0,
                  onTap: open,
                  onLongPress: open,
                  child: _NameRow(
                    name: item.title,
                    original: item.originalName,
                    hidden: item.hidden,
                    trailing: item.year == null ? null : '${item.year}',
                    // "TF1" 4K and "TF1" FHD: the tags tell them apart.
                    tags: [...itemTags(item)],
                  ),
                );
              },
            ),
    );
  }
}

/// Custom groups of channels.
class _GroupsEditor extends ConsumerWidget {
  const _GroupsEditor();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(catalogRevisionProvider);
    final store = ref.watch(catalogStoreProvider);
    final groups = store.customGroups(ContentKind.live);
    return ListView(
      padding: const EdgeInsets.all(8),
      children: [
        FocusTile(
          autofocus: groups.isEmpty,
          onTap: () async {
            final messenger = ScaffoldMessenger.maybeOf(context);
            final name = await askName(context, title: 'Nouveau groupe');
            if (name == null || name.isEmpty) return;
            final id = store.createGroup(ContentKind.live, name);
            applyEdit(
              ref,
              messenger,
              'Groupe « $name » créé : ajoute-lui des chaînes',
              () => store.deleteGroup(id),
            );
          },
          child: const Row(
            children: [
              Icon(Icons.create_new_folder_outlined, size: 18),
              SizedBox(width: 8),
              Text('Nouveau groupe'),
            ],
          ),
        ),
        for (final (i, g) in groups.indexed)
          FocusTile(
            autofocus: i == 0,
            onTap: () => _actions(context, ref, g),
            onLongPress: () => _actions(context, ref, g),
            child: _NameRow(name: g.name, trailing: '${g.itemCount}'),
          ),
        const Padding(
          padding: EdgeInsets.all(12),
          child: Text(
            'Pour ajouter une chaîne à un groupe : OK maintenu (ou clic '
            'droit) sur la chaîne, puis « Ajouter à un groupe ». Les groupes '
            'apparaissent en haut de « Direct ».',
            style: TextStyle(color: BtfColors.blush, fontSize: 12),
          ),
        ),
      ],
    );
  }

  void _actions(BuildContext context, WidgetRef ref, CustomGroup g) {
    final store = ref.read(catalogStoreProvider);
    final groups = store.customGroups(ContentKind.live);
    final index = groups.indexWhere((x) => x.id == g.id);
    final messenger = ScaffoldMessenger.maybeOf(context);
    void done(String message, Undo undo) =>
        applyEdit(ref, messenger, message, undo);
    showActions(context, g.name, [
      EditAction(Icons.list, 'Voir les chaînes', () {
        _open(context, _GroupItems(group: g));
      }),
      EditAction(Icons.edit_outlined, 'Renommer', () async {
        final name = await askName(
          context,
          title: 'Renommer le groupe',
          initial: g.name,
        );
        if (name == null || name.isEmpty) return;
        done('Groupe renommé', store.renameGroup(g.id, name));
      }),
      // Not at the edges (nothing would move).
      if (index > 0)
        EditAction(Icons.arrow_upward, 'Monter', () {
          done('Groupe déplacé', store.moveGroup(ContentKind.live, g.id, -1));
        }),
      if (index < groups.length - 1)
        EditAction(Icons.arrow_downward, 'Descendre', () {
          done('Groupe déplacé', store.moveGroup(ContentKind.live, g.id, 1));
        }),
      EditAction(Icons.delete_outline, 'Supprimer le groupe', () {
        done('Groupe « ${g.name} » supprimé', store.deleteGroup(g.id));
      }),
    ]);
  }
}

class _GroupItems extends ConsumerWidget {
  const _GroupItems({required this.group});

  final CustomGroup group;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(catalogRevisionProvider);
    final store = ref.watch(catalogStoreProvider);
    final items = store.groupItems(group.id);
    return Scaffold(
      appBar: AppBar(title: Text(group.name)),
      body: items.isEmpty
          ? const Center(child: Text('Aucune chaîne dans ce groupe.'))
          : ListView(
              padding: const EdgeInsets.all(8),
              children: [
                for (final (i, item) in items.indexed)
                  FocusTile(
                    autofocus: i == 0,
                    onTap: () => showChannelActions(
                      context,
                      ref,
                      item,
                      groupId: group.id,
                    ),
                    child: _NameRow(
                      name: item.title,
                      original: item.originalName,
                      hidden: item.hidden,
                    ),
                  ),
              ],
            ),
    );
  }
}

class _NameRow extends StatelessWidget {
  const _NameRow({
    required this.name,
    this.original,
    this.hidden = false,
    this.trailing,
    this.tags = const [],
  });

  final String name;
  final List<Widget> tags;
  final String? original;
  final bool hidden;
  final String? trailing;

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: hidden ? 0.5 : 1,
      child: Row(
        children: [
          if (hidden) ...[
            const Icon(Icons.visibility_off_outlined, size: 18),
            const SizedBox(width: 8),
          ],
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
                if (original != null)
                  Text(
                    original!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: BtfColors.blush,
                      fontSize: 12,
                      fontStyle: FontStyle.italic,
                    ),
                  ),
              ],
            ),
          ),
          ...tags,
          if (trailing != null) ...[
            const SizedBox(width: 8),
            Text(trailing!, style: const TextStyle(color: BtfColors.blush)),
          ],
        ],
      ),
    );
  }
}

void _open(BuildContext context, Widget screen) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => screen));
