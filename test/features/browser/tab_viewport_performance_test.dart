import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/features/browser/application/tab_navigation.dart';
import 'package:makaw/features/browser/domain/entities/browser_tab.dart';
import 'package:makaw/features/browser/presentation/widgets/tab_viewport.dart';

class _ProbeView extends StatefulWidget {
  const _ProbeView({
    required this.tabId,
    required this.onMount,
    required this.onDispose,
  });

  final int tabId;
  final void Function(int id) onMount;
  final void Function(int id) onDispose;

  @override
  State<_ProbeView> createState() => _ProbeViewState();
}

class _ProbeViewState extends State<_ProbeView> {
  @override
  void initState() {
    super.initState();
    widget.onMount(widget.tabId);
  }

  @override
  void dispose() {
    widget.onDispose(widget.tabId);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Text('tab-${widget.tabId}');
}

void main() {
  group('TB1 TabViewport bounded LRU pool, staggered disposal & pause/resume', () {
    testWidgets('caps simultaneously mounted native views to maxMountedViews and reloads evicted tab on reselect', (tester) async {
      final mounted = <int>{};
      final paused = <int>[];
      final resumed = <int>[];
      final loads = <(int, String)>[];
      final nav = TabNavigation<int>(
        load: (id, url) async => loads.add((id, url)),
        retryLater: (_) {},
        onFailure: (_, __) {},
      );

      final tabs = <BrowserTab>[
        for (var i = 1; i <= 5; i++) BrowserTab(id: i, url: 'https://example.test/$i'),
      ];
      var visibleId = 1;

      late StateSetter redraw;
      await tester.pumpWidget(
        MaterialApp(
          home: StatefulBuilder(
            builder: (context, setState) {
              redraw = setState;
              return TabViewport<int>(
                tabs: List.of(tabs),
                visibleId: visibleId,
                navigation: nav,
                maxMountedViews: 3,
                onPauseView: paused.add,
                onResumeView: resumed.add,
                buildView: (mount) {
                  mount.attach(mount.tab.id);
                  return _ProbeView(
                    tabId: mount.tab.id,
                    onMount: mounted.add,
                    onDispose: mounted.remove,
                  );
                },
              );
            },
          ),
        ),
      );

      // Cap of 3 respected even with 5 populated tabs; active tab 1 is mounted.
      expect(mounted.length, 3);
      expect(mounted, contains(1));
      final initiallyMountedInactive = mounted.where((id) => id != 1).toSet();

      // Switch to tab 5 (not yet mounted): evicts an older inactive tab and keeps total <= 3.
      redraw(() => visibleId = 5);
      await tester.pump();
      expect(mounted.length, 3);
      expect(mounted, contains(5));
      expect(paused, contains(1));
      final evictedId = initiallyMountedInactive.difference(mounted).single;

      // Switch back to already-mounted paused tab 1: pauses tab 5 and resumes tab 1.
      redraw(() => visibleId = 1);
      await tester.pump();
      expect(paused, contains(5));
      expect(resumed, contains(1));

      // Switch to the previously evicted tab: mounts and transparently reloads it.
      redraw(() => visibleId = evictedId);
      await tester.pump();
      expect(mounted, contains(evictedId));
      expect(
        loads.where((e) => e.$1 == evictedId).length,
        greaterThanOrEqualTo(2),
      );

      // Clean teardown.
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('staggers disposal of closed tabs one per retireDelay interval instead of destroying all on one frame', (tester) async {
      final disposed = <int>[];
      final nav = TabNavigation<int>(
        load: (_, __) async {},
        retryLater: (_) {},
        onFailure: (_, __) {},
      );

      var tabs = <BrowserTab>[
        BrowserTab(id: 1, url: 'https://example.test/1'),
        BrowserTab(id: 2, url: 'https://example.test/2'),
        BrowserTab(id: 3, url: 'https://example.test/3'),
      ];
      var visibleId = 1;

      late StateSetter redraw;
      await tester.pumpWidget(
        MaterialApp(
          home: StatefulBuilder(
            builder: (context, setState) {
              redraw = setState;
              return TabViewport<int>(
                tabs: tabs,
                visibleId: visibleId,
                navigation: nav,
                maxMountedViews: 4,
                retireDelay: const Duration(milliseconds: 160),
                buildView: (mount) {
                  mount.attach(mount.tab.id);
                  return _ProbeView(
                    tabId: mount.tab.id,
                    onMount: (_) {},
                    onDispose: disposed.add,
                  );
                },
              );
            },
          ),
        ),
      );
      expect(disposed, isEmpty);

      // Simulate "Close all tabs" on one tap: zero synchronous disposes on the close frame!
      for (final t in tabs) {
        nav.close(t.id);
      }
      redraw(() {
        tabs = const [];
        visibleId = 0;
      });
      await tester.pump();
      expect(disposed, isEmpty);

      // First view disposes after 160ms, second after 320ms, third after 480ms.
      await tester.pump(const Duration(milliseconds: 165));
      expect(disposed.length, 1);

      await tester.pump(const Duration(milliseconds: 165));
      expect(disposed.length, 2);

      await tester.pump(const Duration(milliseconds: 165));
      expect(disposed.length, 3);

      await tester.pumpWidget(const SizedBox.shrink());
    });
  });
}
