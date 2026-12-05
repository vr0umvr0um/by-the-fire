import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// What each app keeps secret on the device (Android: Keystore-backed
/// storage, Windows: Credential Manager): the TMDB key and the Google
/// access. Never written to the database, never synchronised.
class AppSecrets {
  AppSecrets([FlutterSecureStorage? storage])
    : storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage storage;

  static const _tmdbKey = 'tmdb.key';

  /// TMDB API key or read access token saved in the settings.
  Future<String?> tmdbKey() => storage.read(key: _tmdbKey);

  Future<void> saveTmdbKey(String? key) => key == null || key.isEmpty
      ? storage.delete(key: _tmdbKey)
      : storage.write(key: _tmdbKey, value: key);

  static const _googleKey = 'google.refresh';

  /// Google access for the synchronisation: never leaves the device's
  /// secure storage.
  Future<String?> googleRefreshToken() => storage.read(key: _googleKey);

  Future<void> saveGoogleRefreshToken(String? token) => token == null
      ? storage.delete(key: _googleKey)
      : storage.write(key: _googleKey, value: token);
}
