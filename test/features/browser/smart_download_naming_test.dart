import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/core/platform/file_exclusion_filter.dart';
import 'package:makaw/core/utils/media_filename_heuristics.dart';
import 'package:makaw/features/browser/presentation/providers/download_service.dart';
import 'package:path/path.dart' as p;

void main() {
  group('DL1-N Smart Context-Aware Download Naming', () {
    test('detects opaque random IDs, capture names, and explicit names accurately', () {
      expect(MediaFilenameHeuristics.isOpaqueOrGenericFilename('8f3a9k2bc1.mkv'), isTrue);
      expect(MediaFilenameHeuristics.isOpaqueOrGenericFilename('1000045912.mp4'), isTrue);
      expect(MediaFilenameHeuristics.isOpaqueOrGenericFilename('videoplayback.mp4'), isTrue);
      expect(MediaFilenameHeuristics.isOpaqueOrGenericFilename('v09044g40000cs2m3.mp4'), isTrue);
      expect(MediaFilenameHeuristics.isOpaqueOrGenericFilename('a1b2c3d4e5f607.mp4'), isTrue);

      expect(MediaFilenameHeuristics.isOpaqueOrGenericFilename('Dune.Part.Two.2024.1080p.mkv'), isFalse);
      expect(MediaFilenameHeuristics.isOpaqueOrGenericFilename('The Man With The Bag (2026).mkv'), isFalse);
      expect(MediaFilenameHeuristics.isOpaqueOrGenericFilename('Up (2009).mp4'), isFalse);

      expect(MediaFilenameHeuristics.isCaptureOrSocialFilename('VID_20261204_101500.mp4'), isTrue);
      expect(MediaFilenameHeuristics.isCaptureOrSocialFilename('Screen-20261204-01.mp4'), isTrue);
      expect(MediaFilenameHeuristics.isCaptureOrSocialFilename('Screenshot_20261204.mp4'), isTrue);
      expect(MediaFilenameHeuristics.isCaptureOrSocialFilename('VID-20261204-WA0003.mp4'), isTrue);

      expect(MediaFilenameHeuristics.isExplicitFilename('XNX_video_01.mp4'), isTrue);
      expect(MediaFilenameHeuristics.isExplicitFilename('xnxx_clip_hd.mp4'), isTrue);
      expect(MediaFilenameHeuristics.isExplicitFilename('The Matrix 1999.mp4'), isFalse);
    });

    test('resolves movie and series titles from page/origin context when CDN URL is opaque', () {
      final movieName = MediaFilenameHeuristics.resolveSmartDownloadFilename(
        url: 'https://cdn42.wildshare.net/d/8f3a9k2bc1.mkv?token=abc',
        suggestedFilename: '8f3a9k2bc1.mkv',
        pageTitle: 'WildShare - File Download',
        pageUrl: 'https://wildshare.net/d/8f3a9k2bc1',
        originPageTitle: 'Download The Man With The Bag (2026) | NaijaPrey',
        originPageUrl: 'https://naijaprey.tv/the-man-with-the-bag-2026/',
        contentType: 'video/x-matroska',
      );
      expect(movieName, 'The Man With The Bag (2026).mkv');

      final seriesName = MediaFilenameHeuristics.resolveSmartDownloadFilename(
        url: 'https://dl.fileserver.io/stream/9928172635.mp4',
        pageTitle: 'Silo Season 1 Episode 3 - NetNaija',
        pageUrl: 'https://netnaija.com/videos/silo-s01e03',
        contentType: 'video/mp4',
      );
      expect(seriesName, 'Silo Season 1 Episode 3.mp4');
    });

    test('prefers meaningful Content-Disposition over generic URL, and falls back to page title if CD is opaque', () {
      final fromCd = MediaFilenameHeuristics.resolveSmartDownloadFilename(
        url: 'https://cdn.example.com/get?id=123',
        contentDisposition: 'attachment; filename*="utf-8\'\'Arrival%20(2016)%201080p.mp4"',
        pageTitle: 'Arrival Page | SomeSite',
      );
      expect(fromCd, 'Arrival (2016) 1080p.mp4');

      final opaqueCd = MediaFilenameHeuristics.resolveSmartDownloadFilename(
        url: 'https://cdn.example.com/videoplayback?id=991122',
        contentDisposition: 'attachment; filename="videoplayback.mp4"',
        originPageTitle: 'Dexter Resurrection S01E05 - O2TvSeries',
        contentType: 'video/mp4',
      );
      expect(opaqueCd, 'Dexter Resurrection S01E05.mp4');
    });

    test('DownloadTransfer & DownloadService upgrade opaque download via HTTP Content-Disposition and keep Incognito isolated', () async {
      final root = Directory.systemTemp.createTempSync('makaw_dl1n_test_');
      final docsDir = Directory(p.join(root.path, 'docs'))..createSync();
      final pubDir = Directory(p.join(root.path, 'Download'))..createSync();
      final privDir = Directory(p.join(root.path, 'support', '.makaw_private_downloads'))..createSync(recursive: true);

      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() async {
        await server.close(force: true);
        for (var i = 0; i < 6 && root.existsSync(); i++) {
          try {
            root.deleteSync(recursive: true);
            break;
          } on FileSystemException {
            await Future<void>.delayed(const Duration(milliseconds: 60));
          }
        }
      });

      server.listen((req) {
        req.response.statusCode = HttpStatus.ok;
        req.response.headers.set('content-type', 'video/x-matroska');
        req.response.headers.set(
          'content-disposition',
          'attachment; filename="The.Holdovers.2023.1080p.WEB-DL.mkv"',
        );
        final payload = utf8.encode('fake-mkv-payload');
        req.response.headers.contentLength = payload.length;
        req.response.add(payload);
        req.response.close();
      });

      final service = DownloadService(
        dio: Dio(),
        getDownloadDir: () => pubDir.path,
        showNotification: (_) {},
        historyDirectory: () async => docsDir,
        privateDownloadDirectory: () async => privDir,
      );
      await service.ready;

      final url = 'http://127.0.0.1:${server.port}/d/a1b2c3d4e5f6';
      final item = await service.enqueue(
        url,
        filename: 'a1b2c3d4e5f6.bin',
        isPrivate: true,
        originPageTitle: 'WildShare',
      );

      // Wait for transfer worker completion cleanly.
      final deadline = DateTime.now().add(const Duration(seconds: 10));
      while (item.state == DownloadState.queued || item.state == DownloadState.downloading) {
        if (DateTime.now().isAfter(deadline)) {
          fail('Timed out waiting for DownloadService transfer completion');
        }
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }

      expect(item.state, DownloadState.completed);
      expect(item.filename, 'The.Holdovers.2023.1080p.WEB-DL.mkv');
      expect(item.savePath, p.join(privDir.path, 'The.Holdovers.2023.1080p.WEB-DL.mkv'));
      expect(File(item.savePath!).existsSync(), isTrue);
      expect(FileExclusionFilter.isPrivateManagedPath(item.savePath!), isTrue);
      expect(pubDir.listSync(), isEmpty);

      service.dispose();
    });
  });
}
