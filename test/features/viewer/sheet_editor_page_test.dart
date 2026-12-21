import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/features/viewer/presentation/pages/sheet_editor_page.dart';

String _lines(List<String> lines) {
  final b = StringBuffer();
  for (final line in lines) {
    b.writeln(line);
  }
  return b.toString();
}

void _resilientCleanup(Directory root) {
  addTearDown(() {
    for (var attempt = 0; attempt < 5; attempt++) {
      try {
        if (root.existsSync()) root.deleteSync(recursive: true);
        break;
      } catch (_) {
        sleep(const Duration(milliseconds: 100));
      }
    }
  });
}

Future<File> _seedSheet(String name, List<String> lines) async {
  final root = Directory.systemTemp.createTempSync('makaw_sheetedit_');
  _resilientCleanup(root);
  final file = File('${root.path}${Platform.pathSeparator}$name')
    ..writeAsStringSync(_lines(lines));
  return file;
}

Widget _app(File file) => MaterialApp(
      home: SheetEditorPage(filePath: file.path),
    );

void main() {
  testWidgets('edits a cell and saves the sheet back to disk', (tester) async {
    final file = await _seedSheet('budget.csv', ['a,b', '1,2']);

    await tester.pumpWidget(_app(file));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('sheet-cell-0-1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('sheet-cell-edit')), findsOneWidget);

    await tester.enterText(find.byKey(const Key('sheet-cell-edit')), 'X');
    await tester.tap(find.byTooltip('Save sheet'));
    await tester.pumpAndSettle();

    expect(file.readAsStringSync(), _lines(['a,X', '1,2']));
    expect(tester.takeException(), isNull);
  });

  testWidgets('Save As writes a sibling copy and keeps editing', (tester) async {
    final file = await _seedSheet('budget.csv', ['a,b', '1,2']);

    await tester.pumpWidget(_app(file));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('More actions'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save As…'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'Copy');
    await tester.tap(find.widgetWithText(FilledButton, 'Save As'));
    await tester.pumpAndSettle();

    final copy = File('${file.parent.path}${Platform.pathSeparator}Copy.csv');
    expect(copy.existsSync(), isTrue);
    expect(copy.readAsStringSync(), _lines(['a,b', '1,2']));
    expect(file.readAsStringSync(), _lines(['a,b', '1,2']));
    // Editor stays open on the new path.
    expect(find.byTooltip('Save sheet'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Add row appends an editable empty row', (tester) async {
    final file = await _seedSheet('budget.csv', ['a,b', '1,2']);

    await tester.pumpWidget(_app(file));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Add row'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Save sheet'));
    await tester.pumpAndSettle();

    expect(file.readAsStringSync(), _lines(['a,b', '1,2', ',']));
    expect(tester.takeException(), isNull);
  });

  testWidgets('row menu deletes a row', (tester) async {
    final file = await _seedSheet('budget.csv', ['a,b', '1,2', '3,4']);

    await tester.pumpWidget(_app(file));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('sheet-rowidx-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete row'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Save sheet'));
    await tester.pumpAndSettle();

    expect(file.readAsStringSync(), _lines(['a,b', '3,4']));
    expect(tester.takeException(), isNull);
  });

  testWidgets('TSV sheets keep tab delimiters on save', (tester) async {
    final tab = String.fromCharCode(9);
    final root = Directory.systemTemp.createTempSync('makaw_sheetedit_');
    _resilientCleanup(root);
    final file = File('${root.path}${Platform.pathSeparator}data.tsv')
      ..writeAsStringSync('a${tab}b${String.fromCharCode(10)}1${tab}2${String.fromCharCode(10)}');

    await tester.pumpWidget(_app(file));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('sheet-cell-1-0')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('sheet-cell-edit')), '9');
    await tester.tap(find.byTooltip('Save sheet'));
    await tester.pumpAndSettle();

    expect(
      file.readAsStringSync(),
      'a${tab}b${String.fromCharCode(10)}9${tab}2${String.fromCharCode(10)}',
    );
    expect(tester.takeException(), isNull);
  });
}
