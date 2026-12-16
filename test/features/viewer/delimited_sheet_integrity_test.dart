import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/features/viewer/presentation/pages/spreadsheet_viewer_page.dart';

Future<void> _withSheet(
  WidgetTester tester,
  String fileName,
  List<int> bytes,
  Future<void> Function() checks,
) async {
  late final Directory directory;
  late final File file;
  await tester.runAsync(() async {
    directory = await Directory.systemTemp.createTemp('makaw_delimited_');
    file = File('${directory.path}/$fileName');
    await file.writeAsBytes(bytes);
  });
  try {
    await tester.pumpWidget(
      MaterialApp(home: SpreadsheetViewerPage(filePath: file.path)),
    );
    for (var attempt = 0; attempt < 50 && find.text('Item').evaluate().isEmpty;
        attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(find.text('Item'), findsOneWidget);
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
  testWidgets('CSV keeps quoted whitespace and embedded line breaks', (
    tester,
  ) async {
    final bytes = utf8.encode(
      'Item,Note\n'
      '"  Alpha  ","Line1\nLine2"\n'
      'Beta,  spaced  \n',
    );
    await _withSheet(tester, 'quoted.csv', bytes, () async {
      // Quoted content is data: surrounding spaces must survive verbatim.
      expect(find.text('  Alpha  '), findsOneWidget);
      expect(find.text('Line1\nLine2'), findsOneWidget);
      // Unquoted padding is trimmed for readability without touching values.
      expect(find.text('spaced'), findsOneWidget);
    });
  });

  testWidgets('TSV preserves quoted tabs and commas as literal content', (
    tester,
  ) async {
    final bytes = utf8.encode(
      'Item\tNote\n'
      'Gamma\t"a,b\tc"\n',
    );
    await _withSheet(tester, 'quoted.tsv', bytes, () async {
      expect(find.text('a,b\tc'), findsOneWidget);
    });
  });
}
