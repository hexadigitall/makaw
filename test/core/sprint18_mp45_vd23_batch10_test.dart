import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/app/providers/service_providers.dart';
import 'package:makaw/core/storage/lrc_storage_service.dart';
import 'package:makaw/core/theme/makaw_theme.dart';
import 'package:makaw/features/browser/data/services/download_transfer.dart';
import 'package:makaw/features/browser/presentation/providers/download_manager_provider.dart';
import 'package:makaw/features/browser/presentation/providers/download_service.dart';
import 'package:makaw/features/manager/presentation/pages/downloads_page.dart';
import 'package:makaw/features/media/data/services/video_player_service.dart';
import 'package:makaw/features/media/presentation/pages/video_player_page.dart';
import 'package:makaw/features/music/data/services/music_player_service.dart';
import 'package:makaw/features/music/presentation/widgets/synced_lyrics_view.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _NoopHttpAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? stream,
    Future<void>? cancel,
  ) async =>
      ResponseBody.fromString('ok', 200);

  @override
  void close({bool force = false}) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  HttpOverrides? previousHttpOverrides;

  setUp(() {
    previousHttpOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    SharedPreferences.setMockInitialValues({});
  });

  tearDown(() {
    HttpOverrides.global = previousHttpOverrides;
  });

  group('MP4 — Download Bandwidth Cap & Throttle', () {
    test('BandwidthThrottle enforces byte rate limit, bypasses at 0, and aborts fast on cancel', () async {
      final token = CancelToken();
      final unthrottled = BandwidthThrottle(bytesPerSecondProvider: () => 0);
      final fastWatch = Stopwatch()..start();
      await unthrottled.consume(64 * 1024, token);
      fastWatch.stop();
      expect(fastWatch.elapsedMilliseconds, lessThan(100));

      // 20 KB across 2 chunks @ 20 KB/s takes ~1.0s (>= 700ms).
      final throttled = BandwidthThrottle(bytesPerSecondProvider: () => 20 * 1024);
      final slowWatch = Stopwatch()..start();
      await throttled.consume(10 * 1024, token);
      await throttled.consume(10 * 1024, token);
      slowWatch.stop();
      expect(slowWatch.elapsedMilliseconds, greaterThanOrEqualTo(700));

      // Cancelling aborts immediately while waiting.
      final cancelToken = CancelToken();
      final slowThrottle = BandwidthThrottle(bytesPerSecondProvider: () => 2048);
      unawaited(
        Future<void>.delayed(const Duration(milliseconds: 60)).then((_) {
          cancelToken.cancel('User paused');
        }),
      );
      await expectLater(
        () => slowThrottle.consume(64 * 1024, cancelToken),
        throwsA(isA<DioException>()),
      );
    });

    test('DownloadTransfer applies maxBytesPerSecond over loopback HttpServer', () async {
      final tmpDir = Directory.systemTemp.createTempSync('makaw_bw_transfer_');
      addTearDown(() {
        if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
      });

      final payload = Uint8List.fromList(List<int>.filled(48 * 1024, 65));
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((req) async {
        req.response.statusCode = 200;
        req.response.headers.set('content-length', payload.length);
        req.response.add(payload.sublist(0, 24 * 1024));
        await req.response.flush();
        req.response.add(payload.sublist(24 * 1024));
        await req.response.close();
      });

      final dio = Dio();
      final transfer = DownloadTransfer(tmpDir, 'sample.bin');
      final sw = Stopwatch()..start();
      final saved = await transfer.run(
        dio,
        'http://127.0.0.1:${server.port}/sample.bin',
        CancelToken(),
        (_, __) {},
        maxBytesPerSecond: () => 48 * 1024,
      );
      sw.stop();

      expect(saved.existsSync(), isTrue);
      expect(saved.lengthSync(), payload.length);
      expect(sw.elapsedMilliseconds, greaterThanOrEqualTo(700));
    });

    test('DownloadService persists maxBytesPerSecond across restarts', () async {
      final tmpDir = Directory.systemTemp.createTempSync('makaw_bw_svc_');
      addTearDown(() {
        if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
      });

      final svc1 = DownloadService(
        dio: Dio()..httpClientAdapter = _NoopHttpAdapter(),
        getDownloadDir: () => tmpDir.path,
        showNotification: (_) {},
        historyDirectory: () async => tmpDir,
      );
      addTearDown(svc1.dispose);
      await svc1.ready;
      expect(svc1.maxBytesPerSecond, 0);

      await svc1.setMaxBytesPerSecond(1024 * 1024);
      expect(svc1.maxBytesPerSecond, 1024 * 1024);

      final svc2 = DownloadService(
        dio: Dio()..httpClientAdapter = _NoopHttpAdapter(),
        getDownloadDir: () => tmpDir.path,
        showNotification: (_) {},
        historyDirectory: () async => tmpDir,
      );
      addTearDown(svc2.dispose);
      await svc2.ready;
      expect(svc2.maxBytesPerSecond, 1024 * 1024);
    });

    testWidgets('DownloadsPage AppBar Speed Limit preset menu updates DownloadService', (tester) async {
      final tmpDir = Directory.systemTemp.createTempSync('makaw_bw_ui_');
      addTearDown(() {
        if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
      });
      final svc = DownloadService(
        dio: Dio()..httpClientAdapter = _NoopHttpAdapter(),
        getDownloadDir: () => tmpDir.path,
        showNotification: (_) {},
        historyDirectory: () async => tmpDir,
      );
      await svc.ready;

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            downloadServiceProvider.overrideWith((ref) => svc),
          ],
          child: MaterialApp(
            theme: MakawTheme.materialDarkTheme,
            home: const MediaQuery(
              data: MediaQueryData(size: Size(360, 640)),
              child: DownloadsPage(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Speed limit: Unlimited'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('1 MB/s'));
      await tester.pumpAndSettle();

      expect(svc.maxBytesPerSecond, 1024 * 1024);
      expect(find.byTooltip('Speed limit: 1 MB/s'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      svc.dispose();
    });
  });

  group('MP5 — Persisted Per-Track Lyric Timing-Offset Nudge', () {
    test('MusicPlayerService persists per-track offsets and blocks Private/excluded paths', () async {
      final svc1 = MusicPlayerService();
      addTearDown(svc1.dispose);
      await svc1.loadLyricsOffsets();

      const track = '/storage/emulated/0/Music/Sunset.mp3';
      const privTrack = '/storage/emulated/0/.makaw_private_downloads/Hidden.mp3';
      const envTrack = '/storage/emulated/0/Music/.env';

      expect(svc1.lyricsOffsetForSong(track), 0);
      await svc1.setLyricsOffsetForSong(track, -750);
      expect(svc1.lyricsOffsetForSong(track), -750);

      // Private and excluded paths must never save or leak offsets.
      await svc1.setLyricsOffsetForSong(privTrack, 500);
      await svc1.setLyricsOffsetForSong(envTrack, 500);
      expect(svc1.lyricsOffsetForSong(privTrack), 0);
      expect(svc1.lyricsOffsetForSong(envTrack), 0);

      // Reload verifies persistence across instances.
      final svc2 = MusicPlayerService();
      addTearDown(svc2.dispose);
      await svc2.loadFavorites();
      expect(svc2.lyricsOffsetForSong(track), -750);

      await svc2.setLyricsOffsetForSong(track, 0);
      expect(svc2.lyricsOffsetForSong(track), 0);
    });

    testWidgets('SyncedLyricsView offset bar nudges by 0.25s/0.5s and resets cleanly on 360dp', (tester) async {
      int offsetMs = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(size: Size(360, 640)),
            child: Scaffold(
              body: StatefulBuilder(
                builder: (ctx, setState) => SizedBox(
                  height: 360,
                  child: SyncedLyricsView(
                    syncedLines: [
                      LrcLine(const Duration(seconds: 2), 'First lyric line'),
                      LrcLine(const Duration(seconds: 5), 'Second lyric line'),
                    ],
                    plainText: '',
                    sourceLabel: 'Synced LRC',
                    position: const Duration(seconds: 3),
                    accentColor: const Color(0xFF818CF8),
                    offsetMs: offsetMs,
                    onOffsetChanged: (next) => setState(() => offsetMs = next),
                    onOpenCreator: () {},
                    onSearchOnline: () {},
                    onImportFile: () {},
                    onPasteClipboard: () {},
                    onOpenLyricsFolder: () {},
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('+0.25s'));
      await tester.pump();
      expect(offsetMs, 250);
      expect(find.text('+0.25s (Reset)'), findsOneWidget);

      await tester.tap(find.text('-0.5s'));
      await tester.pump();
      expect(offsetMs, -250);
      expect(find.text('-0.25s (Reset)'), findsOneWidget);

      await tester.tap(find.text('-0.25s (Reset)'));
      await tester.pump();
      expect(offsetMs, 0);
      expect(tester.takeException(), isNull);
    });
  });

  group('VD3 — Per-Series Intro Skip Markers', () {
    test('VideoPlayerService persists intro markers per series across episodes and ignores movies/private', () async {
      final svc1 = VideoPlayerService();
      await svc1.loadResumePositions();

      const ep1 = '/storage/emulated/0/Movies/Dark.S01E01.mkv';
      const ep2 = '/storage/emulated/0/Movies/Dark.S01E02.mp4';
      const movie = '/storage/emulated/0/Movies/Arrival (2016).mp4';
      const privEp = '/storage/emulated/0/.makaw_private_downloads/Dark.S01E03.mp4';

      expect(svc1.introSkipMsForVideo(ep1), isNull);
      await svc1.setIntroSkipMsForVideo(ep1, 92000);
      expect(svc1.introSkipMsForVideo(ep1), 92000);
      expect(svc1.introSkipMsForVideo(ep2), 92000);

      await svc1.setIntroSkipMsForVideo(movie, 45000);
      await svc1.setIntroSkipMsForVideo(privEp, 45000);
      expect(svc1.introSkipMsForVideo(movie), isNull);
      expect(svc1.introSkipMsForVideo(privEp), isNull);

      final svc2 = VideoPlayerService();
      await svc2.loadResumePositions();
      expect(svc2.introSkipMsForVideo(ep2), 92000);

      await svc2.setIntroSkipMsForVideo(ep2, 0);
      expect(svc2.introSkipMsForVideo(ep1), isNull);
    });
  });

  group('VD2 — Guided Browser Intake from Video Watchlist & Open Cinema', () {
    test('buildGuidedBrowserSearchUrl formats safe queries and rejects Private/Incognito titles', () {
      final url = VideoPlayerWidget.buildGuidedBrowserSearchUrl(
        'Severance',
        episodeCode: 'S02E05',
      );
      expect(url, startsWith('https://www.google.com/search'));
      expect(url, contains('Severance'));
      expect(url, contains('S02E05'));

      expect(VideoPlayerWidget.buildGuidedBrowserSearchUrl(''), isEmpty);
      expect(VideoPlayerWidget.buildGuidedBrowserSearchUrl('/storage/Private/Clip'), isEmpty);
      expect(VideoPlayerWidget.buildGuidedBrowserSearchUrl('Incognito Session'), isEmpty);
      expect(VideoPlayerWidget.buildGuidedBrowserSearchUrl('.env secrets'), isEmpty);
    });

    testWidgets('Video Discover & Episodes sheet renders 3 in-video tabs cleanly without Browser redirect', (tester) async {
      final videoSvc = VideoPlayerService();
      String? launchedUrl;

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            videoPlayerServiceProvider.overrideWith((ref) => videoSvc),
          ],
          child: MaterialApp(
            theme: MakawTheme.materialDarkTheme,
            home: Scaffold(
              body: VideoPlayerWidget(
                onOpenInBrowser: (url) => launchedUrl = url,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.byTooltip('Watchlist & Continuity'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Video Discover & Episodes'), findsOneWidget);
      expect(find.text('Episodes (0)'), findsOneWidget);
      expect(
        find.descendant(of: find.byType(TabBar), matching: find.text('Discover')),
        findsOneWidget,
      );
      expect(find.text('Downloads'), findsOneWidget);

      await tester.tap(find.text('Downloads'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Auto-Download Guardrails'), findsOneWidget);
      expect(launchedUrl, isNull);
      await tester.pump(const Duration(seconds: 7));
    });
  });
}
