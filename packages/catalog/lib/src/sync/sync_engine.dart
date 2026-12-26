import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import '../store/catalog_store.dart';
import 'catalog_sync.dart';
import 'google_drive.dart';
import 'sync_merge.dart';

/// What a synchronisation did.
class SyncReport {
  const SyncReport({
    required this.applied,
    required this.uploaded,
    required this.pending,
  });

  /// Changes from the other devices made here.
  final int applied;

  /// Whether the shared file was written.
  final bool uploaded;

  /// Sources of other devices not on this one.
  final int pending;
}

/// Reads the shared file, merges it with this device, makes the changes
/// here and writes the result back.
class SyncEngine {
  SyncEngine(this.store, this.drive, {this.path});

  final CatalogStore store;
  final DriveSyncFile drive;

  /// The database file behind [store]: the merge then runs off the UI
  /// isolate. Null for a database in memory.
  final String? path;

  /// The file in the hidden folder, shared with By The Fire Tracker.
  static const fileName = 'by-the-fire-sync.json.gz';

  /// Version of the file's format.
  static const format = 1;

  /// Newest format read; a newer one is never overwritten. The first
  /// beta of 0.35 wrote 2 when the file had M3U entries, the only difference.
  static const newestFormat = 2;

  Future<SyncReport> run({DateTime? now}) async {
    final id = await drive.find(fileName);
    final download = id == null ? null : await drive.download(id);
    final at = (now ?? DateTime.now()).millisecondsSinceEpoch;
    final merged = await _onStore(path, store, (s) => _merge(s, download, at));
    if (merged.upload case final file?) {
      await drive.upload(fileName, file, id: id);
    }
    // Only once the others can read it: else a failed upload would look,
    // next time, as if this device had already shared its changes.
    final base = merged.base;
    final pending = await _onStore(path, store, (s) {
      s.saveSyncBase(base);
      return s.pendingSources().length;
    });
    return SyncReport(
      applied: merged.applied,
      uploaded: merged.upload != null,
      pending: pending,
    );
  }

  /// [work] on the database: with a file, on its own connection in another
  /// isolate, so that a large merge never freezes the screen.
  static Future<T> _onStore<T>(
    String? path,
    CatalogStore store,
    T Function(CatalogStore) work,
  ) async {
    if (path == null) return work(store);
    return Isolate.run(() {
      final own = CatalogStore.open(path);
      try {
        return work(own);
      } finally {
        own.close();
      }
    });
  }

  /// Merges the shared file with this device and makes the changes here.
  /// The file to write back, null when it does not change; the base to keep.
  static ({int applied, List<int>? upload, Map<String, SyncEntry> base}) _merge(
    CatalogStore store,
    List<int>? download,
    int now,
  ) {
    final file = download == null
        ? <String, SyncEntry>{}
        : decodeSyncFile(download);
    final remote = _withoutAddresses(file);
    final local = store.syncElements();
    final sourceUids = {for (final s in store.sources()) s.uid!};
    final base = _withoutAddresses(store.syncBase());
    bool inScope(String key) =>
        key.startsWith('source:') || store.syncInScope(key, sourceUids);
    final merge = mergeSync(
      local: local.values,
      localTimes: local.times,
      base: base,
      remote: remote,
      now: now,
      inScope: inScope,
      keepOnDelete: (key) => key.startsWith('source:'),
    );
    final applied = store.applySync(merge.apply);
    return (
      applied: applied,
      upload: _same(merge.merged, file) ? null : encodeSyncFile(merge.merged),
      // The base is what this device holds: the elements waiting for a
      // source it lacks are not, else adding the source would look like
      // deleting them.
      base: {
        for (final e in merge.merged.entries)
          if (inScope(e.key)) e.key: e.value,
      },
    );
  }

  /// [entries] without the M3U addresses, which may hold a password, that the
  /// versions up to 0.34.2 put in their keys.
  static Map<String, SyncEntry> _withoutAddresses(
    Map<String, SyncEntry> entries,
  ) => {
    for (final MapEntry(:key, :value) in entries.entries)
      if (!key.contains('://')) key: value,
  };

  static bool _same(Map<String, SyncEntry> a, Map<String, SyncEntry> b) =>
      a.length == b.length && a.entries.every((e) => b[e.key] == e.value);
}

/// The shared file: gzipped JSON,
/// `{"format": 1, "entries": {key: [value or null, date]}}`.
List<int> encodeSyncFile(Map<String, SyncEntry> entries) => gzip.encode(
  utf8.encode(
    jsonEncode({
      'format': SyncEngine.format,
      'entries': {
        for (final MapEntry(:key, value: e) in entries.entries)
          key: [e.value == null ? null : jsonDecode(e.value!), e.at],
      },
    }),
  ),
);

Map<String, SyncEntry> decodeSyncFile(List<int> bytes) {
  final Object? json;
  try {
    json = jsonDecode(utf8.decode(gzip.decode(bytes)));
  } on FormatException {
    throw GoogleException('Fichier de synchronisation illisible.');
  }
  if (json is! Map || json['entries'] is! Map) {
    throw GoogleException('Fichier de synchronisation illisible.');
  }
  if ((json['format'] as num? ?? 0) > SyncEngine.newestFormat) {
    throw GoogleException(
      'Un autre appareil a une version plus récente : mets à jour l’appli.',
    );
  }
  return {
    for (final MapEntry(:key, :value) in (json['entries'] as Map).entries)
      if (value case [final v, final num at])
        key as String: SyncEntry(
          v == null ? null : canonicalJson(v),
          at.toInt(),
        ),
  };
}
