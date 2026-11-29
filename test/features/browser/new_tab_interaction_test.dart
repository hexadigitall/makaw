import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/features/browser/application/browser_tabs.dart';
import 'package:makaw/features/browser/application/tab_navigation.dart';
import 'package:makaw/features/browser/domain/entities/browser_tab.dart';
import 'package:makaw/features/browser/presentation/pages/browser_new_tab_view.dart';
import 'package:makaw/features/browser/presentation/pages/tab_tray_page.dart';
import 'package:makaw/features/browser/presentation/widgets/tab_viewport.dart';

const first = 'https://fixture.invalid/first';
const second = 'https://fixture.invalid/second';
const privateAddress = 'https://private.invalid/owned';
final field = find.byKey(const ValueKey('nt-omnibox-field'));

// Production tray, landing, session and viewport; only the native engine is
// replaced by a controllable attachment. No URL goes to a real web engine.
class _BrowserFixture {
  final session = BrowserTabs();
  final builds = <int>[];
  final loads = <(int, String)>[];
  late final nav = TabNavigation<int>(
    load: (id, url) async => loads.add((id, url)),
    retryLater: (_) => fail('unexpected retry'),
    onFailure: (_, _) => fail('unexpected failure'),
  );
  late StateSetter redraw;
  int focusRequest = 0;

  Future<void> show(WidgetTester tester, {bool desktop = false}) async {
    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) {
            redraw = setState;
            void create() => setState(() {
              session.create();
            });
            void tray() => Navigator.of(context).push<void>(
              PageRouteBuilder<void>(
                reverseTransitionDuration: const Duration(milliseconds: 150),
                pageBuilder:
                    (_, __, ___) => TabTrayPage(
                      tabs: session.tabs,
                      activeTabId: session.activeId,
                      onCloseTabs: session.close,
                      onCreateTab: create,
                      onSwitchTab: (id) => setState(() => session.select(id)),
                    ),
              ),
            );
            final tab = session.active;
            return Scaffold(
              body: Stack(
                children: [
                  TabViewport<int>(
                    tabs: session.tabs,
                    visibleId: tab.id,
                    navigation: nav,
                    buildView: (view) {
                      builds.add(view.tab.id);
                      return Text('engine ${view.tab.id}');
                    },
                  ),
                  if (tab.isEmpty)
                    BrowserNewTabView(
                      key: ValueKey(tab.id),
                      autofocus: session.inputRequested,
                      isDesktop: desktop,
                      focusRequest: focusRequest,
                      onShowTabs: tray,
                      onNewTab: create,
                      recentPages: const [],
                      shortcuts: const [],
                      tabCount: session.tabs.length,
                      onGoHome: () {},
                      onOpenBookmarks: () {},
                      onOpenMenu: () {},
                      onNavigate:
                          (url) => setState(
                            () => nav.commit(
                              session.targetForAddress(
                                openNew: true,
                                incognito: false,
                              )!,
                              url,
                            ),
                          ),
                    )
                  else
                    IconButton(
                      tooltip: 'Tab tray',
                      icon: const Icon(Icons.tab),
                      onPressed: tray,
                    ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

void main() {
  testWidgets(
    'tray + accepts mobile input without tapping the field; draft + is fresh; existing engine survives',
    (tester) async {
      final f = _BrowserFixture();
      final original = f.session.create(url: first);
      await f.show(tester);
      final originalView = f.nav[original.id]!;
      expect(originalView.attach(original.id), isTrue);
      await tester.tap(find.byTooltip('Tab tray'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('New tab'));
      await tester.pump();
      await tester
          .pump(); // focus is resolved; do not wait for the reverse animation
      final draft = f.session.activeId;
      expect(
        tester.widget<TextField>(field).focusNode!.hasPrimaryFocus,
        isTrue,
      );
      tester.testTextInput.enterText(
        'unsent fixture draft',
      ); // no implicit focus from tester.enterText
      await tester.pump();
      expect(
        tester.widget<TextField>(field).controller!.text,
        'unsent fixture draft',
      );
      expect(f.nav[draft], isNull);
      await tester.pump(const Duration(milliseconds: 151));
      await tester.tap(find.byTooltip('New tab'));
      await tester.pump();
      await tester.pump();
      final next = f.session.activeId;
      expect(next, isNot(draft));
      final input = tester.widget<TextField>(field);
      expect(input.controller!.text, isEmpty);
      expect(input.focusNode!.hasPrimaryFocus, isTrue);
      tester.testTextInput.enterText(second);
      await tester.pump();
      expect(input.controller!.text, second);
      expect(f.builds, [original.id]);
      expect(f.loads, [(original.id, first)]);
      await tester.testTextInput.receiveAction(TextInputAction.go);
      await tester.pump();
      expect(f.builds, [original.id, next]);
      expect(f.loads, [(original.id, first)]); // attachment not delivered yet
      final newView = f.nav[next]!;
      expect(newView.attach(next), isTrue);
      expect(newView.attach(next), isFalse);
      f.redraw(() => f.session.select(original.id));
      await tester.pump();
      expect(find.text('engine ${original.id}'), findsOneWidget);
      expect(f.nav[original.id], same(originalView));
      expect(f.builds, [original.id, next]);
      expect(f.loads, [(original.id, first), (next, second)]);
    },
  );

  testWidgets(
    'desktop has a real unfocused field; explicit address focus accepts typing without remounting it',
    (tester) async {
      final f = _BrowserFixture()..session.create();
      await f.show(tester, desktop: true);
      await tester.pump();
      final edit = tester.state<EditableTextState>(find.byType(EditableText));
      expect(tester.widget<TextField>(field).focusNode!.hasFocus, isFalse);
      f.redraw(() => ++f.focusRequest);
      await tester.pump();
      await tester.pump();
      expect(
        tester.widget<TextField>(field).focusNode!.hasPrimaryFocus,
        isTrue,
      );
      tester.testTextInput.enterText('fixture');
      await tester.pump();
      expect(tester.widget<TextField>(field).controller!.text, 'fixture');
      expect(
        tester.state<EditableTextState>(find.byType(EditableText)),
        same(edit),
      );
      expect(f.builds, isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'both blank representations allocate nothing; reorder and earlier sibling close preserve mounted engines',
    (tester) async {
      final f = _BrowserFixture();
      final a = BrowserTab(id: 1, url: first);
      final b = BrowserTab(id: 2, url: second, incognito: true);
      final empty = BrowserTab(id: 3);
      final blank = BrowserTab(id: 4, url: 'about:blank', incognito: true);
      Future<void> show(List<BrowserTab> tabs, int id) => tester.pumpWidget(
        MaterialApp(
          home: TabViewport<int>(
            tabs: tabs,
            visibleId: id,
            navigation: f.nav,
            buildView: (view) {
              f.builds.add(view.tab.id);
              return Text('view ${view.tab.id}');
            },
          ),
        ),
      );
      await show([a, empty, b, blank], 1);
      final va = f.nav[1]!..attach(1);
      final vb = f.nav[2]!..attach(2);
      await show([blank, b, empty, a], 0);
      expect(
        find.text('view 2'),
        findsNothing,
      ); // no implicit private selection
      expect(f.nav[1], same(va));
      await show([empty, b], 2);
      expect(va.isCurrent, isFalse);
      expect(f.nav[2], same(vb));
      expect(f.builds, [1, 2]);
      expect(f.loads, [(1, first), (2, second)]);
    },
  );

  test(
    'latest address wins before attachment, even after switching profiles',
    () {
      final f = _BrowserFixture();
      final p = f.session.create(url: privateAddress, incognito: true);
      final pv = f.nav.mount(p);
      final r = f.session.create();
      expect(
        f.session.targetForAddress(openNew: true, incognito: true),
        isNull,
      );
      expect(
        f.session.targetForAddress(openNew: true, incognito: false),
        same(r),
      );
      f.nav.commit(r, first);
      final rv = f.nav.mount(r);
      f.nav.commit(r, second);
      f.session.select(p.id);
      expect(rv.attach(r.id), isTrue);
      expect(pv.attach(p.id), isTrue);
      expect(f.loads, [(r.id, second), (p.id, privateAddress)]);
      expect(r.historyStack, isNot(contains(privateAddress)));
      f.session.close({r.id, p.id});
      expect(
        f.session.targetForAddress(openNew: false, incognito: false),
        isNull,
      );
    },
  );

  test('reloading the same URL invalidates an in-flight preview', () {
    final f = _BrowserFixture();
    final tab = f.session.create(url: first);
    final view = f.nav.mount(tab)..attach(tab.id);
    final mayPublish = view.checkpoint();
    expect(mayPublish(), isTrue);
    view.pageStarted();
    expect(tab.url, first);
    expect(mayPublish(), isFalse);
    expect(view.isCurrent, isTrue);
  });

  for (final scenario in ['switch', 'close', 'newer request', 'remount']) {
    test('failed private load waiting for retry: $scenario', () async {
      final session = BrowserTabs();
      final p = session.create(incognito: true, url: privateAddress);
      final calls = <(int, String)>[];
      final retry = <void Function()>[];
      final nav = TabNavigation<int>(
        load: (id, url) async {
          calls.add((id, url));
          if (calls.length == 1) throw StateError('not ready');
        },
        retryLater: retry.add,
        onFailure: (_, _) => fail('unexpected failure'),
      );
      final old = nav.mount(p)..attach(1);
      final snapshotStillValid = old.checkpoint();
      await Future<void>.delayed(Duration.zero);
      final r = session.create(url: first);
      nav.mount(r).attach(2);
      switch (scenario) {
        case 'close':
          nav.close(p.id);
        case 'newer request':
          nav.commit(p, second);
        case 'remount':
          nav.mount(p).attach(3);
          old.detach();
      }
      retry.single();
      expect(calls.where((c) => c.$1 == 2), [(2, first)]);
      expect(
        calls.where((c) => c == (1, privateAddress)).length,
        scenario == 'switch' ? 2 : 1,
      );
      expect(snapshotStillValid(), scenario == 'switch');
      if (scenario == 'remount') expect(nav[p.id]!.controller, 3);
    });
  }

  test(
    'late attach after close is inert; a live failed request reports once, to its owner',
    () async {
      final p = BrowserTab(id: 1, url: first);
      final tries = <int>[];
      final failures = <(int, String)>[];
      final nav = TabNavigation<int>(
        load: (id, _) async {
          tries.add(id);
          throw StateError('offline');
        },
        retryLater: scheduleMicrotask,
        onFailure: (id, url) => failures.add((id, url)),
      );
      final stale = nav.mount(p);
      nav.close(1);
      expect(stale.attach(9), isFalse);
      nav.mount(p).attach(10);
      await Future<void>.delayed(Duration.zero);
      expect(tries, [10, 10]);
      expect(failures, [(1, first)]);
    },
  );
}
