import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_ui/btf_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/providers.dart';
import '../data/watch.dart';
import 'edit_actions.dart';
import 'focus_tile.dart';
import 'player_screen.dart' show recentChannelsRevisionProvider;

/// Watch settings: when a movie or an episode counts as watched, and the
/// journal.
class WatchSettingsTile extends ConsumerWidget {
  const WatchSettingsTile({super.key});

  static const _choices = [0.8, 0.85, 0.9, 0.95];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(userDataRevisionProvider);
    final store = ref.watch(catalogStoreProvider);
    final threshold = store.watchThreshold;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Journal de visionnage',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: 8),
        const Text(
          'Un film ou un épisode regardé au-delà du seuil est marqué « vu » '
          'dans ton journal (avec sa fiche TMDB, la même sur tous tes '
          'appareils et dans l’app de suivi).',
          style: TextStyle(color: BtfColors.blush),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            const Text('Seuil :'),
            for (final c in _choices)
              ChoiceChip(
                label: Text('${(c * 100).round()} %'),
                selected: (threshold - c).abs() < 0.001,
                onSelected: (_) {
                  store.watchThreshold = c;
                  ref.read(userDataRevisionProvider.notifier).bump();
                },
              ),
          ],
        ),
        const SizedBox(height: 12),
        FilledButton.tonalIcon(
          icon: const Icon(Icons.history),
          label: const Text('Voir l’historique'),
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => const WatchJournalScreen()),
          ),
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          icon: const Icon(Icons.delete_sweep_outlined),
          label: const Text('Effacer l’historique…'),
          onPressed: () => _clearHistory(context, ref),
        ),
      ],
    );
  }

  Future<void> _clearHistory(BuildContext context, WidgetRef ref) async {
    var history = false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          title: const Text('Effacer l’historique ?'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Les chaînes récentes de cet appareil et la liste « En cours » '
                '(sur tous tes appareils) seront vidées.',
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: history,
                onChanged: (on) => setState(() => history = on ?? false),
                title: const Text('Vider aussi la page « Historique »'),
                subtitle: const Text(
                  'Dans cette app, sur cet appareil. Le Tracker garde tout, '
                  'et ce que tu as vu reste marqué « vu ».',
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              autofocus: true,
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Annuler'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Effacer'),
            ),
          ],
        ),
      ),
    );
    if (ok != true) return;
    final store = ref.read(catalogStoreProvider)
      ..forgetAllChannels()
      ..clearAllProgress();
    if (history) store.hideHistory();
    ref.read(recentChannelsRevisionProvider.notifier).bump();
    ref.read(userDataRevisionProvider.notifier).bump();
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(context)
          ?.showSnackBar(const SnackBar(content: Text('Historique effacé')));
    }
  }
}

/// Everything watched, most recent first. An entry can be taken back.
class WatchJournalScreen extends ConsumerWidget {
  const WatchJournalScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(userDataRevisionProvider);
    final store = ref.watch(catalogStoreProvider);
    final events = store.shownHistory();
    return Scaffold(
      appBar: AppBar(title: const Text('Historique')),
      body: events.isEmpty
          ? const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'Rien pour l’instant. Les films et épisodes regardés '
                  'jusqu’au bout (et reconnus par TMDB) apparaîtront ici.',
                  textAlign: TextAlign.center,
                ),
              ),
            )
          : ListView.builder(
              padding: const EdgeInsets.all(16),
              itemCount: events.length,
              itemBuilder: (context, i) {
                final e = events[i];
                return Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: FocusTile(
                    autofocus: i == 0,
                    onTap: () => _actions(context, ref, e),
                    onLongPress: () => _actions(context, ref, e),
                    child: Row(
                      children: [
                        Icon(
                          e.watched ? Icons.check : Icons.remove_done,
                          color: e.watched ? BtfColors.rose : BtfColors.blush,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                e.title ?? e.target.key,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: e.watched ? null : BtfColors.blush,
                                ),
                              ),
                              Text(
                                '${e.watched ? 'Vu' : 'Retiré'} le '
                                '${formatDateTime(e.at)} · ${e.device}',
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
              },
            ),
    );
  }

  Future<void> _actions(BuildContext context, WidgetRef ref, WatchEvent e) {
    final store = ref.read(catalogStoreProvider);
    final watched = store.watchState(e.target) ?? false;
    return showActions(context, e.title ?? e.target.key, [
      if (watched)
        EditAction(Icons.remove_done, 'Marquer comme non vu', () {
          setWatched(ref, watched: false, target: e.target, title: e.title);
        })
      else
        EditAction(Icons.done, 'Marquer comme vu', () {
          setWatched(ref, watched: true, target: e.target, title: e.title);
        }),
    ]);
  }
}

/// `4/12/2026 20:35`, local time.
String formatDateTime(DateTime t) {
  final l = t.toLocal();
  return '${l.day}/${l.month}/${l.year} ${twoDigits(l.hour)}:${twoDigits(l.minute)}';
}
