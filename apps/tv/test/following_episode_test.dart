import 'package:btf_catalog/btf_catalog.dart';
import 'package:btf_tv/src/data/following_episode.dart';
import 'package:btf_tv/src/ui/vod_player_screen.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the next episode, over to the next season, then none', () {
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
}
