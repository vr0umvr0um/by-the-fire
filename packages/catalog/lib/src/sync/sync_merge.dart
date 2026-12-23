import 'dart:convert';

/// One synchronised element: its value (canonical JSON), or null once
/// deleted, and when it last changed (milliseconds since epoch).
class SyncEntry {
  const SyncEntry(this.value, this.at);

  final String? value;
  final int at;

  bool get deleted => value == null;

  @override
  bool operator ==(Object other) =>
      other is SyncEntry && other.value == value && other.at == at;

  @override
  int get hashCode => Object.hash(value, at);

  @override
  String toString() => 'SyncEntry($value, $at)';
}

/// What a merge decided.
class SyncMerge {
  const SyncMerge({required this.merged, required this.apply});

  /// The state every device agrees on now: written to the shared file and
  /// kept here as the base of the next synchronisation.
  final Map<String, SyncEntry> merged;

  /// Changes to make on this device: new value, or null to delete.
  final Map<String, String?> apply;
}

/// Merges this device's elements with the shared ones, element by element:
/// the latest change wins.
///
/// - [local]: the elements on this device now, by key.
/// - [base]: the state agreed at the last synchronisation. An element that
///   differs from it changed here since (at [now], or at [localTimes] when
///   the element has its own date, as playback progress does). Empty (first
///   synchronisation, or a base lost by an older version), nothing says when
///   an undated element changed: [remote] wins for those it knows.
/// - [remote]: the shared state, read from the other devices' file.
/// - [inScope]: whether this device can hold the element. Those of a source
///   it does not have are neither applied nor taken as deleted here.
/// - [keepOnDelete]: elements a deletion elsewhere must not remove here
///   (the sources: removing one on the TV leaves it on the computer). A
///   device may know of one without having it: its absence here is not a
///   deletion, only [base] says so, as a deleted entry newer than [remote].
///
/// An element missing from [remote] was lost by a write of another device
/// at the same moment, not deleted (deletions are kept as entries without
/// value): this device puts it back.
SyncMerge mergeSync({
  required Map<String, String> local,
  required Map<String, SyncEntry> base,
  required Map<String, SyncEntry> remote,
  required int now,
  Map<String, int> localTimes = const {},
  bool Function(String key) inScope = _always,
  bool Function(String key) keepOnDelete = _never,
  Duration forgetDeletionsAfter = const Duration(days: 180),
}) {
  // What changed here since the last synchronisation.
  final changes = <String, SyncEntry>{};
  local.forEach((key, value) {
    final undated =
        base.isEmpty && remote.containsKey(key) && !localTimes.containsKey(key);
    if (base[key]?.value != value && !undated) {
      changes[key] = SyncEntry(value, localTimes[key] ?? now);
    }
  });
  base.forEach((key, entry) {
    if (!entry.deleted &&
        !local.containsKey(key) &&
        inScope(key) &&
        !keepOnDelete(key)) {
      changes[key] = SyncEntry(null, now);
    }
  });

  final merged = <String, SyncEntry>{...remote};
  base.forEach((key, entry) {
    final shared = merged[key];
    if (shared == null ||
        (entry.deleted && entry.at > shared.at && keepOnDelete(key))) {
      merged[key] = entry;
    }
  });
  changes.forEach((key, change) {
    final shared = merged[key];
    if (shared == null || change.at >= shared.at) merged[key] = change;
  });
  // A source deleted elsewhere stays on this device, and in the list.
  for (final key in merged.keys.toList()) {
    final value = local[key];
    if (merged[key]!.deleted && value != null && keepOnDelete(key)) {
      merged[key] = SyncEntry(value, now);
    }
  }
  final oldest = now - forgetDeletionsAfter.inMilliseconds;
  merged.removeWhere((_, e) => e.deleted && e.at < oldest);

  final apply = <String, String?>{};
  for (final key in {...merged.keys, ...local.keys}) {
    if (!inScope(key)) continue;
    final wanted = merged[key]?.value;
    if (wanted != local[key]) apply[key] = wanted;
  }
  return SyncMerge(merged: merged, apply: apply);
}

bool _always(String _) => true;
bool _never(String _) => false;

/// JSON with the keys of every object sorted: the same value always gives
/// the same text, so comparing texts compares values.
String canonicalJson(Object? value) => jsonEncode(_sorted(value));

Object? _sorted(Object? value) => switch (value) {
  final Map<dynamic, dynamic> m => {
    for (final k in m.keys.map((k) => '$k').toList()..sort()) k: _sorted(m[k]),
  },
  final List<dynamic> l => [for (final v in l) _sorted(v)],
  _ => value,
};
