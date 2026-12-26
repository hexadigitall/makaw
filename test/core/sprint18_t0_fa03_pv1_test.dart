import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/app/providers/service_providers.dart';
import 'package:makaw/core/theme/makaw_theme.dart';
import 'package:makaw/features/browser/application/password_fill_policy.dart';
import 'package:makaw/features/browser/data/services/password_service.dart';
import 'package:makaw/features/documents/data/services/document_service.dart';
import 'package:makaw/features/documents/presentation/pages/document_page.dart';
import 'package:makaw/features/media/data/services/image_viewer_service.dart';
import 'package:makaw/features/media/presentation/pages/image_viewer_page.dart';
import 'package:makaw/features/pdf/presentation/pages/pdf_merger_page.dart';
import 'package:makaw/features/terminal/application/terminal_runtime_manager.dart';
import 'package:makaw/features/terminal/data/ai_tool_vault_service.dart';
import 'package:makaw/features/terminal/domain/terminal_models.dart';
import 'package:makaw/core/services/terminal_sessions_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });

  group('T0-VAULT — Isolate AI Vault keys from general shells', () {
    test('TerminalRuntimeManager syncAiEnvToActiveSession never injects Vault secrets & buildIsolatedEnvForConnector scopes cleanly', () async {
      final vault = AiToolVaultService();
      await vault.saveConnector(
        AiToolConnector.builtInPresets.first,
        apiKey: 'AIzaTestVaultIsolationKey9999',
      );
      await vault.saveConnector(
        AiToolConnector.builtInPresets[1],
        apiKey: 'sk-ant-test-isolation-key',
      );

      final manager = TerminalRuntimeManager(
        store: TerminalSessionsStore(),
        aiVault: vault,
      );

      final session = await manager.createLocalSession(
        profile: const ShellProfile(
          id: 'makaw-sh',
          label: 'Makaw Hybrid Shell',
          subtitle: 'Built-in shell',
          executable: 'makaw-sh',
          category: ShellCategory.hybrid,
          isHybridBuiltIn: true,
        ),
      );
      expect(manager.activeSession, session);
      expect(session.shellId, 'makaw-sh');

      // General hybrid shell starts with zero AI Vault keys even when Vault has secrets.
      final envBeforeSync = manager.activeHybridEnvForTest ?? const {};
      expect(envBeforeSync.containsKey('GEMINI_API_KEY'), isFalse);
      expect(envBeforeSync.containsKey('ANTHROPIC_API_KEY'), isFalse);

      // Calling syncAiEnvToActiveSession scrubs built-in Vault env vars cleanly.
      await manager.syncAiEnvToActiveSession();
      final envAfterSync = manager.activeHybridEnvForTest ?? const {};
      expect(envAfterSync.containsKey('GEMINI_API_KEY'), isFalse);
      expect(envAfterSync.containsKey('ANTHROPIC_API_KEY'), isFalse);

      // Explicit per-connector lookup returns ONLY the requested connector's secret.
      final geminiOnly = await manager.buildIsolatedEnvForConnector(
        AiToolConnector.builtInPresets.first.id,
      );
      expect(geminiOnly, {'GEMINI_API_KEY': 'AIzaTestVaultIsolationKey9999'});
      expect(geminiOnly.containsKey('ANTHROPIC_API_KEY'), isFalse);

      manager.dispose();
    });
  });

  group('FA0 & FA3 — Honest PDF Merger, Gallery & Documents containment', () {
    testWidgets('PdfMergerPage exposes honest FA0 unavailable notice cleanly', (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: MakawTheme.materialDarkTheme,
          home: const PdfMergerPage(),
        ),
      );
      await tester.pump();

      expect(find.textContaining('Verified PDF merging is unavailable'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('ImageViewerWidget renders Photos cleanly without FA0 fake Edit/Auto stubs in portrait & landscape', (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final svc = ImageViewerService();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            imageViewerServiceProvider.overrideWith((_) => svc),
          ],
          child: MaterialApp(
            theme: MakawTheme.materialDarkTheme,
            home: const ImageViewerWidget(),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Gallery · Photos & Editor'), findsOneWidget);
      expect(find.text('Auto'), findsNothing);
      expect(find.text('Save copy'), findsNothing);
      expect(tester.takeException(), isNull);

      tester.view.physicalSize = const Size(780, 360);
      await tester.pump();
      expect(tester.takeException(), isNull);
    });

    testWidgets('DocumentWidget omits broken Merge PDFs tool and exposes Trash icon cleanly', (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final docSvc = DocumentService();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            documentServiceProvider.overrideWith((_) => docSvc),
          ],
          child: MaterialApp(
            theme: MakawTheme.materialDarkTheme,
            home: DocumentWidget(
              openFile: (_) {},
              autoScan: false,
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.byTooltip('Trash'), findsOneWidget);
      expect(find.byTooltip('Open PDF Merger'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('PV1 — Origin-bound HTTPS Password Fill Policy & Service', () {
    test('PasswordFillPolicy matches verified HTTPS sites and rejects domain spoofs', () {
      expect(PasswordFillPolicy.isEligibleHttpsOrigin('https://github.com/login'), isTrue);
      expect(PasswordFillPolicy.isEligibleHttpsOrigin('http://github.com/login'), isFalse);
      expect(PasswordFillPolicy.isEligibleHttpsOrigin('file:///tmp/login.html'), isFalse);
      expect(PasswordFillPolicy.isEligibleHttpsOrigin('javascript:alert(1)'), isFalse);

      expect(
        PasswordFillPolicy.matchesVerifiedOrigin(
          entryUrl: 'https://github.com/session',
          entryDomain: 'github.com',
          pageUrl: 'https://www.github.com/login',
        ),
        isTrue,
      );
      expect(
        PasswordFillPolicy.matchesVerifiedOrigin(
          entryUrl: 'https://github.com/login',
          entryDomain: 'github.com',
          pageUrl: 'https://github.com.evil.com/login',
        ),
        isFalse,
      );
      expect(
        PasswordFillPolicy.matchesVerifiedOrigin(
          entryUrl: 'https://github.com/login',
          entryDomain: 'github.com',
          pageUrl: 'https://evil-github.com/login',
        ),
        isFalse,
      );
      // Same registrable site (root credential offered on a first-party
      // subdomain such as a university portal or auth host) matches; the
      // picker labels the saved host and the user still taps to fill.
      expect(
        PasswordFillPolicy.matchesVerifiedOrigin(
          entryUrl: 'https://github.com/login',
          entryDomain: 'github.com',
          pageUrl: 'https://gist.github.com/login',
        ),
        isTrue,
      );
      expect(
        PasswordFillPolicy.matchesVerifiedOrigin(
          entryUrl: 'https://uopeople.edu/login',
          entryDomain: 'uopeople.edu',
          pageUrl: 'https://my.uopeople.edu/login',
        ),
        isTrue,
      );
      expect(
        PasswordFillPolicy.matchesVerifiedOrigin(
          entryUrl: 'https://google.com/',
          entryDomain: 'google.com',
          pageUrl: 'https://accounts.google.com/signin',
        ),
        isTrue,
      );
      expect(
        PasswordFillPolicy.matchesVerifiedOrigin(
          entryUrl: 'http://example.com:8443/login',
          entryDomain: 'example.com:8443',
          pageUrl: 'https://example.com/login',
        ),
        isTrue,
      );
      expect(
        PasswordFillPolicy.matchesVerifiedOrigin(
          entryUrl: 'https://github.io/',
          entryDomain: 'github.io',
          pageUrl: 'https://evil.github.io/login',
        ),
        isFalse,
      );
      expect(
        PasswordFillPolicy.matchesVerifiedOrigin(
          entryUrl: 'https://example.co.uk/login',
          entryDomain: 'example.co.uk',
          pageUrl: 'https://other.co.uk/login',
        ),
        isFalse,
      );
      expect(
        PasswordFillPolicy.matchesVerifiedOrigin(
          entryUrl: 'https://github.com/login',
          entryDomain: 'github.com',
          pageUrl: 'http://github.com/login',
        ),
        isFalse,
      );
      expect(PasswordFillPolicy.hostsRelated('https://my.uopeople.edu/a', 'https://uopeople.edu/b'), isTrue);
      expect(PasswordFillPolicy.hostsRelated('https://github.com.evil.com/a', 'https://github.com/b'), isFalse);
    });

    test('PasswordFillPolicy.buildUserInitiatedFillScript escapes secrets cleanly without leaking globals', () {
      const user = r"alice'\line";
      const pass = 'p@ss"\nword';
      final script = PasswordFillPolicy.buildUserInitiatedFillScript(
        username: user,
        password: pass,
      );
      expect(script, contains(jsonEncode(user)));
      expect(script, contains(jsonEncode(pass)));
      expect(script, contains('(function ()'));
      expect(script, contains('__makawFindLoginFields'));
      expect(script, contains('shadowRoot'));
      expect(script, contains('current-password'));
      expect(script, contains('foundUsername'));
      expect(script, contains('filledPassword'));

      final readScript = PasswordFillPolicy.buildReadCurrentLoginScript();
      expect(readScript, contains('__makawFieldValue'));
      expect(readScript, contains('hasPassword'));
      expect(readScript, isNot(contains(jsonEncode(pass))));
    });

    test('PasswordService getForVerifiedHttpsOrigin auto-opens without PIN, enforces PIN lock & Never Save persists', () async {
      final svc = PasswordService();
      // Chrome model: with no app PIN configured the session opens
      // silently instead of throwing on first autofill lookup.
      expect(
        await svc.getForVerifiedHttpsOrigin('https://github.com/login'),
        isEmpty,
      );
      svc.lock();

      await svc.setPin('4321');
      await svc.save('https://github.com/login', 'octocat', 'secret-gh');
      await svc.save('https://gitlab.com/users/sign_in', 'tanuki', 'secret-gl');

      final ghOnly = await svc.getForVerifiedHttpsOrigin('https://github.com/settings');
      expect(ghOnly, hasLength(1));
      expect(ghOnly.single.username, 'octocat');
      expect(
        svc.unlockedEntries.map((e) => e.username),
        containsAll(<String>['octocat', 'tanuki']),
      );

      final spoofed = await svc.getForVerifiedHttpsOrigin('https://github.com.evil.com/login');
      expect(spoofed, isEmpty);

      expect(await svc.isNeverSaveOrigin('https://github.com/login'), isFalse);
      await svc.addNeverSaveOrigin('https://github.com/login');
      expect(await svc.isNeverSaveOrigin('https://www.github.com/other'), isTrue);
      await svc.removeNeverSaveOrigin('https://github.com/login');
      expect(await svc.isNeverSaveOrigin('https://github.com/login'), isFalse);

      // Re-lock clears cached plaintext secrets & rejects subsequent reads.
      svc.lock();
      expect(svc.unlockedEntries, isEmpty);
      await expectLater(
        () => svc.getForVerifiedHttpsOrigin('https://github.com/login'),
        throwsA(isA<PasswordVaultLockedException>()),
      );
    });

    test('PasswordService offers same-site credentials with exact-host entries first', () async {
      final svc = PasswordService();
      await svc.setPin('1234');
      await svc.save('https://uopeople.edu/login', 'root-user', 'root-secret');
      await svc.save('https://my.uopeople.edu/login', 'portal-user', 'portal-secret');
      await svc.save('https://other.edu/login', 'other-user', 'other-secret');

      final matches = await svc.getForVerifiedHttpsOrigin('https://my.uopeople.edu/dashboard');
      expect(matches.map((e) => e.username), ['portal-user', 'root-user']);
      expect(
        PasswordFillPolicy.storedHostForEntry(
          entryUrl: matches.last.url,
          entryDomain: matches.last.domain,
        ),
        'uopeople.edu',
      );

      final spoofed = await svc.getForVerifiedHttpsOrigin('https://my.uopeople.edu.evil.test/login');
      expect(spoofed, isEmpty);
    });
  });
}
