import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/core/platform/file_exclusion_filter.dart';
import 'package:makaw/core/theme/makaw_theme.dart';
import 'package:makaw/features/documents/data/services/document_service.dart';
import 'package:makaw/features/documents/data/services/file_action_service.dart';
import 'package:makaw/features/documents/data/services/makaw_trash_service.dart';
import 'package:makaw/features/documents/domain/file_action_contract.dart';
import 'package:makaw/features/documents/presentation/pages/trash_page.dart';
import 'package:makaw/features/media/data/services/video_player_service.dart';
import 'package:makaw/features/music/data/services/music_player_service.dart';
import 'package:makaw/features/portal/presentation/pages/universal_search_palette.dart';
import 'package:path/path.dart' as p;

Future<void> pumpRealIo(
  WidgetTester tester, {
  Finder? untilFound,
  int maxRounds = 30,
}) async {
  for (var i = 0; i < maxRounds; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
    await tester.pump(const Duration(milliseconds: 30));
    if (untilFound != null && untilFound.evaluate().isNotEmpty) {
      return;
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('FA1 & FA2 — Unified File Actions & Recoverable Trash', () {
    test('FileExclusionFilter isolates .makaw_trash alongside private downloads', () {
      expect(
        FileExclusionFilter.isTrashManagedPath('/storage/emulated/0/.makaw_trash/items/demo.mp4'),
        isTrue,
      );
      expect(
        FileExclusionFilter.shouldExclude('/storage/emulated/0/.makaw_trash/items/demo.mp4'),
        isTrue,
      );
      expect(
        FileExclusionFilter.isTrashManagedPath('/storage/emulated/0/Download/demo.mp4'),
        isFalse,
      );
    });

    test('MakawTrashService moves to trash with .nomedia, restores with collision safety, and empties', () async {
      final root = Directory.systemTemp.createTempSync('makaw_fa2_trash_');
      addTearDown(() {
        if (root.existsSync()) root.deleteSync(recursive: true);
      });

      final workDir = Directory(p.join(root.path, 'work'))..createSync();
      final trashDir = Directory(p.join(root.path, 'trash_store'));
      final service = MakawTrashService(trashRootOverride: trashDir.path);

      final docFile = File(p.join(workDir.path, 'notes.txt'))..writeAsStringSync('Original draft bytes');
      final subFolder = Directory(p.join(workDir.path, 'project'))..createSync();
      File(p.join(subFolder.path, 'main.dart')).writeAsStringSync('void main() {}');

      // Refuses private downloads path safely.
      final privateRes = await service.moveToTrash([
        '/storage/emulated/0/Download/.makaw_private_downloads/secret.mp4',
      ]);
      expect(privateRes.hasFailures, isTrue);
      expect(privateRes.succeeded, 0);

      // Moves file & folder to recoverable Trash.
      final moveRes = await service.moveToTrash(
        [docFile.path, subFolder.path],
        originWorkspace: 'files',
      );
      expect(moveRes.succeeded, 2);
      expect(moveRes.hasFailures, isFalse);
      expect(docFile.existsSync(), isFalse);
      expect(subFolder.existsSync(), isFalse);
      expect(File(p.join(trashDir.path, '.nomedia')).existsSync(), isTrue);

      final listed = await service.listTrash();
      expect(listed.length, 2);

      // Recreate conflicting file at original path -> restore must NOT clobber it!
      File(docFile.path).writeAsStringSync('New replacement content');
      final fileRec = listed.firstWhere((e) => e.displayName == 'notes.txt');
      final restoreRes = await service.restoreFromTrash([fileRec.id]);
      expect(restoreRes.succeeded, 1);
      final restoredPath = restoreRes.results.single.destinationPath!;
      expect(restoredPath, isNot(docFile.path));
      expect(File(restoredPath).readAsStringSync(), 'Original draft bytes');
      expect(File(docFile.path).readAsStringSync(), 'New replacement content');

      // Delete remaining folder permanently via emptyTrash.
      final remaining = await service.listTrash();
      expect(remaining.length, 1);
      final emptyRes = await service.emptyTrash();
      expect(emptyRes.succeeded, 1);
      expect(await service.listTrash(), isEmpty);
    });

    test('FileActionService handles collision-safe copy, move, cycle guard & delete modes', () async {
      final root = Directory.systemTemp.createTempSync('makaw_fa1_actions_');
      addTearDown(() {
        if (root.existsSync()) root.deleteSync(recursive: true);
      });

      final srcDir = Directory(p.join(root.path, 'src'))..createSync();
      final destDir = Directory(p.join(root.path, 'dest'))..createSync();
      final childDest = Directory(p.join(srcDir.path, 'nested'))..createSync();
      final trashSvc = MakawTrashService(trashRootOverride: p.join(root.path, '.trash'));

      final alpha = File(p.join(srcDir.path, 'report.pdf'))..writeAsStringSync('PDF v1');
      File(p.join(destDir.path, 'report.pdf')).writeAsStringSync('Existing report');

      // Copy resolves collision to report (1).pdf without overwriting destination.
      final copyRes = await FileActionService.copyItems([alpha.path], destDir.path);
      expect(copyRes.succeeded, 1);
      expect(alpha.existsSync(), isTrue);
      expect(File(p.join(destDir.path, 'report.pdf')).readAsStringSync(), 'Existing report');
      final copiedPath = copyRes.results.single.destinationPath!;
      expect(p.basename(copiedPath), 'report (1).pdf');
      expect(File(copiedPath).readAsStringSync(), 'PDF v1');

      // Rejects copying or moving a folder into itself / child.
      final cycleRes = await FileActionService.moveItems([srcDir.path], childDest.path);
      expect(cycleRes.hasFailures, isTrue);

      // Same-parent move marks item skipped cleanly without duplicating.
      final sameDirRes = await FileActionService.moveItems([alpha.path], srcDir.path);
      expect(sameDirRes.skipped, 1);
      expect(sameDirRes.hasFailures, isFalse);

      // Recoverable Trash delete vs explicit permanent delete.
      final trashDelete = await FileActionService.deleteItems(
        [copiedPath],
        permanent: false,
        trashService: trashSvc,
      );
      expect(trashDelete.action, FileActionKind.moveToTrash);
      expect(trashDelete.succeeded, 1);
      expect(File(copiedPath).existsSync(), isFalse);
      expect((await trashSvc.listTrash()).length, 1);

      final permDelete = await FileActionService.deleteItems(
        [alpha.path],
        permanent: true,
        trashService: trashSvc,
      );
      expect(permDelete.action, FileActionKind.deletePermanently);
      expect(permDelete.succeeded, 1);
      expect(alpha.existsSync(), isFalse);
    });

    testWidgets('TrashPage renders & restores trashed items cleanly in 360x640 portrait and 780x360 landscape', (tester) async {
      final root = Directory.systemTemp.createTempSync('makaw_trash_ui_');
      addTearDown(() {
        if (root.existsSync()) root.deleteSync(recursive: true);
      });

      final work = Directory(p.join(root.path, 'docs'))..createSync();
      final sample = File(p.join(work.path, 'invoice.pdf'))..writeAsStringSync('PDF bytes');
      final trashSvc = MakawTrashService(trashRootOverride: p.join(root.path, 'trash'));
      await tester.runAsync(() => trashSvc.moveToTrash([sample.path], originWorkspace: 'files'));

      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      var changeCount = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: MakawTheme.materialDarkTheme,
          home: TrashPage(
            trashService: trashSvc,
            onChanged: () => changeCount++,
          ),
        ),
      );
      await pumpRealIo(tester, untilFound: find.text('invoice.pdf'));

      expect(find.text('invoice.pdf'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Tap Restore -> file returns to disk and Trash becomes empty.
      await tester.tap(find.byTooltip('Restore'));
      await pumpRealIo(tester, untilFound: find.text('Trash is empty'));

      expect(changeCount, 1);
      expect(sample.existsSync(), isTrue);
      expect(find.text('Trash is empty'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Rotate to 780x360 landscape -> empty state also has zero overflow.
      tester.view.physicalSize = const Size(780, 360);
      await tester.pump(const Duration(milliseconds: 50));
      expect(tester.takeException(), isNull);
    });
  });

  group('HM3 — Local Indexed Universal Search & Privacy Filters', () {
    testWidgets('searches Tools, Music, Video, Docs, History & Files cleanly while excluding .env/.makaw_trash with zero implicit web requests', (tester) async {
      final root = Directory.systemTemp.createTempSync('makaw_hm3_search_');
      addTearDown(() {
        if (root.existsSync()) root.deleteSync(recursive: true);
      });

      File(p.join(root.path, 'flutter_architecture_notes.txt'))
          .writeAsStringSync('architecture notes');
      File(p.join(root.path, '.env')).writeAsStringSync('API_KEY=secret');
      final hiddenTrash = Directory(p.join(root.path, '.makaw_trash'))..createSync();
      File(p.join(hiddenTrash.path, 'flutter_trashed.txt')).writeAsStringSync('hidden');
      final hiddenPriv = Directory(p.join(root.path, '.makaw_private_downloads'))..createSync();
      File(p.join(hiddenPriv.path, 'flutter_private.mp4')).writeAsStringSync('hidden');

      final webQueries = <String>[];
      final openedFiles = <String>[];
      final openedUrls = <String>[];

      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: MakawTheme.materialLightTheme,
          home: UniversalSearchPalette(
            scanRootsOverride: [root.path],
            songs: [
              SongInfo(
                id: 1,
                title: 'Flutter Symphony',
                artist: 'Makaw Ensemble',
                album: 'Studio',
                filePath: '/storage/emulated/0/Music/flutter_symphony.mp3',
              ),
            ],
            videos: [
              VideoFileInfo(
                id: 2,
                filePath: '/storage/emulated/0/Movies/Flutter_Doc.mkv',
                fileName: 'Flutter_Doc.mkv',
                folder: 'Movies',
                fileSize: 4096,
              ),
            ],
            documents: [
              DocumentFileInfo(
                id: 3,
                filePath: '/storage/emulated/0/Documents/Flutter_PRD.pdf',
                fileName: 'Flutter_PRD.pdf',
                folder: 'Documents',
                fileSize: 2048,
                category: 'pdf',
              ),
            ],
            historyEntries: const [
              {'title': 'Flutter Docs', 'url': 'https://docs.flutter.dev'},
            ],
            onOpenTool: (_) {},
            onOpenFile: openedFiles.add,
            onSearchWeb: webQueries.add,
            onOpenUrl: openedUrls.add,
          ),
        ),
      );
      await pumpRealIo(tester, maxRounds: 15);

      expect(tester.takeException(), isNull);

      final verticalScrollable = find.byWidgetPredicate(
        (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
      ).first;

      // Query "flutter": finds Music, Video, Document, safe file, and History,
      // never .makaw_trash / .makaw_private_downloads / .env, and makes zero web queries.
      await tester.enterText(find.byType(TextField), 'flutter');
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.text('Flutter Symphony'), findsOneWidget);
      expect(find.text('Flutter_Doc.mkv'), findsOneWidget);
      expect(find.text('Flutter_PRD.pdf'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('flutter_architecture_notes.txt'),
        120,
        scrollable: verticalScrollable,
      );
      expect(find.text('flutter_architecture_notes.txt'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Flutter Docs'),
        120,
        scrollable: verticalScrollable,
      );
      expect(find.text('Flutter Docs'), findsOneWidget);
      expect(find.text('flutter_trashed.txt'), findsNothing);
      expect(find.text('flutter_private.mp4'), findsNothing);
      expect(webQueries, isEmpty);

      // Verify FileExclusionFilter hides .env from search results too.
      await tester.enterText(find.byType(TextField), '.env');
      await tester.pump(const Duration(milliseconds: 50));
      expect(
        find.descendant(of: verticalScrollable, matching: find.text('.env')),
        findsNothing,
      );

      // Scope filter chip ("History") isolates Browser History results.
      await tester.enterText(find.byType(TextField), 'flutter');
      await tester.pump(const Duration(milliseconds: 50));
      final horizontalScopeScrollable = find.ancestor(
        of: find.byType(ChoiceChip).first,
        matching: find.byType(Scrollable),
      ).first;
      final historyChip = find.widgetWithText(ChoiceChip, 'History');
      await tester.scrollUntilVisible(
        historyChip,
        80,
        scrollable: horizontalScopeScrollable,
      );
      await tester.ensureVisible(historyChip);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(historyChip);
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('Flutter Docs'), findsOneWidget);
      expect(find.text('Flutter_PRD.pdf'), findsNothing);

      // Tap explicit "Search “flutter” on the Web" card -> triggers onSearchWeb once.
      final webCard = find.textContaining('on the Web');
      await tester.scrollUntilVisible(webCard, 120, scrollable: verticalScrollable);
      await tester.ensureVisible(webCard);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(webCard);
      await tester.pump(const Duration(milliseconds: 50));
      expect(webQueries, ['flutter']);

      // Rotate to 780x360 landscape -> zero overflow.
      tester.view.physicalSize = const Size(780, 360);
      await tester.pump(const Duration(milliseconds: 50));
      expect(tester.takeException(), isNull);
    });
  });
}
