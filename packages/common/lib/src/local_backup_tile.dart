import 'package:btf_ui/btf_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'app_providers.dart';
import 'local_backup.dart';

/// Settings: the weekly copy on the device, and how to bring it back.
class LocalBackupTile extends ConsumerStatefulWidget {
  const LocalBackupTile({super.key, required this.device});

  /// Who signs the watches brought back (this device's name).
  final String device;

  @override
  ConsumerState<LocalBackupTile> createState() => _LocalBackupTileState();
}

class _LocalBackupTileState extends ConsumerState<LocalBackupTile> {
  String? _message;

  @override
  Widget build(BuildContext context) {
    final backups = ref.watch(localBackupsProvider).value;
    final last = backups?.last;
    const note = TextStyle(fontSize: 12, color: BtfColors.blush);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Sauvegarde', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 8),
        const Text(
          'Chaque semaine, une copie de ta bibliothèque, de tes notes et de '
          'ton journal reste sur cet appareil (les 4 dernières).',
        ),
        const SizedBox(height: 4),
        Text(
          last == null
              ? 'Pas encore de sauvegarde.'
              : 'Dernière sauvegarde le ${formatDay(last)}.',
          style: note,
        ),
        if (_message != null) Text(_message!, style: note),
        const SizedBox(height: 8),
        if (backups != null)
          Wrap(
            spacing: 12,
            runSpacing: 8,
            children: [
              FilledButton.tonalIcon(
                icon: const Icon(Icons.save_outlined),
                label: const Text('Sauvegarder maintenant'),
                onPressed: () {
                  backups.write(ref.read(catalogStoreProvider));
                  setState(() => _message = 'Sauvegarde faite.');
                },
              ),
              if (last != null)
                OutlinedButton.icon(
                  icon: const Icon(Icons.restore),
                  label: const Text('Restaurer la dernière'),
                  onPressed: () => _restore(backups),
                ),
            ],
          ),
      ],
    );
  }

  Future<void> _restore(LocalBackups backups) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Restaurer la dernière sauvegarde ?'),
        content: const Text(
          'Ce qu’elle contient et qui manque ici est ajouté. Rien n’est '
          'effacé.',
        ),
        actions: [
          TextButton(
            autofocus: true,
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Annuler'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Restaurer'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final report = backups.restoreLatest(
      ref.read(catalogStoreProvider),
      device: widget.device,
    );
    ref.read(userDataRevisionProvider.notifier).bump();
    setState(
      () => _message = report == null || report.isEmpty
          ? 'Rien à ajouter : tout est déjà là.'
          : '${report.libraryAdded} titres, ${report.watchesAdded} '
                'visionnages et ${report.ratingsAdded} notes ajoutés.',
    );
  }
}
