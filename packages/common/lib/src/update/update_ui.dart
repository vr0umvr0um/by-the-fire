import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_ui/btf_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../app_providers.dart';
import 'update_controller.dart';
import 'updater.dart';

/// Looks for a newer version of [target] and offers it. Quiet when there is
/// none, offline or in a local build.
Future<void> checkForUpdate(
  BuildContext context,
  WidgetRef ref,
  UpdateTarget target,
) async {
  final update = await ref
      .read(updateControllerProvider(target).notifier)
      .check();
  if (update != null && context.mounted) {
    await showUpdateDialog(context, target, update);
  }
}

/// Offers [update]: download progress, then the installer.
Future<void> showUpdateDialog(
  BuildContext context,
  UpdateTarget target,
  AvailableUpdate update,
) => showDialog<void>(
  context: context,
  barrierDismissible: false,
  builder: (_) => _UpdateDialog(target, update),
);

class _UpdateDialog extends ConsumerWidget {
  const _UpdateDialog(this.target, this.update);

  final UpdateTarget target;
  final AvailableUpdate update;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(updateControllerProvider(target));
    final busy = state is UpdateDownloading || state is UpdateInstalling;
    return _NotesDialog(
      title: Text('Version ${update.version} disponible'),
      content: SizedBox(
        width: 460,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Tu as la version $currentVersion.'),
            if (_notes(update) case final notes when notes.isNotEmpty) ...[
              const SizedBox(height: 12),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 200),
                child: _NotesText(
                  notes,
                  style: const TextStyle(color: BtfColors.blush),
                ),
              ),
            ],
            const SizedBox(height: 16),
            switch (state) {
              UpdateDownloading(:final progress) => Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Téléchargement… ${(progress * 100).round()} %'),
                  const SizedBox(height: 8),
                  LinearProgressIndicator(value: progress),
                ],
              ),
              UpdateInstalling() => const Text(
                'Installation… L’application va redémarrer.',
              ),
              UpdateFailed(:final message) => Text(
                message,
                style: const TextStyle(color: Colors.redAccent),
              ),
              _ => const Text(
                'Le fichier est vérifié avant l’installation. '
                'Tes données et réglages sont conservés.',
                style: TextStyle(fontSize: 12, color: BtfColors.blush),
              ),
            },
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: busy ? null : () => Navigator.pop(context),
          child: const Text('Plus tard'),
        ),
        FilledButton(
          autofocus: true,
          onPressed: busy
              ? null
              : () => ref
                    .read(updateControllerProvider(target).notifier)
                    .install(update),
          child: Text(state is UpdateFailed ? 'Réessayer' : 'Mettre à jour'),
        ),
      ],
    );
  }
}

/// The notes of [update], then those of each version it skips.
String _notes(AvailableUpdate update) {
  final skipped = [
    for (final (version, notes) in update.skipped)
      if (releaseNotesText(notes) case final text when text.isNotEmpty)
        'Version $version\n$text',
  ];
  return [
    releaseNotesText(update.notes),
    ...skipped,
  ].where((part) => part.isNotEmpty).join('\n\n');
}

/// Release notes come in Markdown: keep them readable as plain text.
String releaseNotesText(String markdown) => markdown
    // GitHub's link to the code changes means nothing to the user.
    .replaceAll(RegExp(r'^.*Full Changelog.*$', multiLine: true), '')
    // What changes nothing for the user, down to the next commit.
    .replaceAll(
      RegExp(
        r'^#+\s*(?:chore|refactor|docs|test|style|ci|build)(?:\([^)]*\))?:'
        r'.*(?:\r?\n(?!#).*)*',
        multiLine: true,
      ),
      '',
    )
    .replaceAll(RegExp(r'^#+\s*', multiLine: true), '')
    // The type of a commit (« fix: », « feat(tv): »).
    .replaceAllMapped(
      RegExp(r'^(?:feat|fix|perf)(?:\([^)]*\))?: *(.)', multiLine: true),
      (m) => m[1]!.toUpperCase(),
    )
    .replaceAll(RegExp(r'\*\*|__|`'), '')
    .replaceAll(RegExp(r'\[([^\]]+)\]\([^)]+\)'), r'$1')
    // A commit message is wrapped at 72 columns: a line that goes on the
    // sentence of the one before joins it (not a list item, not after a
    // blank line).
    .replaceAll(
      RegExp(r'(?<=\S)[ \t]*\r?\n[ \t]*(?![-*•]\s|\d+[.)]\s|\s)'),
      ' ',
    )
    .replaceAll(RegExp(r'\n{3,}'), '\n\n')
    .trim();

/// A dialog whose [_NotesText] scrolls with the up and down arrows: on a TV
/// the focus stays on the buttons, a text never has it.
class _NotesDialog extends StatefulWidget {
  const _NotesDialog({
    required this.title,
    required this.content,
    required this.actions,
  });

  final Widget title;
  final Widget content;
  final List<Widget> actions;

  @override
  State<_NotesDialog> createState() => _NotesDialogState();
}

class _NotesDialogState extends State<_NotesDialog> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    final step = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowDown => 120.0,
      LogicalKeyboardKey.arrowUp => -120.0,
      _ => 0.0,
    };
    if (step == 0 ||
        event is KeyUpEvent ||
        !_scroll.hasClients ||
        _scroll.position.maxScrollExtent == 0) {
      return KeyEventResult.ignored;
    }
    _scroll.animateTo(
      (_scroll.offset + step).clamp(0, _scroll.position.maxScrollExtent),
      duration: const Duration(milliseconds: 120),
      curve: Curves.easeOut,
    );
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) => Focus(
    canRequestFocus: false,
    skipTraversal: true,
    onKeyEvent: _onKey,
    child: PrimaryScrollController(
      controller: _scroll,
      child: AlertDialog(
        title: widget.title,
        content: widget.content,
        actions: widget.actions,
      ),
    ),
  );
}

/// The bar is always there when the text goes on below.
class _NotesText extends StatelessWidget {
  const _NotesText(this.text, {this.style});

  final String text;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) => Scrollbar(
    controller: PrimaryScrollController.of(context),
    thumbVisibility: true,
    child: SingleChildScrollView(
      primary: true,
      padding: const EdgeInsets.only(right: 12),
      child: Text(text, style: style),
    ),
  );
}

/// "à 22h13" today, else "le 03/12".
String _when(DateTime t) {
  final now = DateTime.now();
  return t.year == now.year && t.month == now.month && t.day == now.day
      ? 'à ${t.hour}h${twoDigits(t.minute)}'
      : 'le ${twoDigits(t.day)}/${twoDigits(t.month)}';
}

/// "Application" block of the settings: version and manual check.
class UpdateSettingsTile extends ConsumerWidget {
  const UpdateSettingsTile(this.target, {super.key});

  final UpdateTarget target;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.read(updateControllerProvider(target).notifier);
    final state = ref.watch(updateControllerProvider(target));
    final version = currentVersion.isEmpty ? 'développement' : currentVersion;
    final status = switch (state) {
      UpdateChecking() => 'Recherche…',
      UpdateUpToDate(:final checkedAt) =>
        'Tu as la dernière version (vérifié ${_when(checkedAt)}).',
      UpdateAvailable(:final update) => 'Version ${update.version} disponible.',
      UpdateDownloading(:final progress) =>
        'Téléchargement… ${(progress * 100).round()} %',
      UpdateInstalling() => 'Installation…',
      UpdateFailed(:final message) => message,
      UpdateIdle() => null,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Application', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 8),
        Text('${target.appName}, version $version'),
        if (status != null)
          Text(status, style: const TextStyle(color: BtfColors.blush)),
        const SizedBox(height: 8),
        if (controller.supported)
          FilledButton.tonalIcon(
            icon: const Icon(Icons.system_update_alt),
            label: Text(
              state is UpdateAvailable
                  ? 'Installer la mise à jour'
                  : 'Rechercher une mise à jour',
            ),
            onPressed:
                state is UpdateChecking ||
                    state is UpdateDownloading ||
                    state is UpdateInstalling
                ? null
                : () async {
                    final update = state is UpdateAvailable
                        ? state.update
                        : await controller.check();
                    if (update != null && context.mounted) {
                      await showUpdateDialog(context, target, update);
                    }
                  },
          )
        else
          const Text(
            'Mises à jour automatiques sur les versions publiées uniquement.',
            style: TextStyle(fontSize: 12, color: BtfColors.blush),
          ),
        if (AppVersion.tryParse(currentVersion) != null)
          TextButton.icon(
            icon: const Icon(Icons.article_outlined),
            label: const Text('Nouveautés de cette version'),
            onPressed: () => showDialog<void>(
              context: context,
              builder: (_) => ReleaseNotesDialog(target: target),
            ),
          ),
        const SizedBox(height: 4),
        const Text(
          'Tes identifiants et tes liens de playlist restent sur l’appareil : '
          'ils ne sont jamais synchronisés.',
          style: TextStyle(fontSize: 12, color: BtfColors.blush),
        ),
      ],
    );
  }
}

/// Once after each update, the notes of the new version. Nothing on a first
/// install nor on a development build. The version seen stays on this
/// device (not synchronised).
Future<void> showNotesAfterUpdate(
  BuildContext context,
  WidgetRef ref,
  UpdateTarget target,
) async {
  if (AppVersion.tryParse(currentVersion) == null) return;
  final store = ref.read(catalogStoreProvider);
  final key = 'update.seen.${target.tagPrefix}';
  final seen = store.setting(key);
  if (seen == currentVersion) return;
  store.setSetting(key, currentVersion);
  if (seen == null || !context.mounted) return;
  await showDialog<void>(
    context: context,
    builder: (_) => ReleaseNotesDialog(target: target),
  );
}

/// What changed in the installed version, read from its published release.
class ReleaseNotesDialog extends ConsumerStatefulWidget {
  const ReleaseNotesDialog({super.key, required this.target});

  final UpdateTarget target;

  @override
  ConsumerState<ReleaseNotesDialog> createState() => _ReleaseNotesDialogState();
}

class _ReleaseNotesDialogState extends ConsumerState<ReleaseNotesDialog> {
  late Future<String> _notes = _read();

  Future<String> _read() => ref.read(updaterProvider(widget.target)).notesOf();

  @override
  Widget build(BuildContext context) {
    return _NotesDialog(
      title: Text('Version $currentVersion'),
      content: SizedBox(
        width: 520,
        child: FutureBuilder<String>(
          future: _notes,
          builder: (context, snapshot) => switch (snapshot) {
            AsyncSnapshot(connectionState: ConnectionState.waiting) =>
              const Padding(
                padding: EdgeInsets.all(16),
                child: Center(child: CircularProgressIndicator()),
              ),
            AsyncSnapshot(hasError: true, :final error!) => Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Impossible de lire les notes de version.'),
                const SizedBox(height: 8),
                Text(
                  updateErrorMessage(error),
                  style: const TextStyle(color: BtfColors.blush),
                ),
                const SizedBox(height: 12),
                FilledButton.tonal(
                  onPressed: () => setState(() {
                    _notes = _read();
                  }),
                  child: const Text('Réessayer'),
                ),
              ],
            ),
            AsyncSnapshot(hasData: true, :final data!) => _NotesText(
              switch (releaseNotesText(data)) {
                '' => 'Pas de notes pour cette version.',
                final notes => notes,
              },
            ),
            _ => const SizedBox.shrink(),
          },
        ),
      ),
      actions: [
        TextButton(
          autofocus: true,
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Fermer'),
        ),
      ],
    );
  }
}
