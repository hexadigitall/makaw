import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/app/providers/service_providers.dart';
import 'package:makaw/features/portal/domain/ecosystem.dart';
import 'package:makaw/features/portal/presentation/pages/desktop_portal_shell.dart';
import 'package:makaw/features/portal/presentation/pages/makaw_home_portal_page.dart';
import 'package:makaw/features/studio/presentation/pages/makaw_ide_workspace.dart';
import 'package:makaw/features/terminal/application/terminal_runtime_manager.dart';
import 'package:makaw/features/terminal/presentation/terminal_sessions_page.dart';
import 'package:makaw/main.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });

  test('MakawSystem exposes direct workspace routing without a hub', () {
    final ids = MakawSystem.values.map((s) => s.id).toList();
    expect(ids.toSet().length, ids.length, reason: 'system ids must be unique');
    expect(
      ids,
      containsAll(<String>[
        'browser',
        'media',
        'documents',
        'files',
        'code_studio',
        'terminal',
        'settings',
        'cloud',
      ]),
    );
    expect(ids, isNot(contains('utilities')),
        reason: 'OS utilities belong to the native desktop host');
  });

  testWidgets('Home opens systems directly and ignores unknown ids (no hub)',
      (tester) async {
    final mgr = TerminalRuntimeManager();
    await tester.runAsync(mgr.ensureInitialized);
    final previousDesktop = MakawHome.debugForceDesktopBrowser;
    MakawHome.debugForceDesktopBrowser = false;
    addTearDown(() => MakawHome.debugForceDesktopBrowser = previousDesktop);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 920);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('browser_history', jsonEncode([]));
    final previousFactory = databaseFactoryOrNull;
    databaseFactoryOrNull = databaseFactorySqflitePlugin;
    final messenger = tester.binding.defaultBinaryMessenger;
    final channels = <String, Future<Object?> Function(MethodCall)>{
      'com.tekartik.sqflite': (_) => Completer<Object?>().future,
      'plugins.flutter.io/path_provider': (_) => Completer<Object?>().future,
      'com.hexadigitall.makaw/system': (_) async => null,
      'flutter.baseflow.com/permissions/methods': (_) async => 1,
      'dev.fluttercommunity.plus/package_info': (_) async => {
            'appName': 'Makaw Hub Eradication QA',
            'packageName': 'com.hexadigitall.makaw.qa.hub',
            'version': '1.0.29',
            'buildNumber': '129',
          },
    };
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

    await tester.pumpWidget(
      ProviderScope(
        overrides: [terminalRuntimeManagerProvider.overrideWith((ref) => mgr)],
        child: const MakawApp(),
      ),
    );
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();

    final home = find.byType(MakawHomePortalPage);
    expect(home, findsOneWidget);
    expect(find.byType(DesktopPortalShell, skipOffstage: false), findsNothing);
    final portal = tester.widget<MakawHomePortalPage>(home);

    portal.onOpenEcosystem('code_studio');
    await tester.pumpAndSettle();
    expect(
      find.byType(MakawIdeWorkspace, skipOffstage: false),
      findsOneWidget,
      reason: 'Code Studio opens directly without an intermediate hub',
    );
    expect(find.byType(DesktopPortalShell, skipOffstage: false), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(home, findsOneWidget);

    portal.onOpenEcosystem('terminal');
    await tester.pumpAndSettle();
    expect(
      find.byType(TerminalSessionsPage, skipOffstage: false),
      findsOneWidget,
      reason: 'Terminal opens directly without an intermediate hub',
    );
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(home, findsOneWidget);

    portal.onOpenEcosystem('utilities');
    await tester.pumpAndSettle();
    expect(home, findsOneWidget,
        reason: 'Unknown / retired ecosystem ids must not push a hub screen');
    expect(
      find.byType(TerminalSessionsPage, skipOffstage: false),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });
}
