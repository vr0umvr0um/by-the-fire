import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:btf_catalog/btf_catalog.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../platform/android_apps.dart';
import '../platform/download_host.dart';
import '../ui/downloads_screen.dart' show formatBytes;
import '../ui/vod_player_screen.dart' show VodEntry;
import 'following_episode.dart';
import 'providers.dart';

/// Where the files go unless another folder is chosen: the app's own on
/// Android (no permission, removed with the app),
/// « Téléchargements\By The Fire » on Windows.
final defaultDownloadsDirProvider = FutureProvider<Directory>((ref) async {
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

/// Setting: the folders chosen on this device, one per line, the one in use
/// first. The others still hold what was downloaded there.
const downloadDirsKey = 'tv.downloads.dirs';

List<String> _chosenDirs(CatalogStore store) => [
  for (final path in (store.setting(downloadDirsKey) ?? '').split('\n'))
    if (path.isNotEmpty) path,
];

/// Where the next files go.
final downloadsDirProvider = FutureProvider<Directory>((ref) async {
  final chosen = _chosenDirs(ref.watch(catalogStoreProvider)).firstOrNull;
  return chosen == null
      ? await ref.watch(defaultDownloadsDirProvider.future)
      : Directory(chosen);
});

/// The folders an Android app may write to without asking, from its own
/// one on each storage (the device's first).
List<(String, Directory)> androidPlaces(List<Directory> own) => [
  for (final (i, dir) in own.indexed) ...[
    (
      i == 0 ? 'Dossier de l’application' : 'Carte SD ou clé USB',
      Directory('${dir.path}/By The Fire'),
    ),
    if (i == 0)
      (
        'Téléchargements de l’appareil',
        Directory('${dir.path.split('/Android/').first}/Download/By The Fire'),
      ),
  ],
];

/// The folders to choose from; empty where any can be picked (Windows).
final downloadPlacesProvider = FutureProvider<List<(String, Directory)>>(
  (ref) async => Platform.isAndroid
      ? androidPlaces(await getExternalStorageDirectories() ?? const [])
      : const [],
);

/// The address of an entry, built when needed: it carries the credentials,
/// so it is never written down.
final downloadUrlProvider = Provider<Future<Uri?> Function(VodEntry)>(
  (ref) => (e) async {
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

/// How often a download waiting for the Wi-Fi looks for it, and the pause
/// before one cut by the source goes on.
final downloadRetryProvider = Provider((ref) => const Duration(seconds: 15));

/// [waiting]: for the Wi-Fi.
enum DownloadStatus { queued, waiting, running, done, failed }

class Download {
  const Download(
    this.entry, {
    required this.dir,
    required this.status,
    this.received = 0,
    this.total,
    this.file,
    this.error,
  });

  final VodEntry entry;

  /// The folder of its files.
  final Directory dir;
  final DownloadStatus status;
  final int received;

  /// Bytes in all, when the server says.
  final int? total;

  /// The video, once done.
  final File? file;

  /// Why it failed, when known.
  final String? error;

  double? get fraction =>
      total == null || total == 0 ? null : (received / total!).clamp(0, 1);

  Download copyWith({
    DownloadStatus? status,
    int? received,
    int? total,
    File? file,
    String? error,
  }) => Download(
    entry,
    dir: dir,
    status: status ?? this.status,
    received: received ?? this.received,
    total: total ?? this.total,
    file: file ?? this.file,
    error: error,
  );
}

/// Stops a download, for a reason to show.
class _Stop implements Exception {
  const _Stop(this.reason);

  static const cut = _Stop('connexion coupée');

  _Stop.http(int status)
    : reason = switch (status) {
        401 || 403 => 'refusé par la source ($status)',
        404 || 410 => 'introuvable chez la source',
        _ => 'erreur de la source ($status)',
      };

  final String reason;
}

String _reason(Object error) => switch (error) {
  _Stop(:final reason) => reason,
  // The disk is full: Linux, then Windows.
  FileSystemException(osError: OSError(errorCode: 28 || 39 || 112)) =>
    'plus de place',
  FileSystemException() => 'dossier inaccessible',
  _ => 'source injoignable',
};

/// Copies [from] to [to] on another disk, and deletes it only once the
/// copy is whole.
Future<void> copyThenDelete(File from, String to) async {
  final part = File('$to.copy');
  try {
    await from.copy(part.path);
    if (await part.length() != await from.length()) {
      throw const _Stop('copie incomplète');
    }
    await part.rename(to);
  } on Object {
    if (await part.exists()) await part.delete();
    rethrow;
  }
  await from.delete();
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

/// The extension of the video of [e]: as the provider says; `mp4` when
/// unknown, like the Xtream addresses.
String _extension(VodEntry e) {
  final said = e.container?.toLowerCase();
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

/// The entry described by [j].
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

  /// Tries left for a download cut by the source; as many again each time
  /// something more was received.
  int _tries = 0;

  /// Watched, the next one still to find: kept as `.next` files until the
  /// provider can be asked.
  final _wanted = <String, VodEntry>{};

  /// Removed since the launch: [_read] may have seen their files before.
  final _removed = <String>{};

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
    final paths = {..._chosenDirs(ref.read(catalogStoreProvider))};
    try {
      paths.add((await ref.read(defaultDownloadsDirProvider.future)).path);
    } on Object {
      // No folder of its own (a platform without one, the tests).
    }
    final found = <String, Download>{};
    for (final path in paths) {
      try {
        await _readDir(Directory(path), found);
      } on FileSystemException {
        continue; // A disk unplugged.
      }
    }
    if (!ref.mounted) return;
    for (final key in _removed) {
      found.remove(key);
      if (!state.containsKey(key)) _wanted.remove(key);
    }
    state = {...found, ...state};
    if (_wanted.isNotEmpty) unawaited(_run());
  }

  Future<void> _readDir(Directory dir, Map<String, Download> found) async {
    if (!await dir.exists()) return;
    await for (final f in dir.list()) {
      if (f is! File || !f.path.endsWith('.json')) continue;
      try {
        final described =
            jsonDecode(await f.readAsString()) as Map<String, Object?>;
        final e = _entryOf(described);
        if (e == null) continue;
        final key = downloadKey(e);
        if (found[key]?.file != null) continue;
        if (await File(_path(dir, key, '.next')).exists()) _wanted[key] = e;
        // Never a file of another folder.
        final name = switch (described['file']) {
          final String name when !name.contains(RegExp(r'[/\\]')) => name,
          _ => null,
        };
        // Named `.video` by the versions up to 0.34.2.
        var video = File(_path(dir, name ?? '$key.video'));
        if (name == null && await video.exists()) {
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
            dir: dir,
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
            dir: dir,
            status: DownloadStatus.failed,
            received: await part.exists() ? await part.length() : 0,
          );
        }
      } on Object {
        continue;
      }
    }
  }

  /// Puts the next downloads in [dir]; false when it cannot be written to.
  /// Those already there stay where they are.
  Future<bool> useFolder(Directory dir) async {
    try {
      await dir.create(recursive: true);
      final probe = File(_path(dir, 'by-the-fire', '.part'));
      await probe.writeAsString('');
      await probe.delete();
    } on FileSystemException {
      return false;
    }
    final store = ref.read(catalogStoreProvider);
    store.setSetting(
      downloadDirsKey,
      {dir.path, ..._chosenDirs(store)}.join('\n'),
    );
    ref.invalidate(downloadsDirProvider);
    return true;
  }

  /// The videos that are not in the folder in use.
  Future<List<Download>> elsewhere() async {
    final dir = await _dir;
    return [
      for (final d in state.values)
        if (d.file != null && d.dir.path != dir.path) d,
    ];
  }

  /// Moves [videos] to the folder in use, one by one. Stops at the first
  /// that cannot be, and gives why; the rest stays where it was.
  Future<String?> move(
    List<Download> videos, {
    void Function(int done)? onDone,
  }) async {
    final dir = await _dir;
    for (final (i, d) in videos.indexed) {
      final key = downloadKey(d.entry);
      if (state[key]?.file?.path != d.file!.path) continue; // Removed.
      try {
        await _move(key, d, dir);
      } on Object catch (e) {
        return e is FileSystemException && e.osError?.errorCode == 32
            ? 'vidéo ouverte dans un lecteur'
            : _reason(e);
      }
      onDone?.call(i + 1);
    }
    return null;
  }

  Future<void> _move(String key, Download d, Directory dir) async {
    final from = d.file!;
    final to = _path(dir, key, '.video');
    // First, so that a move cut short is found again at the next launch.
    final described = File(_path(dir, key, '.json'));
    await described.writeAsString(jsonEncode(_describe(d.entry)));
    try {
      try {
        await from.rename(to);
      } on FileSystemException catch (e) {
        if (e.osError?.errorCode == 32) rethrow; // Windows: open somewhere.
        final free = await ref.read(downloadHostProvider).freeSpace(dir);
        final size = await from.length();
        if (free != null && free < size) {
          throw _Stop(
            'il faut ${formatBytes(size)}, il reste ${formatBytes(free)}',
          );
        }
        await copyThenDelete(from, to);
      }
    } on Object {
      if (!await File(to).exists()) await described.delete();
      rethrow;
    }
    final video = _name(dir, d.entry, File(to));
    if (_wanted.containsKey(key)) {
      await File(_path(dir, key, '.next')).create();
    }
    for (final ext in ['.json', '.next']) {
      final old = File(_path(d.dir, key, ext));
      if (await old.exists()) await old.delete();
    }
    if (state.containsKey(key)) {
      state = {
        ...state,
        key: Download(
          d.entry,
          dir: dir,
          status: DownloadStatus.done,
          received: d.received,
          total: d.total,
          file: video,
        ),
      };
    } else {
      // Removed while it was copied.
      await video.delete();
      await described.delete();
    }
  }

  /// [e] was watched: the next episode is downloaded when [e] was, and the
  /// setting asks for it.
  Future<void> watched(VodEntry e) async {
    final key = downloadKey(e);
    final d = state[key];
    if (e.kind != ContentKind.episode ||
        d?.file == null ||
        ref.read(catalogStoreProvider).setting(downloadNextKey) != 'true') {
      return;
    }
    _wanted[key] = e;
    await File(_path(d!.dir, key, '.next')).create();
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
      final marker = File(_path(state[key]?.dir ?? await _dir, key, '.next'));
      if (await marker.exists()) await marker.delete();
    }
  }

  /// The file of [e], when it was downloaded.
  File? fileOf(VodEntry e) => state[downloadKey(e)]?.file;

  /// Adds [entries] to the queue (those already there are left as they are).
  Future<void> add(Iterable<VodEntry> entries) async {
    for (final e in entries) {
      final key = downloadKey(e);
      final d = state[key];
      if (d != null && d.status != DownloadStatus.failed) continue;
      // What was received is in its first folder.
      final dir = d != null && await d.dir.exists() ? d.dir : await _dir;
      var status = DownloadStatus.queued;
      String? error;
      try {
        // Made here: it may have been deleted since the launch.
        await dir.create(recursive: true);
        await File(_path(dir, key, '.json'))
            .writeAsString(jsonEncode(_describe(e)));
      } on FileSystemException catch (e) {
        status = DownloadStatus.failed; // A disk unplugged.
        error = _reason(e);
      }
      state = {
        ...state,
        key: Download(
          e,
          dir: dir,
          status: status,
          received: d?.received ?? 0,
          error: error,
        ),
      };
    }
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
    final dir = state[key]?.dir ?? await _dir;
    state = {...state}..remove(key);
    _wanted.remove(key);
    _removed.add(key);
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
    final host = ref.read(downloadHostProvider);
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
        await host.keepGoing(
          [next.value.entry.title, ?next.value.entry.subtitle].join(' · '),
        );
        // Removed meanwhile.
        if (!state.containsKey(next.key)) continue;
        await _download(next.key, next.value);
        if (!ref.mounted) return;
      }
    } finally {
      _running = false;
      unawaited(host.keepGoing(null));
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

  Future<void> _download(String key, Download download) async {
    final Download(entry: e, :dir) = download;
    _set(key, (d) => d.copyWith(status: DownloadStatus.running));
    final part = File(_path(dir, key, '.part'));
    _cancelled = false;
    int? had;
    try {
      final url = await ref.read(downloadUrlProvider)(e);
      if (url == null) throw const _Stop('adresse introuvable');
      final client = _client ??= HttpClient();
      final request = await client.getUrl(url);
      ref
          .read(catalogStoreProvider)
          .customSourceHeaders(e.sourceId)
          .forEach(request.headers.set);
      had = await part.exists() ? await part.length() : 0;
      if (had > 0) request.headers.set(HttpHeaders.rangeHeader, 'bytes=$had-');
      final response = await request.close();
      final resumed = response.statusCode == HttpStatus.partialContent;
      if (response.statusCode != HttpStatus.ok && !resumed) {
        throw _Stop.http(response.statusCode);
      }
      var received = resumed ? had : 0;
      final length = response.contentLength;
      final total = length < 0 ? null : received + length;
      final free = await ref.read(downloadHostProvider).freeSpace(dir);
      if (free != null && free < length) {
        // Not one byte of it is wanted.
        _client?.close(force: true);
        _client = null;
        throw _Stop(
          'il faut ${formatBytes(length)}, il reste ${formatBytes(free)}',
        );
      }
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
        throw _Stop.cut;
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
    } on Object catch (e) {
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
      final received = part.existsSync() ? part.lengthSync() : 0;
      if (had != null && received > had) _tries = 3;
      await _interrupted(key, e, received);
    }
  }

  /// After [error]: waits for the Wi-Fi, goes on after a pause when the
  /// source cut it, or fails.
  Future<void> _interrupted(String key, Object error, int received) async {
    final cut =
        error is! FileSystemException &&
        (error is! _Stop || error == _Stop.cut);
    final status = switch (await _allowed()) {
      false => DownloadStatus.waiting,
      true when cut && _tries > 0 => DownloadStatus.queued,
      true => DownloadStatus.failed,
    };
    _set(
      key,
      (d) => d.copyWith(
        status: status,
        received: received,
        error: status == DownloadStatus.failed ? _reason(error) : null,
      ),
    );
    if (status == DownloadStatus.queued) {
      _tries--;
      await Future<void>.delayed(ref.read(downloadRetryProvider));
    }
  }
}
