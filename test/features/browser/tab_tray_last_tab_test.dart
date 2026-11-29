import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/features/browser/application/tab_close_transition.dart';
import 'package:makaw/features/browser/domain/entities/browser_tab.dart';
import 'package:makaw/features/browser/presentation/pages/browser_new_tab_view.dart';
import 'package:makaw/features/browser/presentation/pages/tab_tray_page.dart';

// Real tray and regular landing widgets, with the shell's close decision.
// No native webview, device latency or IME performance claim from these tests.
class _Session {
  _Session(this.tabs, this.active);
  List<BrowserTab> tabs;
  int active;
  final batches = <Set<int>>[];

  Future<void> show(WidgetTester tester) async {
    final nav = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: nav,
        home: Scaffold(
          body: BrowserNewTabView(
            recentPages: const [],
            shortcuts: const [],
            tabCount: 0,
            onOpenMenu: () {},
            onShowTabs: () {},
            onGoHome: () {},
            onOpenBookmarks: () {},
            onNavigate: (_) {},
            onNewTab: () => fail('Do not synthesize a tab'),
          ),
        ),
      ),
    );
    nav.currentState!.push<void>(
      MaterialPageRoute<void>(
        builder:
            (_) => TabTrayPage(
              tabs: tabs,
              activeTabId: active,
              initialIsIncognito: tabs.any(
                (t) => t.id == active && t.incognito,
              ),
              onSwitchTab: (_) => fail('Closing is not a tab selection'),
              onCreateTab: () => fail('Closing must not create a regular tab'),
              onCreateIncognitoTab:
                  () => fail('Closing must not create a private tab'),
              onCloseTabs: (ids) {
                batches.add(ids);
                final change = TabCloseTransition(tabs, active, ids);
                tabs = change.remaining;
                active = change.activeId;
                return change;
              },
            ),
      ),
    );
    await tester.pumpAndSettle();
  }
}

BrowserTab _tab(int id, String title, {bool private = false}) => BrowserTab(
  id: id,
  url: 'https://fixture.invalid/$id',
  title: title,
  incognito: private,
);

void main() {
  for (final private in [false, true]) {
    for (final swipe in [false, true]) {
      testWidgets(
        'sole ${private ? "private" : "regular"} tab: ${swipe ? "swipe" : "X"} reveals usable regular New Tab',
        (tester) async {
          final session = _Session([_tab(7, 'Only tab', private: private)], 7);
          await session.show(tester);
          if (swipe) {
            final card = find.byKey(const ValueKey('tab_7'));
            await tester.drag(
              card,
              Offset(tester.getSize(card).width * .75, 0),
            );
          } else {
            await tester.tap(find.byTooltip('Close tab'));
          }
          await tester.pumpAndSettle();
          expect(session.batches, [
            {7},
          ]);
          expect(session.tabs, isEmpty);
          expect(session.active, 0);
          expect(find.byType(TabTrayPage), findsNothing);
          final field = find.byKey(const ValueKey('nt-omnibox-field'));
          await tester.tap(field);
          await tester.pump();
          expect(
            tester.widget<TextField>(field).focusNode!.hasPrimaryFocus,
            isTrue,
          );
          tester.testTextInput.enterText('fixture');
          expect(tester.widget<TextField>(field).controller!.text, 'fixture');
          await tester.pumpWidget(
            const SizedBox.shrink(),
          ); // cancel suggestion debounce
        },
      );
    }
  }
  testWidgets(
    'Close all commits the regular profile once without exposing the remaining private page',
    (tester) async {
      final session = _Session([
        _tab(1, 'First'),
        _tab(2, 'Second'),
        _tab(3, 'Hidden', private: true),
      ], 1);
      await session.show(tester);
      await tester.tap(find.byIcon(Icons.more_horiz));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Close all tabs'));
      await tester.pumpAndSettle();
      expect(session.batches, [
        {1, 2},
      ]);
      expect(session.tabs.single.id, 3);
      expect(session.active, 0);
      expect(find.byType(TabTrayPage), findsNothing);
      expect(find.text('Hidden'), findsNothing);
    },
  );
  testWidgets('closing the last search match is not closing the last tab', (
    tester,
  ) async {
    final session = _Session([_tab(1, 'Match'), _tab(2, 'Other')], 2);
    await session.show(tester);
    await tester.enterText(find.byType(TextField), 'Match');
    await tester.pump();
    await tester.tap(find.byTooltip('Close tab'));
    await tester.pumpAndSettle();
    expect(session.active, 2);
    expect(find.text('No matching tabs'), findsOneWidget);
    expect(find.byType(TabTrayPage), findsOneWidget);
  });
  testWidgets(
    'a tab added in the shell after tray entry prevents a false final dismissal',
    (tester) async {
      final session = _Session([_tab(1, 'Shown')], 1);
      await session.show(tester);
      session.tabs = [...session.tabs, _tab(2, 'Arrived later')];
      await tester.tap(find.byTooltip('Close tab'));
      await tester.pumpAndSettle();
      expect(session.active, 2);
      expect(find.text('Arrived later'), findsOneWidget);
    },
  );
  test(
    'closing a stale id is a no-op; closing an active private tab prefers the same profile',
    () {
      final tabs = [
        _tab(1, 'A', private: true),
        _tab(2, 'B', private: true),
        _tab(3, 'Regular'),
      ];
      final ignored = TabCloseTransition(tabs, 1, {99});
      expect(ignored.closed, isEmpty);
      expect(ignored.activeId, 1);
      expect(ignored.revealsRegularLanding, isFalse);
      final change = TabCloseTransition(tabs, 1, {1});
      expect(change.activeId, 2);
      expect(change.revealsRegularLanding, isFalse);
      final lastPrivate = TabCloseTransition(change.remaining, 2, {2});
      expect(lastPrivate.activeId, 3);
      expect(lastPrivate.revealsRegularLanding, isFalse);
    },
  );
}
