import 'package:flutter_test/flutter_test.dart';

import 'package:council/src/services/updates/app_version.dart';
import 'package:council/src/services/updates/release_manifest.dart';

/// The manifest describes files the app downloads and then hands to the
/// operating system to execute. Everything strict in here is strict for that
/// reason.
void main() {
  // The shared golden checks invalid fields alongside valid platforms.
  // Here the only entry is invalid, so the parser must throw.
  test('a manifest with no usable platform throws', () {
    expect(
      () => ReleaseManifest.fromJson({
        'schema': 1,
        'version': '2026.8.2',
        'build': 7,
        'platforms': {
          'android': {
            'kind': 'download',
            'url': 'https://example.com/Council.apk',
            'bytes': 100,
          },
        },
      }),
      throwsFormatException,
    );
  });

  group('minimum OS', () {
    PlatformRelease release(List<int>? minimum) => PlatformRelease(
          platform: 'macos',
          delivery: ReleaseDelivery.download,
          url: Uri.parse('https://h/Council-macos.dmg'),
          version: AppVersion.tryParse('2026.12.9', build: 9)!,
          minimumOs: minimum,
        );

    test('reads plain dotted numbers only', () {
      expect(PlatformRelease.parseOsVersion('26'), [26]);
      expect(PlatformRelease.parseOsVersion('26.0'), [26, 0]);
      expect(PlatformRelease.parseOsVersion('26.1.2'), [26, 1, 2]);
      for (final bad in ['', ' 26', '26.', '26.x', '0x1A', '-1', '26.1.2.3']) {
        expect(PlatformRelease.parseOsVersion(bad), isNull, reason: bad);
      }
    });

    test('a release runs on its minimum and later, not before', () {
      final r = release([26, 0]);
      expect(r.runsOn([26]), isTrue);
      expect(r.runsOn([26, 0, 1]), isTrue);
      expect(r.runsOn([27, 0]), isTrue);
      expect(r.runsOn([15, 7, 2]), isFalse);
      expect(r.runsOn([25, 9]), isFalse);
      expect(release([26, 1]).runsOn([26]), isFalse);
    });

    test('unknown on either side keeps the old behaviour', () {
      expect(release(null).runsOn([12]), isTrue);
      expect(release([26]).runsOn(null), isTrue);
    });
  });
}
