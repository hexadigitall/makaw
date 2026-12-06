import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/core/theme/makaw_theme.dart';
import 'package:makaw/features/media/application/media_continuity_handoff.dart';
import 'package:makaw/features/media/application/media_extraction_service.dart';
import 'package:makaw/features/media/application/video_source_adapter.dart';
import 'package:makaw/features/media/data/services/image_viewer_service.dart';
import 'package:makaw/features/media/data/services/video_player_service.dart';
import 'package:makaw/features/media/presentation/pages/media_library_page.dart';
import 'package:makaw/features/music/data/services/music_player_service.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const extractChannel = MethodChannel('com.hexadigitall.makaw/media_extract');

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    MediaExtractionService.debugForceAndroidChannel = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(extractChannel, null);
  });

  tearDown(() {
    MediaExtractionService.debugForceAndroidChannel = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(extractChannel, null);
  });

  group('MP3 — Lossless Video -> Audio Extraction & A-B Clip Trimmer', () {
    test('buildOutputFilename formats full and A-B clip names safely', () {
      expect(
        MediaExtractionService.buildOutputFilename('/storage/Movies/LiveSet.mp4'),
        'LiveSet.m4a',
      );
      expect(
        MediaExtractionService.buildOutputFilename(
          '/storage/Movies/LiveSet.mp4',
          start: const Duration(minutes: 1, seconds: 5),
          end: const Duration(minutes: 1, seconds: 30),
        ),
        'LiveSet [01m05s-01m30s].m4a',
      );
    });

    test('extractAudio rejects Private/invalid ranges, preserves source, and avoids clobbering', () async {
      final tmpDir = Directory.systemTemp.createTempSync('makaw_mp3_extract_');
      addTearDown(() {
        if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
      });

      final sourceVideo = File(p.join(tmpDir.path, 'concert.mp4'))
        ..writeAsBytesSync([10, 20, 30, 40]);
      final privDir = Directory(p.join(tmpDir.path, 'Private'))..createSync();
      final privVideo = File(p.join(privDir.path, 'secret.mp4'))
        ..writeAsBytesSync([1, 2, 3, 4]);

      MediaExtractionService.debugForceAndroidChannel = true;
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(extractChannel, (call) async {
        calls.add(call);
        if (call.method == 'extractAudioToM4a') {
          final destPath = call.arguments['destPath'] as String;
          File(destPath).writeAsBytesSync(List<int>.filled(128, 7));
          return {'ok': true, 'outputPath': destPath, 'bytes': 128};
        }
        return null;
      });

      // 1. Private path rejected.
      final privRes = await MediaExtractionService.extractAudio(
        sourcePath: privVideo.path,
        destinationDir: tmpDir,
      );
      expect(privRes.ok, isFalse);

      // 2. Inverted A-B range rejected.
      final badRange = await MediaExtractionService.extractAudio(
        sourcePath: sourceVideo.path,
        destinationDir: tmpDir,
        start: const Duration(seconds: 30),
        end: const Duration(seconds: 10),
      );
      expect(badRange.ok, isFalse);

      // 3. Valid A-B clip invokes channel with exact timestamps and preserves source.
      final first = await MediaExtractionService.extractAudio(
        sourcePath: sourceVideo.path,
        destinationDir: tmpDir,
        start: const Duration(seconds: 5),
        end: const Duration(seconds: 25),
      );
      expect(first.ok, isTrue);
      expect(p.basename(first.outputPath!), 'concert [00m05s-00m25s].m4a');
      expect(first.bytes, 128);
      expect(sourceVideo.readAsBytesSync(), [10, 20, 30, 40]);
      expect(calls.last.arguments['startMs'], 5000);
      expect(calls.last.arguments['endMs'], 25000);

      // 4. Duplicate run commits non-clobbering (1) copy.
      final second = await MediaExtractionService.extractAudio(
        sourcePath: sourceVideo.path,
        destinationDir: tmpDir,
        start: const Duration(seconds: 5),
        end: const Duration(seconds: 25),
      );
      expect(second.ok, isTrue);
      expect(p.basename(second.outputPath!), 'concert [00m05s-00m25s] (1).m4a');
    });
  });

  group('VD1 & VD2 — Open Cinema Adapter, RSS Parser & Feed Registry', () {
    test('OpenCinemaCatalogAdapter provides curated Public Domain / CC entries', () async {
      final catalog = await OpenCinemaCatalogAdapter().fetchCatalog();
      expect(catalog.length, greaterThanOrEqualTo(5));
      for (final item in catalog) {
        expect(item.url, startsWith('https://'));
        expect(item.licenseLabel, isNotEmpty);
      }
    });

    test('RssVideoFeedParser parses RSS 2.0 & Atom video feeds and blocks unsafe URL schemes', () {
      const sampleXml = '''<?xml version="1.0" encoding="UTF-8"?>
<rss version="2.0" xmlns:media="http://search.yahoo.com/mrss/">
  <channel>
    <title>Open Science Feed</title>
    <item>
      <title>Orbital Dawn</title>
      <description>&lt;p&gt;4K Earth overview.&lt;/p&gt;</description>
      <enclosure url="https://cdn.example.org/orbital_dawn.mp4" type="video/mp4" length="123456" />
    </item>
    <item>
      <title>Unsafe Script Feed</title>
      <enclosure url="javascript:alert(1)" type="video/mp4" />
    </item>
    <item>
      <title>Blender Media Content</title>
      <media:content url="https://cdn.example.org/spring.mkv" type="video/x-matroska" />
    </item>
  </channel>
</rss>''';

      final items = RssVideoFeedParser.parseXml(
        sampleXml,
        sourceName: 'Open Science Feed',
      );
      expect(items.map((e) => e.title), ['Orbital Dawn', 'Blender Media Content']);
      expect(items.first.synopsis, '4K Earth overview.');
    });

    test('VideoFeedRegistryService validates, deduplicates, persists, and removes feed URLs', () async {
      final reg = VideoFeedRegistryService();
      await reg.load();
      expect(await reg.addFeedUrl('ftp://bad.example.com/feed.xml'), isFalse);
      expect(await reg.addFeedUrl('https://feeds.example.org/cinema.xml'), isTrue);
      expect(await reg.addFeedUrl('https://feeds.example.org/cinema.xml'), isTrue);
      expect(reg.feedUrls, hasLength(1));

      final reloaded = VideoFeedRegistryService();
      await reloaded.load();
      expect(reloaded.feedUrls, ['https://feeds.example.org/cinema.xml']);
      await reloaded.removeFeedUrl('https://feeds.example.org/cinema.xml');
      expect(reloaded.feedUrls, isEmpty);
    });
  });

  group('CN0 — VideoPlayerService Continuity Bridge & MediaLibraryPage LAN UI', () {
    test('VideoPlayerService exports non-private resume and applies newer incoming progress', () async {
      final tmpDir = Directory.systemTemp.createTempSync('makaw_cn0_bridge_');
      addTearDown(() {
        if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
      });
      final epFile = File(p.join(tmpDir.path, 'Severance.S01E01.mkv'))
        ..writeAsBytesSync(List<int>.filled(4096, 1));
      final privDir = Directory(p.join(tmpDir.path, '.makaw_private_downloads'))
        ..createSync();
      final privFile = File(p.join(privDir.path, 'secret.mkv'))
        ..writeAsBytesSync(List<int>.filled(4096, 2));

      final videoSvc = VideoPlayerService();
      addTearDown(videoSvc.dispose);
      await videoSvc.scanAllVideos(
        force: true,
        scanRootsOverride: [tmpDir.path],
      );

      videoSvc.saveResume(epFile.path, 60000, 2400000, flush: false);
      videoSvc.saveResume(privFile.path, 25000, 90000, flush: false);

      final exported = videoSvc.exportContinuityPayload(deviceName: 'Redmi');
      expect(exported.entries.containsKey('Severance.S01E01.mkv'), isTrue);
      expect(exported.entries.containsKey('secret.mkv'), isFalse);

      // Incoming newer progress overrides; older timestamp is ignored.
      final futureTs = DateTime.now().millisecondsSinceEpoch + 600000;
      final applied = videoSvc.applyContinuityPayload(
        MediaProgressSyncPayload(
          deviceName: 'Desktop',
          updatedAtMs: futureTs,
          entries: {
            'Severance.S01E01.mkv': MediaProgressRecord(
              mediaKey: 'Severance.S01E01.mkv',
              kind: 'video',
              positionMs: 900000,
              durationMs: 2400000,
              completed: false,
              updatedAtMs: futureTs,
            ),
            'secret.mkv': MediaProgressRecord(
              mediaKey: 'secret.mkv',
              kind: 'video',
              positionMs: 45000,
              durationMs: 90000,
              completed: false,
              updatedAtMs: futureTs,
            ),
          },
        ),
      );
      expect(applied, 1);
      expect(videoSvc.resumePosition(epFile.path), 900000);
    });

    testWidgets('MediaLibraryPage exposes LAN Share & Sync inside Library options cleanly', (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final musicSvc = MusicPlayerService();
      final videoSvc = VideoPlayerService();
      final imageSvc = ImageViewerService();
      addTearDown(musicSvc.dispose);
      addTearDown(videoSvc.dispose);
      addTearDown(imageSvc.dispose);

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
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.takeException(), isNull);
      expect(find.text('Media Library'), findsOneWidget);

      await tester.tap(find.byTooltip('Library options'));
      await tester.pumpAndSettle();
      expect(find.text('LAN Share & Sync'), findsOneWidget);
      expect(find.text('Refresh Library'), findsOneWidget);
    });
  });

  group('MP3 & VD2 — Native Bridge & Page Wiring Check', () {
    test('MediaExtractorBridge.kt and MainActivity.kt wire lossless m4a extraction cleanly', () {
      final bridge = File(
        'android/app/src/main/kotlin/com/hexadigitall/makaw/MediaExtractorBridge.kt',
      ).readAsStringSync();
      final mainAct = File(
        'android/app/src/main/kotlin/com/hexadigitall/makaw/MainActivity.kt',
      ).readAsStringSync();
      final videoPage = File(
        p.join('lib', 'features', 'media', 'presentation', 'pages', 'video_player_page.dart'),
      ).readAsStringSync();

      expect(bridge, contains('com.hexadigitall.makaw/media_extract'));
      expect(bridge, contains('"extractAudioToM4a"'));
      expect(mainAct, contains('bindMediaExtractChannel'));
      expect(videoPage, contains('_extractAudioFromCurrent'));
      expect(videoPage, contains('TvMazeCatalogService'));
      expect(videoPage, contains('InVideoAcquisitionSheet'));
      expect(videoPage, contains('RssVideoFeedParser'));
    });
  });
}
