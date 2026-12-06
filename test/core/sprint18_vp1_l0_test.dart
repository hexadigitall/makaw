import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/core/services/text_action_service.dart';
import 'package:makaw/features/documents/application/document_narration_extractor.dart';
import 'package:makaw/features/media/application/subtitle_cue_index.dart';
import 'package:makaw/features/media/data/services/video_player_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const ttsChannel = MethodChannel('flutter_tts');

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(ttsChannel, (call) async => 1);
  });

  tearDown(() async {
    await TextActionService.stopSpeaking();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(ttsChannel, null);
  });

  group('VP1 — SubtitleCueIndex & Coalesced Video Resume', () {
    test('binary-searches 2,000 cues, handles backward seek, offsets & overlapping cues', () {
      final cues = <SubtitleLine>[
        for (var i = 0; i < 2000; i++)
          SubtitleLine(
            Duration(seconds: i * 2),
            Duration(seconds: i * 2 + 1, milliseconds: 500),
            'Line $i',
          ),
        // Long spanning cue overlapping normal lines cleanly
        const SubtitleLine(
          Duration(seconds: 100),
          Duration(seconds: 108),
          'Song lyric banner',
        ),
      ];

      final index = SubtitleCueIndex.fromLines(cues);
      expect(index.length, 2001);

      // Exact boundary & mid-track cue lookup
      expect(index.activeTextAt(const Duration(seconds: 3500)), 'Line 1750');
      expect(
        index.activeTextAt(const Duration(seconds: 3501, milliseconds: 500)),
        'Line 1750',
      );
      expect(
        index.activeTextAt(const Duration(seconds: 3501, milliseconds: 600)),
        '',
      );

      // Backward seek still resolves immediately
      expect(index.activeTextAt(const Duration(seconds: 4)), 'Line 2');

      // Timing offset shifts lookup cleanly (pos 3.2s - offset 1.2s = 2.0s -> Line 1)
      expect(
        index.activeTextAt(
          const Duration(seconds: 3, milliseconds: 200),
          offset: const Duration(seconds: 1, milliseconds: 200),
        ),
        'Line 1',
      );

      // Overlapping spanning cue + dialogue cue appear in chronological start order
      expect(
        index.activeTextAt(const Duration(seconds: 102)),
        'Song lyric banner\nLine 51',
      );
    });

    test('loadSidecarAsync discovers exact and Subs/ subfolder sidecars off sync APIs', () async {
      final tmp = await Directory.systemTemp.createTemp('makaw_vp1_subs_');
      try {
        final movie = File('${tmp.path}${Platform.pathSeparator}Harbour.mp4');
        await movie.writeAsBytes([0, 1, 2]);

        // 1. Subfolder sidecar when adjacent .srt does not exist yet
        final subsDir =
            Directory('${tmp.path}${Platform.pathSeparator}Subs');
        await subsDir.create();
        final subSidecar = File(
          '${subsDir.path}${Platform.pathSeparator}Harbour.en.srt',
        );
        await subSidecar.writeAsString(
          '1\n00:00:01,000 --> 00:00:03,000\nSubfolder cue\n',
        );

        final foundFromSub =
            await SubtitleCueIndex.loadSidecarAsync(movie.path);
        expect(foundFromSub, isNotNull);
        expect(foundFromSub!.path, subSidecar.path);
        expect(foundFromSub.lines.single.text, 'Subfolder cue');

        // 2. Exact adjacent sidecar takes priority
        final exactSidecar =
            File('${tmp.path}${Platform.pathSeparator}Harbour.srt');
        await exactSidecar.writeAsString(
          '1\n00:00:02,000 --> 00:00:04,000\nAdjacent cue\n',
        );
        final foundExact =
            await SubtitleCueIndex.loadSidecarAsync(movie.path);
        expect(foundExact, isNotNull);
        expect(foundExact!.path, exactSidecar.path);
        expect(foundExact.lines.single.text, 'Adjacent cue');

        // 3. Remote URL returns null immediately
        expect(
          await SubtitleCueIndex.loadSidecarAsync('https://example.org/v.mp4'),
          isNull,
        );
      } finally {
        await tmp.delete(recursive: true);
      }
    });

    test('VideoPlayerService.saveResume coalesces ticks and flushes cleanly', () async {
      final svc = VideoPlayerService();
      addTearDown(svc.dispose);

      var notifications = 0;
      svc.addListener(() => notifications++);

      // First non-flushing save notifies once (new entry) without synchronous prefs encode.
      svc.saveResume('/movies/clip.mp4', 10000, 120000, flush: false, notify: false);
      expect(notifications, 1);

      // Tiny delta (< 1500ms) while flush=false is ignored completely.
      svc.saveResume('/movies/clip.mp4', 10800, 120000, flush: false, notify: false);
      expect(notifications, 1);
      expect(svc.resumePosition('/movies/clip.mp4'), 10000);

      // Larger move updates in-memory map without spamming notifyListeners().
      svc.saveResume('/movies/clip.mp4', 25000, 120000, flush: false, notify: false);
      expect(notifications, 1);
      expect(svc.resumePosition('/movies/clip.mp4'), 25000);

      final prefsBeforeFlush = await SharedPreferences.getInstance();
      expect(prefsBeforeFlush.getString('video_resume'), isNull);

      await svc.flushPendingResume();
      final prefsAfterFlush = await SharedPreferences.getInstance();
      final decoded =
          jsonDecode(prefsAfterFlush.getString('video_resume')!) as Map<String, dynamic>;
      expect((decoded['/movies/clip.mp4'] as Map)['pos'], 25000);
    });
  });

  group('L0 — Intelligible Document Narration (XHTML, Markdown & Controls)', () {
    test('harbour-timetable.xhtml matches golden mainText and verbatim expectations', () async {
      final xhtml =
          await File('test/fixtures/listen/harbour-timetable.xhtml').readAsString();
      final expectedRaw =
          await File('test/fixtures/listen/harbour-timetable.expected.json')
              .readAsString();
      final expected = jsonDecode(expectedRaw) as Map<String, dynamic>;
      final modes = expected['modes'] as Map<String, dynamic>;
      final mainSpec = modes['mainText'] as Map<String, dynamic>;
      final verbatimSpec = modes['verbatim'] as Map<String, dynamic>;

      final mainPlan = DocumentNarrationExtractor.extractFromXhtml(
        xhtml,
        mode: NarrationMode.mainText,
      );
      expect(mainPlan.language, expected['language']);
      expect(mainPlan.orderedSourceIds, mainSpec['orderedSourceIds']);
      expect(mainPlan.omittedSourceIds, mainSpec['omittedSourceIds']);

      final expectedSpoken = (mainSpec['spokenBlocks'] as List)
          .cast<Map<String, dynamic>>();
      expect(mainPlan.spokenBlocks.length, expectedSpoken.length);
      for (var i = 0; i < expectedSpoken.length; i++) {
        expect(mainPlan.spokenBlocks[i].sourceId, expectedSpoken[i]['id']);
        expect(mainPlan.spokenBlocks[i].text, expectedSpoken[i]['text']);
      }

      // Headings, paragraphs, and tables never collapse into a single utterance.
      final chunks = DocumentNarrationExtractor.toSpeechChunks(mainPlan);
      expect(chunks.map((c) => c.sourceId).toList(), mainSpec['orderedSourceIds']);

      final verbatimPlan = DocumentNarrationExtractor.extractFromXhtml(
        xhtml,
        mode: NarrationMode.verbatim,
      );
      expect(verbatimPlan.orderedSourceIds, verbatimSpec['orderedSourceIds']);
      expect(verbatimPlan.omittedSourceIds, verbatimSpec['omittedSourceIds']);
    });

    test('preserves substantive asides and handles malformed HTML cleanly', () {
      const html = '''
        <html lang="en"><body>
          <nav id="n">Home · Help</nav>
          <h2 id="h">Engine note</h2>
          <aside id="sub-aside"><p>Warning: open the relief valve first.</aside>
          <p id="p">Keep pressure below 5 bar.</p>
        </body></html>
      ''';
      final plan = DocumentNarrationExtractor.extractFromXhtml(
        html,
        mode: NarrationMode.mainText,
      );
      expect(plan.orderedSourceIds, ['h', 'sub-aside', 'p']);
      expect(plan.omittedSourceIds, ['n']);
      expect(
        plan.spokenBlocks[1].text,
        'Warning: open the relief valve first.',
      );
    });

    test('plainText/Markdown extraction keeps headings separate from body paragraphs', () {
      const md = '''
# Chapter One

First **bold** [link](https://example.org) paragraph.

- Item alpha
- Item beta
''';
      final mainPlan = DocumentNarrationExtractor.extractFromPlainText(
        md,
        mode: NarrationMode.mainText,
      );
      expect(mainPlan.spokenBlocks.length, 4);
      expect(mainPlan.spokenBlocks[0].kind, NarrationBlockKind.heading);
      expect(mainPlan.spokenBlocks[0].text, 'Chapter One');
      expect(mainPlan.spokenBlocks[1].text, 'First bold link paragraph.');
      expect(mainPlan.spokenBlocks[2].kind, NarrationBlockKind.listItem);
      expect(mainPlan.spokenBlocks[2].text, 'Item alpha');

      final verbatimPlan = DocumentNarrationExtractor.extractFromPlainText(
        md,
        mode: NarrationMode.verbatim,
      );
      expect(verbatimPlan.spokenBlocks[0].text, '# Chapter One');
      expect(
        verbatimPlan.spokenBlocks[1].text,
        'First **bold** [link](https://example.org) paragraph.',
      );
    });

    testWidgets('showStructuredReadAloudDialog discloses skipped nav/aside and toggles Read verbatim', (tester) async {
      final xhtml =
          File('test/fixtures/listen/harbour-timetable.xhtml').readAsStringSync();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () {
                  showStructuredReadAloudDialog(
                    ctx,
                    planBuilder: (mode) =>
                        DocumentNarrationExtractor.extractFromXhtml(
                      xhtml,
                      mode: mode,
                    ),
                  );
                },
                child: const Text('Start Listen'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Start Listen'));
      await tester.pumpAndSettle();

      expect(find.text('Listen to main text · 1/4'), findsOneWidget);
      expect(find.text('Harbour timetable'), findsOneWidget);
      expect(find.text('Skipped 3 nav/aside/footer'), findsOneWidget);
      expect(find.text('Read verbatim'), findsOneWidget);

      await tester.tap(find.text('Read verbatim'));
      await tester.pumpAndSettle();

      expect(find.text('Read verbatim · 1/7'), findsOneWidget);
      expect(find.text('Contents · Index'), findsOneWidget);
      expect(find.text('Main text'), findsOneWidget);

      await tester.tap(find.byTooltip('Stop Listening'));
      await tester.pumpAndSettle();
      expect(TextActionService.isSpeaking, isFalse);
      expect(TextActionService.activePlan, isNull);
    });
  });
}
