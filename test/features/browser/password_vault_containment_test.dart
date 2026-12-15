import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart'
    hide AndroidOptions;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/features/browser/data/services/import_service.dart';
import 'package:makaw/features/browser/data/services/password_service.dart';
import 'package:makaw/features/browser/presentation/pages/browser_active_page.dart';
import 'package:makaw/features/browser/presentation/pages/browser_new_tab_view.dart';
import 'package:makaw/features/manager/presentation/pages/passwords_page.dart';
import 'package:makaw/main.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

class _VaultTabPlatform extends InAppWebViewPlatform {
  @override
  PlatformInAppWebViewController createPlatformInAppWebViewControllerStatic() =>
      _VaultTabController();

  @override
  PlatformInAppWebViewWidget createPlatformInAppWebViewWidget(
    PlatformInAppWebViewWidgetCreationParams params,
  ) => _VaultTabView(params);
}

class _VaultTabController extends PlatformInAppWebViewController {
  _VaultTabController()
    : super.implementation(
        const PlatformInAppWebViewControllerCreationParams(id: 1),
      );

  final handlers = <String, JavaScriptHandlerCallback>{};
  final evaluatedScripts = <String>[];

  @override
  Future<String> getDefaultUserAgent() async => '';

  @override
  Future<String?> getTitle() async => 'Fixture Login';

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
  }) => handlers[handlerName] = callback;

  @override
  Future<dynamic> evaluateJavascript({
    required String source,
    ContentWorld? contentWorld,
  }) async {
    evaluatedScripts.add(source);
    return null;
  }

  @override
  void dispose({bool isKeepAlive = false}) {}
}

class _VaultTabView extends PlatformInAppWebViewWidget {
  _VaultTabView(super.params) : super.implementation();

  final controller = _VaultTabController();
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

class _FaultySecureStorage extends FlutterSecureStorage {
  _FaultySecureStorage(Map<String, String> initial)
    : data = Map<String, String>.from(initial);

  final Map<String, String> data;
  final List<String> deletedKeys = [];
  final List<String> writtenKeys = [];
  bool Function(String key, String? value)? failWrite;

  @override
  Future<String?> read({
    required String key,
    IOSOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => data[key];

  @override
  Future<Map<String, String>> readAll({
    IOSOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => Map<String, String>.from(data);

  @override
  Future<void> write({
    required String key,
    required String? value,
    IOSOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (failWrite?.call(key, value) ?? false) {
      throw PlatformException(code: 'IO_FAIL', message: 'Simulated write fail');
    }
    writtenKeys.add(key);
    if (value == null) {
      data.remove(key);
    } else {
      data[key] = value;
    }
  }

  @override
  Future<void> delete({
    required String key,
    IOSOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    deletedKeys.add(key);
    data.remove(key);
  }
}

Map<String, String> _seededVaultStorage({bool includePin = true}) {
  final entry = PasswordEntry(
    id: 'legacy-1',
    url: 'https://127.0.0.1/login',
    domain: '127.0.0.1',
    username: 'qa-user@example.test',
    password: '  synthetic-secret-42  ',
    createdAt: DateTime.utc(2026, 11, 1),
    updatedAt: DateTime.utc(2026, 11, 1),
  );
  return {
    if (includePin) PasswordService.pinStorageKey: '2580',
    '${PasswordService.keyPrefix}legacy-1': jsonEncode(entry.toJson()),
  };
}

Future<_VaultTabView> _openBrowserTab(
  WidgetTester tester, {
  Map<String, String> secureStorage = const {},
}) async {
  passwordService.lock();
  addTearDown(passwordService.lock);
  SharedPreferences.setMockInitialValues({});
  FlutterSecureStorage.setMockInitialValues(secureStorage);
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
      .onNavigate('https://127.0.0.1/login');
  await tester.pumpAndSettle();
  return tester.widget<InAppWebView>(find.byType(InAppWebView)).platform
      as _VaultTabView;
}

BrowserActivePage _browsingPage(WidgetTester tester) =>
    tester.widget<BrowserActivePage>(find.byType(BrowserActivePage));

InAppWebViewController _controller(_VaultTabView engine) =>
    engine.controllerFromPlatform<InAppWebViewController>(engine.controller);

void main() {
  setUpAll(() {
    InAppWebViewPlatform.instance = _VaultTabPlatform();
    MakawHome.debugForceDesktopBrowser = false;
  });
  tearDownAll(() => MakawHome.debugForceDesktopBrowser = null);

  testWidgets(
    'tabs install only the passive focus observer and never expose credential channels or secrets',
    (tester) async {
      final regular = await _openBrowserTab(
        tester,
        secureStorage: _seededVaultStorage(),
      );
      expect(regular.controller.handlers, isNot(contains('PasswordSaveChannel')));
      expect(
        regular.controller.handlers,
        isNot(contains('PasswordAutofillChannel')),
      );
      expect(
        regular.controller.handlers,
        contains('MakawPasswordFieldFocused'),
      );
      await tester.runAsync(() async {
        regular.params.onLoadStop?.call(
          _controller(regular),
          WebUri('https://127.0.0.1/login'),
        );
        await Future<void>.delayed(Duration.zero);
      });
      await tester.pump();
      expect(
        regular.controller.evaluatedScripts.join('\n'),
        isNot(contains('password-save')),
      );
      expect(
        regular.controller.evaluatedScripts.join('\n'),
        isNot(contains('password-autofill')),
      );
      expect(
        regular.controller.evaluatedScripts.join('\n'),
        contains('MakawPasswordFieldFocused'),
      );
      expect(
        regular.controller.evaluatedScripts.join('\n'),
        isNot(contains('synthetic-secret-42')),
      );

      _browsingPage(tester).onMenu();
      await tester.pumpAndSettle();
      await tester.tap(find.text('New Incognito'));
      await tester.pumpAndSettle();
      final field = find.widgetWithText(TextField, 'Search or type URL');
      tester.widget<TextField>(field).onSubmitted!(
        'https://127.0.0.1/private-login',
      );
      await tester.pumpAndSettle();
      final privateTab =
          tester.widget<InAppWebView>(find.byType(InAppWebView)).platform
              as _VaultTabView;
      expect(privateTab.params.initialSettings?.incognito, isTrue);
      expect(
        privateTab.controller.handlers,
        isNot(contains('PasswordSaveChannel')),
      );
      expect(
        privateTab.controller.handlers,
        isNot(contains('PasswordAutofillChannel')),
      );
      expect(
        privateTab.controller.handlers,
        isNot(contains('MakawPasswordFieldFocused')),
      );
      await tester.runAsync(() async {
        privateTab.params.onLoadStop?.call(
          _controller(privateTab),
          WebUri('https://127.0.0.1/private-login'),
        );
        await Future<void>.delayed(Duration.zero);
      });
      await tester.pump();
      expect(
        privateTab.controller.evaluatedScripts.join('\n'),
        isNot(contains('password-save')),
      );
      expect(
        privateTab.controller.evaluatedScripts.join('\n'),
        isNot(contains('password-autofill')),
      );
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'Browser Settings Passwords opens locked PasswordsPage without disclosing entries',
    (tester) async {
      await _openBrowserTab(tester, secureStorage: _seededVaultStorage());
      _browsingPage(tester).onMenu();
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Settings'),
        200,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Passwords'));
      await tester.pumpAndSettle();
      expect(find.byType(PasswordsPage), findsOneWidget);
      expect(find.text('Passwords are locked'), findsOneWidget);
      expect(find.text('qa-user@example.test'), findsNothing);
      expect(find.text('Clear All'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'PasswordsPage requires real PIN setup, preserves legacy records masked, and locks on background',
    (tester) async {
      final storage = _FaultySecureStorage(
        _seededVaultStorage(includePin: false),
      );
      final svc = PasswordService(storage: storage);

      await tester.pumpWidget(MaterialApp(home: PasswordsPage(service: svc)));
      await tester.pumpAndSettle();

      // First-run dialog offers real inputs and no Skip bypass.
      expect(find.text('Create a master PIN'), findsOneWidget);
      expect(find.text('Skip'), findsNothing);
      expect(find.byKey(const Key('create-pin-field')), findsOneWidget);
      expect(find.byKey(const Key('confirm-pin-field')), findsOneWidget);

      // Canceling stays locked and hides existing records.
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(svc.isLocked, isTrue);
      expect(find.text('Passwords are locked'), findsOneWidget);
      expect(find.text('qa-user@example.test'), findsNothing);

      // Reopen Set PIN, verify mismatch is rejected, then set matching PIN.
      await tester.tap(find.widgetWithText(ElevatedButton, 'Set PIN'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('create-pin-field')),
        '2580',
      );
      await tester.enterText(
        find.byKey(const Key('confirm-pin-field')),
        '9999',
      );
      await tester.tap(find.widgetWithText(TextButton, 'Set PIN'));
      await tester.pumpAndSettle();
      expect(find.text('PINs do not match'), findsOneWidget);
      expect(svc.isLocked, isTrue);

      await tester.enterText(
        find.byKey(const Key('confirm-pin-field')),
        '2580',
      );
      await tester.tap(find.widgetWithText(TextButton, 'Set PIN'));
      await tester.pumpAndSettle();
      expect(svc.isUnlocked, isTrue);

      // Legacy entry survived PIN creation and renders masked with no Show-All button.
      expect(find.text('127.0.0.1'), findsOneWidget);
      expect(find.textContaining('qa-user@example.test'), findsOneWidget);
      expect(find.textContaining('synthetic-secret-42'), findsNothing);
      expect(find.byTooltip('Show passwords'), findsNothing);

      // Reveal single entry inside sheet, then backgrounding dismisses sheet and locks vault.
      await tester.tap(find.text('127.0.0.1'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Reveal password'));
      await tester.pumpAndSettle();
      expect(find.text('  synthetic-secret-42  '), findsOneWidget);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      expect(svc.isLocked, isTrue);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(svc.isLocked, isTrue);
      expect(find.text('Passwords are locked'), findsOneWidget);
      expect(find.text('  synthetic-secret-42  '), findsNothing);
      expect(find.textContaining('qa-user@example.test'), findsNothing);

      // Wrong PIN stays locked; configured PIN unlocks again.
      await tester.tap(find.widgetWithText(ElevatedButton, 'Unlock'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('unlock-pin-field')), '0000');
      await tester.tap(find.widgetWithText(TextButton, 'Unlock'));
      await tester.pumpAndSettle();
      expect(find.text('Incorrect PIN'), findsOneWidget);
      expect(svc.isLocked, isTrue);

      await tester.enterText(find.byKey(const Key('unlock-pin-field')), '2580');
      await tester.tap(find.widgetWithText(TextButton, 'Unlock'));
      await tester.pumpAndSettle();
      expect(svc.isUnlocked, isTrue);
      expect(find.text('127.0.0.1'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  test(
    'PasswordService enforces fail-closed lock for all callers and drops state on lock',
    () async {
      final storage = _FaultySecureStorage(_seededVaultStorage());
      final svc = PasswordService(storage: storage);

      expect(svc.isLocked, isTrue);
      await expectLater(
        svc.getAll(),
        throwsA(isA<PasswordVaultLockedException>()),
      );
      await expectLater(
        svc.getForUrl('https://127.0.0.1/login'),
        throwsA(isA<PasswordVaultLockedException>()),
      );
      await expectLater(
        svc.save('https://example.test', 'u', 'p'),
        throwsA(isA<PasswordVaultLockedException>()),
      );
      await expectLater(
        svc.update(
          'legacy-1',
          url: 'https://127.0.0.1/login',
          username: 'u',
          password: 'p',
        ),
        throwsA(isA<PasswordVaultLockedException>()),
      );
      await expectLater(
        svc.importPassword('example.test', 'https://example.test', 'u', 'p'),
        throwsA(isA<PasswordVaultLockedException>()),
      );
      await expectLater(
        svc.delete('legacy-1'),
        throwsA(isA<PasswordVaultLockedException>()),
      );
      expect(storage.writtenKeys, isEmpty);
      expect(storage.deletedKeys, isEmpty);

      expect(await svc.unlockWithPin('wrong'), isFalse);
      expect(svc.isLocked, isTrue);
      expect(await svc.unlockWithPin('2580'), isTrue);
      expect((await svc.getAll()).map((e) => e.id), ['legacy-1']);

      svc.lock();
      expect(svc.isLocked, isTrue);
      await expectLater(
        svc.getAll(),
        throwsA(isA<PasswordVaultLockedException>()),
      );
    },
  );

  test(
    'PasswordService uses non-destructive per-record writes that survive failed save and update',
    () async {
      final storage = _FaultySecureStorage(_seededVaultStorage());
      final svc = PasswordService(storage: storage);
      expect(await svc.unlockWithPin('2580'), isTrue);

      final beforeBytes = storage.data['${PasswordService.keyPrefix}legacy-1'];

      // Failed save must not delete or corrupt existing records.
      storage.failWrite = (key, _) => key.startsWith(PasswordService.keyPrefix);
      await expectLater(
        svc.save('https://other.test/login', 'bob', 'secret-bob'),
        throwsA(isA<PlatformException>()),
      );
      expect(storage.deletedKeys, isEmpty);
      expect(storage.data['${PasswordService.keyPrefix}legacy-1'], beforeBytes);
      expect((await svc.getAll()).length, 1);

      // Failed update must preserve original record in storage and cache.
      await expectLater(
        svc.update(
          'legacy-1',
          url: 'https://127.0.0.1/login',
          username: 'qa-user@example.test',
          password: '  changed-secret  ',
        ),
        throwsA(isA<PlatformException>()),
      );
      expect(storage.deletedKeys, isEmpty);
      expect(storage.data['${PasswordService.keyPrefix}legacy-1'], beforeBytes);
      expect(
        (await svc.getAll()).single.password,
        '  synthetic-secret-42  ',
      );

      // Successful save and update write only their own key without deleting others.
      storage.failWrite = null;
      final added = await svc.save(
        'https://other.test/login',
        'bob',
        '  keep-spaces  ',
      );
      expect(storage.deletedKeys, isEmpty);
      expect(storage.data['${PasswordService.keyPrefix}legacy-1'], beforeBytes);
      expect(added.password, '  keep-spaces  ');

      final updated = await svc.update(
        'legacy-1',
        url: 'https://127.0.0.1/login',
        username: 'qa-user@example.test',
        password: '  updated-secret  ',
      );
      expect(updated.id, 'legacy-1');
      expect(updated.password, '  updated-secret  ');
      expect(storage.deletedKeys, isEmpty);

      // Delete removes only the targeted key.
      await svc.delete(added.id);
      expect(storage.deletedKeys, ['${PasswordService.keyPrefix}${added.id}']);
      expect(
        storage.data.containsKey('${PasswordService.keyPrefix}legacy-1'),
        isTrue,
      );
      expect((await svc.getAll()).map((e) => e.id), ['legacy-1']);
    },
  );

  test(
    'ImportService fails closed while locked, preserves exact passwords, and reports partial failures accurately',
    () async {
      final storage = _FaultySecureStorage(_seededVaultStorage());
      final svc = PasswordService(storage: storage);
      final importer = ImportService(passwords: svc);

      const csv = 'url,username,password\r\n'
          'https://one.test,alice,"  lead & ""quote""  "\r\n'
          'https://two.test,bob,  raw-spaces  \r\n'
          'https://three.test,carol,third-pass\r\n';

      // Locked vault refuses CSV import without writing anything.
      final lockedResult = await importer.importPasswordsCsv(csv);
      expect(lockedResult.passwordsImported, 0);
      expect(lockedResult.hasErrors, isTrue);
      expect(storage.writtenKeys, isEmpty);

      // Unlocked vault awaits writes, avoids ID collisions, preserves spaces/quotes,
      // and counts only records that actually persisted.
      expect(await svc.unlockWithPin('2580'), isTrue);
      var writes = 0;
      storage.failWrite = (key, _) {
        if (!key.startsWith(PasswordService.keyPrefix)) return false;
        writes++;
        return writes == 2; // Fail second imported row.
      };

      final result = await importer.importPasswordsCsv(csv);
      expect(result.passwordsImported, 2);
      expect(result.errors.length, 1);
      expect(storage.deletedKeys, isEmpty);

      final all = await svc.getAll();
      expect(all.length, 3); // legacy-1 + row 1 + row 3
      expect(all.map((e) => e.id).toSet().length, 3);
      expect(
        all.firstWhere((e) => e.username == 'alice').password,
        '  lead & "quote"  ',
      );
      expect(
        all.firstWhere((e) => e.username == 'carol').password,
        'third-pass',
      );
    },
  );
}
