import 'dart:convert';
import 'dart:typed_data';

import 'package:btf_catalog/btf_catalog.dart';
import 'package:test/test.dart';

Stream<List<int>> _chunked(String text, int size) async* {
  final bytes = utf8.encode(text);
  for (var i = 0; i < bytes.length; i += size) {
    yield bytes.sublist(i, (i + size).clamp(0, bytes.length));
  }
}

Future<List<Map<String, Object?>>> _split(String text, int size) async => [
  await for (final Uint8List b in splitJsonArrayObjects(_chunked(text, size)))
    (jsonDecode(utf8.decode(b)) as Map).cast<String, Object?>(),
];

void main() {
  group('splitJsonArrayObjects', () {
    const json =
        ' [{"name":"A {tricky} [one]","id":1},'
        '{"name":"Quote \\" and \\\\","nested":{"x":[1,{"y":2}]}},'
        '{"name":"Émile 🇫🇷"}] ';

    for (final size in [1, 2, 3, 7, 64, 100000]) {
      test('chunks of $size bytes', () async {
        final objects = await _split(json, size);
        expect(objects.map((o) => o['name']), [
          'A {tricky} [one]',
          'Quote " and \\',
          'Émile 🇫🇷',
        ]);
        expect(objects[1]['nested'], {
          'x': [
            1,
            {'y': 2},
          ],
        });
      });
    }

    test('empty array', () async {
      expect(await _split('[]', 1), isEmpty);
    });

    test('an object instead of an array is an error', () async {
      expect(
        () => _split('{"user_info":{"auth":0}}', 4),
        throwsA(isA<NotAJsonArrayException>()),
      );
    });

    test('an HTML page is an error', () async {
      expect(
        () => _split('<html>Forbidden</html>', 4),
        throwsA(isA<NotAJsonArrayException>()),
      );
    });
  });

  group('XtreamCredentials', () {
    test('server URL is normalised', () {
      for (final input in [
        'host.tv:8080',
        'http://host.tv:8080/',
        'http://host.tv:8080/player_api.php',
        'http://host.tv:8080/get.php?username=a&password=b',
      ]) {
        expect(
          XtreamCredentials.normalizeServer(input).toString(),
          'http://host.tv:8080',
          reason: input,
        );
      }
    });

    test('read from an M3U link', () {
      final c = XtreamCredentials.fromM3uLink(
        'http://host.tv:8080/get.php?username=me&password=secret&type=m3u_plus',
      )!;
      expect(c.server.toString(), 'http://host.tv:8080');
      expect(c.username, 'me');
      expect(c.password, 'secret');
    });
  });
}
