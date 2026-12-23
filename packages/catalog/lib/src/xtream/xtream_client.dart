import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../epg/xmltv.dart';
import '../model.dart';
import '../store/source_headers.dart';
import '../util/lenient.dart';
import 'json_array_splitter.dart';
import 'xtream_account.dart';
import 'xtream_details.dart';

/// Xtream Codes account. The password is only used to build requests; it is
/// never written to the catalog database.
class XtreamCredentials {
  XtreamCredentials({
    required String server,
    required this.username,
    required this.password,
  }) : server = normalizeServer(server);

  /// Reads an Xtream M3U link such as
  /// `http://host:8080/get.php?username=u&password=p&type=m3u_plus`.
  static XtreamCredentials? fromM3uLink(String link) {
    final uri = Uri.tryParse(link.trim());
    final user = uri?.queryParameters['username'];
    final pass = uri?.queryParameters['password'];
    if (uri == null || user == null || pass == null) return null;
    return XtreamCredentials(
      server: uri.replace(query: '').toString(),
      username: user,
      password: pass,
    );
  }

  /// Base URL without trailing slash nor `player_api.php` / `get.php`.
  final Uri server;
  final String username;
  final String password;

  /// Playback URL of a live channel, movie or episode. Live channels use
  /// MPEG-TS unless [container] says otherwise (`m3u8` for HLS).
  /// URL of the full XMLTV guide of the account (holds the password).
  Uri get xmltvUrl => server.replace(
    pathSegments: [...server.pathSegments, 'xmltv.php'],
    queryParameters: {'username': username, 'password': password},
  );

  Uri streamUrl(ContentKind kind, String id, {String? container}) {
    final segment = switch (kind) {
      ContentKind.live => 'live',
      ContentKind.movie => 'movie',
      ContentKind.series || ContentKind.episode => 'series',
    };
    final ext = container ?? (kind == ContentKind.live ? 'ts' : 'mp4');
    return server.replace(
      pathSegments: [
        ...server.pathSegments,
        segment,
        username,
        password,
        '$id.$ext',
      ],
    );
  }

  /// Replay URL of a past programme of live channel [id] (« timeshift »):
  /// [start] in the device's time, [duration] long.
  Uri catchupUrl(String id, DateTime start, Duration duration) {
    String two(int n) => n.toString().padLeft(2, '0');
    final t = start.toLocal();
    final at =
        '${t.year}-${two(t.month)}-${two(t.day)}:${two(t.hour)}-${two(t.minute)}';
    return server.replace(
      pathSegments: [
        ...server.pathSegments,
        'timeshift',
        username,
        password,
        '${duration.inMinutes.clamp(1, 24 * 60)}',
        at,
        '$id.ts',
      ],
    );
  }

  Map<String, String> toJson() => {
    'server': server.toString(),
    'username': username,
    'password': password,
  };

  static XtreamCredentials fromJson(Map<String, Object?> json) =>
      XtreamCredentials(
        server: json['server']! as String,
        username: json['username']! as String,
        password: json['password']! as String,
      );

  static Uri normalizeServer(String input) {
    var text = input.trim();
    if (!text.contains('://')) text = 'http://$text';
    var uri = Uri.parse(text).replace(query: '', fragment: '');
    final segments = [...uri.pathSegments.where((s) => s.isNotEmpty)];
    if (segments.isNotEmpty &&
        (segments.last == 'player_api.php' || segments.last == 'get.php')) {
      segments.removeLast();
    }
    uri = uri.replace(pathSegments: segments);
    final s = uri.toString().replaceAll(RegExp(r'[?#]+$'), '');
    return Uri.parse(s.endsWith('/') ? s.substring(0, s.length - 1) : s);
  }
}

/// Error returned by an Xtream server.
class XtreamException implements Exception {
  XtreamException(this.message, {this.statusCode});
  final String message;
  final int? statusCode;

  bool get isAuthError => statusCode == 401 || statusCode == 403;

  @override
  String toString() => 'XtreamException(${statusCode ?? '-'}): $message';
}

/// Raw Xtream entry: its decoded JSON and the bytes it came from (used to
/// detect changes between two refreshes).
class RawEntry {
  RawEntry(this.bytes) : json = _decode(bytes);
  final Uint8List bytes;
  final Map<String, Object?> json;

  static Map<String, Object?> _decode(Uint8List bytes) =>
      (jsonDecode(utf8.decode(bytes, allowMalformed: true)) as Map)
          .cast<String, Object?>();
}

/// Minimal Xtream Codes API client, built for very large playlists: lists are
/// streamed entry by entry instead of being decoded in one block.
class XtreamClient {
  XtreamClient(
    this.credentials, {
    HttpClient? httpClient,
    this.retries = 3,
    this.userAgent = defaultUserAgent,
    this.referer,
    String? proxy,
  }) : _http = httpClient ?? (_defaultClient()..through(proxy));

  final XtreamCredentials credentials;
  final int retries;
  final String userAgent;
  final String? referer;
  final HttpClient _http;

  static HttpClient _defaultClient() => HttpClient()
    ..connectionTimeout = const Duration(seconds: 15)
    ..idleTimeout = const Duration(seconds: 30)
    ..autoUncompress = true;

  Uri _api([String? action, Map<String, String> extra = const {}]) =>
      credentials.server.replace(
        pathSegments: [...credentials.server.pathSegments, 'player_api.php'],
        queryParameters: {
          'username': credentials.username,
          'password': credentials.password,
          'action': ?action,
          ...extra,
        },
      );

  static String _action(ContentKind kind, {required bool categories}) =>
      switch ((kind, categories)) {
        (ContentKind.live, true) => 'get_live_categories',
        (ContentKind.movie, true) => 'get_vod_categories',
        (ContentKind.series, true) => 'get_series_categories',
        (ContentKind.live, false) => 'get_live_streams',
        (ContentKind.movie, false) => 'get_vod_streams',
        (ContentKind.series, false) => 'get_series',
        (ContentKind.episode, _) => throw ArgumentError(
          'Xtream lists have no episode kind',
        ),
      };

  /// Account and server information (`user_info`, `server_info`).
  Future<Map<String, Object?>> accountInfo() async {
    final body = await _withRetry(() async {
      final response = await _get(_api());
      return utf8.decode(await _readAll(response), allowMalformed: true);
    });
    final decoded = jsonDecode(body);
    if (decoded is! Map) throw XtreamException('Unexpected account response');
    final info = decoded.cast<String, Object?>();
    final user = info['user_info'];
    if (user is Map && (user['auth'] == 0 || user['auth'] == '0')) {
      throw XtreamException('Authentication refused', statusCode: 401);
    }
    return info;
  }

  /// The subscription: end date, connections.
  Future<XtreamAccount> account() async =>
      XtreamAccount.fromJson(await accountInfo());

  /// Details and episodes of one series.
  Future<SeriesDetails> seriesInfo(String seriesId) async =>
      SeriesDetails.fromJson(
        await _object(_api('get_series_info', {'series_id': seriesId})),
      );

  /// Details of one movie.
  Future<MovieDetails> movieInfo(String movieId) async => MovieDetails.fromJson(
    await _object(_api('get_vod_info', {'vod_id': movieId})),
  );

  /// The next programmes of a live channel (short guide), as the server
  /// knows them. Titles and descriptions come base64-encoded.
  Future<List<EpgProgramme>> shortEpg(String streamId, {int limit = 24}) async {
    final json = await _object(
      _api('get_short_epg', {'stream_id': streamId, 'limit': '$limit'}),
    );
    final listings = json['epg_listings'];
    if (listings is! List) return const [];
    String? text(Object? v) {
      final s = asString(v);
      if (s == null || s.isEmpty) return null;
      try {
        return utf8.decode(base64.decode(s), allowMalformed: true).trim();
      } on FormatException {
        return s.trim();
      }
    }

    DateTime? time(Object? v) {
      final seconds = asInt(v);
      return seconds == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(seconds * 1000, isUtc: true);
    }

    return [
      for (final l in listings.whereType<Map<Object?, Object?>>())
        if ((time(l['start_timestamp']), time(l['stop_timestamp']))
            case (final DateTime start, final DateTime stop)
            when stop.isAfter(start))
          EpgProgramme(
            start: start,
            stop: stop,
            title: text(l['title']) ?? '',
            description: text(l['description']),
          ),
    ];
  }

  /// URL of the full XMLTV guide of the account.
  Uri get xmltvUrl => credentials.xmltvUrl;

  Future<Map<String, Object?>> _object(Uri uri) async {
    final body = await _withRetry(() async {
      final response = await _get(uri);
      return utf8.decode(await _readAll(response), allowMalformed: true);
    });
    final decoded = jsonDecode(body);
    // Unknown ids give `[]` on most servers.
    return decoded is Map ? decoded.cast<String, Object?>() : const {};
  }

  /// Categories of [kind] (small lists, decoded at once).
  Future<List<Map<String, Object?>>> categories(ContentKind kind) =>
      _withRetry(() async {
        final out = <Map<String, Object?>>[];
        await for (final e in _entries(_action(kind, categories: true))) {
          out.add(e.json);
        }
        return out;
      });

  /// Entries of [kind], streamed one by one. Retried only if the failure
  /// happens before the first entry; a failure later is reported to the
  /// caller, which keeps its previous data.
  Stream<RawEntry> entries(ContentKind kind) async* {
    final action = _action(kind, categories: false);
    var attempt = 0;
    while (true) {
      var emitted = false;
      try {
        await for (final e in _entries(action)) {
          emitted = true;
          yield e;
        }
        return;
      } catch (e) {
        attempt++;
        if (emitted || attempt > retries || !_isRetryable(e)) rethrow;
        await Future<void>.delayed(_backoff(attempt));
      }
    }
  }

  Stream<RawEntry> _entries(String action) async* {
    final response = await _get(_api(action));
    await for (final bytes in splitJsonArrayObjects(response)) {
      yield RawEntry(bytes);
    }
  }

  /// Playback URL of a live channel, movie or episode.
  Uri streamUrl(ContentKind kind, String id, {String? container}) {
    return credentials.streamUrl(kind, id, container: container);
  }

  Future<HttpClientResponse> _get(Uri uri) async {
    final request = await _http.getUrl(uri);
    request.headers.set(HttpHeaders.userAgentHeader, userAgent);
    if (referer case final r?) {
      request.headers.set(HttpHeaders.refererHeader, r);
    }
    request.headers.set(HttpHeaders.acceptEncodingHeader, 'gzip');
    final response = await request.close();
    if (response.statusCode != 200) {
      await response.drain<void>();
      throw XtreamException(
        'HTTP ${response.statusCode} for ${_redact(uri)}',
        statusCode: response.statusCode,
      );
    }
    return response;
  }

  static Future<Uint8List> _readAll(Stream<List<int>> s) async {
    final b = BytesBuilder(copy: false);
    await for (final chunk in s) {
      b.add(chunk);
    }
    return b.takeBytes();
  }

  Future<T> _withRetry<T>(Future<T> Function() run) async {
    var attempt = 0;
    while (true) {
      try {
        return await run();
      } catch (e) {
        attempt++;
        if (attempt > retries || !_isRetryable(e)) rethrow;
        await Future<void>.delayed(_backoff(attempt));
      }
    }
  }

  static bool _isRetryable(Object e) => switch (e) {
    XtreamException(:final statusCode) =>
      statusCode == null || statusCode == 429 || statusCode >= 500,
    SocketException() || HttpException() || TimeoutException() => true,
    _ => false,
  };

  static Duration _backoff(int attempt) =>
      Duration(milliseconds: 500 * (1 << (attempt - 1)));

  /// URL with the password hidden, for logs and error messages.
  String _redact(Uri uri) => uri
      .toString()
      .replaceAll(credentials.password, '***')
      .replaceAll(Uri.encodeQueryComponent(credentials.password), '***');

  void close() => _http.close(force: true);
}
