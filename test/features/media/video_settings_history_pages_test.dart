import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/app/providers/service_providers.dart';
import 'package:makaw/features/media/application/media_freshness_tracker.dart';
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
}
