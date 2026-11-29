import 'package:flutter/widgets.dart';

import '../../application/tab_navigation.dart';
import '../../domain/entities/browser_tab.dart';

/// Blank tabs are Flutter surfaces only. Keep loaded views mounted but neither
/// hit-testable nor focusable behind another tab or an opaque landing page.
class TabViewport<C extends Object> extends StatelessWidget {
  const TabViewport({
    super.key,
    required this.tabs,
    required this.visibleId,
    required this.navigation,
    required this.buildView,
  });
  final List<BrowserTab> tabs;
  final int visibleId;
  final TabNavigation<C> navigation;
  final Widget Function(TabMount<C>) buildView;

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      for (final tab in tabs)
        if (!tab.isEmpty)
          Offstage(
            key: ValueKey(tab.id),
            offstage: tab.id != visibleId,
            child: ExcludeFocus(
              excluding: tab.id != visibleId,
              child: _TabView(
                tab: tab,
                navigation: navigation,
                buildView: buildView,
              ),
            ),
          ),
    ],
  );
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
