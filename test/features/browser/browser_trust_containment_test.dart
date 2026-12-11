import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/features/browser/presentation/pages/browser_new_tab_view.dart';
import 'package:makaw/core/ui/makaw_toast.dart';
import 'package:makaw/features/browser/presentation/pages/browser_active_page.dart';
import 'package:makaw/features/browser/presentation/pages/media_sniffer_page.dart';
import 'package:makaw/features/browser/presentation/pages/tab_tray_page.dart';
import 'package:makaw/features/browser/presentation/providers/download_manager_provider.dart';
import 'package:makaw/main.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

class _TabPlatform extends InAppWebViewPlatform {
  @override
  PlatformInAppWebViewController createPlatformInAppWebViewControllerStatic() =>
      _TabController();

  @override
  PlatformInAppWebViewWidget createPlatformInAppWebViewWidget(
    PlatformInAppWebViewWidgetCreationParams params,
  ) => _TabView(params);
}

class _TabController extends PlatformInAppWebViewController {
  _TabController()
    : super.implementation(
        const PlatformInAppWebViewControllerCreationParams(id: 1),
      );

  @override
  Future<String> getDefaultUserAgent() async => '';

  @override
  Future<void> loadUrl({
    required URLRequest urlRequest,
    Uri? iosAllowingReadAccessTo,
    WebUri? allowingReadAccessTo,
  }) async {}

  final handlers = <String, JavaScriptHandlerCallback>{};

  @override
  void addJavaScriptHandler({
    required String handlerName,
    required JavaScriptHandlerCallback callback,
  }) => handlers[handlerName] = callback;

  @override
  void dispose({bool isKeepAlive = false}) {}
}

class _TabView extends PlatformInAppWebViewWidget {
  _TabView(super.params) : super.implementation();

  final controller = _TabController();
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

const _fixture = 'https://127.0.0.1/browser-trust-fixture';

Future<_TabView> _openTab(
  WidgetTester tester, {
  required List<MethodCall> osPermissionCalls,
  Directory? downloadSandbox,
}) async {
  SharedPreferences.setMockInitialValues({
    if (downloadSandbox != null) 'download_location': downloadSandbox.path,
  });
  FlutterSecureStorage.setMockInitialValues({});
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(840, 900);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  final previousFactory = databaseFactoryOrNull;
  databaseFactoryOrNull = databaseFactorySqflitePlugin;
  final channels = <String, Future<Object?> Function(MethodCall)>{
    'com.tekartik.sqflite': (_) => Completer<Object?>().future,
    'plugins.flutter.io/path_provider':
        (call) async =>
            call.method == 'getApplicationDocumentsDirectory' &&
                    downloadSandbox != null
                ? downloadSandbox.path
                : await Completer<Object?>().future,
    'com.hexadigitall.makaw/system': (_) async => null,
    'flutter.baseflow.com/permissions/methods': (call) async {
      osPermissionCalls.add(call);
      // Pretend OS grants are available. That still is not consent for a site.
      if (call.method == 'requestPermissions') {
        return {for (final id in call.arguments as List<Object?>) id: 1};
      }
      return 1;
    },
    'dev.fluttercommunity.plus/package_info':
        (_) async => {
          'appName': 'Makaw',
          'packageName': 'com.hexadigitall.makaw',
          'version': '1.0.4',
          'buildNumber': '2104',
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
      .onNavigate(_fixture);
  await tester.pumpAndSettle();
  osPermissionCalls.clear();
  return _visibleEngine(tester);
}

_TabView _visibleEngine(WidgetTester tester) =>
    tester.widget<InAppWebView>(find.byType(InAppWebView)).platform as _TabView;

BrowserActivePage _browsingPage(WidgetTester tester) =>
    tester.widget<BrowserActivePage>(find.byType(BrowserActivePage));

Future<_TabView> _openIncognito(WidgetTester tester) async {
  _browsingPage(tester).onMenu();
  await tester.pumpAndSettle();
  await tester.tap(find.text('New Incognito'));
  await tester.pumpAndSettle();
  final field = find.widgetWithText(TextField, 'Search or type URL');
  tester.widget<TextField>(field).onSubmitted!('https://127.0.0.1/private');
  await tester.pumpAndSettle();
  final engine = _visibleEngine(tester);
  expect(engine.params.initialSettings?.incognito, isTrue);
  return engine;
}

Future<void> _switchToRegular(WidgetTester tester) async {
  _browsingPage(tester).onTabs();
  await tester.pumpAndSettle();
  final tray = tester.widget<TabTrayPage>(find.byType(TabTrayPage));
  tray.onSwitchTab(tray.tabs.singleWhere((tab) => !tab.incognito).id);
  tester.state<NavigatorState>(find.byType(Navigator).first).pop();
  await tester.pumpAndSettle();
  expect(_visibleEngine(tester).params.initialSettings?.incognito, isFalse);
}

InAppWebViewController _controller(_TabView engine) =>
    engine.controllerFromPlatform<InAppWebViewController>(engine.controller);

void main() {
  setUpAll(() {
    InAppWebViewPlatform.instance = _TabPlatform();
    MakawHome.debugForceDesktopBrowser = false;
  });
  tearDownAll(() => MakawHome.debugForceDesktopBrowser = null);

  testWidgets('the real browser tab does not override engine TLS validation', (
    tester,
  ) async {
    final tab = await _openTab(tester, osPermissionCalls: []);
    expect(tab.params.onReceivedServerTrustAuthRequest, isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'sites cannot request OS permissions or receive a resource grant',
    (tester) async {
      final osCalls = <MethodCall>[];
      final tab = await _openTab(tester, osPermissionCalls: osCalls);
      final controller = tab.controllerFromPlatform<InAppWebViewController>(
        tab.controller,
      );
      final request = tab.params.onPermissionRequest!;
      final responses = <PermissionResponse?>[];
      for (final (origin, resources) in [
        ('https://127.0.0.1', [PermissionResourceType.CAMERA]),
        ('https://127.0.0.1', [PermissionResourceType.MICROPHONE]),
        (
          'https://frame.invalid',
          [PermissionResourceType.CAMERA, PermissionResourceType.MICROPHONE],
        ),
        ('http://127.0.0.1', <PermissionResourceType>[]),
      ]) {
        responses.add(
          await tester.runAsync<PermissionResponse?>(
            () => request(
              controller,
              PermissionRequest(origin: WebUri(origin), resources: resources),
            ),
          ),
        );
      }
      expect(
        responses.map((r) => r?.action),
        everyElement(PermissionResponseAction.DENY),
      );
      expect(responses.map((r) => r?.resources), everyElement(isEmpty));
      expect(osCalls, isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'the browser tab disables the separate Android geolocation path',
    (tester) async {
      final tab = await _openTab(tester, osPermissionCalls: []);
      expect(tab.params.initialSettings?.geolocationEnabled, isFalse);
      expect(tab.params.onGeolocationPermissionsShowPrompt, isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets(
    'private native download uses private queue/storage and never enters regular queue or history',
    (tester) async {
      final sandbox = Directory.systemTemp.createTempSync('makaw_hm0_');
      addTearDown(() => sandbox.deleteSync(recursive: true));
      addTearDown(MakawToast.dismiss);
      final regular = await _openTab(
        tester,
        osPermissionCalls: [],
        downloadSandbox: sandbox,
      );
      final private = await _openIncognito(tester);
      final scope = ProviderScope.containerOf(
        tester.element(find.byType(MakawHome)),
      );
      final queue = scope.read(downloadServiceProvider)!..maxParallel = 0;
      await queue.ready;
      final privateRequest = DownloadStartRequest(
        url: WebUri('https://127.0.0.1/private-fixture.txt'),
        contentLength: 12,
      );
      await tester.runAsync(() async {
        private.params.onDownloadStartRequest!(
          _controller(private),
          privateRequest,
        );
        for (var i = 0; i < 40 && queue.privateDownloads.isEmpty; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 25));
        }
        await queue.flushHistory().timeout(const Duration(seconds: 5));
      });
      await tester.pump();
      expect(queue.downloads, isEmpty);
      expect(queue.privateDownloads.map((job) => job.url), [
        privateRequest.url.toString(),
      ]);
      expect(queue.privateDownloads.single.isPrivate, isTrue);
      final privateDir = Directory(
        p.join(sandbox.path, '.makaw_private_downloads'),
      );
      expect(File(p.join(privateDir.path, '.nomedia')).existsSync(), isTrue);
      final privateHistory = File(
        p.join(privateDir.path, '.private_downloads.json'),
      );
      expect(privateHistory.existsSync(), isTrue);
      final privateRows =
          jsonDecode(privateHistory.readAsStringSync()) as List<dynamic>;
      expect(privateRows.map((row) => row['url']), [
        privateRequest.url.toString(),
      ]);

      MakawToast.dismiss();
      await _switchToRegular(tester);
      final regularRequest = DownloadStartRequest(
        url: WebUri('https://127.0.0.1/regular-fixture.txt'),
        contentLength: 12,
      );
      await tester.runAsync(() async {
        regular.params.onDownloadStartRequest!(
          _controller(regular),
          regularRequest,
        );
        // This callback is void; let enqueue finish scheduling its real I/O.
        await Future<void>.delayed(Duration.zero);
        await queue.flushHistory().timeout(const Duration(seconds: 5));
      });
      expect(queue.downloads.map((job) => job.url), [
        regularRequest.url.toString(),
      ]);
      final history = File(p.join(sandbox.path, 'makaw_downloads.json'));
      final rows = jsonDecode(history.readAsStringSync()) as List<dynamic>;
      expect(rows.map((row) => row['url']), [regularRequest.url.toString()]);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'image long press from Incognito offers private save instead of public Download to device',
    (tester) async {
      final sandbox = Directory.systemTemp.createTempSync('makaw_hm0_img_');
      addTearDown(() {
        try {
          if (sandbox.existsSync()) sandbox.deleteSync(recursive: true);
        } catch (_) {}
      });
      addTearDown(MakawToast.dismiss);
      final regular = await _openTab(
        tester,
        osPermissionCalls: [],
        downloadSandbox: sandbox,
      );
      final scope = ProviderScope.containerOf(
        tester.element(find.byType(MakawHome)),
      );
      final queue = scope.read(downloadServiceProvider)!..maxParallel = 0;
      await queue.ready;

      final hit = InAppWebViewHitTestResult(
        type: InAppWebViewHitTestResultType.IMAGE_TYPE,
        extra: 'https://127.0.0.1/synthetic.png',
      );
      regular.params.onLongPressHitTestResult!(_controller(regular), hit);
      await tester.pumpAndSettle();
      expect(find.text('Download to device'), findsOneWidget);
      expect(find.text('Save privately'), findsNothing);
      tester.state<NavigatorState>(find.byType(Navigator).first).pop();
      await tester.pumpAndSettle();

      final private = await _openIncognito(tester);
      private.params.onLongPressHitTestResult!(_controller(private), hit);
      await tester.pumpAndSettle();
      expect(find.text('Download to device'), findsNothing);
      expect(find.text('Save privately'), findsOneWidget);

      final privateHistory = File(
        p.join(sandbox.path, '.makaw_private_downloads', '.private_downloads.json'),
      );
      await tester.tap(find.text('Save privately'));
      for (var i = 0; i < 40 && (!privateHistory.existsSync() || queue.privateDownloads.isEmpty); i++) {
        await tester.pump(const Duration(milliseconds: 25));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
      }
      await tester.pumpAndSettle();
      expect(privateHistory.existsSync(), isTrue);
      expect(queue.downloads, isEmpty);
      expect(queue.privateDownloads.map((job) => job.url), [
        'https://127.0.0.1/synthetic.png',
      ]);
      MakawToast.dismiss();
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'late Incognito Sniffer action stays isolated from regular tab results',
    (tester) async {
      addTearDown(MakawToast.dismiss);
      final regular = await _openTab(tester, osPermissionCalls: []);
      final private = await _openIncognito(tester);
      final openPrivateSniffer = _browsingPage(tester).onMediaTap;
      await _switchToRegular(tester);
      regular.controller.handlers['MakawDownloadChannel']!([
        jsonEncode({
          'url': 'https://127.0.0.1/regular.mp4',
          'filename': 'Regular fixture',
        }),
      ]);
      await tester.pump();
      openPrivateSniffer();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      // Late Incognito callback must never open the regular tab's media list.
      expect(find.byType(MediaSnifferPage), findsNothing);
      expect(private.controller.handlers, contains('MakawDownloadChannel'));
      expect(private.controller.handlers, contains('MakawMediaSnifferChannel'));
      MakawToast.dismiss();
      _browsingPage(tester).onMediaTap();
      await tester.pumpAndSettle();
      expect(find.byType(MediaSnifferPage), findsOneWidget);
      expect(find.text('Regular fixture'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
