import 'package:btf_catalog/btf_catalog.dart';
import 'package:test/test.dart';

import 'support/fake_xtream.dart';

void main() {
  late FakeXtream server;
  late CatalogStore store;
  late int sourceId;

  setUp(() async {
    server = await FakeXtream.start();
    server.categories['live']!.addAll([
      {'category_id': '1', 'category_name': 'FR | TV'},
      {'category_id': '2', 'category_name': 'EN | NEWS'},
      {'category_id': '3', 'category_name': 'EMPTY'},
    ]);
    for (var i = 0; i < 250; i++) {
      server.streams['live']!.add({
        'name': i < 200 ? 'FR: Chaîne $i HD' : 'EN: News $i',
        'stream_id': i,
        'category_id': i < 200 ? '1' : '2',
        'stream_icon': 'http://logo/$i.png',
      });
    }
    store = CatalogStore.inMemory();
    sourceId = store.addSource(
      kind: SourceKind.xtream,
      name: 'Test',
      url: server.url,
    );
    final client = XtreamClient(
      XtreamCredentials(
        server: server.url,
        username: server.username,
        password: server.password,
      ),
    );
    await XtreamImporter(
      store: store,
      sourceId: sourceId,
      client: client,
      kinds: const [ContentKind.live],
    ).run();
    client.close();
  });

  tearDown(() async {
    store.close();
    await server.close();
  });

  test('categories with counts, empty ones left out', () {
    final cats = store.categories(sourceId, ContentKind.live);
    expect(cats.map((c) => c.name), ['FR | TV', 'EN | NEWS']);
    expect(cats.map((c) => c.itemCount), [200, 50]);
    expect(cats.first.languages, {'fr'});
  });

  test('paged entries in provider order', () {
    expect(store.itemCount(sourceId, ContentKind.live), 250);
    expect(store.itemCount(sourceId, ContentKind.live, categoryId: '2'), 50);
    final page = store.items(
      sourceId,
      ContentKind.live,
      categoryId: '1',
      offset: 100,
      limit: 10,
    );
    expect(page.map((i) => i.title).first, 'Chaîne 100');
    expect(page, hasLength(10));
    expect(page.first.quality, {'HD'});
    expect(page.first.logo, 'http://logo/100.png');
    expect(store.item(page.first.id)!.externalId, '100');
  });
}
