import 'dart:convert';
import 'dart:io';

import 'package:btf_catalog/btf_catalog.dart';
import 'package:test/test.dart';

/// A tiny Google: device sign-in, tokens, and a hidden Drive folder.
class FakeGoogle {
  FakeGoogle._(this._server) {
    _server.listen(_handle);
  }

  static Future<FakeGoogle> start() async =>
      FakeGoogle._(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));

  final HttpServer _server;
  final files = <String, ({String name, List<int> bytes})>{};
  var _next = 0;
  var pendingPolls = 1;

  /// Sign-in polls whose connection is cut, as when a phone puts the app
  /// in the background while the code is typed in the browser.
  var droppedPolls = 0;
  var tokensGiven = 0;
  var refusals = 0;
  String validToken = 'access-1';

  String get base => 'http://127.0.0.1:${_server.port}';

  Future<void> close() => _server.close(force: true);

  Future<void> _handle(HttpRequest request) async {
    final body = await request.fold<List<int>>([], (a, c) => a..addAll(c));
    final path = request.uri.path;
    final response = request.response;
    void json(Object value, [int status = 200]) => response
      ..statusCode = status
      ..headers.contentType = ContentType.json
      ..write(jsonEncode(value));

    if (path == '/device/code') {
      // The one Drive scope Google allows to a sign-in by code.
      expect(
        Uri.splitQueryString(utf8.decode(body))['scope'],
        'https://www.googleapis.com/auth/drive.file',
      );
      json({
        'device_code': 'dev',
        'user_code': 'ABCD-EFGH',
        'verification_url': 'https://www.google.com/device',
        'expires_in': 60,
        'interval': 0,
      });
    } else if (path == '/token') {
      final form = Uri.splitQueryString(utf8.decode(body));
      if (form['grant_type'] != 'refresh_token' && droppedPolls > 0) {
        droppedPolls--;
        (await response.detachSocket()).destroy();
        return;
      }
      if (form['grant_type'] == 'refresh_token') {
        if (form['refresh_token'] != 'refresh') {
          json({'error': 'invalid_grant'}, 400);
        } else {
          tokensGiven++;
          json({'access_token': validToken, 'expires_in': 3600});
        }
      } else if (pendingPolls-- > 0) {
        json({'error': 'authorization_pending'}, 428);
      } else {
        tokensGiven++;
        json({
          'access_token': validToken,
          'refresh_token': 'refresh',
          'expires_in': 3600,
        });
      }
    } else if (request.headers.value('authorization') != 'Bearer $validToken') {
      refusals++;
      json({'error': 'unauthorized'}, 401);
    } else if (path == '/drive/v3/files' && request.method == 'GET') {
      expect(request.uri.queryParameters['spaces'], 'drive');
      final name = RegExp("name = '([^']+)'")
          .firstMatch(request.uri.queryParameters['q']!)![1];
      json({
        'files': [
          for (final MapEntry(:key, :value) in files.entries)
            if (value.name == name) {'id': key},
        ],
      });
    } else if (path.startsWith('/drive/v3/files/')) {
      final file = files[path.split('/').last];
      if (file == null) {
        json({'error': 'not found'}, 404);
      } else {
        response.add(file.bytes);
      }
    } else if (path.startsWith('/upload/drive/v3/files/') &&
        request.method == 'PATCH') {
      final id = path.split('/').last;
      files[id] = (name: files[id]!.name, bytes: body);
      json({'id': id});
    } else if (path == '/upload/drive/v3/files' && request.method == 'POST') {
      final text = latin1.decode(body);
      final metadata = RegExp(r'\{[^}]*\}').firstMatch(text)![0]!;
      // At the root of the Drive, not in the hidden folder.
      expect(jsonDecode(metadata)['parents'], isNull);
      final start = text.indexOf('\r\n\r\n', text.indexOf('octet-stream')) + 4;
      final end = text.lastIndexOf('\r\n--');
      final id = 'file${_next++}';
      files[id] = (
        name: jsonDecode(metadata)['name'] as String,
        bytes: body.sublist(start, end),
      );
      json({'id': id});
    } else {
      json({'error': 'unknown $path'}, 404);
    }
    await response.close();
  }
}

void main() {
  group('merge', () {
    String v(Object value) => canonicalJson(value);

    test('the latest change wins, element by element', () {
      final m = mergeSync(
        local: {'a': v(1), 'b': v(2)},
        base: {'a': SyncEntry(v(0), 10), 'b': SyncEntry(v(0), 10)},
        remote: {'a': SyncEntry(v(9), 50), 'b': SyncEntry(v(0), 10)},
        now: 40,
      );
      // "a" changed here at 40, elsewhere at 50: elsewhere wins.
      expect(m.merged['a'], SyncEntry(v(9), 50));
      expect(m.apply, {'a': v(9)});
      // "b" changed only here.
      expect(m.merged['b'], SyncEntry(v(2), 40));
    });

    test('deletions travel, missing elements are put back', () {
      final m = mergeSync(
        local: {'kept': v(1), 'lost': v(2)},
        base: {
          'kept': SyncEntry(v(1), 10),
          'lost': SyncEntry(v(2), 10),
          'gone': SyncEntry(v(3), 10),
        },
        // "lost" was overwritten by another device writing at the same
        // time; "kept" was deleted elsewhere.
        remote: {'kept': SyncEntry(null, 20), 'gone': SyncEntry(v(3), 10)},
        now: 30,
      );
      expect(m.apply, {'kept': null});
      expect(m.merged['lost'], SyncEntry(v(2), 10));
      // "gone" was deleted here.
      expect(m.merged['gone'], SyncEntry(null, 30));
    });

    test('elements of a source this device lacks wait for it', () {
      final m = mergeSync(
        local: {},
        base: {'other': SyncEntry(v(1), 10)},
        remote: {'other': SyncEntry(v(1), 10), 'new': SyncEntry(v(2), 20)},
        now: 30,
        inScope: (k) => false,
      );
      expect(m.apply, isEmpty);
      expect(m.merged['other'], SyncEntry(v(1), 10));
    });

    test('elements of a newer version are kept for it, never deleted', () {
      final store = CatalogStore.inMemory();
      addTearDown(store.close);
      const future = 'future:["x"]';
      expect(store.syncInScope(future), isFalse);
      expect(store.syncInScope('loved:["tv",1]'), isTrue);
      var remote = {future: SyncEntry(v(1), 10)};
      var base = <String, SyncEntry>{};
      // Two synchronisations in a row, the base saved as the engine does.
      for (final now in [20, 30]) {
        final m = mergeSync(
          local: store.syncElements().values,
          base: base,
          remote: remote,
          now: now,
          inScope: store.syncInScope,
        );
        expect(m.apply, isEmpty);
        expect(m.merged[future], SyncEntry(v(1), 10));
        remote = m.merged;
        base = {
          for (final e in m.merged.entries)
            if (store.syncInScope(e.key)) e.key: e.value,
        };
      }
    });

    test('a source removed elsewhere stays here; old deletions go', () {
      final m = mergeSync(
        local: {'source': v('tv')},
        base: {'source': SyncEntry(v('tv'), 10)},
        remote: {'source': SyncEntry(null, 20), 'old': SyncEntry(null, 0)},
        now: const Duration(days: 365).inMilliseconds,
        keepOnDelete: (k) => k == 'source',
      );
      expect(m.apply, isEmpty);
      expect(m.merged['source']!.value, v('tv'));
      expect(m.merged.containsKey('old'), isFalse);
    });

    test('without a base, the shared file wins over what it knows', () {
      final m = mergeSync(
        local: {'gone': v(1), 'old': v(2), 'mine': v(3), 'played': v(4)},
        localTimes: {'played': 25},
        base: {},
        remote: {
          'gone': SyncEntry(null, 10),
          'old': SyncEntry(v(9), 10),
          'played': SyncEntry(v(8), 20),
        },
        now: 30,
      );
      expect(m.apply, {'gone': null, 'old': v(9)});
      expect(m.merged['gone'], SyncEntry(null, 10));
      expect(m.merged['old'], SyncEntry(v(9), 10));
      expect(m.merged['mine'], SyncEntry(v(3), 30));
      // It has its own date: the latest still wins.
      expect(m.merged['played'], SyncEntry(v(4), 25));
    });
  });

  group('two devices', () {
    late FakeGoogle google;
    late Directory dir;
    late File playlist;
    final stores = <CatalogStore>[];

    setUp(() async {
      google = await FakeGoogle.start();
      dir = await Directory.systemTemp.createTemp('btf');
      playlist = File('${dir.path}/list.m3u');
      await playlist.writeAsString(
        [
          '#EXTM3U',
          '#EXTINF:-1 group-title="FR| GENERAL",FR| TF1 HD',
          'http://x/live/1.ts',
          '#EXTINF:-1 group-title="FR| GENERAL",FR| France 2',
          'http://x/live/2.ts',
          '#EXTINF:-1 group-title="FR| SPORT",FR| Eurosport 1',
          'http://x/live/3.ts',
          '#EXTINF:-1 group-title="FR| FILMS",FR| Inception (2010)',
          'http://x/movie/4.mkv',
        ].join('\n'),
      );
    });

    tearDown(() async {
      for (final s in stores) {
        s.close();
      }
      stores.clear();
      await google.close();
      await dir.delete(recursive: true);
    });

    CatalogStore device() => CatalogStore.inMemory()..let(stores.add);

    Future<int> addSource(CatalogStore store, {String? uid}) async {
      final id = store.addSource(
        kind: SourceKind.m3u,
        name: 'Ma playlist',
        url: playlist.path,
        uid: uid,
      );
      await M3uImporter(
        store: store,
        sourceId: id,
        location: playlist.path,
      ).run();
      return id;
    }

    Future<SyncReport> sync(CatalogStore store, {DateTime? at, String? path}) {
      final auth = GoogleAuth(
        const GoogleClient(id: 'id', secret: 'secret'),
        accountsBase: google.base,
      );
      final drive = DriveSyncFile(
        () => auth.accessToken('refresh'),
        onRefused: auth.forget,
        base: google.base,
      );
      return SyncEngine(store, drive, path: path).run(now: at);
    }

    CatalogItem channel(CatalogStore s, int source, String title) => s
        .items(source, ContentKind.live, includeHidden: true)
        .firstWhere((i) => i.title == title);

    test('a database file is merged off the UI isolate', () async {
      final path = '${dir.path}/a.db';
      final a = CatalogStore.open(path)..let(stores.add);
      final tv = await addSource(a);
      a.setFavorite(
        tv,
        ContentKind.live,
        channel(a, tv, 'France 2').externalId,
        true,
      );
      expect((await sync(a, path: path)).uploaded, isTrue);
      final b = device();
      await sync(b);
      final tvB = await addSource(b, uid: b.pendingSources().single.uid);
      expect((await sync(b)).applied, greaterThan(0));
      expect(
        b.isFavorite(
          tvB,
          ContentKind.live,
          channel(b, tvB, 'France 2').externalId,
        ),
        isTrue,
      );
      // Back on A: nothing new, and the base saved by the isolate holds.
      final again = await sync(a, path: path);
      expect(again.applied, 0);
      expect(again.uploaded, isFalse);
    });

    test('share edits, favorites, progress, journal and groups', () async {
      final a = device();
      final tv = await addSource(a);
      a.renameItems([channel(a, tv, 'TF1')], 'TF1 Paris');
      final sport = a
          .categories(tv, ContentKind.live)
          .firstWhere((c) => c.name == 'FR| SPORT')
          .externalId;
      a.setCategoryHidden(tv, ContentKind.live, sport, true);
      a.setFavorite(
        tv,
        ContentKind.live,
        channel(a, tv, 'France 2').externalId,
        true,
      );
      final group = a.createGroup(ContentKind.live, 'Mes chaînes');
      a.addToGroup(group, channel(a, tv, 'France 2'));
      a.watchThreshold = 0.85;
      final film = a.items(tv, ContentKind.movie).single;
      a.saveProgress(
        PlaybackProgress(
          sourceId: tv,
          kind: ContentKind.movie,
          externalId: film.externalId,
          groupKey: film.groupKey,
          position: const Duration(minutes: 42),
          duration: const Duration(minutes: 148),
          updatedAt: DateTime(2026, 12, 5, 21),
        ),
      );
      a.setManualMatch(
        [film.groupKey],
        const TmdbCandidate(
          id: 27205,
          title: 'Inception',
          originalTitle: 'Inception',
        ),
      );
      a.logWatch(
        const WatchTarget.movie(27205),
        device: 'pc',
        title: 'Inception',
      );
      final report = await sync(a);
      expect(report.uploaded, isTrue);
      expect(google.files, hasLength(1));
      // Never the M3U address: it may hold the password.
      final shared = utf8.decode(gzip.decode(google.files.values.first.bytes));
      expect(shared, isNot(contains(playlist.path.replaceAll(r'\', r'\\'))));
      expect(shared, contains('Ma playlist'));

      // A new device: what does not need the source comes at once.
      final b = device();
      final first = await sync(b);
      expect(first.pending, 1);
      expect(b.watchThreshold, 0.85);
      expect(b.watchHistory().single.title, 'Inception');
      expect(b.customGroups(ContentKind.live).single.name, 'Mes chaînes');
      final pending = b.pendingSources().single;
      expect(pending.name, 'Ma playlist');
      expect(pending.kind, SourceKind.m3u);

      // Once its credentials are entered here, the rest follows.
      b.addSource(kind: SourceKind.m3u, name: 'autre', url: 'y'); // id shift
      final tvB = await addSource(b, uid: pending.uid);
      expect((await sync(b)).pending, 0);
      expect(channel(b, tvB, 'TF1 Paris').renamed, isTrue);
      expect(
        b.categories(tvB, ContentKind.live).map((c) => c.name),
        isNot(contains('FR| SPORT')),
      );
      expect(b.favoriteChannels(tvB).single.title, 'France 2');
      final groupB = b.customGroups(ContentKind.live).single.id;
      expect(b.groupItems(groupB).single.title, 'France 2');
      expect(b.sources().firstWhere((s) => s.id == tvB).name, 'Ma playlist');
      final filmB = b.items(tvB, ContentKind.movie).single;
      final resume = b.progress(tvB, ContentKind.movie, filmB.externalId)!;
      expect(resume.position, const Duration(minutes: 42));
      expect(resume.updatedAt, DateTime(2026, 12, 5, 21));
      expect(b.hasManualMatch(filmB.groupKey), isTrue);
    });

    test('changes go both ways; the latest wins', () async {
      final a = device();
      final tv = await addSource(a);
      await sync(a);
      final b = device();
      final uid = b.pendingSourcesAfter(await sync(b)).single.uid;
      final tvB = await addSource(b, uid: uid);
      await sync(b);

      final t0 = DateTime(2026, 12, 5, 10);
      // Both rename France 2 while apart; B does it later.
      a.renameItems([channel(a, tv, 'France 2')], 'France 2 (A)');
      await sync(a, at: t0);
      b.renameItems([channel(b, tvB, 'France 2')], 'France 2 (B)');
      b.setFavorite(
        tvB,
        ContentKind.live,
        channel(b, tvB, 'TF1').externalId,
        true,
      );
      await sync(b, at: t0.add(const Duration(minutes: 1)));
      await sync(a, at: t0.add(const Duration(minutes: 2)));
      expect(channel(a, tv, 'France 2 (B)').renamed, isTrue);
      expect(a.favoriteChannels(tv).single.title, 'TF1');

      // Taking a favorite back travels too.
      a.setFavorite(
        tv,
        ContentKind.live,
        channel(a, tv, 'TF1').externalId,
        false,
      );
      await sync(a, at: t0.add(const Duration(minutes: 3)));
      await sync(b, at: t0.add(const Duration(minutes: 4)));
      expect(b.favoriteChannels(tvB), isEmpty);
    });

    test(
      'a watch deleted or moved on one device follows on the others',
      () async {
        const inception = WatchTarget.movie(27205);
        final a = device();
        final first = a.logWatch(
          inception,
          device: 'pc',
          title: 'Inception',
          at: DateTime(2026, 1, 10, 12),
        );
        final second = a.logWatch(
          inception,
          device: 'pc',
          title: 'Inception',
          at: DateTime(2026, 3, 10, 12),
        );
        final t0 = DateTime(2026, 12, 5, 10);
        await sync(a, at: t0);
        final b = device();
        await sync(b, at: t0.add(const Duration(minutes: 1)));
        expect(b.watches(inception), hasLength(2));

        a.deleteWatch(first.id);
        a.moveWatch(second.id, DateTime(2026, 2, 10, 12));
        await sync(a, at: t0.add(const Duration(minutes: 2)));
        await sync(b, at: t0.add(const Duration(minutes: 3)));
        expect(b.watches(inception).map((e) => e.at), [
          DateTime(2026, 2, 10, 12),
        ]);
        expect(b.watchState(inception), isTrue);
      },
    );

    test('a device that lost its base brings back nothing deleted', () async {
      const inception = WatchTarget.movie(27205);
      const heat = WatchTarget.movie(949);
      final a = device();
      final watch = a.logWatch(inception, device: 'pc', title: 'Inception');
      a.setRating(TmdbKind.movie, 27205, 6);
      final t0 = DateTime(2026, 12, 15, 10);
      await sync(a, at: t0);
      final box = device();
      await sync(box, at: t0.add(const Duration(minutes: 1)));

      // Signed out by a version that forgot the base.
      box.saveSyncBase({});
      box.logWatch(heat, device: 'TV', title: 'Heat');
      a.deleteWatch(watch.id);
      a.setRating(TmdbKind.movie, 27205, 9);
      await sync(a, at: t0.add(const Duration(days: 2)));

      await sync(box, at: t0.add(const Duration(days: 8)));
      await sync(a, at: t0.add(const Duration(days: 8, minutes: 1)));
      for (final s in [box, a]) {
        expect(s.watches(inception), isEmpty);
        expect(s.rating(TmdbKind.movie, 27205), 9);
        expect(s.watches(heat), hasLength(1));
      }
    });

    test('the tracks and the end of the credits of a series follow', () async {
      const intro = '${CatalogSync.introEndPrefix}lost';
      final a = device();
      final tv = await addSource(a);
      a.setTrackPreference(tv, 'mr. robot', audio: 'en', subtitle: 'fre');
      a.setSetting(intro, '94');
      final t0 = DateTime(2026, 12, 17, 10);
      await sync(a, at: t0);

      final b = device();
      b.addSource(kind: SourceKind.m3u, name: 'autre', url: 'y'); // id shift
      final first = await sync(b, at: t0.add(const Duration(minutes: 1)));
      // The credits need no source; the tracks wait for theirs.
      expect(b.setting(intro), '94');
      final uid = b.pendingSourcesAfter(first).single.uid;
      final tvB = await addSource(b, uid: uid);
      await sync(b, at: t0.add(const Duration(minutes: 2)));
      expect(tvB, isNot(tv));
      expect(b.trackPreference(tvB, 'mr. robot')!.audio, 'en');
      expect(b.trackPreference(tvB, 'mr. robot')!.subtitle, 'fre');

      b.setTrackPreference(tvB, 'mr. robot', subtitle: TrackPreference.none);
      b.setSetting(intro, '80');
      await sync(b, at: t0.add(const Duration(minutes: 3)));
      await sync(a, at: t0.add(const Duration(minutes: 4)));
      expect(a.trackPreference(tv, 'mr. robot')!.audio, 'en');
      expect(
        a.trackPreference(tv, 'mr. robot')!.subtitle,
        TrackPreference.none,
      );
      expect(a.setting(intro), '80');
      // Agreed: nothing comes back.
      for (final (i, s) in [b, a].indexed) {
        final again = await sync(s, at: t0.add(Duration(minutes: 5 + i)));
        expect(again.applied, 0);
      }
    });

    /// The shared file, as anyone who opens the Drive reads it.
    String sharedFile() =>
        utf8.decode(gzip.decode(google.files.values.single.bytes));

    /// Everything that names an entry of the playlist: an edit, a favorite,
    /// a group and a film stopped midway.
    void personalise(CatalogStore s, int source) {
      s.renameItems([channel(s, source, 'TF1')], 'TF1 Paris');
      final france2 = channel(s, source, 'France 2');
      s.setFavorite(source, ContentKind.live, france2.externalId, true);
      s.addToGroup(s.createGroup(ContentKind.live, 'Mes chaînes'), france2);
      final film = s.items(source, ContentKind.movie).single;
      s.saveProgress(
        PlaybackProgress(
          sourceId: source,
          kind: ContentKind.movie,
          externalId: film.externalId,
          groupKey: film.groupKey,
          position: const Duration(minutes: 42),
          duration: const Duration(minutes: 148),
          updatedAt: DateTime(2026, 12, 5, 21),
        ),
      );
    }

    void expectPersonalised(CatalogStore s, int source) {
      expect(channel(s, source, 'TF1 Paris').renamed, isTrue);
      expect(s.favoriteChannels(source).single.title, 'France 2');
      final group = s.customGroups(ContentKind.live).single.id;
      expect(s.groupItems(group).single.title, 'France 2');
      final film = s.items(source, ContentKind.movie).single;
      expect(
        s.progress(source, ContentKind.movie, film.externalId)!.position,
        const Duration(minutes: 42),
      );
    }

    Future<void> withPasswords() async => playlist.writeAsString(
      (await playlist.readAsString()).replaceAll(
        'http://x/',
        'http://x/me/pw/',
      ),
    );

    test('the addresses of an M3U source never reach the file', () async {
      await withPasswords();
      final a = device();
      personalise(a, await addSource(a));
      await sync(a);
      expect(sharedFile(), contains('TF1 Paris'));
      expect(sharedFile(), isNot(contains('://')));
      expect(sharedFile(), isNot(contains('pw')));
      // Apps that would write the addresses again must be updated first.
      expect((jsonDecode(sharedFile()) as Map)['format'], 2);

      // Elsewhere, whether the playlist is read before the changes come...
      final b = device();
      final uid = b.pendingSourcesAfter(await sync(b)).single.uid;
      final tvB = await addSource(b, uid: uid);
      await sync(b);
      expectPersonalised(b, tvB);

      // ...or after.
      final c = device();
      final tvC = c.addSource(
        kind: SourceKind.m3u,
        name: 'Ma playlist',
        url: playlist.path,
        uid: uid,
      );
      await sync(c);
      await M3uImporter(store: c, sourceId: tvC, location: playlist.path).run();
      expectPersonalised(c, tvC);
      for (final s in [a, b, c]) {
        final again = await sync(s);
        expect((again.applied, again.uploaded), (0, false));
      }

      // A deletion finds its entry too.
      c.setFavorite(
        tvC,
        ContentKind.live,
        c.favoriteChannels(tvC).single.externalId,
        false,
      );
      await sync(c);
      await sync(b);
      expect(b.favoriteChannels(tvB), isEmpty);
    });

    test('addresses shared by an earlier version are taken out', () async {
      await withPasswords();
      final a = device();
      final tv = await addSource(a);
      personalise(a, tv);
      final t0 = DateTime(2026, 12, 5, 22);
      await sync(a, at: t0);

      // As written by the versions up to 0.34.2, here and in the Drive.
      final addresses = {
        for (final kind in [ContentKind.live, ContentKind.movie])
          for (final i in a.items(tv, kind, includeHidden: true))
            sharedId(i.externalId): i.externalId,
      };
      Map<String, SyncEntry> old(Map<String, SyncEntry> entries) => {
        for (final MapEntry(:key, :value) in entries.entries)
          addresses.entries.fold(key, (k, e) => k.replaceAll(e.key, e.value)):
              value,
      };
      final (key, file) = (
        google.files.keys.single,
        google.files.values.single,
      );
      google.files[key] = (
        name: file.name,
        bytes: encodeSyncFile(old(decodeSyncFile(file.bytes))),
      );
      a.saveSyncBase(old(a.syncBase()));
      expect(sharedFile(), contains('/me/pw/'));

      // Any device cleans it, even the tracker, which has no source.
      final tracker = device();
      await sync(tracker, at: t0.add(const Duration(minutes: 1)));
      expect(sharedFile(), isNot(contains('://')));

      final report = await sync(a, at: t0.add(const Duration(minutes: 2)));
      expect((report.applied, report.uploaded), (0, false));
      expectPersonalised(a, tv);
      expect(a.syncBase().keys.where((k) => k.contains('://')), isEmpty);
    });

    test('without an M3U entry, older apps still read the file', () async {
      final a = device();
      a.setRating(TmdbKind.movie, 27205, 9);
      await sync(a);
      expect((jsonDecode(sharedFile()) as Map)['format'], 1);
    });

    test('an entry without a name does not show its address', () async {
      await playlist.writeAsString(
        '#EXTM3U\nhttp://x/live/me/pw/12.ts\nhttp://x/movie/me/pw/film.mkv\n',
      );
      final a = device();
      final tv = await addSource(a);
      expect(a.items(tv, ContentKind.live).single.title, 'Sans nom 12');
      expect(a.items(tv, ContentKind.movie).single.title, 'Sans nom');
      expect(
        a.items(tv, ContentKind.movie).single.groupKey,
        isNot(contains('pw')),
      );
    });

    test('removing a source here leaves it on the other devices', () async {
      final a = device();
      final tv = await addSource(a);
      a.setFavorite(
        tv,
        ContentKind.live,
        channel(a, tv, 'TF1').externalId,
        true,
      );
      await sync(a);
      final b = device();
      final uid = b.pendingSourcesAfter(await sync(b)).single.uid;
      final tvB = await addSource(b, uid: uid);
      await sync(b);
      expect(b.favoriteChannels(tvB), hasLength(1));

      a.removeSource(tv);
      await sync(a);
      await sync(b);
      // B keeps its source and its favorite...
      expect(b.sources().map((s) => s.uid), contains(uid));
      expect(b.favoriteChannels(tvB), hasLength(1));
      // ...and A sees it again among the other devices' sources.
      await sync(a);
      expect(a.pendingSources().single.uid, uid);
    });

    test('a source a device never had is not taken as removed', () async {
      final a = device();
      await addSource(a);
      await sync(a);
      // The tracker has no source at all.
      final tracker = device();
      final uid = tracker.pendingSourcesAfter(await sync(tracker)).single.uid;
      for (final s in [tracker, a, tracker]) {
        expect((await sync(s)).uploaded, isFalse);
      }
      expect(tracker.pendingSources().single.uid, uid);
    });

    test('a source removed from every device leaves the list', () async {
      final a = device();
      final tv = await addSource(a);
      await sync(a);
      final b = device();
      expect((await sync(b)).pending, 1);
      a.removeSource(tv);
      await sync(a);
      expect((await sync(b)).pending, 0);
      expect((await sync(a)).pending, 0);
    });
    test('a refusal says why, in Google’s words', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((r) async {
        r.response
          ..statusCode = 400
          ..headers.contentType = ContentType.json
          ..write(
            jsonEncode({
              'error': 'invalid_scope',
              'error_description': 'Invalid client type.',
            }),
          );
        await r.response.close();
      });
      final auth = GoogleAuth(
        const GoogleClient(id: 'id', secret: 'secret'),
        accountsBase: 'http://127.0.0.1:${server.port}',
      );
      addTearDown(auth.close);
      await expectLater(
        auth.start(),
        throwsA(
          isA<GoogleException>().having(
            (e) => e.message,
            'message',
            'Google refuse la connexion (invalid_scope : Invalid client type.).',
          ),
        ),
      );
    });

    test(
      'only a refused renewal asks to sign in again, with its code',
      () async {
        var status = 401;
        var answer = '{"error": "invalid_client"}';
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        server.listen((r) async {
          r.response
            ..statusCode = status
            ..write(answer);
          await r.response.close();
        });
        final auth = GoogleAuth(
          const GoogleClient(id: 'id', secret: 'secret'),
          accountsBase: 'http://127.0.0.1:${server.port}',
        );
        addTearDown(auth.close);
        Matcher refusal(String code, {required bool signedOut}) => throwsA(
          isA<GoogleException>()
              .having((e) => e.message, 'message', contains(code))
              .having((e) => e.signedOut, 'signedOut', signedOut),
        );
        await expectLater(
          auth.accessToken('refresh'),
          refusal('invalid_client', signedOut: true),
        );
        (status, answer) = (429, '{"error": "rate_limited"}');
        await expectLater(
          auth.accessToken('refresh'),
          refusal('rate_limited', signedOut: false),
        );
        (status, answer) = (503, '');
        await expectLater(
          auth.accessToken('refresh'),
          refusal('503', signedOut: false),
        );
      },
    );

    test('sign-in polls go on through connection cuts', () async {
      google
        ..droppedPolls = 2
        ..pendingPolls = 1;
      final auth = GoogleAuth(
        const GoogleClient(id: 'id', secret: 'secret'),
        accountsBase: google.base,
      );
      addTearDown(auth.close);
      final code = await auth.start();
      expect(await auth.finish(code), 'refresh');
      expect(google.droppedPolls, 0);
    });

    test('sign in with a code, then tokens renew themselves', () async {
      final auth = GoogleAuth(
        const GoogleClient(id: 'id', secret: 'secret'),
        accountsBase: google.base,
      );
      final code = await auth.start();
      expect(code.code, 'ABCD-EFGH');
      expect(code.url, 'https://www.google.com/device');
      expect(await auth.finish(code), 'refresh');

      // The access token changed on Google's side: one refusal, then a new
      // token, without signing in again.
      google.validToken = 'access-2';
      final drive = DriveSyncFile(
        () => auth.accessToken('refresh'),
        onRefused: auth.forget,
        base: google.base,
      );
      expect(await drive.find(SyncEngine.fileName), isNull);
      expect(google.refusals, 1);

      auth.forget();
      await expectLater(
        auth.accessToken('revoked'),
        throwsA(
          isA<GoogleException>().having((e) => e.signedOut, 'signedOut', true),
        ),
      );
    });
  });
}

extension on CatalogStore {
  void let(void Function(CatalogStore) f) => f(this);

  List<PendingSource> pendingSourcesAfter(SyncReport _) => pendingSources();
}
