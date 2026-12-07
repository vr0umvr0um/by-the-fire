import 'package:sqlite3/sqlite3.dart';

import '../model.dart';
import '../tmdb/tmdb_client.dart';
import 'catalog_browse.dart';
import 'catalog_store.dart';

/// Puts back what an edit changed.
typedef Undo = void Function();

/// A personal category (« Sport », « Enfants »…). It can hold entries from
/// several sources.
class CustomGroup {
  const CustomGroup({
    required this.id,
    required this.kind,
    required this.name,
    required this.itemCount,
  });

  final int id;
  final ContentKind kind;
  final String name;
  final int itemCount;
}

/// The personal layer over the provider's playlist: renamed, hidden and
/// moved categories and entries, custom groups and manual TMDB matches.
/// Every edit returns an [Undo].
extension CatalogEdits on CatalogStore {
  // --- Categories ----------------------------------------------------------

  /// Renames a category; a null or empty [name] restores the provider's.
  Undo renameCategory(
    int sourceId,
    ContentKind kind,
    String externalId,
    String? name,
  ) {
    final key = [sourceId, kind.name, externalId];
    final undo = _keep('category_edits', _editKey, [key]);
    _upsertEdit('category_edits', key, {'name': _clean(name)});
    return undo;
  }

  Undo setCategoryHidden(
    int sourceId,
    ContentKind kind,
    String externalId,
    bool hidden,
  ) {
    final key = [sourceId, kind.name, externalId];
    final undo = _keep('category_edits', _editKey, [key]);
    _upsertEdit('category_edits', key, {'hidden': hidden ? 1 : 0});
    return undo;
  }

  /// Moves a category one step up (`-1`) or down (`1`) among all the
  /// categories of its kind, hidden ones included.
  Undo moveCategory(
    int sourceId,
    ContentKind kind,
    String externalId,
    int delta,
  ) {
    final list = categories(sourceId, kind, includeHidden: true);
    final from = list.indexWhere((c) => c.externalId == externalId);
    final to = from + delta;
    if (from < 0 || to < 0 || to >= list.length) return () {};
    final keys = [
      for (final c in list) [sourceId, kind.name, c.externalId],
    ];
    final undo = _keep('category_edits', _editKey, keys);
    final order = [...list]..removeAt(from);
    order.insert(to, list[from]);
    _transaction(() {
      for (final (i, c) in order.indexed) {
        _upsertEdit(
          'category_edits',
          [sourceId, kind.name, c.externalId],
          {'position': i},
        );
      }
    });
    return undo;
  }

  /// Puts a category first among those of its kind.
  Undo moveCategoryToTop(int sourceId, ContentKind kind, String externalId) {
    final from = categories(
      sourceId,
      kind,
      includeHidden: true,
    ).indexWhere((c) => c.externalId == externalId);
    return from <= 0 ? () {} : moveCategory(sourceId, kind, externalId, -from);
  }

  /// Back to the provider's state: name, visibility, order, and the edits
  /// of the category's entries.
  Undo resetCategory(int sourceId, ContentKind kind, String externalId) {
    final items = _itemKeysOf(sourceId, kind, externalId);
    final undoItems = _keep('item_edits', _editKey, items);
    final undoCategory = _keep('category_edits', _editKey, [
      [sourceId, kind.name, externalId],
    ]);
    _transaction(() {
      db.execute(
        'DELETE FROM category_edits '
        'WHERE source_id = ? AND kind = ? AND external_id = ?',
        [sourceId, kind.name, externalId],
      );
      db.execute(
        'DELETE FROM item_edits WHERE source_id = ? AND kind = ? '
        'AND external_id IN (SELECT external_id FROM items '
        'WHERE source_id = ? AND kind = ? AND category_external_id = ?)',
        [sourceId, kind.name, sourceId, kind.name, externalId],
      );
    });
    return () {
      undoCategory();
      undoItems();
    };
  }

  // --- Entries -------------------------------------------------------------

  /// Renames entries (every version of a work, say); a null or empty
  /// [name] restores the provider's title.
  Undo renameItems(List<CatalogItem> items, String? name) {
    final keys = [for (final i in items) _keyOf(i)];
    final undo = _keep('item_edits', _editKey, keys);
    _transaction(() {
      for (final k in keys) {
        _upsertEdit('item_edits', k, {'name': _clean(name)});
      }
    });
    return undo;
  }

  Undo setItemsHidden(List<CatalogItem> items, bool hidden) {
    final keys = [for (final i in items) _keyOf(i)];
    final undo = _keep('item_edits', _editKey, keys);
    _transaction(() {
      for (final k in keys) {
        _upsertEdit('item_edits', k, {'hidden': hidden ? 1 : 0});
      }
    });
    return undo;
  }

  /// Back to the provider's title, visibility and place.
  Undo resetItems(List<CatalogItem> items) {
    final keys = [for (final i in items) _keyOf(i)];
    final undo = _keep('item_edits', _editKey, keys);
    _transaction(() {
      for (final k in keys) {
        db.execute(
          'DELETE FROM item_edits '
          'WHERE source_id = ? AND kind = ? AND external_id = ?',
          k,
        );
      }
    });
    return undo;
  }

  /// Moves an entry one step up (`-1`) or down (`1`) in its category,
  /// hidden entries included.
  Undo moveItem(CatalogItem item, int delta) {
    final neighbour = _neighbour(item, delta);
    if (neighbour == null) return () {};
    final undo = _keep('item_edits', _editKey, [
      _keyOf(item),
      _keyOf(neighbour),
    ]);
    final a = item.position;
    var b = neighbour.position;
    if (a == b) b += delta;
    _transaction(() {
      _upsertEdit('item_edits', _keyOf(item), {'position': b});
      _upsertEdit('item_edits', _keyOf(neighbour), {'position': a});
    });
    return undo;
  }

  /// Puts an entry first in its category.
  Undo moveItemToTop(CatalogItem item) {
    final first = items(
      item.sourceId,
      item.kind,
      categoryId: item.categoryExternalId,
      includeHidden: true,
      limit: 1,
    );
    if (first.isEmpty || first.single.id == item.id) return () {};
    final undo = _keep('item_edits', _editKey, [_keyOf(item)]);
    _upsertEdit('item_edits', _keyOf(item), {
      'position': first.single.position - 1,
    });
    return undo;
  }

  /// Links a channel to a guide channel by hand; null goes back to the
  /// provider's.
  Undo setEpgId(CatalogItem item, String? epgId) {
    final undo = _keep('item_edits', _editKey, [_keyOf(item)]);
    _upsertEdit('item_edits', _keyOf(item), {'epg_id': _clean(epgId)});
    return undo;
  }

  /// Corrects the audio languages found in the entries' names (codes such
  /// as `fr`, or [multiLanguage]); null or empty goes back to the
  /// provider's.
  Undo setItemsAudio(List<CatalogItem> items, Set<String>? audio) {
    final keys = [for (final i in items) _keyOf(i)];
    final undo = _keep('item_edits', _editKey, keys);
    final value = audio == null || audio.isEmpty
        ? null
        : (audio.toList()..sort()).join(',');
    _transaction(() {
      for (final k in keys) {
        _upsertEdit('item_edits', k, {'audio': value});
      }
    });
    return undo;
  }

  /// Entries hidden by hand, and those of hidden categories.
  List<CatalogItem> hiddenItems(
    int sourceId,
    ContentKind kind, {
    int limit = 500,
  }) => [
    for (final r in db.select(
      '$itemSelect WHERE i.source_id = ? AND i.kind = ? AND ie.hidden = 1 '
      'ORDER BY $itemOrder LIMIT ?',
      [sourceId, kind.name, limit],
    ))
      CatalogItem.fromRow(r),
  ];

  int hiddenItemCount(int sourceId, ContentKind kind) =>
      db
              .select(
                'SELECT COUNT(*) FROM item_edits '
                'WHERE source_id = ? AND kind = ? AND hidden = 1',
                [sourceId, kind.name],
              )
              .first
              .columnAt(0)
          as int;

  // --- Custom groups -------------------------------------------------------

  List<CustomGroup> customGroups(ContentKind kind) => [
    for (final r in db.select(
      '''
      SELECT g.id, g.name, (SELECT COUNT(*) FROM custom_group_items gi
        JOIN items i ON i.source_id = gi.source_id AND i.kind = gi.kind
          AND i.external_id = gi.external_id
        WHERE gi.group_id = g.id) AS n
      FROM custom_groups g WHERE g.kind = ? ORDER BY g.position, g.id
      ''',
      [kind.name],
    ))
      CustomGroup(
        id: r['id'] as int,
        kind: kind,
        name: r['name'] as String,
        itemCount: r['n'] as int,
      ),
  ];

  /// Creates a group at the end of the list and returns its id.
  int createGroup(ContentKind kind, String name) {
    final next =
        db
                .select(
                  'SELECT COALESCE(MAX(position), -1) + 1 FROM custom_groups',
                )
                .first
                .columnAt(0)
            as int;
    db.execute(
      'INSERT INTO custom_groups (kind, name, position, created_at, uid) '
      'VALUES (?, ?, ?, ?, ${CatalogStore.newUidSql})',
      [kind.name, name.trim(), next, DateTime.now().millisecondsSinceEpoch],
    );
    return db.lastInsertRowId;
  }

  Undo renameGroup(int groupId, String name) {
    final undo = _keep(
      'custom_groups',
      const ['id'],
      [
        [groupId],
      ],
    );
    db.execute('UPDATE custom_groups SET name = ? WHERE id = ?', [
      name.trim(),
      groupId,
    ]);
    return undo;
  }

  /// Deletes a group (the entries stay in their categories).
  Undo deleteGroup(int groupId) {
    final group = _rows('custom_groups', const ['id'], [groupId]);
    final members = db
        .select('SELECT * FROM custom_group_items WHERE group_id = ?', [
          groupId,
        ])
        .map(_asMap)
        .toList();
    db.execute('DELETE FROM custom_groups WHERE id = ?', [groupId]);
    return () => _transaction(() {
      for (final r in [...group, ...members]) {
        _insert(
          r.containsKey('group_id') ? 'custom_group_items' : 'custom_groups',
          r,
        );
      }
    });
  }

  Undo moveGroup(ContentKind kind, int groupId, int delta) {
    final list = customGroups(kind);
    final from = list.indexWhere((g) => g.id == groupId);
    final to = from + delta;
    if (from < 0 || to < 0 || to >= list.length) return () {};
    final undo = _keep(
      'custom_groups',
      const ['id'],
      [
        for (final g in list) [g.id],
      ],
    );
    final order = [...list]..removeAt(from);
    order.insert(to, list[from]);
    _transaction(() {
      for (final (i, g) in order.indexed) {
        db.execute('UPDATE custom_groups SET position = ? WHERE id = ?', [
          i,
          g.id,
        ]);
      }
    });
    return undo;
  }

  /// Entries of a group, in the group's order. Entries the provider removed
  /// are left out (they come back if it brings them back).
  List<CatalogItem> groupItems(int groupId) => [
    for (final r in db.select(
      '$itemSelect JOIN custom_group_items gi ON gi.source_id = i.source_id '
      'AND gi.kind = i.kind AND gi.external_id = i.external_id '
      'WHERE gi.group_id = ? ORDER BY gi.position',
      [groupId],
    ))
      CatalogItem.fromRow(r),
  ];

  /// Ids of the groups holding [item].
  Set<int> groupsOf(CatalogItem item) => {
    for (final r in db.select(
      'SELECT group_id FROM custom_group_items '
      'WHERE source_id = ? AND kind = ? AND external_id = ?',
      _keyOf(item),
    ))
      r['group_id'] as int,
  };

  /// Adds an entry at the end of a group.
  Undo addToGroup(int groupId, CatalogItem item) {
    final key = [groupId, ..._keyOf(item)];
    final undo = _keep('custom_group_items', _memberKey, [key]);
    db.execute(
      'INSERT OR IGNORE INTO custom_group_items '
      '(group_id, source_id, kind, external_id, position) VALUES '
      '(?, ?, ?, ?, (SELECT COALESCE(MAX(position), -1) + 1 '
      'FROM custom_group_items WHERE group_id = ?))',
      [...key, groupId],
    );
    return undo;
  }

  Undo removeFromGroup(int groupId, CatalogItem item) {
    final key = [groupId, ..._keyOf(item)];
    final undo = _keep('custom_group_items', _memberKey, [key]);
    db.execute(
      'DELETE FROM custom_group_items WHERE group_id = ? AND source_id = ? '
      'AND kind = ? AND external_id = ?',
      key,
    );
    return undo;
  }

  Undo moveInGroup(int groupId, CatalogItem item, int delta) {
    final list = groupItems(groupId);
    final from = list.indexWhere((i) => i.id == item.id);
    final to = from + delta;
    if (from < 0 || to < 0 || to >= list.length) return () {};
    final undo = _keep('custom_group_items', _memberKey, [
      for (final i in list) [groupId, ..._keyOf(i)],
    ]);
    final order = [...list]..removeAt(from);
    order.insert(to, list[from]);
    _transaction(() {
      for (final (p, i) in order.indexed) {
        db.execute(
          'UPDATE custom_group_items SET position = ? WHERE group_id = ? '
          'AND source_id = ? AND kind = ? AND external_id = ?',
          [p, groupId, ..._keyOf(i)],
        );
      }
    });
    return undo;
  }

  // --- TMDB ----------------------------------------------------------------

  /// Sets the TMDB match of works by hand ([match] null: "no TMDB entry").
  /// The automatic matching never changes it afterwards.
  Undo setManualMatch(Iterable<String> groupKeys, TmdbCandidate? match) {
    final keys = [
      for (final k in groupKeys.toSet()) [k],
    ];
    final undo = _keep('tmdb_matches', const ['group_key'], keys);
    final now = DateTime.now().millisecondsSinceEpoch;
    _transaction(() {
      for (final [k] in keys) {
        db.execute(
          'INSERT OR REPLACE INTO tmdb_matches (group_key, tmdb_id, title, '
          'original_title, year, poster, backdrop, overview, rating, '
          'checked_at, original_language, english_title, manual) '
          'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 1)',
          [
            k,
            match?.id,
            match?.title,
            match?.originalTitle,
            match?.year,
            match?.poster,
            match?.backdrop,
            match?.overview,
            match?.rating,
            now,
            match?.originalLanguage,
            match?.englishTitle,
          ],
        );
      }
    });
    return undo;
  }

  /// Forgets manual matches: the automatic matching will look again.
  Undo clearManualMatch(Iterable<String> groupKeys) {
    final keys = [
      for (final k in groupKeys.toSet()) [k],
    ];
    final undo = _keep('tmdb_matches', const ['group_key'], keys);
    _transaction(() {
      for (final k in keys) {
        db.execute(
          'DELETE FROM tmdb_matches WHERE group_key = ? AND manual = 1',
          k,
        );
      }
    });
    return undo;
  }

  bool hasManualMatch(String groupKey) => db.select(
    'SELECT 1 FROM tmdb_matches WHERE group_key = ? AND manual = 1',
    [groupKey],
  ).isNotEmpty;

  // --- Helpers -------------------------------------------------------------

  static const _editKey = ['source_id', 'kind', 'external_id'];
  static const _memberKey = ['group_id', 'source_id', 'kind', 'external_id'];

  static List<Object?> _keyOf(CatalogItem i) => [
    i.sourceId,
    i.kind.name,
    i.externalId,
  ];

  static String? _clean(String? name) {
    final n = name?.trim();
    return n == null || n.isEmpty ? null : n;
  }

  CatalogItem? _neighbour(CatalogItem item, int delta) {
    final up = delta < 0;
    final rows = db.select(
      '$itemSelect WHERE i.source_id = ? AND i.kind = ? '
      'AND i.category_external_id IS ? AND i.id <> ? '
      'AND (COALESCE(ie.position, i.position), i.id) '
      '${up ? '<' : '>'} (?, ?) '
      'ORDER BY COALESCE(ie.position, i.position) ${up ? 'DESC' : 'ASC'}, '
      'i.id ${up ? 'DESC' : 'ASC'} LIMIT 1',
      [
        item.sourceId,
        item.kind.name,
        item.categoryExternalId,
        item.id,
        item.position,
        item.id,
      ],
    );
    return rows.isEmpty ? null : CatalogItem.fromRow(rows.first);
  }

  List<List<Object?>> _itemKeysOf(
    int sourceId,
    ContentKind kind,
    String categoryId,
  ) => [
    for (final r in db.select(
      'SELECT e.external_id FROM item_edits e JOIN items i '
      'ON i.source_id = e.source_id AND i.kind = e.kind '
      'AND i.external_id = e.external_id '
      'WHERE e.source_id = ? AND e.kind = ? AND i.category_external_id = ?',
      [sourceId, kind.name, categoryId],
    ))
      [sourceId, kind.name, r['external_id']],
  ];

  /// Creates the edit row if needed and sets [values]; drops the row once it
  /// no longer changes anything.
  void _upsertEdit(
    String table,
    List<Object?> key,
    Map<String, Object?> values,
  ) {
    db.execute(
      'INSERT OR IGNORE INTO $table (source_id, kind, external_id) '
      'VALUES (?, ?, ?)',
      key,
    );
    for (final e in values.entries) {
      db.execute(
        'UPDATE $table SET ${e.key} = ? '
        'WHERE source_id = ? AND kind = ? AND external_id = ?',
        [e.value, ...key],
      );
    }
    db.execute(
      'DELETE FROM $table WHERE source_id = ? AND kind = ? AND external_id = ? '
      'AND name IS NULL AND hidden = 0 AND position IS NULL'
      '${table == 'item_edits' ? ' AND epg_id IS NULL AND audio IS NULL' : ''}',
      key,
    );
  }

  List<Map<String, Object?>> _rows(
    String table,
    List<String> keyColumns,
    List<Object?> key,
  ) => db
      .select(
        'SELECT * FROM $table WHERE '
        '${keyColumns.map((c) => '$c = ?').join(' AND ')}',
        key,
      )
      .map(_asMap)
      .toList();

  static Map<String, Object?> _asMap(Row r) => {
    for (final c in r.keys) c: r[c],
  };

  void _insert(String table, Map<String, Object?> row) => db.execute(
    'INSERT OR REPLACE INTO $table (${row.keys.join(', ')}) '
    'VALUES (${List.filled(row.length, '?').join(', ')})',
    row.values.toList(),
  );

  /// Saves the rows of [keys] and returns what puts them back as they are.
  Undo _keep(String table, List<String> keyColumns, List<List<Object?>> keys) {
    final saved = [for (final k in keys) (k, _rows(table, keyColumns, k))];
    return () => _transaction(() {
      for (final (key, rows) in saved) {
        db.execute(
          'DELETE FROM $table WHERE '
          '${keyColumns.map((c) => '$c = ?').join(' AND ')}',
          key,
        );
        for (final r in rows) {
          _insert(table, r);
        }
      }
    });
  }

  void _transaction(void Function() body) {
    if (!db.autocommit) return body();
    db.execute('BEGIN');
    try {
      body();
      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    }
  }
}
