import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/core/theme/makaw_theme.dart';
import 'package:makaw/core/ui/makaw_sheet.dart';

void main() {
  testWidgets('showMakawBottomSheet shows title, scrolls, and closes',
      (tester) async {
    tester.view.physicalSize = const Size(720, 1280);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        theme: MakawTheme.materialDarkTheme,
        home: Builder(
          builder: (ctx) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () => showMakawBottomSheet<void>(
                  ctx,
                  title: 'Sheet title',
                  builder: (_, scrollController) => ListView.builder(
                    controller: scrollController,
                    itemCount: 30,
                    itemBuilder: (_, i) => ListTile(title: Text('Item $i')),
                  ),
                ),
                child: const Text('Open sheet'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open sheet'));
    await tester.pumpAndSettle();

    expect(find.text('Sheet title'), findsOneWidget);
    expect(find.text('Item 0'), findsOneWidget);
    expect(find.text('Item 29'), findsNothing);

    // Content beyond the fold is reachable by scrolling (first drags may
    // expand the sheet to its snap maximum before the list scrolls).
    for (var i = 0; i < 4 && find.text('Item 29').evaluate().isEmpty; i++) {
      await tester.drag(find.byType(ListView), const Offset(0, -600));
      await tester.pumpAndSettle();
    }
    expect(find.text('Item 29'), findsOneWidget);

    // Close button dismisses.
    await tester.tap(find.byIcon(Icons.close_rounded));
    await tester.pumpAndSettle();
    expect(find.text('Sheet title'), findsNothing);
  });
}
