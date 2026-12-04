import 'dart:io';

import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_tv/src/data/import_runner.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final xtream = XtreamCredentials(
    server: 'http://host.tv:8080',
    username: 'me',
    password: 'p@ss word',
  );

  test('the Xtream password is hidden, raw or URL-encoded', () {
    final url = xtream.streamUrl(ContentKind.live, '42').toString();
    final api =
        'http://host.tv:8080/player_api.php?username=me&password=p%40ss+word';
    final error = HttpException('Connection closed', uri: Uri.parse(api));
    for (final text in [url, api, '$error', 'login p@ss word']) {
      final clean = redactSecrets(text, xtream: xtream);
      expect(clean, isNot(contains('p@ss')), reason: text);
      expect(clean, isNot(contains('p%40ss')), reason: text);
      expect(clean, contains('***'));
    }
  });

  test('an M3U link is hidden, and so is any password= in a URL', () {
    const link = 'http://host.tv/get.php?username=u&password=s3cret&type=m3u';
    expect(redactSecrets('Failed: $link', m3uLocation: link), 'Failed: ***');
    expect(
      redactSecrets('GET http://other/get.php?password=abc&type=m3u'),
      'GET http://other/get.php?password=***&type=m3u',
    );
  });

  test('text without secrets is unchanged', () {
    expect(
      redactSecrets('live: 1200 (new 3)', xtream: xtream),
      'live: 1200 (new 3)',
    );
  });
}
