import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/main.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

class _RestorePlatform extends InAppWebViewPlatform {
  @override
  PlatformInAppWebViewController createPlatformInAppWebViewControllerStatic() =>
      _RestoreController();

  @override
  PlatformInAppWebViewWidget createPlatformInAppWebViewWidget(
    PlatformInAppWebViewWidgetCreationParams params,
  ) => _RestoreView(params);
}

class _RestoreController extends PlatformInAppWebViewController {
  _RestoreController()
    : super.implementation(
        const PlatformInAppWebViewControllerCreationParams(id: 1),
      );

  @override
  Future<String> getDefaultUserAgent() async => '';

  @override
  Future<String?> getTitle() async => 'Restored Site';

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
  Future<dynamic> evaluateJavascript({
    required String source,
    ContentWorld? contentWorld,
  }) async => null;

  @override
  void dispose({bool isKeepAlive = false}) {}
}

class _RestoreView extends PlatformInAppWebViewWidget {
  _RestoreView(super.params) : super.implementation();

  final controller = _RestoreController();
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

void main() {
  setUpAll(() {
    InAppWebViewPlatform.instance = _RestorePlatform();
    MakawHome.debugForceDesktopBrowser = false;
  });
  tearDownAll(() => MakawHome.debugForceDesktopBrowser = null);

  testWidgets(
    'cold Browser session restore displays the restored site address in the URL bar immediately and across same-URL reload',
    (tester) async {
      const restoredUrl = 'https://docs.example.test/guide/start';
      SharedPreferences.setMockInitialValues({
        'last_view_mode': ViewMode.browsing.name,
        'last_browser_url': restoredUrl,
      });
      FlutterSecureStorage.setMockInitialValues({});
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(412, 900);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final previousFactory = databaseFactoryOrNull;
      databaseFactoryOrNull = databaseFactorySqflitePlugin;
      final channels = <String, Future<Object?> Function(MethodCall)>{
        'com.tekartik.sqflite': (_) => Completer<Object?>().future,
        'plugins.flutter.io/path_provider': (_) => Completer<Object?>().future,
        'com.hexadigitall.makaw/system': (_) async => null,
        'dev.fluttercommunity.plus/package_info':
            (_) async => {
              'appName': 'Makaw',
              'packageName': 'com.hexadigitall.makaw',
              'version': '1.0.5',
              'buildNumber': '2105',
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

      expect(find.byType(InAppWebView), findsOneWidget);
      expect(find.text('docs.example.test'), findsOneWidget);
      expect(find.text('Search or enter address'), findsNothing);

      // Same-URL onLoadStart (e.g. reload/initial page commit) keeps URL bar synced.
      final view =
          tester.widget<InAppWebView>(find.byType(InAppWebView)).platform
              as _RestoreView;
      await tester.runAsync(() async {
        view.params.onLoadStart?.call(
          view.controllerFromPlatform<InAppWebViewController>(view.controller),
          WebUri(restoredUrl),
        );
        await Future<void>.delayed(Duration.zero);
      });
      await tester.pumpAndSettle();
      expect(find.text('docs.example.test'), findsOneWidget);
      expect(find.text('Search or enter address'), findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
