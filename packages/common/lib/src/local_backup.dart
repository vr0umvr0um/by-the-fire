import 'dart:convert';
import 'dart:io';

import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_ui/btf_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import 'app_providers.dart';

/// A copy of the library, the ratings and the journal on the device, once
/// a week, the last [keep] kept: something to come back to after a wrong
/// move, even without the synchronisation. Never the credentials.
class LocalBackups {
  LocalBackups(this.dir, {this.keep = 4});

  final Directory dir;
  final int keep;

  static const every = Duration(days: 7);
  static final _name = RegExp(r'^by-the-fire-(\d{4}-\d{2}-\d{2})\.json$');

  /// The backups, newest first.
  List<File> list() {
    if (!dir.existsSync()) return const [];
    final files = [
      for (final f in dir.listSync().whereType<File>())
        if (_name.hasMatch(f.uri.pathSegments.last)) f,
    ]..sort((a, b) => b.path.compareTo(a.path));
    return files;
  }

  /// Day of the newest backup.
  DateTime? get last {
    final files = list();
    if (files.isEmpty) return null;
    return DateTime.tryParse(
      _name.firstMatch(files.first.uri.pathSegments.last)![1]!,
    );
  }

  /// Writes a backup if the last one is a week old (or there is none).
  /// Returns it, or null when none was due.
  File? runIfDue(CatalogStore store, {DateTime? now}) {
    final today = now ?? DateTime.now();
    final previous = last;
    if (previous != null && today.difference(previous) < every) return null;
    return write(store, now: today);
  }

  /// Writes a backup now (one per day: today's is replaced).
  File write(CatalogStore store, {DateTime? now}) {
    final today = now ?? DateTime.now();
    dir.createSync(recursive: true);
    final day =
        '${today.year}-${twoDigits(today.month)}-${twoDigits(today.day)}';
    final file = File(
      '${dir.path}${Platform.pathSeparator}by-the-fire-$day.json',
    )..writeAsStringSync(store.exportTrackerJson(now: today));
    for (final old in list().skip(keep)) {
      old.deleteSync();
    }
    return file;
  }

  /// Brings the newest backup back: what it holds and this device lacks
  /// is added (nothing here is removed).
  TrackerImportReport? restoreLatest(
    CatalogStore store, {
    required String device,
  }) {
    final files = list();
    if (files.isEmpty) return null;
    final f = files.first;
    return store.importTracker({
      f.uri.pathSegments.last: utf8.encode(f.readAsStringSync()),
    }, device: device);
  }
}

final localBackupsProvider = FutureProvider<LocalBackups>((ref) async {
  final support = await getApplicationSupportDirectory();
  return LocalBackups(
    Directory('${support.path}${Platform.pathSeparator}backups'),
  );
});

/// At start: the weekly backup, if due. Never in the way: a failure (full
/// disk…) waits for next time.
Future<void> runWeeklyBackup(WidgetRef ref) async {
  try {
    final backups = await ref.read(localBackupsProvider.future);
    backups.runIfDue(ref.read(catalogStoreProvider));
  } on Object {
    // Next start.
  }
}
