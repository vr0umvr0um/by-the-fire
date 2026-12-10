import 'dart:convert';

import '../store/catalog_browse.dart';
import '../store/catalog_edits.dart' show Undo;
import '../store/catalog_store.dart';
import 'watch_journal.dart';

/// The last channels watched, on this device only (not synchronised): the
/// « Récentes » category, and the channel the app can open at start.
extension RecentChannels on CatalogStore {
  static const keep = 20;

  static String _key(int sourceId) => 'live.recent.$sourceId';

  /// External ids, the latest first.
  List<String> recentChannelIds(int sourceId) {
    final raw = setting(_key(sourceId));
    if (raw == null) return const [];
    try {
      return (jsonDecode(raw) as List).cast<String>();
    } on Object {
      return const [];
    }
  }

  void recordChannel(int sourceId, String externalId) {
    final ids = [
      externalId,
      ...recentChannelIds(sourceId).where((id) => id != externalId),
    ].take(keep).toList();
    setSetting(_key(sourceId), jsonEncode(ids));
  }

  /// Takes a channel out of the recent ones; the undo puts it back in place.
  Undo forgetChannel(int sourceId, String externalId) {
    final before = setting(_key(sourceId));
    setSetting(
      _key(sourceId),
      jsonEncode([
        for (final id in recentChannelIds(sourceId))
          if (id != externalId) id,
      ]),
    );
    return () => setSetting(_key(sourceId), before);
  }

  /// Forgets the recent channels of every source.
  void forgetAllChannels() {
    for (final r in db.select('SELECT id FROM sources')) {
      setSetting(_key(r['id'] as int), null);
    }
  }

  /// The channels still in the playlist (and not hidden), latest first.
  List<CatalogItem> recentChannels(int sourceId) {
    final ids = recentChannelIds(sourceId);
    if (ids.isEmpty) return const [];
    final byId = {
      for (final r in db.select(
        '$itemSelect WHERE i.source_id = ? AND i.kind = ? '
        'AND i.external_id IN (${List.filled(ids.length, '?').join(',')}) '
        'AND $visibleItem',
        [sourceId, 'live', ...ids],
      ))
        r['external_id'] as String: CatalogItem.fromRow(r),
    };
    return [for (final id in ids) ?byId[id]];
  }
}
