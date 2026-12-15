import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/app/providers/service_providers.dart';
import 'package:makaw/features/media/application/media_freshness_tracker.dart';
import 'package:makaw/features/media/application/video_library_organizer.dart';
import 'package:makaw/features/media/data/services/media_thumbnail_service.dart';
import 'package:makaw/features/media/data/services/video_player_service.dart';
import 'package:makaw/features/media/presentation/pages/video_player_page.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

void _writeDummyFile(String filePath, {int sizeBytes = 4096}) {
  final file = File(filePath);
  file.parent.createSync(recursive: true);
  file.writeAsBytesSync(List<int>.filled(sizeBytes, 0x2A));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    MediaFreshnessTracker.instance.resetForTest(clock: DateTime.now);
    MediaThumbnailService.instance.clearCache();
  });

  testWidgets(
    'Video Settings persists toggles and History lists resume progress newest first',
    (tester) async {
      final tempDir = Directory.systemTemp.createTempSync(
        'makaw_video_settings_history_',
      );
      addTearDown(() {
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      });

      final downloadDir = Directory(p.join(tempDir.path, 'Download'))
        ..createSync();
      final recentPath = p.join(
        downloadDir.path,
        'Recent.Movie.2026.mp4',
      );
      final olderPath = p.join(
        downloadDir.path,
        'Older.Movie.2026.mp4',
      );
      _writeDummyFile(recentPath, sizeBytes: 8192);
      _writeDummyFile(olderPath, sizeBytes: 8192);

      final service = VideoPlayerService();
      await tester.runAsync(
        () => service.scanAllVideos(
          force: true,
          scanRootsOverride: [tempDir.path],
        ),
      );
      await tester.runAsync(() async {
        service.saveResume(
          olderPath,
          30 * 60 * 1000,
          100 * 60 * 1000,
        );
        await Future<void>.delayed(const Duration(milliseconds: 20));
        service.saveResume(
          recentPath,
          45 * 60 * 1000,
          90 * 60 * 1000,
        );
        await Future<void>.delayed(const Duration(milliseconds: 20));
      });

      expect(service.allVideos.length, 2);
      expect(
        service.resumeUpdatedAt(recentPath),
        greaterThan(service.resumeUpdatedAt(olderPath)),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            videoPlayerServiceProvider.overrideWith((ref) => service),
          ],
          child: const MaterialApp(
            home: Scaffold(body: VideoPlayerWidget()),
          ),
        ),
      );
      await tester.pumpAndSettle(
        const Duration(milliseconds: 100),
        EnginePhase.sendSemanticsUpdate,
        const Duration(seconds: 3),
      );

      await tester.tap(find.text('More'));
      await tester.pumpAndSettle(
        const Duration(milliseconds: 100),
        EnginePhase.sendSemanticsUpdate,
        const Duration(seconds: 3),
      );
      expect(find.text('Settings'), findsOneWidget);
      expect(find.text('History'), findsOneWidget);

      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle(
        const Duration(milliseconds: 100),
        EnginePhase.sendSemanticsUpdate,
        const Duration(seconds: 3),
      );
      expect(find.text('Background play'), findsOneWidget);
      expect(find.text('Night Mode (Blue-light filter)'), findsOneWidget);

      await tester.tap(find.text('Background play'));
      await tester.pumpAndSettle(
        const Duration(milliseconds: 100),
        EnginePhase.sendSemanticsUpdate,
        const Duration(seconds: 3),
      );
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('video_bg_play'), isTrue);

      await tester.tap(find.text('Double-tap skip interval: 10s'));
      await tester.pumpAndSettle(
        const Duration(milliseconds: 100),
        EnginePhase.sendSemanticsUpdate,
        const Duration(seconds: 3),
      );
      expect(find.text('Double-tap skip interval: 15s'), findsOneWidget);
      expect(prefs.getInt('video_skip_seconds'), 15);

      await tester.tap(find.byIcon(Icons.arrow_back));
      await tester.pumpAndSettle(
        const Duration(milliseconds: 100),
        EnginePhase.sendSemanticsUpdate,
        const Duration(seconds: 3),
      );
      await tester.tap(find.text('More'));
      await tester.pumpAndSettle(
        const Duration(milliseconds: 100),
        EnginePhase.sendSemanticsUpdate,
        const Duration(seconds: 3),
      );
      await tester.tap(find.text('History'));
      await tester.pumpAndSettle(
        const Duration(milliseconds: 100),
        EnginePhase.sendSemanticsUpdate,
        const Duration(seconds: 3),
      );

      expect(find.text('Recent.Movie.2026.mp4'), findsOneWidget);
      expect(find.text('Older.Movie.2026.mp4'), findsOneWidget);
      expect(find.text('50% watched'), findsOneWidget);
      expect(find.text('30% watched'), findsOneWidget);

      final recentY = tester
          .getTopLeft(find.text('Recent.Movie.2026.mp4'))
          .dy;
      final olderY = tester
          .getTopLeft(find.text('Older.Movie.2026.mp4'))
          .dy;
      expect(recentY, lessThan(olderY));
    },
  );

  test(
    'markVideoOpened records watch history independent of resume and persists it',
    () async {
      final tempDir = Directory.systemTemp.createTempSync(
        'makaw_video_watch_history_',
      );
      addTearDown(() {
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      });
      final downloadDir = Directory(p.join(tempDir.path, 'Download'))
        ..createSync();
      final openedPath = p.join(downloadDir.path, 'Opened.Clip.mp4');
      final completedPath = p.join(downloadDir.path, 'Finished.Clip.mp4');
      final privatePath = p.join(downloadDir.path, 'XNX_private_clip_01.mp4');
      _writeDummyFile(openedPath);
      _writeDummyFile(completedPath);
      _writeDummyFile(privatePath);

      final service = VideoPlayerService();
      service.markVideoOpened(openedPath);
      service.markVideoOpened(privatePath);
      service.saveResume(completedPath, 10000, 60000);
      service.markVideoOpened(completedPath);
      service.clearResume(completedPath);
      await Future<void>.delayed(const Duration(milliseconds: 30));

      expect(service.watchUpdatedAt(openedPath), greaterThan(0));
      expect(
        service.watchUpdatedAt(privatePath),
        0,
        reason: 'private videos must never enter watch history',
      );
      expect(service.historyVideos.map((v) => v.filePath), contains(openedPath));
      expect(
        service.historyVideos.map((v) => v.filePath),
        contains(completedPath),
        reason: 'clearing resume must not erase the watch history entry',
      );

      final reloaded = VideoPlayerService();
      await reloaded.loadResumePositions();
      expect(reloaded.watchHistoryPaths, contains(openedPath));
      expect(reloaded.watchHistoryPaths, contains(completedPath));
      expect(reloaded.watchHistoryPaths, isNot(contains(privatePath)));
    },
  );

  test(
    'manual series overrides persist and a non-series category clears them',
    () async {
      const path = '/storage/emulated/0/Download/12 12 12.mp4';
      final service = VideoPlayerService();
      await service.setVideoSeriesOverride(path, '12 12 12');
      await service.setVideoCategoryOverride(path, VideoCategory.series);

      final reloaded = VideoPlayerService();
      await reloaded.loadCachedVideos();
      await reloaded.loadResumePositions();
      expect(reloaded.seriesOverrides[path], '12 12 12');
      expect(reloaded.categoryOverrides[path], VideoCategory.series);

      await reloaded.setVideoCategoryOverride(path, VideoCategory.movie);
      expect(reloaded.seriesOverrides, isNot(contains(path)));

      final afterClear = VideoPlayerService();
      await afterClear.loadCachedVideos();
      await afterClear.loadResumePositions();
      expect(afterClear.seriesOverrides, isNot(contains(path)));
      expect(afterClear.categoryOverrides[path], VideoCategory.movie);
    },
  );

  testWidgets(
    'Video History lists opened videos even without resume progress',
    (tester) async {
      final tempDir = Directory.systemTemp.createTempSync(
        'makaw_video_history_opened_',
      );
      addTearDown(() {
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      });
      final downloadDir = Directory(p.join(tempDir.path, 'Download'))
        ..createSync();
      final openedPath = p.join(downloadDir.path, 'Opened.Only.mp4');
      _writeDummyFile(openedPath);

      final service = VideoPlayerService();
      await tester.runAsync(
        () => service.scanAllVideos(
          force: true,
          scanRootsOverride: [tempDir.path],
        ),
      );
      service.markVideoOpened(openedPath);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            videoPlayerServiceProvider.overrideWith((ref) => service),
          ],
          child: const MaterialApp(
            home: Scaffold(body: VideoPlayerWidget()),
          ),
        ),
      );
      await tester.pumpAndSettle(
        const Duration(milliseconds: 100),
        EnginePhase.sendSemanticsUpdate,
        const Duration(seconds: 3),
      );

      await tester.tap(find.text('More'));
      await tester.pumpAndSettle(
        const Duration(milliseconds: 100),
        EnginePhase.sendSemanticsUpdate,
        const Duration(seconds: 3),
      );
      await tester.tap(find.text('History'));
      await tester.pumpAndSettle(
        const Duration(milliseconds: 100),
        EnginePhase.sendSemanticsUpdate,
        const Duration(seconds: 3),
      );

      expect(find.text('Opened.Only.mp4'), findsOneWidget);
      expect(find.text('Watched'), findsOneWidget);
    },
  );
}
