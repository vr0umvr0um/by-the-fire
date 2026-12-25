import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:btf_catalog/btf_catalog.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../platform/android_apps.dart';
import '../ui/vod_player_screen.dart' show VodEntry;
import 'following_episode.dart';
import 'providers.dart';

/// Where the files go: the app's own folder on Android (no permission,
/// removed with the app), « Téléchargements\By The Fire » on Windows.
final downloadsDirProvider = FutureProvider<Directory>((ref) async {
  final base = Platform.isAndroid
      ? await getExternalStorageDirectory()
      : Platform.isWindows
      ? await getDownloadsDirectory()
      : null;
  return Directory(
    '${(base ?? await getApplicationDocumentsDirectory()).path}'
    '${Platform.pathSeparator}By The Fire',
  );
});

/// The address of an entry, built when needed: the Xtream one carries the
/// credentials, so it is never written down.
final downloadUrlProvider = Provider<Future<Uri?> Function(VodEntry)>(
  (ref) => (e) async {
    if (e.url != null) return Uri.tryParse(e.url!);
    final credentials = await ref.read(
      xtreamCredentialsProvider(e.sourceId).future,
    );
    return credentials?.streamUrl(e.kind, e.externalId, container: e.container);
  },
);

/// Setting: 'false' to download with the mobile data too.
const downloadWifiKey = 'tv.downloads.wifi';

/// Setting: 'true' to download the next episode once one is watched.
const downloadNextKey = 'tv.downloads.next';

final onWifiProvider = Provider<Future<bool> Function()>((ref) => onWifi);

/// How often a download waiting for the Wi-Fi looks for it.
final downloadRetryProvider = Provider((ref) => const Duration(seconds: 15));

/// [waiting]: for the Wi-Fi.
enum DownloadStatus { queued, waiting, running, done, failed }

class Download {
  const Download(
    this.entry, {
    required this.status,
    this.received = 0,
    this.total,
    this.file,
  });

  final VodEntry entry;
  final DownloadStatus status;
  final int received;

  /// Bytes in all, when the server says.
  final int? total;

  /// The video, once done.
  final File? file;

  double? get fraction =>
      total == null || total == 0 ? null : (received / total!).clamp(0, 1);

  Download copyWith({
    DownloadStatus? status,
    int? received,
    int? total,
    File? file,
  }) => Download(
    entry,
    status: status ?? this.status,
    received: received ?? this.received,
    total: total ?? this.total,
    file: file ?? this.file,
  );
}

/// Identifies [e], and names its files other than the video:
/// `3-episode-12345`.
String downloadKey(VodEntry e) =>
    '${e.sourceId}-${e.kind.name}-'
    '${e.externalId.replaceAll(RegExp(r'[^A-Za-z0-9_.-]'), '_')}';

const _videoExtensions = {
  'mp4', 'mkv', 'avi', 'ts', 'm2ts', 'm4v', 'mov', 'webm', 'mpg', 'mpeg', //
  'wmv', 'flv',
};

/// The extension of the video of [e]: as the provider says, else as its
/// address ends; `mp4` when unknown, like the Xtream addresses.
String _extension(VodEntry e) {
  final said = (e.container ?? Uri.tryParse(e.url ?? '')?.path.split('.').last)
      ?.toLowerCase();
  return _videoExtensions.contains(said) ? said! : 'mp4';
}

/// `Breaking Bad - S01E02 - Le choix`, without what Windows refuses in a
/// name, nor more than a name may hold.
String _title(VodEntry e) {
  final name = [e.title, ?e.subtitle]
      .join(' - ')
      .replaceAll(' · ', ' - ')
      .replaceAll(RegExp(r'[\x00-\x1f<>:"/\\|?*]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ');
  final short = String.fromCharCodes(name.runes.take(80))
      .replaceAll(RegExp(r'^[ .-]+|[ .-]+$'), '');
  return short.isEmpty ? downloadKey(e) : short;
}

/// Gives [from], the video of [e], a name of its own in [dir], kept in its
/// description. At once, so that a removal never comes in between.
File _name(Directory dir, VodEntry e, File from) {
  final base = '${dir.path}${Platform.pathSeparator}';
  final title = _title(e), ext = _extension(e);
  var name = '$title.$ext';
  for (var n = 2; File('$base$name').existsSync(); n++) {
    name = '$title ($n).$ext';
  }
  final video = from.renameSync('$base$name');
  File('$base${downloadKey(e)}.json')
      .writeAsStringSync(jsonEncode({..._describe(e), 'file': name}));
  return video;
}

Map<String, Object?> _describe(VodEntry e) => {
  'source': e.sourceId,
  'kind': e.kind.name,
  'id': e.externalId,
  'group': e.groupKey,
  'title': e.title,
  'subtitle': e.subtitle,
  'container': e.container ?? _extension(e),
  'parent': e.parentId,
  'watch': e.watch?.key,
};

VodEntry? _entryOf(Map<String, Object?> j) {
  final kind = ContentKind.values.asNameMap()[j['kind']];
  if (kind == null || j['source'] is! int || j['id'] is! String) return null;
  return VodEntry(
    sourceId: j['source']! as int,
    kind: kind,
    externalId: j['id']! as String,
    groupKey: j['group'] as String? ?? '',
    title: j['title'] as String? ?? '',
    subtitle: j['subtitle'] as String?,
    container: j['container'] as String?,
    parentId: j['parent'] as String?,
    watch: switch (j['watch']) {
      final String key => WatchTarget.parse(key),
      _ => null,
    },
  );
}

/// Movies and episodes kept on this device, one after the other, while
/// the app is open. A download stopped midway goes on from where it was.
final downloadsProvider = NotifierProvider<Downloads, Map<String, Download>>(
  Downloads.new,
);

class Downloads extends Notifier<Map<String, Download>> {
  HttpClient? _client;
  bool _running = false;
  bool _cancelled = false;
  Timer? _retry;

  /// Watched, the next one still to find: kept as `.next` files until the
  /// provider can be asked.
  final _wanted = <String, VodEntry>{};

  @override
  Map<String, Download> build() {
    ref.onDispose(() {
      _client?.close(force: true);
      _retry?.cancel();
    });
    unawaited(_read());
    return {};
  }

  Future<Directory> get _dir => ref.read(downloadsDirProvider.future);

  String _path(Directory dir, String key, [String ext = '']) =>
      '${dir.path}${Platform.pathSeparator}$key$ext';

  /// The files already there, from an earlier launch.
  Future<void> _read() async {
    final Directory dir;
    try {
      dir = await _dir;
    } on Object {
      return; // No folder to read (a platform without one, the tests).
    }
    if (!await dir.exists()) return;
    final found = <String, Download>{};
    await for (final f in dir.list()) {
      if (f is! File || !f.path.endsWith('.json')) continue;
      try {
        final described =
            jsonDecode(await f.readAsString()) as Map<String, Object?>;
        final e = _entryOf(described);
        if (e == null) continue;
        final key = downloadKey(e);
        if (await File(_path(dir, key, '.next')).exists()) _wanted[key] = e;
        // Named `.video` by the versions up to 0.34.2.
        var video = File(
          _path(dir, described['file'] as String? ?? '$key.video'),
        );
        if (described['file'] == null && await video.exists()) {
          try {
            video = _name(dir, e, video);
          } on FileSystemException {
            // Open in another player: at a later launch.
          }
        }
        if (await video.exists()) {
          final size = await video.length();
          found[key] = Download(
            e,
            status: DownloadStatus.done,
            received: size,
            total: size,
            file: video,
          );
        } else {
          // Stopped midway: waits for « Reprendre ».
          final part = File(_path(dir, key, '.part'));
          found[key] = Download(
            e,
            status: DownloadStatus.failed,
            received: await part.exists() ? await part.length() : 0,
          );
        }
      } on Object {
        continue;
      }
    }
    state = {...found, ...state};
    if (_wanted.isNotEmpty) unawaited(_run());
  }

  /// [e] was watched: the next episode is downloaded when [e] was, and the
  /// setting asks for it.
  Future<void> watched(VodEntry e) async {
    final key = downloadKey(e);
    if (e.kind != ContentKind.episode ||
        fileOf(e) == null ||
        ref.read(catalogStoreProvider).setting(downloadNextKey) != 'true') {
      return;
    }
    _wanted[key] = e;
    await File(_path(await _dir, key, '.next')).create();
    await _run();
  }

  /// Queues the episodes after those watched.
  Future<void> _addNext() async {
    for (final MapEntry(:key, value: e) in _wanted.entries.toList()) {
      final VodEntry? next;
      try {
        next = await ref.read(followingEpisodeProvider)(e);
      } on Object {
        // The provider does not answer: asked again every 5 minutes only.
        _retryLater(times: 20);
        continue;
      }
      if (_wanted.remove(key) == null) continue; // Removed meanwhile.
      if (next != null) await add([next]);
      final marker = File(_path(await _dir, key, '.next'));
      if (await marker.exists()) await marker.delete();
    }
  }

  /// The file of [e], when it was downloaded.
  File? fileOf(VodEntry e) => state[downloadKey(e)]?.file;

  /// Adds [entries] to the queue (those already there are left as they are).
  Future<void> add(Iterable<VodEntry> entries) async {
    // Made here: it may have been deleted since the launch.
    final dir = await (await _dir).create(recursive: true);
    final next = {...state};
    for (final e in entries) {
      final key = downloadKey(e);
      final d = next[key];
      if (d != null && d.status != DownloadStatus.failed) continue;
      await File(_path(dir, key, '.json'))
          .writeAsString(jsonEncode(_describe(e)));
      next[key] = Download(
        e,
        status: DownloadStatus.queued,
        received: d?.received ?? 0,
      );
    }
    state = next;
    unawaited(_run());
  }

  /// Stops it if running, and removes its files.
  Future<void> remove(VodEntry e) async {
    final key = downloadKey(e);
    if (state[key]?.status == DownloadStatus.running) {
      _cancelled = true;
      _client?.close(force: true);
      _client = null;
    }
    final video = fileOf(e);
    state = {...state}..remove(key);
    _wanted.remove(key);
    final dir = await _dir;
    for (final f in [
      ?video,
      for (final ext in ['.part', '.json', '.next']) File(_path(dir, key, ext)),
    ]) {
      try {
        if (await f.exists()) await f.delete();
      } on FileSystemException {
        // Still held by the player: gone at the next removal.
      }
    }
  }

  Future<void> _run() async {
    if (_running) return;
    _running = true;
    try {
      while (true) {
        if (_wanted.isNotEmpty) {
          if (await _allowed()) {
            await _addNext();
          } else {
            _retryLater();
          }
        }
        final next = state.entries
            .where(
              (d) =>
                  d.value.status == DownloadStatus.queued ||
                  d.value.status == DownloadStatus.waiting,
            )
            .firstOrNull;
        if (next == null) break;
        if (!await _allowed()) {
          state = {
            for (final MapEntry(:key, :value) in state.entries)
              key: value.status == DownloadStatus.queued
                  ? value.copyWith(status: DownloadStatus.waiting)
                  : value,
          };
          _retryLater();
          break;
        }
        // Removed meanwhile.
        if (!state.containsKey(next.key)) continue;
        await _download(next.key, next.value.entry);
      }
    } finally {
      _running = false;
    }
  }

  Future<bool> _allowed() async =>
      ref.read(catalogStoreProvider).setting(downloadWifiKey) == 'false' ||
      await ref.read(onWifiProvider)();

  void _retryLater({int times = 1}) {
    _retry?.cancel();
    _retry = Timer(ref.read(downloadRetryProvider) * times, _run);
  }

  void _set(String key, Download Function(Download) change) {
    final d = state[key];
    if (d != null) state = {...state, key: change(d)};
  }

  Future<void> _download(String key, VodEntry e) async {
    _set(key, (d) => d.copyWith(status: DownloadStatus.running));
    final dir = await _dir;
    final part = File(_path(dir, key, '.part'));
    _cancelled = false;
    try {
      final url = await ref.read(downloadUrlProvider)(e);
      if (url == null) throw const FileSystemException('no address');
      final client = _client ??= HttpClient();
      final request = await client.getUrl(url);
      ref
          .read(catalogStoreProvider)
          .customSourceHeaders(e.sourceId)
          .forEach(request.headers.set);
      final had = await part.exists() ? await part.length() : 0;
      if (had > 0) request.headers.set(HttpHeaders.rangeHeader, 'bytes=$had-');
      final response = await request.close();
      final resumed = response.statusCode == HttpStatus.partialContent;
      if (response.statusCode != HttpStatus.ok && !resumed) {
        throw HttpException('HTTP ${response.statusCode}');
      }
      var received = resumed ? had : 0;
      final length = response.contentLength;
      final total = length < 0 ? null : received + length;
      final sink = part.openWrite(
        mode: resumed ? FileMode.append : FileMode.write,
      );
      var shown = DateTime.now();
      var checked = shown;
      try {
        await for (final chunk in response) {
          sink.add(chunk);
          received += chunk.length;
          // A few updates a second, not one per chunk.
          final now = DateTime.now();
          if (now.difference(shown) > const Duration(milliseconds: 300)) {
            shown = now;
            _set(key, (d) => d.copyWith(received: received, total: total));
          }
          if (now.difference(checked) > const Duration(seconds: 5)) {
            checked = now;
            if (!await _allowed()) throw const SocketException('no Wi-Fi');
          }
        }
      } finally {
        await sink.close();
      }
      if (total != null && received < total) {
        throw const HttpException('incomplete');
      }
      if (_cancelled) throw const HttpException('removed');
      final video = _name(dir, e, part);
      _set(
        key,
        (d) => d.copyWith(
          status: DownloadStatus.done,
          received: received,
          total: received,
          file: video,
        ),
      );
    } on Object {
      if (_cancelled) {
        // Windows deletes no open file: remove() could not, before now.
        if (!state.containsKey(key)) {
          try {
            if (await part.exists()) await part.delete();
          } on FileSystemException {
            // Nothing more to do.
          }
        }
        return;
      }
      // The Wi-Fi went away: goes on when it is back.
      final status = await _allowed()
          ? DownloadStatus.failed
          : DownloadStatus.waiting;
      _set(
        key,
        (d) => d.copyWith(
          status: status,
          received: part.existsSync() ? part.lengthSync() : 0,
        ),
      );
    }
  }
}
