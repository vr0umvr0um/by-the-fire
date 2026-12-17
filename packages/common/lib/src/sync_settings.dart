import 'dart:io';

import 'package:btf_ui/btf_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'sync_controller.dart';

/// Synchronisation block of the settings: connect a Google account, see
/// when it last synchronised.
class SyncSettingsTile extends ConsumerWidget {
  const SyncSettingsTile({
    super.key,
    this.description =
        'Tes favoris, ta progression, ton journal, tes groupes et tes '
        'modifications de playlist sur tous tes appareils, par un fichier '
        '« by-the-fire-sync.json.gz » dans ton Google Drive (l’app ne voit '
        'que ce fichier). Tes identifiants ne sont jamais envoyés.',
  });

  /// What travels, in this app's words.
  final String description;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(syncControllerProvider);
    final sync = ref.read(syncControllerProvider.notifier);
    const note = TextStyle(fontSize: 12, color: BtfColors.blush);
    final code = status.code;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Synchronisation', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 8),
        Text(description),
        const SizedBox(height: 8),
        if (!status.available)
          const Text(
            'Cette version n’inclut pas la synchronisation.',
            style: note,
          )
        else if (code != null) ...[
          Text(
            'Sur ton téléphone ou ton ordinateur, ouvre ${code.url} '
            'et saisis ce code :',
          ),
          const SizedBox(height: 8),
          SelectableText(
            code.code,
            style: Theme.of(context).textTheme.headlineMedium
                ?.copyWith(color: BtfColors.rose, letterSpacing: 4),
          ),
          const SizedBox(height: 4),
          Text(
            'En attente de ta réponse… (le code expire à '
            '${formatClock(code.expiresAt)})',
            style: note,
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (Platform.isWindows)
                FilledButton.tonalIcon(
                  autofocus: true,
                  icon: const Icon(Icons.open_in_new),
                  label: const Text('Ouvrir la page'),
                  // Opens the default browser.
                  onPressed: () => Process.start('rundll32', [
                    'url.dll,FileProtocolHandler',
                    code.url,
                  ]),
                ),
              TextButton(
                onPressed: sync.cancelConnect,
                child: const Text('Annuler'),
              ),
            ],
          ),
        ] else if (!status.connected)
          FilledButton.tonalIcon(
            icon: const Icon(Icons.cloud_sync_outlined),
            label: const Text('Connecter Google Drive'),
            onPressed: sync.connect,
          )
        else ...[
          Text(
            status.running
                ? 'Synchronisation…'
                : status.refused
                ? 'Synchronisation arrêtée.'
                : status.last == null
                ? 'Connecté.'
                : 'Synchronisé à ${formatClock(status.last!)}.',
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (status.refused)
                FilledButton.tonalIcon(
                  icon: const Icon(Icons.login),
                  label: const Text('Se reconnecter'),
                  onPressed: sync.connect,
                )
              else
                FilledButton.tonalIcon(
                  icon: const Icon(Icons.sync),
                  label: const Text('Synchroniser maintenant'),
                  onPressed: status.running ? null : sync.sync,
                ),
              OutlinedButton(
                onPressed: () => _disconnect(context, ref),
                child: const Text('Déconnecter'),
              ),
            ],
          ),
        ],
        if (status.error != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              status.error!,
              style: const TextStyle(color: Colors.redAccent),
            ),
          ),
      ],
    );
  }

  Future<void> _disconnect(BuildContext context, WidgetRef ref) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Déconnecter Google Drive ?'),
        content: const Text(
          'Cet appareil ne se synchronisera plus. Rien n’est effacé : ni '
          'ici, ni sur tes autres appareils, ni dans le Drive.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Annuler'),
          ),
          FilledButton(
            autofocus: true,
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Déconnecter'),
          ),
        ],
      ),
    );
    if (ok ?? false) {
      await ref.read(syncControllerProvider.notifier).disconnect();
    }
  }
}
