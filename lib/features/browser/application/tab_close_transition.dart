import '../domain/entities/browser_tab.dart';

/// A single close command can come from the tray, desktop strip or shortcut.
/// ID zero means the regular landing page with no selected tab, not a new tab.
class TabCloseTransition {
  final List<BrowserTab> closed;
  final List<BrowserTab> remaining;
  final int activeId;

  final bool revealsRegularLanding;

  const TabCloseTransition._(
    this.closed,
    this.remaining,
    this.activeId,
    this.revealsRegularLanding,
  );

  factory TabCloseTransition(
    List<BrowserTab> tabs,
    int activeId,
    Set<int> ids,
  ) {
    final closed = <BrowserTab>[];
    final remaining = <BrowserTab>[];
    BrowserTab? closedActive;
    for (final tab in tabs) {
      if (ids.contains(tab.id)) {
        closed.add(tab);
        if (tab.id == activeId) closedActive = tab;
      } else {
        remaining.add(tab);
      }
    }
    if (closedActive != null) {
      final private = closedActive.incognito;
      final sameProfile = remaining.where((tab) => tab.incognito == private);
      // Closing the last private tab may return to regular browsing; closing
      // the last regular tab must never reveal a private page automatically.
      activeId =
          sameProfile.lastOrNull?.id ??
          (private ? remaining.lastOrNull?.id : null) ??
          0;
    }
    return TabCloseTransition._(
      closed,
      remaining,
      activeId,
      closed.isNotEmpty &&
          (remaining.isEmpty || (closedActive != null && activeId == 0)),
    );
  }
}
