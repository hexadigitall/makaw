import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/app/providers/service_providers.dart';
import 'package:makaw/features/documents/data/services/document_ai_transform_service.dart';
import 'package:makaw/features/documents/data/services/document_service.dart';
import 'package:makaw/features/documents/domain/document_creation_policy.dart';
import 'package:makaw/features/documents/presentation/pages/document_page.dart';
import 'package:makaw/features/documents/presentation/pages/jot_note_editor_page.dart';

Widget _folioApp(DocumentService svc) {
  return ProviderScope(
    overrides: [documentServiceProvider.overrideWith((ref) => svc)],
    child: MaterialApp(
      home: DocumentWidget(autoScan: false, openFile: (_) {}),
    ),
  );
}

void main() {
  testWidgets('FAB opens create menu with all Folio entry types', (tester) async {
    final svc = DocumentService();
    svc.seedDocumentsForTest([
      DocumentFileInfo(
        id: 1,
        filePath: '/docs/Alpha.pdf',
        fileName: 'Alpha.pdf',
        folder: '/docs',
        fileSize: 100,
        category: 'pdf',
      ),
    ]);

    await tester.pumpWidget(_folioApp(svc));
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.byKey(const Key('folio-create-fab')), findsOneWidget);
    expect(find.byKey(const Key('folio-create-menu')), findsNothing);

    await tester.tap(find.byKey(const Key('folio-create-fab')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('folio-create-menu')), findsOneWidget);
    for (final key in [
      'folio-create-folder',
      'folio-create-document',
      'folio-create-note',
      'folio-create-text',
      'folio-create-tex',
      'folio-create-slides',
      'folio-create-spreadsheet',
      'folio-create-workbook',
      'folio-create-webPage',
      'folio-create-todoLists',
    ]) {
      expect(find.byKey(Key(key)), findsOneWidget, reason: key);
    }
    expect(find.text('New Folder'), findsWidgets);
    expect(find.text('Todo List'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('create menu Folder opens a name dialog (cancel writes nothing)',
      (tester) async {
    final svc = DocumentService();
    svc.seedDocumentsForTest([
      DocumentFileInfo(
        id: 1,
        filePath: '/docs/Alpha.pdf',
        fileName: 'Alpha.pdf',
        folder: '/docs',
        fileSize: 100,
        category: 'pdf',
      ),
    ]);

    await tester.pumpWidget(_folioApp(svc));
    await tester.pump(const Duration(milliseconds: 50));

    await tester.tap(find.byKey(const Key('folio-create-fab')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('folio-create-folder')));
    await tester.pumpAndSettle();

    expect(find.text('New Folder'), findsWidgets);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Folder name'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('document context sheet exposes Rename', (tester) async {
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final svc = DocumentService();
    svc.seedDocumentsForTest([
      DocumentFileInfo(
        id: 1,
        filePath: '/docs/Alpha.pdf',
        fileName: 'Alpha.pdf',
        folder: '/docs',
        fileSize: 100,
        category: 'pdf',
      ),
    ]);

    await tester.pumpWidget(_folioApp(svc));
    await tester.pump(const Duration(milliseconds: 50));

    await tester.tap(find.byIcon(Icons.more_vert_rounded));
    await tester.pumpAndSettle();
    expect(find.textContaining('Rename'), findsOneWidget);

    await tester.tap(find.textContaining('Rename'));
    await tester.pumpAndSettle();
    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.controller?.text, 'Alpha.pdf');

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('Jot editor edits an existing note file in place', (tester) async {
    final root = Directory.systemTemp.createTempSync('makaw_jot_edit_');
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
    final file = File('${root.path}${Platform.pathSeparator}idea.md')
      ..writeAsStringSync('old body');

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(home: JotNoteEditorPage.existing(file.path)),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const Key('jot-body-field')), 'new body');
    await tester.tap(find.byTooltip('Save note'));
    // Save performs real async file IO, which fake-async pumps cannot drain.
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pumpAndSettle();

    expect(file.readAsStringSync(), 'new body');
    expect(find.byKey(const Key('jot-body-field')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Jot editor creates a new note file on save', (tester) async {
    final root = Directory.systemTemp.createTempSync('makaw_jot_new_');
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

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: JotNoteEditorPage.create(
            kind: FolioCreateKind.note,
            initialDir: root.path,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(
        find.byKey(const Key('jot-title-field')), 'Trip Ideas');
    await tester.enterText(
        find.byKey(const Key('jot-body-field')), 'pack bags');
    await tester.tap(find.byTooltip('Save note'));
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pumpAndSettle();

    final created = File('${root.path}${Platform.pathSeparator}Trip Ideas.md');
    expect(created.existsSync(), isTrue);
    expect(created.readAsStringSync(), contains('pack bags'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('Jot Save As writes a sibling copy and keeps editing',
      (tester) async {
    final root = Directory.systemTemp.createTempSync('makaw_jot_saveas_');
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
    final file = File('${root.path}${Platform.pathSeparator}idea.md')
      ..writeAsStringSync('body text');

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(home: JotNoteEditorPage.existing(file.path)),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('More actions'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save As…'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      ),
      'idea-copy',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Save As'));
    await tester.pumpAndSettle();

    final copy = File('${root.path}${Platform.pathSeparator}idea-copy.md');
    expect(copy.existsSync(), isTrue);
    expect(copy.readAsStringSync(), 'body text');
    expect(file.readAsStringSync(), 'body text');
    // Editor stays open, now on the copy.
    expect(find.byKey(const Key('jot-body-field')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Jot editor offers DOCX/HTML export for markdown notes',
      (tester) async {
    final root = Directory.systemTemp.createTempSync('makaw_jot_export_');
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
    final file = File('${root.path}${Platform.pathSeparator}essay.md')
      ..writeAsStringSync('# Essay\n\nBody.');

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(home: JotNoteEditorPage.existing(file.path)),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('More actions'));
    await tester.pumpAndSettle();
    expect(find.text('Export DOCX…'), findsOneWidget);
    expect(find.text('Export HTML…'), findsOneWidget);

    await tester.tap(find.text('Export DOCX…'));
    await tester.pumpAndSettle();
    expect(find.text('Export DOCX'), findsOneWidget);

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('Jot AI Shorten previews then applies to the whole body',
      (tester) async {
    final root = Directory.systemTemp.createTempSync('makaw_jot_ai_');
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
    final file = File('${root.path}${Platform.pathSeparator}note.md')
      ..writeAsStringSync('# Note\n\none two three four five six');
    String? capturedPrompt;
    final fakeAi = DocumentAiTransformService(
      runner: (prompt) async {
        capturedPrompt = prompt;
        return 'SHORT RESULT';
      },
    );

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: JotNoteEditorPage.existing(file.path, aiService: fakeAi),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('More actions'));
    await tester.pumpAndSettle();
    expect(find.text('AI: Shorten'), findsOneWidget);

    await tester.tap(find.text('AI: Shorten'));
    await tester.pumpAndSettle();

    expect(capturedPrompt, contains('one two three four five six'));
    expect(find.text('SHORT RESULT'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, 'Apply'));
    await tester.pumpAndSettle();

    final body = tester
        .widget<TextField>(find.byKey(const Key('jot-body-field')))
        .controller!
        .text;
    expect(body, 'SHORT RESULT');
    expect(tester.takeException(), isNull);
  });
}
