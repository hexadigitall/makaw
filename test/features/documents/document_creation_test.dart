import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/features/documents/data/services/document_creation_service.dart';
import 'package:makaw/features/documents/data/services/document_state_service.dart';
import 'package:makaw/features/documents/data/services/file_action_service.dart';
import 'package:makaw/features/documents/domain/document_creation_policy.dart';
import 'package:makaw/features/documents/domain/file_action_contract.dart';

String _sep(String name) => '${Platform.pathSeparator}$name';

void main() {
  group('sanitizeEntryStem', () {
    test('collapses whitespace and trims', () {
      expect(sanitizeEntryStem('  My   Report  '), 'My Report');
    });

    test('flattens path separators and illegal characters', () {
      final bs = String.fromCharCode(92);
      expect(sanitizeEntryStem('a/b${bs}c:d*e?"f'), 'a b c d e f');
    });

    test('treats control characters as separators', () {
      expect(sanitizeEntryStem('Bad${String.fromCharCode(7)}Name'), 'Bad Name');
    });

    test('strips trailing dots and reports empty results', () {
      expect(sanitizeEntryStem('notes...'), 'notes');
      expect(sanitizeEntryStem('   '), '');
      expect(sanitizeEntryStem('***'), '');
    });

    test('caps stem length at 80 characters', () {
      expect(sanitizeEntryStem('x' * 100).length, 80);
    });
  });

  group('fileNameForCreate', () {
    test('appends the kind extension exactly once', () {
      expect(fileNameForCreate(FolioCreateKind.note, 'Trip Plan'), 'Trip Plan.md');
      expect(fileNameForCreate(FolioCreateKind.note, 'Trip Plan.md'), 'Trip Plan.md');
      expect(fileNameForCreate(FolioCreateKind.spreadsheet, 'Budget'), 'Budget.csv');
      expect(fileNameForCreate(FolioCreateKind.tex, 'Paper'), 'Paper.tex');
    });

    test('falls back to default stems for blank names', () {
      expect(fileNameForCreate(FolioCreateKind.note, ''), 'Untitled Note.md');
      expect(fileNameForCreate(FolioCreateKind.text, '  '), 'Untitled.txt');
      expect(fileNameForCreate(FolioCreateKind.folder, ''), 'New Folder');
    });
  });

  group('sanitizeRenameName', () {
    test('accepts normal names and rejects unusable ones', () {
      expect(sanitizeRenameName('Final Report.pdf'), 'Final Report.pdf');
      expect(sanitizeRenameName('   '), isNull);
      expect(sanitizeRenameName(''), isNull);
    });
  });

  group('templateFor', () {
    test('every text file kind produces non-empty starter content', () {
      for (final kind in FolioCreateKind.values) {
        if (kind.isFolder || kind.isBinaryOffice) {
          expect(templateFor(kind, 'X'), '', reason: '$kind');
        } else {
          expect(templateFor(kind, 'My Title').trim(), isNotEmpty, reason: '$kind');
        }
      }
    });

    test('templates carry recognizable starters', () {
      expect(templateFor(FolioCreateKind.note, 'Ideas'), contains('# Ideas'));
      expect(templateFor(FolioCreateKind.tex, 'Paper'), contains('documentclass{article}'));
      expect(templateFor(FolioCreateKind.tex, 'Paper'), contains('begin{document}'));
      expect(
        templateFor(FolioCreateKind.spreadsheet, 'Budget'),
        startsWith('Name,Value,Notes'),
      );
      final html = templateFor(FolioCreateKind.webPage, 'My Page');
      expect(html, contains('<!DOCTYPE html>'));
      expect(html, contains('<title>My Page</title>'));
    });
  });

  group('DocumentCreationService', () {
    late Directory root;

    setUp(() {
      root = Directory.systemTemp.createTempSync('makaw_create_');
    });

    tearDown(() {
      if (root.existsSync()) root.deleteSync(recursive: true);
    });

    test('creates a note file with template content', () async {
      final res = await DocumentCreationService.createDocument(
        dirPath: root.path,
        kind: FolioCreateKind.note,
        rawName: 'Groceries',
      );
      expect(res.success, isTrue);
      final created = File(res.destinationPath!);
      expect(created.existsSync(), isTrue);
      expect(created.readAsStringSync(), contains('# Groceries'));
      expect(created.lengthSync(), greaterThan(0));
    });

    test('collision-safe: repeats gain numeric suffixes, originals intact', () async {
      final first = await DocumentCreationService.createDocument(
        dirPath: root.path,
        kind: FolioCreateKind.text,
        rawName: 'Diary',
      );
      final second = await DocumentCreationService.createDocument(
        dirPath: root.path,
        kind: FolioCreateKind.text,
        rawName: 'Diary',
      );
      expect(first.success, isTrue);
      expect(second.success, isTrue);
      expect(second.destinationPath, endsWith('Diary (1).txt'));
      expect(File(first.destinationPath!).existsSync(), isTrue);
      expect(File(second.destinationPath!).existsSync(), isTrue);
    });

    test('creates folders and spreadsheet templates', () async {
      final folder = await DocumentCreationService.createDocument(
        dirPath: root.path,
        kind: FolioCreateKind.folder,
        rawName: 'Research',
      );
      expect(folder.success, isTrue);
      expect(Directory(folder.destinationPath!).existsSync(), isTrue);

      final sheet = await DocumentCreationService.createDocument(
        dirPath: root.path,
        kind: FolioCreateKind.spreadsheet,
        rawName: 'Budget',
      );
      expect(sheet.success, isTrue);
      expect(File(sheet.destinationPath!).readAsStringSync(),
          startsWith('Name,Value,Notes'));
    });

    test('creates missing parent directories recursively', () async {
      final nested = '${root.path}${_sep('a')}${_sep('b')}';
      final res = await DocumentCreationService.createDocument(
        dirPath: nested,
        kind: FolioCreateKind.note,
        rawName: 'Deep',
      );
      expect(res.success, isTrue);
      expect(File(res.destinationPath!).existsSync(), isTrue);
    });

    test('blocks safety-filtered names without writing', () async {
      final res = await DocumentCreationService.createDocument(
        dirPath: root.path,
        kind: FolioCreateKind.spreadsheet,
        rawName: 'My Passwords',
      );
      expect(res.success, isFalse);
      expect(
        Directory(root.path).listSync().whereType<File>(),
        isEmpty,
      );
    });
  });

  group('FileActionService.renameItems', () {
    late Directory root;

    setUp(() {
      root = Directory.systemTemp.createTempSync('makaw_rename_');
    });

    tearDown(() {
      if (root.existsSync()) root.deleteSync(recursive: true);
    });

    test('renames a file in place preserving content', () async {
      final f = File('${root.path}${_sep('old.txt')}')..writeAsStringSync('body');
      final res = await FileActionService.renameItem(f.path, 'new.txt');
      expect(res.success, isTrue);
      expect(res.destinationPath, endsWith('new.txt'));
      expect(f.existsSync(), isFalse);
      expect(File(res.destinationPath!).readAsStringSync(), 'body');
    });

    test('renames a folder with its contents', () async {
      final dir = Directory('${root.path}${_sep('Inbox')}')..createSync();
      File('${dir.path}${_sep('a.md')}').writeAsStringSync('x');
      final res = await FileActionService.renameItem(dir.path, 'Archive');
      expect(res.success, isTrue);
      expect(Directory(res.destinationPath!).existsSync(), isTrue);
      expect(File('${res.destinationPath!}${_sep('a.md')}').existsSync(), isTrue);
    });

    test('refuses to overwrite an existing sibling', () async {
      final a = File('${root.path}${_sep('a.txt')}')..writeAsStringSync('a');
      final b = File('${root.path}${_sep('b.txt')}')..writeAsStringSync('b');
      final res = await FileActionService.renameItem(a.path, 'b.txt');
      expect(res.success, isFalse);
      expect(res.error, contains('already exists'));
      expect(a.readAsStringSync(), 'a');
      expect(b.readAsStringSync(), 'b');
    });

    test('same-name rename is a skipped success; bad inputs fail cleanly', () async {
      final f = File('${root.path}${_sep('keep.txt')}')..writeAsStringSync('k');
      final same = await FileActionService.renameItem(f.path, 'keep.txt');
      expect(same.success, isTrue);
      expect(same.skipped, isTrue);

      final blank = await FileActionService.renameItem(f.path, '   ');
      expect(blank.success, isFalse);

      final missing = await FileActionService.renameItem(
        '${root.path}${_sep('ghost.txt')}',
        'x.txt',
      );
      expect(missing.success, isFalse);
    });

    test('batch rename reports the rename action kind', () async {
      final a = File('${root.path}${_sep('a.txt')}')..writeAsStringSync('a');
      final b = File('${root.path}${_sep('b.txt')}')..writeAsStringSync('b');
      final batch = await FileActionService.renameItems({
        a.path: 'a2.txt',
        b.path: 'b2.txt',
      });
      expect(batch.action, FileActionKind.rename);
      expect(batch.succeeded, 2);
      expect(batch.hasFailures, isFalse);
    });

    test('blocks safety-filtered target names', () async {
      final f = File('${root.path}${_sep('notes.txt')}')..writeAsStringSync('n');
      final res = await FileActionService.renameItem(f.path, 'secret-notes.txt');
      expect(res.success, isFalse);
      expect(f.existsSync(), isTrue);
    });
  });

  group('DocumentStateService.rekeyPath', () {
    test('carries progress, pin, and collection membership to the new path', () async {
      final oldPath = '/rekey-test/old-doc.pdf';
      final newPath = '/rekey-test/renamed-doc.pdf';
      await DocumentStateService.saveProgress(
        oldPath,
        title: 'old-doc.pdf',
        scrollProgress: 0.5,
        currentPage: 3,
        totalPages: 10,
        isPinned: true,
      );
      expect(DocumentStateService.peekState(oldPath), isNotNull);

      final col = await DocumentStateService.createCollection('Rekey Shelf');
      expect(col, isNotNull);
      await DocumentStateService.addToCollection(col!.id, oldPath);
      expect(
        DocumentStateService.pathsInCollection(col.id),
        contains(oldPath),
      );

      await DocumentStateService.rekeyPath(oldPath, newPath);

      expect(DocumentStateService.peekState(oldPath), isNull);
      final moved = DocumentStateService.peekState(newPath);
      expect(moved, isNotNull);
      expect(moved!.isPinned, isTrue);
      expect(moved.normalizedProgress, closeTo(0.5, 0.001));
      final members = DocumentStateService.pathsInCollection(col.id);
      expect(members, contains(newPath));
      expect(members, isNot(contains(oldPath)));
    });

    test('is a no-op without existing state', () async {
      await DocumentStateService.rekeyPath(
        '/rekey-test/nothing-here.pdf',
        '/rekey-test/moved.pdf',
      );
      expect(
        DocumentStateService.peekState('/rekey-test/moved.pdf'),
        isNull,
      );
    });
  });
}
