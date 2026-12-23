import 'dart:io';

import 'package:btf_catalog/btf_catalog.dart';
import 'package:test/test.dart';

void main() {
  test('the User-Agent and Referer of a source go with its requests', () async {
    final store = CatalogStore.inMemory();
    addTearDown(store.close);
    final id = store.addSource(kind: SourceKind.m3u, name: 'T', url: 'x');
    final seen = <String, (String?, String?)>{};
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((r) {
      seen[r.uri.path] = (
        r.headers.value(HttpHeaders.userAgentHeader),
        r.headers.value('referer'),
      );
      r.response.write(switch (r.uri.path) {
        '/list.m3u' => '#EXTM3U\n#EXTINF:-1 tvg-id="a",A\nhttp://x/live/1.ts\n',
        _ => '<?xml version="1.0"?><tv></tv>',
      });
      r.response.close();
    });
    final base = 'http://127.0.0.1:${server.port}';

    expect(store.sourceHeaders(id), {'User-Agent': defaultUserAgent});
    store.setSourceHeaders(id, userAgent: 'VLC/3.0', referer: 'http://r/');
    expect(store.sourceUserAgent(id), 'VLC/3.0');
    expect(store.sourceReferer(id), 'http://r/');

    await M3uImporter(
      store: store,
      sourceId: id,
      location: '$base/list.m3u',
    ).run();
    await XmltvImporter(
      store: store,
      sourceId: id,
      location: '$base/guide.xml',
    ).run();
    await m3uGuideUrl('$base/list.m3u', headers: store.sourceHeaders(id));
    expect(seen['/list.m3u'], ('VLC/3.0', 'http://r/'));
    expect(seen['/guide.xml'], ('VLC/3.0', 'http://r/'));

    store.setSourceHeaders(id, userAgent: ' ', referer: null);
    expect(store.sourceHeaders(id), {'User-Agent': defaultUserAgent});
  });

  test('every request of a source goes through its proxy', () async {
    final store = CatalogStore.inMemory();
    addTearDown(store.close);
    final id = store.addSource(kind: SourceKind.m3u, name: 'T', url: 'x');
    final asked = <String>[];
    // Names nobody knows: only a proxy can answer.
    final proxy = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => proxy.close(force: true));
    proxy.listen((r) {
      asked.add('${r.requestedUri.host}${r.uri.path}');
      r.response.write(switch (r.uri.path) {
        '/list.m3u' =>
          '#EXTM3U url-tvg="http://g/x"\n#EXTINF:-1,A\nhttp://x/live/1.ts\n',
        '/player_api.php' => '{"user_info":{"auth":1}}',
        _ => '<?xml version="1.0"?><tv></tv>',
      });
      r.response.close();
    });
    store.setSourceProxy(id, '127.0.0.1:${proxy.port}');

    await M3uImporter(
      store: store,
      sourceId: id,
      location: 'http://liste.invalid/list.m3u',
    ).run();
    await XmltvImporter(
      store: store,
      sourceId: id,
      location: 'http://guide.invalid/guide.xml',
    ).run();
    expect(
      await m3uGuideUrl(
        'http://entete.invalid/list.m3u',
        proxy: store.sourceProxy(id),
      ),
      'http://g/x',
    );
    final client = XtreamClient(
      XtreamCredentials(
        server: 'http://xtream.invalid:8080',
        username: 'u',
        password: 'p',
      ),
      retries: 0,
      proxy: store.sourceProxy(id),
    );
    addTearDown(client.close);
    await client.accountInfo();
    expect(asked, [
      'liste.invalid/list.m3u',
      'guide.invalid/guide.xml',
      'entete.invalid/list.m3u',
      'xtream.invalid/player_api.php',
    ]);

    // A proxy that is down: an error, never a direct request.
    final direct = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => direct.close(force: true));
    var reached = false;
    direct.listen((r) {
      reached = true;
      r.response.close();
    });
    await proxy.close(force: true);
    await expectLater(
      M3uImporter(
        store: store,
        sourceId: id,
        location: 'http://127.0.0.1:${direct.port}/list.m3u',
      ).run(),
      throwsA(isA<IOException>()),
    );
    expect(reached, isFalse);
  });

  test('a proxy as typed', () {
    expect(parseProxy(null), isNull);
    expect(parseProxy('  '), isNull);
    expect(parseProxy(' 192.168.1.20:8080 '), '192.168.1.20:8080');
    expect(parseProxy('http://proxy.test:80/'), 'proxy.test:80');
    expect(parseProxy('[::1]:3128'), '[::1]:3128');
    for (final wrong in [
      'proxy.test',
      'socks5://proxy.test:1080',
      'moi:secret@proxy.test:8080',
      'mon proxy:80a',
    ]) {
      expect(() => parseProxy(wrong), throwsFormatException, reason: wrong);
    }
  });

  test('live channels in HLS rather than MPEG-TS, per source', () {
    final store = CatalogStore.inMemory();
    addTearDown(store.close);
    final id = store.addSource(kind: SourceKind.xtream, name: 'X', url: 'x');
    expect(store.sourceLiveHls(id), isFalse);
    store.setSourceLiveHls(id, true);
    expect(store.sourceLiveHls(id), isTrue);
    store.setSourceLiveHls(id, false);
    expect(store.sourceLiveHls(id), isFalse);
  });
}
