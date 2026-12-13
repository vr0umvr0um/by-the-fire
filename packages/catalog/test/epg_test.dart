import 'dart:convert';
import 'dart:io';

import 'package:btf_catalog/btf_catalog.dart';
import 'package:test/test.dart';

import 'support/fake_xtream.dart';

/// XMLTV time of [t] at UTC+1.
String _xmltvTime(DateTime t) {
  final l = t.toUtc().add(const Duration(hours: 1));
  String two(int n) => n.toString().padLeft(2, '0');
  return '${l.year}${two(l.month)}${two(l.day)}${two(l.hour)}${two(l.minute)}'
      '${two(l.second)} +0100';
}

void main() {
  test('XMLTV times are read in UTC', () {
    expect(
      parseXmltvTime('20261204183000 +0100'),
      DateTime.utc(2026, 12, 4, 17, 30),
    );
    expect(
      parseXmltvTime('20261204183000 -0230'),
      DateTime.utc(2026, 12, 4, 21),
    );
    expect(parseXmltvTime('202612041830'), DateTime.utc(2026, 12, 4, 18, 30));
    expect(parseXmltvTime('nope'), isNull);
  });

  test('guide categories give a genre', () {
    expect(EpgGenre.of('Film'), EpgGenre.movie);
    expect(EpgGenre.of('Série policière'), EpgGenre.series);
    expect(EpgGenre.of('Football'), EpgGenre.sport);
    expect(EpgGenre.of('Journal'), EpgGenre.news);
    expect(EpgGenre.of('Dessin animé'), EpgGenre.kids);
    expect(EpgGenre.of('Documentaire animalier'), EpgGenre.documentary);
    expect(EpgGenre.of('Jeu'), EpgGenre.other);
    expect(EpgGenre.of(null), EpgGenre.other);
  });

  test('tvg-shift of the playlist, unless set by hand', () async {
    final store = CatalogStore.inMemory();
    addTearDown(store.close);
    final id = store.addSource(kind: SourceKind.m3u, name: 'T', url: 'x');
    final dir = await Directory.systemTemp.createTemp('btf');
    addTearDown(() => dir.delete(recursive: true));
    final list = File('${dir.path}/list.m3u');
    Future<void> importWith(List<String> shifts) async {
      await list.writeAsString(
        [
          '#EXTM3U',
          for (final (i, s) in shifts.indexed)
            '#EXTINF:-1 tvg-id="c$i" tvg-shift="$s",C$i\nhttp://x/live/$i.ts',
        ].join('\n'),
      );
      await M3uImporter(store: store, sourceId: id, location: list.path).run();
    }

    expect(store.guideShift(id), Duration.zero);
    await importWith(['+2', '2', '-1']);
    expect(store.guideShift(id), const Duration(hours: 2));
    await importWith(['1.5']);
    expect(store.guideShift(id), const Duration(minutes: 90));
    store.setGuideShift(id, Duration.zero);
    await importWith(['3']);
    expect(store.guideShift(id), Duration.zero);
    store.setGuideShift(id, null);
    expect(store.guideShift(id), const Duration(hours: 3));
  });

  group('full guide', () {
    late CatalogStore store;
    late int sourceId;
    late Directory dir;
    late File guide;
    final now = DateTime.now();
    final hour = DateTime(now.year, now.month, now.day, now.hour);

    String programme(
      String channel,
      int fromHour,
      int toHour,
      String title, {
      String? category,
    }) =>
        '<programme start="${_xmltvTime(hour.add(Duration(hours: fromHour)))}" '
        'stop="${_xmltvTime(hour.add(Duration(hours: toHour)))}" '
        'channel="$channel"><title lang="fr">$title</title>'
        '<desc>Résumé de $title</desc>'
        '${category == null ? '' : '<category lang="fr">$category</category>'
                  '<category lang="en">Other</category>'}'
        '</programme>';

    Future<void> writeGuide(List<String> programmes, {bool gz = false}) async {
      final xml =
          '<?xml version="1.0" encoding="UTF-8"?>\n<tv>'
          '<channel id="TF1.fr"><display-name>TF1</display-name></channel>'
          '<channel id="france2.fr"><display-name>France 2</display-name>'
          '<display-name>F2</display-name></channel>'
          '<channel id="arte.fr"><display-name>Arte</display-name></channel>'
          '${programmes.join()}</tv>';
      final bytes = utf8.encode(xml);
      await guide.writeAsBytes(gz ? gzip.encode(bytes) : bytes);
    }

    setUp(() async {
      store = CatalogStore.inMemory();
      sourceId = store.addSource(kind: SourceKind.m3u, name: 'T', url: 'x');
      dir = await Directory.systemTemp.createTemp('btf');
      guide = File('${dir.path}/guide.xml');
      final list = File('${dir.path}/list.m3u');
      await list.writeAsString(
        [
          '#EXTM3U url-tvg="http://guide.example/epg.xml.gz,http://other"',
          '#EXTINF:-1 tvg-id="tf1.fr" group-title="FR",FR| TF1',
          'http://x/live/1.ts',
          '#EXTINF:-1 tvg-id="france2.fr" group-title="FR",FR| France 2',
          'http://x/live/2.ts',
          '#EXTINF:-1 group-title="FR",FR| Arte HD',
          'http://x/live/3.ts',
        ].join('\n'),
      );
      await M3uImporter(
        store: store,
        sourceId: sourceId,
        location: list.path,
      ).run();
      expect(await m3uGuideUrl(list.path), 'http://guide.example/epg.xml.gz');
    });

    tearDown(() async {
      store.close();
      await dir.delete(recursive: true);
    });

    CatalogItem channel(String title) => store
        .items(sourceId, ContentKind.live)
        .firstWhere((i) => i.title.startsWith(title));

    Future<int> import() => XmltvImporter(
      store: store,
      sourceId: sourceId,
      location: guide.path,
    ).run();

    test('keeps the programmes of the channels, now and next', () async {
      await writeGuide([
        programme('TF1.fr', -1, 1, 'Journal'),
        programme('TF1.fr', 1, 2, 'Film', category: 'Téléfilm'),
        programme('TF1.fr', -50, -49, 'Trop vieux'),
        programme('TF1.fr', 100, 101, 'Trop loin'),
        programme('france2.fr', 0, 1, 'Météo'),
        programme('arte.fr', 0, 1, 'Documentaire'),
      ], gz: true);
      expect(await import(), 3);

      final tf1 = store.nowNextOf(channel('TF1'), now);
      expect(tf1.current!.title, 'Journal');
      expect(tf1.current!.description, 'Résumé de Journal');
      expect(tf1.next!.title, 'Film');
      expect(tf1.next!.category, 'Téléfilm');
      expect(tf1.next!.genre, EpgGenre.movie);
      expect(tf1.current!.genre, EpgGenre.other);
      expect(tf1.current!.progress(now), inInclusiveRange(0.5, 1));

      // Arte has no guide id: nothing kept for it until linked by hand.
      expect(store.nowNextOf(channel('Arte'), now).current, isNull);
      expect(store.epgChannels(sourceId, 'art').single.id, 'arte.fr');
      expect(store.epgChannels(sourceId, 'france').single.name, 'France 2');
      store.setEpgId(channel('Arte'), 'arte.fr');
      expect(channel('Arte').epgKey, 'arte.fr');
      expect(channel('Arte').providerEpgId, isNull);
      expect(await import(), 4);
      expect(
        store.nowNextOf(channel('Arte'), now).current!.title,
        'Documentaire',
      );
      expect(store.epgRefresh(sourceId)!.channelCount, 3);
    });

    test('a channel without logo takes the guide\'s icon', () async {
      await guide.writeAsString(
        '<tv><channel id="TF1.fr"><display-name>TF1</display-name>'
        '<icon src="http://logos/tf1.png"/></channel>'
        '<channel id="arte.fr"><display-name>Arte</display-name>'
        '<icon src="http://logos/arte.png"/></channel></tv>',
      );
      await import();
      expect(channel('TF1').logo, 'http://logos/tf1.png');
      expect(channel('Arte').logo, isNull);
      store.setEpgId(channel('Arte'), 'arte.fr');
      await import();
      expect(channel('Arte').logo, 'http://logos/arte.png');
    });

    test('the guide keeps the days chosen in the settings', () async {
      await writeGuide([
        programme('TF1.fr', 0, 1, 'Ce soir'),
        programme('TF1.fr', 30, 31, 'Après-demain'),
      ]);
      expect(store.guideDays, 3);
      expect(await import(), 2);
      store.setSetting(guideDaysKey, '1');
      expect(store.guideDays, 1);
      expect(await import(), 1);
      store.setSetting(guideDaysKey, '4');
      expect(store.guideDays, 3);
    });

    test('a new guide replaces the previous one', () async {
      await writeGuide([programme('TF1.fr', -1, 1, 'Journal')]);
      await import();
      await writeGuide([programme('TF1.fr', 0, 2, 'Autre chose')]);
      await import();
      final all = store.programmes(
        sourceId,
        'tf1.fr',
        now.subtract(const Duration(days: 1)),
        now.add(const Duration(days: 1)),
      );
      expect(all.map((p) => p.title), ['Autre chose']);
    });

    test('a time offset moves the guide of the source', () async {
      await writeGuide([
        programme('TF1.fr', -2, 0, 'Avant'),
        programme('TF1.fr', 0, 1, 'Journal'),
      ]);
      await import();
      expect(store.nowNextOf(channel('TF1'), now).current!.title, 'Journal');

      store.setGuideShift(sourceId, const Duration(hours: 1));
      final shifted = store.nowNextOf(channel('TF1'), now);
      expect(shifted.current!.title, 'Avant');
      expect(shifted.current!.start, hour.subtract(const Duration(hours: 1)));
      expect(shifted.next!.title, 'Journal');
      expect(
        store.hasGuideUntil(
          sourceId,
          'tf1.fr',
          hour.add(const Duration(minutes: 90)),
        ),
        isTrue,
      );
    });
  });

  test('Xtream short guide', () async {
    final server = await FakeXtream.start();
    addTearDown(server.close);
    final now = DateTime.now().toUtc();
    int seconds(Duration d) => now.add(d).millisecondsSinceEpoch ~/ 1000;
    String b64(String s) => base64.encode(utf8.encode(s));
    server.shortEpg['42'] = [
      {
        'title': b64('Les infos'),
        'description': b64('Tout sur tout'),
        'start_timestamp': '${seconds(const Duration(minutes: -10))}',
        'stop_timestamp': '${seconds(const Duration(minutes: 20))}',
      },
      {
        'title': b64('Série'),
        'start_timestamp': '${seconds(const Duration(minutes: 20))}',
        'stop_timestamp': '${seconds(const Duration(minutes: 70))}',
      },
    ];
    final client = XtreamClient(
      XtreamCredentials(
        server: server.url,
        username: server.username,
        password: server.password,
      ),
    );
    addTearDown(client.close);
    final listings = await client.shortEpg('42');
    expect(listings.map((p) => p.title), ['Les infos', 'Série']);
    expect(await client.shortEpg('nope'), isEmpty);

    final store = CatalogStore.inMemory();
    addTearDown(store.close);
    final id = store.addSource(kind: SourceKind.xtream, name: 'X', url: 'x');
    store.saveProgrammes(id, 'stream:42', listings);
    store.saveProgrammes(id, 'stream:42', listings); // Twice: no duplicates.
    final nn = store.nowNext(id, 'stream:42', DateTime.now());
    expect(nn.current!.description, 'Tout sur tout');
    expect(nn.next!.title, 'Série');
    expect(
      store.hasGuideUntil(
        id,
        'stream:42',
        DateTime.now().add(const Duration(minutes: 60)),
      ),
      isTrue,
    );

    server.xmltv =
        '<tv><channel id="a"><display-name>A</display-name>'
        '</channel></tv>';
    await XmltvImporter(
      store: store,
      sourceId: id,
      location: client.xmltvUrl.toString(),
    ).run();
    expect(store.epgChannelCount(id), 1);
  });
}
