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
}
