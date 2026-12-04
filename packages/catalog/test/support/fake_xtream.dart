import 'dart:convert';
import 'dart:io';

/// Local Xtream server for tests. Lists can be changed between requests.
class FakeXtream {
  FakeXtream._(this._server) {
    _server.listen(_handle);
  }

  static Future<FakeXtream> start() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.autoCompress = true;
    return FakeXtream._(server);
  }

  final HttpServer _server;
  String username = 'user';
  String password = 'p@ss word';

  final categories = <String, List<Map<String, Object?>>>{
    'live': [],
    'vod': [],
    'series': [],
  };
  final streams = <String, List<Map<String, Object?>>>{
    'live': [],
    'vod': [],
    'series': [],
  };

  /// Short guide listings by stream id (`get_short_epg`).
  final shortEpg = <String, List<Map<String, Object?>>>{};

  /// Full guide served at `/xmltv.php`.
  String xmltv = '<tv></tv>';

  /// When set, the list for this action is cut after this many entries and
  /// the connection is closed (simulates a network failure).
  String? breakAction;
  int breakAfter = 0;
  int requests = 0;

  String get url => 'http://${_server.address.host}:${_server.port}';

  Future<void> _handle(HttpRequest request) async {
    requests++;
    final q = request.uri.queryParameters;
    final response = request.response;
    if (request.uri.path == '/xmltv.php' &&
        q['username'] == username &&
        q['password'] == password) {
      response.headers.contentType = ContentType('application', 'xml');
      response.write(xmltv);
      await response.close();
      return;
    }
    if (request.uri.path != '/player_api.php') {
      response.statusCode = 404;
      await response.close();
      return;
    }
    if (q['username'] != username || q['password'] != password) {
      response.write(
        jsonEncode({
          'user_info': {'auth': 0},
        }),
      );
      await response.close();
      return;
    }
    final action = q['action'];
    final body = switch (action) {
      null => jsonEncode({
        'user_info': {'auth': 1, 'username': username},
        'server_info': {'url': 'fake'},
      }),
      'get_live_categories' => jsonEncode(categories['live']),
      'get_vod_categories' => jsonEncode(categories['vod']),
      'get_series_categories' => jsonEncode(categories['series']),
      'get_live_streams' => jsonEncode(streams['live']),
      'get_vod_streams' => jsonEncode(streams['vod']),
      'get_series' => jsonEncode(streams['series']),
      'get_short_epg' => jsonEncode({
        'epg_listings': shortEpg[q['stream_id']] ?? [],
      }),
      _ => '[]',
    };
    response.headers.contentType = ContentType.json;
    if (action != null && action == breakAction) {
      final list = (jsonDecode(body) as List).take(breakAfter).toList();
      final partial = jsonEncode(list);
      // Announce a long body, send an unterminated array, drop the
      // connection.
      final socket = await response.detachSocket(writeHeaders: false);
      socket.write(
        'HTTP/1.1 200 OK\r\nContent-Type: application/json\r\n'
        'Content-Length: 1000000\r\n\r\n',
      );
      socket.write(partial.substring(0, partial.length - 1));
      socket.write(',{"stream_id": 1');
      await socket.flush();
      socket.destroy();
      return;
    }
    response.write(body);
    await response.close();
  }

  Future<void> close() => _server.close(force: true);
}
