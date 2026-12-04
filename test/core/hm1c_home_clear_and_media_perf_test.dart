import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/app/providers/service_providers.dart';
import 'package:makaw/core/theme/makaw_theme.dart';
import 'package:makaw/features/media/application/video_library_organizer.dart';
import 'package:makaw/features/media/data/services/image_viewer_service.dart';
import 'package:makaw/features/media/data/services/media_thumbnail_service.dart';
import 'package:makaw/features/media/data/services/video_player_service.dart';
import 'package:makaw/features/media/presentation/pages/media_library_page.dart';
import 'package:makaw/features/media/presentation/pages/video_player_page.dart';
import 'package:makaw/features/music/data/services/music_player_service.dart';
import 'package:makaw/features/portal/domain/home_activity.dart';
import 'package:makaw/features/portal/domain/home_clear_state.dart';
import 'package:makaw/features/portal/presentation/pages/makaw_home_portal_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('HM1-C — Non-destructive bulk Clear state for Home Continue & Recent', () {
    test('clearContinue hides all existing items without cycling next-in-line items', () {
      final state = HomeClearState();

      // Multiple browser entries and files exist prior to Clear (t=1000..1500).
      expect(state.isContinueAllowed('browser_https://a.example', 1000), isTrue);
      expect(state.isContinueAllowed('browser_https://b.example', 900), isTrue);
      expect(state.isContinueAllowed('file_/tmp/doc1.pdf', 1200), isTrue);
      expect(state.isContinueAllowed('file_/tmp/doc2.pdf', 1100), isTrue);
      expect(state.isContinueAllowed('video_/tmp/clip.mp4', 1300), isTrue);
      expect(state.isContinueAllowed('music_current', 1400), isTrue);

      state.clearContinue(
        nowMs: 2000,
        activeVideoPaths: ['/tmp/clip.mp4'],
        hasMusic: true,
      );

      // Every existing Continue candidate (even secondary ones not previously top-1) stays hidden.
      expect(state.isContinueAllowed('browser_https://a.example', 1000), isFalse);
      expect(state.isContinueAllowed('browser_https://b.example', 900), isFalse);
      expect(state.isContinueAllowed('file_/tmp/doc1.pdf', 1200), isFalse);
      expect(state.isContinueAllowed('file_/tmp/doc2.pdf', 1100), isFalse);
      expect(state.isContinueAllowed('video_/tmp/clip.mp4', 1300), isFalse);
      expect(state.isContinueAllowed('video_tile_/tmp/clip.mp4', 1300), isFalse);
      expect(state.isContinueAllowed('music_current', 1400), isFalse);
      // Even null-timestamp legacy items are cleared once watermark is set.
      expect(state.isContinueAllowed('browser_https://legacy.example', null), isFalse);

      // An item opened strictly AFTER clearContinue re-surfaces when un-dismissed.
      state.markReopened(['browser_https://c.example', 'recent_browser_https://c.example']);
      expect(state.isContinueAllowed('browser_https://c.example', 2500), isTrue);
    });

    test('clearRecent hides all existing files & history without erasing underlying data', () {
      final state = HomeClearState();
      expect(state.isRecentAllowed('recent_file_/tmp/a.pdf', 500), isTrue);
      expect(state.isRecentAllowed('recent_browser_https://news.test', 700), isTrue);

      state.clearRecent(nowMs: 1000);

      expect(state.isRecentAllowed('recent_file_/tmp/a.pdf', 500), isFalse);
      expect(state.isRecentAllowed('recent_browser_https://news.test', 700), isFalse);
      expect(state.isRecentAllowed('recent_file_/tmp/older.pdf', null), isFalse);

      // New activity strictly after t=1000 appears in Recent again.
      expect(state.isRecentAllowed('recent_file_/tmp/fresh.pdf', 1100), isTrue);
      expect(state.isRecentAllowed('recent_browser_https://fresh.test', 1200), isTrue);
    });

    test('dismissItem hides single item and markReopened restores it on active reopen', () {
      final state = HomeClearState();
      state.dismissItem('file_/tmp/report.pdf');

      expect(state.isContinueAllowed('file_/tmp/report.pdf', 5000), isFalse);
      expect(
        state.isRecentAllowed(
          'recent_file_/tmp/report.pdf',
          5000,
          linkedContinueId: 'file_/tmp/report.pdf',
        ),
        isFalse,
      );

      state.markReopened(['file_/tmp/report.pdf', 'recent_file_/tmp/report.pdf']);
      expect(state.isContinueAllowed('file_/tmp/report.pdf', 5000), isTrue);
      expect(
        state.isRecentAllowed(
          'recent_file_/tmp/report.pdf',
          5000,
          linkedContinueId: 'file_/tmp/report.pdf',
        ),
        isTrue,
      );
    });

    testWidgets('MakawHomePortalPage Clear buttons trigger bulk clear callbacks', (tester) async {
      tester.view.physicalSize = const Size(720, 1640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      var clearedContinue = 0;
      var clearedRecent = 0;

      final items = [
        HomeActivityItem(
          id: 'browser_https://one.test',
          title: 'First Page',
          subtitle: 'Continue browsing',
          icon: Icons.public_rounded,
          accent: Colors.cyan,
          onTap: () {},
        ),
        HomeActivityItem(
          id: 'file_/tmp/two.pdf',
          title: 'Second Doc.pdf',
          subtitle: 'PDF · 1m ago',
          icon: Icons.picture_as_pdf_rounded,
          accent: Colors.redAccent,
          onTap: () {},
        ),
      ];

      await tester.pumpWidget(
        MaterialApp(
          theme: MakawTheme.materialDarkTheme,
          home: MakawHomePortalPage(
            onNavigate: (_) {},
            onOpenEcosystem: (_) {},
            onOpenQrScanner: () {},
            onToggleIncognito: () {},
            onOpenAiAssistant: () {},
            onOpenSearch: () {},
            onNewTab: () {},
            continueItems: items,
            recentItems: items,
            onClearContinue: () => clearedContinue++,
            onClearRecent: () => clearedRecent++,
          ),
        ),
      );

      final clearLabels = find.text('Clear');
      expect(clearLabels, findsNWidgets(2));

      await tester.tap(clearLabels.first);
      await tester.pump();
      expect(clearedContinue, 1);

      await tester.ensureVisible(clearLabels.last);
      await tester.tap(clearLabels.last);
      await tester.pump();
      expect(clearedRecent, 1);
    });
  });

  group('ML0-PERF — Thumbnail cache bounds, VideoPlayerService memoization & opaque push', () {
    test('MediaThumbnailService enforces maxCacheEntries LRU bound', () {
      final svc = MediaThumbnailService.instance;
      svc.clearCache();
      addTearDown(svc.clearCache);

      for (var i = 0; i < MediaThumbnailService.maxCacheEntries + 25; i++) {
        svc.seedThumbnailForTest('/tmp/media_$i.mp4', Uint8List.fromList([i % 255]));
      }

      expect(svc.cachedEntryCount, MediaThumbnailService.maxCacheEntries);
      expect(svc.hasCached('/tmp/media_0.mp4'), isFalse);
      expect(
        svc.hasCached('/tmp/media_${MediaThumbnailService.maxCacheEntries + 24}.mp4'),
        isTrue,
      );
    });

    test('VideoPlayerService caches lastInProgress & publicVideos and invalidates on updates', () async {
      SharedPreferences.setMockInitialValues({});
      final tempDir = await Directory.systemTemp.createTemp('makaw_ml0_perf_');
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      final vid = File('${tempDir.path}/Feature.Movie.2026.1080p.mp4')..writeAsBytesSync([0, 1, 2]);
      final svc = VideoPlayerService();

      svc.saveResume(vid.path, 60000, 3600000);
      expect(svc.lastInProgress, equals(vid.path));
      expect(svc.resumeUpdatedAt(vid.path), greaterThan(0));
      // Second call uses cached path without error.
      expect(svc.lastInProgress, equals(vid.path));

      // Moving video category to privateVideo invalidates publicVideos & lastInProgress.
      await svc.setVideoCategoryOverride(vid.path, VideoCategory.privateVideo);
      expect(svc.lastInProgress, isNull);
      expect(svc.publicVideos, isEmpty);

      // Restoring category invalidates caches again.
      await svc.setVideoCategoryOverride(vid.path, null);
      expect(svc.lastInProgress, equals(vid.path));
    });

    testWidgets('MediaLibraryPage renders cleanly over opaque SlideTransition without errors', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final musicSvc = MusicPlayerService();
      final videoSvc = VideoPlayerService();
      final imageSvc = ImageViewerService();

      await tester.pumpWidget(
        MaterialApp(
          theme: MakawTheme.materialLightTheme,
          home: Builder(
            builder: (ctx) => Scaffold(
              body: ElevatedButton(
                onPressed: () {
                  Navigator.of(ctx).push(
                    PageRouteBuilder(
                      opaque: true,
                      transitionDuration: const Duration(milliseconds: 180),
                      pageBuilder: (_, __, ___) => MediaLibraryPage(
                        musicService: musicSvc,
                        videoService: videoSvc,
                        imageService: imageSvc,
                        onPlaySong: (_, __) {},
                        onPlayVideo: (_) {},
                        onOpenImage: (_) {},
                        onHome: () => Navigator.of(ctx).pop(),
                      ),
                      transitionsBuilder: (_, anim, __, child) => SlideTransition(
                        position: Tween<Offset>(
                          begin: const Offset(1.0, 0.0),
                          end: Offset.zero,
                        ).animate(anim),
                        child: child,
                      ),
                    ),
                  );
                },
                child: const Text('Open Media'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Media'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 90));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byType(MediaLibraryPage), findsOneWidget);
      expect(find.text('Media Library'), findsOneWidget);
    });
  });

  group('ML2-MENU — Media Library header & synchronized Video Tool menus', () {
    testWidgets('MediaLibraryPage header omits Video/Music icons so full title fits cleanly', (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: MakawTheme.materialLightTheme,
          home: MediaLibraryPage(
            musicService: MusicPlayerService(),
            videoService: VideoPlayerService(),
            imageService: ImageViewerService(),
            onPlaySong: (_, __) {},
            onPlayVideo: (_) {},
            onOpenImage: (_) {},
            onHome: () {},
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(tester.takeException(), isNull);
      expect(find.text('Media Library'), findsOneWidget);
      final appBar = find.byType(AppBar);
      expect(find.descendant(of: appBar, matching: find.byIcon(Icons.smart_display_rounded)), findsNothing);
      expect(find.descendant(of: appBar, matching: find.byIcon(Icons.library_music_rounded)), findsNothing);
      expect(find.descendant(of: appBar, matching: find.byIcon(Icons.more_vert_rounded)), findsOneWidget);
    });

    testWidgets('VideoPlayerWidget mobile selection bar fits Delete seamlessly and item menu is unified', (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final tempDir = Directory.systemTemp.createTempSync('makaw_ml2_menu_');
      addTearDown(() {
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      });
      final dl = Directory('${tempDir.path}/Download')..createSync();
      final vidPath = '${dl.path}/Matrix.1999.1080p.mp4';
      File(vidPath).writeAsBytesSync(List<int>.filled(4096, 0x2A));

      final videoService = VideoPlayerService();
      await tester.runAsync(() => videoService.scanAllVideos(force: true, scanRootsOverride: [tempDir.path]));
      videoService.setVideoDurationForTest(vidPath, 136 * 60 * 1000);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            videoPlayerServiceProvider.overrideWith((ref) => videoService),
          ],
          child: MaterialApp(
            theme: MakawTheme.materialDarkTheme,
            home: const Scaffold(body: VideoPlayerWidget()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Duplicate top Videos/Playlists pill row was removed; only Smart/Folders/All + footer Playlists exist.
      expect(find.text('Smart'), findsOneWidget);
      expect(find.text('Videos'), findsNothing);

      // Open All mode so individual video card menu + multi-select are visible.
      await tester.tap(find.text('All'));
      await tester.pumpAndSettle();

      // Open per-video overflow menu and verify unified working actions without dead stubs.
      final itemMenus = find.descendant(
        of: find.byType(ListView),
        matching: find.byIcon(Icons.more_vert),
      );
      await tester.tap(itemMenus.first);
      await tester.pumpAndSettle();
      expect(find.text('Details'), findsOneWidget);
      expect(find.text('Delete'), findsOneWidget);
      expect(find.text('Change category…'), findsOneWidget);
      expect(find.text('Play as audio'), findsNothing);
      expect(find.text('Stop after this track'), findsNothing);

      // Dismiss popup menu.
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      // Enter selection mode via toolbar overflow -> Select.
      final toolbarOverflow = find.byIcon(Icons.more_vert).first;
      await tester.tap(toolbarOverflow);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Select'));
      await tester.pumpAndSettle();

      // Compact mobile selection bar shows Play, Move, Delete, and More overflow without overflow.
      expect(tester.takeException(), isNull);
      expect(find.text('0 selected'), findsOneWidget);
      expect(find.byIcon(Icons.play_arrow_rounded), findsOneWidget);
      expect(find.byIcon(Icons.drive_file_move_outlined), findsOneWidget);
      expect(find.byIcon(Icons.delete_outline_rounded), findsOneWidget);
      expect(find.byTooltip('More selection actions'), findsOneWidget);
    });
  });
}
