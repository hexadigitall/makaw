import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/core/services/app_update_controller.dart';
import 'package:makaw/core/services/global_player_state.dart';
import 'package:makaw/core/services/update_service.dart';
import 'package:makaw/core/ui/floating_update_fab.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

class _TestUpdateService extends UpdateService {
  UpdateCheckResponse nextCheck;
  ApkInstallStatus installResult;
  bool canInstallResult;
  int installCalls = 0;
  String? lastInstalledPath;
  bool failDownload = false;
  Duration downloadDelay;

  _TestUpdateService({
    required this.nextCheck,
    this.installResult = ApkInstallStatus.started,
    this.canInstallResult = true,
    this.downloadDelay = Duration.zero,
  }) : super(repoOwner: 'hexadigitall', repoName: 'makaw');

  @override
  Future<UpdateCheckResponse> checkForUpdate() async => nextCheck;

  @override
  Future<bool> canInstallPackages() async => canInstallResult;

  @override
  Future<String?> downloadApk(
    UpdateInfo info, {
    void Function(int received, int total)? onProgress,
    CancelToken? cancelToken,
  }) async {
    onProgress?.call(512, 1024);
    if (downloadDelay > Duration.zero) {
      await Future.delayed(downloadDelay);
    }
    if (cancelToken?.isCancelled ?? false) {
      lastDownloadError = 'Download cancelled';
      return null;
    }
    if (failDownload) {
      lastDownloadError = 'Simulated network failure';
      return null;
    }
    onProgress?.call(1024, 1024);
    return '/tmp/makaw_updates/${info.apkFilename ?? 'makaw-v${info.versionName}-arm64-v8a.apk'}';
  }

  @override
  Future<ApkInstallStatus> installApkWithStatus(String path) async {
    installCalls++;
    lastInstalledPath = path;
    return installResult;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    GlobalPlayerState.instance.update(isHome: true, inFullPlayer: false);
    PackageInfo.setMockInitialValues(
      appName: 'Makaw',
      packageName: 'com.hexadigitall.makaw',
      version: '1.0.23',
      buildNumber: '2123',
      buildSignature: '',
    );
  });

  group('UpdateService versioned release parsing, ABI & SHA-256 verification', () {
    test('normalizeVersionTag strips channel prefix, v, and build suffix', () {
      expect(UpdateService.normalizeVersionTag('android-v1.0.15'), '1.0.15');
      expect(UpdateService.normalizeVersionTag('v1.0.2.0'), '1.0.2.0');
      expect(UpdateService.normalizeVersionTag('1.0.15+115'), '1.0.15');
      expect(UpdateService.normalizeVersionTag('V1.0.24'), '1.0.24');
    });

    test('compareSemver & isNewerVersion compare multi-segment semver independently of Android versionCode', () {
      expect(UpdateService.compareSemver('1.0.24', '1.0.23'), greaterThan(0));
      expect(UpdateService.compareSemver('1.0.15', '1.0.2.0'), greaterThan(0));
      expect(UpdateService.compareSemver('1.0.23', '1.0.23'), 0);
      expect(UpdateService.isNewerVersion('android-v1.0.24', '1.0.23'), isTrue);
      expect(UpdateService.isNewerVersion('android-v1.0.23', '1.0.23'), isFalse);
      expect(UpdateService.isNewerVersion('v1.0.22', '1.0.23'), isFalse);
    });

    test('parseGitHubReleaseForTest matches requested ABI & SHA256.txt asset', () {
      final svc = UpdateService(repoOwner: 'hexadigitall', repoName: 'makaw');
      final releaseJson = {
        'tag_name': 'android-v1.0.24',
        'body': 'Added in-app update FAB',
        'assets': [
          {
            'name': 'makaw-v1.0.24-armeabi-v7a.apk',
            'size': 90000000,
            'browser_download_url':
                'https://github.com/hexadigitall/makaw/releases/download/android-v1.0.24/makaw-v1.0.24-armeabi-v7a.apk',
          },
          {
            'name': 'makaw-v1.0.24-arm64-v8a.apk',
            'size': 96150935,
            'browser_download_url':
                'https://github.com/hexadigitall/makaw/releases/download/android-v1.0.24/makaw-v1.0.24-arm64-v8a.apk',
          },
          {
            'name': 'SHA256.txt',
            'size': 256,
            'browser_download_url':
                'https://github.com/hexadigitall/makaw/releases/download/android-v1.0.24/SHA256.txt',
          },
        ],
      };

      final arm64 = svc.parseGitHubReleaseForTest(releaseJson, '1.0.23', 2123);
      expect(arm64.result, UpdateCheckResult.available);
      expect(arm64.info?.versionName, '1.0.24');
      expect(arm64.info?.apkFilename, 'makaw-v1.0.24-arm64-v8a.apk');
      expect(arm64.info?.apkSizeBytes, 96150935);
      expect(arm64.info?.sha256Url, endsWith('/SHA256.txt'));

      final arm32 = svc.parseGitHubReleaseForTest(
        releaseJson,
        '1.0.23',
        2123,
        preferredAbi: 'armeabi-v7a',
      );
      expect(arm32.info?.apkFilename, 'makaw-v1.0.24-armeabi-v7a.apk');
    });

    test('downloadApk verifies SHA256.txt cleanly and rejects tampered APK bytes', () async {
      final prevHttp = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = prevHttp);

      final tmpDir = Directory.systemTemp.createTempSync('makaw_upd_sha_');
      addTearDown(() {
        try {
          if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
        } catch (_) {}
      });

      final goodApk = utf8.encode('PK\x03\x04makaw-good-apk-bytes');
      final goodHash = sha256.convert(goodApk).toString();
      var serveTampered = false;

      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((req) async {
        if (req.uri.path == '/makaw-v1.0.24-arm64-v8a.apk') {
          req.response
            ..statusCode = 200
            ..headers.set('content-type', 'application/vnd.android.package-archive');
          req.response.add(
            serveTampered ? utf8.encode('tampered-bytes') : goodApk,
          );
          await req.response.close();
          return;
        }
        if (req.uri.path == '/SHA256.txt') {
          req.response
            ..statusCode = 200
            ..write('$goodHash  makaw-v1.0.24-arm64-v8a.apk\n');
          await req.response.close();
          return;
        }
        req.response.statusCode = 404;
        await req.response.close();
      });

      final svc = UpdateService(
        repoOwner: 'hexadigitall',
        repoName: 'makaw',
        dio: Dio(),
      )..debugDownloadRootOverride = tmpDir;

      final info = UpdateInfo(
        versionCode: 24,
        versionName: '1.0.24',
        apkUrl: 'http://127.0.0.1:${server.port}/makaw-v1.0.24-arm64-v8a.apk',
        apkFilename: 'makaw-v1.0.24-arm64-v8a.apk',
        sha256Url: 'http://127.0.0.1:${server.port}/SHA256.txt',
      );

      // 1. Tampered bytes must be rejected and no final .apk kept.
      serveTampered = true;
      final badPath = await svc.downloadApk(info);
      expect(badPath, isNull);
      expect(svc.lastDownloadError, contains('SHA-256 mismatch'));

      // 2. Valid APK matches SHA256.txt and commits under <cache>/makaw_updates.
      serveTampered = false;
      final savedPath = await svc.downloadApk(info);
      expect(savedPath, isNotNull);
      expect(p.basename(savedPath!), 'makaw-v1.0.24-arm64-v8a.apk');
      expect(File(savedPath).readAsBytesSync(), goodApk);
    });

    test('latestTagFromAtomForTest parses android-v* and v* release links', () {
      final svc = UpdateService(repoOwner: 'hexadigitall', repoName: 'makaw');
      const atomXml = '''
<feed>
  <entry>
    <link rel="alternate" type="text/html" href="https://github.com/hexadigitall/makaw/releases/tag/android-v1.0.24"/>
    <title>Makaw v1.0.24 (Android)</title>
  </entry>
</feed>''';
      expect(svc.latestTagFromAtomForTest(atomXml), 'android-v1.0.24');
    });
  });

  group('AppUpdateController & FloatingUpdateHost FAB', () {
    test('controller handles dismissal persistence, permission resume & newer version resurfacing', () async {
      final v24 = UpdateInfo(
        versionCode: 24,
        versionName: '1.0.24',
        apkUrl: 'https://example.com/v24.apk',
        apkFilename: 'makaw-v1.0.24-arm64-v8a.apk',
      );
      final svc = _TestUpdateService(
        nextCheck: UpdateCheckResponse(result: UpdateCheckResult.available, info: v24),
        installResult: ApkInstallStatus.needsPermission,
        canInstallResult: false,
      );
      final ctrl = AppUpdateController(service: svc);

      await ctrl.checkForUpdate(manual: false);
      expect(ctrl.phase, AppUpdatePhase.available);

      // Dismiss persists v1.0.24 so background checks don't re-nag.
      await ctrl.dismiss();
      expect(ctrl.phase, AppUpdatePhase.idle);
      await ctrl.checkForUpdate(manual: false, minInterval: Duration.zero);
      expect(ctrl.phase, AppUpdatePhase.idle);

      // Failure during download enters error phase and recovers cleanly on retry.
      svc.failDownload = true;
      svc.canInstallResult = false;
      await ctrl.startDownloadAndInstall();
      expect(ctrl.phase, AppUpdatePhase.error);
      expect(ctrl.errorMessage, contains('Simulated network failure'));
      svc.failDownload = false;

      // Manual check clears dismissal, and permission resume auto-triggers install.
      await ctrl.checkForUpdate(manual: true);
      expect(ctrl.phase, AppUpdatePhase.available);
      await ctrl.startDownloadAndInstall();
      expect(ctrl.phase, AppUpdatePhase.needsInstallPermission);
      expect(svc.installCalls, 1);

      svc.canInstallResult = true;
      svc.installResult = ApkInstallStatus.started;
      await ctrl.onAppResumed();
      expect(svc.installCalls, 2);
      expect(ctrl.phase, AppUpdatePhase.readyToInstall);

      // Newer release v1.0.25 bypasses dismissed v1.0.24 automatically.
      await ctrl.dismiss();
      svc.nextCheck = UpdateCheckResponse(
        result: UpdateCheckResult.available,
        info: UpdateInfo(
          versionCode: 25,
          versionName: '1.0.25',
          apkUrl: 'https://example.com/v25.apk',
        ),
      );
      await ctrl.checkForUpdate(manual: false, minInterval: Duration.zero);
      expect(ctrl.phase, AppUpdatePhase.available);
      expect(ctrl.availableUpdate?.versionName, '1.0.25');
    });

    testWidgets('FloatingUpdateHost renders compact FAB, downloads on tap, closes on X & swipe, hides in fullscreen player', (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final v24 = UpdateInfo(
        versionCode: 24,
        versionName: '1.0.24',
        apkUrl: 'https://example.com/v24.apk',
        apkFilename: 'makaw-v1.0.24-arm64-v8a.apk',
      );
      final svc = _TestUpdateService(
        nextCheck: UpdateCheckResponse(result: UpdateCheckResult.available, info: v24),
        downloadDelay: const Duration(milliseconds: 20),
      );
      final ctrl = AppUpdateController(service: svc);
      ctrl.debugSetUpdateForTest(v24);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: FloatingUpdateHost(
              controller: ctrl,
              child: const Center(child: Text('Workspace')),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.text('Update v1.0.24'), findsOneWidget);

      // Tap FAB to download -> verify -> launch installer.
      await tester.tap(find.text('Update v1.0.24'));
      await tester.pump(const Duration(milliseconds: 5));
      expect(ctrl.phase, anyOf(AppUpdatePhase.downloading, AppUpdatePhase.verifying));
      await tester.pump(const Duration(milliseconds: 60));
      expect(ctrl.phase, AppUpdatePhase.readyToInstall);
      expect(find.text('Install v1.0.24'), findsOneWidget);
      expect(svc.installCalls, 1);

      // Hidden automatically during fullscreen playback, restored afterward.
      GlobalPlayerState.instance.update(isHome: false, inFullPlayer: true);
      await tester.pump();
      expect(find.byKey(const ValueKey('floating_update_fab')), findsNothing);
      GlobalPlayerState.instance.update(isHome: true, inFullPlayer: false);
      await tester.pump();
      expect(find.byKey(const ValueKey('floating_update_fab')), findsOneWidget);

      // Horizontal swipe dismisses the FAB.
      await tester.fling(
        find.byKey(const ValueKey('floating_update_fab')),
        const Offset(300, 0),
        1000,
      );
      await tester.pumpAndSettle();
      expect(ctrl.phase, AppUpdatePhase.idle);
      expect(find.byKey(const ValueKey('floating_update_fab')), findsNothing);

      // Close button X also dismisses cleanly.
      ctrl.debugSetUpdateForTest(v24);
      await tester.pump();
      expect(find.byKey(const ValueKey('floating_update_close_btn')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('floating_update_close_btn')));
      await tester.pumpAndSettle();
      expect(ctrl.phase, AppUpdatePhase.idle);
    });

    test('MainActivity.kt & build-android.yml wire native app_update channel and publish_release cleanly', () {
      final mainKt = File(
        'android/app/src/main/kotlin/com/hexadigitall/makaw/MainActivity.kt',
      ).readAsStringSync();
      expect(mainKt, contains('com.hexadigitall.makaw/app_update'));
      expect(mainKt, contains('"getPrimaryAbi"'));
      expect(mainKt, contains('"canInstallPackages"'));
      expect(mainKt, contains('"installApk"'));
      expect(mainKt, contains('FileProvider.getUriForFile'));
      expect(mainKt, contains('ACTION_MANAGE_UNKNOWN_APP_SOURCES'));

      final workflowYml = File('.github/workflows/build-android.yml').readAsStringSync();
      expect(workflowYml, contains('publish_release:'));
      expect(workflowYml, contains('make_latest: true'));
      expect(workflowYml, contains('SHA256.txt'));
    });
  });
}
