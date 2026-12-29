import 'dart:convert';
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

  group('PPTX fidelity (positioned elements, tables, charts, images)', () {
    final png1x1 = Uint8List.fromList(base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8Xw8AAwMCAO+ip1sAAAAASUVORK5CYII='));

    test('writer embeds images and real tables that parse back', () {
      final bytes = OfficeDocumentWriters.buildPptxBytes(slides: [
        PptxSlideContent(
          title: 'Quarterly',
          lines: const [
            'Intro bullet',
            '| Region | Sales |',
            '| --- | --- |',
            '| North | 10 |',
            '| South | 20 |',
          ],
          images: [png1x1],
        ),
      ]);
      final slides = PptxParser.parse(ZipDecoder().decodeBytes(bytes));
      expect(slides.length, 1);
      final slide = slides.single;
      expect(slide.images.length, 1);
      final kinds = slide.elements.map((e) => e.kind).toList();
      expect(kinds, contains(SlideElementKind.table));
      expect(kinds, contains(SlideElementKind.image));
      final table = slide.elements
          .firstWhere((e) => e.kind == SlideElementKind.table);
      expect(table.tableRows.first, ['Region', 'Sales']);
      expect(table.tableRows.last, ['South', '20']);
      expect(slide.lines, contains('Intro bullet'));
    });

    test('parser reads positions, run formatting, chart cache and bg', () {
      const a = 'xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main"';
      const p = 'xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main"';
      const r = 'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"';
      const c = 'xmlns:c="http://schemas.openxmlformats.org/drawingml/2006/chart"';
      final slideXml = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n'
          '<p:sld $a $r $p $c><p:cSld>'
          '<p:bg><p:bgPr><a:solidFill><a:srgbClr val="112233"/></a:solidFill></p:bgPr></p:bg>'
          '<p:spTree>'
          '<p:sp><p:nvSpPr><p:nvPr><p:ph type="title"/></p:nvPr></p:nvSpPr>'
          '<p:spPr><a:xfrm><a:off x="914400" y="457200"/><a:ext cx="10000000" cy="900000"/></a:xfrm></p:spPr>'
          '<p:txBody><a:p>'
          '<a:r><a:rPr b="1" sz="3200"/><a:t>Big Title</a:t></a:r>'
          '<a:r><a:rPr i="1" sz="1600"><a:solidFill><a:srgbClr val="FF0000"/></a:solidFill></a:rPr><a:t> red</a:t></a:r>'
          '</a:p></p:txBody></p:sp>'
          '<p:sp><p:nvSpPr><p:nvPr><p:ph type="body"/></p:nvPr></p:nvSpPr>'
          '<p:spPr><a:xfrm><a:off x="914400" y="1800000"/><a:ext cx="6000000" cy="3000000"/></a:xfrm></p:spPr>'
          '<p:txBody>'
          '<a:p><a:pPr lvl="1"/><a:r><a:t>Indented point</a:t></a:r></a:p>'
          '<a:p><a:r><a:t>Normal point</a:t></a:r></a:p>'
          '</p:txBody></p:sp>'
          '<p:graphicFrame><p:xfrm><a:off x="914400" y="5000000"/><a:ext cx="5000000" cy="1200000"/></p:xfrm>'
          '<a:graphic><a:graphicData><a:tbl>'
          '<a:tr><a:tc><a:txBody><a:p><a:r><a:t>H1</a:t></a:r></a:p></a:txBody></a:tc>'
          '<a:tc><a:txBody><a:p><a:r><a:t>H2</a:t></a:r></a:p></a:txBody></a:tc></a:tr>'
          '<a:tr><a:tc><a:txBody><a:p><a:r><a:t>A</a:t></a:r></a:p></a:txBody></a:tc>'
          '<a:tc><a:txBody><a:p><a:r><a:t>B</a:t></a:r></a:p></a:txBody></a:tc></a:tr>'
          '</a:tbl></a:graphicData></a:graphic></p:graphicFrame>'
          '<p:pic><p:blipFill><a:blip r:embed="rId2"/></p:blipFill>'
          '<p:spPr><a:xfrm><a:off x="8000000" y="1800000"/><a:ext cx="3000000" cy="2000000"/></a:xfrm></p:spPr></p:pic>'
          '<p:graphicFrame><p:xfrm><a:off x="8000000" y="4200000"/><a:ext cx="3000000" cy="1800000"/></p:xfrm>'
          '<a:graphic><a:graphicData><c:chart r:id="rId3"/></a:graphicData></a:graphic></p:graphicFrame>'
          '</p:spTree></p:cSld></p:sld>';
      final chartXml = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n'
          '<c:chartSpace $c $a $r><c:chart>'
          '<c:title><a:p><a:r><a:t>Sales</a:t></a:r></a:p></c:title>'
          '<c:plotArea><c:barChart><c:ser>'
          '<c:cat><c:strCache><c:v>Q1</c:v><c:v>Q2</c:v><c:v>Q3</c:v></c:strCache></c:cat>'
          '<c:val><c:numCache><c:v>10</c:v><c:v>30</c:v><c:v>20</c:v></c:numCache></c:val>'
          '</c:ser></c:barChart></c:plotArea>'
          '</c:chart></c:chartSpace>';
      final presXml = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n'
          '<p:presentation $a $r $p>'
          '<p:sldSz cx="12192000" cy="6858000"/>'
          '<p:sldIdLst><p:sldId id="256" r:id="rId1"/></p:sldIdLst>'
          '</p:presentation>';
      final archive = Archive()
        ..addFile(ArchiveFile.string(
            'ppt/presentation.xml', presXml))
        ..addFile(ArchiveFile.string(
            'ppt/_rels/presentation.xml.rels',
            '<?xml version="1.0"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
            '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide" Target="slides/slide1.xml"/></Relationships>'))
        ..addFile(ArchiveFile.string('ppt/slides/slide1.xml', slideXml))
        ..addFile(ArchiveFile.string(
            'ppt/slides/_rels/slide1.xml.rels',
            '<?xml version="1.0"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
            '<Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/image" Target="../media/image1.png"/>'
            '<Relationship Id="rId3" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/chart" Target="../charts/chart1.xml"/>'
            '</Relationships>'))
        ..addFile(ArchiveFile('ppt/media/image1.png', png1x1.length, png1x1))
        ..addFile(ArchiveFile.string('ppt/charts/chart1.xml', chartXml));
      final slides = PptxParser.parse(archive);
      expect(slides.length, 1);
      final slide = slides.single;
      expect(slide.widthEmu, 12192000);
      expect(slide.backgroundColor, 0xFF112233);
      expect(slide.title, contains('Big Title'));
      expect(slide.images.length, 1);

      final kinds = slide.elements.map((e) => e.kind).toList();
      expect(
        kinds,
        containsAll([
          SlideElementKind.text,
          SlideElementKind.table,
          SlideElementKind.image,
          SlideElementKind.chart,
        ]),
      );
      final titleEl = slide.elements.firstWhere(
          (e) => e.kind == SlideElementKind.text && e.x < 0.1);
      expect(titleEl.x, closeTo(914400 / 12192000, 0.001));
      final firstRun = titleEl.paragraphs.first.runs.first;
      expect(firstRun.bold, isTrue);
      expect(firstRun.sizePt, 32);
      final secondRun = titleEl.paragraphs.first.runs[1];
      expect(secondRun.italic, isTrue);
      expect(secondRun.colorArgb, 0xFFFF0000);

      final table = slide.elements
          .firstWhere((e) => e.kind == SlideElementKind.table);
      expect(table.tableRows, [
        ['H1', 'H2'],
        ['A', 'B'],
      ]);
      final chart = slide.elements
          .firstWhere((e) => e.kind == SlideElementKind.chart);
      expect(chart.chartTitle, 'Sales');
      expect(chart.chartValues, [10.0, 30.0, 20.0]);
      expect(chart.chartLabels, ['Q1', 'Q2', 'Q3']);
      final imageEl = slide.elements
          .firstWhere((e) => e.kind == SlideElementKind.image);
      expect(imageEl.imageIndex, 0);
      expect(imageEl.x, closeTo(8000000 / 12192000, 0.001));
    });
  });
}
