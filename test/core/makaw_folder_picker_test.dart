import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/core/platform/file_exclusion_filter.dart';
import 'package:makaw/core/ui/makaw_folder_picker.dart';
import 'package:path/path.dart' as p;

void main() {
  group('FS0 MakawFolderPicker direct filesystem browser', () {
    late Directory sandbox;
    late Directory subProject;

    setUp(() {
      sandbox = Directory.systemTemp.createTempSync('makaw_fs0_');
      subProject = Directory(p.join(sandbox.path, 'Download'))..createSync();
      File(p.join(subProject.path, 'README.md')).writeAsStringSync('# demo');
      Directory(
        p.join(sandbox.path, FileExclusionFilter.privateDownloadsDirName),
      ).createSync();
    });

    tearDown(() {
      if (sandbox.existsSync()) {
        sandbox.deleteSync(recursive: true);
      }
    });

    testWidgets('browses into folder, excludes private downloads dir, creates new folder, and returns selected path', (tester) async {
      String? picked;

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () async {
                    picked = await MakawFolderPicker.pickDirectory(
                      context,
                      title: 'Open Folder in Code Studio',
                      initialPath: sandbox.path,
                      forceInAppPicker: true,
                    );
                  },
                  child: const Text('Pick'),
                ),
              ),
            ),
          ),
        ),
      );

      Future<void> flushFs() async {
        for (var i = 0; i < 15; i++) {
          await tester.pump(const Duration(milliseconds: 50));
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 25)),
          );
          if (find.byType(CircularProgressIndicator).evaluate().isEmpty && i >= 6) {
            break;
          }
        }
        await tester.pumpAndSettle();
      }

      await tester.tap(find.text('Pick'));
      await flushFs();

      // Shows the Download folder and hides .makaw_private_downloads.
      expect(find.text('Open Folder in Code Studio'), findsOneWidget);
      expect(find.text('Download'), findsOneWidget);
      expect(find.text(FileExclusionFilter.privateDownloadsDirName), findsNothing);

      // Even with "Show hidden folders" toggled on, .makaw_private_downloads stays hidden.
      await tester.tap(find.byTooltip('Show hidden folders'));
      await flushFs();
      expect(find.text(FileExclusionFilter.privateDownloadsDirName), findsNothing);

      // Navigate into Download (which Android SAF blocks with "Can't use this folder").
      await tester.tap(find.text('Download'));
      await flushFs();
      expect(find.text('README.md'), findsOneWidget);

      // Create a new folder directly inside Download via CRUD action.
      await tester.tap(find.byTooltip('New Folder'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'my_studio_app');
      await tester.tap(find.text('Create'));
      await flushFs();

      final expectedDir = p.join(subProject.path, 'my_studio_app');
      expect(Directory(expectedDir).existsSync(), isTrue);

      // Confirm selection returns the exact newly created folder path.
      await tester.tap(find.text('Use This Folder'));
      await tester.pumpAndSettle();
      expect(picked, expectedDir);
    });

    test('no production file outside makaw_folder_picker.dart calls FilePicker.getDirectoryPath directly', () {
      final libDir = Directory('lib');
      final offenders = <String>[];
      for (final entity in libDir.listSync(recursive: true)) {
        if (entity is! File || !entity.path.endsWith('.dart')) continue;
        final normalized = entity.path.replaceAll('\\', '/');
        if (normalized.endsWith('lib/core/ui/makaw_folder_picker.dart')) {
          continue;
        }
        final content = entity.readAsStringSync();
        if (content.contains('getDirectoryPath')) {
          offenders.add(normalized);
        }
      }
      expect(offenders, isEmpty);
    });
  });
}
