import 'dart:io';

import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_tv/src/data/downloads.dart';
import 'package:btf_tv/src/data/providers.dart';
import 'package:btf_tv/src/ui/downloads_screen.dart';
import 'package:btf_tv/src/ui/vod_player_screen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

const entry = VodEntry(
  sourceId: 3,
  kind: ContentKind.episode,
  externalId: '12345',
  groupKey: 'tv:1396',
  title: 'Breaking Bad',
  subtitle: 'S01E02 · Le choix',
  container: 'mkv',
  parentId: '77',
  watch: WatchTarget.episode(1396, 1, 2),
);

void main() {
  late Directory dir;
  late HttpServer server;
  late CatalogStore store;
  var wifi = true;
  final video = List<int>.generate(200000, (i) => i % 251);
  var ranges = <String?>[];

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('btf_dl');
    ranges = [];
    wifi = true;
    store = CatalogStore.inMemory();
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      final range = request.headers.value(HttpHeaders.rangeHeader);
      ranges.add(range);
      final from = range == null
          ? 0
          : int.parse(RegExp(r'bytes=(\d+)-').firstMatch(range)!.group(1)!);
      final response = request.response;
      if (from > 0) response.statusCode = HttpStatus.partialContent;
      response.contentLength = video.length - from;
      response.add(video.sublist(from));
      await response.close();
    });
  });

  tearDown(() async {
    await server.close(force: true);
    store.close();
    await dir.delete(recursive: true);
  });

  ProviderContainer container() {
    final c = ProviderContainer(
      overrides: [
        catalogStoreProvider.overrideWithValue(store),
        onWifiProvider.overrideWithValue(() async => wifi),
        downloadRetryProvider.overrideWithValue(
          const Duration(milliseconds: 50),
        ),
        downloadsDirProvider.overrideWith((ref) async => dir),
        downloadUrlProvider.overrideWithValue(
          (e) async => Uri.parse(
            'http://127.0.0.1:${server.port}/series/user/secret/${e.externalId}.mkv',
          ),
        ),
      ],
    );
    addTearDown(c.dispose);
    c.listen(downloadsProvider, (_, _) {});
    return c;
  }

  Future<Download> settled(ProviderContainer c) async {
    for (var i = 0; i < 100; i++) {
      final d = c.read(downloadsProvider)[downloadKey(entry)];
      if (d != null &&
          (d.status == DownloadStatus.done ||
              d.status == DownloadStatus.failed)) {
        return d;
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    fail('the download never ended');
  }

  test('an episode is downloaded, found again, then removed', () async {
    final c = container();
    await c.read(downloadsProvider.notifier).add([entry]);
    final d = await settled(c);
    expect(d.status, DownloadStatus.done);
    expect(await d.file!.readAsBytes(), video);
    expect(downloadLine(d), 'Téléchargé · 0 Mo');
    // The address, credentials included, is never written down.
    final described = await File('${dir.path}/${downloadKey(entry)}.json')
        .readAsString();
    expect(described, isNot(contains('secret')));
    expect(described, isNot(contains('127.0.0.1')));

    // At the next launch.
    final again = container();
    final found = await settled(again);
    expect(found.status, DownloadStatus.done);
    expect(found.entry.subtitle, 'S01E02 · Le choix');
    expect(found.entry.watch, const WatchTarget.episode(1396, 1, 2));
    expect(again.read(downloadsProvider.notifier).fileOf(entry), isNotNull);

    await again.read(downloadsProvider.notifier).remove(entry);
    expect(again.read(downloadsProvider), isEmpty);
    expect(dir.listSync(), isEmpty);
  });

  test('a download stopped midway goes on from where it was', () async {
    await File('${dir.path}/${downloadKey(entry)}.part')
        .writeAsBytes(video.sublist(0, 50000));
    final c = container();
    await c.read(downloadsProvider.notifier).add([entry]);
    final d = await settled(c);
    expect(ranges, ['bytes=50000-']);
    expect(await d.file!.readAsBytes(), video);
  });

  test('without Wi-Fi a download waits, then starts on its own', () async {
    wifi = false;
    final c = container();
    await c.read(downloadsProvider.notifier).add([entry]);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    final waiting = c.read(downloadsProvider)[downloadKey(entry)]!;
    expect(waiting.status, DownloadStatus.waiting);
    expect(downloadLine(waiting), 'En attente du Wi-Fi');
    expect(ranges, isEmpty);

    wifi = true;
    expect((await settled(c)).status, DownloadStatus.done);
  });

  test('mobile data are used when the setting allows them', () async {
    wifi = false;
    store.setSetting(downloadWifiKey, 'false');
    final c = container();
    await c.read(downloadsProvider.notifier).add([entry]);
    expect((await settled(c)).status, DownloadStatus.done);
  });

  test('sizes', () {
    expect(formatBytes(350 * 1024 * 1024), '350 Mo');
    expect(formatBytes(1288490189), '1,2 Go');
  });
}
