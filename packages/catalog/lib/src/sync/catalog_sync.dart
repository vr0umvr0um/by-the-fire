import 'dart:convert';

import '../model.dart';
import '../store/catalog_store.dart';
import '../store/track_preferences.dart';
import '../tracking/availability.dart';
import '../tracking/watch_journal.dart';
import 'shared_id.dart';
import 'sync_merge.dart';

/// A source of another device that is not on this one yet: its catalog,
/// edits and progress are waiting for it. Its credentials never travel:
/// they are entered here (or sent from the phone).
class PendingSource {
  const PendingSource({
    required this.uid,
    required this.kind,
    required this.name,
    this.server,
  });

  final String uid;
  final SourceKind kind;
  final String name;

  /// Xtream server (without credentials); null for an M3U source, whose
  /// address may hold them.
  final String? server;
}

/// The elements shared between devices, as small JSON values by
/// key: the list of sources (without credentials), the personal layer
/// over the playlists, custom groups, favorites, playback progress, the
/// watch journal, manual TMDB matches, the tracker's library, ratings and
/// favorites, the tracks and the end of the opening credits chosen for a
/// series, and some settings.
///
/// Keys are a family and a JSON list naming the element, e.g.
/// `item:["<source uid>","live","1234"]`. Elements of a source are named
/// by its uid, the same on every device; its local id is not shared. An M3U
/// entry is named by the hash of its address (see [sharedId]).
///
/// Never shared: credentials, M3U addresses, guide addresses, and
/// anything the providers give again (the catalogs, the guide).
extension CatalogSync on CatalogStore {
  /// Settings worth sharing; the others are about this device.
  static const sharedSettings = {'watch.threshold'};

  /// Setting, followed by the group key of a series: where its opening
  /// credits end, in seconds.
  static const introEndPrefix = 'tv.intro.';

  /// Every shared element on this device, and the date of those that
  /// carry their own (playback progress).
  ({Map<String, String> values, Map<String, int> times}) syncElements() {
    final values = <String, String>{};
    final times = <String, int>{};
    void put(String family, List<Object?> name, Map<String, Object?> value) =>
        values[syncKey(family, name)] = canonicalJson(value);

    final uids = _sourceUids();
    for (final r in db.select('SELECT * FROM sources')) {
      final kind = r['kind'] as String;
      put(
        'source',
        [r['uid']],
        {
          'kind': kind,
          'name': r['name'],
          // An M3U address can hold the password: never shared.
          if (kind == SourceKind.xtream.name) 'server': r['url'],
        },
      );
    }
    for (final r in db.select('SELECT * FROM category_edits')) {
      put(
        'category',
        [uids[r['source_id']], r['kind'], r['external_id']],
        {'name': r['name'], 'hidden': r['hidden'], 'position': r['position']},
      );
    }
    for (final r in db.select('SELECT * FROM item_edits')) {
      put(
        'item',
        [uids[r['source_id']], r['kind'], sharedId(r['external_id'] as String)],
        {
          'name': r['name'],
          'hidden': r['hidden'],
          'position': r['position'],
          'epg': r['epg_id'],
        },
      );
    }
    final groups = <int, String>{};
    for (final r in db.select('SELECT * FROM custom_groups')) {
      groups[r['id'] as int] = r['uid'] as String;
      put(
        'group',
        [r['uid']],
        {'kind': r['kind'], 'name': r['name'], 'position': r['position']},
      );
    }
    for (final r in db.select('SELECT * FROM custom_group_items')) {
      put(
        'member',
        [
          groups[r['group_id']],
          uids[r['source_id']],
          r['kind'],
          sharedId(r['external_id'] as String),
        ],
        {'position': r['position']},
      );
    }
    for (final r in db.select('SELECT * FROM favorites')) {
      put(
        'favorite',
        [uids[r['source_id']], r['kind'], sharedId(r['key'] as String)],
        {'added': r['added_at']},
      );
    }
    for (final r in db.select('SELECT * FROM progress')) {
      final name = [
        uids[r['source_id']],
        r['kind'],
        sharedId(r['external_id'] as String),
      ];
      put('progress', name, {
        'group': r['group_key'],
        'label': r['label'],
        'parent': r['parent_id'],
        'position': r['position_ms'],
        'duration': r['duration_ms'],
        'updated': r['updated_at'],
      });
      times[syncKey('progress', name)] = r['updated_at'] as int;
    }
    for (final r in db.select('SELECT * FROM watch_events')) {
      put(
        'watch',
        [r['id']],
        {
          'target': r['target'],
          'tmdb': r['tmdb_id'],
          'watched': r['watched'],
          'at': r['at'],
          'device': r['device'],
          'title': r['title'],
        },
      );
    }
    for (final r in db.select('SELECT * FROM tmdb_matches WHERE manual = 1')) {
      put('match', [r['group_key']], {for (final c in _matchColumns) c: r[c]});
    }
    for (final r in db.select('SELECT * FROM library')) {
      put(
        'library',
        [r['kind'], r['tmdb_id']],
        {
          'status': r['status'],
          'title': r['title'],
          'original': r['original_title'],
          'year': r['year'],
          'poster': r['poster'],
          'added': r['added_at'],
        },
      );
    }
    for (final r in db.select('SELECT * FROM tracker_favorites')) {
      put(
        'loved',
        [r['kind'], r['tmdb_id']],
        {'title': r['title'], 'at': r['added_at']},
      );
    }
    for (final r in db.select('SELECT * FROM play_request')) {
      put('play', const [], {
        'kind': r['kind'],
        'tmdb': r['tmdb_id'],
        'season': r['season'],
        'episode': r['episode'],
        'title': r['title'],
        'at': r['at'],
      });
    }
    for (final r in db.select('SELECT * FROM ratings')) {
      put(
        'rating',
        [r['kind'], r['tmdb_id']],
        {'rating': r['rating'], 'at': r['rated_at']},
      );
    }
    // « Disponible dans ta playlist »: computed for this device's sources,
    // passed on as received for the others.
    for (final r in db.select('SELECT id, uid, name FROM sources')) {
      for (final MapEntry(key: (kind, id), :value) in libraryAvailability(
        r['id'] as int,
      ).entries) {
        put(
          'available',
          [r['uid'], kind.name, id],
          {'name': r['name'], 'langs': value},
        );
      }
    }
    for (final r in db.select('SELECT * FROM availability')) {
      if (uids.containsValue(r['source_uid'])) continue;
      put(
        'available',
        [r['source_uid'], r['kind'], r['tmdb_id']],
        {'name': r['name'], 'langs': jsonDecode(r['languages'] as String)},
      );
    }
    for (final r in db.select('SELECT * FROM settings')) {
      final key = r['key'] as String;
      if (sharedSettings.contains(key)) {
        put('setting', [key], {'value': r['value']});
      } else if (key.startsWith(introEndPrefix)) {
        put(
          'intro',
          [key.substring(introEndPrefix.length)],
          {'end': r['value']},
        );
      } else if (TrackPreferences.parseKey(key) case (final id, final group)
          when uids.containsKey(id)) {
        if (TrackPreference.fromJson(r['value'] as String?) case final p?) {
          put('tracks', [uids[id], group], p.toJson());
        }
      }
    }
    return (values: values, times: times);
  }

  /// Whether this device can hold the element of [key]: those of a source
  /// it does not have wait for it, and those of a newer version stay in
  /// the file for the devices that know them (held here, they would look
  /// deleted and be deleted everywhere).
  bool syncInScope(String key, [Set<String>? sourceUids]) {
    final uids = sourceUids ?? _sourceUids().values.toSet();
    final (family, name) = parseSyncKey(key);
    return switch (family) {
      'category' ||
      'item' ||
      'favorite' ||
      'tracks' ||
      'progress' => uids.contains(name[0]),
      'member' => uids.contains(name[1]),
      'source' ||
      'group' ||
      'watch' ||
      'match' ||
      'loved' ||
      'rating' ||
      'play' ||
      'library' ||
      'available' ||
      'intro' ||
      'setting' => true,
      _ => false,
    };
  }

  /// Makes the changes decided by a merge. Returns how many were made.
  int applySync(Map<String, String?> changes) {
    if (changes.isEmpty) return 0;
    final ids = {for (final e in _sourceUids().entries) e.value: e.key};
    final ordered = changes.entries.toList()
      ..sort((a, b) => _order(a.key).compareTo(_order(b.key)));
    final addresses = _addressesOf({
      for (final key in changes.keys) ?_hashedIdOf(key),
    });
    var made = 0;
    db.execute('BEGIN');
    try {
      for (final MapEntry(:key, :value) in ordered) {
        final (family, name) = parseSyncKey(key);
        // Not in the playlist of this device (yet): kept under its hash,
        // see [adoptSharedIds].
        if (addresses[_hashedIdOf(key)] case final address?) {
          name[_entryIndex(family)!] = address;
        }
        final v = value == null
            ? null
            : jsonDecode(value) as Map<String, Object?>;
        if (_apply(family, name, v, ids)) made++;
      }
      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    }
    return made;
  }

  bool _apply(
    String family,
    List<Object?> name,
    Map<String, Object?>? v,
    Map<String, int> ids,
  ) {
    int? source(Object? uid) => ids[uid];
    switch (family) {
      case 'source':
        // Only its name: the address goes with the credentials, which stay
        // on each device, and a source is never removed from elsewhere.
        final id = source(name[0]);
        if (id == null || v == null) return false;
        db.execute('UPDATE sources SET name = ? WHERE id = ?', [v['name'], id]);
      case 'category' || 'item':
        final id = source(name[0]);
        if (id == null) return false;
        final table = family == 'category' ? 'category_edits' : 'item_edits';
        final key = [id, name[1], name[2]];
        if (v == null) {
          db.execute(
            'DELETE FROM $table WHERE source_id = ? AND kind = ? '
            'AND external_id = ?',
            key,
          );
        } else {
          final epg = family == 'item';
          db.execute(
            'INSERT OR REPLACE INTO $table (source_id, kind, external_id, '
            'name, hidden, position${epg ? ', epg_id' : ''}) '
            'VALUES (?, ?, ?, ?, ?, ?${epg ? ', ?' : ''})',
            [
              ...key,
              v['name'],
              v['hidden'] ?? 0,
              v['position'],
              if (epg) v['epg'],
            ],
          );
        }
      case 'group':
        if (v == null) {
          db.execute('DELETE FROM custom_groups WHERE uid = ?', [name[0]]);
        } else {
          db.execute(
            'INSERT INTO custom_groups (kind, name, position, created_at, uid) '
            'VALUES (?, ?, ?, ?, ?) ON CONFLICT (uid) DO UPDATE SET '
            'kind = excluded.kind, name = excluded.name, '
            'position = excluded.position',
            [
              v['kind'],
              v['name'],
              v['position'],
              DateTime.now().millisecondsSinceEpoch,
              name[0],
            ],
          );
        }
      case 'member':
        final id = source(name[1]);
        final group = db.select('SELECT id FROM custom_groups WHERE uid = ?', [
          name[0],
        ]);
        if (id == null || group.isEmpty) return false;
        final key = [group.first['id'], id, name[2], name[3]];
        if (v == null) {
          db.execute(
            'DELETE FROM custom_group_items WHERE group_id = ? '
            'AND source_id = ? AND kind = ? AND external_id = ?',
            key,
          );
        } else {
          db.execute(
            'INSERT OR REPLACE INTO custom_group_items '
            '(group_id, source_id, kind, external_id, position) '
            'VALUES (?, ?, ?, ?, ?)',
            [...key, v['position']],
          );
        }
      case 'favorite':
        final id = source(name[0]);
        if (id == null) return false;
        final key = [id, name[1], name[2]];
        if (v == null) {
          db.execute(
            'DELETE FROM favorites WHERE source_id = ? AND kind = ? '
            'AND key = ?',
            key,
          );
        } else {
          db.execute(
            'INSERT OR REPLACE INTO favorites (source_id, kind, key, '
            'added_at) VALUES (?, ?, ?, ?)',
            [...key, v['added']],
          );
        }
      case 'progress':
        final id = source(name[0]);
        if (id == null) return false;
        final key = [id, name[1], name[2]];
        if (v == null) {
          db.execute(
            'DELETE FROM progress WHERE source_id = ? AND kind = ? '
            'AND external_id = ?',
            key,
          );
        } else {
          db.execute(
            'INSERT OR REPLACE INTO progress (source_id, kind, external_id, '
            'group_key, label, parent_id, position_ms, duration_ms, '
            'updated_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)',
            [
              ...key,
              v['group'],
              v['label'],
              v['parent'],
              v['position'],
              v['duration'],
              v['updated'],
            ],
          );
        }
      case 'watch':
        if (v == null) {
          db.execute('DELETE FROM watch_events WHERE id = ?', [name[0]]);
        } else {
          db.execute(
            'INSERT OR REPLACE INTO watch_events '
            '(id, target, tmdb_id, watched, at, device, title) '
            'VALUES (?, ?, ?, ?, ?, ?, ?)',
            [
              name[0],
              v['target'],
              v['tmdb'],
              v['watched'],
              v['at'],
              v['device'],
              v['title'],
            ],
          );
        }
      case 'match':
        if (v == null) {
          db.execute(
            'DELETE FROM tmdb_matches WHERE group_key = ? AND manual = 1',
            [name[0]],
          );
        } else {
          db.execute(
            'INSERT OR REPLACE INTO tmdb_matches (group_key, '
            '${_matchColumns.join(', ')}, manual) '
            'VALUES (?, ${List.filled(_matchColumns.length, '?').join(', ')},'
            ' 1)',
            [name[0], for (final c in _matchColumns) v[c]],
          );
        }
      case 'play':
        db.execute('DELETE FROM play_request');
        if (v != null) {
          db.execute(
            'INSERT INTO play_request '
            '(kind, tmdb_id, season, episode, title, at) '
            'VALUES (?, ?, ?, ?, ?, ?)',
            [
              v['kind'],
              v['tmdb'],
              v['season'],
              v['episode'],
              v['title'],
              v['at'],
            ],
          );
        }
      case 'rating':
        if (v == null) {
          db.execute('DELETE FROM ratings WHERE kind = ? AND tmdb_id = ?', [
            name[0],
            name[1],
          ]);
        } else {
          db.execute(
            'INSERT OR REPLACE INTO ratings (kind, tmdb_id, rating, rated_at) '
            'VALUES (?, ?, ?, ?)',
            [name[0], name[1], v['rating'], v['at']],
          );
        }
      case 'loved':
        if (v == null) {
          db.execute(
            'DELETE FROM tracker_favorites WHERE kind = ? AND tmdb_id = ?',
            [name[0], name[1]],
          );
        } else {
          db.execute(
            'INSERT OR REPLACE INTO tracker_favorites (kind, tmdb_id, title, '
            'added_at) VALUES (?, ?, ?, ?)',
            [name[0], name[1], v['title'], v['at']],
          );
        }
      case 'library':
        if (v == null) {
          db.execute('DELETE FROM library WHERE kind = ? AND tmdb_id = ?', [
            name[0],
            name[1],
          ]);
        } else {
          db.execute(
            'INSERT OR REPLACE INTO library (kind, tmdb_id, status, title, '
            'original_title, year, poster, added_at) '
            'VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
            [
              name[0],
              name[1],
              v['status'],
              v['title'],
              v['original'],
              v['year'],
              v['poster'],
              v['added'],
            ],
          );
        }
      case 'available':
        // A source of this device: its own index wins.
        if (source(name[0]) != null) return false;
        if (v == null) {
          db.execute(
            'DELETE FROM availability WHERE source_uid = ? AND kind = ? '
            'AND tmdb_id = ?',
            name,
          );
        } else {
          db.execute(
            'INSERT OR REPLACE INTO availability (source_uid, kind, '
            'tmdb_id, name, languages) VALUES (?, ?, ?, ?, ?)',
            [...name, v['name'], jsonEncode(v['langs'] ?? const [])],
          );
        }
      case 'tracks':
        final id = source(name[0]);
        if (id == null) return false;
        saveTrackPreference(
          id,
          name[1] as String,
          v == null
              ? null
              : TrackPreference(
                  audio: v['audio'] as String?,
                  subtitle: v['subtitle'] as String?,
                ),
        );
      case 'intro':
        setSetting('$introEndPrefix${name[0]}', v?['end'] as String?);
      case 'setting':
        final key = name[0] as String;
        if (!sharedSettings.contains(key)) return false;
        if (v == null) {
          db.execute('DELETE FROM settings WHERE key = ?', [key]);
        } else {
          db.execute('INSERT OR REPLACE INTO settings VALUES (?, ?)', [
            key,
            v['value'],
          ]);
        }
      default:
        return false; // From a newer version: kept in the file, not used.
    }
    return true;
  }

  /// The addresses [hashes] stand for, among the M3U entries known here.
  Map<String, String> _addressesOf(Set<String> hashes) {
    final found = <String, String>{};
    for (final (table, column) in [..._entryTables, ('items', 'external_id')]) {
      if (found.length == hashes.length) break;
      final select = db.prepare(
        'SELECT $column FROM $table WHERE source_id IN '
        '(SELECT id FROM sources WHERE kind = ?)',
      );
      try {
        final rows = select.selectCursor([SourceKind.m3u.name]);
        while (found.length < hashes.length && rows.moveNext()) {
          final id = rows.current.columnAt(0) as String;
          final hash = sharedId(id);
          if (hash != id && hashes.contains(hash)) found[hash] = id;
        }
      } finally {
        select.close();
      }
    }
    return found;
  }

  /// Gives their address to the elements received before the playlist of
  /// [sourceId] was read here. What was changed here meanwhile stays.
  void adoptSharedIds(int sourceId) {
    final hashes = {
      for (final (table, column) in _entryTables)
        for (final r in db.select(
          'SELECT $column FROM $table WHERE source_id = ?',
          [sourceId],
        ))
          if (r.columnAt(0) case final String id when isHashedId(id)) id,
    };
    _addressesOf(hashes).forEach((hash, address) {
      for (final (table, column) in _entryTables) {
        db.execute(
          'UPDATE OR IGNORE $table SET $column = ? '
          'WHERE source_id = ? AND $column = ?',
          [address, sourceId, hash],
        );
        db.execute('DELETE FROM $table WHERE source_id = ? AND $column = ?', [
          sourceId,
          hash,
        ]);
      }
    });
  }

  /// The state agreed at the last synchronisation.
  Map<String, SyncEntry> syncBase() => {
    for (final r in db.select('SELECT * FROM sync_base'))
      r['key'] as String: SyncEntry(r['value'] as String?, r['at'] as int),
  };

  void saveSyncBase(Map<String, SyncEntry> base) {
    final insert = db.prepare(
      'INSERT INTO sync_base (key, value, at) VALUES (?, ?, ?)',
    );
    db.execute('BEGIN');
    try {
      db.execute('DELETE FROM sync_base');
      base.forEach((k, e) => insert.execute([k, e.value, e.at]));
      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    } finally {
      insert.close();
    }
  }

  /// Sources of the other devices that are not on this one.
  List<PendingSource> pendingSources() {
    final here = _sourceUids().values.toSet();
    return [
      for (final MapEntry(:key, value: e) in syncBase().entries)
        if (key.startsWith('source:') && !e.deleted)
          if (parseSyncKey(key).$2.first case final String uid
              when !here.contains(uid))
            _pending(uid, jsonDecode(e.value!) as Map<String, Object?>),
    ]..sort((a, b) => a.name.compareTo(b.name));
  }

  PendingSource _pending(String uid, Map<String, Object?> v) => PendingSource(
    uid: uid,
    kind: SourceKind.values.byName(v['kind'] as String),
    name: v['name'] as String,
    server: v['server'] as String?,
  );

  Map<int, String> _sourceUids() => {
    for (final r in db.select('SELECT id, uid FROM sources'))
      r['id'] as int: r['uid'] as String,
  };
}

/// Where the elements naming an entry of a source are, and by which column.
const _entryTables = [
  ('item_edits', 'external_id'),
  ('custom_group_items', 'external_id'),
  ('favorites', 'key'),
  ('progress', 'external_id'),
];

/// Where the id of the entry is, in the name of an element of [family].
int? _entryIndex(String family) => switch (family) {
  'item' || 'favorite' || 'progress' => 2,
  'member' => 3,
  _ => null,
};

/// Whether the element of [key] is about an M3U entry.
bool namesHashedId(String key) => _hashedIdOf(key) != null;

String? _hashedIdOf(String key) {
  final (family, name) = parseSyncKey(key);
  final index = _entryIndex(family);
  final id = index == null ? null : name[index];
  return id is String && isHashedId(id) ? id : null;
}

/// [entries] without the addresses that the versions up to 0.34.2 put in
/// their keys. Of an element under both names, the latest change is kept.
Map<String, SyncEntry> withoutAddresses(Map<String, SyncEntry> entries) {
  final clean = <String, SyncEntry>{};
  for (final MapEntry(:key, value: entry) in entries.entries) {
    var shared = key;
    if (key.contains('://')) {
      final (family, name) = parseSyncKey(key);
      if (_entryIndex(family) case final i?) {
        name[i] = sharedId(name[i] as String);
        shared = syncKey(family, name);
      }
    }
    final other = clean[shared];
    if (other == null || entry.at > other.at) clean[shared] = entry;
  }
  return clean;
}

const _matchColumns = [
  'tmdb_id',
  'title',
  'original_title',
  'year',
  'poster',
  'backdrop',
  'overview',
  'rating',
  'checked_at',
  'original_language',
  'english_title',
];

/// Groups before their members; deletions and additions in any order
/// otherwise.
int _order(String key) => key.startsWith('group:')
    ? 0
    : key.startsWith('member:')
    ? 2
    : 1;

String syncKey(String family, List<Object?> name) =>
    '$family:${jsonEncode(name)}';

(String, List<Object?>) parseSyncKey(String key) {
  final colon = key.indexOf(':');
  return (
    key.substring(0, colon),
    jsonDecode(key.substring(colon + 1)) as List<Object?>,
  );
}
