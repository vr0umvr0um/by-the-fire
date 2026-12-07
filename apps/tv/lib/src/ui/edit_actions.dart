import 'package:btf_catalog/btf_catalog.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/guide.dart';
import '../data/providers.dart';

/// One choice of an action menu.
class EditAction {
  const EditAction(this.icon, this.label, this.onSelected);

  final IconData icon;
  final String label;
  final VoidCallback onSelected;
}

/// Action menu that works with the remote: the first action has the focus.
Future<void> showActions(
  BuildContext context,
  String title,
  List<EditAction> actions,
) async {
  final chosen = await showDialog<EditAction>(
    context: context,
    builder: (context) => SimpleDialog(
      title: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis),
      children: [
        for (final (i, a) in actions.indexed)
          ListTile(
            autofocus: i == 0,
            leading: Icon(a.icon),
            title: Text(a.label),
            onTap: () => Navigator.pop(context, a),
          ),
      ],
    ),
  );
  chosen?.onSelected();
}

/// Asks for a name. Returns null if cancelled, an empty string to go back
/// to the provider's name.
Future<String?> askName(
  BuildContext context, {
  required String title,
  String? initial,
  String? original,
}) {
  final controller = TextEditingController(text: initial);
  return showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: controller,
            autofocus: true,
            textInputAction: TextInputAction.done,
            onSubmitted: (v) => Navigator.pop(context, v.trim()),
          ),
          if (original != null) ...[
            const SizedBox(height: 8),
            Text(
              'Nom d’origine : $original',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Annuler'),
        ),
        if (original != null)
          TextButton(
            onPressed: () => Navigator.pop(context, ''),
            child: const Text('Nom d’origine'),
          ),
        FilledButton(
          onPressed: () => Navigator.pop(context, controller.text.trim()),
          child: const Text('Valider'),
        ),
      ],
    ),
  );
}

/// Refreshes the screens after an edit and offers to undo it.
void applyEdit(
  WidgetRef ref,
  ScaffoldMessengerState? messenger,
  String message,
  Undo undo,
) {
  void refresh() {
    ref.read(catalogRevisionProvider.notifier).bump();
    ref.read(userDataRevisionProvider.notifier).bump();
  }

  refresh();
  messenger
    ?..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(message),
        duration: const Duration(seconds: 6),
        // With an action, a snack bar stays until closed unless told
        // otherwise: "Annuler" is offered for 6 seconds, then it goes.
        persist: false,
        action: SnackBarAction(
          label: 'Annuler',
          onPressed: () {
            undo();
            refresh();
          },
        ),
      ),
    );
}

/// Corrects the audio language read in [item]'s name: one language,
/// MULTI, or back to the provider's.
Future<void> correctLanguage(
  BuildContext context,
  WidgetRef ref,
  CatalogItem item,
) async {
  final store = ref.read(catalogStoreProvider);
  final messenger = ScaffoldMessenger.maybeOf(context);
  final rest = languageCodes.values.toSet()..removeAll(['fr', 'en']);
  final codes = ['fr', 'en', multiLanguage, ...rest.toList()..sort()];
  final provider = item.providerAudio.isEmpty
      ? 'aucune'
      : item.providerAudio.map(languageLabel).join(', ');
  final current = item.audio.length == 1 ? item.audio.single : null;
  final chosen = await showDialog<String>(
    context: context,
    builder: (context) => SimpleDialog(
      title: Text(
        'Langue de ${item.title}',
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      children: [
        ListTile(
          autofocus: current == null,
          leading: const Icon(Icons.restore),
          title: Text('Celle du fournisseur ($provider)'),
          onTap: () => Navigator.pop(context, ''),
        ),
        for (final code in codes)
          ListTile(
            autofocus: code == current,
            leading: Icon(code == current ? Icons.check : null),
            title: Text(languageLabel(code)),
            onTap: () => Navigator.pop(context, code),
          ),
      ],
    ),
  );
  if (chosen == null) return;
  applyEdit(
    ref,
    messenger,
    chosen.isEmpty
        ? 'Langue du fournisseur rétablie'
        : 'Langue : ${languageLabel(chosen)}',
    store.setItemsAudio([item], chosen.isEmpty ? null : {chosen}),
  );
}

/// Lets the user pick a custom group of [kind], or create one. Returns the
/// group id, or null if cancelled.
Future<int?> pickGroup(
  BuildContext context,
  WidgetRef ref,
  ContentKind kind,
) async {
  final store = ref.read(catalogStoreProvider);
  final groups = store.customGroups(kind);
  final chosen = await showDialog<int>(
    context: context,
    builder: (context) => SimpleDialog(
      title: const Text('Ajouter au groupe'),
      children: [
        for (final (i, g) in groups.indexed)
          ListTile(
            autofocus: i == 0,
            leading: const Icon(Icons.folder_special_outlined),
            title: Text(g.name),
            trailing: Text('${g.itemCount}'),
            onTap: () => Navigator.pop(context, g.id),
          ),
        ListTile(
          autofocus: groups.isEmpty,
          leading: const Icon(Icons.create_new_folder_outlined),
          title: const Text('Nouveau groupe…'),
          onTap: () => Navigator.pop(context, -1),
        ),
      ],
    ),
  );
  if (chosen != -1 || !context.mounted) return chosen;
  final name = await askName(context, title: 'Nouveau groupe');
  if (name == null || name.isEmpty) return null;
  return store.createGroup(kind, name);
}

/// Everything that can be done to a channel: favorite, groups, name,
/// visibility, place. [groupId]: the channel is shown in that group.
Future<void> showChannelActions(
  BuildContext context,
  WidgetRef ref,
  CatalogItem item, {
  int? groupId,
  bool movable = true,
}) {
  final store = ref.read(catalogStoreProvider);
  final messenger = ScaffoldMessenger.maybeOf(context);
  void done(String message, Undo undo) =>
      applyEdit(ref, messenger, message, undo);
  final favorite = store.isFavorite(
    item.sourceId,
    ContentKind.live,
    item.externalId,
  );
  final inGroup = groupId == null
      ? const <CatalogItem>[]
      : store.groupItems(groupId);
  final place = inGroup.indexWhere((x) => x.externalId == item.externalId);
  return showActions(context, item.title, [
    EditAction(
      favorite ? Icons.star : Icons.star_border,
      favorite ? 'Retirer des favoris' : 'Ajouter aux favoris',
      () {
        store.setFavorite(
          item.sourceId,
          ContentKind.live,
          item.externalId,
          !favorite,
        );
        done(
          favorite
              ? '${item.title} retirée des favoris'
              : '${item.title} ajoutée aux favoris',
          () => store.setFavorite(
            item.sourceId,
            ContentKind.live,
            item.externalId,
            favorite,
          ),
        );
      },
    ),
    EditAction(Icons.calendar_view_week, 'Associer au guide…', () async {
      if (store.epgChannelCount(item.sourceId) == 0) {
        messenger?.showSnackBar(
          const SnackBar(
            // Say exactly where: the switch is in the source's form.
            content: Text(
              'Associer une chaîne demande le guide complet. Dans '
              'Réglages, modifie la source (crayon) et active « Guide '
              'complet du fournisseur », ou indique l’adresse d’un guide '
              'XMLTV.',
            ),
            duration: Duration(seconds: 8),
          ),
        );
        return;
      }
      final choice = await showDialog<_EpgChoice>(
        context: context,
        builder: (_) => _EpgChannelDialog(item: item),
      );
      if (choice == null) return;
      done(
        choice.id == null
            ? 'Guide du fournisseur rétabli'
            : '${item.title} associée à ${choice.name}',
        store.setEpgId(item, choice.id),
      );
      // The full guide keeps only the channels in use: read it again.
      await ref.read(guideControllerProvider.notifier).refresh(item.sourceId);
    }),
    if (groupId == null)
      EditAction(
        Icons.folder_special_outlined,
        'Ajouter à un groupe…',
        () async {
          final existing = {
            for (final g in store.customGroups(ContentKind.live)) g.id,
          };
          final id = await pickGroup(context, ref, ContentKind.live);
          if (id == null) return;
          final undoAdd = store.addToGroup(id, item);
          // A group made for this channel goes away with the undo.
          done('${item.title} ajoutée au groupe', () {
            undoAdd();
            if (!existing.contains(id)) store.deleteGroup(id);
          });
        },
      )
    else ...[
      // Not at the edges of the group (nothing would move).
      if (place > 0)
        EditAction(Icons.arrow_upward, 'Monter dans le groupe', () {
          done('Chaîne déplacée', store.moveInGroup(groupId, item, -1));
        }),
      if (place < inGroup.length - 1)
        EditAction(Icons.arrow_downward, 'Descendre dans le groupe', () {
          done('Chaîne déplacée', store.moveInGroup(groupId, item, 1));
        }),
      EditAction(Icons.folder_off_outlined, 'Retirer du groupe', () {
        done(
          '${item.title} retirée du groupe',
          store.removeFromGroup(groupId, item),
        );
      }),
    ],
    ..._itemEdits(
      context,
      ref,
      item,
      done,
      movable: movable && groupId == null,
    ),
  ]);
}

/// Name, visibility and place of a catalog entry.
List<EditAction> itemActions(
  BuildContext context,
  WidgetRef ref,
  CatalogItem item, {
  bool movable = false,
}) {
  final messenger = ScaffoldMessenger.maybeOf(context);
  return _itemEdits(
    context,
    ref,
    item,
    (message, undo) => applyEdit(ref, messenger, message, undo),
    movable: movable,
  );
}

List<EditAction> _itemEdits(
  BuildContext context,
  WidgetRef ref,
  CatalogItem item,
  void Function(String message, Undo undo) done, {
  required bool movable,
}) {
  final store = ref.read(catalogStoreProvider);
  return [
    EditAction(Icons.edit_outlined, 'Renommer', () async {
      final name = await askName(
        context,
        title: 'Renommer',
        initial: item.title,
        original: item.originalName ?? item.title,
      );
      if (name == null) return;
      done('Renommé', store.renameItems([item], name));
    }),
    EditAction(
      Icons.translate,
      'Corriger la langue…',
      () => correctLanguage(context, ref, item),
    ),
    EditAction(
      item.hidden ? Icons.visibility_outlined : Icons.visibility_off_outlined,
      item.hidden ? 'Afficher' : 'Masquer',
      () => done(
        item.hidden ? '${item.title} affiché' : '${item.title} masqué',
        store.setItemsHidden([item], !item.hidden),
      ),
    ),
    if (movable) ...[
      // Not at the edges of its category (nothing would move).
      if (!_atEdge(store, item, last: false))
        EditAction(Icons.arrow_upward, 'Monter', () {
          done('Déplacé', store.moveItem(item, -1));
        }),
      if (!_atEdge(store, item, last: true))
        EditAction(Icons.arrow_downward, 'Descendre', () {
          done('Déplacé', store.moveItem(item, 1));
        }),
      EditAction(Icons.vertical_align_top, 'Mettre en tête', () {
        done('Déplacé en tête', store.moveItemToTop(item));
      }),
    ],
    if (item.edited)
      EditAction(Icons.restore, 'Rétablir l’original', () {
        done('Rétabli', store.resetItems([item]));
      }),
  ];
}

class _EpgChoice {
  const _EpgChoice(this.id, this.name);
  final String? id;
  final String name;
}

/// Finds the guide channel of a channel, by name or id.
class _EpgChannelDialog extends ConsumerStatefulWidget {
  const _EpgChannelDialog({required this.item});

  final CatalogItem item;

  @override
  ConsumerState<_EpgChannelDialog> createState() => _EpgChannelDialogState();
}

class _EpgChannelDialogState extends ConsumerState<_EpgChannelDialog> {
  late final _query = TextEditingController(text: _guess(widget.item.title));

  /// The channel name without its country prefix and quality suffix.
  static String _guess(String title) => title
      .replaceFirst(RegExp(r'^[A-Z]{2,3}\s*[|:-]\s*'), '')
      .replaceAll(
        RegExp(r'\b(FHD|UHD|HD|SD|4K|HEVC)\b', caseSensitive: false),
        '',
      )
      .trim();

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final store = ref.read(catalogStoreProvider);
    final results = store.epgChannels(widget.item.sourceId, _query.text);
    final current = widget.item.epgKey;
    return AlertDialog(
      title: Text('Guide de ${widget.item.title}'),
      content: SizedBox(
        width: 520,
        height: 440,
        child: Column(
          children: [
            TextField(
              controller: _query,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                labelText: 'Chaîne du guide',
                prefixIcon: Icon(Icons.search),
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: results.isEmpty
                  ? const Center(child: Text('Aucune chaîne trouvée.'))
                  : ListView.builder(
                      itemCount: results.length,
                      itemBuilder: (context, i) {
                        final c = results[i];
                        final now = store
                            .nowNext(
                              widget.item.sourceId,
                              c.id.toLowerCase(),
                              DateTime.now(),
                            )
                            .current;
                        return ListTile(
                          autofocus: i == 0,
                          selected: c.id.toLowerCase() == current,
                          title: Text(c.name),
                          subtitle: Text(
                            now == null ? c.id : '${c.id} · ${now.title}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          onTap: () =>
                              Navigator.pop(context, _EpgChoice(c.id, c.name)),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
      actions: [
        if (widget.item.providerEpgId != widget.item.epgId)
          TextButton(
            onPressed: () => Navigator.pop(context, const _EpgChoice(null, '')),
            child: const Text('Guide du fournisseur'),
          ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Annuler'),
        ),
      ],
    );
  }
}

/// Whether [item] is the first (or [last]) entry of its category, hidden
/// ones included as in the playlist editor.
bool _atEdge(CatalogStore store, CatalogItem item, {required bool last}) {
  final category = item.categoryExternalId;
  if (category == null) return true;
  final count = store.itemCount(
    item.sourceId,
    item.kind,
    categoryId: category,
    includeHidden: true,
  );
  final edge = store.items(
    item.sourceId,
    item.kind,
    categoryId: category,
    includeHidden: true,
    offset: last ? count - 1 : 0,
    limit: 1,
  );
  return edge.isEmpty || edge.single.id == item.id;
}
