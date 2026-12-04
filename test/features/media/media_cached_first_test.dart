import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/app/providers/service_providers.dart';
import 'package:makaw/features/media/application/media_freshness_tracker.dart';
import 'package:makaw/features/media/data/services/media_thumbnail_service.dart';
import 'package:makaw/features/media/data/services/video_player_service.dart';
import 'package:makaw/features/music/data/services/music_player_service.dart';
import 'package:makaw/features/music/presentation/pages/music_player_page.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

// Valid 1x1 transparent PNG bytes for zero-flash artwork verification.
final Uint8List _k1x1Png = Uint8List.fromList(const [
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
  0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
  0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41,
  0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00,
  0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
  0x42, 0x60, 0x82,
]);

void _writeDummyMediaFile(String filePath, {int sizeBytes = 4096}) {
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

  group('ML0 cached-first media library & non-destructive refresh', () {
    test('hydrates cached songs & videos immediately on startup while excluding private and sensitive paths', () async {
      final cachedSongs = [
        SongInfo(
          id: 1,
          title: 'Sunrise',
          artist: 'Makaw',
          album: 'Morning',
          filePath: '/storage/emulated/0/Music/sunrise.mp3',
          duration: 180000,
          size: 4200000,
        ).toJson(),
        SongInfo(
          id: 2,
          title: 'Private Audio',
          artist: 'Hidden',
          album: '',
          filePath: '/data/user/0/com.hexadigitall.makaw/files/.makaw_private_downloads/secret.mp3',
          duration: 120000,
          size: 2000000,
        ).toJson(),
      ];
      final cachedVideos = [
        VideoFileInfo(
          id: 10,
          filePath: '/storage/emulated/0/Movies/demo.mp4',
          fileName: 'demo.mp4',
          folder: 'Movies',
          dateTime: DateTime.now().subtract(const Duration(hours: 2)),
          fileSize: 8000000,
        ).toJson(),
        VideoFileInfo(
          id: 11,
          filePath: '/data/user/0/com.hexadigitall.makaw/files/.makaw_private_downloads/private.mp4',
          fileName: 'private.mp4',
          folder: '.makaw_private_downloads',
          dateTime: DateTime.now(),
          fileSize: 9000000,
        ).toJson(),
        VideoFileInfo(
          id: 12,
          filePath: '/storage/emulated/0/Movies/.env',
          fileName: '.env',
          folder: 'Movies',
          dateTime: DateTime.now(),
          fileSize: 2048,
        ).toJson(),
      ];

      SharedPreferences.setMockInitialValues({
        'songList': jsonEncode(cachedSongs),
        'cached_videos_v1': jsonEncode(cachedVideos),
      });

      final musicService = MusicPlayerService();
      final videoService = VideoPlayerService();
      addTearDown(musicService.dispose);

      await musicService.init();
      await videoService.loadCachedVideos();

      expect(musicService.isScanning, isFalse);
      expect(musicService.allSongs.length, 1);
      expect(musicService.allSongs.single.title, 'Sunrise');

      expect(videoService.isScanning, isFalse);
      expect(videoService.allVideos.length, 1);
      expect(videoService.allVideos.single.fileName, 'demo.mp4');
    });

    test('session 15-minute TTL prevents rescans on tool re-open while force:true refreshes immediately', () async {
      final tempDir = Directory.systemTemp.createTempSync('makaw_ml0_ttl_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const metaChannel = MethodChannel('com.hexadigitall.makaw/metadata');
      messenger.setMockMethodCallHandler(metaChannel, (call) async {
        if (call.method == 'extractMetadataBatch') {
          final paths = (call.arguments['paths'] as List).cast<String>();
          return paths
              .map((path) => {
                    'path': path,
                    'title': p.basenameWithoutExtension(path),
                    'artist': 'Tester',
                    'album': 'ML0',
                    'duration': 180000,
                  })
              .toList();
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(metaChannel, null));

      _writeDummyMediaFile(p.join(tempDir.path, 'track1.mp3'));
      _writeDummyMediaFile(p.join(tempDir.path, 'clip1.mp4'));

      final musicService = MusicPlayerService();
      final videoService = VideoPlayerService();
      addTearDown(musicService.dispose);

      await musicService.scanAllSongs(scanRootsOverride: [tempDir.path]);
      await videoService.scanAllVideos(scanRootsOverride: [tempDir.path]);

      expect(musicService.hasCompletedScan, isTrue);
      expect(videoService.hasCompletedScan, isTrue);
      expect(musicService.allSongs.length, 1);
      expect(videoService.allVideos.length, 1);

      // Add a second file on disk; non-forced re-open within 15m TTL must NOT rescan.
      _writeDummyMediaFile(p.join(tempDir.path, 'track2.mp3'));
      _writeDummyMediaFile(p.join(tempDir.path, 'clip2.mp4'));

      await musicService.scanAllSongs(force: false, scanRootsOverride: [tempDir.path]);
      await videoService.scanAllVideos(force: false, scanRootsOverride: [tempDir.path]);
      expect(musicService.allSongs.length, 1);
      expect(videoService.allVideos.length, 1);

      // Explicit force: true refresh picks up both new files immediately.
      await musicService.scanAllSongs(force: true, scanRootsOverride: [tempDir.path]);
      await videoService.scanAllVideos(force: true, scanRootsOverride: [tempDir.path]);
      expect(musicService.allSongs.length, 2);
      expect(videoService.allVideos.length, 2);
    });

    test('populated VideoPlayerService never truncates allVideos to 5 items mid-scan', () async {
      final tempDir = Directory.systemTemp.createTempSync('makaw_ml0_video_atomic_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      final seeded = [
        for (var i = 1; i <= 12; i++)
          VideoFileInfo(
            id: i,
            filePath: p.join(tempDir.path, 'cached_$i.mp4'),
            fileName: 'cached_$i.mp4',
            folder: 'cached',
            dateTime: DateTime.now().subtract(const Duration(days: 3)),
            fileSize: 4096,
          ).toJson(),
      ];
      SharedPreferences.setMockInitialValues({'cached_videos_v1': jsonEncode(seeded)});

      for (var i = 1; i <= 8; i++) {
        _writeDummyMediaFile(p.join(tempDir.path, 'fresh_$i.mp4'));
      }

      final videoService = VideoPlayerService();
      await videoService.loadCachedVideos();
      expect(videoService.allVideos.length, 12);

      final observedCounts = <int>[];
      videoService.addListener(() {
        observedCounts.add(videoService.allVideos.length);
      });

      await videoService.scanAllVideos(force: true, scanRootsOverride: [tempDir.path]);

      // Mid-scan must never drop to 5 items (old destructive % 5 streaming bug).
      expect(observedCounts, isNot(contains(5)));
      expect(observedCounts.last, 8);
      expect(videoService.allVideos.length, 8);
    });

    testWidgets('populated MusicPlayerWidget never shows full-screen spinner during force refresh', (tester) async {
      final tempDir = Directory.systemTemp.createTempSync('makaw_ml0_music_ui_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      final trackPath = p.join(tempDir.path, 'steady_groove.mp3');
      _writeDummyMediaFile(trackPath);

      SharedPreferences.setMockInitialValues({
        'songList': jsonEncode([
          SongInfo(
            id: 42,
            title: 'Steady Groove',
            artist: 'Makaw Band',
            album: 'Cached',
            filePath: trackPath,
            duration: 185000,
            size: 4096,
          ).toJson(),
        ]),
      });

      var holdMetadata = false;
      final metaGate = Completer<List<dynamic>>();
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const metaChannel = MethodChannel('com.hexadigitall.makaw/metadata');
      messenger.setMockMethodCallHandler(metaChannel, (call) async {
        if (call.method == 'extractMetadataBatch') {
          if (holdMetadata) return metaGate.future;
          return [
            {
              'path': trackPath,
              'title': 'Steady Groove',
              'artist': 'Makaw Band',
              'album': 'Cached',
              'duration': 185000,
            }
          ];
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(metaChannel, null));

      final musicService = MusicPlayerService();
      addTearDown(musicService.dispose);
      await tester.runAsync(() async {
        await musicService.init();
        // Mark initial scan completed so MusicPlayerWidget.initState skips a redundant scan.
        await musicService.scanAllSongs(scanRootsOverride: [tempDir.path]);
      });
      expect(musicService.allSongs.length, 1);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            musicPlayerServiceProvider.overrideWith((ref) => musicService),
          ],
          child: const MaterialApp(
            home: MusicPlayerWidget(),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('Steady Groove'), findsOneWidget);

      // Start an in-flight forced scan; the track MUST stay visible with no full-screen spinner.
      holdMetadata = true;
      late Future<void> scanFuture;
      await tester.runAsync(() async {
        scanFuture = musicService.scanAllSongs(
          force: true,
          scanRootsOverride: [tempDir.path],
        );
        // Yield briefly so real directory walk reaches the held metadata channel call.
        await Future<void>.delayed(const Duration(milliseconds: 25));
      });
      await tester.pump();

      expect(musicService.isScanning, isTrue);
      expect(find.text('Steady Groove'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.byType(LinearProgressIndicator), findsWidgets);

      metaGate.complete([
        {
          'path': trackPath,
          'title': 'Steady Groove',
          'artist': 'Makaw Band',
          'album': 'Cached',
          'duration': 185000,
        }
      ]);
      await tester.runAsync(() => scanFuture);
      await tester.pump();

      expect(musicService.isScanning, isFalse);
      expect(find.text('Steady Groove'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });

    testWidgets('MediaArtworkWidget renders cached thumbnail bytes on frame 0 without fallback icon flash', (tester) async {
      const samplePath = '/storage/emulated/0/Movies/cached_thumb.mp4';
      MediaThumbnailService.instance.seedThumbnailForTest(samplePath, _k1x1Png);

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: MediaArtworkWidget(
              filePath: samplePath,
              isVideo: true,
              width: 80,
              height: 80,
            ),
          ),
        ),
      );

      // Single frame — no extra pump() needed when bytes are already cached!
      expect(find.byType(Image), findsOneWidget);
      expect(find.byIcon(Icons.videocam_rounded), findsNothing);
    });
  });

  group('Unified NEW badge freshness tracker (status-wise & 48h/24h duration-wise)', () {
    test('clears NEW immediately on open/resume, expires sighted items at 24h, and caps all files at 48h (no 7-day Download override)', () {
      var now = DateTime(2026, 12, 4, 10, 0);
      final tracker = MediaFreshnessTracker(clock: () => now);
      MediaFreshnessTracker.instance.resetForTest(clock: () => now);

      const downloadVideo = '/storage/emulated/0/Download/fresh_movie.mp4';
      const sightedVideo = '/storage/emulated/0/Movies/sighted_clip.mp4';
      const oldDownload = '/storage/emulated/0/Download/week_old_clip.mp4';
      const skewedVideo = '/storage/emulated/0/Movies/future_mtime.mp4';

      tracker.recordCatalog({
        downloadVideo: now.subtract(const Duration(hours: 2)),
        sightedVideo: now.subtract(const Duration(hours: 4)),
        oldDownload: now.subtract(const Duration(hours: 50)),
        skewedVideo: now.add(const Duration(days: 30)),
      });

      // 1. Fresh unopened video < 48h is NEW.
      expect(tracker.isNew(downloadVideo), isTrue);

      // 2. Old file > 48h in /Download is NEVER NEW (kills 7-day Download override).
      expect(tracker.isNew(oldDownload), isFalse);

      // 3. Video with resume progress (even before markOpened) is NEVER NEW.
      expect(
        tracker.isNew(downloadVideo, hasResumeOrProgress: true),
        isFalse,
      );

      // 4. Opening a video clears NEW at 0ms and stays false even if progress is later cleared.
      expect(tracker.markOpened(downloadVideo), isTrue);
      expect(tracker.isNew(downloadVideo, hasResumeOrProgress: false), isFalse);

      // 5. Sighted unplayed video stays NEW for 24h after sighting, then expires cleanly
      //    even while total arrival age is still < 48h.
      expect(tracker.isNew(sightedVideo), isTrue);
      tracker.markSighted(sightedVideo);
      now = now.add(const Duration(hours: 12));
      expect(tracker.isNew(sightedVideo), isTrue);
      now = now.add(const Duration(hours: 13)); // 25h after sighting, 29h after arrival
      expect(tracker.isNew(sightedVideo), isFalse);

      // 6. Future clock-skewed mtime is anchored to discovery time and expires after 48h.
      now = now.add(const Duration(hours: 25)); // 50h after discovery
      expect(tracker.isNew(skewedVideo), isFalse);
    });

    test('VideoPlayerService.isNewFile clears NEW immediately via markVideoOpened and stays false after clearResume', () {
      var now = DateTime(2026, 12, 4, 10, 0);
      MediaFreshnessTracker.instance.resetForTest(clock: () => now);
      final service = VideoPlayerService();

      final tempDir = Directory.systemTemp.createTempSync('makaw_ml0_new_video_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });
      final videoPath = p.join(tempDir.path, 'episode1.mp4');
      _writeDummyMediaFile(videoPath);

      service.registerNewDownload(videoPath);
      expect(service.isNewFile(videoPath), isTrue);

      service.markVideoOpened(videoPath);
      expect(service.isNewFile(videoPath), isFalse);

      // Simulating "Play from the start" (clearResume) must NEVER resurrect NEW.
      service.clearResume(videoPath);
      expect(service.isNewFile(videoPath), isFalse);
    });
  });
}
