import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/core/services/text_action_service.dart';
import 'package:makaw/features/documents/application/document_narration_extractor.dart';
import 'package:makaw/features/documents/application/pdf_narration_extractor.dart';
import 'package:makaw/features/pdf/presentation/pages/pdf_viewer_page.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const tts = MethodChannel('flutter_tts');
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    messenger.setMockMethodCallHandler(tts, (_) async => 1);
  });

  tearDown(() async {
    await TextActionService.stopSpeaking();
    await TextActionService.setSpeechMultiplier(1);
    messenger.setMockMethodCallHandler(tts, null);
  });

  Future<void> withIdleHud(
    WidgetTester tester,
    Future<void> Function() check,
  ) async {
    final errorBuilder = ErrorWidget.builder;
    final dir = Directory.systemTemp.createTempSync('makaw_pdf_listen_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File(p.join(dir.path, 'fixture.pdf'))
      ..writeAsStringSync('%PDF-1.4\n%%EOF\n');
    tester.view.physicalSize = const Size(1080, 2460);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    try {
      await tester.pumpWidget(
        MaterialApp(
          home: MakawPdfViewerPage(
            filePath: file.path,
            title: 'Listen fixture',
            temporary: true,
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(find.byIcon(Icons.more_vert_rounded));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(find.text('Read Aloud'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await check();
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      ErrorWidget.builder = errorBuilder;
    }
  }

  testWidgets('idle PDF Listen HUD does not rebuild on a timer', (
    tester,
  ) async {
    await withIdleHud(tester, () async {
      final title = find.text('Reading');
      expect(title, findsOneWidget);
      final idle = tester.widget<Text>(title);
      await tester.pump(const Duration(seconds: 1));
      expect(tester.widget<Text>(title), same(idle));
    });
  });

  testWidgets('PDF Listen transport follows speech events and idle labels', (
    tester,
  ) async {
    await withIdleHud(tester, () async {
      expect(find.text('Play'), findsOneWidget);
      expect(find.byIcon(Icons.play_arrow_rounded), findsOneWidget);
      expect(find.text('1x'), findsOneWidget);
      await tester.tap(find.text('1x'));
      await tester.pump();
      expect(find.text('1.25x'), findsOneWidget);

      NarrationPlan planFor(NarrationMode mode) =>
          PdfNarrationExtractor.extractPlainText(
            pageNumber: 1,
            plainText: 'The train departs at noon.',
            mode: mode,
          );
      await TextActionService.playNarrationPlan(
        planFor(NarrationMode.mainText),
        planBuilder: planFor,
      );
      await tester.pump();
      expect(find.text('Pause'), findsOneWidget);
      expect(find.byIcon(Icons.pause_rounded), findsOneWidget);
      await tester.tap(find.text('Smart'));
      await tester.pump();
      expect(find.text('Full'), findsOneWidget);
      expect(TextActionService.activeNarrationMode, NarrationMode.verbatim);

      await TextActionService.pauseSpeaking();
      await tester.pump();
      expect(find.text('Resume'), findsOneWidget);
      expect(find.byIcon(Icons.play_arrow_rounded), findsOneWidget);

      await TextActionService.resumeSpeaking();
      await tester.pump();
      expect(find.text('Pause'), findsOneWidget);
      await tester.tap(find.text('Stop'));
      await tester.pump();
      expect(find.text('Play'), findsOneWidget);
      expect(find.byIcon(Icons.play_arrow_rounded), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pump();
      expect(find.text('Stop'), findsNothing);
      expect(find.byType(MakawPdfViewerPage), findsOneWidget);
    });
  });
}
