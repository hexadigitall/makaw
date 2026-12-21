import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/core/theme/makaw_theme.dart';
import 'package:makaw/core/ui/makaw_toast.dart';
import 'package:makaw/core/ui/selection_action_bar.dart';
import 'package:makaw/core/ui/selection_undo_snack.dart';

void main() {
  group('SelectionActionBar', () {
    testWidgets(
        'renders title, subtitle, select-all label, tooltips, close and disabled actions',
        (tester) async {
      var closed = 0;
      var selectAll = 0;
      var deleteTaps = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: MakawTheme.materialDarkTheme,
          home: Scaffold(
            body: SelectionActionBar(
              title: '2 selected',
              subtitle: 'of 5 shown',
              onClose: () => closed++,
              onSelectAll: () => selectAll++,
              selectAllLabel: 'Deselect all',
              actions: [
                const SelectionAction(
                  label: 'Play',
                  icon: Icons.play_arrow_rounded,
                  tooltip: 'Play selected',
                  onTap: null,
                ),
                SelectionAction(
                  label: 'Delete',
                  icon: Icons.delete_outline_rounded,
                  tooltip: 'Delete selected',
                  danger: true,
                  filled: true,
                  onTap: () => deleteTaps++,
                ),
              ],
            ),
          ),
        ),
      );

      expect(find.text('2 selected'), findsOneWidget);
      expect(find.text('of 5 shown'), findsOneWidget);
      expect(find.text('Deselect all'), findsOneWidget);
      expect(find.byTooltip('Close selection'), findsOneWidget);
      expect(find.byTooltip('Play selected'), findsOneWidget);
      expect(find.byTooltip('Delete selected'), findsOneWidget);
      final playButton = tester.widget<OutlinedButton>(
        find.ancestor(
          of: find.text('Play'),
          matching: find.byType(OutlinedButton),
        ),
      );
      expect(playButton.onPressed, isNull);

      await tester.tap(find.text('Deselect all'));
      await tester.tap(find.byTooltip('Close selection'));
      await tester.tap(find.text('Delete'));
      expect(selectAll, 1);
      expect(closed, 1);
      expect(deleteTaps, 1);
      expect(tester.takeException(), isNull);
    });

    testWidgets('supports a custom close tooltip and hides select-all when null',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: MakawTheme.materialDarkTheme,
          home: Scaffold(
            body: SelectionActionBar(
              title: '0 selected',
              onClose: () {},
              closeTooltip: 'Cancel selection',
              actions: const [],
            ),
          ),
        ),
      );
      expect(find.byTooltip('Cancel selection'), findsOneWidget);
      expect(find.text('Select all'), findsNothing);
      expect(find.text('0 selected'), findsOneWidget);
    });
  });

  group('showTrashUndoSnackBar', () {
    testWidgets('shows Undo, restores via callback and toasts the outcome',
        (tester) async {
      List<String>? restoredIds;
      await tester.pumpWidget(
        MaterialApp(
          theme: MakawTheme.materialDarkTheme,
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () => showTrashUndoSnackBar(
                  ctx,
                  message: 'Moved to Trash 2 items',
                  trashIds: const ['a', 'b'],
                  onUndo: (ids) async {
                    restoredIds = ids;
                    return const TrashUndoOutcome('Restored from Trash 2 items');
                  },
                ),
                child: const Text('Trigger'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Trigger'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Moved to Trash 2 items'), findsOneWidget);
      expect(find.text('Undo'), findsOneWidget);

      await tester.tap(find.text('Undo'));
      await tester.pump();
      expect(restoredIds, ['a', 'b']);
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Restored from Trash 2 items'), findsOneWidget);

      await tester.pump(const Duration(seconds: 7));
      MakawToast.dismiss();
      await tester.pump();
    });

    testWidgets('reports failed restore through an error toast', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: MakawTheme.materialDarkTheme,
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () => showTrashUndoSnackBar(
                  ctx,
                  message: 'Moved to Trash 1 item',
                  trashIds: const ['a'],
                  onUndo: (ids) async =>
                      const TrashUndoOutcome('Restore failed 1 item', failed: true),
                ),
                child: const Text('Trigger'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Trigger'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('Undo'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Restore failed 1 item'), findsOneWidget);
      await tester.pump(const Duration(seconds: 7));
      MakawToast.dismiss();
      await tester.pump();
    });

    testWidgets('uses Open Trash when there are no trash ids to undo',
        (tester) async {
      var opened = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: MakawTheme.materialDarkTheme,
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () => showTrashUndoSnackBar(
                  ctx,
                  message: 'Moved to Trash 1 item',
                  trashIds: const [],
                  onUndo: (_) async => const TrashUndoOutcome('unused'),
                  onOpenTrash: () => opened++,
                ),
                child: const Text('Trigger'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Trigger'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Undo'), findsNothing);
      expect(find.text('Open Trash'), findsOneWidget);
      await tester.tap(find.text('Open Trash'));
      await tester.pump();
      expect(opened, 1);
      await tester.pump(const Duration(seconds: 7));
      await tester.pump();
    });
  });
}
