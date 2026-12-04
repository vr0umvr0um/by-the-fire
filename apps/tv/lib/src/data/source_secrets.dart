import 'dart:convert';

import 'package:btf_catalog/btf_catalog.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Where the app keeps what must stay secret: Xtream logins and M3U links
/// (an M3U link from an Xtream provider contains the password).
///
/// Android: Keystore-backed storage. Windows: Credential Manager.
/// Never written to the catalog database.
class SourceSecrets {
  SourceSecrets([FlutterSecureStorage? storage])
    : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;

  static String _key(int sourceId) => 'source.$sourceId';

  Future<void> saveXtream(int sourceId, XtreamCredentials credentials) =>
      _storage.write(
        key: _key(sourceId),
        value: jsonEncode({'type': 'xtream', ...credentials.toJson()}),
      );

  Future<void> saveM3u(int sourceId, String location) => _storage.write(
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

  Future<void> delete(int sourceId) => _storage.delete(key: _key(sourceId));

  static const _tmdbKey = 'tmdb.key';

  /// TMDB API key or read access token saved in the settings.
  Future<String?> tmdbKey() => _storage.read(key: _tmdbKey);

  Future<void> saveTmdbKey(String? key) => key == null || key.isEmpty
      ? _storage.delete(key: _tmdbKey)
      : _storage.write(key: _tmdbKey, value: key);

  Future<Map<String, Object?>?> _read(int sourceId) async {
    final raw = await _storage.read(key: _key(sourceId));
    return raw == null ? null : (jsonDecode(raw) as Map).cast();
  }
}
