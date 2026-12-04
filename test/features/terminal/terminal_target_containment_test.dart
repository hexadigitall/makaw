import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/features/terminal/application/terminal_runtime_manager.dart';
import 'package:makaw/features/terminal/data/toolchain_manager.dart';
import 'package:makaw/features/terminal/domain/terminal_models.dart';
import 'package:makaw/features/terminal/presentation/widgets/dev_ecosystem_sheet.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _makawShProfile = ShellProfile(
  id: 'makaw-sh',
  label: 'Makaw Hybrid Shell',
  subtitle: 'Built-in shell',
  executable: 'makaw-sh',
  category: ShellCategory.hybrid,
  isHybridBuiltIn: true,
);

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });

  test(
    'Android local probe emits no desktop apt/brew/winget/curl-sh install commands or fake updates',
    () async {
      final chains = await ToolchainManager.probeAll(
        targetPlatform: ExecutionTargetPlatform.androidLocal,
      );
      expect(chains, isNotEmpty);
      for (final t in chains) {
        expect(t.installed, isFalse);
        expect(t.installCommand, isNull);
        expect(t.updateCommand, isNull);
        expect(t.unavailableReason, ToolchainManager.androidUnavailableNote);
      }
    },
  );

  test(
    'Remote and WSL probes do not emit local host install commands',
    () async {
      for (final platform in [
        ExecutionTargetPlatform.remote,
        ExecutionTargetPlatform.wsl,
      ]) {
        final chains = await ToolchainManager.probeAll(
          targetPlatform: platform,
        );
        expect(chains, isNotEmpty);
        for (final t in chains) {
          expect(t.installCommand, isNull);
          expect(t.updateCommand, isNull);
          expect(t.unavailableReason, ToolchainManager.remoteUnavailableNote);
        }
      }
    },
  );

  test(
    'TerminalExecutionTarget classifies local, WSL, and remote sessions accurately and blocks stale tab writes',
    () async {
      expect(
        TerminalExecutionTarget.classify(
          targetType: 'hybrid',
          shellId: 'makaw-sh',
          hostOsOverride: 'android',
        ),
        ExecutionTargetPlatform.androidLocal,
      );
      expect(
        TerminalExecutionTarget.classify(
          targetType: 'ssh',
          shellId: 'ssh',
          hostOsOverride: 'android',
        ),
        ExecutionTargetPlatform.remote,
      );
      expect(
        TerminalExecutionTarget.classify(
          targetType: 'wsl',
          shellId: 'wsl:Ubuntu',
          hostOsOverride: 'windows',
        ),
        ExecutionTargetPlatform.wsl,
      );

      final mgr = TerminalRuntimeManager();
      addTearDown(mgr.dispose);
      final first = await mgr.createLocalSession(
        profile: _makawShProfile,
        name: 'Tab A',
      );
      final firstTarget = mgr.describeActiveTarget(hostOsOverride: 'android')!;
      expect(firstTarget.sessionId, first.id);
      expect(firstTarget.platform, ExecutionTargetPlatform.androidLocal);
      expect(firstTarget.supportsLocalManagedInstall, isFalse);
      expect(firstTarget.supportsNativeGitClone, isFalse);
      expect(firstTarget.supportsLocalAiCli, isFalse);

      // Switching active tab invalidates actions captured for Tab A.
      final second = await mgr.createLocalSession(
        profile: _makawShProfile,
        name: 'Tab B',
      );
      expect(mgr.activeSession?.id, second.id);
      expect(mgr.runCommandForTarget(firstTarget, 'echo stale'), isFalse);

      final secondTarget = mgr.describeActiveTarget(hostOsOverride: 'android')!;
      expect(mgr.runCommandForTarget(secondTarget, 'pwd'), isTrue);
    },
  );

  testWidgets(
    'DevEcosystemSheet on Android local disables broken Clone/Install/Run actions and guides to Workstation',
    (tester) async {
      final mgr = TerminalRuntimeManager();
      addTearDown(mgr.dispose);
      await tester.runAsync(
        () => mgr.createLocalSession(
          profile: _makawShProfile,
          name: 'Phone Shell',
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(size: Size(360, 640)),
            child: Scaffold(
              body: DevEcosystemSheet(manager: mgr, hostOsOverride: 'android'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('Target: On this phone'), findsOneWidget);
      expect(find.text('Install'), findsNothing);
      expect(find.text('Update'), findsNothing);
      expect(find.text('Remote only'), findsWidgets);
      final cloneBtn = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Clone'),
      );
      expect(cloneBtn.onPressed, isNull);

      // AI Tools tab also disables raw CLI Run on Android local.
      await tester.tap(find.text('AI Tools'));
      await tester.pumpAndSettle();
      final runBtns = tester.widgetList<FilledButton>(
        find.widgetWithText(FilledButton, 'Run'),
      );
      expect(runBtns, isNotEmpty);
      for (final btn in runBtns) {
        expect(btn.onPressed, isNull);
      }
      expect(tester.takeException(), isNull);
    },
  );
}
