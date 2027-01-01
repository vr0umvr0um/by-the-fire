import 'dart:async';

import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_common/btf_common.dart';
import 'package:btf_ui/btf_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'data.dart';
import 'library_screen.dart' show posterSizeKey;
import 'notifications.dart';
import 'stats_screen.dart';
import 'transfer_tile.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.all(16),
    children: const [
      SyncSettingsTile(
        description:
            'Ta bibliothèque, tes épisodes vus et tes notes sur ton '
            'téléphone et dans By The Fire TV, par un fichier '
            '« by-the-fire-sync.json.gz » dans ton Google Drive. L’app ne '
            'voit que ce fichier.',
      ),
      Divider(height: 40),
      _NotifyTile(),
      _SpecialsTile(),
      _PosterSizeTile(),
      Divider(height: 40),
      TransferTile(),
      Divider(height: 40),
      _BackupTile(),
      Divider(height: 40),
      _TmdbKeyTile(),
      Divider(height: 40),
      UpdateSettingsTile(trackerUpdates),
      CrashLogTile(),
    ],
  );
}

class _BackupTile extends ConsumerWidget {
  const _BackupTile();

  @override
  Widget build(BuildContext context, WidgetRef ref) =>
      LocalBackupTile(device: ref.watch(deviceNameProvider));
}

/// The release notifications (this device only).
class _NotifyTile extends ConsumerWidget {
  const _NotifyTile();

  @override
  Widget build(BuildContext context, WidgetRef ref) => SwitchListTile(
    contentPadding: EdgeInsets.zero,
    title: const Text('Notifications de sortie'),
    subtitle: const Text(
      'Un rappel à 9 h le jour où sort un épisode d’une série que tu '
      'regardes. Sur ce téléphone seulement.',
    ),
    value: ref.watch(notifyEnabledProvider),
    onChanged: (on) => ref.read(notifyEnabledProvider.notifier).set(on),
  );
}

/// Specials (season 0) in the progression (this device only).
class _SpecialsTile extends ConsumerWidget {
  const _SpecialsTile();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(userDataRevisionProvider);
    final store = ref.watch(catalogStoreProvider);
    return SwitchListTile(
      contentPadding: EdgeInsets.zero,
      title: const Text('Compter les épisodes spéciaux'),
      subtitle: const Text(
        'La saison 0 entre dans « À suivre » et les épisodes restants, '
        'chaque épisode à sa date de sortie. Sur ce téléphone seulement.',
      ),
      value: store.withSpecials,
      onChanged: (on) {
        store.withSpecials = on;
        ref.invalidate(showProvider);
        ref.invalidate(upNextProvider);
        ref.read(userDataRevisionProvider.notifier).bump();
      },
    );
  }
}

/// The posters of « Bibliothèque » (this device only).
class _PosterSizeTile extends ConsumerWidget {
  const _PosterSizeTile();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(userDataRevisionProvider);
    final store = ref.watch(catalogStoreProvider);
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: const Text('Affiches de la bibliothèque'),
      subtitle: Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Wrap(
          spacing: 8,
          children: [
            for (final (size, label) in const [
              ('small', 'Petites'),
              (null, 'Normales'),
              ('large', 'Grandes'),
            ])
              ChoiceChip(
                label: Text(label),
                selected: store.setting(posterSizeKey) == size,
                onSelected: (_) {
                  store.setSetting(posterSizeKey, size);
                  ref.read(userDataRevisionProvider.notifier).bump();
                },
              ),
          ],
        ),
      ),
    );
  }
}

/// The TMDB key: needed to search and to read the seasons.
class _TmdbKeyTile extends ConsumerStatefulWidget {
  const _TmdbKeyTile();

  @override
  ConsumerState<_TmdbKeyTile> createState() => _TmdbKeyTileState();
}

class _TmdbKeyTileState extends ConsumerState<_TmdbKeyTile> {
  final _key = TextEditingController();
  bool _editing = false;
  bool _saving = false;
  String? _error;

  /// Counts the checks: the answer to one given up is ignored.
  int _check = 0;

  @override
  void dispose() {
    _key.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final key = _key.text.trim();
    if (key.isEmpty) {
      setState(() => _error = 'Colle ta clé d’API TMDB.');
      return;
    }
    final check = ++_check;
    setState(() {
      _saving = true;
      _error = null;
    });
    final client = TmdbClient(key);
    String? error;
    try {
      await client.check();
      if (!mounted || check != _check) return;
      await ref.read(appSecretsProvider).saveTmdbKey(key);
      ref.invalidate(tmdbKeyProvider);
      // The posters and running times missing so far, now.
      unawaited(ref.read(factsFetchProvider.notifier).run());
    } on TmdbException catch (e) {
      error = e.isAuthError
          ? 'Clé refusée par TMDB. Vérifie que tu l’as copiée en entier.'
          : 'TMDB ne répond pas. Réessaie plus tard.';
    } finally {
      client.close();
    }
    if (!mounted || check != _check) return;
    setState(() {
      _saving = false;
      _error = error;
      if (error == null) {
        _editing = false;
        _key.clear();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final hasKey = ref.watch(tmdbKeyProvider).value != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('TMDB', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 8),
        const Text(
          'Les fiches, les saisons et les dates de diffusion viennent de '
          'TMDB (themoviedb.org). Une clé d’API gratuite s’obtient dans les '
          'paramètres de ton compte TMDB.',
        ),
        const SizedBox(height: 8),
        if (!_editing)
          Wrap(
            spacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(hasKey ? 'Clé enregistrée.' : 'Aucune clé.'),
              FilledButton.tonal(
                onPressed: () => setState(() => _editing = true),
                child: Text(hasKey ? 'Changer la clé' : 'Ajouter une clé'),
              ),
            ],
          )
        else ...[
          TextField(
            controller: _key,
            autofocus: true,
            obscureText: true,
            decoration: const InputDecoration(labelText: 'Clé d’API TMDB'),
            onSubmitted: (_) => _save(),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [
              FilledButton(
                onPressed: _saving ? null : _save,
                child: Text(_saving ? 'Vérification…' : 'Enregistrer'),
              ),
              TextButton(
                onPressed: () => setState(() {
                  _check++;
                  _editing = false;
                  _saving = false;
                  _error = null;
                  _key.clear();
                }),
                child: const Text('Annuler'),
              ),
            ],
          ),
        ],
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              _error!,
              style: const TextStyle(color: BtfColors.error),
            ),
          ),
        const SizedBox(height: 4),
        const Text(
          'Ce produit utilise l’API TMDB mais n’est ni approuvé ni certifié '
          'par TMDB.',
          style: TextStyle(fontSize: 12, color: BtfColors.blush),
        ),
      ],
    );
  }
}
