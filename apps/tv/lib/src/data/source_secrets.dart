import 'dart:convert';

import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_common/btf_common.dart';

/// Where the app keeps what must stay secret: Xtream logins and guide links.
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

  Future<XtreamCredentials?> xtream(int sourceId) async {
    final json = await _read(sourceId);
    if (json == null || json['type'] != 'xtream') return null;
    return XtreamCredentials.fromJson(json);
  }

  Future<void> delete(int sourceId) async {
    await storage.delete(key: _key(sourceId));
    await storage.delete(key: _guideKey(sourceId));
    // Backup addresses of versions 0.20 (they may hold a password).
    await storage.delete(key: 'backup.$sourceId');
  }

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

/// Guide of a source: a custom XMLTV address, or the provider's
/// full guide instead of the short one read channel by channel.
class GuideSettings {
  const GuideSettings({this.url, this.full = false});

  /// XMLTV address chosen by the user.
  final String? url;

  /// Read the provider's full XMLTV guide.
  final bool full;
}
