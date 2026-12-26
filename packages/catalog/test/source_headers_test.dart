import 'dart:io';

import 'package:btf_catalog/btf_catalog.dart';
import 'package:test/test.dart';

void main() {
  test('the User-Agent and Referer of a source go with its requests', () async {
    final store = CatalogStore.inMemory();
    addTearDown(store.close);
    final id = store.addSource(name: 'T', url: 'x');
    final seen = <String, (String?, String?)>{};
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((r) {
      seen[r.uri.path] = (
        r.headers.value(HttpHeaders.userAgentHeader),
        r.headers.value('referer'),
      );
      r.response.write('<?xml version="1.0"?><tv></tv>');
      r.response.close();
    });
    final base = 'http://127.0.0.1:${server.port}';

    expect(store.sourceHeaders(id), {'User-Agent': defaultUserAgent});
    store.setSourceHeaders(id, userAgent: 'VLC/3.0', referer: 'http://r/');
    expect(store.sourceUserAgent(id), 'VLC/3.0');
    expect(store.sourceReferer(id), 'http://r/');

    await XmltvImporter(
      store: store,
      sourceId: id,
      location: '$base/guide.xml',
    ).run();
    expect(seen['/guide.xml'], ('VLC/3.0', 'http://r/'));

    store.setSourceHeaders(id, userAgent: ' ', referer: null);
    expect(store.sourceHeaders(id), {'User-Agent': defaultUserAgent});
  });

  test('live channels in HLS rather than MPEG-TS, per source', () {
    final store = CatalogStore.inMemory();
    addTearDown(store.close);
    final id = store.addSource(name: 'X', url: 'x');
    expect(store.sourceLiveHls(id), isFalse);
    store.setSourceLiveHls(id, true);
    expect(store.sourceLiveHls(id), isTrue);
    store.setSourceLiveHls(id, false);
    expect(store.sourceLiveHls(id), isFalse);
  });
}
