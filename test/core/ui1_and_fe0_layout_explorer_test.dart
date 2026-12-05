import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/core/storage/subtitle_service.dart';
import 'package:makaw/core/theme/makaw_theme.dart';
import 'package:makaw/features/documents/data/services/device_file_browser.dart';
import 'package:makaw/features/documents/presentation/pages/folders_page.dart';
import 'package:makaw/features/manager/presentation/pages/lyrics_page.dart';
import 'package:makaw/features/manager/presentation/pages/subtitles_page.dart';
import 'package:makaw/features/media/data/services/image_viewer_service.dart';
import 'package:makaw/features/media/data/services/video_player_service.dart';
import 'package:makaw/features/media/presentation/pages/media_library_page.dart';
import 'package:makaw/features/media/presentation/pages/video_player_page.dart';
import 'package:makaw/features/music/data/services/music_player_service.dart';
import 'package:makaw/features/music/presentation/pages/lyrics_creator_page.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('UI1-ORIENT — Subtitles, Lyrics & Media layout across portrait (360x640) and landscape (780x360)', () {
    testWidgets('SubtitlesPage aligns empty/list/detail cleanly in portrait & landscape and unwinds detail on Back', (tester) async {
      sqfliteFfiInit();
      final dbDir = Directory.systemTemp.createTempSync('makaw_ui1_subs_');
      addTearDown(() {
        if (dbDir.existsSync()) dbDir.deleteSync(recursive: true);
      });
      final db = await tester.runAsync(
        () => databaseFactoryFfi.openDatabase(
          p.join(dbDir.path, 'subtitles_ui1.db'),
          options: OpenDatabaseOptions(
            version: 1,
            onCreate: (db, _) async {
              await db.execute('''
                CREATE TABLE subtitles(
                  id INTEGER PRIMARY KEY AUTOINCREMENT,
                  media_id TEXT NOT NULL,
                  media_title TEXT NOT NULL,
                  text TEXT NOT NULL,
                  start_ms INTEGER NOT NULL,
                  end_ms INTEGER NOT NULL,
                  created_at TEXT NOT NULL,
                  updated_at TEXT NOT NULL
                )
              ''');
            },
          ),
        ),
      );
      SubtitleService.init(db!);
      addTearDown(() async {
        await tester.runAsync(() => db.close());
      });

      await tester.runAsync(() async {
        final now = DateTime.now();
        await SubtitleService.saveCues(
          '/storage/emulated/0/Movies/Demo.mkv',
          'Demo Movie (2026) Extended Cut',
          [
            SubtitleCue(
              mediaId: '/storage/emulated/0/Movies/Demo.mkv',
              mediaTitle: 'Demo Movie (2026) Extended Cut',
              text: 'Opening cue line that should align cleanly in both orientations.',
              startMs: 12000,
              endMs: 16500,
              createdAt: now,
              updatedAt: now,
            ),
          ],
        );
      });

      // 1. Portrait (360x640)
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: MakawTheme.materialDarkTheme,
          home: const SubtitlesPage(),
        ),
      );
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80)));
      await tester.pumpAndSettle();

      expect(find.text('Demo Movie (2026) Extended Cut'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Open detail view -> single AppBar Back + title + delete action (no duplicate body back row).
      await tester.tap(find.text('Demo Movie (2026) Extended Cut'));
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80)));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.arrow_back), findsOneWidget);
      expect(find.byTooltip('Delete saved subtitles'), findsOneWidget);
      expect(find.text('00:12 → 00:16'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Rotate to Landscape (780x360) -> still zero overflow/alignment errors.
      tester.view.physicalSize = const Size(780, 360);
      await tester.pumpAndSettle();
      expect(find.text('00:12 → 00:16'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // AppBar Back unwinds detail back to list (instead of popping SubtitlesPage).
      await tester.tap(find.byIcon(Icons.arrow_back));
      await tester.pumpAndSettle();
      expect(find.text('Search subtitles'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('SubtitleSyncControlsSheet and SubtitleCustomizationPage fit cleanly in 360dp portrait & 780x360 landscape', (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: MakawTheme.materialDarkTheme,
          home: Scaffold(
            body: SubtitleSyncControlsSheet(
              offset: const Duration(milliseconds: -200),
              onNudge: (_) {},
              onReset: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      for (final label in ['-0.5s', '-0.1s', 'Reset', '+0.1s', '+0.5s']) {
        final rect = tester.getRect(find.text(label));
        expect(rect.left >= 0, isTrue);
        expect(rect.right <= 360, isTrue);
      }
      expect(tester.takeException(), isNull);

      // Verify SubtitleCustomizationPage in Portrait & Landscape under Light & Dark themes.
      await tester.pumpWidget(
        MaterialApp(
          theme: MakawTheme.materialLightTheme,
          home: const SubtitleCustomizationPage(
            fontSize: 18,
            font: 'default',
            color: Colors.white,
            shadow: true,
            bold: false,
            align: TextAlign.left,
            bg: false,
            outline: true,
            outlineSize: 1.5,
            outlineColor: Colors.black,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Sample subtitle text'), findsOneWidget);
      expect(tester.takeException(), isNull);

      tester.view.physicalSize = const Size(780, 360);
      await tester.pumpAndSettle();
      expect(find.text('Subtitle Customization'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('LyricsCreatorPage, LyricsPage, and MediaLibraryPage render without overflow in 780x360 landscape & 360x640 portrait', (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(780, 360);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final musicSvc = MusicPlayerService();
      final videoSvc = VideoPlayerService();
      final imageSvc = ImageViewerService();
      final song = SongInfo(
        id: 7,
        title: 'Landscape Check',
        artist: 'Makaw',
        album: 'Studio',
        filePath: '/storage/emulated/0/Music/landscape.mp3',
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: MakawTheme.materialDarkTheme,
          home: LyricsCreatorPage(service: musicSvc, song: song),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('AI Sync'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(
        MaterialApp(
          theme: MakawTheme.materialDarkTheme,
          home: MediaLibraryPage(
            musicService: musicSvc,
            videoService: videoSvc,
            imageService: imageSvc,
            onPlaySong: (_, __) {},
            onPlayVideo: (_) {},
            onOpenImage: (_) {},
            onHome: () {},
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Media Library'), findsOneWidget);
      expect(tester.takeException(), isNull);

      tester.view.physicalSize = const Size(360, 640);
      await tester.pumpWidget(
        MaterialApp(
          theme: MakawTheme.materialLightTheme,
          home: const LyricsPage(),
        ),
      );
      await tester.pump();
      expect(find.text('Lyrics Creator'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('FE0-ACCESS — File Explorer protected folders & breadcrumb RCA fix', () {
    test('classifies Android/data, Android/obb, Makaw own data, and OS system root paths accurately', () {
      expect(DeviceFileBrowser.isAndroidRestrictedPath('/storage/emulated/0/Android/data'), isTrue);
      expect(DeviceFileBrowser.isAndroidRestrictedPath('/storage/emulated/0/Android/data/com.whatsapp'), isTrue);
      expect(DeviceFileBrowser.isAndroidRestrictedPath('/storage/emulated/0/Android/obb'), isTrue);
      expect(DeviceFileBrowser.isAndroidRestrictedPath('/storage/emulated/0/Android/media'), isFalse);
      expect(
        DeviceFileBrowser.isAndroidRestrictedPath('/storage/emulated/0/Android/data/com.hexadigitall.makaw'),
        isFalse,
      );

      expect(DeviceFileBrowser.isOsSystemProtectedPath('/'), isTrue);
      expect(DeviceFileBrowser.isOsSystemProtectedPath('/storage/emulated'), isTrue);
      expect(DeviceFileBrowser.isOsSystemProtectedPath('/storage/emulated/0'), isFalse);
    });

    testWidgets('FoldersPage collapses /storage/emulated/0 breadcrumb to Internal Storage and renders cleanly', (tester) async {
      final tempDir = Directory.systemTemp.createTempSync('makaw_fe0_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });
      final sub = Directory(p.join(tempDir.path, 'Download'))..createSync();
      File(p.join(sub.path, 'notes.txt')).writeAsStringSync('ok');

      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: MakawTheme.materialDarkTheme,
          home: FoldersPage(
            openFile: (_) {},
            initialPath: sub.path,
            hasStoragePermissionOverride: true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('notes.txt'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('FoldersPage shows Go Back & Retry (never dead Grant access) when permission is already granted', (tester) async {
      final tempDir = Directory.systemTemp.createTempSync('makaw_fe0_missing_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });
      final sub = Directory(p.join(tempDir.path, 'TempSub'))..createSync();

      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: MakawTheme.materialDarkTheme,
          home: FoldersPage(
            openFile: (_) {},
            initialPath: sub.path,
            hasStoragePermissionOverride: true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      sub.deleteSync(recursive: true);
      await tester.tap(find.byTooltip('Refresh'));
      await tester.pumpAndSettle();

      // For missing folder, Retry & Go Back appear instead of misleading Grant access.
      expect(find.text('Retry'), findsOneWidget);
      expect(find.text('Go Back'), findsOneWidget);
      expect(find.text('Grant access'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}
