import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
        final desktop = host == TargetPlatform.windows;
        expect(mobileHome, !desktop);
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
  testWidgets(
    'desktop Home search keeps keyboard focus across a 900px breakpoint',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 920);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      var opened = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: MakawHomePortalPage(
            onNavigate: (_) {},
            onOpenEcosystem: (_) {},
            onOpenQrScanner: () {},
            onToggleIncognito: () {},
            onOpenAiAssistant: () {},
            onNewTab: () {},
            onOpenSearch: () => opened++,
          ),
        ),
      );
      final search =
          find
              .ancestor(
                of: find.text('Search tools, files, and folders'),
                matching: find.byType(InkWell),
              )
              .first;
      final focus =
          find.descendant(of: search, matching: find.byType(Focus)).first;
      final node = Focus.of(
        tester.element(find.text('Search tools, files, and folders')),
      );
      node.requestFocus();
      await tester.pump();
      expect(node.hasPrimaryFocus, isTrue);
      final original = tester.element(focus);
      for (final width in [700.0, 1280.0]) {
        tester.view.physicalSize = Size(width, 920);
        await tester.pump();
        expect(tester.element(focus), same(original));
        expect(node.hasPrimaryFocus, isTrue);
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(opened, 1);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );
}
