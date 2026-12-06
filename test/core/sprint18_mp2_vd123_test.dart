import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/features/media/application/video_watchlist_service.dart';
import 'package:makaw/features/media/domain/entities/video_file_info.dart';
import 'package:makaw/features/music/data/services/music_player_service.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xml/xml.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const mediaChannel = MethodChannel('com.hexadigitall.makaw/media');

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(mediaChannel, null);
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(mediaChannel, null);
  });

  group('MP2 — Native Android PiP & Play as Audio Handoff', () {
    test('AndroidManifest configures MainActivity PiP while keeping ExternalFileActivity isolated', () {
      final manifest = XmlDocument.parse(
        File('android/app/src/main/AndroidManifest.xml').readAsStringSync(),
      );
      final activities = manifest.findAllElements('activity').toList();

      final mainAct = activities.firstWhere(
        (a) => a.getAttribute('android:name') == '.MainActivity',
      );
      expect(mainAct.getAttribute('android:supportsPictureInPicture'), 'true');

      final extAct = activities.firstWhere(
        (a) => a.getAttribute('android:name') == '.ExternalFileActivity',
      );
      expect(extAct.getAttribute('android:excludeFromRecents'), 'true');
      expect(extAct.getAttribute('android:supportsPictureInPicture'), isNull);

      final controlsKt = File(
        'android/app/src/main/kotlin/com/hexadigitall/makaw/VideoControls.kt',
      ).readAsStringSync();
      expect(controlsKt, contains('"enterPiP"'));
      expect(controlsKt, contains('"isPiPSupported"'));
      expect(controlsKt, contains('coerceIn(0.42, 2.38)'));
    });

    test('playVideoAsAudio hands off video track, timestamp, and foreground notification', () async {
      final mediaCalls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(mediaChannel, (call) async {
        mediaCalls.add(call);
        return true;
      });

      final musicSvc = MusicPlayerService()..debugSkipAudioPlayerPlayback = true;
      addTearDown(musicSvc.dispose);

      final ok = await musicSvc.playVideoAsAudio(
        filePath: '/storage/Movies/Inception.2010.mkv',
        title: 'Inception (2010)',
        startPosition: const Duration(minutes: 42, seconds: 15),
        duration: const Duration(hours: 2, minutes: 28),
      );

      expect(ok, isTrue);
      expect(musicSvc.isPlaying, isTrue);
      expect(musicSvc.currentSong?.title, 'Inception (2010)');
      expect(musicSvc.currentSong?.album, 'Play as Audio');
      expect(musicSvc.position, const Duration(minutes: 42, seconds: 15));

      final fgCalls =
          mediaCalls.where((c) => c.method == 'startForeground').toList();
      expect(fgCalls, isNotEmpty);
      expect(fgCalls.last.arguments['title'], 'Inception (2010)');
      expect(
        fgCalls.last.arguments['position'],
        const Duration(minutes: 42, seconds: 15).inMilliseconds,
      );
    });
  });

  group('VD1 & VD2 — Taste Profile Privacy, Watchlist & Guardrail Policy', () {
    test('VideoTasteProfile excludes Private/VR1/XNX paths while surfacing continuity & collections', () {
      final videos = [
        VideoFileInfo(
          id: 1,
          filePath: '/storage/Movies/Severance.S01E01.mkv',
          fileName: 'Severance.S01E01.mkv',
          folder: 'Movies',
          fileSize: 600 * 1024 * 1024,
        ),
        VideoFileInfo(
          id: 2,
          filePath: '/storage/Movies/Severance.S01E03.mkv',
          fileName: 'Severance.S01E03.mkv',
          folder: 'Movies',
          fileSize: 620 * 1024 * 1024,
        ),
        VideoFileInfo(
          id: 3,
          filePath: '/storage/Movies/Dune (2021) BluRay.mkv',
          fileName: 'Dune (2021) BluRay.mkv',
          folder: 'Movies',
          fileSize: 900 * 1024 * 1024,
        ),
        VideoFileInfo(
          id: 4,
          filePath: '/storage/Movies/Dune Part Two (2024) WEB-DL.mkv',
          fileName: 'Dune Part Two (2024) WEB-DL.mkv',
          folder: 'Movies',
          fileSize: 950 * 1024 * 1024,
        ),
        VideoFileInfo(
          id: 5,
          filePath: '/storage/Private/XNXX.Hidden.S01E02.mp4',
          fileName: 'XNXX.Hidden.S01E02.mp4',
          folder: 'Private',
          fileSize: 300 * 1024 * 1024,
        ),
        VideoFileInfo(
          id: 6,
          filePath: '/data/user/0/makaw/.makaw_private_downloads/Secret.S01E01.mkv',
          fileName: 'Secret.S01E01.mkv',
          folder: 'Private',
          fileSize: 200 * 1024 * 1024,
        ),
      ];

      final profile = VideoTasteProfile.build(
        videos,
        isCompleted: (path) => path.endsWith('Severance.S01E01.mkv'),
        hasResume: (_) => false,
        favoritePaths: {'/storage/Movies/Severance.S01E03.mkv'},
      );

      expect(profile.activeSeries.map((s) => s.displayName), ['Severance']);
      expect(profile.missingEpisodes, [
        (seriesName: 'Severance', episodeCode: 'S01E02'),
      ]);
      expect(profile.collections.map((c) => c.displayName), ['Dune']);
      expect(profile.totalWatchedEpisodes, 1);
      expect(profile.totalReclaimableWatchedBytes, 600 * 1024 * 1024);
    });

    test('WatchlistGuardrails enforces privacy, Wi-Fi, charging, storage floor, and rolling buffer', () {
      const defaults = WatchlistGuardrails();

      expect(
        defaults
            .evaluateDownloadEligibility(
              onWifi: true,
              isCharging: true,
              freeStorageMb: 8192,
              currentUnwatchedBuffered: 1,
              isPrivatePath: true,
            )
            .allowed,
        isFalse,
      );

      expect(
        defaults
            .evaluateDownloadEligibility(
              onWifi: false,
              isCharging: true,
              freeStorageMb: 8192,
              currentUnwatchedBuffered: 0,
              isPrivatePath: false,
            )
            .allowed,
        isFalse,
      );

      final chargeRequired = defaults.copyWith(chargingOnly: true);
      expect(
        chargeRequired
            .evaluateDownloadEligibility(
              onWifi: true,
              isCharging: false,
              freeStorageMb: 8192,
              currentUnwatchedBuffered: 0,
              isPrivatePath: false,
            )
            .allowed,
        isFalse,
      );

      expect(
        defaults
            .evaluateDownloadEligibility(
              onWifi: true,
              isCharging: true,
              freeStorageMb: 512,
              currentUnwatchedBuffered: 0,
              isPrivatePath: false,
            )
            .allowed,
        isFalse,
      );

      expect(
        defaults
            .evaluateDownloadEligibility(
              onWifi: true,
              isCharging: true,
              freeStorageMb: 4096,
              currentUnwatchedBuffered: 3,
              isPrivatePath: false,
            )
            .allowed,
        isFalse,
      );

      expect(
        defaults
            .evaluateDownloadEligibility(
              onWifi: true,
              isCharging: false,
              freeStorageMb: 4096,
              currentUnwatchedBuffered: 2,
              isPrivatePath: false,
            )
            .allowed,
        isTrue,
      );
    });

    test('VideoWatchlistService persists entries, deduplicates titles, and persists guardrails', () async {
      final svc = VideoWatchlistService();
      await svc.load();
      expect(svc.entries, isEmpty);

      await svc.addEntry(
        title: 'Severance',
        kind: WatchlistItemKind.series,
        nextExpectedEpisode: 'S02E05',
      );
      await svc.addEntry(
        title: 'severance',
        kind: WatchlistItemKind.series,
        nextExpectedEpisode: 'S02E06',
      );
      await svc.addEntry(
        title: 'Dune',
        kind: WatchlistItemKind.anthology,
      );
      await svc.updateGuardrails(
        svc.guardrails.copyWith(wifiOnly: false, keepNextUnwatched: 5),
      );

      expect(svc.entries, hasLength(2));
      expect(
        svc.entries.firstWhere((e) => e.title == 'Severance').nextExpectedEpisode,
        'S02E06',
      );

      final reloaded = VideoWatchlistService();
      await reloaded.load();
      expect(reloaded.entries, hasLength(2));
      expect(reloaded.guardrails.wifiOnly, isFalse);
      expect(reloaded.guardrails.keepNextUnwatched, 5);

      await reloaded.removeEntry(reloaded.entries.first.id);
      expect(reloaded.entries, hasLength(1));
    });
  });

  group('VD3 & MP2 — Video Player Wiring Regression Guard', () {
    test('video_player_page exposes PiP, Play as Audio, Next Episode countdown & Watchlist sheet', () {
      final src = File(
        p.join('lib', 'features', 'media', 'presentation', 'pages', 'video_player_page.dart'),
      ).readAsStringSync();

      expect(src, contains('_enterPictureInPicture'));
      expect(src, contains('_playCurrentAsAudio'));
      expect(src, contains('Play as Audio (Background)'));
      expect(src, contains('_startNextEpisodeCountdown'));
      expect(src, contains('Up Next in'));
      expect(src, contains('_openWatchlistSheet'));
    });
  });
}
