import 'package:btf_catalog/btf_catalog.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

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
    if (groupId == null)
      EditAction(
        Icons.folder_special_outlined,
        'Ajouter à un groupe…',
        () async {
          final id = await pickGroup(context, ref, ContentKind.live);
          if (id == null) return;
          done('${item.title} ajoutée au groupe', store.addToGroup(id, item));
        },
      )
    else ...[
      EditAction(Icons.arrow_upward, 'Monter dans le groupe', () {
        done('Chaîne déplacée', store.moveInGroup(groupId, item, -1));
      }),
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
      item.hidden ? Icons.visibility_outlined : Icons.visibility_off_outlined,
      item.hidden ? 'Afficher' : 'Masquer',
      () => done(
        item.hidden ? '${item.title} affiché' : '${item.title} masqué',
        store.setItemsHidden([item], !item.hidden),
      ),
    ),
    if (movable) ...[
      EditAction(Icons.arrow_upward, 'Monter', () {
        done('Déplacé', store.moveItem(item, -1));
      }),
      EditAction(Icons.arrow_downward, 'Descendre', () {
        done('Déplacé', store.moveItem(item, 1));
      }),
      EditAction(Icons.vertical_align_top, 'Mettre en tête', () {
        done('Déplacé en tête', store.moveItemToTop(item));
      }),
    ],
    EditAction(Icons.restore, 'Rétablir l’original', () {
      done('Rétabli', store.resetItems([item]));
    }),
  ];
}
