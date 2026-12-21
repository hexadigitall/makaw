import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/app/providers/service_providers.dart';
import 'package:makaw/features/documents/data/services/document_service.dart';
import 'package:makaw/features/documents/data/services/makaw_trash_service.dart';
import 'package:makaw/features/documents/presentation/pages/document_page.dart';

String _p(Directory dir, String name) =>
    '${dir.path}${Platform.pathSeparator}$name';

void _cleanup(Directory dir) {
  for (var attempt = 0; attempt < 5; attempt++) {
    try {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
      break;
    } catch (_) {
      sleep(const Duration(milliseconds: 100));
    }
  }
}

({Directory root, Directory trashRoot, File a, File b}) _seedFiles() {
  final root = Directory.systemTemp.createTempSync('makaw_sel_');
  final trashRoot = Directory.systemTemp.createTempSync('makaw_sel_trash_');
  final a = File(_p(root, 'a.md'))..writeAsStringSync('# A');
  final b = File(_p(root, 'b.md'))..writeAsStringSync('# B');
  return (root: root, trashRoot: trashRoot, a: a, b: b);
}

DocumentService _seededService(Directory root, List<File> files) {
  final svc = DocumentService();
  var id = 0;
  svc.seedDocumentsForTest([
    for (final f in files)
      DocumentFileInfo(
        id: ++id,
        filePath: f.path,
        fileName: f.uri.pathSegments.last,
        folder: root.path,
        fileSize: f.lengthSync(),
        category: 'text',
      ),
  ]);
  return svc;
}

Widget _app(DocumentService svc, MakawTrashService trash) {
  return ProviderScope(
    overrides: [documentServiceProvider.overrideWith((ref) => svc)],
    child: MaterialApp(
      home: DocumentWidget(
        autoScan: false,
        openFile: (_) {},
        trashService: trash,
      ),
    ),
  );
}

void main() {
  testWidgets('AppBar Select toggle reveals labeled batch actions',
      (tester) async {
    final seed = _seedFiles();
    addTearDown(() {
      _cleanup(seed.root);
      _cleanup(seed.trashRoot);
    });
    final svc = _seededService(seed.root, [seed.a, seed.b]);
    final trash = MakawTrashService(trashRootOverride: seed.trashRoot.path);

    await tester.pumpWidget(_app(svc, trash));
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.byTooltip('Select documents'), findsOneWidget);
    await tester.tap(find.byTooltip('Select documents'));
    await tester.pumpAndSettle();

    expect(find.text('0 selected'), findsOneWidget);
    expect(find.text('Delete'), findsOneWidget);
    expect(find.text('Copy'), findsWidgets);
    expect(find.text('Duplicate'), findsWidgets);
    expect(find.text('Rename'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('batch delete moves to trash; Undo restores both files',
      (tester) async {
    final seed = _seedFiles();
    addTearDown(() {
      _cleanup(seed.root);
      _cleanup(seed.trashRoot);
    });
    final svc = _seededService(seed.root, [seed.a, seed.b]);
    final trash = MakawTrashService(trashRootOverride: seed.trashRoot.path);

    await tester.pumpWidget(_app(svc, trash));
    await tester.pump(const Duration(milliseconds: 50));

    await tester.tap(find.byTooltip('Select documents'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('a.md'));
    await tester.pump();
    await tester.tap(find.text('b.md'));
    await tester.pumpAndSettle();
    expect(find.text('2 selected'), findsOneWidget);

    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Move to Trash'));
    // Trash moves use real async file IO; let it complete in real time.
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 900));
    });
    await tester.pump(const Duration(milliseconds: 600));

    expect(seed.a.existsSync(), isFalse);
    expect(seed.b.existsSync(), isFalse);
    final itemsDir = Directory(_p(seed.trashRoot, 'items'));
    expect(itemsDir.listSync().length, 2);

    var undoFound = false;
    for (var i = 0; i < 10 && !undoFound; i++) {
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 300));
      });
      await tester.pump(const Duration(milliseconds: 300));
      undoFound = find.text('Undo').evaluate().isNotEmpty;
    }
    await tester.pump(const Duration(milliseconds: 300));
    undoFound = find.text('Undo').evaluate().isNotEmpty;
    expect(undoFound, isTrue);
    await tester.tap(find.text('Undo'));
    var restored = false;
    for (var i = 0; i < 10 && !restored; i++) {
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 300));
      });
      await tester.pump(const Duration(milliseconds: 300));
      restored = seed.a.existsSync() && seed.b.existsSync();
    }
    await tester.pumpAndSettle();

    expect(restored, isTrue);
    expect(seed.a.existsSync(), isTrue);
    expect(seed.b.existsSync(), isTrue);
    expect(seed.a.readAsStringSync(), '# A');
    expect(seed.b.readAsStringSync(), '# B');
    expect(tester.takeException(), isNull);
  });

  testWidgets('Rename chip renames the single selection', (tester) async {
    final seed = _seedFiles();
    addTearDown(() {
      _cleanup(seed.root);
      _cleanup(seed.trashRoot);
    });
    final svc = _seededService(seed.root, [seed.a]);
    final trash = MakawTrashService(trashRootOverride: seed.trashRoot.path);

    await tester.pumpWidget(_app(svc, trash));
    await tester.pump(const Duration(milliseconds: 50));

    await tester.tap(find.byTooltip('Select documents'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('a.md'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Rename'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'renamed.md');
    await tester.tap(find.widgetWithText(FilledButton, 'Rename'));
    await tester.pumpAndSettle();

    expect(seed.a.existsSync(), isFalse);
    expect(File(_p(seed.root, 'renamed.md')).existsSync(), isTrue);
    expect(
      File(_p(seed.root, 'renamed.md')).readAsStringSync(),
      '# A',
    );
    expect(tester.takeException(), isNull);
  });

  group('MakawTrashService trashId round-trip', () {
    test('moveToTrash reports ids; restoreFromTrash brings the file back',
        () async {
      final seed = _seedFiles();
      addTearDown(() {
        _cleanup(seed.root);
        _cleanup(seed.trashRoot);
      });
      final trash = MakawTrashService(trashRootOverride: seed.trashRoot.path);

      final moved = await trash.moveToTrash([seed.a.path]);
      expect(moved.succeeded, 1);
      expect(moved.results.single.trashId, isNotNull);
      expect(seed.a.existsSync(), isFalse);

      final restored =
          await trash.restoreFromTrash([moved.results.single.trashId!]);
      expect(restored.succeeded, 1);
      expect(seed.a.existsSync(), isTrue);
      expect(seed.a.readAsStringSync(), '# A');
    });
  });
}
