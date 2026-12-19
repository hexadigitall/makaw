import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/app/providers/service_providers.dart';
import 'package:makaw/core/services/terminal_sessions_store.dart';
import 'package:makaw/features/portal/presentation/pages/desktop_portal_shell.dart';
import 'package:makaw/features/portal/presentation/pages/makaw_home_portal_page.dart';
import 'package:makaw/features/terminal/application/terminal_runtime_manager.dart';
import 'package:makaw/features/terminal/domain/terminal_models.dart';
import 'package:makaw/features/terminal/presentation/terminal_sessions_page.dart';
import 'package:makaw/main.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

const _hybrid = ShellProfile(
  id: 'makaw-sh',
  label: 'Makaw Hybrid Shell',
  subtitle: 'Built-in shell',
  executable: 'makaw-sh',
  category: ShellCategory.hybrid,
  isHybridBuiltIn: true,
);

class _FailingOnceStore extends TerminalSessionsStore {
  var attempts = 0;

  @override
  Future<List<TerminalSessionMeta>> load() async {
    if (++attempts == 1) throw Exception('Simulated unavailable store');
    return super.load();
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });

  test(
    'cold initialization is read-only and last-tab close persists',
    () async {
      final store = TerminalSessionsStore();
      final mgr = TerminalRuntimeManager(store: store);
      addTearDown(mgr.dispose);
      await Future.wait([mgr.ensureInitialized(), mgr.ensureInitialized()]);
      expect(mgr.initialized, isTrue);
      expect(mgr.order, isEmpty);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('terminal_sessions'), isNull);

      final session = await mgr.createLocalSession(
        name: 'Navigation QA',
        profile: _hybrid,
      );
      expect(mgr.order, [session.id]);
      expect(session.isAlive, isTrue);
      await mgr.ensureInitialized();
      expect(mgr.activeSession, same(session));
      expect(mgr.order, [session.id]);

      await mgr.closeSession(session.id);
      expect(mgr.activeId, isNull);
      expect(mgr.order, isEmpty);
      expect(session.isAlive, isFalse);
      expect(await TerminalSessionsStore().load(), isEmpty);
    },
  );

  test(
    'cold saved session hydration never starts local or remote targets',
    () async {
      final store = TerminalSessionsStore();
      final local = await store.create('Saved local', shellId: 'makaw-sh');
      final remote = await store.create(
        'Saved SSH',
        targetType: 'ssh',
        shellId: 'ssh',
        hostId: 'no-network-fixture',
      );
      final mgr = TerminalRuntimeManager(store: TerminalSessionsStore());
      addTearDown(mgr.dispose);
      final prefs = await SharedPreferences.getInstance();
      final before = prefs.getString('terminal_sessions');
      await Future.wait([mgr.ensureInitialized(), mgr.ensureInitialized()]);
      expect(mgr.order, unorderedEquals([local.id, remote.id]));
      for (final id in mgr.order) {
        expect(mgr.sessionById(id)!.state, TerminalSessionState.idle);
        expect(mgr.isSessionRunning(id), isFalse);
      }
      expect(prefs.getString('terminal_sessions'), before);
    },
  );

  for (final width in [390.0, 1100.0]) {
    testWidgets(
      'Home → Terminal is single and Back returns to Home ($width dp)',
      (tester) async {
        final mgr = TerminalRuntimeManager();
        // Discovery can spawn a local probe on the desktop test host. Run the
        // discovery outside fake async; the real route must not create a shell.
        await tester.runAsync(mgr.ensureInitialized);
        final systemCalls = await _bootHome(tester, mgr, width);
        final home = find.byType(MakawHomePortalPage);
        expect(home, findsOneWidget);
        expect(find.byType(DesktopPortalShell), findsNothing);
        final portal = tester.widget<MakawHomePortalPage>(home);
        // Simulate a second tap while the Navigator push is queued.
        portal.onOpenEcosystem('terminal');
        portal.onOpenEcosystem('terminal');
        await tester.pumpAndSettle();
        expect(
          find.byType(TerminalSessionsPage, skipOffstage: false),
          findsOneWidget,
        );
        expect(
          find.byType(DesktopPortalShell, skipOffstage: false),
          findsNothing,
        );
        expect(find.text('No Shell (Terminal) sessions'), findsOneWidget);
        expect(
          find.widgetWithText(FilledButton, 'New Session'),
          findsOneWidget,
        );
        expect(mgr.order, isEmpty);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(home, findsOneWidget);
        expect(
          find.byType(TerminalSessionsPage, skipOffstage: false),
          findsNothing,
        );

        final session = await tester.runAsync(
          () =>
              mgr.createLocalSession(name: 'QA saved shell', profile: _hybrid),
        );
        expect(session, isNotNull);
        portal.onOpenEcosystem('terminal');
        await tester.pumpAndSettle();
        expect(find.text('QA saved shell'), findsWidgets);
        expect(mgr.order, [session!.id]);
        expect(mgr.activeSession, same(session));
        await tester.tap(find.byTooltip('Back'));
        await tester.pumpAndSettle();
        expect(home, findsOneWidget);
        expect(find.byType(TerminalSessionsPage), findsNothing);
        expect(systemCalls, isNot(contains('moveTaskToBack')));
        expect(tester.takeException(), isNull);
      },
    );
  }

  test(
    'a failed terminal read can be retried without inserting a tab',
    () async {
      final store = _FailingOnceStore();
      final mgr = TerminalRuntimeManager(store: store);
      addTearDown(mgr.dispose);
      await expectLater(mgr.ensureInitialized(), throwsException);
      expect(mgr.initialized, isFalse);
      await mgr.ensureInitialized();
      expect(store.attempts, 2);
      expect(mgr.initialized, isTrue);
      expect(mgr.order, isEmpty);
    },
  );
}

Future<List<String>> _bootHome(
  WidgetTester tester,
  TerminalRuntimeManager mgr,
  double width,
) async {
  final previousDesktop = MakawHome.debugForceDesktopBrowser;
  MakawHome.debugForceDesktopBrowser = false;
  addTearDown(() => MakawHome.debugForceDesktopBrowser = previousDesktop);
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 920);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  final prefs = await SharedPreferences.getInstance();
  await prefs.setString('browser_history', jsonEncode([]));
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
    'dev.fluttercommunity.plus/package_info':
        (_) async => {
          'appName': 'Makaw Terminal QA',
          'packageName': 'com.hexadigitall.makaw.qa.terminal',
          'version': '1.0.27',
          'buildNumber': '127',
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
  await tester.pumpWidget(
    ProviderScope(
      overrides: [terminalRuntimeManagerProvider.overrideWith((ref) => mgr)],
      child: const MakawApp(),
    ),
  );
  await tester.pumpAndSettle();
  await tester.pump(const Duration(seconds: 3));
  await tester.pumpAndSettle();
  return systemCalls;
}
