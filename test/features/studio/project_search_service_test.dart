import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/features/studio/data/project_search_service.dart';
import 'package:makaw/features/studio/presentation/widgets/project_search_panel.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory root;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('makaw_project_search_');
  });

  tearDown(() async {
    if (root.existsSync()) await root.delete(recursive: true);
  });

  Future<File> write(String relative, String content) async {
    final file = File(p.join(root.path, relative));
    await file.parent.create(recursive: true);
    await file.writeAsString(content);
    return file;
  }

  Future<File> writeBytes(String relative, List<int> bytes) async {
    final file = File(p.join(root.path, relative));
    await file.parent.create(recursive: true);
    await file.writeAsBytes(bytes);
    return file;
  }

  test('finds literal matches with 1-based line numbers, one hit per line',
      () async {
    await write('lib/main.dart', 'void main() {}\nfinal needle = 1;\nneedle again needle\n');
    await write('lib/util.dart', 'nothing here\nNEEDLE upper\n');

    final result = await ProjectSearchService(root).search('needle');

    expect(result.hits.map((h) => h.locationLabel), [
      'lib/main.dart:2',
      'lib/main.dart:3',
      'lib/util.dart:2',
    ]);
    expect(result.hits.first.previewLine, 'final needle = 1;');
    expect(result.fileCount, 2);
    expect(result.truncated, isFalse);
  });

  test('case-sensitive option distinguishes case', () async {
    await write('a.txt', 'Needle\nneedle\nNEEDLE\n');

    final sensitive =
        await ProjectSearchService(root).search('needle', caseSensitive: true);
    final insensitive =
        await ProjectSearchService(root).search('needle');

    expect(sensitive.hits.map((h) => h.lineNumber), [2]);
    expect(insensitive.hits.map((h) => h.lineNumber), [1, 2, 3]);
  });

  test('excludes credentials, system files, vault/trash stores and binaries',
      () async {
    await write('ok.txt', 'haystack needle\n');
    await write('.env', 'needle secret\n');
    await write('Chrome Passwords.csv', 'needle secret\n');
    await write('desktop.ini', 'needle\n');
    await write('.git/config', 'needle\n');
    await write('node_modules/pkg/index.js', 'needle\n');
    await write('.makaw_private_downloads/hidden.txt', 'needle\n');
    await write('.makaw_trash/items/old.txt', 'needle\n');
    await writeBytes('image.png', [0x89, 0x50, 0x4E, 0x47, 0, 1, 2]);
    await writeBytes('nul.txt', [104, 105, 0, 110, 101, 101, 100, 108, 101]);

    final result = await ProjectSearchService(root).search('needle');

    expect(result.hits.map((h) => h.relativePath), ['ok.txt']);
    expect(result.filesScanned, 1);
    expect(result.filesSkipped, greaterThanOrEqualTo(2));
  });

  test('bounds results by maxMatches and reports truncation', () async {
    final buffer = StringBuffer();
    for (var i = 1; i <= 10; i++) {
      buffer.writeln('needle line $i');
    }
    await write('many.txt', buffer.toString());

    final result = await ProjectSearchService(root)
        .search('needle', maxMatches: 3);

    expect(result.hits.length, 3);
    expect(result.truncated, isTrue);
  });

  test('empty query and missing root scan nothing', () async {
    await write('a.txt', 'needle\n');

    final empty = await ProjectSearchService(root).search('   ');
    final missing = await ProjectSearchService(Directory(p.join(root.path, 'nope')))
        .search('needle');

    expect(empty.hits, isEmpty);
    expect(empty.filesScanned, 0);
    expect(missing.hits, isEmpty);
    expect(missing.filesScanned, 0);
  });

  testWidgets('panel searches, shows hits and opens the matched file',
      (tester) async {
    // Real file I/O must run outside the fake-async test zone.
    await tester.runAsync(() async {
      await write('lib/main.dart', 'final needle = 1;\n');
    });

    File? opened;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ProjectSearchPanel(
            projectDir: root,
            onOpenFile: (file) => opened = file,
          ),
        ),
      ),
    );
    await tester.pump();

    await tester.enterText(
      find.byKey(const Key('projectSearchField')),
      'needle',
    );
    // Fire the 300ms debounce timer, then alternate real-async waits with
    // fake-zone pumps so the scan's I/O futures can complete and rebuild.
    // (No pumpAndSettle: the searching spinner animates indefinitely.)
    await tester.pump(const Duration(milliseconds: 400));
    for (var i = 0; i < 25; i++) {
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pump();
      if (find.text('lib/main.dart (1)').evaluate().isNotEmpty) break;
    }
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('lib/main.dart (1)'), findsOneWidget);
    expect(find.text('1 match in 1 file · 1 scanned'), findsOneWidget);

    await tester.tap(find.byKey(const Key('searchHit:lib/main.dart:1')));
    await tester.pump();

    expect(opened, isNotNull);
    expect(opened!.path, endsWith(p.join('lib', 'main.dart')));
  });
}
