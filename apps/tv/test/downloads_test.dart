import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_tv/src/data/downloads.dart';
import 'package:btf_tv/src/data/following_episode.dart';
import 'package:btf_tv/src/data/providers.dart';
import 'package:btf_tv/src/platform/download_host.dart';
import 'package:btf_tv/src/ui/downloads_screen.dart';
import 'package:btf_tv/src/ui/vod_player_screen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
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

class _Host extends DownloadHost {
  int? free;
  Future<void>? gate;
  final asked = <String?>[];

  @override
  Future<int?> freeSpace(Directory dir) async => free;

  @override
  Future<void> keepGoing(String? title) async {
    asked.add(title);
    await gate;
  }
}

/// Holds the reading of [folder] until [gate] completes.
final class _HeldFolder extends IOOverrides {
  _HeldFolder(this.folder);

  final Directory folder;
  final reached = Completer<void>();
  final gate = Completer<void>();

  @override
  Directory createDirectory(String path) =>
      path == folder.path ? _Held(this) : super.createDirectory(path);
}

class _Held extends Fake implements Directory {
  _Held(this.held);

  final _HeldFolder held;

  @override
  String get path => held.folder.path;

  @override
  Future<bool> exists() async {
    held.reached.complete();
    await held.gate.future;
    return held.folder.exists();
  }

  @override
  Stream<FileSystemEntity> list({
    bool recursive = false,
    bool followLinks = true,
  }) => held.folder.list(recursive: recursive, followLinks: followLinks);
}

void main() {
  late Directory dir;
  late HttpServer server;
  late CatalogStore store;
  var wifi = true;
  var online = true;
  var stalls = false;
  // Connections cut after 50000 bytes, then refused.
  var cuts = 0;
  var refusals = 0;
  var status = HttpStatus.ok;
  late _Host host;
  final video = List<int>.generate(200000, (i) => i % 251);
  var ranges = <String?>[];

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('btf_dl');
    ranges = [];
    wifi = true;
    online = true;
    stalls = false;
    cuts = 0;
    refusals = 0;
    status = HttpStatus.ok;
    host = _Host();
    store = CatalogStore.inMemory();
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      final range = request.headers.value(HttpHeaders.rangeHeader);
      ranges.add(range);
      final from = range == null
          ? 0
          : int.parse(RegExp(r'bytes=(\d+)-').firstMatch(range)!.group(1)!);
      final response = request.response;
      if (cuts == 0 && refusals > 0) {
        refusals--;
        (await response.detachSocket(writeHeaders: false)).destroy();
        return;
      }
      if (status != HttpStatus.ok) {
        response.statusCode = status;
        return response.close();
      }
      if (from > 0) response.statusCode = HttpStatus.partialContent;
      response.contentLength = video.length - from;
      if (cuts > 0) {
        cuts--;
        final socket = await response.detachSocket();
        socket.add(video.sublist(from, from + 50000));
        await socket.flush();
        await socket.close();
        return;
      }
      if (stalls) {
        response.add(video.sublist(from, from + 100000));
        return response.flush();
      }
      response.add(video.sublist(from));
      await response.close();
    });
  });

  tearDown(() async {
    await server.close(force: true);
    store.close();
    await dir.delete(recursive: true);
  });

  const after = VodEntry(
    sourceId: 3,
    kind: ContentKind.episode,
    externalId: '12346',
    groupKey: 'tv:1396',
    title: 'Breaking Bad',
    subtitle: 'S01E03 · La suite',
  );

  ProviderContainer container({List<Override> overrides = const []}) {
    final c = ProviderContainer(
      overrides: [
        catalogStoreProvider.overrideWithValue(store),
        followingEpisodeProvider.overrideWithValue(
          (e) async => online ? after : throw const SocketException('offline'),
        ),
        onWifiProvider.overrideWithValue(() async => wifi),
        downloadHostProvider.overrideWithValue(host),
        downloadRetryProvider.overrideWithValue(
          const Duration(milliseconds: 50),
        ),
        defaultDownloadsDirProvider.overrideWith((ref) async => dir),
        if (overrides.isEmpty)
          downloadUrlProvider.overrideWithValue(
            (e) async => Uri.parse(
              'http://127.0.0.1:${server.port}/series/user/secret/${e.externalId}.mkv',
            ),
          ),
        ...overrides,
      ],
    );
    addTearDown(c.dispose);
    c.listen(downloadsProvider, (_, _) {});
    return c;
  }

  Future<Download> settled(
    ProviderContainer c, [
    VodEntry wanted = entry,
  ]) async {
    for (var i = 0; i < 100; i++) {
      final d = c.read(downloadsProvider)[downloadKey(wanted)];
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

  test('the system is kept going only while something downloads', () async {
    final c = container();
    await c.read(downloadsProvider.notifier).add([entry, after]);
    await settled(c);
    await settled(c, after);
    await pumpEventQueue();
    expect(host.asked.nonNulls, [
      'Breaking Bad · S01E02 · Le choix',
      'Breaking Bad · S01E03 · La suite',
    ]);
    expect(host.asked.last, isNull);
  });

  test('a download that fails says why, and can be resumed', () async {
    final c = container();
    final downloads = c.read(downloadsProvider.notifier);
    Future<String> line() async {
      await downloads.add([entry]);
      return downloadLine(await settled(c));
    }

    status = HttpStatus.forbidden;
    expect(await line(), 'Interrompu : refusé par la source (403)');
    status = HttpStatus.notFound;
    expect(await line(), 'Interrompu : introuvable chez la source');
    status = HttpStatus.ok;

    host.free = 1000;
    expect(await line(), 'Interrompu : il faut 0 Mo, il reste 0 Mo');
    expect(File('${dir.path}/${downloadKey(entry)}.part').existsSync(), false);

    host.free = video.length;
    expect(await line(), startsWith('Téléchargé'));
    expect(c.read(downloadsProvider).values.single.error, isNull);
  });

  test('the folder is only made by a download, even once deleted', () async {
    await dir.delete();
    final c = container();
    await pumpEventQueue();
    expect(dir.existsSync(), isFalse);

    await c.read(downloadsProvider.notifier).add([entry]);
    expect((await settled(c)).status, DownloadStatus.done);

    await dir.delete(recursive: true);
    await c.read(downloadsProvider.notifier).add([after]);
    expect((await settled(c, after)).status, DownloadStatus.done);
  });

  test('the file carries the extension of its video', () async {
    const linked = VodEntry(
      sourceId: 4,
      kind: ContentKind.movie,
      externalId: 'film',
      groupKey: 'movie:1',
      title: 'Film',
      container: 'AVI',
    );
    final c = container();
    await c.read(downloadsProvider.notifier).add([entry, after, linked]);
    expect((await settled(c)).file!.path, endsWith('.mkv'));
    expect((await settled(c, after)).file!.path, endsWith('.mp4'));
    expect((await settled(c, linked)).file!.path, endsWith('.avi'));

    // Still so at the next launch.
    final again = container();
    final found = await settled(again, linked);
    expect(found.file!.path, endsWith('.avi'));
    for (final e in [entry, after, linked]) {
      await again.read(downloadsProvider.notifier).remove(e);
    }
    expect(dir.listSync(), isEmpty);
  });

  test('the file is named after what it holds', () async {
    String name(Download d) => d.file!.uri.pathSegments.last;
    const film = VodEntry(
      sourceId: 3,
      kind: ContentKind.movie,
      externalId: '1',
      groupKey: 'movie:1',
      title: 'Mission: Impossible / Qui ?',
      container: 'mp4',
    );
    const same = VodEntry(
      sourceId: 4,
      kind: ContentKind.movie,
      externalId: '1',
      groupKey: 'movie:1',
      title: 'Mission: Impossible / Qui ?',
      container: 'mp4',
    );
    final c = container();
    await c.read(downloadsProvider.notifier).add([entry, film, same]);
    expect(name(await settled(c)), 'Breaking Bad - S01E02 - Le choix.mkv');
    expect(name(await settled(c, film)), 'Mission Impossible Qui.mp4');
    expect(name(await settled(c, same)), 'Mission Impossible Qui (2).mp4');

    // At the next launch, each finds its own; one goes, the other stays.
    final again = container();
    expect(name(await settled(again, film)), 'Mission Impossible Qui.mp4');
    expect(name(await settled(again, same)), 'Mission Impossible Qui (2).mp4');
    await again.read(downloadsProvider.notifier).remove(film);
    expect(await (await settled(again, same)).file!.exists(), isTrue);
    expect(
      File('${dir.path}/Mission Impossible Qui.mp4').existsSync(),
      isFalse,
    );
  });

  test('the videos can be moved to the folder chosen since', () async {
    final other = await Directory.systemTemp.createTemp('btf_dl_other');
    addTearDown(() => other.delete(recursive: true));
    final c = container();
    final downloads = c.read(downloadsProvider.notifier);
    await downloads.add([entry, after]);
    await settled(c);
    await settled(c, after);
    expect(await downloads.elsewhere(), isEmpty);

    await downloads.useFolder(other);
    final videos = await downloads.elsewhere();
    expect(videos, hasLength(2));
    final done = <int>[];
    expect(await downloads.move(videos, onDone: done.add), isNull);
    expect(done, [1, 2]);
    expect(dir.listSync(), isEmpty);
    expect(other.listSync(), hasLength(4));
    final moved = c.read(downloadsProvider)[downloadKey(entry)]!;
    expect(moved.file!.parent.path, other.path);
    expect(await moved.file!.readAsBytes(), video);

    // At the next launch.
    final found = await settled(container());
    expect(found.file!.path, moved.file!.path);
  });

  test('a video that cannot be moved stays where it was', () async {
    final other = await Directory.systemTemp.createTemp('btf_dl_other');
    addTearDown(() => other.delete(recursive: true));
    final c = container();
    final downloads = c.read(downloadsProvider.notifier);
    await downloads.add([entry]);
    final before = (await settled(c)).file!;
    await downloads.useFolder(other);
    // In the way: neither renamed nor copied there.
    final wall = Directory('${other.path}/${downloadKey(entry)}.video');
    await wall.create();
    await File('${wall.path}/x').create();
    expect(await downloads.move(await downloads.elsewhere()), isNotNull);
    expect(await before.readAsBytes(), video);
    expect(
      c.read(downloadsProvider)[downloadKey(entry)]!.file!.path,
      before.path,
    );
    expect(other.listSync().whereType<File>(), isEmpty);
  });

  test(
    'from one disk to another, the copy is whole before the deletion',
    () async {
      final from = File('${dir.path}/a')..writeAsBytesSync(video);
      await copyThenDelete(from, '${dir.path}/b');
      expect(File('${dir.path}/b').readAsBytesSync(), video);
      expect(dir.listSync(), hasLength(1));
    },
  );

  test('another folder can be chosen; what was downloaded stays', () async {
    final other = await Directory.systemTemp.createTemp('btf_other');
    addTearDown(() => other.delete(recursive: true));
    final c = container();
    await c.read(downloadsProvider.notifier).add([entry]);
    await settled(c);

    expect(await c.read(downloadsProvider.notifier).useFolder(other), isTrue);
    expect((await c.read(downloadsDirProvider.future)).path, other.path);
    expect(other.listSync(), isEmpty);
    await c.read(downloadsProvider.notifier).add([after]);
    final second = await settled(c, after);
    expect(second.file!.parent.path, other.path);

    // At the next launch both are found, and each is removed where it is.
    final again = container();
    expect((await settled(again)).file!.parent.path, dir.path);
    expect((await settled(again, after)).file!.parent.path, other.path);
    await again.read(downloadsProvider.notifier).remove(entry);
    expect(dir.listSync(), isEmpty);
    expect(other.listSync(), hasLength(2));
    await again.read(downloadsProvider.notifier).remove(after);
    expect(other.listSync(), isEmpty);
  });

  test('stopped midway, a download goes on in its first folder', () async {
    final other = await Directory.systemTemp.createTemp('btf_other');
    addTearDown(() => other.delete(recursive: true));
    final key = downloadKey(entry);
    await File('${dir.path}/$key.json').writeAsString(
      jsonEncode({
        'source': 3,
        'kind': 'episode',
        'id': '12345',
        'title': 'Breaking Bad',
        'container': 'mkv',
      }),
    );
    await File('${dir.path}/$key.part').writeAsBytes(video.sublist(0, 50000));
    final c = container();
    await settled(c);
    await c.read(downloadsProvider.notifier).useFolder(other);
    await c.read(downloadsProvider.notifier).add([entry]);
    for (
      var i = 0;
      i < 100 && c.read(downloadsProvider)[key]!.status != DownloadStatus.done;
      i++
    ) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    final d = c.read(downloadsProvider)[key]!;
    expect(ranges, ['bytes=50000-']);
    expect(d.file!.parent.path, dir.path);
    expect(await d.file!.readAsBytes(), video);
  });

  test('a folder that cannot be used is refused, or said once gone', () async {
    final c = container();
    // A file, where a folder should be.
    final file = await File('${dir.path}/film').create();
    final downloads = c.read(downloadsProvider.notifier);
    expect(await downloads.useFolder(Directory(file.path)), isFalse);
    expect((await c.read(downloadsDirProvider.future)).path, dir.path);

    // A disk unplugged since.
    store.setSetting(downloadDirsKey, '${file.path}/gone');
    c.invalidate(downloadsDirProvider);
    await downloads.add([entry]);
    expect((await settled(c)).status, DownloadStatus.failed);
  });

  test('a file named .video by an earlier version is renamed', () async {
    final c = container();
    await c.read(downloadsProvider.notifier).add([entry]);
    final file = (await settled(c)).file!;
    await file.rename('${dir.path}/${downloadKey(entry)}.video');
    final json = File('${dir.path}/${downloadKey(entry)}.json');
    final described = jsonDecode(await json.readAsString()) as Map;
    await json.writeAsString(jsonEncode(described..remove('file')));

    final found = await settled(container());
    expect(found.status, DownloadStatus.done);
    expect(found.file!.path, endsWith('Breaking Bad - S01E02 - Le choix.mkv'));
    expect(await found.file!.readAsBytes(), video);
    expect(dir.listSync(), hasLength(2));
  });

  test('a description cannot name a file of another folder', () async {
    final other = await Directory.systemTemp.createTemp('btf_other');
    addTearDown(() => other.delete(recursive: true));
    final precious = File('${other.path}/precious.mkv')
      ..writeAsBytesSync(video);
    final folder = other.uri.pathSegments.lastWhere((s) => s.isNotEmpty);
    for (final slash in ['/', if (Platform.isWindows) r'\']) {
      File('${dir.path}/${downloadKey(entry)}.json').writeAsStringSync(
        jsonEncode({
          'source': 3,
          'kind': 'episode',
          'id': '12345',
          'title': 'Breaking Bad',
          'file': '..$slash$folder${slash}precious.mkv',
        }),
      );
      final c = container();
      expect((await settled(c)).file, isNull);
      await c.read(downloadsProvider.notifier).remove(entry);
      expect(precious.existsSync(), isTrue);
    }
  });

  test('stopped while it runs, a download leaves no file', () async {
    stalls = true;
    final c = container();
    await c.read(downloadsProvider.notifier).add([entry]);
    final part = File('${dir.path}/${downloadKey(entry)}.part');
    for (var i = 0; i < 100 && !part.existsSync(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(part.existsSync(), isTrue);
    await c.read(downloadsProvider.notifier).remove(entry);
    for (var i = 0; i < 100 && dir.listSync().isNotEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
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

  test('a download cut by the source goes on by itself', () async {
    cuts = 2;
    refusals = 2;
    final c = container();
    await c.read(downloadsProvider.notifier).add([entry]);
    final d = await settled(c);
    expect(d.status, DownloadStatus.done);
    expect(ranges.first, isNull);
    expect(ranges.skip(1), everyElement(startsWith('bytes=')));
    expect(await d.file!.readAsBytes(), video);
  });

  test('a source gone for good ends the download, what came is kept', () async {
    cuts = 1;
    refusals = 100;
    final c = container();
    await c.read(downloadsProvider.notifier).add([entry]);
    final d = await settled(c);
    expect(downloadLine(d), 'Interrompu : source injoignable');
    expect(d.received, 50000);
    expect(ranges, hasLength(4));
  });

  test('a cut download removed while it waits does not come back', () async {
    cuts = 1;
    final c = container(
      overrides: [
        downloadUrlProvider.overrideWithValue(
          (e) async => Uri.parse('http://127.0.0.1:${server.port}/video.mkv'),
        ),
      ],
    );
    final downloads = c.read(downloadsProvider.notifier);
    await downloads.add([entry]);
    final key = downloadKey(entry);
    for (
      var i = 0;
      i < 200 &&
          !(c.read(downloadsProvider)[key]!.status == DownloadStatus.queued &&
              c.read(downloadsProvider)[key]!.received > 0);
      i++
    ) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    await downloads.remove(entry);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(ranges, hasLength(1));
    expect(c.read(downloadsProvider), isEmpty);
    expect(dir.listSync(), isEmpty);
  });

  test('removed while the folders are read, it does not come back', () async {
    final other = await Directory.systemTemp.createTemp('btf_other');
    addTearDown(() => other.delete(recursive: true));
    Future<void> describe(Directory folder, String id) => File(
      '${folder.path}/3-episode-$id.json',
    ).writeAsString(jsonEncode({'source': 3, 'kind': 'episode', 'id': id}));
    // Read first, then a folder held until the removal.
    store.setSetting(downloadDirsKey, other.path);
    await describe(other, entry.externalId);
    await describe(dir, after.externalId);
    wifi = false;
    final held = _HeldFolder(dir);
    final c = IOOverrides.runWithIOOverrides(container, held);
    final downloads = c.read(downloadsProvider.notifier);
    await held.reached.future;
    await downloads.add([entry]);
    expect(c.read(downloadsProvider), hasLength(1));
    await downloads.remove(entry);
    held.gate.complete();
    await settled(c, after);
    expect(c.read(downloadsProvider).keys, [downloadKey(after)]);
  });

  test('removed while others are added, it does not come back', () async {
    final c = container();
    final downloads = c.read(downloadsProvider.notifier);
    await downloads.add([entry]);
    await settled(c);
    final adding = downloads.add([after]);
    await downloads.remove(entry);
    await adding;
    await settled(c, after);
    expect(c.read(downloadsProvider).keys, [downloadKey(after)]);
  });

  test('removed just before it starts, it is not downloaded', () async {
    final gate = Completer<void>();
    host.gate = gate.future;
    final c = container();
    final downloads = c.read(downloadsProvider.notifier);
    await downloads.add([entry]);
    for (var i = 0; i < 100 && host.asked.isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(host.asked, hasLength(1));
    await downloads.remove(entry);
    gate.complete();
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(ranges, isEmpty);
    expect(dir.listSync(), isEmpty);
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

  test('once watched, a downloaded episode brings the next one', () async {
    store.setSetting(downloadNextKey, 'true');
    final c = container();
    final downloads = c.read(downloadsProvider.notifier);
    await downloads.watched(entry); // Not downloaded: nothing.
    expect(c.read(downloadsProvider), isEmpty);

    await downloads.add([entry]);
    await settled(c);
    await downloads.watched(entry);
    expect((await settled(c, after)).status, DownloadStatus.done);
    expect((await settled(c)).file, isNotNull); // The one watched stays.
  });

  test('off by default, the next episode is left alone', () async {
    final c = container();
    await c.read(downloadsProvider.notifier).add([entry]);
    await settled(c);
    await c.read(downloadsProvider.notifier).watched(entry);
    expect(c.read(downloadsProvider), hasLength(1));
  });

  test('watched offline, the next one comes at a later launch', () async {
    store.setSetting(downloadNextKey, 'true');
    final c = container();
    await c.read(downloadsProvider.notifier).add([entry]);
    await settled(c);
    online = false;
    await c.read(downloadsProvider.notifier).watched(entry);
    expect(c.read(downloadsProvider), hasLength(1));
    c.dispose();

    online = true;
    final again = container();
    expect((await settled(again, after)).status, DownloadStatus.done);
  });

  test('sizes', () {
    expect(formatBytes(350 * 1024 * 1024), '350 Mo');
    expect(formatBytes(1288490189), '1,2 Go');
  });
}
