import 'dart:async';
import 'dart:collection';

import 'package:flutter/widgets.dart';

import '../../application/tab_navigation.dart';
import '../../domain/entities/browser_tab.dart';

/// Blank tabs are Flutter surfaces only. Keep loaded views mounted (up to an
/// optional LRU cap [maxMountedViews]) and neither hit-testable nor focusable
/// behind another tab or an opaque landing page.
///
/// When [retireDelay] is non-zero, closed platform views are detached from UI
/// immediately (via `TabNavigation.close`) and unmounted one at a time in the
/// background so Android `WebView.destroy()` never stalls a tab-close tap or
/// "Close all tabs" gesture on the main thread.
class TabViewport<C extends Object> extends StatefulWidget {
  const TabViewport({
    super.key,
    required this.tabs,
    required this.visibleId,
    required this.navigation,
    required this.buildView,
    this.maxMountedViews,
    this.retireDelay = Duration.zero,
    this.onPauseView,
    this.onResumeView,
  });

  final List<BrowserTab> tabs;
  final int visibleId;
  final TabNavigation<C> navigation;
  final Widget Function(TabMount<C>) buildView;

  /// Optional upper bound on simultaneously mounted native WebViews.
  /// When exceeded, the least-recently-used background tab is unmounted while
  /// its [BrowserTab] model stays intact and transparently reloads on switch.
  final int? maxMountedViews;

  /// Staggered interval between disposing closed native views.
  final Duration retireDelay;

  /// Optional platform lifecycle hooks invoked when a mounted tab moves
  /// offstage or becomes visible (e.g., Android `WebView.pause`/`resume`).
  final void Function(C controller)? onPauseView;
  final void Function(C controller)? onResumeView;

  @override
  State<TabViewport<C>> createState() => _TabViewportState<C>();
}

class _TabViewportState<C extends Object> extends State<TabViewport<C>> {
  /// Ordered from least-recently-used (first) to most-recently-used (last).
  final LinkedHashSet<int> _mountedIds = LinkedHashSet<int>();

  /// Closed tabs awaiting staggered native platform-view disposal.
  final LinkedHashMap<int, BrowserTab> _retiringTabs =
      LinkedHashMap<int, BrowserTab>();
  Timer? _retireTimer;

  @override
  void initState() {
    super.initState();
    _reconcileTabs(previousVisibleId: 0);
  }

  @override
  void didUpdateWidget(covariant TabViewport<C> oldWidget) {
    super.didUpdateWidget(oldWidget);
    _reconcileTabs(previousVisibleId: oldWidget.visibleId);
  }

  @override
  void dispose() {
    _retireTimer?.cancel();
    _retireTimer = null;
    _retiringTabs.clear();
    super.dispose();
  }

  void _reconcileTabs({required int previousVisibleId}) {
    final activeById = <int, BrowserTab>{
      for (final tab in widget.tabs)
        if (!tab.isEmpty) tab.id: tab,
    };

    // 1. Move closed (or emptied) mounted tabs into staggered retirement.
    final removedIds = _mountedIds
        .where((id) => !activeById.containsKey(id))
        .toList(growable: false);
    if (removedIds.isNotEmpty) {
      for (final id in removedIds) {
        _mountedIds.remove(id);
        final ctrl = widget.navigation[id]?.controller;
        if (ctrl != null) {
          widget.onPauseView?.call(ctrl);
        }
        if (widget.retireDelay > Duration.zero) {
          // Keep the tab widget mounted offstage briefly so platform-view
          // teardown runs after the dismiss/close frame completes.
          final oldTab = widget.navigation[id]?.tab;
          if (oldTab != null) {
            _retiringTabs[id] = oldTab;
          } else {
            _retiringTabs.putIfAbsent(
              id,
              () => BrowserTab(id: id, url: 'about:blank'),
            );
          }
        }
      }
      if (_retiringTabs.isNotEmpty) {
        _scheduleNextRetirement();
      }
    }

    // 2. If a tab ID is active again, cancel any pending retirement for it.
    for (final id in activeById.keys) {
      _retiringTabs.remove(id);
    }

    // 3. Ensure active/loaded tabs are tracked in LRU order.
    final cap = widget.maxMountedViews;
    if (cap == null || cap <= 0) {
      for (final id in activeById.keys) {
        _mountedIds.add(id);
      }
      if (activeById.containsKey(widget.visibleId)) {
        _mountedIds.remove(widget.visibleId);
        _mountedIds.add(widget.visibleId);
      }
    } else {
      final visibleIsLoaded = activeById.containsKey(widget.visibleId);
      if (visibleIsLoaded) {
        _mountedIds.add(widget.visibleId);
      }
      // Also mount newly populated tabs up to the LRU cap so pre-loaded tabs
      // stay warm without exceeding memory/SurfaceFlinger budgets.
      for (final id in activeById.keys) {
        if (_mountedIds.contains(id)) continue;
        if (_mountedIds.length < cap) {
          _mountedIds.add(id);
        }
      }
      // Keep visibleId at the MRU tail so untouched background tabs evict first.
      if (visibleIsLoaded) {
        _mountedIds.remove(widget.visibleId);
        _mountedIds.add(widget.visibleId);
      }
      // Evict oldest non-visible tabs if over cap.
      while (_mountedIds.length > cap) {
        final victim = _mountedIds.firstWhere(
          (id) => id != widget.visibleId,
          orElse: () => _mountedIds.first,
        );
        if (victim == widget.visibleId) break;
        _mountedIds.remove(victim);
        final ctrl = widget.navigation[victim]?.controller;
        if (ctrl != null) {
          widget.onPauseView?.call(ctrl);
        }
      }
    }

    // 4. Fire pause/resume lifecycle transitions when visibility changes.
    if (previousVisibleId != widget.visibleId) {
      if (previousVisibleId != 0) {
        final prevCtrl = widget.navigation[previousVisibleId]?.controller;
        if (prevCtrl != null) {
          widget.onPauseView?.call(prevCtrl);
        }
      }
      if (widget.visibleId != 0 && activeById.containsKey(widget.visibleId)) {
        final nextCtrl = widget.navigation[widget.visibleId]?.controller;
        if (nextCtrl != null) {
          widget.onResumeView?.call(nextCtrl);
        }
      }
    }
  }

  void _scheduleNextRetirement() {
    if (_retireTimer != null || _retiringTabs.isEmpty) return;
    _retireTimer = Timer(widget.retireDelay, () {
      _retireTimer = null;
      if (!mounted || _retiringTabs.isEmpty) return;
      final firstKey = _retiringTabs.keys.first;
      setState(() {
        _retiringTabs.remove(firstKey);
      });
      if (_retiringTabs.isNotEmpty) {
        _scheduleNextRetirement();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        for (final tab in widget.tabs)
          if (!tab.isEmpty && _mountedIds.contains(tab.id))
            Offstage(
              key: ValueKey(tab.id),
              offstage: tab.id != widget.visibleId,
              child: ExcludeFocus(
                excluding: tab.id != widget.visibleId,
                child: _TabView<C>(
                  tab: tab,
                  navigation: widget.navigation,
                  buildView: widget.buildView,
                ),
              ),
            ),
        for (final entry in _retiringTabs.entries)
          Offstage(
            key: ValueKey(entry.key),
            offstage: true,
            child: ExcludeFocus(
              excluding: true,
              child: _TabView<C>(
                tab: entry.value,
                navigation: widget.navigation,
                buildView: widget.buildView,
              ),
            ),
          ),
      ],
    );
  }
}

class _TabView<C extends Object> extends StatefulWidget {
  const _TabView({
    required this.tab,
    required this.navigation,
    required this.buildView,
  });
  final BrowserTab tab;
  final TabNavigation<C> navigation;
  final Widget Function(TabMount<C>) buildView;

  @override
  State<_TabView<C>> createState() => _TabViewState<C>();
}

class _TabViewState<C extends Object> extends State<_TabView<C>> {
  late final _mount = widget.navigation.mount(widget.tab);
  // Settings, handlers and initial scripts belong to this platform view. Do
  // not rebuild them on every keystroke, progress event, switch or reorder.
  late final Widget _view = widget.buildView(_mount);
  @override
  Widget build(BuildContext context) => _view;
  @override
  void dispose() {
    _mount.detach();
    super.dispose();
  }
}
