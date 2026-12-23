import 'dart:convert';
import 'dart:io';

import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_tv/src/data/source_transfer.dart';
import 'package:flutter_test/flutter_test.dart';

/// Invented credentials: the tests never use real ones.
const _draft = SourceDraft(
  kind: SourceKind.xtream,
  name: 'Maison',
  uid: 'abc123',
  server: 'http://exemple.test:8080',
  username: 'utilisateur',
  password: 'motdepasse',
  guideFull: true,
  userAgent: 'VLC/3.0.20',
  proxy: '192.168.1.20:8080',
  liveHls: true,
);

void main() {
  test('the QR code says where, the code and the key', () {
    final offer = TransferOffer(
      host: '192.168.1.20',
      port: 45123,
      token: List.filled(16, 7),
      key: List.generate(32, (i) => i),
    );
    final text = offer.toUri();
    expect(text, startsWith('bythefire://send?h=192.168.1.20&p=45123&t='));
    final back = TransferOffer.parse(text)!;
    expect((back.host, back.port), ('192.168.1.20', 45123));
    expect(back.token, offer.token);
    expect(back.key, offer.key);
    expect(TransferOffer.parse('https://example.com'), isNull);
    expect(TransferOffer.parse('bythefire://send?h=x&p=1&t=AA&k=AA'), isNull);
  });

  test('a draft keeps only what its kind needs', () {
    final m3u = const SourceDraft(
      kind: SourceKind.m3u,
      m3u: 'http://exemple.test/liste.m3u',
      password: 'ignoré',
    ).toJson();
    expect(m3u.containsKey('password'), isFalse);
    final back = SourceDraft.fromJson(
      (jsonDecode(jsonEncode(_draft.toJson())) as Map).cast(),
    );
    expect(back.toJson(), _draft.toJson());
    // Never the secrets in a log.
    expect('$_draft', isNot(contains('motdepasse')));
  });

  test('the source goes to the receiver, encrypted, once', () async {
    final receiver = await SourceReceiver.start(host: '127.0.0.1');
    addTearDown(receiver.close);
    await sendSource(receiver.offer, _draft);
    final got = await receiver.received;
    expect(got.toJson(), _draft.toJson());
    // Done: it no longer listens.
    await expectLater(
      sendSource(receiver.offer, _draft),
      throwsA(isA<TransferException>()),
    );
  });

  test('what travels cannot be read without the key', () async {
    final receiver = await SourceReceiver.start(host: '127.0.0.1');
    addTearDown(receiver.close);
    // Listening on the wire: the request as the phone sends it.
    final seen = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => seen.close(force: true));
    final body = <String>[];
    seen.listen((r) async {
      body.add(await utf8.decoder.bind(r).join());
      await r.response.close();
    });
    await sendSource(
      TransferOffer(
        host: '127.0.0.1',
        port: seen.port,
        token: receiver.offer.token,
        key: receiver.offer.key,
      ),
      _draft,
    );
    expect(body.single, isNot(contains('motdepasse')));
    expect(body.single, isNot(contains('utilisateur')));
    expect(body.single, isNot(contains('exemple')));
  });

  test('a wrong key is refused, and too many stop the listening', () async {
    final receiver = await SourceReceiver.start(host: '127.0.0.1');
    addTearDown(receiver.close);
    final forged = TransferOffer(
      host: receiver.offer.host,
      port: receiver.offer.port,
      token: receiver.offer.token,
      key: List.filled(32, 1),
    );
    await expectLater(
      sendSource(forged, _draft),
      throwsA(
        isA<TransferException>().having(
          (e) => e.message,
          'message',
          contains('refusé'),
        ),
      ),
    );
    // Still listening for the right phone: refused, not unreachable.
    for (var i = 1; i < SourceReceiver.maxFailures; i++) {
      await expectLater(
        sendSource(forged, _draft),
        throwsA(
          isA<TransferException>().having(
            (e) => e.message,
            'message',
            contains('refusé'),
          ),
        ),
      );
    }
    await expectLater(receiver.received, throwsA(isA<TransferException>()));
  });

  test('a stranger without the one-time code is refused', () async {
    final receiver = await SourceReceiver.start(host: '127.0.0.1');
    addTearDown(receiver.close);
    final client = HttpClient();
    addTearDown(client.close);
    final request = await client.post(
      '127.0.0.1',
      receiver.offer.port,
      '/source',
    );
    request.write(jsonEncode({'t': 'AAAAAAAAAAAAAAAAAAAAAA', 'c': 'AAAA'}));
    final response = await request.close();
    await response.drain<void>();
    expect(response.statusCode, HttpStatus.forbidden);
  });
}
