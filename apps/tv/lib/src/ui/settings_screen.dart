import 'dart:async';
import 'dart:isolate';

import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_ui/btf_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/guide.dart';
import '../data/import_runner.dart' show redactSecrets;
import '../data/providers.dart';
import '../data/source_account.dart';
import '../data/source_setup.dart' show unreachableReason;
import '../data/watch.dart';
import 'add_source_screen.dart';
import 'downloads_screen.dart';
import '../platform/form_factor.dart';
import 'focus_tile.dart';
import 'home_rows.dart';
import 'keyboard_help.dart';
import '../platform/display_rate.dart';
import 'category_browser.dart' show hideCategoriesKey;
import 'home_screen.dart' show reducedRailKey;
import 'fullscreen.dart' show fullscreenScreenKey, screenCount;
import 'player_extras.dart'
    show
        deinterlaceKey,
        overlayDelayKey,
        overlayDelayOf,
        overlayDelays,
        passthroughKey,
        seekStepKey,
        seekStepOf,
        seekSteps;
import 'player_screen.dart' show invertZapKey, resumeChannelKey;
import 'tv_screen.dart' show marginsKey, textSizeKey;
import 'works_screen.dart' show posterSizeKey, posterTitlesKey;
import 'playlist_editor_screen.dart';
import 'source_transfer_screens.dart';
import 'tmdb_settings.dart';
import 'watch_journal_screen.dart';

/// Sources: refresh, choose the one shown, remove, add.
class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sources = ref.watch(sourcesProvider);
    ref.watch(userDataRevisionProvider);
    final active = ref.watch(activeSourceProvider);
    final imports = ref.watch(importControllerProvider);
    final store = ref.watch(catalogStoreProvider);
    ref.watch(syncControllerProvider.select((s) => s.pending));
    final pending = store.pendingSources();
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Text('Sources', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 12),
        for (final s in sources)
          _SourceCard(
            source: s,
            active: s.id == active?.id,
            status: imports[s.id],
            counts: ref.watch(sourceCountsProvider(s.id)),
            lastRefresh: store.lastRefresh(s.id, ContentKind.live),
          ),
        for (final p in pending) _PendingSourceCard(pending: p),
        const SizedBox(height: 12),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            FilledButton.tonalIcon(
              icon: const Icon(Icons.add),
              label: const Text('Ajouter une source'),
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const AddSourceScreen(),
                ),
              ),
            ),
            if (!ref.watch(formFactorProvider).isTv)
              FilledButton.tonalIcon(
                icon: const Icon(Icons.download_outlined),
                label: const Text('Téléchargements'),
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const DownloadsScreen(),
                  ),
                ),
              ),
            if (active != null)
              FilledButton.tonalIcon(
                icon: const Icon(Icons.edit_note),
                label: const Text('Modifier la playlist'),
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const PlaylistEditorScreen(),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 32),
        const SyncSettingsTile(),
        const SizedBox(height: 32),
        const TmdbSettingsTile(),
        const SizedBox(height: 32),
        const WatchSettingsTile(),
        const _PlaybackSettings(),
        const SizedBox(height: 32),
        LocalBackupTile(device: ref.watch(deviceNameProvider)),
        const SizedBox(height: 32),
        const UpdateSettingsTile(tvUpdates),
        const CrashLogTile(),
        if (ref.watch(formFactorProvider) == FormFactor.desktop)
          TextButton.icon(
            icon: const Icon(Icons.keyboard),
            label: const Text('Raccourcis clavier (F1)'),
            onPressed: () => showKeyboardHelp(context),
          ),
      ],
    );
  }
}

/// A source added on another device: its credentials are asked here.
class _PendingSourceCard extends StatelessWidget {
  const _PendingSourceCard({required this.pending});

  final PendingSource pending;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: FocusTile(
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => AddSourceScreen(pending: pending),
          ),
        ),
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    pending.name,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  Text(
                    ['Xtream', ?pending.server].join(' · '),
                    style: const TextStyle(color: BtfColors.blush),
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'Sur un autre appareil. Saisis ses identifiants pour '
                    'l’avoir ici aussi, avec tes favoris et ta '
                    'progression.',
                  ),
                ],
              ),
            ),
            const Icon(Icons.add_circle_outline, color: BtfColors.rose),
          ],
        ),
      ),
    );
  }
}

/// Screens change without a transition, for a slow TV box.
const reduceMotionKey = 'tv.reduceMotion';

class _PlaybackSettings extends ConsumerWidget {
  const _PlaybackSettings();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(userDataRevisionProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _section(context, 'Affichage'),
        ..._display(ref),
        _section(context, 'Lecture'),
        ..._playback(ref),
        _section(context, 'Guide et playlists'),
        ..._guide(ref),
      ],
    );
  }

  Widget _section(BuildContext context, String title) => Padding(
    padding: const EdgeInsets.only(top: 32, bottom: 8),
    child: Text(title, style: Theme.of(context).textTheme.titleLarge),
  );

  /// Stored only away from its default.
  Widget _switch(
    WidgetRef ref,
    String key,
    String title,
    String subtitle, {
    bool byDefault = false,
  }) {
    final store = ref.watch(catalogStoreProvider);
    return SwitchListTile(
      title: Text(title),
      subtitle: Text(subtitle),
      value: store.setting(key) == null
          ? byDefault
          : store.setting(key) == 'true',
      onChanged: (on) {
        store.setSetting(key, on == byDefault ? null : '$on');
        ref.read(userDataRevisionProvider.notifier).bump();
      },
    );
  }

  /// A number to choose; the [usual] one is not stored.
  Widget _choice(
    WidgetRef ref,
    String key,
    String title,
    String subtitle, {
    required int? value,
    required int? usual,
    required Map<int?, String> choices,
  }) => ListTile(
    title: Text(title),
    subtitle: Text(subtitle),
    trailing: DropdownButton<int?>(
      value: value,
      items: [
        for (final MapEntry(:key, value: label) in choices.entries)
          DropdownMenuItem(value: key, child: Text(label)),
      ],
      onChanged: (v) {
        ref
            .read(catalogStoreProvider)
            .setSetting(key, v == usual ? null : '$v');
        ref.read(userDataRevisionProvider.notifier).bump();
      },
    ),
  );

  List<Widget> _display(WidgetRef ref) {
    final store = ref.watch(catalogStoreProvider);
    final formFactor = ref.watch(formFactorProvider);
    return [
      const HomeRowsTile(),
      ListTile(
        title: const Text('Taille des affiches'),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Wrap(
            children: [
              SegmentedButton<String>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(value: 'small', label: Text('Petites')),
                  ButtonSegment(value: '', label: Text('Normales')),
                  ButtonSegment(value: 'large', label: Text('Grandes')),
                  ButtonSegment(value: 'xlarge', label: Text('Très grandes')),
                ],
                selected: {store.setting(posterSizeKey) ?? ''},
                onSelectionChanged: (v) {
                  store.setSetting(
                    posterSizeKey,
                    v.first.isEmpty ? null : v.first,
                  );
                  ref.read(userDataRevisionProvider.notifier).bump();
                },
              ),
            ],
          ),
        ),
      ),
      _switch(
        ref,
        posterTitlesKey,
        'Titres sous les affiches',
        'Dans les listes de films et de séries.',
        byDefault: true,
      ),
      if (formFactor.isTv) ...[
        ListTile(
          title: const Text('Taille du texte'),
          subtitle: Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Wrap(
              children: [
                SegmentedButton<String>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: '', label: Text('Normale')),
                    ButtonSegment(value: 'large', label: Text('Grande')),
                    ButtonSegment(value: 'xlarge', label: Text('Très grande')),
                  ],
                  selected: {store.setting(textSizeKey) ?? ''},
                  onSelectionChanged: (v) {
                    store.setSetting(
                      textSizeKey,
                      v.first.isEmpty ? null : v.first,
                    );
                    ref.read(userDataRevisionProvider.notifier).bump();
                  },
                ),
              ],
            ),
          ),
        ),
        _switch(
          ref,
          marginsKey,
          'Marges élargies',
          'Si ta télé coupe les bords de l’image. Les vidéos restent en '
              'plein écran.',
        ),
      ],
      if (!formFactor.isMobile) ...[
        _switch(
          ref,
          reducedRailKey,
          'Menu de gauche toujours réduit',
          'Les icônes seules, sur tous les onglets.',
        ),
        _switch(
          ref,
          hideCategoriesKey,
          'Masquer les catégories en parcourant une liste',
          'Dans Direct, Films et Séries. Gauche les fait revenir.',
        ),
      ],
      _switch(
        ref,
        reduceMotionKey,
        'Réduire les animations',
        'Les écrans s’ouvrent sans transition : plus vif sur une box '
            'lente.',
      ),
      if (formFactor == FormFactor.desktop)
        FutureBuilder<int>(
          future: screenCount(),
          builder: (context, count) {
            final screens = count.data ?? 1;
            if (screens < 2) return const SizedBox.shrink();
            final chosen = int.tryParse(
              store.setting(fullscreenScreenKey) ?? '',
            );
            return ListTile(
              title: const Text('Plein écran sur'),
              trailing: DropdownButton<int?>(
                value: chosen != null && chosen <= screens ? chosen : null,
                items: [
                  const DropdownMenuItem(child: Text('L’écran de la fenêtre')),
                  for (var i = 1; i <= screens; i++)
                    DropdownMenuItem(value: i, child: Text('Écran $i')),
                ],
                onChanged: (v) {
                  store.setSetting(fullscreenScreenKey, v?.toString());
                  ref.read(userDataRevisionProvider.notifier).bump();
                },
              ),
            );
          },
        ),
    ];
  }

  List<Widget> _playback(WidgetRef ref) {
    final store = ref.watch(catalogStoreProvider);
    final formFactor = ref.watch(formFactorProvider);
    return [
      _switch(
        ref,
        resumeChannelKey,
        'Reprendre la dernière chaîne au lancement',
        'L’app s’ouvre directement sur la chaîne regardée en dernier.',
      ),
      _switch(
        ref,
        invertZapKey,
        'Inverser Haut et Bas pour zapper',
        'Haut passe à la chaîne suivante, Bas à la précédente.',
      ),
      if (formFactor == FormFactor.desktop)
        _switch(
          ref,
          deinterlaceKey,
          'Désentrelacer les chaînes',
          'Windows : enlève les lignes en peigne des chaînes en 50i. '
              'Sur Android, l’appareil s’en charge.',
        ),
      if (formFactor == FormFactor.desktop)
        _switch(
          ref,
          passthroughKey,
          'Envoyer le son Dolby et DTS à l’ampli',
          'Windows : pour un ampli ou une barre de son en HDMI ou en '
              'optique. Le volume se règle alors sur l’ampli.',
        ),
      // Default on; off for a TV that goes dark too long at each change.
      if (formFactor.isTv)
        _switch(
          ref,
          matchRateKey,
          'Adapter la fréquence de l’écran à la vidéo',
          'Mouvements fluides : la TV passe en 50 Hz pour les chaînes '
              'françaises, en 24 Hz pour les films. L’écran peut devenir noir '
              'une seconde au changement.',
          byDefault: true,
        ),
      _choice(
        ref,
        seekStepKey,
        'Saut dans un film ou un épisode',
        'Flèches gauche et droite, boutons du lecteur et double appui.',
        value: seekStepOf(store).inSeconds,
        usual: 10,
        choices: {for (final s in seekSteps) s: '$s s'},
      ),
      _choice(
        ref,
        overlayDelayKey,
        'Bandeau du lecteur affiché',
        'Après la dernière touche appuyée.',
        value: overlayDelayOf(store).inSeconds,
        usual: 4,
        choices: {for (final s in overlayDelays) s: '$s s'},
      ),
    ];
  }

  List<Widget> _guide(WidgetRef ref) {
    final store = ref.watch(catalogStoreProvider);
    return [
      _choice(
        ref,
        guideDaysKey,
        'Jours de guide gardés',
        'Au prochain chargement du guide. Moins de jours : moins de '
            'place et un chargement plus court.',
        value: store.guideDays,
        usual: 3,
        choices: {for (final d in guideDayChoices) d: '$d j'},
      ),
      _choice(
        ref,
        refreshHourKey,
        'Mise à jour des playlists',
        'Chaque jour à l’heure choisie (si l’app est ouverte, sinon à son '
            'lancement suivant). Auto : toutes les 12 h.',
        value: int.tryParse(store.setting(refreshHourKey) ?? ''),
        usual: null,
        choices: {null: 'Auto', for (var h = 0; h < 24; h++) h: '$h h'},
      ),
    ];
  }
}

class _SourceCard extends ConsumerWidget {
  const _SourceCard({
    required this.source,
    required this.active,
    required this.status,
    required this.counts,
    required this.lastRefresh,
  });

  final CatalogSource source;
  final bool active;
  final ImportStatus? status;
  final AsyncValue<Map<ContentKind, int>> counts;
  final DateTime? lastRefresh;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final running = status?.running ?? false;
    ref.watch(guideRevisionProvider);
    final guide = ref.watch(guideControllerProvider)[source.id];
    final guideInfo = ref.read(catalogStoreProvider).epgRefresh(source.id);
    final account = storedAccount(ref.read(catalogStoreProvider), source.id);
    final summary = [
      for (final e in (counts.value ?? const {}).entries)
        if (e.value > 0) '${kindLabel(e.key)} ${e.value}',
    ].join(' · ');
    // On a phone, the buttons beside the card would leave it no width.
    final narrow = MediaQuery.sizeOf(context).width < 600;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      // The buttons beside the card, not in it: « Right » from the card
      // reaches them (inside it, the remote never could).
      child: Flex(
        direction: narrow ? Axis.vertical : Axis.horizontal,
        crossAxisAlignment: narrow
            ? CrossAxisAlignment.stretch
            : CrossAxisAlignment.center,
        children: [
          Expanded(
            flex: narrow ? 0 : 1,
            child: FocusTile(
              selected: active,
              onTap: () =>
                  ref.read(activeSourceProvider.notifier).select(source.id),
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    source.name,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  Text(
                    'Xtream · ${source.url}',
                    style: const TextStyle(color: BtfColors.blush),
                  ),
                  const SizedBox(height: 6),
                  if (running)
                    Text(
                      status!.kind == null
                          ? 'Mise à jour : catégories…'
                          : 'Mise à jour : ${kindLabel(status!.kind!)} '
                                '${status!.count}…',
                    )
                  else ...[
                    Text(
                      summary.isNotEmpty
                          ? summary
                          : counts.isLoading
                          ? 'Comptage…'
                          : 'Vide',
                    ),
                    if (lastRefresh != null)
                      Text(
                        'Mis à jour le ${_date(lastRefresh!)}',
                        style: const TextStyle(
                          color: BtfColors.blush,
                          fontSize: 12,
                        ),
                      ),
                  ],
                  if (account != null)
                    if (accountLine(account, DateTime.now()) case final line?)
                      Text(
                        line,
                        style: TextStyle(
                          fontSize: 12,
                          color: accountEndsSoon(account, DateTime.now())
                              ? Colors.orangeAccent
                              : BtfColors.blush,
                        ),
                      ),
                  if (status?.error != null)
                    Text(
                      status!.error!,
                      style: const TextStyle(color: BtfColors.error),
                    ),
                  if (guide?.running ?? false)
                    Text(
                      'Guide : lecture… ${guide!.programmes} programmes',
                      style: const TextStyle(fontSize: 12),
                    )
                  else if (guide?.error != null)
                    Text(
                      guide!.error!,
                      style: const TextStyle(color: BtfColors.error),
                    )
                  else if (guideInfo != null)
                    Text(
                      'Guide : ${guideInfo.channelCount} chaînes, '
                      '${guideInfo.programmeCount} programmes, '
                      'le ${_date(guideInfo.refreshedAt)}',
                      style: const TextStyle(
                        color: BtfColors.blush,
                        fontSize: 12,
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox.square(dimension: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            mainAxisSize: MainAxisSize.min,
            children: running
                ? const [
                    SizedBox.square(
                      dimension: 24,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  ]
                : _actions(context, ref),
          ),
        ],
      ),
    );
  }

  /// Update, test, send, edit, remove.
  List<Widget> _actions(BuildContext context, WidgetRef ref) => [
    IconButton(
      style: focusRing,
      tooltip: 'Mettre à jour',
      icon: const Icon(Icons.refresh),
      onPressed: () {
        // The guide is read again too, after the catalog.
        ref.read(guideControllerProvider.notifier).markForRefresh(source.id);
        ref.read(importControllerProvider.notifier).refresh(source.id);
      },
    ),
    IconButton(
      style: focusRing,
      tooltip: 'Tester la connexion',
      icon: const Icon(Icons.network_check),
      onPressed: () => _test(context, ref),
    ),
    // To the TV or the PC, by its QR code.
    if (ref.watch(formFactorProvider).isMobile)
      IconButton(
        style: focusRing,
        tooltip: 'Envoyer à un autre appareil',
        icon: const Icon(Icons.qr_code_scanner),
        onPressed: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => SendSourceScreen(source: source),
          ),
        ),
      ),
    IconButton(
      style: focusRing,
      tooltip: 'Modifier',
      icon: const Icon(Icons.edit_outlined),
      onPressed: () => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => AddSourceScreen(source: source),
        ),
      ),
    ),
    IconButton(
      style: focusRing,
      tooltip: 'Supprimer',
      icon: const Icon(Icons.delete_outline),
      onPressed: () => _remove(context, ref),
    ),
  ];

  /// Asks the provider for the account and says how it answered: time,
  /// subscription, connections in use.
  Future<void> _test(BuildContext context, WidgetRef ref) async {
    final answer = ValueNotifier<List<String>?>(null);
    unawaited(
      showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text('Test de « ${source.name} »'),
          content: ValueListenableBuilder(
            valueListenable: answer,
            builder: (context, lines, _) => lines == null
                ? const Row(
                    children: [
                      SizedBox.square(
                        dimension: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                      SizedBox(width: 16),
                      Text('Connexion au serveur…'),
                    ],
                  )
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [for (final l in lines) Text(l)],
                  ),
          ),
          actions: [
            TextButton(
              autofocus: true,
              onPressed: () => Navigator.pop(context),
              child: const Text('Fermer'),
            ),
          ],
        ),
      ),
    );
    final credentials = await ref.read(
      xtreamCredentialsProvider(source.id).future,
    );
    if (credentials == null) {
      answer.value = ['Identifiants introuvables sur cet appareil.'];
      return;
    }
    final client = xtreamClientOf(
      ref.read(catalogStoreProvider),
      source.id,
      credentials,
      retries: 0,
    );
    final watch = Stopwatch()..start();
    try {
      final a = keepAccount(
        ref.read(catalogStoreProvider),
        source.id,
        await client.accountInfo(),
      );
      final now = DateTime.now();
      answer.value = [
        'Le serveur répond en ${watch.elapsedMilliseconds} ms.',
        accountLine(a, now) ?? 'Abonnement sans date de fin.',
        if (a.maxConnections != null)
          'Connexions : ${a.activeConnections ?? 0} '
              'sur ${a.maxConnections} utilisées.',
      ];
    } on Object catch (e) {
      answer.value = [
        'Échec après ${watch.elapsedMilliseconds} ms.',
        redactSecrets(unreachableReason(e), xtream: credentials),
      ];
    } finally {
      client.close();
    }
  }

  Future<void> _remove(BuildContext context, WidgetRef ref) async {
    final ok = await confirm(
      context,
      title: 'Supprimer « ${source.name} » ?',
      text:
          'La source, son catalogue et ses identifiants seront retirés de '
          'cet appareil.',
      action: 'Supprimer',
      careful: true,
    );
    if (!ok || !context.mounted) return;
    // Read now: the card goes away with the source.
    final store = ref.read(catalogStoreProvider);
    final path = ref.read(dbPathProvider);
    final secrets = ref.read(sourceSecretsProvider);
    final revision = ref.read(catalogRevisionProvider.notifier);
    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final id = source.id;
    unawaited(
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => const PopScope(
          canPop: false,
          child: AlertDialog(
            content: Row(
              children: [
                SizedBox.square(
                  dimension: 24,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                SizedBox(width: 16),
                Text('Suppression…'),
              ],
            ),
          ),
        ),
      ),
    );
    try {
      // A big playlist is hundreds of thousands of rows: on the TV, done
      // here it froze the app until Android closed it.
      if (path == null) {
        store.removeSource(id);
      } else {
        await Isolate.run(() {
          final other = CatalogStore.open(path);
          try {
            other.removeSource(id);
          } finally {
            other.close();
          }
        });
      }
      await secrets.delete(id);
    } on Object {
      messenger.showSnackBar(
        const SnackBar(content: Text('Suppression impossible. Réessaie.')),
      );
    } finally {
      navigator.pop();
    }
    revision.bump();
  }

  static String _date(DateTime d) {
    return '${twoDigits(d.day)}/${twoDigits(d.month)} à ${twoDigits(d.hour)}h${twoDigits(d.minute)}';
  }
}
