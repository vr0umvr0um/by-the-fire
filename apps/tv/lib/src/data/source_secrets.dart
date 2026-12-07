import 'dart:convert';

import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_common/btf_common.dart';

/// Where the app keeps what must stay secret: Xtream logins and M3U links
/// (an M3U link from an Xtream provider contains the password).
///
/// Android: Keystore-backed storage. Windows: Credential Manager.
/// Never written to the catalog database.
/// Also holds, through [AppSecrets], the TMDB key and the Google access.
class SourceSecrets extends AppSecrets {
  SourceSecrets([super.storage]);

  static String _key(int sourceId) => 'source.$sourceId';

  Future<void> saveXtream(int sourceId, XtreamCredentials credentials) =>
      storage.write(
        key: _key(sourceId),
        value: jsonEncode({'type': 'xtream', ...credentials.toJson()}),
      );

  Future<void> saveM3u(int sourceId, String location) => storage.write(
    key: _key(sourceId),
    value: jsonEncode({'type': 'm3u', 'location': location}),
  );

  /// Xtream credentials, or null for an M3U source.
  Future<XtreamCredentials?> xtream(int sourceId) async {
    final json = await _read(sourceId);
    if (json == null || json['type'] != 'xtream') return null;
    return XtreamCredentials.fromJson(json);
  }

  /// M3U location, or null for an Xtream source.
  Future<String?> m3uLocation(int sourceId) async {
    final json = await _read(sourceId);
    return json == null || json['type'] != 'm3u'
        ? null
        : json['location'] as String?;
  }

  Future<void> delete(int sourceId) async {
    await storage.delete(key: _key(sourceId));
    await storage.delete(key: _guideKey(sourceId));
    await storage.delete(key: _backupKey(sourceId));
  }

  static String _backupKey(int sourceId) => 'backup.$sourceId';

  /// Other addresses of the source, tried in turn when its own does not
  /// answer: Xtream servers (same login), or M3U links (they may hold the
  /// password).
  Future<List<String>> backups(int sourceId) async {
    final raw = await storage.read(key: _backupKey(sourceId));
    return raw == null ? const [] : (jsonDecode(raw) as List).cast<String>();
  }

  Future<void> saveBackups(int sourceId, List<String> addresses) =>
      addresses.isEmpty
      ? storage.delete(key: _backupKey(sourceId))
      : storage.write(key: _backupKey(sourceId), value: jsonEncode(addresses));

  static String _guideKey(int sourceId) => 'guide.$sourceId';

  /// Where the full guide (XMLTV) of a source comes from. Kept here: a
  /// guide URL often holds the password.
  Future<GuideSettings> guide(int sourceId) async {
    final raw = await storage.read(key: _guideKey(sourceId));
    if (raw == null) return const GuideSettings();
    final json = (jsonDecode(raw) as Map).cast<String, Object?>();
    return GuideSettings(
      url: json['url'] as String?,
      full: json['full'] as bool? ?? false,
    );
  }

  Future<void> saveGuide(int sourceId, GuideSettings settings) => storage.write(
    key: _guideKey(sourceId),
    value: jsonEncode({'url': settings.url, 'full': settings.full}),
  );

  Future<Map<String, Object?>?> _read(int sourceId) async {
    final raw = await storage.read(key: _key(sourceId));
    return raw == null ? null : (jsonDecode(raw) as Map).cast();
  }
}

/// Guide of a source: a custom XMLTV address, or for Xtream the provider's
/// full guide instead of the short one read channel by channel.
class GuideSettings {
  const GuideSettings({this.url, this.full = false});

  /// XMLTV address chosen by the user (else the M3U header's, if any).
  final String? url;

  /// Xtream: read the provider's full XMLTV guide.
  final bool full;
}
