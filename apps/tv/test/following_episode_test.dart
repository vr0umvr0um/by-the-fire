import 'dart:io';

import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_tv/src/data/following_episode.dart';
import 'package:btf_tv/src/ui/vod_player_screen.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Xtream: the next episode, over to the next season, then none', () {
    final details = SeriesDetails.fromJson({
      'episodes': {
        '1': [
          {'id': '10', 'season': 1, 'episode_num': 1, 'title': 'Un'},
        ],
        '2': [
          {
            'id': '20',
            'season': 2,
            'episode_num': 1,
            'title': 'Deux',
            'container_extension': 'mkv',
          },
        ],
      },
    });
    const first = VodEntry(
      sourceId: 1,
      kind: ContentKind.episode,
      externalId: '10',
      groupKey: 'g',
      title: 'Lost',
      parentId: '7',
      watch: WatchTarget.episode(4607, 1, 1),
    );
    final next = followingInSeries(details, first)!;
    expect(next.externalId, '20');
    expect(next.subtitle, startsWith('S02E01'));
    expect(next.container, 'mkv');
    expect(next.parentId, '7');
    expect(next.watch, const WatchTarget.episode(4607, 2, 1));
    expect(followingInSeries(details, next), isNull);
  });

  test('M3U: the next episode in the same version', () async {
    final store = CatalogStore.inMemory();
    addTearDown(store.close);
    final source = store.addSource(kind: SourceKind.m3u, name: 'T', url: 'x');
    final dir = await Directory.systemTemp.createTemp('btf');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/list.m3u');
    await file.writeAsString(
      [
        '#EXTM3U',
        for (final (i, title) in [
          'FR| Lost S01 E01',
          'EN| Lost S01 E01',
          'FR| Lost S01 E02',
          'EN| Lost S01 E02',
        ].indexed)
          '#EXTINF:-1 group-title="FR | SERIES",$title\n'
              'http://x/series/1/$i.mkv',
      ].join('\n'),
    );
    await M3uImporter(
      store: store,
      sourceId: source,
      location: file.path,
    ).run();
    final all = store.items(source, ContentKind.episode);
    expect(all.map((e) => e.groupKey).toSet(), hasLength(1));
    for (final (from, to) in [(0, 2), (1, 3)]) {
      final e = all.firstWhere((x) => x.url!.endsWith('/$from.mkv'));
      final next = followingInPlaylist(store, playlistEpisode(e, e))!;
      expect(next.url, endsWith('/$to.mkv'));
      expect(followingInPlaylist(store, next), isNull);
    }
  });
}
