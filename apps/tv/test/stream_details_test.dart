import 'package:btf_tv/src/player/playback.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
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

  test('badges: 4K, 5.1 or 7.1, a high frame rate', () {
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
      isEmpty,
    );
  });
}
