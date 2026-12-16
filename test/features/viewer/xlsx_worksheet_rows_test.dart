import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/features/viewer/data/services/xlsx_worksheet_rows.dart';
import 'package:makaw/features/viewer/presentation/pages/spreadsheet_viewer_page.dart';

const _namespace = 'http://schemas.openxmlformats.org/spreadsheetml/2006/main';
const _strict = 'http://purl.oclc.org/ooxml/spreadsheetml/main';

String _sheet(String rows, {String ns = _namespace}) =>
    '<worksheet xmlns="$ns"><sheetData>$rows</sheetData></worksheet>';

String _text(String address, String value) =>
    '<c r="$address" t="inlineStr"><is><t>$value</t></is></c>';

List<int> _xlsx(String rows) {
  final payload = utf8.encode(_sheet(rows));
  final archive = Archive()
    ..addFile(
      ArchiveFile('xl/worksheets/fixture.xml', payload.length, payload),
    );
  return ZipEncoder().encode(archive);
}

Future<void> _withSheet(
  WidgetTester tester,
  List<int> bytes,
  Finder ready,
  Future<void> Function() checks,
) async {
  late final Directory directory;
  late final File file;
  await tester.runAsync(() async {
    directory = await Directory.systemTemp.createTemp('makaw_sheet_rows_');
    file = File('${directory.path}/data.xlsx');
    await file.writeAsBytes(bytes);
  });
  try {
    await tester.pumpWidget(
      MaterialApp(home: SpreadsheetViewerPage(filePath: file.path)),
    );
    for (var attempt = 0; attempt < 50 && ready.evaluate().isEmpty; attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(ready, findsOneWidget);
    await checks();
    expect(await tester.runAsync(file.readAsBytes), orderedEquals(bytes));
  } finally {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() async {
      await file.delete();
      await directory.delete();
    });
  }
}

void main() {
  const invalid = XlsxWorksheetRows.invalid;
  const tooLarge = XlsxWorksheetRows.tooLarge;

  test('preserves gaps and the actual row and column for sparse cells', () {
    final rows = XlsxWorksheetRows().read(
      _sheet(
        '<row r="1">${_text('A1', 'Title')}</row>'
        '<row r="5">${_text('C5', 'Hinge')}<c><v>42</v></c></row>',
      ),
      [],
    );
    expect(rows, [
      ['Title'],
      [],
      [],
      [],
      ['', '', 'Hinge', '42'],
    ]);
  });

  test('infers an omitted row index from cells or the next row', () {
    final rows = XlsxWorksheetRows().read(
      _sheet(
        '<row><c><v>1</v></c>${_text('C3', 'At C3')}</row>'
        '<row><c><v>next</v></c></row>',
        ns: _strict,
      ),
      [],
    );
    expect(rows, [
      [],
      [],
      ['1', '', 'At C3'],
      ['next'],
    ]);
  });

  test('retains stored values, without executing formulas', () {
    final rows = XlsxWorksheetRows().read(
      _sheet(
        '<row><c t="s"><v>0</v></c>'
        '<c><f>1+5</f><v>4</v></c><c><f>1+5</f></c>'
        '<c t="b"><v>0</v></c><c t="b"><v>true</v></c></row>',
      ),
      ['Shared text'],
    );
    expect(rows.single, ['Shared text', '4', '', 'FALSE', 'TRUE']);
  });

  test('accepts preview boundary; rejects real data beyond it, not clips', () {
    final parser = XlsxWorksheetRows();
    final rows = parser.read(
      _sheet('<row r="10000">${_text('DP10000', 'At the edge')}</row>'),
      [],
    );
    expect(rows.length, XlsxWorksheetRows.maxRows);
    expect(rows.last.length, XlsxWorksheetRows.maxColumns);
    expect(rows.last.last, 'At the edge');
    for (final content in [
      '<row r="10001">${_text('A10001', 'Past last row')}</row>',
      '<row>${_text('DQ1', 'Past last column')}</row>',
      List.filled(10001, '<row/>').join(),
      '<row>${List.filled(121, '<c/>').join()}</row>',
    ]) {
      expect(() => parser.read(_sheet(content), []), throwsA(same(tooLarge)));
    }
  });

  test('aggregate dense row budget applies across tabs', () {
    final parser = XlsxWorksheetRows();
    for (var i = 0; i < 5; i++) {
      parser.read(_sheet('<row r="10000"/>'), []);
    }
    expect(() => parser.read(_sheet('<row/>'), []), throwsA(same(tooLarge)));
  });

  test('aggregate dense cell budget applies across tabs', () {
    final parser = XlsxWorksheetRows();
    final row = _sheet('<row>${_text('DP1', 'edge')}</row>');
    for (var i = 0; i < XlsxWorksheetRows.maxWorkbookCellSlots ~/ 120; i++) {
      parser.read(row, []);
    }
    expect(() => parser.read(row, []), throwsA(same(tooLarge)));
  });

  test('does not silently drop malformed XML or conflicting positions', () {
    final cases = [
      '<row r="abc"/>',
      '<row r="2"/><row r="1"/>',
      '<row r="4">${_text('A3', 'Wrong row')}</row>',
      '<row>${_text('A1', 'First')}${_text('A1', 'Duplicate')}</row>',
      '<row>${_text('XFE1', 'Impossible address')}</row>',
      '<row><c t="s"><v>1</v></c></row>',
      '<row><c t="b"><v>not a bool</v></c></row>',
      '<row><c></row>',
    ];
    for (final content in cases) {
      expect(
        () => XlsxWorksheetRows().read(_sheet(content), []),
        throwsA(same(invalid)),
      );
    }
    expect(
      () => XlsxWorksheetRows().read(_sheet('', ns: 'urn:unknown'), []),
      throwsA(same(invalid)),
    );
  });

  testWidgets('virtualizes a large sheet instead of building every row', (
    tester,
  ) async {
    final buffer = StringBuffer();
    for (var r = 1; r <= 2000; r++) {
      buffer.write('<row r="$r">${_text('A$r', 'Row $r')}</row>');
    }
    final bytes = _xlsx(buffer.toString());
    await _withSheet(tester, bytes, find.text('Row 1'), () async {
      // The grid is a fixed-extent ListView: a far row must not be built, so a
      // 2000-row sheet stays at one screenful of widgets (host proxy for the
      // 60fps scroll budget) rather than materialising 2000 rows up front.
      expect(find.text('Row 2000'), findsNothing);
      expect(find.text('Row 1'), findsOneWidget);
    });
  });

  testWidgets('filter and cell selection retain the original row address', (
    tester,
  ) async {
    final bytes = _xlsx(
      '<row r="1">${_text('A1', 'Workshop')}</row>'
      '<row r="2">${_text('A2', 'Other')}</row>'
      '<row r="5">${_text('B5', 'Cobalt hinge')}</row>',
    );
    await _withSheet(tester, bytes, find.text('Cobalt hinge'), () async {
      await tester.enterText(find.byType(TextField), 'cobalt');
      await tester.pump();
      expect(find.text('Other'), findsNothing);
      expect(find.text('5'), findsOneWidget);
      await tester.tap(find.text('Cobalt hinge'));
      await tester.pump();
      expect(find.text('R5C2: Cobalt hinge'), findsOneWidget);
    });
  });

  testWidgets('invalid range shows recovery, not a misleading partial grid', (
    tester,
  ) async {
    final bytes = _xlsx(
      '<row r="1">${_text('A1', 'First row')}</row>'
      '<row r="10001">${_text('A10001', 'Hidden item')}</row>',
    );
    await _withSheet(tester, bytes, find.text(tooLarge.message), () async {
      expect(find.text('First row'), findsNothing);
      expect(find.byType(TextField), findsNothing);
    });
  });
}
