import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/app/providers/service_providers.dart';
import 'package:makaw/core/theme/makaw_theme.dart';
import 'package:makaw/features/browser/data/services/download_transfer.dart';
import 'package:makaw/features/browser/presentation/providers/download_service.dart';
import 'package:makaw/features/media/application/media_continuity_handoff.dart';
import 'package:makaw/features/music/data/services/music_player_service.dart';
import 'package:makaw/features/music/presentation/pages/music_player_page.dart';
import 'package:makaw/features/terminal/data/workstation_companion_service.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    HttpOverrides.global = null;
  });

  group('CN0 — Zero-Account LAN Media Stream, SHA-256 Pull & Progress Sync', () {
    test('MediaProgressMerger resolves conflicts by newest timestamp and strips private keys', () {
      const local = MediaProgressSyncPayload(
        deviceName: 'Redmi',
        updatedAtMs: 200,
        entries: {
          'Severance.S01E01.mkv': MediaProgressRecord(
            mediaKey: 'Severance.S01E01.mkv',
            kind: 'video',
            positionMs: 120000,
            durationMs: 2400000,
            completed: false,
            updatedAtMs: 200,
          ),
          '/storage/Private/secret.mp4': MediaProgressRecord(
            mediaKey: '/storage/Private/secret.mp4',
            kind: 'video',
            positionMs: 50000,
            durationMs: 90000,
            completed: false,
            updatedAtMs: 999,
          ),
          'XNXX_hidden.mp4': MediaProgressRecord(
            mediaKey: 'XNXX_hidden.mp4',
            kind: 'video',
            positionMs: 10000,
            durationMs: 50000,
            completed: false,
            updatedAtMs: 999,
          ),
        },
      );

      const remote = MediaProgressSyncPayload(
        deviceName: 'WindowsDesktop',
        updatedAtMs: 350,
        entries: {
          'Severance.S01E01.mkv': MediaProgressRecord(
            mediaKey: 'Severance.S01E01.mkv',
            kind: 'video',
            positionMs: 900000,
            durationMs: 2400000,
            completed: false,
            updatedAtMs: 350,
          ),
          '.env': MediaProgressRecord(
            mediaKey: '.env',
            kind: 'video',
            positionMs: 1,
            durationMs: 1,
            completed: false,
            updatedAtMs: 500,
          ),
          'Essence.mp3': MediaProgressRecord(
            mediaKey: 'Essence.mp3',
            kind: 'music',
            positionMs: 45000,
            durationMs: 248000,
            completed: false,
            updatedAtMs: 300,
          ),
        },
      );

      final merged = MediaProgressMerger.merge(local, remote);
      expect(merged.entries.keys, unorderedEquals(['Severance.S01E01.mkv', 'Essence.mp3']));
      expect(merged.entries['Severance.S01E01.mkv']?.positionMs, 900000);
      expect(merged.deviceName, 'WindowsDesktop');
    });

    test('WorkstationCompanionHost streams byte-ranges, blocks private files, verifies SHA-256 pull & syncs progress', () async {
      final rootDir = Directory.systemTemp.createTempSync('makaw_cn0_host_');
      final destDir = Directory.systemTemp.createTempSync('makaw_cn0_dest_');
      addTearDown(() {
        if (rootDir.existsSync()) rootDir.deleteSync(recursive: true);
        if (destDir.existsSync()) destDir.deleteSync(recursive: true);
      });

      final payload = List<int>.generate(24 * 1024, (i) => i % 251);
      final mediaFile = File(p.join(rootDir.path, 'Show.S01E01.mp4'))
        ..writeAsBytesSync(payload);
      Directory(p.join(rootDir.path, 'Private')).createSync();
      File(p.join(rootDir.path, 'Private', 'vault.mp4')).writeAsBytesSync([1, 2, 3]);
      File(p.join(rootDir.path, '.env')).writeAsStringSync('SECRET=123');

      final host = WorkstationCompanionHost(rootDir: rootDir.path, token: 'TOKEN123');
      final port = await host.start(preferredPort: 0);
      addTearDown(host.stop);

      final pairing = CompanionPairing(
        name: 'Desktop',
        host: '127.0.0.1',
        port: port,
        token: 'TOKEN123',
      );

      // 1. Unauthenticated stream request fails 401.
      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      final unauthReq = await client.getUrl(
        Uri.parse('${pairing.baseUrl}/v1/media/stream?path=Show.S01E01.mp4'),
      );
      final unauthResp = await unauthReq.close();
      expect(unauthResp.statusCode, 401);
      await unauthResp.drain();

      // 2. Private / .env files are rejected even with valid Bearer token.
      for (final blocked in ['Private/vault.mp4', '.env']) {
        final req = await client.getUrl(
          Uri.parse('${pairing.baseUrl}/v1/media/stream?path=$blocked'),
        );
        req.headers.set(HttpHeaders.authorizationHeader, 'Bearer ${pairing.token}');
        final resp = await req.close();
        expect(resp.statusCode, 404);
        await resp.drain();
      }

      // 3. Valid byte-range request returns 206 with exact slice.
      final rangeReq = await client.getUrl(
        Uri.parse('${pairing.baseUrl}/v1/media/stream?path=Show.S01E01.mp4'),
      );
      rangeReq.headers.set(HttpHeaders.authorizationHeader, 'Bearer ${pairing.token}');
      rangeReq.headers.set(HttpHeaders.rangeHeader, 'bytes=0-1023');
      final rangeResp = await rangeReq.close();
      expect(rangeResp.statusCode, 206);
      final rangeBytes = await rangeResp.fold<List<int>>([], (a, b) => a..addAll(b));
      expect(rangeBytes, payload.sublist(0, 1024));

      // 4. pullMediaFile verifies SHA-256 and avoids clobbering on duplicate pull.
      final expectedSha = await sha256File(mediaFile);
      final pull1 = await WorkstationCompanionClient.pullMediaFile(
        pairing,
        remotePath: 'Show.S01E01.mp4',
        destinationDir: destDir,
      );
      expect(pull1.verified, isTrue);
      expect(pull1.sha256Hex, expectedSha);
      expect(p.basename(pull1.file.path), 'Show.S01E01.mp4');
      expect(pull1.file.readAsBytesSync(), payload);

      final pull2 = await WorkstationCompanionClient.pullMediaFile(
        pairing,
        remotePath: 'Show.S01E01.mp4',
        destinationDir: destDir,
      );
      expect(p.basename(pull2.file.path), 'Show.S01E01 (1).mp4');

      // 5. syncMediaProgress exchanges merged timestamps over LAN.
      final synced = await WorkstationCompanionClient.syncMediaProgress(
        pairing,
        const MediaProgressSyncPayload(
          deviceName: 'Redmi',
          updatedAtMs: 500,
          entries: {
            'Show.S01E01.mp4': MediaProgressRecord(
              mediaKey: 'Show.S01E01.mp4',
              kind: 'video',
              positionMs: 42000,
              durationMs: 120000,
              completed: false,
              updatedAtMs: 500,
            ),
          },
        ),
      );
      expect(synced.entries['Show.S01E01.mp4']?.positionMs, 42000);
    });
  });

  group('MP4 — Safe Segmented Range Downloads & Queue Pause/Resume All', () {
    test('DownloadTransfer uses parallel segmented chunks on strong ETag + Accept-Ranges and falls back cleanly otherwise', () async {
      final tmpDir = Directory.systemTemp.createTempSync('makaw_mp4_seg_');
      addTearDown(() {
        if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
      });

      final payload = List<int>.generate(30 * 1024, (i) => (i * 7) % 256);
      var rangeEnabled = true;

      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((req) async {
        req.response.headers.set(HttpHeaders.etagHeader, '"v1-strong"');
        req.response.headers.contentType = ContentType.binary;
        if (rangeEnabled) {
          req.response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
        }
        if (req.method == 'HEAD') {
          req.response.statusCode = 200;
          req.response.contentLength = payload.length;
          await req.response.close();
          return;
        }
        final rh = req.headers.value(HttpHeaders.rangeHeader);
        if (rangeEnabled && rh != null) {
          final parsed = RangeHeaderParser.parse(rh, payload.length);
          if (parsed != null) {
            final slice = payload.sublist(parsed.start, parsed.end + 1);
            req.response.statusCode = 206;
            req.response.headers.set(
              HttpHeaders.contentRangeHeader,
              'bytes ${parsed.start}-${parsed.end}/${payload.length}',
            );
            req.response.contentLength = slice.length;
            req.response.add(slice);
            await req.response.close();
            return;
          }
        }
        req.response.statusCode = 200;
        req.response.contentLength = payload.length;
        req.response.add(payload);
        await req.response.close();
      });

      final dio = Dio();
      final tSeg = DownloadTransfer(tmpDir, 'segmented_movie.bin');
      final segFile = await tSeg.run(
        dio,
        'http://127.0.0.1:${server.port}/movie.bin',
        CancelToken(),
        (_, __) {},
        segmentedSegments: 3,
        segmentedMinBytes: 8 * 1024,
      );
      expect(tSeg.lastUsedSegmentCount, 3);
      expect(segFile.readAsBytesSync(), payload);
      await tSeg.discard();

      // Disable Accept-Ranges -> falls back transparently to single-stream.
      rangeEnabled = false;
      final tSingle = DownloadTransfer(tmpDir, 'fallback_movie.bin');
      final singleFile = await tSingle.run(
        dio,
        'http://127.0.0.1:${server.port}/movie.bin',
        CancelToken(),
        (_, __) {},
        segmentedSegments: 3,
        segmentedMinBytes: 8 * 1024,
      );
      expect(tSingle.lastUsedSegmentCount, 1);
      expect(singleFile.readAsBytesSync(), payload);
      await tSingle.discard();
    });

    test('DownloadService pauseAll and resumeAll toggle active/queued downloads cleanly', () async {
      final tmpDir = Directory.systemTemp.createTempSync('makaw_mp4_queue_');
      addTearDown(() {
        if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
      });

      final streamOpened = Completer<void>();
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((req) async {
        if (req.method == 'HEAD') {
          req.response.statusCode = 405;
          await req.response.close();
          return;
        }
        if (!streamOpened.isCompleted) streamOpened.complete();
        req.response.statusCode = 200;
        req.response.contentLength = 1024 * 1024;
        req.response.add([1, 2, 3, 4]);
        await req.response.flush();
        // Hold stream open until client cancels on pauseAll.
        await Future<void>.delayed(const Duration(seconds: 5));
        try {
          await req.response.close();
        } catch (_) {}
      });

      final svc = DownloadService(
        dio: Dio(),
        getDownloadDir: () => tmpDir.path,
        showNotification: (_) {},
        historyDirectory: () async => tmpDir,
      );
      svc.maxParallel = 1;
      await svc.ready;

      svc.enqueue('http://127.0.0.1:${server.port}/a.bin', filename: 'a.bin');
      svc.enqueue('http://127.0.0.1:${server.port}/b.bin', filename: 'b.bin');
      await streamOpened.future.timeout(const Duration(seconds: 3));

      expect(svc.hasActiveDownloads(), isTrue);
      final paused = svc.pauseAll();
      expect(paused, 2);
      expect(svc.hasActiveDownloads(), isFalse);
      expect(svc.hasPausedDownloads(), isTrue);

      final resumed = svc.resumeAll();
      expect(resumed, 2);
      for (final d in svc.downloads.toList()) {
        await svc.cancel(d);
      }
      await svc.flushHistory();
      svc.dispose();
    });
  });

  group('MP5 — High-Contrast Music Drive Mode UI', () {
    testWidgets('MusicPlayerWidget toggles Drive Mode and exits cleanly on 360x640 mobile', (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final svc = MusicPlayerService();
      addTearDown(svc.dispose);

      final track = SongInfo(
        id: 1,
        title: 'Last Last',
        artist: 'Burna Boy',
        album: 'Love Damini',
        filePath: p.join('tmp', 'music', 'last_last.mp3'),
        duration: 180000,
        size: 4000000,
      );
      svc.setSongsForTest([track]);
      svc.addToQueue(track);
      svc.currentIndex = 0;
      svc.setShowNowPlaying(true);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            musicPlayerServiceProvider.overrideWith((ref) => svc),
          ],
          child: MaterialApp(
            theme: MakawTheme.materialDarkTheme,
            home: const Scaffold(body: MusicPlayerWidget()),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);

      await tester.tap(find.byTooltip('Drive Mode'));
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.text('DRIVE MODE'), findsOneWidget);
      expect(find.text('Exit Drive Mode'), findsOneWidget);

      await tester.tap(find.text('Exit Drive Mode'));
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.text('DRIVE MODE'), findsNothing);
      expect(find.text('NOW PLAYING'), findsOneWidget);
    });
  });
}
