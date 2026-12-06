import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/core/services/update_service.dart';

void main() {
  group('UpdateService versioned release parsing & semver comparison', () {
    test('normalizeVersionTag strips channel prefix, v, and build suffix', () {
      expect(UpdateService.normalizeVersionTag('android-v1.0.15'), '1.0.15');
      expect(UpdateService.normalizeVersionTag('v1.0.2.0'), '1.0.2.0');
      expect(UpdateService.normalizeVersionTag('1.0.15+115'), '1.0.15');
      expect(UpdateService.normalizeVersionTag('V1.0.16'), '1.0.16');
    });

    test('compareSemver & isNewerVersion compare multi-segment semver independently of Android versionCode', () {
      expect(UpdateService.compareSemver('1.0.16', '1.0.15'), greaterThan(0));
      expect(UpdateService.compareSemver('1.0.15', '1.0.2.0'), greaterThan(0));
      expect(UpdateService.compareSemver('1.0.15', '1.0.15'), 0);
      expect(UpdateService.isNewerVersion('android-v1.0.16', '1.0.15'), isTrue);
      expect(UpdateService.isNewerVersion('android-v1.0.15', '1.0.15'), isFalse);
      expect(UpdateService.isNewerVersion('v1.0.14', '1.0.15'), isFalse);
    });

    test('parseGitHubReleaseForTest detects 1.0.16 over currentBuild=2115 and picks branded arm64 APK', () {
      final svc = UpdateService(repoOwner: 'hexadigitall', repoName: 'makaw');
      final res = svc.parseGitHubReleaseForTest(
        {
          'tag_name': 'android-v1.0.16',
          'body': 'Improved release',
          'assets': [
            {
              'name': 'makaw-v1.0.16-armeabi-v7a.apk',
              'browser_download_url':
                  'https://github.com/hexadigitall/makaw/releases/download/android-v1.0.16/makaw-v1.0.16-armeabi-v7a.apk',
            },
            {
              'name': 'makaw-v1.0.16-arm64-v8a.apk',
              'browser_download_url':
                  'https://github.com/hexadigitall/makaw/releases/download/android-v1.0.16/makaw-v1.0.16-arm64-v8a.apk',
            },
          ],
        },
        '1.0.15',
        2115,
      );

      expect(res.result, UpdateCheckResult.available);
      expect(res.info?.versionName, '1.0.16');
      expect(
        res.info?.apkUrl,
        'https://github.com/hexadigitall/makaw/releases/download/android-v1.0.16/makaw-v1.0.16-arm64-v8a.apk',
      );

      final sameVer = svc.parseGitHubReleaseForTest(
        {
          'tag_name': 'android-v1.0.15',
          'assets': [
            {
              'name': 'makaw-v1.0.15-arm64-v8a.apk',
              'browser_download_url': 'https://example.com/a.apk',
            },
          ],
        },
        '1.0.15',
        2115,
      );
      expect(sameVer.result, UpdateCheckResult.upToDate);
    });

    test('latestTagFromAtomForTest parses android-v* and v* release links', () {
      final svc = UpdateService(repoOwner: 'hexadigitall', repoName: 'makaw');
      const atomXml = '''
<feed>
  <entry>
    <link rel="alternate" type="text/html" href="https://github.com/hexadigitall/makaw/releases/tag/android-v1.0.16"/>
    <title>Makaw v1.0.16 (Android)</title>
  </entry>
</feed>''';
      expect(svc.latestTagFromAtomForTest(atomXml), 'android-v1.0.16');
    });
  });
}
