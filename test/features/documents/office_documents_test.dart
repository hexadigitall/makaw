import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/features/documents/data/services/document_creation_service.dart';
import 'package:makaw/features/documents/data/services/office_document_writers.dart';
import 'package:makaw/features/documents/domain/document_creation_policy.dart';
import 'package:makaw/features/documents/presentation/pages/slides_editor_page.dart';
import 'package:makaw/features/viewer/data/services/pptx_parser.dart';
import 'package:makaw/features/viewer/presentation/pages/sheet_editor_page.dart';

void main() {
  group('DOCX write/read round-trip', () {
    test('markdown-lite survives buildDocxBytes -> docxToMarkdown', () {
      const md = '# My Title\n\n'
          '## Section\n\n'
          '**Bold** and *italic* and [link](https://example.com)\n\n'
          '- One\n- Two\n\n'
          '1. First\n\n'
          '> Quote line\n\n'
          '```\ncode line\n```\n\n'
          '\$\$\nx=1\n\$\$\n';
      final bytes = OfficeDocumentWriters.buildDocxBytes(
        title: 'My Title',
        body: md,
      );
      final back = OfficeDocumentWriters.docxToMarkdown(bytes);
      expect(back, contains('# My Title'));
      expect(back, contains('## Section'));
      expect(back, contains('**Bold**'));
      expect(back, contains('*italic*'));
      expect(back, contains('[link](https://example.com)'));
      expect(back, contains('- One'));
      expect(back, contains('- Two'));
      expect(back, contains('1. First'));
      expect(back, contains('> Quote line'));
      expect(back, contains('code line'));
      expect(back, contains('x=1'));
    });

    test('a created document seeds the title and placeholder text', () {
      final bytes = OfficeDocumentWriters.buildDocxBytes(title: 'Report');
      final back = OfficeDocumentWriters.docxToMarkdown(bytes);
      expect(back, contains('# Report'));
      expect(back, contains('Start writing here.'));
    });
  });

  group('XLSX write/read round-trip', () {
    test('cells including empty, special chars and leading zeros survive', () {
      final rows = [
        ['Name', 'Value', 'Notes'],
        ['A & B <tag>', '007', ''],
        ['', '1', 'Edit me'],
      ];
      final bytes = OfficeDocumentWriters.buildXlsxBytes(
        rows: rows,
        sheetName: 'Budget',
      );
      final sheet = OfficeDocumentWriters.readXlsxFirstSheet(bytes);
      expect(sheet, isNotNull);
      expect(sheet!.name, 'Budget');
      expect(sheet.rows.length, 3);
      expect(sheet.rows[0], ['Name', 'Value', 'Notes']);
      expect(sheet.rows[1], ['A & B <tag>', '007', '']);
      expect(sheet.rows[2], ['', '1', 'Edit me']);
    });

    test('empty grid still produces a readable workbook', () {
      final bytes = OfficeDocumentWriters.buildXlsxBytes(rows: []);
      final sheet = OfficeDocumentWriters.readXlsxFirstSheet(bytes);
      expect(sheet, isNotNull);
      expect(sheet!.rows, isNotEmpty);
    });
  });

  group('PPTX write/read round-trip', () {
    test('slides keep presentation order, titles and body lines', () {
      final bytes = OfficeDocumentWriters.buildPptxBytes(slides: const [
        PptxSlideContent(title: 'Welcome', lines: ['First point', 'Second point']),
        PptxSlideContent(title: 'Summary', lines: ['Wrapped up']),
      ]);
      final slides = PptxParser.parse(ZipDecoder().decodeBytes(bytes));
      expect(slides.length, 2);
      expect(slides[0].title, 'Welcome');
      expect(slides[0].lines, ['First point', 'Second point']);
      expect(slides[1].title, 'Summary');
      expect(slides[1].lines, ['Wrapped up']);
    });
  });

  group('Folio binary Office creation', () {
    late Directory root;

    setUp(() {
      root = Directory.systemTemp.createTempSync('makaw_office_create_');
    });

    tearDown(() {
      if (root.existsSync()) root.deleteSync(recursive: true);
    });

    test('creates a real .docx, .xlsx and .pptx with starter content', () async {
      final doc = await DocumentCreationService.createDocument(
        dirPath: root.path,
        kind: FolioCreateKind.document,
        rawName: 'Report',
      );
      expect(doc.success, isTrue);
      expect(doc.destinationPath, endsWith('Report.docx'));
      final docBytes =
          Uint8List.fromList(File(doc.destinationPath!).readAsBytesSync());
      expect(OfficeDocumentWriters.docxToMarkdown(docBytes), contains('# Report'));

      final sheet = await DocumentCreationService.createDocument(
        dirPath: root.path,
        kind: FolioCreateKind.workbook,
        rawName: 'Budget',
      );
      expect(sheet.success, isTrue);
      expect(sheet.destinationPath, endsWith('Budget.xlsx'));
      final parsed = OfficeDocumentWriters.readXlsxFirstSheet(
          Uint8List.fromList(File(sheet.destinationPath!).readAsBytesSync()));
      expect(parsed, isNotNull);
      expect(parsed!.rows.first, ['Name', 'Value', 'Notes']);

      final deck = await DocumentCreationService.createDocument(
        dirPath: root.path,
        kind: FolioCreateKind.slides,
        rawName: 'Pitch',
      );
      expect(deck.success, isTrue);
      expect(deck.destinationPath, endsWith('Pitch.pptx'));
      final slides = PptxParser.parse(
          ZipDecoder().decodeBytes(File(deck.destinationPath!).readAsBytesSync()));
      expect(slides.length, 1);
      expect(slides.first.title, 'Pitch');
    });

    test('collision-safe naming for binary Office files', () async {
      final first = await DocumentCreationService.createDocument(
        dirPath: root.path,
        kind: FolioCreateKind.document,
        rawName: 'Report',
      );
      final second = await DocumentCreationService.createDocument(
        dirPath: root.path,
        kind: FolioCreateKind.document,
        rawName: 'Report',
      );
      expect(first.success && second.success, isTrue);
      expect(second.destinationPath, isNot(first.destinationPath));
    });
  });

  group('Editors handle Office formats', () {
    testWidgets('SheetEditorPage loads and saves an .xlsx workbook',
        (tester) async {
      final root = Directory.systemTemp.createTempSync('makaw_xlsx_edit_');
      addTearDown(() {
        if (root.existsSync()) root.deleteSync(recursive: true);
      });
      final file = File('${root.path}${Platform.pathSeparator}budget.xlsx')
        ..writeAsBytesSync(OfficeDocumentWriters.buildXlsxBytes(
          rows: [
            ['a', 'b'],
            ['1', '2'],
          ],
          sheetName: 'Budget',
        ));

      await tester.pumpWidget(MaterialApp(home: SheetEditorPage(filePath: file.path)));
      await tester.pumpAndSettle();
      expect(find.textContaining('2 rows'), findsWidgets);

      await tester.tap(find.byKey(const ValueKey('sheet-cell-0-1')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('sheet-cell-edit')), 'X');
      await tester.tap(find.byTooltip('Save sheet'));
      await tester.pumpAndSettle();

      final parsed = OfficeDocumentWriters.readXlsxFirstSheet(
          Uint8List.fromList(file.readAsBytesSync()));
      expect(parsed, isNotNull);
      expect(parsed!.rows[0], ['a', 'X']);
      expect(parsed.rows[1], ['1', '2']);
      expect(tester.takeException(), isNull);
    });

    testWidgets('SlidesEditorPage edits and saves a .pptx deck',
        (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final root = Directory.systemTemp.createTempSync('makaw_pptx_edit_');
      addTearDown(() {
        if (root.existsSync()) root.deleteSync(recursive: true);
      });
      final file = File('${root.path}${Platform.pathSeparator}pitch.pptx')
        ..writeAsBytesSync(OfficeDocumentWriters.buildPptxBytes(slides: const [
          PptxSlideContent(title: 'Old Title', lines: ['Old body']),
        ]));

      await tester.pumpWidget(MaterialApp(home: SlidesEditorPage(filePath: file.path)));
      await tester.pumpAndSettle();
      expect(find.text('Slide 1'), findsOneWidget);

      await tester.enterText(
          find.byKey(const ValueKey('slide-title-0')), 'New Title');
      await tester.tap(find.text('Add slide'));
      await tester.pumpAndSettle();
      expect(find.text('Slide 2'), findsOneWidget);
      await tester.enterText(
          find.byKey(const ValueKey('slide-title-1')), 'Details');
      await tester.enterText(
          find.byKey(const ValueKey('slide-body-1')), 'Point A\nPoint B');

      await tester.tap(find.byTooltip('Save deck'));
      await tester.pumpAndSettle();

      final slides = PptxParser.parse(
          ZipDecoder().decodeBytes(file.readAsBytesSync()));
      expect(slides.length, 2);
      expect(slides[0].title, 'New Title');
      expect(slides[0].lines, ['Old body']);
      expect(slides[1].title, 'Details');
      expect(slides[1].lines, ['Point A', 'Point B']);
      expect(tester.takeException(), isNull);
    });
  });
}
