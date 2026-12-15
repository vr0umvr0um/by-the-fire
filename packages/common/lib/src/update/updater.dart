import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';

/// Version of this build, given by the release pipeline
/// (`--dart-define BTF_VERSION=x.y.z`). Local builds have none and never
/// update themselves.
const currentVersion = String.fromEnvironment('BTF_VERSION');

/// Public repository of the files to install (the code's one is private).
const _repository = 'vr0umvr0um/by-the-fire-releases';

/// Which releases an app installs, and how it talks to Android.
class UpdateTarget {
  const UpdateTarget({
    required this.appName,
    required this.tagPrefix,
    required this.filePrefix,
    required this.channel,
    this.windows = false,
  });

  /// « By The Fire TV », in the messages.
  final String appName;

  /// `tv-v` for the tags `tv-v1.2.0`.
  final String tagPrefix;

  /// `ByTheFireTV` for the files `ByTheFireTV-1.2.0-android-arm64-v8a.apk`.
  final String filePrefix;

  /// Method channel of the Android activity (`supportedAbis`, `installApk`).
  final String channel;

  /// Whether the releases have a Windows installer.
  final bool windows;
}

const tvUpdates = UpdateTarget(
  appName: 'By The Fire TV',
  tagPrefix: 'tv-v',
  filePrefix: 'ByTheFireTV',
  channel: 'app.bythefire.tv/device',
  windows: true,
);

const trackerUpdates = UpdateTarget(
  appName: 'By The Fire Tracker',
  tagPrefix: 'tracker-v',
  filePrefix: 'ByTheFireTracker',
  channel: 'app.bythefire.tracker/device',
  windows: true,
);

/// A version such as `0.3.0` or `0.3.0-beta.1`.
class AppVersion implements Comparable<AppVersion> {
  const AppVersion(this.major, this.minor, this.patch, [this.preRelease]);

  static AppVersion? tryParse(String text) {
    final m = RegExp(r'^(\d+)\.(\d+)\.(\d+)(?:-([0-9A-Za-z.]+))?$')
        .firstMatch(text.trim());
    if (m == null) return null;
    return AppVersion(
      int.parse(m[1]!),
      int.parse(m[2]!),
      int.parse(m[3]!),
      m[4],
    );
  }

  final int major;
  final int minor;
  final int patch;
  final String? preRelease;

  bool get isPreRelease => preRelease != null;

  @override
  int compareTo(AppVersion other) {
    for (final (a, b) in [
      (major, other.major),
      (minor, other.minor),
      (patch, other.patch),
    ]) {
      if (a != b) return a.compareTo(b);
    }
    // 1.0.0-beta < 1.0.0
    if (preRelease == other.preRelease) return 0;
    if (preRelease == null) return 1;
    if (other.preRelease == null) return -1;
    return _comparePreRelease(preRelease!, other.preRelease!);
  }

  static int _comparePreRelease(String a, String b) {
    final pa = a.split('.'), pb = b.split('.');
    for (var i = 0; i < pa.length && i < pb.length; i++) {
      final na = int.tryParse(pa[i]), nb = int.tryParse(pb[i]);
      final c = na != null && nb != null
          ? na.compareTo(nb)
          : pa[i].compareTo(pb[i]);
      if (c != 0) return c;
    }
    return pa.length.compareTo(pb.length);
  }

  bool operator >(AppVersion other) => compareTo(other) > 0;

  @override
  bool operator ==(Object other) =>
      other is AppVersion && compareTo(other) == 0;

  @override
  int get hashCode => Object.hash(major, minor, patch, preRelease);

  @override
  String toString() =>
      '$major.$minor.$patch${preRelease == null ? '' : '-$preRelease'}';
}

/// A newer release, with the file to install on this device.
class AvailableUpdate {
  const AvailableUpdate({
    required this.version,
    required this.notes,
    required this.pageUrl,
    required this.asset,
    required this.checksums,
    this.skipped = const [],
  });

  final AppVersion version;
  final String notes;

  /// The versions between this one and the installed one, newest first,
  /// with their notes: nothing they brought goes unmentioned.
  final List<(AppVersion, String)> skipped;
  final Uri pageUrl;

  /// Name and download URL of the installer or APK.
  final ({String name, Uri url, int size}) asset;

  /// URL of `SHA256SUMS.txt`. Releases without it are never installed.
  final Uri checksums;
}

/// Which file of a release this device installs.
typedef AssetMatcher = bool Function(String name);

/// Picks the newest release tagged [tagPrefix] that is newer than [current]
/// and has a file for this device. Pre-releases are only offered to
/// pre-release builds.
AvailableUpdate? pickUpdate(
  List<Object?> releases,
  AppVersion current,
  AssetMatcher matches, {
  required String tagPrefix,
}) {
  AvailableUpdate? best;
  final newer = <(AppVersion, String)>[];
  for (final r in releases.whereType<Map<String, Object?>>()) {
    final tag = r['tag_name'];
    if (r['draft'] == true || tag is! String || !tag.startsWith(tagPrefix)) {
      continue;
    }
    final version = AppVersion.tryParse(tag.substring(tagPrefix.length));
    if (version == null || !(version > current)) continue;
    if (version.isPreRelease && !current.isPreRelease) continue;
    newer.add((version, r['body'] as String? ?? ''));
    if (best != null && !(version > best.version)) continue;
    final assets = (r['assets'] as List? ?? const [])
        .whereType<Map<String, Object?>>();
    Map<String, Object?>? file, sums;
    for (final a in assets) {
      final name = a['name'] as String? ?? '';
      if (name == 'SHA256SUMS.txt') sums = a;
      if (matches(name)) file = a;
    }
    if (file == null || sums == null) continue;
    best = AvailableUpdate(
      version: version,
      notes: r['body'] as String? ?? '',
      pageUrl: Uri.parse(r['html_url'] as String? ?? ''),
      asset: (
        name: file['name']! as String,
        url: Uri.parse(file['browser_download_url']! as String),
        size: (file['size'] as num?)?.toInt() ?? 0,
      ),
      checksums: Uri.parse(sums['browser_download_url']! as String),
    );
  }
  if (best == null) return null;
  final top = best.version;
  return AvailableUpdate(
    version: top,
    notes: best.notes,
    pageUrl: best.pageUrl,
    asset: best.asset,
    checksums: best.checksums,
    skipped: [
      for (final (v, notes) in newer)
        if (top > v) (v, notes),
    ]..sort((a, b) => b.$1 > a.$1 ? 1 : (a.$1 > b.$1 ? -1 : 0)),
  );
}

/// Every release of the repository, page after page. GitHub sorts them by
/// date and then by tag name, so the TV's releases can fill the first page
/// and push the tracker's out of it.
Future<List<Object?>> allReleases(
  Future<List<Object?>> Function(int page) fetchPage,
) async {
  final releases = <Object?>[];
  for (var page = 1; ; page++) {
    final batch = await fetchPage(page);
    releases.addAll(batch);
    if (batch.length < 100) return releases;
  }
}

/// The APK of [target] for the processor [abi].
AssetMatcher androidAsset(UpdateTarget target, String abi) =>
    (String n) =>
        n.startsWith('${target.filePrefix}-') &&
        n.endsWith('-android-$abi.apk');

/// Expected SHA-256 of [fileName] in a `sha256sum` listing.
String? checksumFor(String listing, String fileName) {
  for (final line in const LineSplitter().convert(listing)) {
    final m = RegExp(r'^([0-9a-fA-F]{64})\s+\*?(.+)$').firstMatch(line.trim());
    if (m != null && m[2]!.trim() == fileName) return m[1]!.toLowerCase();
  }
  return null;
}

class UpdateException implements Exception {
  const UpdateException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// Checks GitHub for a newer version, downloads it, checks its SHA-256 and
/// hands it to the system installer.
class Updater {
  Updater(this.target, {HttpClient? http, this.version = currentVersion})
    : _http = http ?? HttpClient(),
      _channel = MethodChannel(target.channel);

  final UpdateTarget target;
  final HttpClient _http;
  final String version;
  final MethodChannel _channel;

  /// Whether this build can update itself (release build on Android, or
  /// on Windows when the app has a Windows installer).
  bool get supported =>
      AppVersion.tryParse(version) != null &&
      (Platform.isAndroid || (Platform.isWindows && target.windows));

  Future<AvailableUpdate?> check() async {
    final current = AppVersion.tryParse(version);
    if (current == null || !supported) return null;
    final matcher = await _assetMatcher();
    final releases = await allReleases(
      (page) async => jsonDecode(
        await _getText(
          Uri.https('api.github.com', '/repos/$_repository/releases', {
            'per_page': '100',
            'page': '$page',
          }),
          headers: {'Accept': 'application/vnd.github+json'},
        ),
      ) as List<Object?>,
    );
    return pickUpdate(releases, current, matcher, tagPrefix: target.tagPrefix);
  }

  /// The release notes of [version] (this one by default), as published.
  Future<String> notesOf([String? version]) async {
    final tag = '${target.tagPrefix}${version ?? this.version}';
    final body = await _getText(
      Uri.https('api.github.com', '/repos/$_repository/releases/tags/$tag'),
      headers: {'Accept': 'application/vnd.github+json'},
    );
    final json = jsonDecode(body);
    return json is Map<String, Object?> ? json['body'] as String? ?? '' : '';
  }

  Future<AssetMatcher> _assetMatcher() async {
    if (Platform.isWindows) {
      return (String n) =>
          n.startsWith('${target.filePrefix}-') &&
          n.endsWith('-windows-setup.exe');
    }
    final abis =
        await _channel.invokeListMethod<String>('supportedAbis') ?? const [];
    return androidAsset(
      target,
      abis.contains('arm64-v8a') ? 'arm64-v8a' : 'armeabi-v7a',
    );
  }

  /// Downloads the update into [directory] and checks it. Returns the file.
  Future<File> download(
    AvailableUpdate update,
    Directory directory, {
    void Function(double progress)? onProgress,
  }) async {
    final expected = checksumFor(
      await _getText(update.checksums),
      update.asset.name,
    );
    if (expected == null) {
      throw const UpdateException('Empreinte introuvable dans la release.');
    }
    await directory.create(recursive: true);
    final file = File(
      '${directory.path}${Platform.pathSeparator}${update.asset.name}',
    );
    final request = await _http.getUrl(update.asset.url);
    final response = await request.close();
    if (response.statusCode != 200) {
      await response.drain<void>();
      throw UpdateException('Téléchargement refusé (${response.statusCode}).');
    }
    final total = response.contentLength > 0
        ? response.contentLength
        : update.asset.size;
    final sink = file.openWrite();
    final digest = _DigestSink();
    final hasher = sha256.startChunkedConversion(digest);
    var received = 0;
    try {
      await for (final chunk in response) {
        sink.add(chunk);
        hasher.add(chunk);
        received += chunk.length;
        if (total > 0) onProgress?.call(received / total);
      }
    } finally {
      await sink.close();
      hasher.close();
    }
    if (digest.value.toString() != expected) {
      await file.delete();
      throw const UpdateException(
        'Le fichier téléchargé ne correspond pas à son empreinte : '
        'mise à jour annulée.',
      );
    }
    return file;
  }

  /// Starts the installer. On Windows the app must quit right after: the
  /// installer replaces its files and starts the new version.
  Future<void> install(File file) async {
    if (Platform.isWindows) {
      // Same install scope as the current copy, so it is replaced in place.
      final exe = Platform.resolvedExecutable.toLowerCase();
      final local = (Platform.environment['LOCALAPPDATA'] ?? '').toLowerCase();
      final scope = local.isNotEmpty && exe.startsWith(local)
          ? '/CURRENTUSER'
          : '/ALLUSERS';
      await Process.start(file.path, [
        '/SILENT',
        '/SUPPRESSMSGBOXES',
        '/NORESTART',
        '/CLOSEAPPLICATIONS',
        scope,
      ], mode: ProcessStartMode.detached);
    } else if (Platform.isAndroid) {
      final started = await _channel.invokeMethod<bool>('installApk', {
        'path': file.path,
      });
      if (started != true) {
        throw UpdateException(
          'Autorise ${target.appName} à installer des applications (réglage '
          'ouvert), puis relance la mise à jour.',
        );
      }
    }
  }

  Future<String> _getText(Uri url, {Map<String, String>? headers}) async {
    final request = await _http.getUrl(url);
    request.headers.set(
      HttpHeaders.userAgentHeader,
      '${target.filePrefix}/$version',
    );
    headers?.forEach(request.headers.set);
    final response = await request.close();
    final body = await response.transform(utf8.decoder).join();
    if (response.statusCode != 200) {
      throw UpdateException(
        'GitHub ne répond pas (${response.statusCode}). Réessaie plus tard.',
      );
    }
    return body;
  }

  void close() => _http.close(force: true);
}

class _DigestSink implements Sink<Digest> {
  late Digest value;

  @override
  void add(Digest data) => value = data;

  @override
  void close() {}
}
