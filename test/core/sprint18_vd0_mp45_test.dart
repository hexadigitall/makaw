import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/features/browser/domain/entities/media_item.dart';
import 'package:makaw/features/browser/presentation/pages/media_sniffer_page.dart';
import 'package:makaw/features/media/application/video_series_continuity.dart';
import 'package:makaw/features/media/domain/entities/video_file_info.dart';
import 'package:makaw/features/music/application/music_smart_mixes.dart';
import 'package:makaw/features/music/data/services/music_player_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('VD0 — Local Series Continuity, Missing Episodes & Collections', () {
    test('detects missing episodes, picks Up Next accurately, and excludes Private/VR1 files', () {
      final videos = [
        VideoFileInfo(
          id: 1,
          filePath: '/storage/Movies/Severance/Season 1/Severance.S01E01.1080p.mkv',
          fileName: 'Severance.S01E01.1080p.mkv',
          folder: 'Season 1',
          fileSize: 500 * 1024 * 1024,
        ),
        VideoFileInfo(
          id: 2,
          filePath: '/storage/Movies/Severance/Season 1/Severance.S01E02.1080p.mkv',
          fileName: 'Severance.S01E02.1080p.mkv',
          folder: 'Season 1',
          fileSize: 480 * 1024 * 1024,
        ),
        VideoFileInfo(
          id: 3,
          filePath: '/storage/Movies/Severance/Season 1/Severance.S01E04.1080p.mkv',
          fileName: 'Severance.S01E04.1080p.mkv',
          folder: 'Season 1',
          fileSize: 520 * 1024 * 1024,
        ),
        // Must be completely isolated from continuity stats
        VideoFileInfo(
          id: 4,
          filePath: '/data/user/0/makaw/.makaw_private_downloads/Severance.S01E03.mkv',
          fileName: 'Severance.S01E03.mkv',
          folder: 'Private',
          fileSize: 300 * 1024 * 1024,
        ),
      ];

      final completed = {'/storage/Movies/Severance/Season 1/Severance.S01E01.1080p.mkv'};
      final resuming = {'/storage/Movies/Severance/Season 1/Severance.S01E02.1080p.mkv'};

      final summary = VideoSeriesContinuityEngine.summarizeSeries(
        videos,
        isCompleted: completed.contains,
        hasResume: resuming.contains,
        resumePositionMs: (p) => resuming.contains(p) ? 620000 : 0,
      );

      expect(summary, isNotNull);
      expect(summary!.totalEpisodes, 3);
      expect(summary.watchedCount, 1);
      expect(summary.watchedBytes, 500 * 1024 * 1024);
      expect(summary.missingEpisodeCodes, ['S01E03']);
      expect(summary.upNext?.episodeCode, 'S01E02');
      expect(summary.statusBadge, contains('Up Next: S01E02'));
      expect(summary.statusBadge, contains('Missing S01E03'));

      // Once S01E02 completes, Up Next advances to S01E04 automatically
      completed.add('/storage/Movies/Severance/Season 1/Severance.S01E02.1080p.mkv');
      resuming.clear();
      final nextSummary = VideoSeriesContinuityEngine.summarizeSeries(
        videos,
        isCompleted: completed.contains,
        hasResume: resuming.contains,
      );
      expect(nextSummary!.upNext?.episodeCode, 'S01E04');
      expect(nextSummary.watchedCount, 2);

      // Franchise / sequel collection detection groups related multi-part films
      final movies = [
        VideoFileInfo(
          id: 10,
          filePath: '/storage/Movies/Dune (2021) 1080p BluRay.mkv',
          fileName: 'Dune (2021) 1080p BluRay.mkv',
          folder: 'Movies',
          fileSize: 900 * 1024 * 1024,
        ),
        VideoFileInfo(
          id: 11,
          filePath: '/storage/Movies/Dune Part Two (2024) 1080p WEB-DL.mkv',
          fileName: 'Dune Part Two (2024) 1080p WEB-DL.mkv',
          folder: 'Movies',
          fileSize: 950 * 1024 * 1024,
        ),
        VideoFileInfo(
          id: 12,
          filePath: '/storage/Movies/Arrival (2016) 1080p BluRay.mkv',
          fileName: 'Arrival (2016) 1080p BluRay.mkv',
          folder: 'Movies',
          fileSize: 800 * 1024 * 1024,
        ),
      ];
      final collections = VideoSeriesContinuityEngine.detectCollections(movies);
      expect(collections.length, 1);
      expect(collections.single.displayName, 'Dune');
      expect(collections.single.movies.length, 2);
    });
  });

  group('MP5 — Cancellable Fade-Out Sleep Timer & Offline Smart Mixes', () {
    test('setTimerDuration fades smoothly before pausing, cancels cleanly, and restores 1.0 volume', () async {
      final musicSvc = MusicPlayerService();
      addTearDown(musicSvc.dispose);

      final volumeLog = <double>[];
      var paused = false;

      // Schedule then cancel immediately to ensure superseded timers never fire
      musicSvc.setTimerDuration(
        const Duration(milliseconds: 50),
        fadeDuration: const Duration(milliseconds: 40),
        onVolumeStep: (v) async => volumeLog.add(v),
        onFinishPause: () async => paused = true,
      );
      musicSvc.cancelTimer(onVolumeStep: (v) async => volumeLog.add(v));
      await Future<void>.delayed(const Duration(milliseconds: 90));
      expect(paused, isFalse);
      expect(musicSvc.hasTimer, isFalse);

      // Run a real fade-out countdown and verify smooth volume attenuation + pause + 1.0 restore
      final done = Completer<void>();
      musicSvc.setTimerDuration(
        const Duration(milliseconds: 120),
        fadeDuration: const Duration(milliseconds: 100),
        onVolumeStep: (v) async => volumeLog.add(v),
        onFinishPause: () async {
          paused = true;
          if (!done.isCompleted) done.complete();
        },
      );
      await done.future.timeout(const Duration(seconds: 2));
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(paused, isTrue);
      expect(musicSvc.hasTimer, isFalse);
      expect(volumeLog.length, greaterThanOrEqualTo(5));
      expect(volumeLog.first, lessThan(1.0));
      expect(volumeLog.last, 1.0);
    });

    test('MusicSmartMixes builds deterministic mixes while excluding private/credential tracks', () {
      const now = 1700000000000;
      const oldPlay = now - (20 * 24 * 60 * 60 * 1000);
      final songs = [
        SongInfo(id: 1, title: 'Heavy Hit', artist: 'A', album: 'Alb', filePath: '/Music/hit.mp3'),
        SongInfo(id: 2, title: 'Fresh Drop', artist: 'B', album: 'Alb', filePath: '/Music/fresh.flac'),
        SongInfo(id: 3, title: 'Nostalgia Fav', artist: 'C', album: 'Alb', filePath: '/Music/oldfav.mp3'),
        SongInfo(id: 4, title: 'Secret', artist: 'D', album: 'Alb', filePath: '/data/.makaw_private_downloads/secret.mp3'),
      ];

      final mixes = MusicSmartMixes.buildAll(
        songs,
        playCounts: {'/Music/hit.mp3': 18, '/Music/oldfav.mp3': 4},
        lastPlayedMs: {'/Music/hit.mp3': now, '/Music/oldfav.mp3': oldPlay},
        favoritePaths: {'/Music/hit.mp3', '/Music/oldfav.mp3'},
        nowMs: now,
      );

      final byKind = {for (final m in mixes) m.kind: m};
      expect(byKind[SmartMixKind.mostPlayed]!.tracks.first.title, 'Heavy Hit');
      expect(byKind[SmartMixKind.neverPlayed]!.tracks.map((s) => s.title), ['Fresh Drop']);
      expect(byKind[SmartMixKind.forgottenFavorites]!.tracks.map((s) => s.title), ['Nostalgia Fav']);
      for (final m in mixes) {
        expect(m.tracks.any((s) => s.title == 'Secret'), isFalse);
      }
    });
  });

  group('MP4 — MediaSnifferPage Grouped Video/Audio Quality Picker', () {
    testWidgets('splits formats into Video & Audio groups with size/bitrate labels and preserves audio pick type', (tester) async {
      MediaItem? chosen;

      final items = [
        MediaItem(
          url: 'https://cdn.example.org/default.mp4',
          type: 'video',
          title: 'Keynote Talk',
          formats: [
            MediaFormat(
              label: '720p',
              url: 'https://cdn.example.org/720.mp4',
              mimeType: 'video/mp4',
              height: 720,
              sizeBytes: 18 * 1024 * 1024,
            ),
            MediaFormat(
              label: '1080p',
              url: 'https://cdn.example.org/1080.mp4',
              mimeType: 'video/mp4',
              height: 1080,
              sizeBytes: 42 * 1024 * 1024,
            ),
            MediaFormat(
              label: 'M4A Audio',
              url: 'https://cdn.example.org/audio.m4a',
              mimeType: 'audio/mp4',
              bitrate: 128000,
              sizeBytes: (3.5 * 1024 * 1024).round(),
            ),
          ],
        ),
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MediaSnifferPage(
              items: items,
              onDownload: (m) => chosen = m,
              onDownloadAll: (_) {},
              onClear: () {},
              onDelete: (_) {},
              onRename: (_, __) {},
              showToast: (_) {},
              onStitch: (_) {},
            ),
          ),
        ),
      );

      expect(find.text('Video'), findsOneWidget);
      expect(find.text('Audio'), findsOneWidget);
      expect(find.text('1080p · 42.0 MB'), findsOneWidget);
      expect(find.text('720p · 18.0 MB'), findsOneWidget);
      expect(find.text('M4A Audio · 128 kbps · 3.5 MB'), findsOneWidget);

      await tester.tap(find.text('M4A Audio · 128 kbps · 3.5 MB'));
      await tester.pump();

      expect(chosen, isNotNull);
      expect(chosen!.type, 'audio');
      expect(chosen!.variantLabel, 'M4A Audio');
      expect(chosen!.url, 'https://cdn.example.org/audio.m4a');
    });
  });
}
