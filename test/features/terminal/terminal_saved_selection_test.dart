import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/app/providers/service_providers.dart';
import 'package:makaw/core/services/terminal_sessions_store.dart';
import 'package:makaw/features/terminal/application/terminal_runtime_manager.dart';
import 'package:makaw/features/terminal/presentation/terminal_sessions_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _RecordingManager extends TerminalRuntimeManager {
  final starts = <int>[];

  @override
  Future<void> startOrRestartRuntime(TerminalSessionRuntime runtime) async {
    starts.add(runtime.id);
    runtime.state = TerminalSessionState.running;
    notifyListeners();
  }
}

Future<(_RecordingManager, TerminalSessionMeta, TerminalSessionMeta)>
_restore() async {
  final store = TerminalSessionsStore();
  final local = await store.create(
    'Saved local',
    targetType: 'hybrid',
    shellId: 'makaw-sh',
  );
  final ssh = await store.create(
    'Saved SSH',
    targetType: 'ssh',
    shellId: 'ssh',
    hostId: 'saved-target',
  );
  final manager = _RecordingManager();
  await manager.ensureInitialized();
  expect(manager.starts, isEmpty);
  return (manager, local, ssh);
}

Widget _page(_RecordingManager manager, {int? requested}) => ProviderScope(
  overrides: [terminalRuntimeManagerProvider.overrideWith((_) => manager)],
  child: MaterialApp(home: TerminalSessionsPage(initialSessionId: requested)),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });

  testWidgets(
    'select a restored tab without starting; Start Session is explicit',
    (tester) async {
      final (manager, local, ssh) = (await tester.runAsync(_restore))!;
      await tester.pumpWidget(_page(manager));
      await tester.pumpAndSettle();
      expect(find.text('Start Session'), findsOneWidget);
      final target = manager.activeId == local.id ? ssh : local;
      await tester.tap(find.text(target.name));
      await tester.pumpAndSettle();
      expect(manager.activeId, target.id);
      expect(
        manager.starts,
        isEmpty,
        reason: 'Tab selection is not permission to start',
      );
      expect(manager.sessionById(target.id)!.state, TerminalSessionState.idle);
      await tester.tap(find.text('Start Session'));
      await tester.pumpAndSettle();
      expect(manager.starts, [target.id]);
      expect(
        manager.sessionById(target.id)!.state,
        TerminalSessionState.running,
      );
      final sibling = target.id == local.id ? ssh : local;
      expect(manager.sessionById(sibling.id)!.state, TerminalSessionState.idle);
    },
  );

  testWidgets(
    'a saved-target shortcut selects the requested SSH tab without connecting',
    (tester) async {
      final (manager, _, ssh) = (await tester.runAsync(_restore))!;
      await tester.pumpWidget(_page(manager, requested: ssh.id));
      await tester.pumpAndSettle();
      expect(manager.activeId, ssh.id);
      expect(
        manager.starts,
        isEmpty,
        reason: 'A saved shortcut is a selection',
      );
      expect(find.text('Start Session'), findsOneWidget);
    },
  );

  test(
    'split selection and closing the active tab leave the survivor idle',
    () async {
      final (manager, local, ssh) = await _restore();
      addTearDown(manager.dispose);
      final primary = manager.activeId!;
      final secondary = primary == local.id ? ssh.id : local.id;
      manager.toggleSplitPane();
      manager.setSplitSecondary(secondary);
      expect(manager.splitSecondaryId, secondary);
      expect(
        manager.starts,
        isEmpty,
        reason: 'Split layout is not permission to start',
      );
      expect(manager.sessionById(secondary)!.state, TerminalSessionState.idle);
      await manager.closeSession(primary);
      expect(manager.order, [secondary]);
      expect(manager.activeId, secondary);
      expect(manager.starts, isEmpty);
      expect((await TerminalSessionsStore().load()).map((tab) => tab.id), [
        secondary,
      ]);
    },
  );
}
