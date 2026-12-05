import 'dart:convert';
import 'dart:io';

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
  SyncEngine(this.store, this.drive);

  final CatalogStore store;
  final DriveSyncFile drive;

  /// The file in the hidden folder, shared with By The Fire Tracker.
  static const fileName = 'by-the-fire-sync.json.gz';

  /// Version of the file's format; a newer one is never overwritten.
  static const format = 1;

  Future<SyncReport> run({DateTime? now}) async {
    final id = await drive.find(fileName);
    final remote = id == null
        ? <String, SyncEntry>{}
        : decodeSyncFile(await drive.download(id));

    // From here to the upload, nothing waits: the merge sees a still
    // database.
    final local = store.syncElements();
    final sourceUids = {for (final s in store.sources()) s.uid!};
    final base = store.syncBase();
    bool inScope(String key) =>
        key.startsWith('source:') || store.syncInScope(key, sourceUids);
    final merge = mergeSync(
      local: local.values,
      localTimes: local.times,
      base: base,
      remote: remote,
      now: (now ?? DateTime.now()).millisecondsSinceEpoch,
      inScope: inScope,
      keepOnDelete: (key) => key.startsWith('source:'),
    );
    final applied = store.applySync(merge.apply);

    final changed = !_same(merge.merged, remote);
    if (changed) {
      await drive.upload(fileName, encodeSyncFile(merge.merged), id: id);
    }
    // Only once the others can read it: else a failed upload would look,
    // next time, as if this device had already shared its changes.
    // The base is what this device holds: the elements waiting for a
    // source it lacks are not, else adding the source would look like
    // deleting them.
    store.saveSyncBase({
      for (final e in merge.merged.entries)
        if (inScope(e.key)) e.key: e.value,
    });
    return SyncReport(
      applied: applied,
      uploaded: changed,
      pending: store.pendingSources().length,
    );
  }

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
  if ((json['format'] as num? ?? 0) > SyncEngine.format) {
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
