import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/core/theme/makaw_theme.dart';
import 'package:makaw/features/browser/application/browser_viewport_policy.dart';
import 'package:makaw/features/browser/presentation/pages/browser_active_page.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('BR1-VIEWPORT — Browser viewport insets & scroll dock hysteresis', () {
    test('BrowserViewportMetrics computes exact non-overlapping top/bottom padding across states', () {
      // Mobile browsing with dock visible -> header (52) + dock (52)
      expect(
        BrowserViewportMetrics.computeWebViewPadding(
          isFullscreen: false,
          isRootHomeSurface: false,
          isBrowsing: true,
          isDesktop: false,
          showDock: true,
        ),
        const EdgeInsets.only(top: kBrowserMobileHeaderHeight, bottom: kBrowserDockHeight),
      );

      // Mobile browsing when dock is hidden by scroll or keyboard -> bottom drops to 0
      final keyboardDockVisible = BrowserViewportMetrics.shouldShowMobileDock(
        isDesktop: false,
        isFullscreen: false,
        dockVisibleByScroll: true,
        keyboardInsetBottom: 280,
      );
      expect(keyboardDockVisible, isFalse);
      expect(
        BrowserViewportMetrics.computeWebViewPadding(
          isFullscreen: false,
          isRootHomeSurface: false,
          isBrowsing: true,
          isDesktop: false,
          showDock: keyboardDockVisible,
        ),
        const EdgeInsets.only(top: kBrowserMobileHeaderHeight, bottom: 0),
      );

      // Desktop browsing -> header (48), no bottom dock
      expect(
        BrowserViewportMetrics.computeWebViewPadding(
          isFullscreen: false,
          isRootHomeSurface: false,
          isBrowsing: true,
          isDesktop: true,
          showDock: false,
        ),
        const EdgeInsets.only(top: kBrowserDesktopHeaderHeight, bottom: 0),
      );

      // Fullscreen & Makaw Home -> zero browser padding
      expect(
        BrowserViewportMetrics.computeWebViewPadding(
          isFullscreen: true,
          isRootHomeSurface: false,
          isBrowsing: true,
          isDesktop: false,
          showDock: false,
        ),
        EdgeInsets.zero,
      );
      expect(
        BrowserViewportMetrics.computeWebViewPadding(
          isFullscreen: false,
          isRootHomeSurface: true,
          isBrowsing: true,
          isDesktop: false,
          showDock: true,
        ),
        EdgeInsets.zero,
      );
    });

    test('BrowserDockScrollController prevents bottom-of-page zero-delta popup and micro-jitter flaps', () {
      final ctrl = BrowserDockScrollController();
      expect(ctrl.dockVisible, isTrue);

      // Initial anchor at y=100
      expect(ctrl.onScroll(tabId: 1, y: 100), isFalse);
      // Small 10px downward jitter -> stays visible (< 28dp threshold)
      expect(ctrl.onScroll(tabId: 1, y: 110), isFalse);
      expect(ctrl.dockVisible, isTrue);

      // Intentional downward scroll past 28dp -> hides dock
      expect(ctrl.onScroll(tabId: 1, y: 140), isTrue);
      expect(ctrl.dockVisible, isFalse);

      // Horizontal pan or bottom bounce with delta == 0 (y stayed 140) -> MUST remain hidden!
      expect(ctrl.onScroll(tabId: 1, y: 140), isFalse);
      expect(ctrl.dockVisible, isFalse);

      // Per-tab isolation: switch to tab 2 at y=500 -> does not flap dock using tab 1's delta
      expect(ctrl.onScroll(tabId: 2, y: 500), isFalse);
      expect(ctrl.dockVisible, isFalse);

      // Small 8px upward bump -> stays hidden (< 20dp threshold)
      expect(ctrl.onScroll(tabId: 2, y: 492), isFalse);
      expect(ctrl.dockVisible, isFalse);

      // Intentional upward scroll >= 20dp -> shows dock again
      expect(ctrl.onScroll(tabId: 2, y: 465), isTrue);
      expect(ctrl.dockVisible, isTrue);

      // Hide again, then jump near top (y <= 6) -> always reveals dock
      ctrl.onScroll(tabId: 2, y: 500);
      expect(ctrl.dockVisible, isFalse);
      expect(ctrl.onScroll(tabId: 2, y: 0), isTrue);
      expect(ctrl.dockVisible, isTrue);
    });

    testWidgets('BrowserActivePage bottom dock fits 360x640 (1.3x text scale) & 780x360 with zero overlap', (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final webviewKey = GlobalKey();
      final padding = BrowserViewportMetrics.computeWebViewPadding(
        isFullscreen: false,
        isRootHomeSurface: false,
        isBrowsing: true,
        isDesktop: false,
        showDock: true,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: MakawTheme.materialDarkTheme,
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(360, 640),
              textScaler: TextScaler.linear(1.3),
            ),
            child: Scaffold(
              body: Stack(
                children: [
                  Padding(
                    padding: padding,
                    child: Container(key: webviewKey, color: Colors.blueGrey),
                  ),
                  Column(
                    children: [
                      const SizedBox(height: kBrowserMobileHeaderHeight),
                      Expanded(
                        child: BrowserActivePage(
                          tabCount: 99,
                          showDock: true,
                          canGoBack: true,
                          canGoForward: true,
                          onBack: () {},
                          onForward: () {},
                          onHome: () {},
                          onTabs: () {},
                          onMenu: () {},
                          onStop: () {},
                          onReload: () {},
                          onMediaTap: () {},
                          onAi: () {},
                          child: const SizedBox.shrink(),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      final webRect = tester.getRect(find.byKey(webviewKey));
      final tabCounterRect = tester.getRect(find.text('99'));
      final backIconRect = tester.getRect(find.byIcon(Icons.arrow_back_ios_new_rounded));
      final menuIconRect = tester.getRect(find.byIcon(Icons.more_horiz));

      // Header band matches kBrowserMobileHeaderHeight and WebView ends strictly
      // above the bottom dock (0.0px occlusion).
      expect(webRect.top, closeTo(kBrowserMobileHeaderHeight, 0.01));
      expect(webRect.bottom, closeTo(640 - kBrowserDockHeight, 0.01));
      expect(tabCounterRect.top, greaterThanOrEqualTo(webRect.bottom));
      expect(backIconRect.left, greaterThanOrEqualTo(0));
      expect(menuIconRect.right, lessThanOrEqualTo(360));

      // Check 780x360 landscape with 0 overflow.
      tester.view.physicalSize = const Size(780, 360);
      await tester.pumpWidget(
        MaterialApp(
          theme: MakawTheme.materialLightTheme,
          home: Scaffold(
            body: BrowserActivePage(
              tabCount: 12,
              showDock: true,
              canGoBack: true,
              canGoForward: false,
              onBack: () {},
              onForward: () {},
              onHome: () {},
              onTabs: () {},
              onMenu: () {},
              onStop: () {},
              onReload: () {},
              onMediaTap: () {},
              onAi: () {},
              child: const SizedBox.shrink(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });
}
