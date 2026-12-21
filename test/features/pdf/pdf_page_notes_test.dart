import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/core/ui/makaw_toast.dart';
import 'package:makaw/features/pdf/data/pdf_page_notes.dart';
import 'package:makaw/features/pdf/presentation/pages/pdf_viewer_page.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

PdfPageNote _note(int page, String text) => PdfPageNote(
      page: page,
      text: text,
      updatedAt: DateTime.utc(2026, 12, 21, 10, page),
    );

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  tearDown(() {
    MakawToast.dismiss();
  });

  group('PdfPageNote codec', () {
    test('round-trips notes sorted by page and drops empty or invalid entries', () {
      final encoded = PdfPageNotesService.encode({
        3: _note(3, '  Third page note  '),
        1: _note(1, 'First'),
        0: _note(0, 'Invalid page zero'),
        2: _note(2, '   '),
      });
      final decoded = PdfPageNotesService.decode(encoded);

      expect(decoded.keys.toList()..sort(), [1, 3]);
      expect(decoded[1]!.text, 'First');
      expect(decoded[3]!.text, 'Third page note');
      expect(decoded[3]!.updatedAt, DateTime.utc(2026, 12, 21, 10, 3));
    });

    test('ignores malformed persisted payloads', () {
      expect(PdfPageNotesService.decode(null), isEmpty);
      expect(PdfPageNotesService.decode(''), isEmpty);
      expect(PdfPageNotesService.decode('not-json'), isEmpty);
      expect(PdfPageNotesService.decode('[1,2,3]'), isEmpty);
      expect(
        PdfPageNotesService.decode(
          jsonEncode({
            'x': {'text': 'bad page'},
            '0': {'text': 'zero'},
            '2': {'text': 42},
            '4': {'text': 'ok', 'updatedAt': 'not-a-date'},
          }),
        ).keys.toList(),
        [4],
      );
    });
  });

  group('PdfPageNotesService persistence', () {
    test('saves and loads notes per document', () async {
      const a = r'D:\docs\Alpha.pdf';
      const b = r'D:\docs\Beta.pdf';
      await PdfPageNotesService.save(a, {
        2: _note(2, 'Alpha page 2'),
        1: _note(1, 'Alpha page 1'),
      });
      await PdfPageNotesService.save(b, {5: _note(5, 'Beta page 5')});

      final loadedA = await PdfPageNotesService.load(a);
      final loadedB = await PdfPageNotesService.load(b);
      expect(loadedA.map((k, v) => MapEntry(k, v.text)), {
        1: 'Alpha page 1',
        2: 'Alpha page 2',
      });
      expect(loadedB.map((k, v) => MapEntry(k, v.text)), {5: 'Beta page 5'});
    });

    test('removing every note clears the stored key', () async {
      const path = '/storage/emulated/0/Download/Doc.pdf';
      await PdfPageNotesService.save(path, {1: _note(1, 'Only note')});
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(PdfPageNotesService.storageKey(path)), isNotNull);

      await PdfPageNotesService.save(path, {});
      expect(prefs.getString(PdfPageNotesService.storageKey(path)), isNull);
      expect(await PdfPageNotesService.load(path), isEmpty);
    });

    test('rotation persists modulo 4 and clears at zero', () async {
      const path = '/storage/emulated/0/Download/Rotate.pdf';
      expect(await PdfPageNotesService.loadRotation(path), 0);

      await PdfPageNotesService.saveRotation(path, 1);
      expect(await PdfPageNotesService.loadRotation(path), 1);
      await PdfPageNotesService.saveRotation(path, 2);
      expect(await PdfPageNotesService.loadRotation(path), 2);
      await PdfPageNotesService.saveRotation(path, 5);
      expect(await PdfPageNotesService.loadRotation(path), 1);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getInt(PdfPageNotesService.rotationStorageKey(path)), 1);

      await PdfPageNotesService.saveRotation(path, 4);
      expect(await PdfPageNotesService.loadRotation(path), 0);
      expect(prefs.getInt(PdfPageNotesService.rotationStorageKey(path)), isNull);
    });

    test('storage keys are deterministic and distinct from rotation keys', () {
      const path = '/storage/emulated/0/Download/Sample.pdf';
      expect(
        PdfPageNotesService.storageKey(path),
        PdfPageNotesService.storageKey(path),
      );
      expect(
        PdfPageNotesService.storageKey(path),
        isNot(PdfPageNotesService.storageKey('/storage/emulated/0/Download/Other.pdf')),
      );
      expect(
        PdfPageNotesService.storageKey(path),
        isNot(PdfPageNotesService.rotationStorageKey(path)),
      );
    });
  });

  group('Pdf notes Markdown export', () {
    test('formats heading and pages in ascending order', () {
      final md = PdfPageNotesService.buildMarkdownExport(
        title: 'Quarterly Report',
        notes: {
          4: _note(4, 'Fourth note'),
          1: _note(1, 'Opening note'),
        },
      );
      expect(
        md,
        '# Notes for Quarterly Report\n'
        '\n'
        '## Page 1\n'
        'Opening note\n'
        '\n'
        '## Page 4\n'
        'Fourth note\n'
        '\n',
      );
    });

    test('falls back to a default heading when title is blank', () {
      final md = PdfPageNotesService.buildMarkdownExport(
        title: '   ',
        notes: {2: _note(2, 'Only note')},
      );
      expect(md, startsWith('# Notes for Untitled PDF\n'));
    });

    test('sanitizes export file names', () {
      expect(
        PdfPageNotesService.exportFileName(r'C:\docs\My Report.pdf'),
        'My Report-notes.md',
      );
      expect(
        PdfPageNotesService.exportFileName('/storage/emulated/0/Download/a:b*c?.pdf'),
        'a_b_c_-notes.md',
      );
      expect(PdfPageNotesService.exportFileName('   '), 'document-notes.md');
    });

    test('writes UTF-8 markdown to the target directory', () async {
      final dir = Directory.systemTemp.createTempSync('pdf_notes_export_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final source = p.join(dir.path, 'Lecture Notes.pdf');
      final file = await PdfPageNotesService.exportMarkdown(
        filePath: source,
        title: 'Lecture Notes',
        notes: {2: _note(2, 'Café — key point')},
        directory: p.join(dir.path, 'out'),
      );
      expect(p.basename(file.path), 'Lecture Notes-notes.md');
      expect(await file.exists(), isTrue);
      final text = await file.readAsString(encoding: utf8);
      expect(text, contains('# Notes for Lecture Notes'));
      expect(text, contains('## Page 2'));
      expect(text, contains('Café — key point'));
    });
  });

  group('MakawPdfViewerPage sticky notes and rotation', () {
    Future<File> pumpViewer(
      WidgetTester tester, {
      String name = 'sample.pdf',
      String title = 'Sample Report',
      bool temporary = false,
    }) async {
      final dir = Directory.systemTemp.createTempSync('pdf_notes_viewer_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final pdfFile = File(p.join(dir.path, name))
        ..writeAsStringSync('%PDF-1.4\n%%EOF\n');
      await tester.pumpWidget(
        MaterialApp(
          home: MakawPdfViewerPage(
            filePath: pdfFile.path,
            title: title,
            temporary: temporary,
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      return pdfFile;
    }

    Future<void> openMenu(WidgetTester tester) async {
      await tester.tap(find.byIcon(Icons.more_vert_rounded));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }

    Future<void> finishTest(WidgetTester tester, ErrorWidgetBuilder prev) async {
      MakawToast.dismiss();
      ErrorWidget.builder = prev;
      await tester.pump(const Duration(milliseconds: 300));
    }

    testWidgets('adds, edits, and deletes a sticky note for the current page',
        (tester) async {
      final prevErrorBuilder = ErrorWidget.builder;
      try {
        final pdfFile = await pumpViewer(tester);
        final key = PdfPageNotesService.storageKey(pdfFile.path);
        final prefs = await SharedPreferences.getInstance();

        await tester.tap(find.byIcon(Icons.sticky_note_2_outlined));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text('Page 1 note'), findsOneWidget);

        await tester.enterText(
          find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField)),
          'Key finding',
        );
        await tester.tap(find.text('Save'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        final saved = PdfPageNotesService.decode(prefs.getString(key));
        expect(saved[1]?.text, 'Key finding');
        expect(find.byIcon(Icons.sticky_note_2_rounded), findsWidgets);

        // Reopen: prefilled with the saved note, then edit it.
        await tester.tap(find.byIcon(Icons.sticky_note_2_rounded).first);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text('Page 1 note'), findsOneWidget);
        expect(
          tester
              .widget<TextField>(
                find.descendant(
                  of: find.byType(AlertDialog),
                  matching: find.byType(TextField),
                ),
              )
              .controller!
              .text,
          'Key finding',
        );
        await tester.enterText(
          find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField)),
          'Updated finding',
        );
        await tester.tap(find.text('Save'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(
          PdfPageNotesService.decode(prefs.getString(key))[1]?.text,
          'Updated finding',
        );

        // Delete through the editor.
        await tester.tap(find.byIcon(Icons.sticky_note_2_rounded).first);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(find.text('Delete'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(prefs.getString(key), isNull);
        expect(find.byIcon(Icons.sticky_note_2_outlined), findsOneWidget);
      } finally {
        await finishTest(tester, prevErrorBuilder);
      }
    });

    testWidgets('menu shows page notes sheet with saved notes', (tester) async {
      final prevErrorBuilder = ErrorWidget.builder;
      try {
        final dir = Directory.systemTemp.createTempSync('pdf_notes_menu_');
        addTearDown(() => dir.deleteSync(recursive: true));
        final pdfFile = File(p.join(dir.path, 'sample.pdf'))
          ..writeAsStringSync('%PDF-1.4\n%%EOF\n');
        await PdfPageNotesService.save(pdfFile.path, {2: _note(2, 'Remember this')});

        await tester.pumpWidget(
          MaterialApp(
            home: MakawPdfViewerPage(filePath: pdfFile.path, title: 'Sample Report'),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        await openMenu(tester);
        expect(find.text('Page Notes (1)'), findsOneWidget);
        expect(find.text('Add Note for Page 1'), findsOneWidget);
        expect(find.text('Export Notes (.md)'), findsOneWidget);
        expect(find.text('Rotate 90°'), findsOneWidget);

        await tester.tap(find.text('Page Notes (1)'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.text('Page Notes (1)'), findsOneWidget);
        expect(find.text('Page 2'), findsOneWidget);
        expect(find.text('Remember this'), findsOneWidget);
        expect(find.text('Export .md'), findsOneWidget);
        final exportBtn = tester.widget<TextButton>(
          find.ancestor(of: find.text('Export .md'), matching: find.byType(TextButton)),
        );
        expect(exportBtn.onPressed, isNotNull);

        // Deleting from the notes sheet updates persistence.
        await tester.tap(find.byIcon(Icons.delete_outline_rounded));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getString(PdfPageNotesService.storageKey(pdfFile.path)), isNull);
        expect(find.text('Page Notes (0)'), findsOneWidget);
      } finally {
        await finishTest(tester, prevErrorBuilder);
      }
    });

    testWidgets('export with no notes informs instead of writing a file',
        (tester) async {
      final prevErrorBuilder = ErrorWidget.builder;
      try {
        await pumpViewer(tester);
        await openMenu(tester);
        await tester.tap(find.text('Export Notes (.md)'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text('No page notes to export'), findsOneWidget);
      } finally {
        await finishTest(tester, prevErrorBuilder);
      }
    });

    testWidgets('rotate 90° cycles the viewer and persists rotation', (tester) async {
      final prevErrorBuilder = ErrorWidget.builder;
      try {
        final pdfFile = await pumpViewer(tester);
        final prefs = await SharedPreferences.getInstance();
        RotatedBox viewer() =>
            tester.widget<RotatedBox>(find.byKey(const ValueKey('pdf-rotated-viewer')));

        expect(viewer().quarterTurns, 0);
        await openMenu(tester);
        await tester.tap(find.text('Rotate 90°'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(viewer().quarterTurns, 1);
        expect(prefs.getInt(PdfPageNotesService.rotationStorageKey(pdfFile.path)), 1);
        expect(find.text('Rotate 90° (now 90°)'), findsOneWidget);

        await tester.tap(find.text('Rotate 90° (now 90°)'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(viewer().quarterTurns, 2);
        expect(prefs.getInt(PdfPageNotesService.rotationStorageKey(pdfFile.path)), 2);
        expect(find.text('Rotate 90° (now 180°)'), findsOneWidget);
      } finally {
        await finishTest(tester, prevErrorBuilder);
      }
    });

    testWidgets('restores persisted notes and rotation on open', (tester) async {
      final prevErrorBuilder = ErrorWidget.builder;
      try {
        final dir = Directory.systemTemp.createTempSync('pdf_notes_restore_');
        addTearDown(() => dir.deleteSync(recursive: true));
        final pdfFile = File(p.join(dir.path, 'restore.pdf'))
          ..writeAsStringSync('%PDF-1.4\n%%EOF\n');
        await PdfPageNotesService.save(pdfFile.path, {1: _note(1, 'Restored note')});
        await PdfPageNotesService.saveRotation(pdfFile.path, 1);

        await tester.pumpWidget(
          MaterialApp(
            home: MakawPdfViewerPage(filePath: pdfFile.path, title: 'Restore'),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        final rotated = tester.widget<RotatedBox>(
          find.byKey(const ValueKey('pdf-rotated-viewer')),
        );
        expect(rotated.quarterTurns, 1);
        expect(find.byIcon(Icons.sticky_note_2_rounded), findsWidgets);
      } finally {
        await finishTest(tester, prevErrorBuilder);
      }
    });

    testWidgets('temporary documents keep notes in memory only', (tester) async {
      final prevErrorBuilder = ErrorWidget.builder;
      try {
        final pdfFile = await pumpViewer(tester, temporary: true);
        final prefs = await SharedPreferences.getInstance();

        await tester.tap(find.byIcon(Icons.sticky_note_2_outlined));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.enterText(
          find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField)),
          'Borrowed note',
        );
        await tester.tap(find.text('Save'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(prefs.getString(PdfPageNotesService.storageKey(pdfFile.path)), isNull);
        expect(find.byIcon(Icons.sticky_note_2_rounded), findsWidgets);
      } finally {
        await finishTest(tester, prevErrorBuilder);
      }
    });
  });
}
