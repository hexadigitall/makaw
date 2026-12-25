import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:makaw/core/storage/lrc_storage_service.dart';
import 'package:makaw/core/theme/makaw_theme.dart';
import 'package:makaw/features/media/data/services/image_viewer_service.dart';
import 'package:makaw/features/media/data/services/video_player_service.dart';
import 'package:makaw/features/media/presentation/pages/media_library_page.dart';
import 'package:makaw/features/music/application/ai_lyrics_sanitizer.dart';
import 'package:makaw/features/music/data/services/gemini_audio_lyrics_provider.dart';
import 'package:makaw/features/music/data/services/music_player_service.dart';
import 'package:makaw/features/music/domain/lyrics_transcription_provider.dart';
import 'package:makaw/features/music/presentation/pages/lyrics_creator_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeLyricsProvider implements LyricsTranscriptionProvider {
  AiLyricsRequest? lastRequest;
  AiLyricsResult result;
  int callCount = 0;

  _FakeLyricsProvider({
    required this.result,
  });

  @override
  String get id => 'fake_ai';

  @override
  Future<AiLyricsResult> generateLyrics(
    AiLyricsRequest request, {
    void Function(String status)? onStatus,
  }) async {
    callCount++;
    lastRequest = request;
    onStatus?.call('Listening & syncing…');
    await Future<void>.delayed(Duration.zero);
    return result;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('AiLyricsSanitizer', () {
    test('strips markdown fences and metadata tags, fixes monotonic order, clamps to duration, caps repeats', () {
      final raw = '''
```lrc
[ti:Test Song]
[ar:Test Artist]
Random AI preamble line
[00:05.00]First verse
[00:03.20]Second out of order line
[00:10.00]Chorus line
[00:11.00]Chorus line
[00:12.00]Chorus line
[00:13.00]Chorus line
[00:14.00]Chorus line
[00:15.00]Chorus line
[00:16.00]Chorus line
[05:30.00]Beyond end line
```
''';

      final sanitized = AiLyricsSanitizer.sanitize(
        raw,
        trackDuration: const Duration(minutes: 3, seconds: 20),
      );

      expect(sanitized.lines.length, 8); // First, Second, 5x Chorus (capped at 5 after 6th trigger), Beyond clamped
      expect(sanitized.lines[0].text, 'First verse');
      expect(sanitized.lines[1].text, 'Second out of order line');
      // Nudge monotonic: 00:05.00 + 100ms = 5100ms
      expect(sanitized.lines[1].time, const Duration(milliseconds: 5100));
      // Clamped to 3:20 (200000ms)
      expect(sanitized.lines.last.time, const Duration(minutes: 3, seconds: 20));
      expect(sanitized.warnings.any((w) => w.contains('monotonic')), isTrue);
      expect(sanitized.warnings.any((w) => w.contains('repeated')), isTrue);
    });

    test('strips URL tokens from lyric lines but keeps the line; pure-URL lines drop', () {
      final raw = '''
[00:01.00]Sing along now https://example.com/lyrics/123 softly
[00:02.00]https://spam.example/only-a-link
[00:03.00]www.example.org-only line here
''';
      final sanitized = AiLyricsSanitizer.sanitize(raw);
      expect(sanitized.lines.length, 2);
      expect(sanitized.lines[0].text, 'Sing along now softly');
      expect(sanitized.lines[1].text, 'line here');
    });

    test('shiftTimestamps applies positive and negative global offsets clamped to [0..maxDuration]', () {
      final lines = [
        LrcLine(const Duration(milliseconds: 200), 'Intro'),
        LrcLine(const Duration(seconds: 10), 'Chorus'),
      ];

      final back = AiLyricsSanitizer.shiftTimestamps(
        lines,
        const Duration(milliseconds: -500),
        maxDuration: const Duration(seconds: 12),
      );
      expect(back[0].time, Duration.zero);
      expect(back[1].time, const Duration(milliseconds: 9500));

      final forward = AiLyricsSanitizer.shiftTimestamps(
        lines,
        const Duration(seconds: 5),
        maxDuration: const Duration(seconds: 12),
      );
      expect(forward[0].time, const Duration(milliseconds: 5200));
      expect(forward[1].time, const Duration(seconds: 12));
    });
  });

  group('GeminiAudioLyricsProvider', () {
    late Directory tempDir;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('makaw_ml3_ai_');
    });

    tearDown(() {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    test('HM0 containment blocks private storage tracks before any network I/O', () async {
      final privDir = Directory('${tempDir.path}/.makaw_private_downloads')..createSync();
      final privAudio = File('${privDir.path}/secret.mp3')..writeAsBytesSync([1, 2, 3, 4]);
      var httpCalls = 0;

      final mockClient = MockClient((req) async {
        httpCalls++;
        return http.Response('{}', 500);
      });

      final provider = GeminiAudioLyricsProvider(
        client: mockClient,
        configLoader: () async => (apiKey: 'AIzaTestKey123456', model: 'gemini-2.5-flash'),
      );

      expect(
        () => provider.generateLyrics(
          AiLyricsRequest(songPath: privAudio.path, title: 'Secret', artist: 'Anon'),
        ),
        throwsA(isA<AiLyricsException>().having((e) => e.isPrivateBlocked, 'isPrivateBlocked', isTrue)),
      );
      expect(httpCalls, 0);
    });

    test('throws auth error when Gemini API key is missing', () async {
      final audio = File('${tempDir.path}/song.mp3')..writeAsBytesSync([1, 2, 3, 4]);
      final provider = GeminiAudioLyricsProvider(
        configLoader: () async => (apiKey: '', model: ''),
      );

      expect(
        () => provider.generateLyrics(
          AiLyricsRequest(songPath: audio.path, title: 'Song', artist: 'Artist'),
        ),
        throwsA(isA<AiLyricsException>().having((e) => e.isAuthError, 'isAuthError', isTrue)),
      );
    });

    test('inline upload sends base64 audio and recovers via fallback model on 404', () async {
      final audio = File('${tempDir.path}/small.mp3')..writeAsBytesSync(List<int>.filled(256, 7));
      final requestedUrls = <String>[];

      final mockClient = MockClient((req) async {
        requestedUrls.add(req.url.toString());
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        final parts = (body['contents'] as List).first['parts'] as List;
        expect(parts[1]['inline_data']['mime_type'], 'audio/mpeg');

        if (req.url.path.contains('custom-bad-model')) {
          return http.Response('{"error":{"message":"Model not found"}}', 404);
        }
        return http.Response(
          jsonEncode({
            'candidates': [
              {
                'content': {
                  'parts': [
                    {'text': '[00:02.50]Hello world\n[00:06.10]Second line'}
                  ],
                },
              }
            ],
          }),
          200,
        );
      });

      final provider = GeminiAudioLyricsProvider(
        client: mockClient,
        inlineThresholdBytes: 1024,
        configLoader: () async => (apiKey: 'AIzaValid123456', model: 'custom-bad-model'),
      );

      final result = await provider.generateLyrics(
        AiLyricsRequest(songPath: audio.path, title: 'Small Track', artist: 'Artist'),
      );

      expect(requestedUrls.length, 2);
      expect(result.modelUsed, 'gemini-2.5-flash');
      expect(result.lines.length, 2);
      expect(result.lines[0].text, 'Hello world');
      expect(result.lines[1].time, const Duration(milliseconds: 6100));
    });

    test('resumable upload handles start -> finalize -> generateContent -> DELETE even when generate fails', () async {
      final audio = File('${tempDir.path}/large.m4a')..writeAsBytesSync(List<int>.filled(2048, 9));
      final events = <String>[];

      final mockClient = MockClient((req) async {
        if (req.method == 'POST' && req.url.path.contains('/upload/v1beta/files')) {
          events.add('init');
          return http.Response(
            '{}',
            200,
            headers: {'x-goog-upload-url': 'https://example.test/upload-session-1'},
          );
        }
        if (req.method == 'POST' && req.url.toString() == 'https://example.test/upload-session-1') {
          events.add('upload');
          return http.Response(
            jsonEncode({
              'file': {
                'name': 'files/temp_audio_123',
                'uri': 'https://generativelanguage.googleapis.com/v1beta/files/temp_audio_123',
                'state': 'ACTIVE',
              },
            }),
            200,
          );
        }
        if (req.method == 'POST' && req.url.path.contains(':generateContent')) {
          events.add('generate');
          expect(req.body, contains('aligner'));
          expect(req.body, contains('My custom line'));
          return http.Response('{"error":{"message":"Bad request"}}', 400);
        }
        if (req.method == 'DELETE' && req.url.path.endsWith('/files/temp_audio_123')) {
          events.add('delete');
          return http.Response('{}', 200);
        }
        return http.Response('Unexpected request: ${req.method} ${req.url}', 500);
      });

      final provider = GeminiAudioLyricsProvider(
        client: mockClient,
        inlineThresholdBytes: 512,
        configLoader: () async => (apiKey: 'AIzaValid123456', model: 'gemini-2.5-flash'),
      );

      await expectLater(
        provider.generateLyrics(
          AiLyricsRequest(
            songPath: audio.path,
            title: 'Large Track',
            artist: 'Artist',
            mode: AiLyricsMode.alignExistingText,
            existingLyricsText: 'My custom line',
          ),
        ),
        throwsA(isA<AiLyricsException>()),
      );

      expect(events, ['init', 'upload', 'generate', 'delete']);
    });
  });

  group('LyricsCreatorPage ML3-AI studio UI (360dp Dark & Light)', () {
    testWidgets('Tab 1 AI Sync generates synced lines, supports +0.5s global offset, inline edit & 1-tap Undo', (tester) async {
      SharedPreferences.setMockInitialValues({'ml3_ai_cloud_audio_consent': true});
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final fakeProvider = _FakeLyricsProvider(
        result: AiLyricsResult(
          modelUsed: 'gemini-2.5-flash',
          lines: [
            LrcLine(const Duration(seconds: 2), 'Opening line from audio'),
            LrcLine(const Duration(seconds: 6), 'Chorus line from audio'),
          ],
        ),
      );

      final service = MusicPlayerService();
      final song = SongInfo(
        id: 1,
        title: 'AI Demo Song',
        artist: 'Makaw',
        album: 'Studio',
        filePath: '/storage/emulated/0/Music/demo.mp3',
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: MakawTheme.materialDarkTheme,
          home: LyricsCreatorPage(
            service: service,
            song: song,
            aiProvider: fakeProvider,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('AI Sync'));
      await tester.pumpAndSettle();

      expect(fakeProvider.callCount, 1);
      expect(fakeProvider.lastRequest?.mode, AiLyricsMode.transcribeAndSync);
      expect(find.text('Opening line from audio'), findsOneWidget);
      expect(find.text('00:02.00'), findsOneWidget);
      expect(find.text('Undo AI Draft'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Apply +0.5s global timing offset -> 00:02.00 becomes 00:02.50.
      await tester.tap(find.text('+0.5s'));
      await tester.pumpAndSettle();
      expect(find.text('00:02.50'), findsOneWidget);
      expect(find.text('00:06.50'), findsOneWidget);

      // Edit first line text cleanly in Tab 2.
      await tester.tap(find.byTooltip('Edit line').first);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, 'Edited opening line');
      await tester.tap(find.text('Update'));
      await tester.pumpAndSettle();
      expect(find.text('Edited opening line'), findsOneWidget);

      // Undo AI Draft restores empty state before AI ran.
      await tester.tap(find.text('Undo AI Draft'));
      await tester.pumpAndSettle();
      expect(find.text('Edited opening line'), findsNothing);
      expect(find.text('AI Draft Lyrics & Timestamps'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('existing plain text prompts mode sheet and runs Align Timestamps to My Text cleanly in Light theme', (tester) async {
      SharedPreferences.setMockInitialValues({'ml3_ai_cloud_audio_consent': true});
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final fakeProvider = _FakeLyricsProvider(
        result: AiLyricsResult(
          modelUsed: 'gemini-2.5-flash',
          lines: [
            LrcLine(const Duration(seconds: 4), 'My pasted line one'),
            LrcLine(const Duration(seconds: 8), 'My pasted line two'),
          ],
        ),
      );

      final service = MusicPlayerService();
      final song = SongInfo(
        id: 2,
        title: 'Light Studio Song',
        artist: 'Makaw',
        album: 'Studio',
        filePath: '/storage/emulated/0/Music/light_demo.mp3',
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: MakawTheme.materialLightTheme,
          home: LyricsCreatorPage(
            service: service,
            song: song,
            initialPlainText: 'My pasted line one\nMy pasted line two',
            aiProvider: fakeProvider,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('AI Draft'));
      await tester.pumpAndSettle();

      expect(find.text('Align Timestamps to My Text'), findsOneWidget);
      expect(find.text('Transcribe Fresh from Audio'), findsOneWidget);

      await tester.tap(find.text('Align Timestamps to My Text'));
      await tester.pumpAndSettle();

      expect(fakeProvider.callCount, 1);
      expect(fakeProvider.lastRequest?.mode, AiLyricsMode.alignExistingText);
      expect(fakeProvider.lastRequest?.existingLyricsText, 'My pasted line one\nMy pasted line two');
      expect(find.text('00:04.00'), findsOneWidget);
      expect(find.text('00:08.00'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('HM0 private-track path blocks cloud AI dialog without invoking provider', (tester) async {
      SharedPreferences.setMockInitialValues({'ml3_ai_cloud_audio_consent': true});
      final fakeProvider = _FakeLyricsProvider(
        result: const AiLyricsResult(modelUsed: 'gemini-2.5-flash', lines: []),
      );

      final service = MusicPlayerService();
      final privateSong = SongInfo(
        id: 3,
        title: 'Private Audio',
        artist: 'Incognito',
        album: 'Private',
        filePath: '/data/user/0/com.hexadigitall.makaw/app_flutter/.makaw_private_downloads/secret.mp3',
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: MakawTheme.materialDarkTheme,
          home: LyricsCreatorPage(
            service: service,
            song: privateSong,
            aiProvider: fakeProvider,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('AI Sync'));
      await tester.pumpAndSettle();

      expect(find.text('Vault Track Protected'), findsOneWidget);
      expect(fakeProvider.callCount, 0);
    });
  });

  group('ML2-MINI — Dismissible Media Library mini-player', () {
    late Directory tempDir;

    setUp(() {
      MediaLibraryPage.resetMiniPlayerDismissalForTest();
      tempDir = Directory.systemTemp.createTempSync('makaw_ml2_mini_');
    });

    tearDown(() {
      MediaLibraryPage.resetMiniPlayerDismissalForTest();
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    testWidgets('does not show stale resume mini-player; X button and swipe dismiss active mini-player', (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final vidFile = File('${tempDir.path}/sample_show.mp4')..writeAsBytesSync(List<int>.filled(256, 1));
      final videoSvc = VideoPlayerService();
      videoSvc.saveResume(vidFile.path, 45000, 120000);
      expect(videoSvc.lastInProgress, vidFile.path);
      expect(videoSvc.activeVideoPath, isNull);

      final musicSvc = MusicPlayerService();
      final imageSvc = ImageViewerService();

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
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Stale resume history must NOT permanently dock a mini-player.
      expect(find.byTooltip('Dismiss mini-player'), findsNothing);
      expect(find.text('Paused'), findsNothing);

      // Activate a video session -> mini-player appears with X dismiss button.
      videoSvc.setActiveVideo(
        path: vidFile.path,
        title: 'Sample Episode.mp4',
        isPlaying: false,
        positionMs: 45000,
        durationMs: 120000,
      );
      await tester.pump();
      expect(find.text('Sample Episode.mp4'), findsOneWidget);
      expect(find.byTooltip('Dismiss mini-player'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Tap X to close -> mini-player disappears and activeVideoPath stops cleanly.
      await tester.tap(find.byTooltip('Dismiss mini-player'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Dismiss mini-player'), findsNothing);
      expect(videoSvc.activeVideoPath, isNull);

      // Re-activate video -> mini-player returns, and horizontal swipe removes it cleanly.
      videoSvc.setActiveVideo(
        path: vidFile.path,
        title: 'Sample Episode.mp4',
        isPlaying: true,
        positionMs: 46000,
        durationMs: 120000,
      );
      await tester.pumpAndSettle();
      expect(find.byTooltip('Dismiss mini-player'), findsOneWidget);

      await tester.drag(find.byType(Dismissible), const Offset(-400, 0));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Dismiss mini-player'), findsNothing);
      expect(videoSvc.activeVideoPath, isNull);
      expect(tester.takeException(), isNull);
    });
  });
}
