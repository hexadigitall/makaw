import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:makaw/app/providers/service_providers.dart';
import 'package:makaw/core/theme/makaw_theme.dart';
import 'package:makaw/features/media/application/cinemeta_catalog_service.dart';
import 'package:makaw/features/media/application/tvmaze_catalog_service.dart';
import 'package:makaw/features/media/application/video_download_resolver.dart';
import 'package:makaw/features/media/application/video_source_adapter.dart';
import 'package:makaw/features/media/data/services/video_player_service.dart';
import 'package:makaw/features/media/presentation/pages/video_player_page.dart';
import 'package:makaw/features/media/presentation/widgets/in_video_acquisition_sheet.dart';
import 'package:makaw/features/media/presentation/widgets/video_discover_view.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('VD1 — CinemetaCatalogService (Blockbusters, Series & Franchises)', () {
    test('fetchTopMovies & fetchTopSeries rank by genre, cache offline & block Private queries', () async {
      var failNetwork = false;
      final svc = CinemetaCatalogService(
        client: MockClient((req) async {
          if (failNetwork) return http.Response('offline', 503);
          final url = req.url.toString();
          if (url.contains('/catalog/movie/top.json')) {
            return http.Response(
              jsonEncode({
                'metas': [
                  {
                    'id': 'tt1160419',
                    'type': 'movie',
                    'name': 'Dune',
                    'releaseInfo': '2021',
                    'imdbRating': '8.0',
                    'genres': ['Sci-Fi', 'Adventure'],
                  },
                  {
                    'id': 'tt9990001',
                    'type': 'movie',
                    'name': 'Highest Rated Drama',
                    'releaseInfo': '2025',
                    'imdbRating': '9.1',
                    'genres': ['Drama'],
                  },
                ],
              }),
              200,
            );
          }
          if (url.contains('/catalog/series/top.json')) {
            return http.Response(
              jsonEncode({
                'metas': [
                  {
                    'id': 'tt13875494',
                    'type': 'series',
                    'name': 'Tracker',
                    'releaseInfo': '2024',
                    'imdbRating': '7.2',
                    'genres': ['Crime', 'Drama'],
                  },
                ],
              }),
              200,
            );
          }
          if (url.contains('/catalog/movie/top/search=dune.json')) {
            return http.Response(
              jsonEncode({
                'metas': [
                  {
                    'id': 'tt1160419',
                    'type': 'movie',
                    'name': 'Dune',
                    'releaseInfo': '2021',
                  },
                  {
                    'id': 'tt15239678',
                    'type': 'movie',
                    'name': 'Dune: Part Two',
                    'releaseInfo': '2024',
                    'imdbRating': '8.6',
                  },
                ],
              }),
              200,
            );
          }
          return http.Response(jsonEncode({'metas': []}), 200);
        }),
      );
      addTearDown(svc.close);

      expect(await svc.searchTitles('Incognito Clip'), isEmpty);
      expect(await svc.searchTitles('.env secrets'), isEmpty);

      final movies = await svc.fetchTopMovies(preferredGenres: const ['Sci-Fi']);
      expect(movies, hasLength(2));
      expect(movies.first.name, 'Dune');
      expect(movies.first.fromCache, isFalse);

      final series = await svc.fetchTopSeries();
      expect(series, hasLength(1));
      expect(series.first.name, 'Tracker');

      final missingSequels = await svc.fetchFranchiseInstallments(
        'Dune',
        ownedNormalizedTitles: {'dune'},
      );
      expect(missingSequels, hasLength(1));
      expect(missingSequels.first.name, 'Dune: Part Two');

      // Offline fallback serves cached movies seamlessly.
      failNetwork = true;
      final cachedMovies = await svc.fetchTopMovies(preferredGenres: const ['Sci-Fi']);
      expect(cachedMovies, hasLength(2));
      expect(cachedMovies.first.fromCache, isTrue);
    });
  });

  group('VD2 — InVideoAcquisitionSheet Ad & Scheme Guard', () {
    test('shouldBlockNavigation rejects non-HTTP schemes, ad URLs & content-blocked URLs', () {
      expect(
        InVideoAcquisitionSheet.shouldBlockNavigation(
          'javascript:alert(1)',
          adBlocked: false,
          contentBlocked: false,
        ),
        isTrue,
      );
      expect(
        InVideoAcquisitionSheet.shouldBlockNavigation(
          'intent://promo#Intent;end',
          adBlocked: false,
          contentBlocked: false,
        ),
        isTrue,
      );
      expect(
        InVideoAcquisitionSheet.shouldBlockNavigation(
          'https://popads.net/click',
          adBlocked: true,
          contentBlocked: false,
        ),
        isTrue,
      );
      expect(
        InVideoAcquisitionSheet.shouldBlockNavigation(
          'https://phish.example.com',
          adBlocked: false,
          contentBlocked: true,
        ),
        isTrue,
      );
      expect(
        InVideoAcquisitionSheet.shouldBlockNavigation(
          'https://archive.org/details/blender',
          adBlocked: false,
          contentBlocked: false,
        ),
        isFalse,
      );
    });
  });

  group('VD0 & VD1 — Interactive Series Cards & First-Class VideoDiscoverView', () {
    testWidgets('VideoPlayerWidget renders clean Smart tab without Series continuity pills and hosts continuity in Discover', (tester) async {
      final tmpDir = Directory.systemTemp.createTempSync('makaw_s19_cards_');
      addTearDown(() {
        if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
      });
      final dl = Directory(p.join(tmpDir.path, 'Download'))..createSync();
      File(p.join(dl.path, 'Tracker - S04E08 HD.mp4'))
          .writeAsBytesSync(List<int>.filled(4096, 0x2A));

      final videoSvc = VideoPlayerService();
      await tester.runAsync(
        () => videoSvc.scanAllVideos(force: true, scanRootsOverride: [tmpDir.path]),
      );
      expect(videoSvc.allVideos, hasLength(1));

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            videoPlayerServiceProvider.overrideWith((ref) => videoSvc),
          ],
          child: MaterialApp(
            theme: MakawTheme.materialDarkTheme,
            home: const Scaffold(
              body: VideoPlayerWidget(),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(find.text('Smart'), findsOneWidget);
      expect(find.text('Discover'), findsOneWidget);
      expect(find.text('Folders'), findsOneWidget);
      expect(find.text('All'), findsOneWidget);

      // Smart tab must remain free of continuity/acquisition tags.
      expect(find.text('Play S04E08'), findsNothing);
      expect(find.text('Get S04E09'), findsNothing);
      expect(find.textContaining('Missing S04E01'), findsNothing);

      // Switching to Discover surfaces continuity & direct-download workflows.
      await tester.tap(find.text('Discover'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('Continue & Missing Episodes'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('VideoDiscoverView renders Movies, Series, Episodes & Open Cinema cleanly with verified playback trigger', (tester) async {
      VideoFileInfo? playedLocal;

      final cinemeta = CinemetaCatalogService(
        client: MockClient((req) async {
          final url = req.url.toString();
          if (url.contains('/catalog/movie/top.json')) {
            return http.Response(
              jsonEncode({
                'metas': [
                  {
                    'id': 'tt15239678',
                    'type': 'movie',
                    'name': 'Dune: Part Two',
                    'releaseInfo': '2024',
                    'imdbRating': '8.6',
                    'genres': ['Sci-Fi'],
                  },
                ],
              }),
              200,
            );
          }
          if (url.contains('/catalog/series/top.json')) {
            return http.Response(
              jsonEncode({
                'metas': [
                  {
                    'id': 'tt13875494',
                    'type': 'series',
                    'name': 'Tracker',
                    'releaseInfo': '2024',
                    'imdbRating': '7.2',
                    'genres': ['Crime'],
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
        client: MockClient((req) async {
          return http.Response(
            jsonEncode({
              'id': 1,
              'name': 'Tracker',
              'genres': ['Crime', 'Drama'],
              '_embedded': {
                'episodes': [
                  {'season': 4, 'number': 8, 'name': 'Hide and Seek', 'airdate': '2026-11-29'},
                  {'season': 4, 'number': 9, 'name': 'Next Target', 'airdate': '2026-12-06'},
                ],
              },
            }),
            200,
          );
        }),
      );
      final resolver = VideoDownloadResolver(
        client: MockClient((req) async => http.Response('', 404)),
        connectors: VideoConnectorRegistry(),
        feedRegistry: VideoFeedRegistryService(),
      );
      addTearDown(() {
        cinemeta.close();
        tvMaze.close();
        resolver.close();
      });

      final localEp = VideoFileInfo(
        id: 1,
        filePath: '/storage/emulated/0/Movies/Tracker - S04E08.mp4',
        fileName: 'Tracker - S04E08.mp4',
        folder: 'Movies',
        fileSize: 180 * 1024 * 1024,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: MakawTheme.materialDarkTheme,
          home: Scaffold(
            body: VideoDiscoverView(
              publicVideos: [localEp],
              isCompleted: (_) => false,
              hasResume: (_) => false,
              resumePositionMs: (_) => 0,
              favoritePaths: const {},
              downloadService: null,
              cinemetaService: cinemeta,
              tvMazeService: tvMaze,
              resolver: resolver,
              onPlayLocalVideo: (v) => playedLocal = v,
              onPlayDownloadedPath: (_, __) {},
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.text('Continue & Missing Episodes'), findsOneWidget);
      expect(find.text('New & Trending Blockbuster Movies'), findsOneWidget);
      expect(find.text('Trending & New Series'), findsOneWidget);
      expect(find.text('Dune: Part Two (2024)'), findsOneWidget);
      expect(find.text('Play S04E08'), findsOneWidget);

      await tester.tap(find.text('Play S04E08'));
      await tester.pump();
      expect(playedLocal?.fileName, 'Tracker - S04E08.mp4');
      expect(tester.takeException(), isNull);
    });
  });
}
