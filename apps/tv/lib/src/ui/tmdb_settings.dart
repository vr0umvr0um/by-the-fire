import 'package:btf_ui/btf_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/providers.dart';

/// TMDB block of the settings: key, progress of the matching, credit.
class TmdbSettingsTile extends ConsumerStatefulWidget {
  const TmdbSettingsTile({super.key});

  @override
  ConsumerState<TmdbSettingsTile> createState() => _TmdbSettingsTileState();
}

class _TmdbSettingsTileState extends ConsumerState<TmdbSettingsTile> {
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
    // An empty field takes the key away: never by a slip of the remote.
    if (_key.text.trim().isEmpty) {
      final sure = await confirm(
        context,
        title: 'Effacer la clé TMDB ?',
        text:
            'Les affiches et les fiches déjà lues restent. Les nouvelles '
            'ne seront plus cherchées sur TMDB tant qu’il n’y a pas de clé.',
        action: 'Effacer',
        careful: true,
      );
      if (!sure || !mounted) return;
    }
    final check = ++_check;
    setState(() {
      _saving = true;
      _error = null;
    });
    final error = await ref
        .read(tmdbControllerProvider.notifier)
        .saveKey(_key.text, cancelled: () => check != _check);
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
    final status = ref.watch(tmdbControllerProvider);
    final controller = ref.read(tmdbControllerProvider.notifier);
    ref.watch(catalogRevisionProvider);
    final matched = controller.matchedCount();
    final String line;
    if (status.running) {
      line = status.total == 0
          ? 'Recherche des titres à reconnaître…'
          : status.done < status.refreshing
          // Works matched by an older version: one request each.
          ? 'Mise à jour des fiches déjà reconnues : '
                '${status.done} / ${status.refreshing}'
          : 'Reconnaissance en cours : ${status.done - status.refreshing} / '
                '${status.total - status.refreshing} '
                '(${status.matched} trouvés)';
    } else if (!status.hasKey) {
      line =
          'Ajoute ta clé API TMDB pour afficher les titres originaux, '
          'compléter les affiches et regrouper les titres traduits.';
    } else {
      line = '$matched titres reconnus.';
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('TMDB', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 8),
        Text(line),
        if (status.running && status.total > 0) ...[
          const SizedBox(height: 6),
          LinearProgressIndicator(
            value: status.done / status.total,
            color: BtfColors.rose,
          ),
        ],
        if (status.error != null)
          Text(status.error!, style: const TextStyle(color: BtfColors.error)),
        if (status.result != null && !status.running)
          Text(
            status.result!,
            style: const TextStyle(fontSize: 12, color: BtfColors.blush),
          ),
        const SizedBox(height: 8),
        if (_editing) ...[
          TextField(
            controller: _key,
            autofocus: true,
            obscureText: true,
            autocorrect: false,
            enableSuggestions: false,
            decoration: const InputDecoration(
              labelText: 'Clé API ou jeton d’accès en lecture',
              helperText:
                  'themoviedb.org → Paramètres → API. Vide pour l’effacer.',
              border: OutlineInputBorder(),
            ),
            onSubmitted: (_) => _save(),
          ),
          if (_error != null)
            Text(_error!, style: const TextStyle(color: BtfColors.error)),
          const SizedBox(height: 8),
          Row(
            children: [
              FilledButton(
                onPressed: _saving ? null : _save,
                child: Text(_saving ? 'Vérification…' : 'Enregistrer'),
              ),
              const SizedBox(width: 8),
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
        ] else
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.tonalIcon(
                icon: const Icon(Icons.key),
                label: Text(
                  status.hasKey
                      ? 'Changer la clé TMDB'
                      : 'Ajouter une clé TMDB',
                ),
                onPressed: () => setState(() => _editing = true),
              ),
              if (status.hasKey)
                status.running
                    ? OutlinedButton(
                        onPressed: controller.stop,
                        child: const Text('Arrêter'),
                      )
                    : OutlinedButton(
                        onPressed: controller.start,
                        child: const Text('Rechercher les nouveaux titres'),
                      ),
            ],
          ),
        if (builtInTmdbKey.isNotEmpty && !_editing)
          const Padding(
            padding: EdgeInsets.only(top: 4),
            child: Text(
              'Une clé est intégrée à cette version ; la tienne la remplace.',
              style: TextStyle(fontSize: 12, color: BtfColors.blush),
            ),
          ),
        const SizedBox(height: 8),
        const Text(
          'Ce produit utilise l’API TMDB mais n’est ni approuvé ni certifié '
          'par TMDB.',
          style: TextStyle(fontSize: 12, color: BtfColors.blush),
        ),
      ],
    );
  }
}
