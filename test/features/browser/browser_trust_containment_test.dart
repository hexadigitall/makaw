import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/features/browser/presentation/pages/browser_new_tab_view.dart';
import 'package:makaw/main.dart';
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

  @override
  void addJavaScriptHandler({
    required String handlerName,
    required JavaScriptHandlerCallback callback,
  }) {}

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
}) async {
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
  await tester.tap(find.text('Web Browser'));
  await tester.pumpAndSettle();
  tester
      .widget<BrowserNewTabView>(find.byType(BrowserNewTabView))
      .onNavigate(_fixture);
  await tester.pumpAndSettle();
  osPermissionCalls.clear();
  return tester.widget<InAppWebView>(find.byType(InAppWebView)).platform
      as _TabView;
}

void main() {
  setUpAll(() => InAppWebViewPlatform.instance = _TabPlatform());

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
}
