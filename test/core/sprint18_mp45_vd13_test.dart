import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:makaw/app/providers/service_providers.dart';
import 'package:makaw/core/theme/makaw_theme.dart';
import 'package:makaw/features/browser/application/shared_url_intent_parser.dart';
import 'package:makaw/features/media/application/tvmaze_catalog_service.dart';
import 'package:makaw/features/media/data/services/video_player_service.dart';
import 'package:makaw/features/music/data/services/music_player_service.dart';
import 'package:makaw/features/music/presentation/pages/music_player_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('MP4 — Android Share-Sheet Intake (SharedUrlIntentParser & Manifest)', () {
    test('extracts https/http URLs cleanly and trims trailing punctuation', () {
      final parsed = SharedUrlIntentParser.parse(
        text: 'Check out this episode: https://example.com/watch?v=abc123&t=42)!',
        subject: 'Episode 1',
      );
      expect(parsed, isNotNull);
      expect(parsed!.url, 'https://example.com/watch?v=abc123&t=42');
      expect(parsed.subject, 'Episode 1');

      final httpParsed = SharedUrlIntentParser.parse(
        text: 'http://media.local:8080/live/stream.mp4.',
      );
      expect(httpParsed, isNotNull);
      expect(httpParsed!.url, 'http://media.local:8080/live/stream.mp4');
      expect(httpParsed.subject, isNull);
    });

    test('rejects dangerous schemes and non-URL text', () {
      const rejectedInputs = <String>[
        '',
        '   ',
        'just some random shared notes without links',
        'javascript:alert(document.cookie)',
        'file:///data/user/0/app/secrets.db',
        'content://media/external/video/media/42',
        'data:text/html,<script>alert(1)</script>',
        'https://',
      ];
      for (final raw in rejectedInputs) {
        expect(
          SharedUrlIntentParser.parse(text: raw),
          isNull,
          reason: 'Expected rejection for "$raw"',
        );
      }
    });

    test('AndroidManifest registers ACTION_SEND strictly on MainActivity and MainActivity.kt emits SHARE_URL', () {
      final manifest = File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
      final mainIdx = manifest.indexOf('android:name=".MainActivity"');
      final extIdx = manifest.indexOf('android:name=".ExternalFileActivity"');
      expect(mainIdx, greaterThanOrEqualTo(0));
      expect(extIdx, greaterThan(mainIdx));

      final mainSection = manifest.substring(mainIdx, extIdx);
      final extSection = manifest.substring(extIdx);
      expect(mainSection, contains('android.intent.action.SEND'));
      expect(mainSection, contains('text/plain'));
      expect(mainSection, isNot(contains('android.intent.action.VIEW')));
      expect(extSection, isNot(contains('android.intent.action.SEND')));

      final kt = File('android/app/src/main/kotlin/com/hexadigitall/makaw/MainActivity.kt')
          .readAsStringSync();
      expect(kt, contains('Intent.ACTION_SEND'));
      expect(kt, contains('SHARE_URL'));
    });
  });

  group('VD1 — TVMaze Catalog Service (Live Lookup & Offline Cache Fallback)', () {
    test('parses live show summary + next episode, strips HTML, caches & falls back offline', () async {
      int calls = 0;
      final onlineClient = MockClient((req) async {
        calls++;
        expect(req.url.host, 'api.tvmaze.com');
        expect(req.url.path, '/singlesearch/shows');
        expect(req.url.queryParameters['q'], 'Severance');
        expect(req.url.queryParameters['embed'], 'nextepisode');
        return http.Response(
          jsonEncode({
            'id': 44933,
            'name': 'Severance',
            'status': 'Running',
            'premiered': '2022-02-18',
            'genres': ['Drama', 'Thriller', 'Sci-Fi'],
            'summary': '<p>Mark leads a team of <b>severed</b> office workers &amp; mysteries.</p>',
            'officialSite': 'https://tv.apple.com/show/severance',
            'webChannel': {'name': 'Apple TV+'},
            '_embedded': {
              'nextepisode': {
                'name': 'Cold Harbor',
                'season': 2,
                'number': 10,
                'airdate': '2026-12-18',
                'runtime': 58,
                'summary': '<p>Season finale <i>teaser</i>.</p>',
              },
            },
          }),
          200,
        );
      });

      final service = TvMazeCatalogService(client: onlineClient);
      final live = await service.lookupShowWithEpisodes('Severance');
      expect(calls, 1);
      expect(live, isNotNull);
      expect(live!.id, 44933);
      expect(live.name, 'Severance');
      expect(live.status, 'Running');
      expect(live.premieredYear, 2022);
      expect(live.networkName, 'Apple TV+');
      expect(live.summary, 'Mark leads a team of severed office workers & mysteries.');
      expect(live.fromCache, isFalse);
      expect(live.nextEpisode, isNotNull);
      expect(live.nextEpisode!.episodeCode, 'S02E10');
      expect(live.nextEpisode!.name, 'Cold Harbor');
      expect(live.nextEpisode!.airdate, '2026-12-18');
      expect(live.nextEpisode!.summary, 'Season finale teaser.');

      // Offline / failing client must cleanly serve cached entry from tvmaze_cache_v1.
      final offlineClient = MockClient((_) async {
        throw TimeoutException('offline');
      });
      final offlineService = TvMazeCatalogService(client: offlineClient);
      final cached = await offlineService.lookupShowWithEpisodes('severance');
      expect(cached, isNotNull);
      expect(cached!.fromCache, isTrue);
      expect(cached.name, 'Severance');
      expect(cached.nextEpisode?.episodeCode, 'S02E10');
    });

    test('blocks Private / Incognito / excluded titles before making network calls', () async {
      int calls = 0;
      final client = MockClient((_) async {
        calls++;
        return http.Response('{}', 200);
      });
      final service = TvMazeCatalogService(client: client);
      expect(await service.lookupShowWithEpisodes('/storage/Private/MyShow'), isNull);
      expect(await service.lookupShowWithEpisodes('Incognito Session'), isNull);
      expect(await service.lookupShowWithEpisodes('.env secrets'), isNull);
      expect(calls, 0);
    });
  });

  group('VD3 — Per-Series Playback Speed Memory in VideoPlayerService', () {
    test('persists speed per series across episodes and reloads while rejecting private/movies', () async {
      final svc1 = VideoPlayerService();
      await svc1.loadResumePositions();

      const ep1 = '/storage/emulated/0/Movies/Severance.S02E01.mkv';
      const ep2 = '/storage/emulated/0/Movies/Severance.S02E02.mp4';
      const movie = '/storage/emulated/0/Movies/Inception (2010).mp4';
      const privEp = '/storage/emulated/0/.makaw_private_downloads/Severance.S02E03.mp4';

      expect(svc1.preferredSpeedForVideo(ep1), isNull);
      await svc1.setPreferredSpeedForVideo(ep1, 1.5);
      expect(svc1.preferredSpeedForVideo(ep1), 1.5);
      expect(svc1.preferredSpeedForVideo(ep2), 1.5);

      // Movies & private files must never store/expose a series speed.
      await svc1.setPreferredSpeedForVideo(movie, 1.75);
      expect(svc1.preferredSpeedForVideo(movie), isNull);
      await svc1.setPreferredSpeedForVideo(privEp, 1.25);
      expect(svc1.preferredSpeedForVideo(privEp), isNull);

      // Reload on a fresh VideoPlayerService instance verifies persistence.
      final svc2 = VideoPlayerService();
      await svc2.loadResumePositions();
      expect(svc2.preferredSpeedForVideo(ep2), 1.5);

      // Resetting back to 1.0x clears the non-default override.
      await svc2.setPreferredSpeedForVideo(ep2, 1.0);
      expect(svc2.preferredSpeedForVideo(ep1), isNull);
    });
  });

  group('MP5 — Swipe-to-Queue Play Next Gesture on Music Rows', () {
    testWidgets('swiping right on a track calls playNext without deleting the row', (tester) async {
      final svc = MusicPlayerService();
      addTearDown(svc.dispose);

      final t1 = SongInfo(
        id: 21,
        title: 'First Track',
        artist: 'Artist One',
        album: 'Album One',
        filePath: '/tmp/music/first.mp3',
        duration: 180000,
        size: 3200000,
      );
      final t2 = SongInfo(
        id: 22,
        title: 'Swipe Me Next',
        artist: 'Artist Two',
        album: 'Album Two',
        filePath: '/tmp/music/swipe_next.mp3',
        duration: 210000,
        size: 4100000,
      );
      svc.setSongsForTest([t1, t2]);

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
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('Swipe Me Next'), findsOneWidget);
      expect(svc.queue.any((s) => s.id == t2.id), isFalse);

      // Swipe start-to-end (left to right) triggers confirmDismiss -> playNext, returns false.
      await tester.drag(find.text('Swipe Me Next'), const Offset(350, 0));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(svc.queue.any((s) => s.id == t2.id), isTrue);
      expect(find.text('Swipe Me Next'), findsOneWidget);
    });
  });
}
