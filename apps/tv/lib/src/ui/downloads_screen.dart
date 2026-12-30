import 'dart:io';

import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_ui/btf_ui.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/downloads.dart';
import '../data/providers.dart';
import 'screen_message.dart';
import 'vod_player_screen.dart';

/// « 1,2 Go », « 350 Mo ».
String formatBytes(int bytes) {
  const mb = 1024 * 1024;
  if (bytes < 1024 * mb) return '${(bytes / mb).round()} Mo';
  return '${(bytes / (1024 * mb)).toStringAsFixed(1).replaceAll('.', ',')} Go';
}

String downloadLine(Download d) => switch (d.status) {
  DownloadStatus.queued => 'En attente',
  DownloadStatus.waiting => 'En attente du Wi-Fi',
  DownloadStatus.running =>
    d.total == null
        ? formatBytes(d.received)
        : '${formatBytes(d.received)} sur ${formatBytes(d.total!)}',
  DownloadStatus.done => 'Téléchargé · ${formatBytes(d.received)}',
  DownloadStatus.failed when d.error != null => 'Interrompu : ${d.error}',
  DownloadStatus.failed => 'Interrompu, à reprendre',
};

/// Throws a file, or the part already received, away, once confirmed.
Future<void> removeDownload(
  BuildContext context,
  WidgetRef ref,
  VodEntry e, {
  bool running = false,
}) async {
  final downloads = ref.read(downloadsProvider.notifier);
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(
        running
            ? 'Arrêter le téléchargement ?'
            : 'Supprimer le téléchargement ?',
      ),
      content: Text([e.title, ?e.subtitle].join(' · ')),
      actions: [
        TextButton(
          autofocus: true,
          onPressed: () => Navigator.pop(context, false),
          child: Text(running ? 'Continuer le téléchargement' : 'Garder'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: Text(running ? 'Arrêter' : 'Supprimer'),
        ),
      ],
    ),
  );
  if (confirmed ?? false) await downloads.remove(e);
}

/// The system's folder picker, replaced in the tests; null when cancelled.
final pickFolderProvider = Provider<Future<String?> Function(String? from)>(
  (ref) => (from) async {
    final folder = await FilePicker.pickDirectory(
      dialogTitle: 'Dossier des téléchargements',
      initialDirectory: from,
    );
    return folder?.toFilePath();
  },
);

/// Download, its progress, or remove: next to a movie or an episode.
class DownloadButton extends ConsumerWidget {
  const DownloadButton(this.entry, {super.key});

  final VodEntry entry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final d = ref.watch(downloadsProvider)[downloadKey(entry)];
    final downloads = ref.read(downloadsProvider.notifier);
    return switch (d?.status) {
      null => IconButton(
        tooltip: 'Télécharger',
        icon: const Icon(Icons.download_outlined),
        onPressed: () => downloads.add([entry]),
      ),
      DownloadStatus.failed => IconButton(
        tooltip: 'Reprendre le téléchargement',
        icon: const Icon(Icons.refresh),
        onPressed: () => downloads.add([entry]),
      ),
      DownloadStatus.done => IconButton(
        tooltip: 'Téléchargé · supprimer',
        icon: const Icon(Icons.download_done, color: BtfColors.rose),
        onPressed: () => removeDownload(context, ref, entry),
      ),
      _ => IconButton(
        tooltip: 'Arrêter le téléchargement',
        onPressed: () => removeDownload(context, ref, entry, running: true),
        icon: SizedBox(
          width: 22,
          height: 22,
          child: CircularProgressIndicator(
            value: d!.fraction,
            strokeWidth: 2.5,
            color: BtfColors.rose,
          ),
        ),
      ),
    };
  }
}

/// Everything downloaded or on its way, by work; played without network.
class DownloadsScreen extends ConsumerWidget {
  const DownloadsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final all = ref.watch(downloadsProvider).values.toList()
      ..sort((a, b) {
        final t = a.entry.title.compareTo(b.entry.title);
        return t != 0
            ? t
            : (a.entry.subtitle ?? '').compareTo(b.entry.subtitle ?? '');
      });
    return Scaffold(
      appBar: AppBar(title: const Text('Téléchargements')),
      body: ListView(
        padding: const EdgeInsets.symmetric(vertical: 8),
        children: [
          const _DownloadOptions(),
          if (all.isEmpty)
            const ScreenMessage(
              'Rien de téléchargé. Sur la fiche d’un film ou d’une '
              'série, touche l’icône de téléchargement d’une version '
              'ou d’un épisode ; un appui long sur un épisode '
              'télécharge toute la saison.',
            ),
          for (final d in all)
            ListTile(
              leading: Icon(
                d.entry.kind == ContentKind.movie
                    ? Icons.movie_outlined
                    : Icons.video_library_outlined,
              ),
              title: Text(d.entry.title),
              subtitle: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (d.entry.subtitle != null) Text(d.entry.subtitle!),
                  Text(
                    downloadLine(d),
                    style: const TextStyle(
                      fontSize: 12,
                      color: BtfColors.blush,
                    ),
                  ),
                  if (d.status == DownloadStatus.running)
                    LinearProgressIndicator(
                      value: d.fraction,
                      color: BtfColors.rose,
                    ),
                ],
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (d.status != DownloadStatus.done) DownloadButton(d.entry),
                  if (d.status
                      case DownloadStatus.done || DownloadStatus.failed)
                    IconButton(
                      tooltip: 'Supprimer le téléchargement',
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () => removeDownload(context, ref, d.entry),
                    ),
                ],
              ),
              onTap: d.status == DownloadStatus.done
                  ? () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => VodPlayerScreen(
                          queue: _following(all, d),
                          index: 0,
                        ),
                      ),
                    )
                  : null,
            ),
        ],
      ),
    );
  }
}

class _DownloadOptions extends ConsumerStatefulWidget {
  const _DownloadOptions();

  @override
  ConsumerState<_DownloadOptions> createState() => _DownloadOptionsState();
}

class _DownloadOptionsState extends ConsumerState<_DownloadOptions> {
  /// « 1 sur 3 », while the videos are moved.
  String? _moving;

  Future<void> _offerToMove() async {
    final downloads = ref.read(downloadsProvider.notifier);
    final videos = await downloads.elsewhere();
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    void say(String text) =>
        messenger.showSnackBar(SnackBar(content: Text(text)));
    if (videos.isEmpty) {
      return say('Les prochains téléchargements iront dans ce dossier.');
    }
    final many = videos.length > 1;
    final size = formatBytes(videos.fold(0, (sum, d) => sum + d.received));
    final move = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          many
              ? 'Déplacer aussi les ${videos.length} vidéos déjà téléchargées ?'
              : 'Déplacer aussi la vidéo déjà téléchargée ?',
        ),
        content: Text(
          '$size à mettre dans ce dossier. Sinon, '
          '${many ? 'elles restent où elles sont et se lisent' : 'elle reste où elle est et se lit'} '
          'toujours ici.',
        ),
        actions: [
          TextButton(
            autofocus: true,
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Laisser'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Déplacer'),
          ),
        ],
      ),
    );
    if (move != true || !mounted) return;
    void progress(int done) {
      if (mounted && done < videos.length) {
        setState(() => _moving = '${done + 1} sur ${videos.length}');
      }
    }

    progress(0);
    final error = await downloads.move(videos, onDone: progress);
    if (mounted) setState(() => _moving = null);
    if (!messenger.mounted) return;
    say(
      error != null
          ? 'Déplacement arrêté : $error. Rien n’est perdu.'
          : many
          ? 'Vidéos déplacées.'
          : 'Vidéo déplacée.',
    );
  }

  Future<void> _chooseFolder(Directory? current) async {
    final places = await ref.read(downloadPlacesProvider.future);
    if (!mounted) return;
    final Directory? chosen;
    if (places.isEmpty) {
      final path = await ref.read(pickFolderProvider)(
        current != null && current.existsSync() ? current.path : null,
      );
      chosen = path == null ? null : Directory(path);
    } else {
      chosen = await showDialog<Directory>(
        context: context,
        builder: (context) => SimpleDialog(
          title: const Text('Dossier des téléchargements'),
          children: [
            for (final (label, dir) in places)
              ListTile(
                autofocus: dir.path == current?.path,
                title: Text(label),
                trailing: dir.path == current?.path
                    ? const Icon(Icons.check)
                    : null,
                onTap: () => Navigator.pop(context, dir),
              ),
          ],
        ),
      );
    }
    if (chosen == null) return;
    final done = await ref.read(downloadsProvider.notifier).useFolder(chosen);
    if (!mounted) return;
    if (done) return _offerToMove();
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Impossible d’écrire dans ce dossier. Choisis-en un autre.',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final store = ref.watch(catalogStoreProvider);
    final dir = ref.watch(downloadsDirProvider).value;
    final missing =
        dir != null &&
        store.setting(downloadDirsKey) != null &&
        !dir.existsSync();
    return Column(
      children: [
        ListTile(
          title: const Text('Dossier des téléchargements'),
          enabled: _moving == null,
          subtitle: _moving != null
              ? Text('Déplacement des vidéos… $_moving')
              : dir == null
              ? null
              : Text(missing ? '${dir.path} (introuvable)' : dir.path),
          trailing: const Icon(Icons.folder_open),
          onTap: () => _chooseFolder(dir),
        ),
        if (ref.watch(formFactorProvider).isMobile)
          SwitchListTile(
            title: const Text('Télécharger en Wi-Fi uniquement'),
            subtitle: const Text(
              'Sans Wi-Fi, les téléchargements attendent puis reprennent.',
            ),
            value: store.setting(downloadWifiKey) != 'false',
            onChanged: (on) =>
                setState(() => store.setSetting(downloadWifiKey, '$on')),
          ),
        SwitchListTile(
          title: const Text('Télécharger l’épisode suivant'),
          subtitle: const Text(
            'Quand un épisode téléchargé est vu. Rien n’est supprimé.',
          ),
          value: store.setting(downloadNextKey) == 'true',
          onChanged: (on) =>
              setState(() => store.setSetting(downloadNextKey, '$on')),
        ),
      ],
    );
  }
}

/// [d], then the episodes of the same series downloaded after it.
List<VodEntry> _following(List<Download> all, Download d) {
  final done = [
    for (final x in all)
      if (x.status == DownloadStatus.done) x,
  ];
  final from = done.indexOf(d);
  return [
    for (final x in done.skip(from))
      if (x == d ||
          (d.entry.kind == ContentKind.episode &&
              x.entry.groupKey == d.entry.groupKey &&
              x.entry.sourceId == d.entry.sourceId))
        x.entry,
  ];
}
