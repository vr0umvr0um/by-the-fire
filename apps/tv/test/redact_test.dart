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

  test(
    'the address of the guide is hidden, and so is any password= in a URL',
    () {
      const link = 'http://host.tv/xmltv.php?username=u&password=s3cret';
      expect(redactSecrets('Failed: $link', guideUrl: link), 'Failed: ***');
      expect(
        redactSecrets('GET http://other/xmltv.php?password=abc&next=1'),
        'GET http://other/xmltv.php?password=***&next=1',
      );
    },
  );

  test('the Xtream account is hidden too, in a request or a stream', () {
    for (final text in [
      '${HttpException('Connection closed', uri: Uri.parse('http://host.tv/player_api.php?username=vanessa42&password=x&action=get_vod_streams'))}',
      'http://host.tv:8080/live/vanessa42/x/42.ts',
    ]) {
      expect(redactSecrets(text), isNot(contains('vanessa42')), reason: text);
    }
  });

  test('text without secrets is unchanged', () {
    expect(
      redactSecrets('live: 1200 (new 3)', xtream: xtream),
      'live: 1200 (new 3)',
    );
  });
}
