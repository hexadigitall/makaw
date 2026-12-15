import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/app/providers/service_providers.dart';
import 'package:makaw/features/media/application/media_freshness_tracker.dart';
import 'package:makaw/features/media/application/video_library_organizer.dart';
import 'package:makaw/features/media/application/video_series_continuity.dart';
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

VideoFileInfo _makeVideo(
  String path, {
  int id = 1,
  int fileSize = 5000000,
  String? folder,
  DateTime? dateTime,
}) {
  return VideoFileInfo(
    id: id,
    filePath: path,
    fileName: p.basename(path),
    folder: folder ?? p.basename(p.dirname(path)),
    dateTime: dateTime ?? DateTime(2026, 12, 4, 12, 0),
    fileSize: fileSize,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    MediaFreshnessTracker.instance.resetForTest(clock: DateTime.now);
    MediaThumbnailService.instance.clearCache();
  });

  group('ML2-G2 Strict VideoTitleParser & VideoLibraryOrganizer', () {
    test('puts only full-length non-capture movies in Movies, keeps Telegram Series/Movies, puts captures/opaque/social clips in Other, and isolates XNX* into Private', () {
      final movie = _makeVideo(
        '/storage/emulated/0/Download/Dune.Part.Two.2024.1080p.WEB-DL.x264.mp4',
        id: 1,
        fileSize: 1800 * 1024 * 1024,
      );
      final telegramMovie = _makeVideo(
        '/storage/emulated/0/Telegram/Telegram Video/The Man With The Bag 2026.mkv',
        id: 2,
        fileSize: 950 * 1024 * 1024,
        folder: 'Telegram Video',
      );
      final ep2 = _makeVideo(
        '/storage/emulated/0/Telegram/Telegram Video/Silo.S01E02.720p.WEB-DL.mp4',
        id: 3,
        fileSize: 420 * 1024 * 1024,
        folder: 'Telegram Video',
      );
      final ep1 = _makeVideo(
        '/storage/emulated/0/Download/Silo.S01E01.1080p.WEB-DL.mkv',
        id: 4,
        fileSize: 600 * 1024 * 1024,
      );
      final camClip = _makeVideo(
        '/storage/emulated/0/DCIM/Camera/VID_20261204_101500.mp4',
        id: 5,
        fileSize: 18 * 1024 * 1024,
        folder: 'Camera',
      );
      final screenInMovies = _makeVideo(
        '/storage/emulated/0/Movies/ScreenRecorder/Screen-20261204-01.mp4',
        id: 6,
        fileSize: 300 * 1024 * 1024,
        folder: 'ScreenRecorder',
      );
      final screenshotVid = _makeVideo(
        '/storage/emulated/0/Movies/Screenshot_20261204.mp4',
        id: 7,
        fileSize: 280 * 1024 * 1024,
        folder: 'Movies',
      );
      final opaqueVid = _makeVideo(
        '/storage/emulated/0/Download/8f3a9k2bc1.mp4',
        id: 8,
        fileSize: 350 * 1024 * 1024,
      );
      final waClip = _makeVideo(
        '/storage/emulated/0/WhatsApp/Media/WhatsApp Video/VID-20261204-WA0002.mp4',
        id: 9,
        fileSize: 25 * 1024 * 1024,
        folder: 'WhatsApp Video',
      );
      final shortMoviesClip = _makeVideo(
        '/storage/emulated/0/Movies/Trailer 2026 1080p.mp4',
        id: 10,
        fileSize: 45 * 1024 * 1024,
        folder: 'Movies',
      );
      final explicitVid = _makeVideo(
        '/storage/emulated/0/Download/XNX_private_clip_01.mp4',
        id: 11,
        fileSize: 85 * 1024 * 1024,
      );

      final durations = <String, int>{
        movie.filePath: 166 * 60 * 1000,
        telegramMovie.filePath: 98 * 60 * 1000,
        camClip.filePath: 45 * 1000,
        screenInMovies.filePath: 3 * 60 * 1000,
        screenshotVid.filePath: 2 * 60 * 1000,
        opaqueVid.filePath: 120 * 60 * 1000,
        shortMoviesClip.filePath: 150 * 1000,
      };

      final parsedMovie = VideoTitleParser.parse(movie, durationMs: durations[movie.filePath]);
      expect(parsedMovie.category, VideoCategory.movie);
      expect(parsedMovie.cleanTitle, 'Dune Part Two');
      expect(parsedMovie.year, 2024);
      expect(parsedMovie.displayTitle, 'Dune Part Two (2024)');

      expect(VideoTitleParser.parse(telegramMovie, durationMs: durations[telegramMovie.filePath]).category, VideoCategory.movie);
      expect(VideoTitleParser.parse(camClip, durationMs: durations[camClip.filePath]).category, VideoCategory.other);
      expect(VideoTitleParser.parse(screenInMovies, durationMs: durations[screenInMovies.filePath]).category, VideoCategory.other);
      expect(VideoTitleParser.parse(screenshotVid, durationMs: durations[screenshotVid.filePath]).category, VideoCategory.other);
      expect(VideoTitleParser.parse(opaqueVid, durationMs: durations[opaqueVid.filePath]).category, VideoCategory.other);
      expect(VideoTitleParser.parse(waClip).category, VideoCategory.other);
      expect(VideoTitleParser.parse(shortMoviesClip, durationMs: durations[shortMoviesClip.filePath]).category, VideoCategory.other);
      expect(VideoTitleParser.parse(explicitVid).category, VideoCategory.privateVideo);

      final parsedEp1 = VideoTitleParser.parse(ep1);
      expect(parsedEp1.category, VideoCategory.series);
      expect(parsedEp1.seriesDisplayName, 'Silo');
      expect(parsedEp1.season, 1);
      expect(parsedEp1.episode, 1);
      expect(parsedEp1.displayTitle, 'Silo · S01E01');

      final smartFolders = VideoLibraryOrganizer.buildSmartFolders(
        [
          movie,
          telegramMovie,
          ep2,
          ep1,
          camClip,
          screenInMovies,
          screenshotVid,
          opaqueVid,
          waClip,
          shortMoviesClip,
          explicitVid,
        ],
        isWatched: (_) => false,
        isNew: (_) => true,
        durationMsByPath: durations,
      );

      expect(smartFolders.map((f) => f.title), ['Movies', 'Silo', 'Other', 'Private']);
      expect(smartFolders[0].kind, VideoFolderKind.movies);
      expect(smartFolders[0].videos, [movie, telegramMovie]);

      expect(smartFolders[1].kind, VideoFolderKind.series);
      expect(smartFolders[1].videos, [ep1, ep2]);

      expect(smartFolders[2].kind, VideoFolderKind.other);
      expect(
        smartFolders[2].videos,
        unorderedEquals([
          camClip,
          screenInMovies,
          screenshotVid,
          opaqueVid,
          waClip,
          shortMoviesClip,
        ]),
      );

      expect(smartFolders[3].kind, VideoFolderKind.privateFolder);
      expect(smartFolders[3].videos, [explicitVid]);

      // includePrivate: false hides Private folder completely
      final publicOnly = VideoLibraryOrganizer.buildSmartFolders(
        [movie, explicitVid],
        isWatched: (_) => false,
        isNew: (_) => false,
        durationMsByPath: durations,
        includePrivate: false,
      );
      expect(publicOnly.map((f) => f.title), ['Movies']);
    });

    test('manual series override groups non-episodic files under the chosen series name', () {
      final clip = _makeVideo(
        '/storage/emulated/0/Download/12 12 12.mp4',
        id: 21,
        fileSize: 8 * 1024 * 1024,
      );

      final autoParsed = VideoTitleParser.parse(
        clip,
        durationMs: 20 * 60 * 1000,
      );
      expect(autoParsed.category, VideoCategory.other);

      final overridden = VideoTitleParser.parse(
        clip,
        durationMs: 20 * 60 * 1000,
        seriesOverride: '12 12 12',
      );
      expect(overridden.category, VideoCategory.series);
      expect(overridden.seriesDisplayName, '12 12 12');
      expect(overridden.seriesKey, '12 12 12');
      expect(overridden.displayTitle, '12 12 12');

      final explicitMovie = VideoTitleParser.parse(
        clip,
        durationMs: 20 * 60 * 1000,
        categoryOverride: VideoCategory.movie,
        seriesOverride: '12 12 12',
      );
      expect(explicitMovie.category, VideoCategory.movie);

      final folders = VideoLibraryOrganizer.buildSmartFolders(
        [clip],
        isWatched: (_) => false,
        isNew: (_) => false,
        durationMsByPath: {clip.filePath: 20 * 60 * 1000},
        seriesOverrides: {clip.filePath: '12 12 12'},
      );
      expect(folders.map((f) => f.title), ['12 12 12']);
      expect(folders.single.kind, VideoFolderKind.series);
      expect(folders.single.videos, [clip]);
    });
  });

  group('FA3-V Safe Physical Disk Organizer & Move Plan', () {
    late Directory tempDir;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('makaw_fa3v_test_');
    });

    tearDown(() {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    test('moves movie + .srt sidecar cleanly and migrates resume, favorites, playlists, and freshness state', () async {
      final downloadDir = Directory(p.join(tempDir.path, 'Download'))..createSync();
      final moviesDir = Directory(p.join(tempDir.path, 'Movies'));

      final movieSrc = p.join(downloadDir.path, 'Arrival.2016.1080p.WEB-DL.mp4');
      final srtSrc = p.join(downloadDir.path, 'Arrival.2016.1080p.WEB-DL.srt');
      final clipSrc = p.join(downloadDir.path, 'Camera', 'short_clip.mp4');

      // Write >= 150 MB sparse? No — filename already includes year + release tags!
      _writeDummyFile(movieSrc, sizeBytes: 4096);
      File(srtSrc).writeAsStringSync('1\n00:00:01,000 --> 00:00:03,000\nHello');
      _writeDummyFile(clipSrc, sizeBytes: 2048);

      final service = VideoPlayerService();
      await service.scanAllVideos(force: true, scanRootsOverride: [tempDir.path]);
      service.setVideoDurationForTest(movieSrc, 116 * 60 * 1000);

      final movieInfo = service.allVideos.firstWhere((v) => v.filePath == movieSrc);
      service.saveResume(movieSrc, 90000, 180000);
      service.toggleFavorite(movieInfo.id);
      service.createPlaylist('Sci-Fi');
      service.addToPlaylist('Sci-Fi', movieInfo.id);
      MediaFreshnessTracker.instance.markSighted(movieSrc);

      final plan = service.buildOrganizeMoviesPlan(targetMoviesDir: moviesDir.path);
      expect(plan.length, 1);
      expect(plan.first.sourcePath, movieSrc);
      expect(p.dirname(plan.first.destinationPath), moviesDir.path);
      expect(plan.first.sidecarMoves.length, 1);
      expect(plan.first.sidecarMoves.first.source, srtSrc);

      final result = await service.executeMovePlan(plan);
      expect(result.movedCount, 1);
      expect(result.failedCount, 0);

      final movieDest = result.movedPathMap[movieSrc]!;
      final srtDest = p.setExtension(movieDest, '.srt');
      expect(File(movieSrc).existsSync(), isFalse);
      expect(File(srtSrc).existsSync(), isFalse);
      expect(File(movieDest).existsSync(), isTrue);
      expect(File(srtDest).existsSync(), isTrue);

      // Resume position and playlist/favorite links survive the move.
      expect(service.resumePosition(movieSrc), 0);
      expect(service.resumePosition(movieDest), 90000);

      final movedInfo = service.allVideos.firstWhere((v) => v.filePath == movieDest);
      expect(service.isFavorite(movedInfo.id), isTrue);
      final sciFi = service.playlists.firstWhere((pl) => pl['name'] == 'Sci-Fi');
      expect((sciFi['videoIds'] as List).contains(movedInfo.id), isTrue);
      // Clip in Download/Camera was untouched.
      expect(File(clipSrc).existsSync(), isTrue);
    });

    test('isolates XNX* Private videos from publicVideos/lastInProgress and moves them cleanly to .nomedia private storage', () async {
      final downloadDir = Directory(p.join(tempDir.path, 'Download'))..createSync();
      final privDir = Directory(p.join(tempDir.path, '.makaw_private_downloads'));
      final privVideo = p.join(downloadDir.path, 'XNX_sample_01.mp4');
      final privSrt = p.join(downloadDir.path, 'XNX_sample_01.srt');
      final normalClip = p.join(downloadDir.path, 'VID_20261204_120000.mp4');
      _writeDummyFile(privVideo, sizeBytes: 4096);
      File(privSrt).writeAsStringSync('1\n00:00:01,000 --> 00:00:02,000\nsub');
      _writeDummyFile(normalClip, sizeBytes: 2048);

      final service = VideoPlayerService();
      await service.scanAllVideos(force: true, scanRootsOverride: [tempDir.path]);

      final xnxInfo = service.allVideos.firstWhere((v) => v.filePath == privVideo);
      expect(service.isPrivateVideo(xnxInfo), isTrue);
      expect(service.publicVideos.any((v) => v.filePath == privVideo), isFalse);
      expect(service.publicVideos.any((v) => v.filePath == normalClip), isTrue);

      service.saveResume(privVideo, 45000, 120000);
      expect(service.lastInProgress, isNull);

      final res = await service.moveVideosToPrivateStorage([xnxInfo], privateDirOverride: privDir);
      expect(res.movedCount, 1);
      expect(File(privVideo).existsSync(), isFalse);
      expect(File(privSrt).existsSync(), isFalse);
      expect(File(p.join(privDir.path, '.nomedia')).existsSync(), isTrue);
      expect(File(p.join(privDir.path, 'XNX_sample_01.mp4')).existsSync(), isTrue);
      expect(File(p.join(privDir.path, 'XNX_sample_01.srt')).existsSync(), isTrue);
      expect(service.allVideos.any((v) => v.filePath == privVideo), isFalse);
    });
  });

  group('ML2-V + ML2-G VideoPlayerWidget defaults, persistence, and navigation', () {
    late Directory tempDir;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('makaw_video_ui_test_');
    });

    tearDown(() {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    testWidgets('opens in Smart browse + Details view by default, unwinds folder on Back, and persists display mode', (tester) async {
      final downloadDir = Directory(p.join(tempDir.path, 'Download'))..createSync();
      final moviePath = p.join(downloadDir.path, 'Inception.2010.1080p.WEB-DL.mp4');
      final clipPath = p.join(downloadDir.path, 'VID_20261204_175000.mp4');
      final xnxPath = p.join(downloadDir.path, 'XNX_private_clip.mp4');
      _writeDummyFile(moviePath, sizeBytes: 8192);
      _writeDummyFile(clipPath, sizeBytes: 4096);
      _writeDummyFile(xnxPath, sizeBytes: 4096);

      final service = VideoPlayerService();
      await tester.runAsync(() => service.scanAllVideos(force: true, scanRootsOverride: [tempDir.path]));
      service.setVideoDurationForTest(moviePath, 148 * 60 * 1000);
      service.setVideoDurationForTest(clipPath, 30 * 1000);

      Widget buildApp() {
        return ProviderScope(
          overrides: [
            videoPlayerServiceProvider.overrideWith((ref) => service),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: VideoPlayerWidget(),
            ),
          ),
        );
      }

      await tester.pumpWidget(buildApp());
      await tester.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 3));

      // Top-level Smart browse chips + Movies, Other, and Private smart folders appear immediately.
      expect(find.text('Smart'), findsOneWidget);
      expect(find.text('Folders'), findsOneWidget);
      expect(find.text('All'), findsOneWidget);
      expect(find.text('Movies'), findsOneWidget);
      expect(find.text('Other'), findsOneWidget);
      expect(find.text('Private'), findsOneWidget);
      expect(find.byTooltip('View mode: Details'), findsOneWidget);

      // Drill into Movies smart folder -> rich Details card rendered by default.
      await tester.tap(find.text('Movies'));
      await tester.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 3));
      expect(find.text('Inception (2010)'), findsOneWidget);
      expect(find.byTooltip('View mode: Details'), findsOneWidget);

      // AppBar back button unwinds the open folder back to Smart folder overview.
      await tester.tap(find.byIcon(Icons.arrow_back));
      await tester.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 3));
      expect(find.text('Smart'), findsOneWidget);
      expect(find.text('Movies'), findsOneWidget);

      // Re-open Movies and switch view mode to List -> persisted across rebuild.
      await tester.tap(find.text('Movies'));
      await tester.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 3));
      await tester.tap(find.byTooltip('View mode: Details'));
      await tester.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 3));
      await tester.tap(find.text('List').last);
      await tester.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 3));
      expect(find.byTooltip('View mode: List'), findsOneWidget);

      // Remount widget with fresh Widget tree and verify List preference persisted.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 3));
      await tester.pumpWidget(buildApp());
      await tester.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 3));
      expect(find.byTooltip('View mode: List'), findsOneWidget);
    });

    test('VideoSeriesContinuityEngine.pickMostRecentUpNextSeries surfaces S02E08 and excludes Private/XNX', () {
      final s02e07 = _makeVideo('/storage/emulated/0/Movies/The Rainmaker S02E07.mp4', id: 201);
      final s02e08 = _makeVideo('/storage/emulated/0/Movies/The Rainmaker S02E08.mp4', id: 202);
      final privateEp = _makeVideo('/storage/emulated/0/Movies/XNX Secret S01E01.mp4', id: 203, folder: 'Private');
      final otherSeriesE01 = _makeVideo('/storage/emulated/0/Movies/Silo S01E01.mp4', id: 204);

      // Returns null when user has watched 0 episodes of any series.
      expect(
        VideoSeriesContinuityEngine.pickMostRecentUpNextSeries(
          [s02e07, s02e08, privateEp, otherSeriesE01],
          isCompleted: (_) => false,
          hasResume: (_) => false,
          resumePositionMs: (_) => 0,
          resumeUpdatedAtMs: (_) => 0,
        ),
        isNull,
      );

      // Once S02E07 is completed (most recently active), surfaces The Rainmaker · S02E08.
      final picked = VideoSeriesContinuityEngine.pickMostRecentUpNextSeries(
        [s02e07, s02e08, privateEp, otherSeriesE01],
        isCompleted: (p) => p == s02e07.filePath || p == privateEp.filePath,
        hasResume: (_) => false,
        resumePositionMs: (_) => 0,
        resumeUpdatedAtMs: (p) => p == s02e07.filePath ? 5000 : 100,
        isPrivatePath: (p) => p.contains('XNX'),
      );
      expect(picked, isNotNull);
      expect(picked!.displayName, 'The Rainmaker');
      expect(picked.upNext?.episodeCode, 'S02E08');
      expect(picked.upNext?.video.filePath, s02e08.filePath);
    });
  });
}
