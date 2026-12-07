import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:makaw/core/theme/makaw_theme.dart';
import 'package:makaw/features/browser/presentation/providers/download_service.dart';
import 'package:makaw/features/media/application/cinemeta_catalog_service.dart';
import 'package:makaw/features/media/application/tvmaze_catalog_service.dart';
import 'package:makaw/features/media/application/video_download_resolver.dart';
import 'package:makaw/features/media/application/video_source_adapter.dart';
import 'package:makaw/features/media/domain/entities/video_file_info.dart';
import 'package:makaw/features/media/presentation/widgets/video_discover_view.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('VD2 — VideoConnectorRegistry & Flexible Direct Offer Ranking', () {
    test('VideoConnectorRegistry defaults empty, validates Stremio manifest & persists connectors', () async {
      final reg = VideoConnectorRegistry();
      await reg.load();
      expect(reg.connectors, isEmpty);

      final client = MockClient((req) async {
        if (req.url.toString() == 'https://addon.example.com/manifest.json') {
          return http.Response(
            jsonEncode({
              'id': 'org.example.direct',
              'name': 'Example Direct Streams',
              'resources': ['stream'],
            }),
            200,
          );
        }
        return http.Response('not found', 404);
      });
      addTearDown(client.close);

      final bad = await reg.addStremioAddon('ftp://bad.example.com', client: client);
      expect(bad.connector, isNull);
      expect(bad.error, isNotNull);

      final good = await reg.addStremioAddon('stremio://addon.example.com/manifest.json', client: client);
      expect(good.error, isNull);
      expect(good.connector?.name, 'Example Direct Streams');
      expect(good.connector?.baseUrl, 'https://addon.example.com');

      final reloaded = VideoConnectorRegistry();
      await reloaded.load();
      expect(reloaded.connectors, hasLength(1));
      expect(reloaded.connectors.first.name, 'Example Direct Streams');
    });

    test('rankOffers prefers <= 200 MB / <= 400 MB 720p HEVC when present and keeps over-budget files as fallback', () {
      const largeOk = VerifiedDownloadOffer(
        url: 'https://cdn.example.com/ep_1080.mp4',
        sourceName: 'Addon',
        filename: 'Tracker - S04E09 1080p.mp4',
        sizeBytes: 340 * 1024 * 1024,
        height: 1080,
        codec: 'H.264',
        withinBudget: false,
      );
      const optimalHevc = VerifiedDownloadOffer(
        url: 'https://cdn.example.com/ep_720_hevc.mp4',
        sourceName: 'Addon',
        filename: 'Tracker - S04E09 720p.mp4',
        sizeBytes: 155 * 1024 * 1024,
        height: 720,
        codec: 'HEVC',
        supportsRange: true,
        withinBudget: true,
      );
      const hugeRemux = VerifiedDownloadOffer(
        url: 'https://cdn.example.com/ep_remux.mkv',
        sourceName: 'Addon',
        filename: 'Tracker - S04E09 2160p.mkv',
        sizeBytes: 3200 * 1024 * 1024,
        height: 2160,
        codec: 'H.264',
        withinBudget: false,
      );

      final rankedWithOptimal = VideoDownloadResolver.rankOffers(
        [hugeRemux, largeOk, optimalHevc],
        isSeries: true,
      );
      expect(rankedWithOptimal.map((o) => o.url).toList(), [
        optimalHevc.url,
        largeOk.url,
        hugeRemux.url,
      ]);

      // When only > 200 MB options exist, all remain available with best compact quality first.
      final rankedOverBudgetOnly = VideoDownloadResolver.rankOffers(
        [hugeRemux, largeOk],
        isSeries: true,
      );
      expect(rankedOverBudgetOnly, hasLength(2));
      expect(rankedOverBudgetOnly.first.url, largeOk.url);
    });
  });

  group('VD2 — VideoDownloadResolver HTTP Verification (Stremio, Archive, Jellyfin, RSS, Private Block)', () {
    test('resolves Stremio stream JSON, rejects text/html CAPTCHA pages, accepts 200/405-Range & respects Private block', () async {
      final reg = VideoConnectorRegistry();
      await reg.load();
      final client = MockClient((req) async {
        final url = req.url.toString();
        if (url == 'https://direct.example.com/manifest.json') {
          return http.Response(
            jsonEncode({'name': 'DirectAddon', 'resources': ['stream']}),
            200,
          );
        }
        if (url == 'https://direct.example.com/stream/series/tt13875494:4:9.json') {
          return http.Response(
            jsonEncode({
              'streams': [
                {
                  'name': 'BadCaptcha',
                  'title': '720p',
                  'url': 'https://cdn.example.com/captcha.mp4',
                },
                {
                  'name': 'RangeFallback',
                  'title': 'Tracker S04E09 720p HEVC 162 MB',
                  'url': 'https://cdn.example.com/tracker_s04e09_720p.mp4',
                  'behaviorHints': {
                    'videoSize': 162 * 1024 * 1024,
                    'proxyHeaders': {
                      'request': {'X-Token': 'abc123'},
                    },
                  },
                },
              ],
            }),
            200,
          );
        }
        if (url == 'https://cdn.example.com/captcha.mp4') {
          return http.Response('<html>cf-challenge</html>', 200, headers: {'content-type': 'text/html'});
        }
        if (url == 'https://cdn.example.com/tracker_s04e09_720p.mp4') {
          if (req.method == 'HEAD') return http.Response('', 405);
          if (req.headers['Range'] == 'bytes=0-0') {
            return http.Response('', 206, headers: {
              'content-type': 'video/mp4',
              'content-range': 'bytes 0-0/${162 * 1024 * 1024}',
            });
          }
        }
        return http.Response('', 404);
      });
      addTearDown(client.close);

      await reg.addStremioAddon('https://direct.example.com/manifest.json', client: client);
      final resolver = VideoDownloadResolver(
        client: client,
        connectors: reg,
        feedRegistry: VideoFeedRegistryService(),
      );
      addTearDown(resolver.close);

      final blocked = await resolver.resolve(
        const VideoResolutionQuery(title: 'Incognito Secret', isSeries: true, episodeCode: 'S01E01'),
      );
      expect(blocked.offers, isEmpty);

      final res = await resolver.resolve(
        const VideoResolutionQuery(
          title: 'Tracker',
          imdbId: 'tt13875494',
          isSeries: true,
          season: 4,
          episode: 9,
          episodeCode: 'S04E09',
        ),
      );
      expect(res.offers, hasLength(1));
      final offer = res.bestOffer!;
      expect(offer.url, 'https://cdn.example.com/tracker_s04e09_720p.mp4');
      expect(offer.sizeBytes, 162 * 1024 * 1024);
      expect(offer.height, 720);
      expect(offer.codec, 'HEVC');
      expect(offer.supportsRange, isTrue);
      expect(offer.headers['X-Token'], 'abc123');
      expect(offer.withinBudget, isTrue);
      expect(offer.filename, 'Tracker - S04E09 720p.mp4');
    });

    test('resolves Archive.org metadata MP4s, Jellyfin streams & RSS enclosures cleanly', () async {
      final reg = VideoConnectorRegistry();
      final feeds = VideoFeedRegistryService();
      await reg.load();
      await feeds.load();
      await feeds.addFeedUrl('https://podcast.example.com/videos.xml');
      await reg.addJellyfinServer(
        name: 'Home Jellyfin',
        baseUrl: 'http://192.168.1.50:8096',
        apiKey: 'jfkey',
      );

      final client = MockClient((req) async {
        final u = req.url.toString();
        if (u == 'https://archive.org/metadata/Sintel') {
          return http.Response(
            jsonEncode({
              'files': [
                {'name': 'sintel-2048-surround.mp4', 'size': '${310 * 1024 * 1024}', 'height': '1080', 'format': 'MPEG4'},
                {'name': 'sintel.jpg', 'size': '12000', 'format': 'JPEG'},
              ],
            }),
            200,
          );
        }
        if (u == 'https://archive.org/download/Sintel/sintel-2048-surround.mp4' && req.method == 'HEAD') {
          return http.Response('', 200, headers: {
            'content-type': 'video/mp4',
            'content-length': '${310 * 1024 * 1024}',
            'accept-ranges': 'bytes',
          });
        }
        if (u == 'https://podcast.example.com/videos.xml') {
          return http.Response('''<?xml version="1.0"?>
<rss version="2.0"><channel><title>Makaw Cast</title>
<item><title>Tracker S04E09 Recap</title>
<enclosure url="https://media.example.com/tracker_s04e09.mp4" type="video/mp4" length="95000000" />
</item></channel></rss>''', 200);
        }
        if (u.startsWith('http://192.168.1.50:8096/Items')) {
          return http.Response(
            jsonEncode({
              'Items': [
                {
                  'Id': 'item42',
                  'Name': 'Next Episode',
                  'SeriesName': 'Tracker',
                  'ParentIndexNumber': 4,
                  'IndexNumber': 9,
                  'MediaSources': [
                    {
                      'Size': 140 * 1024 * 1024,
                      'MediaStreams': [
                        {'Type': 'Video', 'Height': 720, 'Codec': 'hevc'},
                      ],
                    },
                  ],
                },
              ],
            }),
            200,
          );
        }
        if (u.startsWith('http://192.168.1.50:8096/Videos/item42/stream') && req.method == 'HEAD') {
          return http.Response('', 200, headers: {
            'content-type': 'video/mp4',
            'content-length': '${140 * 1024 * 1024}',
          });
        }
        if (u == 'https://media.example.com/tracker_s04e09.mp4' && req.method == 'HEAD') {
          return http.Response('', 200, headers: {
            'content-type': 'video/mp4',
            'content-length': '95000000',
          });
        }
        return http.Response('', 404);
      });
      addTearDown(client.close);

      final resolver = VideoDownloadResolver(client: client, connectors: reg, feedRegistry: feeds);
      addTearDown(resolver.close);

      final archiveRes = await resolver.resolve(
        const VideoResolutionQuery(title: 'Sintel', archiveIdentifier: 'Sintel', year: 2010),
      );
      expect(archiveRes.offers, hasLength(1));
      expect(archiveRes.bestOffer!.sizeBytes, 310 * 1024 * 1024);

      final multiRes = await resolver.resolve(
        const VideoResolutionQuery(
          title: 'Tracker',
          isSeries: true,
          season: 4,
          episode: 9,
          episodeCode: 'S04E09',
        ),
      );
      expect(multiRes.offers, hasLength(2));
      expect(multiRes.bestOffer!.sourceName, 'Home Jellyfin');
    });

    test('OpenCinemaCatalogAdapter exposes verified Charade & Night of the Living Dead Archive IDs and skips Archive search for post-1985 movies', () async {
      final catalog = await OpenCinemaCatalogAdapter().fetchCatalog();
      final byId = {for (final item in catalog) item.id: item};
      expect(
        byId['ia_charade_1963']?.archiveIdentifier,
        'charade-1963-cary-grant-audrey-hepburn-comedy-mystery-romance-thriller-full-movie',
      );
      expect(
        byId['ia_night_of_the_living_dead']?.archiveIdentifier,
        'Night.Of.The.Living.Dead_1080p',
      );

      final reg = VideoConnectorRegistry();
      final feeds = VideoFeedRegistryService();
      await reg.load();
      await feeds.load();

      final archiveSearchUrls = <String>[];
      final client = MockClient((req) async {
        final u = req.url.toString();
        if (u.contains('archive.org/advancedsearch.php')) {
          archiveSearchUrls.add(u);
          return http.Response(jsonEncode({'response': {'docs': []}}), 200);
        }
        return http.Response('', 404);
      });
      addTearDown(client.close);

      final resolver = VideoDownloadResolver(client: client, connectors: reg, feedRegistry: feeds);
      addTearDown(resolver.close);

      await resolver.resolve(
        const VideoResolutionQuery(title: 'Modern Action Hit', year: 2025),
      );
      expect(archiveSearchUrls, isEmpty);

      await resolver.resolve(
        const VideoResolutionQuery(title: 'Classic Mystery', year: 1963),
      );
      expect(archiveSearchUrls, hasLength(1));
    });
  });

  group('VD2 — End-to-End Direct DownloadService Headers & Inline Tile Progress (Zero Browser)', () {
    test('DownloadService.enqueue forwards custom requestHeaders and saves real bytes over loopback HttpServer', () async {
      final prevHttp = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = prevHttp);

      final tmpDir = Directory.systemTemp.createTempSync('makaw_s20_hdr_');
      final dlDir = Directory('${tmpDir.path}/dl')..createSync();
      final metaDir = Directory('${tmpDir.path}/meta')..createSync();
      addTearDown(() {
        try {
          if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
        } catch (_) {}
      });

      final payload = List<int>.filled(64 * 1024, 0x33);
      String? seenToken;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((req) async {
        seenToken = req.headers.value('x-token');
        req.response
          ..statusCode = 200
          ..headers.set('content-type', 'video/mp4')
          ..headers.set('content-length', '${payload.length}');
        req.response.add(payload);
        await req.response.close();
      });

      final completed = Completer<DownloadItem>();
      final dlSvc = DownloadService(
        dio: Dio(),
        getDownloadDir: () => dlDir.path,
        historyDirectory: () async => metaDir,
        showNotification: (_) {},
        onComplete: (item) {
          if (!completed.isCompleted) completed.complete(item);
        },
      );
      addTearDown(dlSvc.dispose);
      await dlSvc.ready;

      await dlSvc.enqueue(
        'http://127.0.0.1:${server.port}/ep9.mp4',
        filename: 'Tracker - S04E09 720p.mp4',
        explicitUserName: 'Tracker - S04E09 720p.mp4',
        requestHeaders: const {'X-Token': 'secret42'},
      );
      final done = await completed.future.timeout(const Duration(seconds: 5));
      await dlSvc.flushHistory();

      expect(done.state, DownloadState.completed);
      expect(seenToken, 'secret42');
      expect(File(done.savePath!).lengthSync(), payload.length);
    });

    testWidgets('VideoDiscoverView resolves offer in background, renders inline tile progress on Download, completes to disk & transitions to Play', (tester) async {
      final tmpDir = Directory.systemTemp.createTempSync('makaw_s20_dl_');
      final dlDir = Directory('${tmpDir.path}/dl')..createSync();
      final metaDir = Directory('${tmpDir.path}/meta')..createSync();
      addTearDown(() {
        try {
          if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
        } catch (_) {}
      });

      final payload = Uint8List.fromList(List<int>.filled(128 * 1024, 0x5A));
      final releaseSecondChunk = Completer<void>();
      addTearDown(() {
        if (!releaseSecondChunk.isCompleted) releaseSecondChunk.complete();
      });
      final dio = Dio();
      dio.httpClientAdapter = _StreamingMemoryAdapter(
        chunk1: payload.sublist(0, 64 * 1024),
        chunk2: payload.sublist(64 * 1024),
        totalLength: payload.length,
        releaseSecondChunk: releaseSecondChunk.future,
      );

      final dlSvc = DownloadService(
        dio: dio,
        getDownloadDir: () => dlDir.path,
        historyDirectory: () async => metaDir,
        showNotification: (_) {},
      );
      var dlDisposed = false;
      addTearDown(() {
        if (!dlDisposed) {
          dlDisposed = true;
          dlSvc.dispose();
        }
      });
      await tester.runAsync(() => dlSvc.ready);

      const streamFileUrl = 'https://cdn.example.com/files/dune2.mp4';
      final addonMockClient = MockClient((req) async {
        final u = req.url.toString();
        if (u == 'https://direct.example.com/manifest.json') {
          return http.Response(
            jsonEncode({'name': 'DirectStreams', 'resources': ['stream']}),
            200,
          );
        }
        if (u == 'https://direct.example.com/stream/movie/tt15239678.json') {
          return http.Response(
            jsonEncode({
              'streams': [
                {
                  'name': 'DirectMock',
                  'title': 'Dune Part Two 720p HEVC 128 KB',
                  'url': streamFileUrl,
                  'behaviorHints': {'videoSize': payload.length},
                },
              ],
            }),
            200,
          );
        }
        if (u == streamFileUrl && req.method == 'HEAD') {
          return http.Response('', 200, headers: {
            'content-type': 'video/mp4',
            'content-length': '${payload.length}',
            'accept-ranges': 'bytes',
          });
        }
        return http.Response('', 404);
      });
      addTearDown(addonMockClient.close);

      final reg = VideoConnectorRegistry();
      await reg.load();
      final addRes = await reg.addStremioAddon(
        'https://direct.example.com/manifest.json',
        client: addonMockClient,
      );
      expect(addRes.error, isNull);

      final resolver = VideoDownloadResolver(
        client: addonMockClient,
        connectors: reg,
        feedRegistry: VideoFeedRegistryService(),
      );
      addTearDown(resolver.close);

      final cinemeta = CinemetaCatalogService(
        client: MockClient((req) async {
          if (req.url.toString().contains('/catalog/movie/top.json')) {
            return http.Response(
              jsonEncode({
                'metas': [
                  {
                    'id': 'tt15239678',
                    'type': 'movie',
                    'name': 'Dune Part Two',
                    'releaseInfo': '2024',
                    'imdbRating': '8.6',
                  },
                  {
                    'id': 'tt9990002',
                    'type': 'movie',
                    'name': 'Unavail Film',
                    'releaseInfo': '2026',
                    'imdbRating': '7.0',
                  },
                ],
              }),
              200,
            );
          }
          return http.Response(jsonEncode({'metas': []}), 200);
        }),
      );
      final tvMaze = TvMazeCatalogService(
        client: MockClient((_) async => http.Response('{}', 404)),
      );
      addTearDown(() {
        cinemeta.close();
        tvMaze.close();
      });

      final completed = Completer<DownloadItem>();

      await tester.pumpWidget(
        MaterialApp(
          theme: MakawTheme.materialDarkTheme,
          home: Scaffold(
            body: VideoDiscoverView(
              publicVideos: const <VideoFileInfo>[],
              isCompleted: (_) => false,
              hasResume: (_) => false,
              resumePositionMs: (_) => 0,
              favoritePaths: const {},
              downloadService: dlSvc,
              connectorRegistry: reg,
              resolver: resolver,
              cinemetaService: cinemeta,
              tvMazeService: tvMaze,
              onPlayLocalVideo: (_) {},
              onPlayDownloadedPath: (_, __) {},
              onDownloadCompleted: (item) async {
                if (!completed.isCompleted) completed.complete(item);
              },
            ),
          ),
        ),
      );

      for (var i = 0; i < 10 && find.text('128 KB').evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();
      }
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('Dune Part Two (2024)'), findsOneWidget);
      expect(find.text('Unavail Film (2026)'), findsOneWidget);
      expect(find.text('128 KB'), findsOneWidget);
      expect(find.text('Add Source'), findsWidgets);

      await tester.tap(find.text('128 KB'));
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();

      expect(find.byType(LinearProgressIndicator), findsWidgets);

      releaseSecondChunk.complete();
      for (var i = 0; i < 60 && !completed.isCompleted; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(
        completed.isCompleted,
        isTrue,
        reason:
            'downloads=${dlSvc.downloads.map((d) => "${d.filename}:${d.state}:${d.receivedBytes}/${d.totalBytes}:${d.error}").toList()}',
      );
      final dlItem = await completed.future;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(dlItem.state, DownloadState.completed);
      expect(dlItem.filename, 'Dune Part Two (2024) 720p.mp4');
      expect(File(dlItem.savePath!).lengthSync(), payload.length);
      expect(find.text('Play'), findsWidgets);

      await tester.pumpWidget(const SizedBox.shrink());
      dlDisposed = true;
      dlSvc.dispose();
    });
  });
}

class _StreamingMemoryAdapter implements HttpClientAdapter {
  final Uint8List chunk1;
  final Uint8List chunk2;
  final int totalLength;
  final Future<void> releaseSecondChunk;

  _StreamingMemoryAdapter({
    required this.chunk1,
    required this.chunk2,
    required this.totalLength,
    required this.releaseSecondChunk,
  });

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    var cancelled = false;
    cancelFuture?.whenComplete(() => cancelled = true);
    Stream<Uint8List> stream() async* {
      yield chunk1;
      await Future.any([
        releaseSecondChunk,
        if (cancelFuture != null) cancelFuture,
      ]);
      if (!cancelled) {
        yield chunk2;
      }
    }

    return ResponseBody(
      stream(),
      200,
      headers: {
        Headers.contentTypeHeader: ['video/mp4'],
        Headers.contentLengthHeader: ['$totalLength'],
        'accept-ranges': ['bytes'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}
