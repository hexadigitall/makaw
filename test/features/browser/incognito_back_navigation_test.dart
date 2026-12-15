import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/features/browser/presentation/pages/browser_active_page.dart';
import 'package:makaw/features/browser/presentation/pages/browser_new_tab_view.dart';
import 'package:makaw/features/media/presentation/pages/media_library_page.dart';
import 'package:makaw/features/portal/presentation/pages/makaw_home_portal_page.dart';
import 'package:makaw/features/manager/presentation/pages/downloads_page.dart';
import 'package:makaw/core/services/privacy_gate_service.dart';
import 'package:makaw/main.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

class _NavBackPlatform extends InAppWebViewPlatform {
  @override
  PlatformInAppWebViewController createPlatformInAppWebViewControllerStatic() =>
      _NavBackController();

  @override
  PlatformInAppWebViewWidget createPlatformInAppWebViewWidget(
    PlatformInAppWebViewWidgetCreationParams params,
  ) => _NavBackView(params);
}

class _NavBackController extends PlatformInAppWebViewController {
  _NavBackController()
    : super.implementation(
        const PlatformInAppWebViewControllerCreationParams(id: 1),
      );

  @override
  Future<String> getDefaultUserAgent() async => '';

  @override
  Future<bool> canGoBack() async => false;

  @override
  Future<void> loadUrl({
    required URLRequest urlRequest,
    Uri? iosAllowingReadAccessTo,
    WebUri? allowingReadAccessTo,
  }) async {}

  @override
  void addJavaScriptHandler({
    required String handlerName,
    required JavaScriptHandlerCallback callback,
  }) {}

  @override
  void dispose({bool isKeepAlive = false}) {}
}

class _NavBackView extends PlatformInAppWebViewWidget {
  _NavBackView(super.params) : super.implementation();

  final controller = _NavBackController();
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

Future<List<String>> _bootApp(WidgetTester tester) async {
  SharedPreferences.setMockInitialValues({});
  FlutterSecureStorage.setMockInitialValues({});
  MakawHome.debugForceDesktopBrowser = false;
  addTearDown(() => MakawHome.debugForceDesktopBrowser = null);
  // PV3: incognito entry is privacy-gated; pre-unlock for navigation tests.
  privacyGateService.markUnlocked();
  addTearDown(privacyGateService.lockNow);
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(480, 960);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);

  final systemCalls = <String>[];
  final previousFactory = databaseFactoryOrNull;
  databaseFactoryOrNull = databaseFactorySqflitePlugin;
  final channels = <String, Future<Object?> Function(MethodCall)>{
    'com.tekartik.sqflite': (_) => Completer<Object?>().future,
    'plugins.flutter.io/path_provider': (_) => Completer<Object?>().future,
    'com.hexadigitall.makaw/system': (call) async {
      systemCalls.add(call.method);
      return null;
    },
    'flutter.baseflow.com/permissions/methods': (_) async => 1,
    'dev.fluttercommunity.plus/package_info': (_) async => {
      'appName': 'Makaw',
      'packageName': 'com.hexadigitall.makaw',
      'version': '1.0.7',
      'buildNumber': '2107',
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
  return systemCalls;
}

void main() {
  setUpAll(() => InAppWebViewPlatform.instance = _NavBackPlatform());

  testWidgets(
    'Private Browsing header Back and Android device Back return to Makaw Home instead of getting trapped or closing app',
    (tester) async {
      final systemCalls = await _bootApp(tester);
      expect(find.byType(MakawHomePortalPage), findsOneWidget);

      // 1. Open Private Browsing from Home callback (verifies _goIncognitoNtp creates an Incognito tab).
      tester
          .widget<MakawHomePortalPage>(find.byType(MakawHomePortalPage))
          .onToggleIncognito();
      await tester.pumpAndSettle();
      expect(find.text('Private Browsing'), findsOneWidget);
      expect(find.byType(MakawHomePortalPage), findsNothing);

      // 2. Tap header Back button on Private Browsing -> MUST reach real Makaw Home.
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      expect(find.byType(MakawHomePortalPage), findsOneWidget);
      expect(find.text('Private Browsing'), findsNothing);
      expect(systemCalls.where((c) => c == 'moveTaskToBack'), isEmpty);

      // 3. Re-enter Private Browsing -> trigger Android device Back -> MUST return to Makaw Home, NOT exit app.
      tester
          .widget<MakawHomePortalPage>(find.byType(MakawHomePortalPage))
          .onToggleIncognito();
      await tester.pumpAndSettle();
      expect(find.text('Private Browsing'), findsOneWidget);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(MakawHomePortalPage), findsOneWidget);
      expect(find.text('Private Browsing'), findsNothing);
      expect(systemCalls.where((c) => c == 'moveTaskToBack'), isEmpty);

      // 4. Tapping Web Browser on Makaw Home opens the REGULAR browser (never hijacked into Incognito).
      await tester.ensureVisible(find.text('Web Browser'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Web Browser'));
      await tester.pumpAndSettle();
      expect(find.byType(BrowserNewTabView), findsOneWidget);
      expect(find.text('Private Browsing'), findsNothing);

      // Navigate regular tab to a page, open Downloads from menu, press Back -> returns to Browser tab!
      tester
          .widget<BrowserNewTabView>(find.byType(BrowserNewTabView))
          .onNavigate('https://example.org/story');
      await tester.pumpAndSettle();
      expect(find.byType(BrowserActivePage), findsOneWidget);

      tester.widget<BrowserActivePage>(find.byType(BrowserActivePage)).onMenu();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Downloads'));
      await tester.pumpAndSettle();
      expect(find.byType(DownloadsPage), findsOneWidget);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(DownloadsPage), findsNothing);
      expect(find.byType(BrowserActivePage), findsOneWidget);
      expect(find.byType(MakawHomePortalPage), findsNothing);

      // 5. Device Back from Browser (no webview history) -> Makaw Home; device Back on Makaw Home -> moveTaskToBack.
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(MakawHomePortalPage), findsOneWidget);
      expect(systemCalls.where((c) => c == 'moveTaskToBack'), isEmpty);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(systemCalls.where((c) => c == 'moveTaskToBack').length, 1);

      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'Home -> Media Library transition never flashes Browser surface and hides bare refresh icon in header',
    (tester) async {
      await _bootApp(tester);
      expect(find.byType(MakawHomePortalPage), findsOneWidget);
      expect(find.byType(BrowserActivePage), findsNothing);
      expect(find.byType(BrowserNewTabView), findsNothing);

      tester
          .widget<MakawHomePortalPage>(find.byType(MakawHomePortalPage))
          .onNavigate('media');

      // Pump through the 200ms fade transition: Browser chrome must NEVER mount underneath.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.byType(BrowserActivePage), findsNothing);
      expect(find.byType(BrowserNewTabView), findsNothing);

      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byType(BrowserActivePage), findsNothing);
      expect(find.byType(BrowserNewTabView), findsNothing);
      expect(find.byType(MediaLibraryPage), findsOneWidget);

      await tester.pumpAndSettle();
      expect(find.byType(MediaLibraryPage), findsOneWidget);
      expect(find.byType(BrowserActivePage), findsNothing);
      expect(find.byType(BrowserNewTabView), findsNothing);

      // Media Library AppBar no longer renders a bare Browser-style refresh icon.
      expect(
        find.descendant(
          of: find.byType(AppBar),
          matching: find.byIcon(Icons.refresh_rounded),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: find.byType(AppBar),
          matching: find.byIcon(Icons.more_vert_rounded),
        ),
        findsOneWidget,
      );

      // Reverse fade back to Makaw Home must also stay isolated from Browser chrome.
      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 75));
      expect(find.byType(BrowserActivePage), findsNothing);
      expect(find.byType(BrowserNewTabView), findsNothing);

      await tester.pumpAndSettle();
      expect(find.byType(MediaLibraryPage), findsNothing);
      expect(find.byType(MakawHomePortalPage), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
