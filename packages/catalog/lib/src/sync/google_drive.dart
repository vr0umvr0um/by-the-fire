import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// The app's Google Cloud client ("TVs and Limited Input devices"): one
/// client for the computer, the phone and the TV, signed in by a code
/// typed on another screen. For such installed apps the secret is not a
/// secret (Google says so); it is given at build time all the same.
class GoogleClient {
  const GoogleClient({required this.id, required this.secret});

  final String id;
  final String secret;

  bool get isConfigured => id.isNotEmpty && secret.isNotEmpty;
}

/// Error of Google sign-in or of Drive. [signedOut]: the access was taken
/// back (or expired): sign in again. [offline]: Google could not be
/// reached (no network, or a connection cut, as when the app waits in the
/// background): worth trying again.
class GoogleException implements Exception {
  GoogleException(this.message, {this.signedOut = false, this.offline = false});

  final String message;
  final bool signedOut;
  final bool offline;

  @override
  String toString() => 'GoogleException: $message';
}

/// What to show while signing in: open [url] on a phone or a computer and
/// type [code].
class DeviceCode {
  const DeviceCode({
    required this.code,
    required this.url,
    required this.deviceCode,
    required this.expiresAt,
    required this.interval,
  });

  final String code;
  final String url;
  final String deviceCode;
  final DateTime expiresAt;
  final Duration interval;
}

/// Google sign-in for limited-input devices and access tokens. Only the
/// files the app created are asked for (`drive.file`): the app can read
/// nothing else of the Drive. (`drive.appdata`, the hidden folder, is
/// refused by Google to this kind of sign-in: « Invalid device flow
/// scope ».)
class GoogleAuth {
  GoogleAuth(
    this.client, {
    HttpClient? http,
    this.accountsBase = 'https://oauth2.googleapis.com',
  }) : _http = http ?? HttpClient();

  static const scope = 'https://www.googleapis.com/auth/drive.file';

  final GoogleClient client;
  final String accountsBase;
  final HttpClient _http;

  String? _access;
  DateTime _accessUntil = DateTime(0);

  /// First step of signing in: the code to type elsewhere.
  Future<DeviceCode> start() async {
    final json = await _post('/device/code', {
      'client_id': client.id,
      'scope': scope,
    });
    return DeviceCode(
      code: json['user_code'] as String,
      url: (json['verification_url'] ?? json['verification_uri']) as String,
      deviceCode: json['device_code'] as String,
      expiresAt: DateTime.now().add(
        Duration(seconds: (json['expires_in'] as num).toInt()),
      ),
      interval: Duration(seconds: (json['interval'] as num? ?? 5).toInt()),
    );
  }

  /// Waits until the code is typed and accepted; returns the refresh
  /// token, to keep in the device's secure storage. Stops (with null) when
  /// [cancelled] completes.
  Future<String?> finish(DeviceCode code, {Future<void>? cancelled}) async {
    var stop = false;
    unawaited(cancelled?.then((_) => stop = true));
    var interval = code.interval;
    while (!stop) {
      if (DateTime.now().isAfter(code.expiresAt)) {
        throw GoogleException('Le code a expiré. Recommence.');
      }
      await Future<void>.delayed(interval);
      if (stop) break;
      final int status;
      final Map<String, Object?> json;
      try {
        (status, json) = await _postRaw('/token', {
          'client_id': client.id,
          'client_secret': client.secret,
          'device_code': code.deviceCode,
          'grant_type': 'urn:ietf:params:oauth:grant-type:device_code',
        });
      } on GoogleException catch (e) {
        // On a phone, the code is typed in the browser while the app waits
        // in the background, where the system may cut its connections:
        // keep asking until the code expires.
        if (e.offline) continue;
        rethrow;
      }
      if (status == 200) {
        _keep(json);
        return json['refresh_token'] as String;
      }
      switch (json['error']) {
        case 'authorization_pending':
          continue;
        case 'slow_down':
          interval += const Duration(seconds: 5);
        case 'access_denied':
          throw GoogleException('Accès refusé sur la page Google.');
        case 'expired_token':
          throw GoogleException('Le code a expiré. Recommence.');
        default:
          throw GoogleException(
            'Connexion refusée par Google (${json['error']}).',
          );
      }
    }
    return null;
  }

  /// A valid access token, renewed from [refreshToken] when needed.
  Future<String> accessToken(String refreshToken) async {
    final access = _access;
    if (access != null && DateTime.now().isBefore(_accessUntil)) return access;
    final (status, json) = await _postRaw('/token', {
      'client_id': client.id,
      'client_secret': client.secret,
      'refresh_token': refreshToken,
      'grant_type': 'refresh_token',
    });
    if (status != 200) {
      final code = json['error'] ?? status;
      // Too many requests or Google in trouble: the access itself holds.
      if (status == 429 || status >= 500) {
        throw GoogleException('Google ne répond pas pour l’instant ($code).');
      }
      throw GoogleException(
        'Google refuse l’accès ($code) : reconnecte-toi.',
        signedOut: true,
      );
    }
    return _keep(json);
  }

  String _keep(Map<String, Object?> json) {
    final token = json['access_token'] as String;
    _access = token;
    final seconds = (json['expires_in'] as num? ?? 3600).toInt();
    // A minute of margin: never sent just as it expires.
    _accessUntil = DateTime.now().add(Duration(seconds: seconds - 60));
    return token;
  }

  /// Forgets the access here (the account keeps its data).
  void forget() {
    _access = null;
    _accessUntil = DateTime(0);
  }

  Future<Map<String, Object?>> _post(
    String path,
    Map<String, String> form,
  ) async {
    final (status, json) = await _postRaw(path, form);
    if (status != 200) {
      // Google's own words say what to fix (client type, consent screen).
      final why = json['error_description'];
      throw GoogleException(
        'Google refuse la connexion (${json['error'] ?? status}'
        '${why is String && why.isNotEmpty ? ' : $why' : ''}).',
      );
    }
    return json;
  }

  Future<(int, Map<String, Object?>)> _postRaw(
    String path,
    Map<String, String> form,
  ) async {
    try {
      final request = await _http.postUrl(Uri.parse('$accountsBase$path'));
      request.headers.contentType = ContentType(
        'application',
        'x-www-form-urlencoded',
        charset: 'utf-8',
      );
      request.write(Uri(queryParameters: form).query);
      final response = await request.close();
      final body = await response.transform(utf8.decoder).join();
      final json = body.isEmpty
          ? <String, Object?>{}
          : jsonDecode(body) as Map<String, Object?>;
      return (response.statusCode, json);
    } on IOException {
      // No network, or a connection cut (socket, HTTP or TLS).
      throw GoogleException('Pas de connexion à Internet.', offline: true);
    } on FormatException {
      throw GoogleException('Réponse illisible de Google.');
    }
  }

  void close() => _http.close(force: true);
}

/// The shared file, at the root of the Drive, created by the app: the
/// only file it can see there. Shared by By The Fire TV and By The Fire
/// Tracker (same Google Cloud client). Deleted, it is written again from
/// the devices at their next synchronisation.
class DriveSyncFile {
  DriveSyncFile(
    this._token, {
    this.onRefused,
    HttpClient? http,
    this.base = 'https://www.googleapis.com',
  }) : _http = http ?? HttpClient();

  final Future<String> Function() _token;

  /// Called when Drive refuses the access token, before asking once more
  /// with a new one (it may simply have expired).
  final void Function()? onRefused;
  final String base;
  final HttpClient _http;

  /// The id of the file named [name], or null.
  Future<String?> find(String name) async {
    final uri = Uri.parse('$base/drive/v3/files').replace(
      queryParameters: {
        'spaces': 'drive',
        'q': "name = '$name' and trashed = false",
        'fields': 'files(id)',
        'orderBy': 'modifiedTime desc',
      },
    );
    final body = await _send('GET', uri);
    final files = (jsonDecode(utf8.decode(body)) as Map)['files'] as List;
    return files.isEmpty ? null : (files.first as Map)['id'] as String;
  }

  Future<List<int>> download(String id) =>
      _send('GET', Uri.parse('$base/drive/v3/files/$id?alt=media'));

  /// Writes [bytes] in the file [id], or in a new file named [name].
  /// Returns the file id.
  Future<String> upload(String name, List<int> bytes, {String? id}) async {
    if (id != null) {
      await _send(
        'PATCH',
        Uri.parse('$base/upload/drive/v3/files/$id?uploadType=media'),
        body: bytes,
      );
      return id;
    }
    const boundary = 'btf-sync-boundary';
    final metadata = jsonEncode({
      'name': name,
      'description':
          'Synchronisation de By The Fire (TV et Suivi). Ne pas renommer ; '
          'supprimé, il est recréé par les appareils.',
    });
    final body = <int>[
      ...utf8.encode(
        '--$boundary\r\n'
        'Content-Type: application/json; charset=UTF-8\r\n\r\n'
        '$metadata\r\n'
        '--$boundary\r\n'
        'Content-Type: application/octet-stream\r\n\r\n',
      ),
      ...bytes,
      ...utf8.encode('\r\n--$boundary--\r\n'),
    ];
    final answer = await _send(
      'POST',
      Uri.parse('$base/upload/drive/v3/files?uploadType=multipart&fields=id'),
      body: body,
      contentType: 'multipart/related; boundary=$boundary',
    );
    return (jsonDecode(utf8.decode(answer)) as Map)['id'] as String;
  }

  Future<List<int>> _send(
    String method,
    Uri uri, {
    List<int>? body,
    String contentType = 'application/octet-stream',
    bool again = true,
  }) async {
    final token = await _token();
    try {
      final request = await _http.openUrl(method, uri);
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      if (body != null) {
        request.headers.set(HttpHeaders.contentTypeHeader, contentType);
        request.contentLength = body.length;
        request.add(body);
      }
      final response = await request.close();
      final bytes = await response.fold<List<int>>(
        <int>[],
        (all, chunk) => all..addAll(chunk),
      );
      if (response.statusCode == 401 && again && onRefused != null) {
        onRefused!();
        return await _send(
          method,
          uri,
          body: body,
          contentType: contentType,
          again: false,
        );
      }
      if (response.statusCode == 401) {
        throw GoogleException(
          'Google Drive refuse l’accès : reconnecte-toi.',
          signedOut: true,
        );
      }
      if (response.statusCode >= 300) {
        throw GoogleException(
          'Google Drive répond mal (${response.statusCode}).',
        );
      }
      return bytes;
    } on IOException {
      // No network, or a connection cut (socket, HTTP or TLS).
      throw GoogleException('Pas de connexion à Internet.', offline: true);
    }
  }

  void close() => _http.close(force: true);
}
