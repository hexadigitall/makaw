import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/features/browser/application/browser_navigation_policy.dart';
import 'package:makaw/features/browser/data/services/ad_blocker_service.dart';
import 'package:makaw/features/browser/data/services/content_blocker_service.dart';
import 'package:makaw/features/browser/presentation/pages/browser_active_page.dart';
import 'package:makaw/features/browser/presentation/pages/browser_new_tab_view.dart';
import 'package:makaw/features/browser/presentation/pages/tab_tray_page.dart';
import 'package:makaw/main.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

class _NavPlatform extends InAppWebViewPlatform {
  @override
  PlatformInAppWebViewController createPlatformInAppWebViewControllerStatic() =>
      _NavController();

  @override
  PlatformInAppWebViewWidget createPlatformInAppWebViewWidget(
    PlatformInAppWebViewWidgetCreationParams params,
  ) => _NavView(params);
}

class _NavController extends PlatformInAppWebViewController {
  _NavController()
    : super.implementation(
        const PlatformInAppWebViewControllerCreationParams(id: 1),
      );

  final loadedUrls = <String>[];
  WebUri? currentUrl;

  @override
  Future<String> getDefaultUserAgent() async => '';

  @override
  Future<WebUri?> getUrl() async => currentUrl;

  @override
  Future<void> loadUrl({
    required URLRequest urlRequest,
    Uri? iosAllowingReadAccessTo,
    WebUri? allowingReadAccessTo,
  }) async {
    final u = urlRequest.url?.toString() ?? '';
    if (u.isNotEmpty) {
      loadedUrls.add(u);
      currentUrl = urlRequest.url;
    }
  }

  @override
  void addJavaScriptHandler({
    required String handlerName,
    required JavaScriptHandlerCallback callback,
  }) {}

  @override
  void dispose({bool isKeepAlive = false}) {}
}

class _NavView extends PlatformInAppWebViewWidget {
  _NavView(super.params) : super.implementation();

  final controller = _NavController();
  bool _attached = false;

  @override
  T controllerFromPlatform<T>(PlatformInAppWebViewController controller) =>
      InAppWebViewController.fromPlatform(platform: controller) as T;

  @override
  Widget build(BuildContext context) {
    if (!_attached) {
      _attached = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted) {
          params.onWebViewCreated?.call(
            controllerFromPlatform<InAppWebViewController>(controller),
          );
        }
      });
    }
    return const SizedBox.expand();
  }

  @override
  void dispose() => controller.dispose();
}

Future<_NavView> _openBrowserAt(WidgetTester tester, String initialUrl) async {
  SharedPreferences.setMockInitialValues({});
  FlutterSecureStorage.setMockInitialValues({});
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(840, 900);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  final previousFactory = databaseFactoryOrNull;
  databaseFactoryOrNull = databaseFactorySqflitePlugin;
  final channels = <String, Future<Object?> Function(MethodCall)>{
    'com.tekartik.sqflite': (_) => Completer<Object?>().future,
    'plugins.flutter.io/path_provider': (_) => Completer<Object?>().future,
    'com.hexadigitall.makaw/system': (_) async => null,
    'flutter.baseflow.com/permissions/methods': (_) async => 1,
    'dev.fluttercommunity.plus/package_info': (_) async => {
      'appName': 'Makaw',
      'packageName': 'com.hexadigitall.makaw',
      'version': '1.0.6',
      'buildNumber': '2106',
    },
  };
  final messenger = tester.binding.defaultBinaryMessenger;
  channels.forEach(
    (name, handler) =>
        messenger.setMockMethodCallHandler(MethodChannel(name), handler),
  );
  addTearDown(() {
    for (final name in channels.keys) {
      messenger.setMockMethodCallHandler(MethodChannel(name), null);
    }
    databaseFactoryOrNull = previousFactory;
  });

  await tester.pumpWidget(const ProviderScope(child: MakawApp()));
  await tester.pumpAndSettle();
  await tester.pump(const Duration(seconds: 3));
  await tester.pumpAndSettle();
  await tester.ensureVisible(find.text('Web Browser'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Web Browser'));
  await tester.pumpAndSettle();
  tester
      .widget<BrowserNewTabView>(find.byType(BrowserNewTabView))
      .onNavigate(initialUrl);
  await tester.pumpAndSettle();
  final view =
      tester.widget<InAppWebView>(find.byType(InAppWebView)).platform as _NavView;
  view.controller.currentUrl = WebUri(initialUrl);
  view.controller.loadedUrls.clear();
  return view;
}

void main() {
  setUpAll(() {
    InAppWebViewPlatform.instance = _NavPlatform();
    // Host-runnable widget tests must exercise the mobile shell: on a
    // desktop host PlatformPaths.isDesktop would select the desktop tree.
    MakawHome.debugForceDesktopBrowser = false;
  });
  tearDownAll(() => MakawHome.debugForceDesktopBrowser = null);

  group('SH1-R1 URL classification & shield compatibility', () {
    test('benign guide and article paths are never misclassified as malware or blocked redirects', () {
      final cb = ContentBlockerService();
      final ab = AdBlockerService();

      const benignUrls = [
        'https://library.example.test/books/gardening',
        'https://library.example.test/guides/malware-prevention',
        'https://library.example.test/guides/ransomware-recovery',
        'https://library.example.test/articles/trojan-horse-history',
        'https://library.example.test/math/poker-probability',
        'http://127.0.0.1:8788/guides/malware-prevention',
      ];

      for (final url in benignUrls) {
        expect(cb.shouldBlockUrl(url), isFalse, reason: 'ContentBlocker blocked $url');
        expect(BrowserNavigationPolicy.isBlockedRedirect(url), isFalse, reason: 'Redirect filter blocked $url');
        final nav = BrowserNavigationPolicy.decideMainNavigation(
          targetUrl: url,
          currentUrl: 'https://library.example.test/',
          contentBlocked: cb.shouldBlockUrl(url),
          adBlocked: ab.isBlocked(url),
        );
        expect(nav.action, MainNavigationAction.allow, reason: 'Main nav blocked $url');
        expect(
          BrowserNavigationPolicy.shouldAbortLoadStart(
            url: url,
            contentBlocked: cb.shouldBlockUrl(url),
            adBlocked: ab.isBlocked(url),
          ),
          isFalse,
          reason: 'onLoadStart aborted $url',
        );
      }
    });

    test('known ad/spam hosts and executable query traps remain blocked', () {
      final cb = ContentBlockerService();
      expect(cb.shouldBlockUrl('https://cdn.popads.net/pop.js'), isTrue);
      expect(cb.shouldBlockUrl('https://evil.example/dropper.exe?id=1'), isTrue);
      expect(BrowserNavigationPolicy.isBlockedRedirect('https://promo.isatissalaam.cyou/go'), isTrue);
      expect(BrowserNavigationPolicy.isBlockedRedirect('https://tracker.adsterra.com/click'), isTrue);
      expect(BrowserNavigationPolicy.isBlockedRedirect('https://bet9ja.promo.example/join'), isTrue);
    });
  });

  group('SH1-R1 createWindow & download-journey ownership', () {
    test('download journeys and brand-mirror TLDs stay in the current tab instead of spawning extra tabs', () {
      final cases = <(String, String)>[
        ('https://naijaprey.tv/movie-page/', 'https://naijaprey.net/movie-download/'),
        ('https://naijaprey.net/movie-download/', 'https://downloadwella.com/abc12345'),
        ('https://downloadwella.com/abc12345', 'https://cdn4.files.example/video.mp4'),
        ('https://o2tvseries.com/show/', 'https://o2tvseries4u.com/show/season-1/'),
        ('https://example.org/page', 'https://example.org/download/report.pdf'),
      ];

      for (final (from, to) in cases) {
        final decision = BrowserNavigationPolicy.decideCreateWindow(
          targetUrl: to,
          currentUrl: from,
          inFront: true,
          hasGesture: true,
          contentBlocked: false,
          adBlocked: false,
        );
        expect(
          decision.action,
          CreateWindowActionKind.loadInCurrentTab,
          reason: 'Expected $from -> $to to stay in current tab, got ${decision.action} (${decision.reason})',
        );
      }

      // Explicit WebView download hint always stays in the current tab.
      final dlHint = BrowserNavigationPolicy.decideCreateWindow(
        targetUrl: 'https://cdn.example.org/blob/12345',
        currentUrl: 'https://site.example.org/item',
        inFront: true,
        hasGesture: true,
        contentBlocked: false,
        adBlocked: false,
        shouldPerformDownload: true,
      );
      expect(dlHint.action, CreateWindowActionKind.loadInCurrentTab);
    });

    test('legitimate links stay in current tab without spawning extra tabs; hijacked/blank/unrequested windows are denied', () {
      final targetBlankLink = BrowserNavigationPolicy.decideCreateWindow(
        targetUrl: 'http://127.0.0.1:8788/requested-tab',
        currentUrl: 'http://127.0.0.1:8788/windows',
        inFront: true,
        hasGesture: true,
        contentBlocked: false,
        adBlocked: false,
        lastTappedHref: 'http://127.0.0.1:8788/requested-tab',
        lastTapWasLink: true,
      );
      expect(targetBlankLink.action, CreateWindowActionKind.loadInCurrentTab);

      final hijackMismatch = BrowserNavigationPolicy.decideCreateWindow(
        targetUrl: 'https://unknown-rotating-promo.example/offer',
        currentUrl: 'https://news.example.org/article',
        inFront: true,
        hasGesture: true,
        contentBlocked: false,
        adBlocked: false,
        lastTappedHref: 'https://news.example.org/next-page',
        lastTapWasLink: true,
      );
      expect(hijackMismatch.action, CreateWindowActionKind.deny);
      expect(hijackMismatch.reason, 'unmatched-popup-hijack');

      // Android often reports a gesture without the page-side tap observer
      // (site shield off, trusted host, or scripted window.open). Route the
      // window into the active tab instead of turning the request into a dead
      // popup; known spam hosts are still denied above.
      final whitespacePopup = BrowserNavigationPolicy.decideCreateWindow(
        targetUrl: 'https://unknown-rotating-promo.example/offer',
        currentUrl: 'https://news.example.org/article',
        inFront: true,
        hasGesture: true,
        contentBlocked: false,
        adBlocked: false,
        lastTappedHref: null,
        lastTapWasLink: null,
      );
      expect(whitespacePopup.action, CreateWindowActionKind.loadInCurrentTab);

      // Android may omit the gesture bit entirely for a real tapped link.
      final missingGestureWithTap = BrowserNavigationPolicy.decideCreateWindow(
        targetUrl: 'https://github.com/owner/repo',
        currentUrl: 'https://github.com/',
        inFront: true,
        hasGesture: null,
        contentBlocked: false,
        adBlocked: false,
        lastTappedHref: 'https://github.com/owner/repo',
        lastTapWasLink: true,
      );
      expect(missingGestureWithTap.action, CreateWindowActionKind.loadInCurrentTab);

      final popupBlockingDisabled = BrowserNavigationPolicy.decideCreateWindow(
        targetUrl: 'https://unknown-rotating-promo.example/offer',
        currentUrl: 'https://news.example.org/article',
        inFront: true,
        hasGesture: false,
        contentBlocked: false,
        adBlocked: false,
        popupBlockingEnabled: false,
      );
      expect(popupBlockingDisabled.action, CreateWindowActionKind.loadInCurrentTab);
      expect(popupBlockingDisabled.reason, 'popup-blocking-disabled');

      final blank = BrowserNavigationPolicy.decideCreateWindow(
        targetUrl: 'about:blank',
        currentUrl: 'http://127.0.0.1:8788/windows',
        inFront: true,
        hasGesture: true,
        contentBlocked: false,
        adBlocked: false,
      );
      expect(blank.action, CreateWindowActionKind.deny);

      final noGesture = BrowserNavigationPolicy.decideCreateWindow(
        targetUrl: 'https://example.org/popup',
        currentUrl: 'https://example.org/',
        inFront: true,
        hasGesture: false,
        contentBlocked: false,
        adBlocked: false,
      );
      expect(noGesture.action, CreateWindowActionKind.deny);

      final backgroundTab = BrowserNavigationPolicy.decideCreateWindow(
        targetUrl: 'https://example.org/popup',
        currentUrl: 'https://example.org/',
        inFront: false,
        hasGesture: true,
        contentBlocked: false,
        adBlocked: false,
      );
      expect(backgroundTab.action, CreateWindowActionKind.deny);
    });

    test('popunder-hijacked taps complete their intended navigation (thenkiri-class)', () {
      // The crudychello popunder script host is a blocked redirect/subresource.
      expect(BrowserNavigationPolicy.isBlockedRedirect('https://dd.crudychello.com/r8dIjHJIghw0c/139153'), isTrue);
      expect(
        BrowserNavigationPolicy.isBlockedSubresource(
          requestUrl: 'https://dd.crudychello.com/r8dIjHJIghw0c/139153',
          currentUrl: 'https://thenkiri.com/the-plague-2025-download-hollywood-movie/',
          isForMainFrame: false,
          contentBlocked: false,
          adBlocked: false,
        ),
        isTrue,
      );
      // Brand mirror with a prefixed stem (thenkiri.com -> nkiri.ink) is same brand.
      expect(BrowserNavigationPolicy.isSameBrandMirror('https://thenkiri.com/', 'https://nkiri.ink/tag/action'), isTrue);
      expect(BrowserNavigationPolicy.isSameBrandMirror('https://nkiri.ink/', 'https://thenkiri.com/category/international/'), isTrue);
      // The tapped download-locker link itself is never blocked as a redirect.
      expect(BrowserNavigationPolicy.isBlockedRedirect('https://downloadwella.com/7qu3gs80ya1f/The.Plague.mkv.html'), isFalse);
      final mainNav = BrowserNavigationPolicy.decideMainNavigation(
        targetUrl: 'https://downloadwella.com/7qu3gs80ya1f/The.Plague.mkv.html',
        currentUrl: 'https://thenkiri.com/the-plague-2025-download-hollywood-movie/',
        contentBlocked: false,
        adBlocked: false,
      );
      expect(mainNav.action, MainNavigationAction.allow);
      // The guard completes a suppressed same-tab tap navigation when it
      // blocks the piggyback popup, without ever cancelling clicks itself.
      final script = BrowserNavigationPolicy.buildNavigationGuardScript();
      expect(script, contains('_completeSuppressedNav'));
      expect(script, contains('window.location.href = href'));
      // Delayed popunders (past the 400ms tap window) must still complete.
      expect(script, contains('sameTabHref'));
      expect(script, contains('< 2500'));
      // Popunders that bypass window.open entirely (captured reference /
      // iframe) are caught by the deferred suppressed-navigation check.
      expect(script, contains('_scheduleSuppressedNavCheck'));
      expect(script, contains('defaultPrevented'));
      expect(script, contains("'crudychello'"));
      expect(script, isNot(contains('preventDefault')));
      expect(script, isNot(contains('stopPropagation')));
      // The guard must be injected into the page main world: Android
      // document-start user scripts run isolated and were verified on
      // device to leave window.open unwrapped in the page world.
      final mainSrc = File('lib/main.dart').readAsStringSync();
      expect(mainSrc, contains('_injectNavigationGuardScript(ctrl)'));
      expect(mainSrc, contains('_injectNavigationGuardScript(InAppWebViewController'));
      expect(mainSrc, isNot(contains("UserScript(source: _checkedScript('anti-tapjack'")));
      // Round-2: anchor-as-button register controls, tabnabbing guard,
      // bookmark-backed suggestions, and password-focus surfacing.
      expect(script, contains('a[onclick]'));
      expect(script, contains('document.hidden'));
      expect(mainSrc, contains('_fetchBookmarkSuggestions'));
      expect(mainSrc, contains('passwordFormFocus'));
      expect(mainSrc, contains('_injectPasswordFocusWatcher'));
    });

    test('navigation guard script uses passive observation without capture-phase click blocking or site hacks', () {
      final script = BrowserNavigationPolicy.buildNavigationGuardScript();
      expect(script, isNot(contains('o2tvseries')));
      expect(script, isNot(contains('preventDefault')));
      expect(script, isNot(contains('stopPropagation')));
      expect(script, contains('passive: true'));
      expect(script, contains('_lastSameTabClick'));
      expect(script, contains('__makawLastTap'));
      expect(script, contains('HTMLAnchorElement.prototype.click'));
      expect(script, contains('MutationObserver'));
    });

    test('isBlockedSubresource neutralizes rotating ad/popup scripts while preserving main frame & trusted hosts', () {
      expect(
        BrowserNavigationPolicy.isBlockedSubresource(
          requestUrl: 'https://surmounttemperbooklet.com/b7f9556596cfd45b0ad7e777c81b69e0/invoke.js',
          currentUrl: 'https://o2tvseries4u.com/',
          isForMainFrame: false,
          contentBlocked: false,
          adBlocked: false,
        ),
        isTrue,
      );
      expect(
        BrowserNavigationPolicy.isBlockedSubresource(
          requestUrl: 'https://unknown-rotating-ad.example/abc123def45678901234567890123456/invoke.js',
          currentUrl: 'https://o2tvseries4u.com/',
          isForMainFrame: false,
          contentBlocked: false,
          adBlocked: false,
        ),
        isTrue,
      );
      expect(
        BrowserNavigationPolicy.isBlockedSubresource(
          requestUrl: 'https://new-ad-domain.example/deliver/js/42a8969ebde1ca1',
          currentUrl: 'https://o2tvseries4u.com/',
          isForMainFrame: false,
          contentBlocked: false,
          adBlocked: false,
        ),
        isTrue,
      );
      expect(
        BrowserNavigationPolicy.isBlockedSubresource(
          requestUrl: 'https://dl.zentrova.dev/p.js',
          currentUrl: 'https://o2tvseries4u.com/The-Rainmaker/Season-02/index.html',
          isForMainFrame: false,
          contentBlocked: false,
          adBlocked: false,
        ),
        isTrue,
      );
      expect(
        BrowserNavigationPolicy.isBlockedSubresource(
          requestUrl: 'https://excavatenearbywand.com/on.js',
          currentUrl: 'https://o2tvseries4u.com/The-Rainmaker/Season-02/Episode-08/index.html',
          isForMainFrame: false,
          contentBlocked: false,
          adBlocked: false,
        ),
        isTrue,
      );
      expect(
        BrowserNavigationPolicy.isBlockedSubresource(
          requestUrl: 'https://o2tvseries4u.com/app.js',
          currentUrl: 'https://o2tvseries4u.com/',
          isForMainFrame: false,
          contentBlocked: true,
          adBlocked: true,
        ),
        isFalse,
      );
      expect(
        BrowserNavigationPolicy.isBlockedSubresource(
          requestUrl: 'https://cse.google.com/cse.js?cx=123',
          currentUrl: 'https://o2tvseries4u.com/',
          isForMainFrame: false,
          contentBlocked: true,
          adBlocked: true,
        ),
        isFalse,
      );
      expect(
        BrowserNavigationPolicy.isBlockedSubresource(
          requestUrl: 'https://example.org/page',
          currentUrl: 'https://o2tvseries4u.com/',
          isForMainFrame: true,
          contentBlocked: true,
          adBlocked: true,
        ),
        isFalse,
      );

      final mainSrc = File('lib/main.dart').readAsStringSync();
      expect(mainSrc, contains('useShouldInterceptRequest: true'));
      expect(mainSrc, contains('shouldInterceptRequest:'));
    });

    testWidgets('real WebView onCreateWindow returns false and keeps legitimate links in-tab without spawning extra tabs', (tester) async {
      final view = await _openBrowserAt(tester, 'https://naijaprey.tv/post/');
      final ctrl = view.controllerFromPlatform<InAppWebViewController>(view.controller);
      final onCreateWindow = view.params.onCreateWindow!;

      int tabCount() {
        tester.widget<BrowserActivePage>(find.byType(BrowserActivePage)).onTabs();
        return 0;
      }

      // 1. Blank window denied cleanly with `false` (no leaked Android transport).
      final blankHandled = await onCreateWindow(
        ctrl,
        CreateWindowAction(
          windowId: 10,
          isForMainFrame: true,
          hasGesture: true,
          request: URLRequest(url: WebUri('about:blank')),
        ),
      );
      expect(blankHandled, isFalse);

      // 2. Unrequested popup (hasGesture: false) denied cleanly with `false`.
      final unrequested = await onCreateWindow(
        ctrl,
        CreateWindowAction(
          windowId: 11,
          isForMainFrame: true,
          hasGesture: false,
          request: URLRequest(url: WebUri('https://example.org/unrequested')),
        ),
      );
      expect(unrequested, isFalse);

      // 3. Download-journey mirror hop (naijaprey.tv -> naijaprey.net) stays in current tab!
      final mirrorHop = await onCreateWindow(
        ctrl,
        CreateWindowAction(
          windowId: 12,
          isForMainFrame: true,
          hasGesture: true,
          request: URLRequest(url: WebUri('https://naijaprey.net/download-file/')),
        ),
      );
      await tester.pump();
      expect(mirrorHop, isFalse);
      expect(view.controller.loadedUrls, ['https://naijaprey.net/download-file/']);

      // 4. Legitimate target="_blank" link also stays in current tab (no extra tab!).
      view.controller.currentUrl = WebUri('http://127.0.0.1:8788/windows');
      final inTabLink = await onCreateWindow(
        ctrl,
        CreateWindowAction(
          windowId: 13,
          isForMainFrame: true,
          hasGesture: true,
          request: URLRequest(url: WebUri('http://127.0.0.1:8788/requested-tab')),
        ),
      );
      await tester.pumpAndSettle();
      expect(inTabLink, isFalse);
      expect(
        view.controller.loadedUrls,
        contains('http://127.0.0.1:8788/requested-tab'),
      );

      // Verify still only 1 regular tab in the tab tray.
      tabCount();
      await tester.pumpAndSettle();
      expect(
        tester.widget<TabTrayPage>(find.byType(TabTrayPage)).tabs.length,
        1,
      );

      await tester.pumpWidget(const SizedBox.shrink());
    });
  });
}
