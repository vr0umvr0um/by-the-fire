import 'dart:io';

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

  /// The HTTP proxy every request of the source goes through
  /// (`host:port`); null: none.
  String? sourceProxy(int sourceId) => setting('source.proxy.$sourceId');

  void setSourceProxy(int sourceId, String? proxy) =>
      setSetting('source.proxy.$sourceId', proxy);

  /// Xtream: live channels asked for in HLS (`.m3u8`) rather than MPEG-TS,
  /// for providers whose TS streams stall.
  bool sourceLiveHls(int sourceId) => setting('source.hls.$sourceId') == 'true';

  void setSourceLiveHls(int sourceId, bool hls) =>
      setSetting('source.hls.$sourceId', hls ? 'true' : null);

  /// Only the headers set by hand: a player keeps its own User-Agent
  /// otherwise.
  Map<String, String> customSourceHeaders(int sourceId) => {
    'User-Agent': ?sourceUserAgent(sourceId),
    'Referer': ?sourceReferer(sourceId),
  };

  /// The headers of the catalog and guide requests of the source.
  Map<String, String> sourceHeaders(int sourceId) =>
      httpHeaders(sourceUserAgent(sourceId), sourceReferer(sourceId));
}

/// `host:port` from what the user typed, with or without `http://`; null
/// when empty. A login is refused: it would be kept in the database.
String? parseProxy(String? text) {
  final typed = text?.trim() ?? '';
  if (typed.isEmpty) return null;
  final uri = Uri.parse(typed.contains('://') ? typed : 'http://$typed');
  if (uri.scheme != 'http' ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      !RegExp(r':\d+/?$').hasMatch(typed)) {
    throw const FormatException('proxy');
  }
  final host = uri.host.contains(':') ? '[${uri.host}]' : uri.host;
  return '$host:${uri.port}';
}

extension ProxiedClient on HttpClient {
  /// Everything through [proxy], never around it; null: the system's way.
  void through(String? proxy) => findProxy = proxy == null
      ? HttpClient.findProxyFromEnvironment
      : (_) => 'PROXY $proxy';
}

Map<String, String> httpHeaders(String? userAgent, String? referer) => {
  'User-Agent': userAgent ?? defaultUserAgent,
  'Referer': ?referer,
};
