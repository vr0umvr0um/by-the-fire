import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_common/btf_common.dart';
import 'package:btf_ui/btf_ui.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'data.dart';

/// Opening and saving files: the system's picker, replaced in the tests.
class FileTransfer {
  const FileTransfer();

  /// Files chosen by the user (name and bytes); empty when cancelled.
  Future<Map<String, List<int>>> pick() async {
    final files = await FilePicker.pickFiles(
      dialogTitle: 'Fichiers à importer',
      type: FileType.custom,
      allowedExtensions: const ['json'],
    );
    return {for (final f in files) f.name: await f.readAsBytes()};
  }

  /// Saves [bytes] where the user chooses; false when cancelled.
  Future<bool> save(String name, List<int> bytes, String mimeType) async {
    final uri = await FilePicker.saveFile(
      dialogTitle: 'Enregistrer l’export',
      fileName: name,
      bytes: Uint8List.fromList(bytes),
      mimeType: mimeType,
    );
    return uri != null;
  }
}

final fileTransferProvider = Provider<FileTransfer>(
  (ref) => const FileTransfer(),
);

String _stamp(DateTime d) =>
    '${d.year}-${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';

/// What an import added, in words.
String importSummary(TrackerImportReport r) {
  if (r.isEmpty) {
    return r.skipped == 0
        ? 'Rien de nouveau : tout était déjà là.'
        : r.skipped == 1
        ? 'Rien d’importé : 1 élément sans identifiant TMDB ou non reconnu.'
        : 'Rien d’importé : ${r.skipped} éléments sans identifiant TMDB ou '
              'non reconnus.';
  }
  final parts = [
    if (r.watchesAdded > 0)
      r.watchesAdded == 1 ? '1 visionnage' : '${r.watchesAdded} visionnages',
    if (r.libraryAdded > 0)
      r.libraryAdded == 1
          ? '1 œuvre dans la bibliothèque'
          : '${r.libraryAdded} œuvres dans la bibliothèque',
    if (r.ratingsAdded > 0)
      r.ratingsAdded == 1 ? '1 note' : '${r.ratingsAdded} notes',
    if (r.favoritesAdded > 0)
      r.favoritesAdded == 1 ? '1 favori' : '${r.favoritesAdded} favoris',
  ];
  final skipped = r.skipped == 0
      ? ''
      : r.skipped == 1
      ? ' 1 élément sans identifiant TMDB laissé de côté.'
      : ' ${r.skipped} éléments sans identifiant TMDB laissés de côté.';
  final added = parts.length == 1
      ? parts.single
      : '${parts.take(parts.length - 1).join(', ')} et ${parts.last}';
  return 'Importé : $added.$skipped';
}

/// Import (a JSON export of this app) and export (JSON, CSV).
class TransferTile extends ConsumerStatefulWidget {
  const TransferTile({super.key});

  @override
  ConsumerState<TransferTile> createState() => _TransferTileState();
}

class _TransferTileState extends ConsumerState<TransferTile> {
  bool _busy = false;
  String? _message;
  bool _error = false;

  Future<void> _run(Future<String?> Function() task) async {
    setState(() {
      _busy = true;
      _message = null;
    });
    String? message;
    var error = false;
    try {
      message = await task();
    } on TrackerImportException catch (e) {
      message = e.message;
      error = true;
    } on Object {
      message = 'L’opération n’a pas abouti.';
      error = true;
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _message = message;
      _error = error;
    });
  }

  Future<String?> _import() async {
    final files = await ref.read(fileTransferProvider).pick();
    if (files.isEmpty) return null;
    final report = ref
        .read(catalogStoreProvider)
        .importTracker(files, device: ref.read(deviceNameProvider));
    if (!report.isEmpty) ref.read(userDataRevisionProvider.notifier).bump();
    return importSummary(report);
  }

  Future<String?> _exportJson() async {
    final json = ref.read(catalogStoreProvider).exportTrackerJson();
    final saved = await ref
        .read(fileTransferProvider)
        .save(
          'by-the-fire-suivi-${_stamp(DateTime.now())}.json',
          utf8.encode(json),
          'application/json',
        );
    return saved ? 'Export JSON enregistré.' : null;
  }

  Future<String?> _exportCsv() async {
    final store = ref.read(catalogStoreProvider);
    final zip = Archive()
      ..addFile(
        ArchiveFile.bytes(
          'bibliotheque.csv',
          utf8.encode(store.exportLibraryCsv()),
        ),
      )
      ..addFile(
        ArchiveFile.bytes('journal.csv', utf8.encode(store.exportJournalCsv())),
      );
    final saved = await ref
        .read(fileTransferProvider)
        .save(
          'by-the-fire-suivi-${_stamp(DateTime.now())}-csv.zip',
          ZipEncoder().encode(zip),
          'application/zip',
        );
    return saved ? 'Export CSV enregistré.' : null;
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text('Import et export', style: Theme.of(context).textTheme.titleLarge),
      const SizedBox(height: 8),
      const Text(
        'Importe un export JSON de By The Fire Tracker : les épisodes et '
        'films vus, ta bibliothèque, tes notes et tes favoris. Ce qui est '
        'déjà là n’est pas compté deux fois.',
      ),
      const SizedBox(height: 8),
      FilledButton.tonalIcon(
        onPressed: _busy ? null : () => _run(_import),
        icon: const Icon(Icons.file_open_outlined),
        label: const Text('Importer…'),
      ),
      const SizedBox(height: 16),
      const Text(
        'Tes données t’appartiennent : le JSON contient tout et peut être '
        'réimporté ; le CSV (bibliothèque et journal) s’ouvre dans un '
        'tableur.',
      ),
      const SizedBox(height: 8),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          OutlinedButton.icon(
            onPressed: _busy ? null : () => _run(_exportJson),
            icon: const Icon(Icons.download_outlined),
            label: const Text('Exporter en JSON'),
          ),
          OutlinedButton.icon(
            onPressed: _busy ? null : () => _run(_exportCsv),
            icon: const Icon(Icons.table_view_outlined),
            label: const Text('Exporter en CSV'),
          ),
        ],
      ),
      if (_busy)
        const Padding(
          padding: EdgeInsets.only(top: 8),
          child: LinearProgressIndicator(),
        ),
      if (_message != null)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(
            _message!,
            style: _error ? const TextStyle(color: BtfColors.error) : null,
          ),
        ),
    ],
  );
}
