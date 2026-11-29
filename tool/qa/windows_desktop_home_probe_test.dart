// Opt-in desktop recovery probe, not part of the default test/ suite.
// The callback isolates Home/layout and the actual adaptive modal from disk,
// indexing and platform plugins. This is NOT a packaged desktop walkthrough.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/core/widgets/adaptive_modal.dart';
import 'package:makaw/features/portal/presentation/pages/makaw_home_portal_page.dart';

void main() {
  for (final sample in [
    (TargetPlatform.windows, 1280.0),
    (TargetPlatform.windows, 700.0),
    (TargetPlatform.android, 400.0),
    (TargetPlatform.android, 1000.0),
  ]) {
    final (host, width) = sample;
    testWidgets(
      '${host.name}, ${width.toInt()} logical px: keep host interaction style',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(width, 920);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        const marker = ValueKey('probe-mobile-home-slot');
        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) {
                return MakawHomePortalPage(
                  onNavigate: (_) {},
                  onOpenEcosystem: (_) {},
                  onOpenQrScanner: () {},
                  onToggleIncognito: () {},
                  onOpenAiAssistant: () {},
                  onNewTab: () {},
                  // In the audited Home widget only the mobile layout inserts this slot.
                  workspaceBar: const SizedBox(key: marker),
                  onOpenSearch:
                      () => showAdaptiveModal<void>(
                        context: context,
                        builder:
                            (_) => const SizedBox(
                              height: 120,
                              child: Text('QA action'),
                            ),
                      ),
                );
              },
            ),
          ),
        );
        final mobileHome = find.byKey(marker).evaluate().isNotEmpty;
        await tester.tap(find.text('Search tools, files, and folders'));
        await tester.pumpAndSettle();
        expect(find.text('QA action'), findsOneWidget);
        final sheet = find.byType(BottomSheet).evaluate().isNotEmpty;
        final dialog = find.byType(Dialog).evaluate().isNotEmpty;
        // Rebaseline the Home observation if the mobile-only slot is redesigned.
        // The stable expectation is a host-appropriate action surface.
        debugPrint(
          'DESKTOP-AUDIT host=${host.name} width=$width '
          'mobileHomeSlot=$mobileHome dialog=$dialog bottomSheet=$sheet',
        );
        final desktop = host == TargetPlatform.windows;
        expect(
          (dialog, sheet),
          (desktop, !desktop),
          reason:
              'Window width may change pane count, not the host interaction model.',
        );
      },
      variant: TargetPlatformVariant.only(host),
    );
  }
}
