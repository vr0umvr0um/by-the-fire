import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:btf_catalog/btf_catalog.dart';
import 'package:cryptography/cryptography.dart';

/// A source as the user gives it: what the form holds, or what the phone
/// sends (step 9). Holds secrets: never logged, never in the database.
class SourceDraft {
  const SourceDraft({
    required this.kind,
    this.name = '',
    this.uid,
    this.server = '',
    this.username = '',
    this.password = '',
    this.m3u = '',
    this.guideUrl,
    this.guideFull = false,
    this.userAgent,
    this.referer,
    this.proxy,
    this.liveHls = false,
  });

  factory SourceDraft.fromJson(Map<String, Object?> j) => SourceDraft(
    kind: SourceKind.values.byName(j['kind'] as String),
    name: (j['name'] as String?) ?? '',
    uid: j['uid'] as String?,
    server: (j['server'] as String?) ?? '',
    username: (j['username'] as String?) ?? '',
    password: (j['password'] as String?) ?? '',
    m3u: (j['m3u'] as String?) ?? '',
    guideUrl: j['guide'] as String?,
    guideFull: j['guideFull'] == true,
    userAgent: j['ua'] as String?,
    referer: j['referer'] as String?,
    proxy: j['proxy'] as String?,
    liveHls: j['hls'] == true,
  );

  final SourceKind kind;
  final String name;

  /// The source's identity on the other devices: its edits, favorites and
  /// progress come with it.
  final String? uid;
  final String server;
  final String username;
  final String password;

  /// M3U address (or file).
  final String m3u;
  final String? guideUrl;
  final bool guideFull;

  /// For providers that only answer a given player.
  final String? userAgent;
  final String? referer;

  /// `host:port` of an HTTP proxy.
  final String? proxy;

  /// Xtream: live channels in HLS rather than MPEG-TS.
  final bool liveHls;

  Map<String, Object?> toJson() => {
    'kind': kind.name,
    'name': name,
    'uid': ?uid,
    if (kind == SourceKind.xtream) ...{
      'server': server,
      'username': username,
      'password': password,
    } else
      'm3u': m3u,
    'guide': ?guideUrl,
    'guideFull': guideFull,
    'ua': ?userAgent,
    'referer': ?referer,
    'proxy': ?proxy,
    if (liveHls) 'hls': true,
  };

  @override
  String toString() => 'SourceDraft(${kind.name}, $name)';
}

/// What the QR code of the receiving device says: where it listens, a
/// one-time code and the key of this one transfer.
class TransferOffer {
  const TransferOffer({
    required this.host,
    required this.port,
    required this.token,
    required this.key,
  });

  final String host;
  final int port;
  final List<int> token;

  /// AES-256 key: travels by the camera, never by the network.
  final List<int> key;

  static String _b64(List<int> b) => base64Url.encode(b).replaceAll('=', '');

  static List<int> _unb64(String s) =>
      base64Url.decode(s.padRight((s.length + 3) ~/ 4 * 4, '='));

  /// `bythefire://send?h=192.168.1.20&p=45123&t=…&k=…`
  String toUri() => Uri(
    scheme: 'bythefire',
    host: 'send',
    queryParameters: {
      'h': host,
      'p': '$port',
      't': _b64(token),
      'k': _b64(key),
    },
  ).toString();

  static TransferOffer? parse(String text) {
    final uri = Uri.tryParse(text.trim());
    if (uri == null || uri.scheme != 'bythefire' || uri.host != 'send') {
      return null;
    }
    final q = uri.queryParameters;
    final port = int.tryParse(q['p'] ?? '');
    final host = q['h'];
    try {
      final token = _unb64(q['t'] ?? '');
      final key = _unb64(q['k'] ?? '');
      if (host == null || port == null || token.length != 16) return null;
      if (key.length != 32) return null;
      return TransferOffer(host: host, port: port, token: token, key: key);
    } on FormatException {
      return null;
    }
  }
}

/// Why a transfer did not happen, in words for the user.
class TransferException implements Exception {
  const TransferException(this.message);

  final String message;

  @override
  String toString() => message;
}

final _cipher = AesGcm.with256bits();
final _random = Random.secure();

List<int> _randomBytes(int n) => [
  for (var i = 0; i < n; i++) _random.nextInt(256),
];

/// The address of this device on the local network (Wi-Fi or cable):
/// a private IPv4 address, else any one that is not the loopback.
Future<String?> localAddress() async {
  final addresses = [
    for (final i in await NetworkInterface.list(type: InternetAddressType.IPv4))
      ...i.addresses,
  ].where((a) => !a.isLoopback).toList();
  bool private(InternetAddress a) {
    final b = a.rawAddress;
    return b[0] == 10 ||
        (b[0] == 192 && b[1] == 168) ||
        (b[0] == 172 && b[1] >= 16 && b[1] <= 31);
  }

  return (addresses.where(private).firstOrNull ?? addresses.firstOrNull)
      ?.address;
}

/// The receiving side: listens on the local network while its QR code is
/// shown, takes one source, then stops.
class SourceReceiver {
  SourceReceiver._(this._server, this.offer) {
    // Closed with no one waiting: not an error to report.
    _received.future.ignore();
  }

  final HttpServer _server;
  final TransferOffer offer;
  final _received = Completer<SourceDraft>();
  var _failures = 0;

  /// Wrong sends tolerated before stopping (a guess, an old QR code).
  static const maxFailures = 5;

  /// Starts listening; [host] is found when not given (tests).
  static Future<SourceReceiver> start({String? host}) async {
    final address = host ?? await localAddress();
    if (address == null) {
      throw const TransferException(
        'Aucun réseau local : connecte cet appareil au Wi-Fi.',
      );
    }
    final server = await HttpServer.bind(InternetAddress.anyIPv4, 0);
    final receiver = SourceReceiver._(
      server,
      TransferOffer(
        host: address,
        port: server.port,
        token: _randomBytes(16),
        key: _randomBytes(32),
      ),
    );
    server.listen(receiver._handle);
    return receiver;
  }

  /// The source, once a phone sent it.
  Future<SourceDraft> get received => _received.future;

  Future<void> close() async {
    await _server.close(force: true);
    if (!_received.isCompleted) {
      _received.completeError(const TransferException('Envoi annulé.'));
    }
  }

  Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    var stop = false;
    try {
      if (request.method != 'POST' ||
          request.uri.path != '/source' ||
          _received.isCompleted) {
        response.statusCode = HttpStatus.notFound;
        return;
      }
      final body = await _readBody(request, limit: 64 * 1024);
      final draft = await _open(body);
      if (draft == null) {
        response.statusCode = HttpStatus.forbidden;
        stop = ++_failures >= maxFailures;
        return;
      }
      response.statusCode = HttpStatus.ok;
      _received.complete(draft);
      // One source only: no one else is heard.
      stop = true;
    } on Object {
      response.statusCode = HttpStatus.badRequest;
    } finally {
      await response.close();
      // After the answer: the phone hears it before the end.
      if (stop) await close();
    }
  }

  Future<SourceDraft?> _open(String body) async {
    final Map<String, Object?> envelope;
    try {
      envelope = (jsonDecode(body) as Map).cast();
    } on Object {
      return null;
    }
    final token = TransferOffer._unb64(envelope['t'] as String? ?? '');
    if (!_same(token, offer.token)) return null;
    try {
      final box = SecretBox.fromConcatenation(
        TransferOffer._unb64(envelope['c'] as String? ?? ''),
        nonceLength: 12,
        macLength: 16,
      );
      final clear = await _cipher.decrypt(
        box,
        secretKey: SecretKey(offer.key),
        aad: offer.token,
      );
      return SourceDraft.fromJson(
        (jsonDecode(utf8.decode(clear)) as Map).cast(),
      );
    } on Object {
      return null;
    }
  }
}

bool _same(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  var d = 0;
  for (var i = 0; i < a.length; i++) {
    d |= a[i] ^ b[i];
  }
  return d == 0;
}

Future<String> _readBody(HttpRequest request, {required int limit}) async {
  final bytes = <int>[];
  await for (final chunk in request) {
    bytes.addAll(chunk);
    if (bytes.length > limit) throw const FormatException('Trop long');
  }
  return utf8.decode(bytes);
}

/// The sending side: encrypts [draft] with the key of [offer] and sends it
/// to the device that shows the QR code.
Future<void> sendSource(TransferOffer offer, SourceDraft draft) async {
  final box = await _cipher.encrypt(
    utf8.encode(jsonEncode(draft.toJson())),
    secretKey: SecretKey(offer.key),
    nonce: _randomBytes(12),
    aad: offer.token,
  );
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
  try {
    final request = await client
        .post(offer.host, offer.port, '/source')
        .timeout(const Duration(seconds: 10));
    request.headers.contentType = ContentType.json;
    request.write(
      jsonEncode({
        't': TransferOffer._b64(offer.token),
        'c': TransferOffer._b64(box.concatenation()),
      }),
    );
    final response = await request.close().timeout(const Duration(seconds: 10));
    await response.drain<void>();
    if (response.statusCode != HttpStatus.ok) {
      throw const TransferException(
        'L’autre appareil a refusé l’envoi : affiche un nouveau QR code.',
      );
    }
  } on TransferException {
    rethrow;
  } on Object {
    throw const TransferException(
      'Appareil injoignable : les deux doivent être sur le même Wi-Fi.',
    );
  } finally {
    client.close(force: true);
  }
}
