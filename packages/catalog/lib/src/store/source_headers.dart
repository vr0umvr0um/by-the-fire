import '../tracking/watch_journal.dart';
import 'catalog_store.dart';

/// What the app says it is when nothing else is asked.
const defaultUserAgent = 'ByTheFire/0.1';

/// The User-Agent and Referer of a source, for providers that only answer
/// a given player. Kept on this device, like its logins.
extension SourceHeaders on CatalogStore {
  String? sourceUserAgent(int sourceId) => setting('source.ua.$sourceId');

  String? sourceReferer(int sourceId) => setting('source.referer.$sourceId');

  /// Empty: the app's own User-Agent, no Referer.
  void setSourceHeaders(int sourceId, {String? userAgent, String? referer}) {
    String? clean(String? v) => v == null || v.trim().isEmpty ? null : v.trim();
    setSetting('source.ua.$sourceId', clean(userAgent));
    setSetting('source.referer.$sourceId', clean(referer));
  }

  /// The headers of every request of the source: catalog, guide, video.
  Map<String, String> sourceHeaders(int sourceId) =>
      httpHeaders(sourceUserAgent(sourceId), sourceReferer(sourceId));
}

Map<String, String> httpHeaders(String? userAgent, String? referer) => {
  'User-Agent': userAgent ?? defaultUserAgent,
  'Referer': ?referer,
};
