import 'package:flutter/widgets.dart';

/// Shared exact dimensions & scroll-visibility policy for Makaw's Browser chrome
/// (`BR1-VIEWPORT`). Keeping rendered bar heights and WebView insets coupled to
/// these constants guarantees the top bar and bottom dock never occlude page
/// content or trap scrolling at the bottom of pages (e.g., GitHub).
const double kBrowserMobileHeaderHeight = 52.0;
const double kBrowserDesktopHeaderHeight = 48.0;
const double kBrowserDockHeight = 52.0;

class BrowserViewportMetrics {
  BrowserViewportMetrics._();

  static EdgeInsets computeWebViewPadding({
    required bool isFullscreen,
    required bool isRootHomeSurface,
    required bool isBrowsing,
    required bool isDesktop,
    required bool showDock,
  }) {
    if (isFullscreen || isRootHomeSurface || !isBrowsing) {
      return EdgeInsets.zero;
    }
    final top = isDesktop ? kBrowserDesktopHeaderHeight : kBrowserMobileHeaderHeight;
    final bottom = showDock ? kBrowserDockHeight : 0.0;
    return EdgeInsets.only(top: top, bottom: bottom);
  }

  static bool shouldShowMobileDock({
    required bool isDesktop,
    required bool isFullscreen,
    required bool dockVisibleByScroll,
    required double keyboardInsetBottom,
  }) {
    return !isDesktop &&
        !isFullscreen &&
        dockVisibleByScroll &&
        keyboardInsetBottom <= 0;
  }
}

/// Hysteresis controller for the Browser bottom dock on mobile scroll events.
class BrowserDockScrollController {
  static const double hideThresholdPx = 28.0;
  static const double showThresholdPx = 20.0;
  static const double topAlwaysShowPx = 6.0;

  final Map<int, double> _lastYByTab = {};
  double _accumulatedDelta = 0.0;
  bool dockVisible = true;

  /// Updates dock visibility from a WebView vertical scroll offset [y].
  /// Returns true if [dockVisible] changed.
  bool onScroll({required int tabId, required double y}) {
    final prev = _lastYByTab[tabId];
    _lastYByTab[tabId] = y;

    if (y <= topAlwaysShowPx) {
      _accumulatedDelta = 0.0;
      if (!dockVisible) {
        dockVisible = true;
        return true;
      }
      return false;
    }

    if (prev == null) {
      return false;
    }

    final delta = y - prev;
    if (delta == 0) {
      // Ignore horizontal scroll / bottom-clamped bounces with zero vertical delta.
      return false;
    }

    if ((delta > 0 && _accumulatedDelta < 0) ||
        (delta < 0 && _accumulatedDelta > 0)) {
      _accumulatedDelta = 0.0;
    }
    _accumulatedDelta += delta;

    if (dockVisible && _accumulatedDelta >= hideThresholdPx) {
      dockVisible = false;
      _accumulatedDelta = 0.0;
      return true;
    }
    if (!dockVisible && _accumulatedDelta <= -showThresholdPx) {
      dockVisible = true;
      _accumulatedDelta = 0.0;
      return true;
    }
    return false;
  }

  void resetForNavigation({int? tabId}) {
    _accumulatedDelta = 0.0;
    dockVisible = true;
    if (tabId != null) {
      _lastYByTab.remove(tabId);
    }
  }

  void removeTab(int tabId) {
    _lastYByTab.remove(tabId);
  }
}
