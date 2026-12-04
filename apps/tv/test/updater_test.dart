import 'package:btf_tv/src/update/updater.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, Object?> _release(
  String tag, {
  bool draft = false,
  bool sums = true,
  List<String> files = const [],
}) => {
  'tag_name': tag,
  'draft': draft,
  'body': 'notes $tag',
  'html_url': 'https://github.com/x/y/releases/tag/$tag',
  'assets': [
    for (final f in files)
      {'name': f, 'browser_download_url': 'https://dl/$f', 'size': 10},
    if (sums)
      {
        'name': 'SHA256SUMS.txt',
        'browser_download_url': 'https://dl/$tag/SHA256SUMS.txt',
      },
  ],
};

bool _windows(String n) => n.endsWith('-windows-setup.exe');

void main() {
  group('AppVersion', () {
    AppVersion v(String s) => AppVersion.tryParse(s)!;

    test('orders numbers, then pre-releases before the release', () {
      expect(v('0.10.0') > v('0.9.9'), isTrue);
      expect(v('1.0.0') > v('1.0.0-beta.2'), isTrue);
      expect(v('1.0.0-beta.10') > v('1.0.0-beta.2'), isTrue);
      expect(v('1.0.0-rc.1') > v('1.0.0-beta.9'), isTrue);
      expect(v('0.2.0') == v('0.2.0'), isTrue);
    });

    test('rejects what is not a version', () {
      expect(AppVersion.tryParse(''), isNull);
      expect(AppVersion.tryParse('v1.0.0'), isNull);
      expect(AppVersion.tryParse('1.0'), isNull);
    });
  });

  group('pickUpdate', () {
    final current = AppVersion.tryParse('0.2.0')!;

    test('takes the newest TV release with a file for this device', () {
      final update = pickUpdate(
        [
          _release(
            'tracker-v9.0.0',
            files: ['ByTheFireTracker-9.0.0-android-arm64-v8a.apk'],
          ),
          _release('tv-v0.3.0', files: ['ByTheFireTV-0.3.0-windows-setup.exe']),
          _release('tv-v0.4.0', files: ['ByTheFireTV-0.4.0-windows-setup.exe']),
          _release('tv-v0.1.0', files: ['ByTheFireTV-0.1.0-windows-setup.exe']),
        ],
        current,
        _windows,
      )!;
      expect(update.version.toString(), '0.4.0');
      expect(update.asset.name, 'ByTheFireTV-0.4.0-windows-setup.exe');
      expect(
        update.checksums.toString(),
        'https://dl/tv-v0.4.0/SHA256SUMS.txt',
      );
      expect(update.notes, 'notes tv-v0.4.0');
    });

    test('skips drafts, releases without checksums and other devices', () {
      expect(
        pickUpdate(
          [
            _release(
              'tv-v0.5.0',
              draft: true,
              files: ['ByTheFireTV-0.5.0-windows-setup.exe'],
            ),
            _release(
              'tv-v0.4.0',
              sums: false,
              files: ['ByTheFireTV-0.4.0-windows-setup.exe'],
            ),
            _release(
              'tv-v0.3.0',
              files: ['ByTheFireTV-0.3.0-android-arm64-v8a.apk'],
            ),
          ],
          current,
          _windows,
        ),
        isNull,
      );
    });

    test('offers pre-releases to pre-release builds only', () {
      final releases = [
        _release(
          'tv-v0.3.0-beta.1',
          files: ['ByTheFireTV-0.3.0-beta.1-windows-setup.exe'],
        ),
      ];
      expect(pickUpdate(releases, current, _windows), isNull);
      expect(
        pickUpdate(
          releases,
          AppVersion.tryParse('0.3.0-alpha.1')!,
          _windows,
        )?.version.toString(),
        '0.3.0-beta.1',
      );
    });

    test('nothing when already up to date', () {
      expect(
        pickUpdate(
          [
            _release(
              'tv-v0.2.0',
              files: ['ByTheFireTV-0.2.0-windows-setup.exe'],
            ),
          ],
          current,
          _windows,
        ),
        isNull,
      );
    });
  });

  test('checksumFor reads a sha256sum listing', () {
    final a = 'a' * 64, b = 'B' * 64;
    final listing =
        '$a  ByTheFireTV-0.3.0-windows-setup.exe\n'
        '$b *ByTheFireTV-0.3.0-android-arm64-v8a.apk\n';
    expect(checksumFor(listing, 'ByTheFireTV-0.3.0-windows-setup.exe'), a);
    expect(
      checksumFor(listing, 'ByTheFireTV-0.3.0-android-arm64-v8a.apk'),
      'b' * 64,
    );
    expect(checksumFor(listing, 'other.exe'), isNull);
  });
}
