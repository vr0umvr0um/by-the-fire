import 'package:btf_tv/src/data/providers.dart';
import 'package:btf_tv/src/platform/form_factor.dart';
import 'package:btf_tv/src/player/playback.dart';
import 'package:btf_tv/src/ui/tracks_dialog.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _FakeStream extends Fake implements PlayerStream {
  @override
  Stream<Track> get track => const Stream.empty();
}

class _FakePlayback extends Fake implements Playback {
  @override
  PlayerState get state => const PlayerState();
  @override
  final PlayerStream stream = _FakeStream();
  @override
  Future<StreamDetails> details() async =>
      const StreamDetails(width: 1920, height: 1080, channels: 6);
}

void main() {
  testWidgets('the badges stand in the title of the track choice', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [formFactorProvider.overrideWithValue(FormFactor.tv)],
        child: MaterialApp(home: TracksDialog(player: _FakePlayback())),
      ),
    );
    await tester.pump();
    for (final badge in ['Full HD', '5.1']) {
      expect(
        find.descendant(
          of: find.ancestor(
            of: find.text('Options'),
            matching: find.byType(Wrap),
          ),
          matching: find.text(badge),
        ),
        findsOneWidget,
      );
    }
  });

  test('the stream lines name codecs, sizes and rates in French', () {
    const details = StreamDetails(
      width: 1920,
      height: 1080,
      fps: 25,
      video: 'video/avc',
      videoBitrate: 4200000,
      audio: 'audio/eac3',
      channels: 6,
      audioBitrate: 192000,
    );
    expect(details.lines, [
      'Image : 1920 × 1080 · 25 i/s',
      'Vidéo : H.264 · 4,2 Mb/s',
      'Son : Dolby Digital+ · 6 canaux · 192 kb/s',
    ]);
  });

  test('only what is known is said', () {
    expect(const StreamDetails().lines, isEmpty);
    expect(const StreamDetails(fps: 23.976, audio: 'aac').lines, [
      'Image : 23,98 i/s',
      'Son : AAC',
    ]);
  });

  test('a radio: sound known, no picture', () {
    expect(const StreamDetails(audio: 'aac').audioOnly, isTrue);
    expect(const StreamDetails(audio: 'aac', width: 0).audioOnly, isTrue);
    expect(const StreamDetails().audioOnly, isFalse); // Not known yet.
    expect(const StreamDetails(audio: 'aac', video: 'h264').audioOnly, isFalse);
    expect(const StreamDetails(audio: 'aac', width: 1920).audioOnly, isFalse);
  });

  test('the picture quality, black bands cut off or not', () {
    String? quality(int width, int height) =>
        StreamDetails(width: width, height: height).quality;
    expect(quality(3840, 1600), '4K');
    expect(quality(1920, 1080), 'Full HD');
    expect(quality(1916, 796), 'Full HD');
    expect(quality(1440, 1080), 'Full HD');
    expect(quality(1280, 720), 'HD');
    expect(quality(1280, 536), 'HD');
    expect(quality(720, 576), 'SD');
    expect(quality(0, 0), isNull);
    expect(const StreamDetails().quality, isNull);
  });

  test('badges: the quality, 5.1 or 7.1, a high frame rate', () {
    expect(
      const StreamDetails(
        width: 3840,
        height: 2160,
        fps: 50,
        channels: 6,
      ).badges,
      ['4K', '5.1', '50 i/s'],
    );
    expect(const StreamDetails(channels: 8, fps: 59.94).badges, [
      '7.1',
      '60 i/s',
    ]);
    expect(
      const StreamDetails(
        width: 1920,
        height: 1080,
        fps: 25,
        channels: 2,
      ).badges,
      ['Full HD'],
    );
  });
}
