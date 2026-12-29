import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/app/providers/service_providers.dart';
import 'package:makaw/features/documents/data/services/document_service.dart';
import 'package:makaw/features/documents/data/services/office_document_writers.dart';
import 'package:makaw/features/documents/presentation/pages/docs_pro_editor_page.dart';
import 'package:makaw/features/documents/presentation/pages/docs_pro_page.dart';

void main() {
  group('formatDocsProCitation', () {
    test('APA / MLA / Chicago renderings', () {
      expect(
        formatDocsProCitation(
          style: 'APA',
          author: 'Smith, J. A.',
          year: '2024',
          title: 'Deep Learning',
          source: 'Nature',
        ),
        'Smith, J. A. (2024). Deep Learning. Nature.',
      );
      expect(
        formatDocsProCitation(
          style: 'MLA',
          author: 'Smith, J. A.',
          year: '2024',
          title: 'Deep Learning',
          source: 'Nature',
        ),
        'Smith, J. A. "Deep Learning." Nature, 2024.',
      );
      expect(
        formatDocsProCitation(
          style: 'Chicago',
          author: 'Smith, J. A.',
          year: '2024',
          title: 'Deep Learning',
          source: 'Nature',
        ),
        'Smith, J. A. 2024. "Deep Learning." Nature.',
      );
      expect(
        formatDocsProCitation(
          style: 'APA',
          author: '',
          year: '',
          title: 'Solo Title',
          source: '',
        ),
        'Solo Title.',
      );
    });
  });

  group('Docs Pro block parse/serialize', () {
    test('markdown-lite round-trips through blocks', () {
      const md = '# Title\n\n'
          'A paragraph with **bold** text.\n\n'
          '- one\n- two\n\n'
          '1. first\n2. second\n\n'
          '> quoted\n\n'
          '```\ncode line\n```\n\n'
          '\$\$\nx^2\n\$\$\n\n'
          '| A | B |\n| --- | --- |\n| 1 | 2 |\n\n'
          '---';
      final blocks = docsProParseBlocks(md);
      final out = docsProSerializeBlocks(blocks);
      expect(out, contains('# Title'));
      expect(out, contains('- one'));
      expect(out, contains('1. first'));
      expect(out, contains('2. second'));
      expect(out, contains('> quoted'));
      expect(out, contains('```\ncode line\n```'));
      expect(out, contains('| A | B |'));
      expect(out, contains('---'));
      // Re-parsing the serialized form is stable.
      final again = docsProSerializeBlocks(docsProParseBlocks(out));
      expect(again, out);
    });
  });

  group('DocsProEditorPage', () {
    late Directory dir;
    setUp(() {
      dir = Directory.systemTemp.createTempSync('docs_pro_test_');
    });
    tearDown(() {
      try {
        dir.deleteSync(recursive: true);
      } catch (_) {}
    });

    testWidgets('edits a block and saves the markdown file',
        (tester) async {
      final file = File('${dir.path}/My Doc.md')
        ..writeAsStringSync('# Heading\n\nHello world.\n');
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: DocsProEditorPage.existing(file.path),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('Hello world.'), findsOneWidget);
      expect(find.text('Docs Pro'), findsOneWidget);

      await tester.enterText(find.byType(TextField).at(1), 'Hello Makaw.');
      await tester.pump();
      expect(find.textContaining('Unsaved'), findsOneWidget);

      await tester.tap(find.byTooltip('Save document'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(file.readAsStringSync(), contains('Hello Makaw.'));
      expect(find.textContaining('Unsaved'), findsNothing);
    });

    testWidgets('opens a DOCX file, edits a block, and saves updated DOCX bytes',
        (tester) async {
      final file = File('${dir.path}/Proposal.docx')
        ..writeAsBytesSync(
          OfficeDocumentWriters.buildDocxBytes(
            title: 'Proposal',
            body: '# Overview\n\nOriginal draft.',
          ),
        );
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: DocsProEditorPage.existing(file.path),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('Original draft.'), findsOneWidget);

      await tester.enterText(find.byType(TextField).at(2), 'Revised draft.');
      await tester.pump();
      expect(find.textContaining('Unsaved'), findsOneWidget);

      await tester.tap(find.byTooltip('Save document'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      final savedMd =
          OfficeDocumentWriters.docxToMarkdown(file.readAsBytesSync());
      expect(savedMd, contains('Revised draft.'));
      expect(savedMd, isNot(contains('Original draft.')));
    });
  });

  group('DocsProPage', () {
    testWidgets('lists seeded documents with kind filters', (tester) async {
      final svc = DocumentService()
        ..seedDocumentsForTest([
          DocumentFileInfo(
            id: 1,
            filePath: '/tmp/Report.docx',
            fileName: 'Report.docx',
            folder: '/tmp',
            fileSize: 2048,
            category: 'word',
          ),
          DocumentFileInfo(
            id: 2,
            filePath: '/tmp/Budget.xlsx',
            fileName: 'Budget.xlsx',
            folder: '/tmp',
            fileSize: 1024,
            category: 'spreadsheet',
          ),
        ]);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            documentServiceProvider.overrideWith((_) => svc),
          ],
          child: const MaterialApp(home: DocsProPage()),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Report.docx'), findsOneWidget);
      expect(find.text('Budget.xlsx'), findsOneWidget);
      expect(find.widgetWithText(ChoiceChip, 'Documents'), findsOneWidget);
      expect(find.widgetWithText(ChoiceChip, 'Sheets'), findsOneWidget);
    });
  });
}
