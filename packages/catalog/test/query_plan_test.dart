import 'package:btf_catalog/btf_catalog.dart';
import 'package:test/test.dart';

/// Queries run while the screen draws: they must use an index, a full scan
/// of a large playlist freezes a TV box.
void main() {
  late CatalogStore store;
  late int source;

  setUp(() {
    store = CatalogStore.inMemory();
    source = store.addSource(kind: SourceKind.m3u, name: 'T', url: 'x');
  });
  tearDown(() => store.close());

  String plan(String sql, List<Object?> args) => [
    for (final r in store.db.select('EXPLAIN QUERY PLAN $sql', args))
      r['detail'] as String,
  ].join(' | ');

  test('the other copies of a channel are found through an index', () {
    expect(
      plan(
        "SELECT external_id FROM items WHERE source_id = ? AND kind = 'live' "
        'AND lower(epg_id) = ? ORDER BY position LIMIT ?',
        [source, 'tf1.fr', 4],
      ),
      contains('USING INDEX items_epg'),
    );
  });

  test('a source counts its channels, films and series in one go', () {
    expect(store.countsByKind(source), {
      for (final k in ContentKind.values) k: 0,
    });
    expect(store.hasItems(source, ContentKind.live), isFalse);
  });
}
