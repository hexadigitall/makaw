import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/app/providers/service_providers.dart';
import 'package:makaw/core/brand/makaw_brand.dart';
import 'package:makaw/features/documents/data/services/document_service.dart';
import 'package:makaw/features/documents/data/services/file_action_service.dart';
import 'package:makaw/features/documents/domain/file_action_contract.dart';
import 'package:makaw/features/documents/presentation/pages/document_page.dart';

void main() {
  group('FileActionService.duplicateItems (FOLIOUX)', () {
    late Directory root;

    setUp(() {
      root = Directory.systemTemp.createTempSync('makaw_folio_ux_');
    });

    tearDown(() {
      if (root.existsSync()) root.deleteSync(recursive: true);
    });

    test('duplicates a file in place with collision-safe names', () async {
      final source = File('${root.path}${Platform.pathSeparator}report.txt')
        ..writeAsStringSync('hello');
      final first = await FileActionService.duplicateItems([source.path]);
      expect(first.action, FileActionKind.duplicate);
      expect(first.succeeded, 1);
      final copy1 = first.results.single.destinationPath!;
      expect(copy1.endsWith('report (1).txt'), isTrue);
      expect(File(copy1).readAsStringSync(), 'hello');
      expect(source.readAsStringSync(), 'hello');

      final second = await FileActionService.duplicateItems([source.path]);
      final copy2 = second.results.single.destinationPath!;
      expect(copy2.endsWith('report (2).txt'), isTrue);
      expect(File(copy2).existsSync(), isTrue);
    });

    test('duplicates a folder recursively beside the original', () async {
      final dir = Directory('${root.path}${Platform.pathSeparator}Notes')
        ..createSync();
      File('${dir.path}${Platform.pathSeparator}inner.txt')
          .writeAsStringSync('nested');
      final res = await FileActionService.duplicateItems([dir.path]);
      expect(res.succeeded, 1);
      final dest = res.results.single.destinationPath!;
      expect(dest.endsWith('Notes (1)'), isTrue);
      expect(
        File('$dest${Platform.pathSeparator}inner.txt').readAsStringSync(),
        'nested',
      );
    });

    test('reports missing sources without throwing', () async {
      final res = await FileActionService.duplicateItems(
        ['${root.path}${Platform.pathSeparator}missing.pdf'],
      );
      expect(res.failed, 1);
      expect(res.results.single.success, isFalse);
    });
  });

  group('Folio (Documents) UX', () {
    testWidgets('sort direction toggle reverses document order', (tester) async {
      final svc = DocumentService();
      svc.seedDocumentsForTest([
        DocumentFileInfo(id: 1, filePath: '/docs/Beta.pdf', fileName: 'Beta.pdf', folder: '/docs', fileSize: 100, category: 'pdf'),
        DocumentFileInfo(id: 2, filePath: '/docs/Alpha.pdf', fileName: 'Alpha.pdf', folder: '/docs', fileSize: 200, category: 'pdf'),
        DocumentFileInfo(id: 3, filePath: '/docs/Gamma.pdf', fileName: 'Gamma.pdf', folder: '/docs', fileSize: 300, category: 'pdf'),
      ]);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [documentServiceProvider.overrideWith((ref) => svc)],
          child: MaterialApp(
            home: DocumentWidget(autoScan: false, openFile: (_) {}),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 50));

      // Choose Name sort (default ascending).
      await tester.tap(find.text('Recent'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Name (0-9, A-Z)'));
      await tester.pumpAndSettle();

      double top(String name) => tester.getTopLeft(find.text(name)).dy;
      expect(top('Alpha.pdf'), lessThan(top('Beta.pdf')));
      expect(top('Beta.pdf'), lessThan(top('Gamma.pdf')));

      // Reverse direction.
      await tester.tap(find.byTooltip('Sort Descending'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Sort Ascending'), findsOneWidget);
      expect(top('Gamma.pdf'), lessThan(top('Beta.pdf')));
      expect(top('Beta.pdf'), lessThan(top('Alpha.pdf')));
      expect(tester.takeException(), isNull);
    });

    testWidgets('folder breadcrumb returns to the Folio library', (tester) async {
      final svc = DocumentService();
      svc.seedDocumentsForTest([
        DocumentFileInfo(id: 1, filePath: '/storage/Download/Alpha.pdf', fileName: 'Alpha.pdf', folder: '/storage/Download', fileSize: 100, category: 'pdf'),
      ]);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [documentServiceProvider.overrideWith((ref) => svc)],
          child: MaterialApp(
            home: DocumentWidget(autoScan: false, openFile: (_) {}),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 50));

      await tester.scrollUntilVisible(
        find.text('Folders'),
        120,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('Folders'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Download'));
      await tester.pumpAndSettle();

      // Breadcrumb shows the Folio crumb and the current folder.
      expect(find.text(MakawBrand.documents), findsOneWidget);
      expect(find.byIcon(Icons.home_rounded), findsOneWidget);

      await tester.tap(find.text(MakawBrand.documents));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.home_rounded), findsNothing);
      expect(find.text('Download'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('multi-select bar exposes Duplicate action', (tester) async {
      final root = Directory.systemTemp.createTempSync('makaw_folio_ui_');
      addTearDown(() {
        if (root.existsSync()) root.deleteSync(recursive: true);
      });
      final file = File('${root.path}${Platform.pathSeparator}Spec_One.pdf')
        ..writeAsStringSync('pdf-bytes');
      final svc = DocumentService();
      svc.seedDocumentsForTest([
        DocumentFileInfo(id: 1, filePath: file.path, fileName: 'Spec_One.pdf', folder: root.path, fileSize: 9, category: 'pdf'),
      ]);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [documentServiceProvider.overrideWith((ref) => svc)],
          child: MaterialApp(
            home: DocumentWidget(autoScan: false, openFile: (_) {}),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 50));

      await tester.longPress(find.text('Spec_One.pdf'));
      await tester.pump();
      // Selection bar is now labeled chips (Delete filled/red at the end).
      expect(find.text('Duplicate'), findsWidgets);
      expect(find.text('Delete'), findsOneWidget);
    });
  });
}
