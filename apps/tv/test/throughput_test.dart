import 'dart:io';

import 'package:btf_tv/src/data/throughput.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late HttpServer server;

  setUp(() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      if (request.uri.path.endsWith('.m3u8')) {
        request.response.headers.contentType = ContentType(
          'application',
          'vnd.apple.mpegurl',
        );
        request.response.write('#EXTM3U\n');
      } else if (request.uri.path == '/missing.ts') {
        request.response.statusCode = 404;
      } else {
        expect(request.headers.value('user-agent'), 'Box');
        for (var i = 0; i < 64; i++) {
          request.response.add(List.filled(16 * 1024, 0));
        }
      }
      await request.response.close();
    });
  });

  tearDown(() => server.close(force: true));

  Uri url(String path) => Uri.parse('http://127.0.0.1:${server.port}$path');

  test('a stream is read and its speed given in Mb/s', () async {
    final result = await measureThroughput(
      url('/live/1.ts'),
      headers: {'User-Agent': 'Box'},
    );
    expect(result!.bytes, 64 * 16 * 1024);
    expect(result.mbps, greaterThan(0));
  });

  test('reading stops at the byte cap', () async {
    final result = await measureThroughput(
      url('/live/1.ts'),
      headers: {'User-Agent': 'Box'},
      maxBytes: 100 * 1024,
    );
    expect(result!.bytes, lessThan(64 * 16 * 1024));
  });

  test('an HLS playlist is not measured', () async {
    expect(await measureThroughput(url('/live/1.m3u8')), isNull);
  });

  test('an HTTP error is thrown', () async {
    expect(
      () => measureThroughput(url('/missing.ts')),
      throwsA(isA<HttpException>()),
    );
  });
}
