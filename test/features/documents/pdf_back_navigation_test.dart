import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/features/pdf/presentation/pages/pdf_viewer_page.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final systemBack in [true, false]) {
    final label = systemBack ? 'System Back' : 'Toolbar Back';
    testWidgets(
      '$label dismisses PDF search overlay before exiting the regular PDF reader',
      (tester) async {
        final prevErrorBuilder = ErrorWidget.builder;
        final dir = Directory.systemTemp.createTempSync('nav0_pdf_');
        addTearDown(() => dir.deleteSync(recursive: true));
        final pdfFile = File(p.join(dir.path, 'sample.pdf'))
          ..writeAsStringSync('%PDF-1.4\n%%EOF\n');

        try {
          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: Builder(
                  builder: (ctx) => TextButton(
                    onPressed: () => Navigator.of(ctx).push(
                      MaterialPageRoute<void>(
                        builder: (_) => MakawPdfViewerPage(
                          filePath: pdfFile.path,
                          title: 'Sample Report',
                          temporary: false,
                        ),
                      ),
                    ),
                    child: const Text('Library caller fixture'),
                  ),
                ),
              ),
            ),
          );

          await tester.tap(find.text('Library caller fixture'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 500));
          expect(find.byType(MakawPdfViewerPage), findsOneWidget);
          expect(find.text('Library caller fixture'), findsNothing);

          // Open search overlay inside regular PDF reader.
          await tester.tap(find.byIcon(Icons.search_rounded));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
          expect(find.text('Search in document...'), findsOneWidget);

          // First Back must close search overlay without exiting the PDF reader.
          if (systemBack) {
            await tester.binding.handlePopRoute();
          } else {
            await tester.tap(find.byIcon(Icons.arrow_back_ios_new));
          }
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 500));
          expect(find.text('Search in document...'), findsNothing);
          expect(find.byType(MakawPdfViewerPage), findsOneWidget);
          expect(find.text('Library caller fixture'), findsNothing);

          // Second Back exits cleanly to the originating library caller.
          if (systemBack) {
            await tester.binding.handlePopRoute();
          } else {
            await tester.tap(find.byIcon(Icons.arrow_back_ios_new));
          }
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 500));
          expect(find.byType(MakawPdfViewerPage), findsNothing);
          expect(find.text('Library caller fixture'), findsOneWidget);
        } finally {
          ErrorWidget.builder = prevErrorBuilder;
        }
      },
    );
  }
}
