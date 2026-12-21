import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/features/documents/domain/document_reader_contract.dart';
import 'package:makaw/features/viewer/data/services/epub_chapter_notes.dart';
import 'package:makaw/features/viewer/presentation/pages/epub_viewer_page.dart';
import 'package:makaw/features/viewer/presentation/widgets/epub_chapter_note_sheet.dart';
import 'package:makaw/features/viewer/presentation/widgets/epub_chapter_notes_tab.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('EpubChapterNotesService codec', () {
    test('round-trips notes sorted by chapter and drops invalid entries', () {
      final encoded = EpubChapterNotesService.encode({
        5: '  Later  ',
        1: 'First',
        2: '   ',
        -1: 'Negative index',
      });
      final decoded = EpubChapterNotesService.decode(encoded);
      expect(decoded, {1: 'First', 5: 'Later'});
      expect(encoded.indexOf('"1"'), lessThan(encoded.indexOf('"5"')));
    });

    test('ignores malformed persisted payloads', () {
      expect(EpubChapterNotesService.decode(null), isEmpty);
      expect(EpubChapterNotesService.decode(''), isEmpty);
      expect(EpubChapterNotesService.decode('not-json'), isEmpty);
      expect(EpubChapterNotesService.decode('[1,2,3]'), isEmpty);
      expect(
        EpubChapterNotesService.decode(
          jsonEncode({
            'x': 'bad index',
            '-1': 'negative',
            '0': 42,
            '1': 'ok',
          }),
        ),
        {1: 'ok'},
      );
    });
  });

  group('EpubChapterNotesService persistence', () {
    test('saves and loads chapter notes per book and clears when empty', () async {
      const a = '/books/Alpha.epub';
      const b = '/books/Beta.epub';
      await EpubChapterNotesService.save(a, {0: 'Alpha ch 1', 3: 'Alpha ch 4'});
      await EpubChapterNotesService.save(b, {1: 'Beta ch 2'});

      expect(await EpubChapterNotesService.load(a), {0: 'Alpha ch 1', 3: 'Alpha ch 4'});
      expect(await EpubChapterNotesService.load(b), {1: 'Beta ch 2'});
      expect(
        EpubChapterNotesService.storageKey(a),
        isNot(EpubChapterNotesService.storageKey(b)),
      );
      expect(
        EpubChapterNotesService.storageKey(a),
        EpubChapterNotesService.storageKey(a),
      );

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(EpubChapterNotesService.storageKey(a)), isNotNull);
      await EpubChapterNotesService.save(a, {});
      expect(prefs.getString(EpubChapterNotesService.storageKey(a)), isNull);
      expect(await EpubChapterNotesService.load(a), isEmpty);
    });
  });

  group('EPUB search parity helper', () {
    test('returns every occurrence per chapter with occurrence index and snippets', () {
      final hits = searchEpubChapters(
        chapterPlainTexts: [
          'The habit loop. A habit grows.',
          'No match in this chapter',
          'HABIT again and habit',
        ],
        query: 'habit',
      );
      expect(hits.map((h) => h.chapterIndex).toList(), [0, 0, 2, 2]);
      expect(hits.map((h) => h.occurrence).toList(), [0, 1, 0, 1]);
      expect(hits.first.snippet, contains('The habit loop'));
      expect(hits.last.snippet, contains('HABIT again'));
    });

    test('caps results at maxHits and handles empty queries or chapters', () {
      final many = searchEpubChapters(
        chapterPlainTexts: [
          'a a a a a a a a a a a a a a a a a a a a',
        ],
        query: 'a',
        maxHits: 4,
      );
      expect(many.length, 4);
      expect(searchEpubChapters(chapterPlainTexts: ['abc'], query: '   '), isEmpty);
      expect(searchEpubChapters(chapterPlainTexts: ['abc'], query: 'zzz'), isEmpty);
      expect(searchEpubChapters(chapterPlainTexts: const [], query: 'abc'), isEmpty);
      expect(searchEpubChapters(chapterPlainTexts: ['abc'], query: 'abc', maxHits: 0), isEmpty);
    });

    test('collapses whitespace in snippets', () {
      final hits = searchEpubChapters(
        chapterPlainTexts: ['First\n\n  line   with   needle  \t here'],
        query: 'needle',
      );
      expect(hits.single.snippet, 'First line with needle here');
    });

    test('does not double-count overlapping matches', () {
      final hits = searchEpubChapters(chapterPlainTexts: ['aaaa'], query: 'aa');
      expect(hits.length, 2);
      expect(hits.map((h) => h.occurrence).toList(), [0, 1]);
    });
  });

  group('Windows-parity EPUB paper themes', () {
    test('exposes Obsidian, Sepia, Paper, Midnight with matching palettes', () {
      expect(
        kEpubPaperThemes.map((t) => t.label).toList(),
        ['Obsidian', 'Sepia', 'Paper', 'Midnight'],
      );
      expect(
        kEpubPaperThemes.map((t) => t.theme).toList(),
        [
          ReaderTheme.dark,
          ReaderTheme.sepia,
          ReaderTheme.light,
          ReaderTheme.highContrast,
        ],
      );
      expect(
        kEpubPaperThemes.firstWhere((t) => t.label == 'Sepia').background,
        const Color(0xFFF4ECD8),
      );
      expect(
        kEpubPaperThemes.firstWhere((t) => t.label == 'Midnight').background,
        const Color(0xFF080C16),
      );
      expect(
        kEpubPaperThemes.firstWhere((t) => t.label == 'Paper').background,
        const Color(0xFFFFFFFF),
      );
    });
  });

  group('EpubChapterNotesTab', () {
    testWidgets('lists notes sorted with jump, delete and add/edit actions',
        (tester) async {
      final jumped = <int>[];
      final deleted = <int>[];
      var addTapped = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: EpubChapterNotesTab(
              chapterTitles: const ['Focus', 'Habits', 'Deep Work'],
              notes: const {
                2: 'Final chapter note',
                0: 'Opening   chapter\nnote',
              },
              currentChapterIndex: 1,
              onAddOrEditCurrent: () => addTapped = true,
              onJumpToChapter: jumped.add,
              onDeleteNote: deleted.add,
            ),
          ),
        ),
      );

      expect(find.text('Add note for Chapter 2'), findsOneWidget);
      expect(find.text('Ch 1 · Focus'), findsOneWidget);
      expect(find.text('Ch 3 · Deep Work'), findsOneWidget);
      expect(find.text('Opening chapter note'), findsOneWidget);
      expect(find.text('Final chapter note'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Ch 1 · Focus')).dy,
        lessThan(tester.getTopLeft(find.text('Ch 3 · Deep Work')).dy),
      );

      await tester.tap(find.text('Ch 3 · Deep Work'));
      expect(jumped, [2]);

      await tester.tap(find.byTooltip('Delete chapter note').last);
      expect(deleted, [2]);

      await tester.tap(find.text('Add note for Chapter 2'));
      expect(addTapped, isTrue);
    });

    testWidgets('shows edit label and empty-state hint', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: EpubChapterNotesTab(
              chapterTitles: const ['Only Chapter'],
              notes: const {},
              currentChapterIndex: 0,
              onAddOrEditCurrent: () {},
              onJumpToChapter: (_) {},
              onDeleteNote: (_) {},
            ),
          ),
        ),
      );
      expect(find.text('Add note for Chapter 1'), findsOneWidget);
      expect(find.textContaining('No chapter notes yet'), findsOneWidget);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: EpubChapterNotesTab(
              chapterTitles: const ['Only Chapter'],
              notes: const {0: 'Existing note'},
              currentChapterIndex: 0,
              onAddOrEditCurrent: () {},
              onJumpToChapter: (_) {},
              onDeleteNote: (_) {},
            ),
          ),
        ),
      );
      expect(find.text('Edit note for Chapter 1'), findsOneWidget);
      expect(find.text('Existing note'), findsOneWidget);
    });
  });

  group('showEpubChapterNoteSheet', () {
    testWidgets('saves trimmed note text', (tester) async {
      String? captured;
      var completed = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () async {
                  captured = await showEpubChapterNoteSheet(
                    ctx,
                    chapterNumber: 2,
                    chapterTitle: 'Focus',
                    initialText: '',
                    hasExisting: false,
                  );
                  completed = true;
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Delete'), findsNothing);
      await tester.enterText(find.byType(TextField), '  My insight  ');
      await tester.tap(find.text('Save Note'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(completed, isTrue);
      expect(captured, 'My insight');
    });

    testWidgets('returns empty string from Delete and null from Cancel', (tester) async {
      // Delete
      String? captured;
      var completed = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () async {
                  captured = await showEpubChapterNoteSheet(
                    ctx,
                    chapterNumber: 3,
                    chapterTitle: 'Habits',
                    initialText: 'Old note',
                    hasExisting: true,
                  );
                  completed = true;
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Chapter 3 note'), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        'Old note',
      );
      expect(find.text('Delete'), findsOneWidget);
      await tester.tap(find.text('Delete'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(completed, isTrue);
      expect(captured, '');

      // Cancel
      String? cancelResult;
      var cancelCompleted = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () async {
                  cancelResult = await showEpubChapterNoteSheet(
                    ctx,
                    chapterNumber: 1,
                    chapterTitle: 'Focus',
                    initialText: 'Keep me',
                    hasExisting: true,
                  );
                  cancelCompleted = true;
                },
                child: const Text('Open Again'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open Again'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('Cancel'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(cancelCompleted, isTrue);
      expect(cancelResult, isNull);
    });
  });
}
