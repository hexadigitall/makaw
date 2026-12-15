import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/core/platform/file_exclusion_filter.dart';
import 'package:makaw/core/services/privacy_gate_service.dart';
import 'package:makaw/core/storage/file_recents_service.dart';
import 'package:makaw/features/browser/presentation/providers/download_manager_provider.dart';
import 'package:makaw/features/browser/presentation/providers/download_service.dart';
import 'package:makaw/features/documents/data/services/document_state_service.dart';
import 'package:makaw/features/manager/presentation/pages/downloads_page.dart';
import 'package:makaw/features/media/data/services/video_player_service.dart';
import 'package:makaw/features/music/data/services/music_player_service.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    // Allow loopback HttpServer connections under TestWidgetsFlutterBinding.
    HttpOverrides.global = null;
  });

  group('HM0-B private downloads isolation & persistence', () {
    late Directory rootDir;
    late Directory publicDir;
    late Directory historyDir;
    late HttpServer server;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      // PV3: private tab is privacy-gated; pre-unlock for isolation tests.
      privacyGateService.markUnlocked();
      addTearDown(privacyGateService.lockNow);
      rootDir = Directory.systemTemp.createTempSync('makaw_hm0b_');
      publicDir = Directory(p.join(rootDir.path, 'public_downloads'))
        ..createSync();
      historyDir = Directory(p.join(rootDir.path, 'app_docs'))..createSync();
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) async {
        if (req.uri.path == '/secret.pdf') {
          req.response.headers.contentType = ContentType('application', 'pdf');
          req.response.add(utf8.encode('%PDF-1.4\nPrivate HM0-B Payload\n'));
        } else if (req.uri.path == '/clip.mp4') {
          req.response.headers.contentType = ContentType('video', 'mp4');
          req.response.add(List<int>.filled(1024, 42));
        } else {
          req.response.statusCode = 404;
        }
        await req.response.close();
      });
    });

    tearDown(() async {
      await server.close(force: true);
      if (rootDir.existsSync()) {
        rootDir.deleteSync(recursive: true);
      }
    });

    DownloadService makeService({void Function(DownloadItem)? onComplete}) {
      return DownloadService(
        dio: Dio(),
        getDownloadDir: () => publicDir.path,
        showNotification: (_) {},
        historyDirectory: () async => historyDir,
        onComplete: onComplete,
      );
    }

    test(
      'private download writes to app-private dir with .nomedia, survives restart, and never leaks to public stores',
      () async {
        final completed = Completer<DownloadItem>();
        final svc = makeService(
          onComplete: (item) {
            if (!completed.isCompleted) completed.complete(item);
          },
        );
        addTearDown(svc.dispose);
        await svc.ready;

        final url = 'http://127.0.0.1:${server.port}/secret.pdf';
        await svc.enqueue(url, filename: 'secret.pdf', isPrivate: true);
        final done = await completed.future.timeout(const Duration(seconds: 5));
        await svc.flushHistory();

        expect(done.state, DownloadState.completed);
        expect(done.isPrivate, isTrue);
        expect(done.savePath, isNotNull);
        final savedFile = File(done.savePath!);
        expect(savedFile.existsSync(), isTrue);
        expect(savedFile.readAsStringSync(), contains('Private HM0-B Payload'));

        // Stored strictly inside .makaw_private_downloads with .nomedia marker.
        final privateDir = Directory(
          p.join(historyDir.path, FileExclusionFilter.privateDownloadsDirName),
        );
        expect(p.isWithin(privateDir.path, savedFile.path), isTrue);
        expect(File(p.join(privateDir.path, '.nomedia')).existsSync(), isTrue);
        expect(FileExclusionFilter.isPrivateManagedPath(savedFile.path), isTrue);
        expect(FileExclusionFilter.shouldExclude(savedFile.path), isTrue);

        // Completely absent from public downloads folder, public list, and public JSON.
        expect(publicDir.listSync(), isEmpty);
        expect(svc.downloads, isEmpty);
        expect(svc.privateDownloads.length, 1);
        final publicHistoryFile = File(
          p.join(historyDir.path, 'makaw_downloads.json'),
        );
        if (publicHistoryFile.existsSync()) {
          expect(jsonDecode(publicHistoryFile.readAsStringSync()), isEmpty);
        }

        // Simulate app restart: new DownloadService loads persisted private history cleanly.
        final restarted = makeService();
        addTearDown(restarted.dispose);
        await restarted.ready;
        expect(restarted.downloads, isEmpty);
        expect(restarted.privateDownloads.length, 1);
        expect(restarted.privateDownloads.single.filename, 'secret.pdf');
        expect(restarted.privateDownloads.single.isPrivate, isTrue);
        expect(restarted.privateDownloads.single.savePath, savedFile.path);

        // Reopen / resume privacy guards: private paths return early before touching DB/prefs.
        await FileRecentsService.record(savedFile.path);
        await DocumentStateService.saveProgress(
          savedFile.path,
          currentPage: 3,
          scrollProgress: 0.5,
        );
        expect(DocumentStateService.peekState(savedFile.path), isNull);

        final videoSvc = VideoPlayerService();
        videoSvc.registerNewDownload(savedFile.path);
        videoSvc.setActiveVideo(path: savedFile.path, title: 'secret.pdf');
        videoSvc.saveResume(savedFile.path, 15000, 60000);
        expect(videoSvc.allVideos, isEmpty);
        expect(videoSvc.activeVideoPath, isNull);
        expect(videoSvc.hasResume(savedFile.path), isFalse);
        expect(videoSvc.resumePosition(savedFile.path), 0);

        final musicSvc = MusicPlayerService();
        musicSvc.registerNewDownload(savedFile.path);
        expect(musicSvc.allSongs, isEmpty);
      },
    );

    test(
      'exportPrivateToPublic copies non-destructively with collision protection and deletePrivateFile removes only private copy',
      () async {
        final completed = Completer<DownloadItem>();
        final svc = makeService(
          onComplete: (item) {
            if (!completed.isCompleted) completed.complete(item);
          },
        );
        addTearDown(svc.dispose);
        await svc.ready;

        // Seed an existing public file with the same name to verify non-clobbering export.
        final existingPublic = File(p.join(publicDir.path, 'secret.pdf'))
          ..writeAsStringSync('EXISTING PUBLIC CONTENT');

        final url = 'http://127.0.0.1:${server.port}/secret.pdf';
        await svc.enqueue(url, filename: 'secret.pdf', isPrivate: true);
        final done = await completed.future.timeout(const Duration(seconds: 5));
        await svc.flushHistory();

        final exported = await svc.exportPrivateToPublic(done);
        expect(exported.existsSync(), isTrue);
        expect(exported.path, isNot(existingPublic.path));
        expect(existingPublic.readAsStringSync(), 'EXISTING PUBLIC CONTENT');
        expect(exported.readAsStringSync(), contains('Private HM0-B Payload'));
        // Original private file stays intact until user deletes it.
        expect(File(done.savePath!).existsSync(), isTrue);

        final deleted = await svc.deletePrivateFile(done);
        await svc.flushHistory();
        expect(deleted, isTrue);
        expect(File(done.savePath!).existsSync(), isFalse);
        expect(svc.privateDownloads, isEmpty);
        // Exported public copy remains untouched.
        expect(exported.existsSync(), isTrue);
      },
    );

    testWidgets(
      'DownloadsPage shows separate Private tab with privacy banner, Export, and Delete actions',
      (tester) async {
        final privateDir = Directory(
          p.join(historyDir.path, FileExclusionFilter.privateDownloadsDirName),
        )..createSync(recursive: true);
        final savedFile = File(p.join(privateDir.path, 'secret.pdf'))
          ..writeAsStringSync('%PDF-1.4\nPrivate HM0-B Payload\n');
        File(p.join(privateDir.path, '.nomedia')).writeAsStringSync('');
        File(p.join(privateDir.path, '.private_downloads.json')).writeAsStringSync(
          jsonEncode([
            {
              'id': 'priv-1',
              'url': 'https://127.0.0.1/secret.pdf',
              'filename': 'secret.pdf',
              'isPrivate': true,
              'state': 'completed',
              'progress': 1.0,
              'receivedBytes': 32,
              'totalBytes': 32,
              'savePath': savedFile.path,
              'error': null,
              'createdAt': DateTime(2026, 12, 4).toIso8601String(),
              'completedAt': DateTime(2026, 12, 4).toIso8601String(),
            },
          ]),
        );

        late DownloadService svc;
        await tester.runAsync(() async {
          svc = makeService();
          await svc.ready;
        });
        addTearDown(svc.dispose);

        String? openedPath;
        bool? openedPrivate;

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              downloadServiceProvider.overrideWith((ref) => svc),
            ],
            child: MaterialApp(
              home: DownloadsPage(
                initialPrivate: true,
                onOpenFileWithPrivacy: (path, {bool isPrivate = false}) {
                  openedPath = path;
                  openedPrivate = isPrivate;
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Private tab is active and shows the privacy banner + private item.
        expect(find.text('Private'), findsOneWidget);
        expect(find.textContaining('Saved in app-private storage'), findsOneWidget);
        expect(find.text('secret.pdf'), findsOneWidget);
        expect(find.byTooltip('Export copy to device'), findsOneWidget);
        expect(find.byTooltip('Delete private file'), findsOneWidget);
        expect(find.byTooltip('Open location'), findsNothing);

        // Tapping item opens with isPrivate == true.
        await tester.tap(find.text('secret.pdf'));
        await tester.pump();
        expect(openedPath, svc.privateDownloads.single.savePath);
        expect(openedPrivate, isTrue);

        // Switching to public Downloads tab shows empty state (private item is hidden).
        await tester.tap(find.text('Downloads').last);
        await tester.pumpAndSettle();
        expect(find.text('No downloads'), findsOneWidget);
        expect(find.text('secret.pdf'), findsNothing);
      },
    );
  });
}
