import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/features/browser/application/browser_dialog_shield.dart';
import 'package:makaw/features/browser/application/browser_tabs.dart';
import 'package:makaw/features/browser/data/services/content_blocker_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('BrowserDialogShield', () {
    test('allows first dialog, prompts suppress on 2nd, auto-suppresses burst >= 4', () {
      var now = DateTime(2026, 12, 7, 12, 0, 0);
      final shield = BrowserDialogShield(now: () => now);

      expect(
        shield.evaluate(tabId: 1, url: 'https://spam-site.example/page'),
        DialogShieldDecision.allow,
      );

      now = now.add(const Duration(seconds: 1));
      expect(
        shield.evaluate(tabId: 1, url: 'https://spam-site.example/page'),
        DialogShieldDecision.allowWithSuppressOption,
      );

      now = now.add(const Duration(seconds: 1));
      expect(
        shield.evaluate(tabId: 1, url: 'https://spam-site.example/page'),
        DialogShieldDecision.allowWithSuppressOption,
      );

      now = now.add(const Duration(seconds: 1));
      expect(
        shield.evaluate(tabId: 1, url: 'https://spam-site.example/page'),
        DialogShieldDecision.suppress,
      );

      // Once suppressed, stays suppressed even after window elapses until reset.
      now = now.add(const Duration(minutes: 2));
      expect(
        shield.evaluate(tabId: 1, url: 'https://spam-site.example/other'),
        DialogShieldDecision.suppress,
      );

      // Explicit reset on navigation clears suppression.
      shield.resetTab(1);
      expect(
        shield.evaluate(tabId: 1, url: 'https://spam-site.example/other'),
        DialogShieldDecision.allow,
      );
    });

    test('honors explicit suppressOrigin and prunes expired window counts', () {
      var now = DateTime(2026, 12, 7, 12, 0, 0);
      final shield = BrowserDialogShield(now: () => now);

      expect(
        shield.evaluate(tabId: 2, url: 'https://normal.example/a'),
        DialogShieldDecision.allow,
      );
      now = now.add(const Duration(seconds: 20));
      // Window expired -> count resets cleanly to 1 (allow, no suppress prompt).
      expect(
        shield.evaluate(tabId: 2, url: 'https://normal.example/a'),
        DialogShieldDecision.allow,
      );

      shield.suppressOrigin(tabId: 2, url: 'https://normal.example/a');
      expect(
        shield.evaluate(tabId: 2, url: 'https://normal.example/b'),
        DialogShieldDecision.suppress,
      );

      // Tab removal isolates cleanup.
      shield.removeTab(2);
      expect(
        shield.evaluate(tabId: 2, url: 'https://normal.example/b'),
        DialogShieldDecision.allow,
      );
    });

    test('shouldAutoAllowBeforeUnload auto-allows spam/untrusted hosts but respects trusted apps', () {
      expect(
        BrowserDialogShield.shouldAutoAllowBeforeUnload('https://o2tvseries4u.com/download/123'),
        isTrue,
      );
      expect(
        BrowserDialogShield.shouldAutoAllowBeforeUnload('https://docs.google.com/document/d/1'),
        isFalse,
      );
      expect(
        BrowserDialogShield.shouldAutoAllowBeforeUnload('https://github.com/hexadigitall/makaw'),
        isFalse,
      );
    });
  });

  group('ContentBlockerService per-site Shield exceptions', () {
    test('normalizes hosts, toggles per-site shield, and persists across loadSettings()', () async {
      SharedPreferences.setMockInitialValues({});
      expect(
        ContentBlockerService.normalizeHost('https://WWW.O2TvSeries4u.com/The-Rainmaker'),
        'o2tvseries4u.com',
      );

      final service = ContentBlockerService();
      await service.loadSettings();
      expect(service.isShieldEnabledForUrl('https://www.o2tvseries4u.com/'), isTrue);

      final afterPause = await service.toggleSiteShield('https://www.o2tvseries4u.com/S02');
      expect(afterPause, isFalse);
      expect(service.isShieldEnabledForUrl('https://o2tvseries4u.com/E08'), isFalse);
      expect(service.isShieldEnabledForUrl('https://other-site.example/'), isTrue);

      // Reload fresh service instance from SharedPreferences.
      final reloaded = ContentBlockerService();
      await reloaded.loadSettings();
      expect(reloaded.isShieldEnabledForUrl('https://o2tvseries4u.com/E08'), isFalse);

      final afterResume = await reloaded.toggleSiteShield('https://o2tvseries4u.com/E08');
      expect(afterResume, isTrue);
      expect(reloaded.isShieldEnabledForUrl('https://o2tvseries4u.com/E08'), isTrue);
    });
  });

  group('BrowserTabs background open', () {
    test('create(activate: false) appends background tab without stealing focus or activeId', () {
      final tabs = BrowserTabs();
      final first = tabs.create(url: 'https://first.example');
      expect(tabs.activeId, first.id);

      final bg = tabs.create(
        url: 'https://second.example',
        focusInput: false,
        activate: false,
      );
      expect(tabs.tabs.length, 2);
      expect(bg.url, 'https://second.example');
      expect(tabs.activeId, first.id);
      expect(tabs.inputRequested, isFalse);
    });
  });

  group('Source wiring invariants (1.0.24)', () {
    test('main.dart wires JS dialogs, link long-press sheet, and per-site Shield check', () {
      final mainSource = File('lib/main.dart').readAsStringSync();
      expect(mainSource, contains('onJsAlert:'));
      expect(mainSource, contains('onJsConfirm:'));
      expect(mainSource, contains('onJsPrompt:'));
      expect(mainSource, contains('onJsBeforeUnload:'));
      expect(mainSource, contains('InAppWebViewHitTestResultType.SRC_ANCHOR_TYPE'));
      expect(mainSource, contains('InAppWebViewHitTestResultType.SRC_IMAGE_ANCHOR_TYPE'));
      expect(mainSource, contains('_showLinkLongPressSheet'));
      expect(mainSource, contains('isShieldEnabledForUrl'));
      expect(mainSource, contains('_showSiteShieldSheet'));
    });

    test('VideoControls.kt and MainActivity.kt wire scoped PiP actions without leaking ExternalFileActivity', () {
      final videoControls = File('android/app/src/main/kotlin/com/hexadigitall/makaw/VideoControls.kt').readAsStringSync();
      final mainActivity = File('android/app/src/main/kotlin/com/hexadigitall/makaw/MainActivity.kt').readAsStringSync();
      final externalActivity = File('android/app/src/main/kotlin/com/hexadigitall/makaw/ExternalFileActivity.kt').readAsStringSync();

      expect(videoControls, contains('ACTION_PIP_CONTROL'));
      expect(videoControls, contains('"updatePiPState"'));
      expect(videoControls, contains('enablePiPActions: Boolean = false'));
      expect(mainActivity, contains('enablePiPActions = true'));
      expect(mainActivity, contains('RECEIVER_NOT_EXPORTED'));
      expect(mainActivity, contains('unregisterPiPActionReceiver'));
      expect(externalActivity, contains('bindVideoControls(flutterEngine)'));
      expect(externalActivity, isNot(contains('enablePiPActions')));
    });
  });
}
