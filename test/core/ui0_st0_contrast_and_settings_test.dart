import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/core/storage/settings_service.dart';
import 'package:makaw/core/theme/makaw_color_utils.dart';
import 'package:makaw/core/theme/makaw_theme.dart';
import 'package:makaw/features/browser/data/services/content_blocker_service.dart';
import 'package:makaw/features/manager/presentation/pages/settings_page.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();

  group('UI0 — MakawColorUtils WCAG contrast', () {
    test('normalizes extreme album-art hues to >= 4.5:1 contrast', () {
      const inputs = <Color>[
        Color(0xFF000000), // pure black
        Color(0xFF050814), // deep navy
        Color(0xFFFFFFFF), // pure white
        Color(0xFFFACC15), // bright yellow
        Color(0xFF64748B), // flat grey
        Color(0xFF991B1B), // deep red
        Color(0xFF065F46), // emerald
        Color(0xFFA855F7), // violet
      ];
      const darkFloor = Color(0xFF0F0F1A);

      for (final raw in inputs) {
        final palette = MakawColorUtils.normalizeNowPlayingPalette(raw);
        final hslBg = HSLColor.fromColor(palette.dominantBg);
        expect(hslBg.lightness, inInclusiveRange(0.095, 0.225), reason: 'bg lightness for $raw');
        expect(
          MakawColorUtils.contrastRatio(palette.accent, darkFloor),
          greaterThanOrEqualTo(4.5),
          reason: 'accent vs floor for $raw',
        );
        expect(
          MakawColorUtils.contrastRatio(palette.accent, palette.dominantBg),
          greaterThanOrEqualTo(4.5),
          reason: 'accent vs dominantBg for $raw',
        );
        expect(
          MakawColorUtils.contrastRatio(palette.onAccent, palette.accent),
          greaterThanOrEqualTo(4.5),
          reason: 'onAccent vs accent for $raw',
        );
      }
    });
  });

  group('ST0 — ContentBlockerService persistence', () {
    test('round-trips settings through SharedPreferences and resets cleanly', () async {
      SharedPreferences.setMockInitialValues({});
      final svc = ContentBlockerService()
        ..enabled = false
        ..blockAds = false
        ..blockPopups = false
        ..block3rdPartyCookies = true
        ..blockWebRTC = true;
      await svc.saveSettings();

      final reloaded = ContentBlockerService();
      expect(reloaded.enabled, isTrue);
      await reloaded.loadSettings();
      expect(reloaded.enabled, isFalse);
      expect(reloaded.blockAds, isFalse);
      expect(reloaded.blockPopups, isFalse);
      expect(reloaded.block3rdPartyCookies, isTrue);
      expect(reloaded.blockWebRTC, isTrue);

      await reloaded.resetDefaults();
      final afterReset = ContentBlockerService();
      await afterReset.loadSettings();
      expect(afterReset.enabled, isTrue);
      expect(afterReset.blockAds, isTrue);
      expect(afterReset.block3rdPartyCookies, isFalse);
    });
  });

  group('ST0 — SettingsPage live theme, blocker & safety behavior', () {
    testWidgets('live theme selection updates Settings background & subtitle immediately', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final themeNotifier = ValueNotifier<String>('dark');
      addTearDown(themeNotifier.dispose);

      await tester.pumpWidget(
        ValueListenableBuilder<String>(
          valueListenable: themeNotifier,
          builder: (_, mode, __) {
            final themeMode = mode == 'light'
                ? ThemeMode.light
                : mode == 'dark'
                    ? ThemeMode.dark
                    : ThemeMode.system;
            return MaterialApp(
              themeMode: themeMode,
              theme: MakawTheme.materialLightTheme,
              darkTheme: MakawTheme.materialDarkTheme,
              home: SettingsPage(
                themeMode: mode,
                themeModeListenable: themeNotifier,
                onThemeChanged: (next) => themeNotifier.value = next,
              ),
            );
          },
        ),
      );
      await tester.pumpAndSettle();

      Scaffold scaffoldBefore = tester.widget<Scaffold>(find.byType(Scaffold).first);
      expect(scaffoldBefore.backgroundColor, MakawTheme.darkBg);
      expect(find.text('Dark'), findsOneWidget);

      await tester.tap(find.text('Theme mode'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Light'));
      await tester.pumpAndSettle();

      expect(themeNotifier.value, 'light');
      Scaffold scaffoldAfter = tester.widget<Scaffold>(find.byType(Scaffold).first);
      expect(scaffoldAfter.backgroundColor, MakawTheme.lightBg);
      expect(find.text('Light'), findsOneWidget);
    });

    testWidgets('Content Blocker sheet persists switch changes and unrooted Root shows no error snackbar', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final blocker = ContentBlockerService();

      await tester.pumpWidget(
        MaterialApp(
          themeMode: ThemeMode.dark,
          darkTheme: MakawTheme.materialDarkTheme,
          home: SettingsPage(
            themeMode: 'dark',
            onThemeChanged: (_) {},
            contentBlocker: blocker,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Open Content Blocker & Shield bottom sheet and toggle Ad Blocking off.
      await tester.tap(find.text('Content Blocker & Shield'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ad Blocking'));
      await tester.pumpAndSettle();
      expect(blocker.blockAds, isFalse);

      final reloaded = ContentBlockerService();
      await reloaded.loadSettings();
      expect(reloaded.blockAds, isFalse);

      // Dismiss bottom sheet cleanly.
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      // Scroll to Root access and tap while unavailable on host -> no failure snackbar.
      await tester.scrollUntilVisible(find.text('Root access (Superuser)'), 200);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Root access (Superuser)'));
      await tester.pumpAndSettle();
      expect(find.textContaining('su unavailable'), findsNothing);
    });

    testWidgets('Raw settings prompts confirmation before deleting a key', (tester) async {
      SharedPreferences.setMockInitialValues({});
      late final Database db;
      await tester.runAsync(() async {
        db = await databaseFactoryFfi.openDatabase(
          inMemoryDatabasePath,
          options: OpenDatabaseOptions(
            version: 1,
            onCreate: (db, _) async {
              await db.execute(
                'CREATE TABLE settings (key TEXT PRIMARY KEY, value TEXT NOT NULL, type TEXT NOT NULL DEFAULT "string", updated_at INTEGER NOT NULL DEFAULT 0)',
              );
            },
          ),
        );
        SettingsService.init(db);
        await SettingsService.setString('sample.key', 'hello');
      });

      await tester.pumpWidget(
        MaterialApp(
          themeMode: ThemeMode.dark,
          darkTheme: MakawTheme.materialDarkTheme,
          home: SettingsPage(
            themeMode: 'dark',
            onThemeChanged: (_) {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(find.text('Raw settings'), 200);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Raw settings'));
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80)));
      await tester.pumpAndSettle();

      expect(find.text('sample.key'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.delete_outline));
      await tester.pumpAndSettle();

      expect(find.text('Delete setting?'), findsOneWidget);
      await tester.tap(find.text('Delete'));
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80)));
      await tester.pumpAndSettle();

      expect(find.text('sample.key'), findsNothing);
      final remaining = await tester.runAsync(() => SettingsService.getString('sample.key'));
      expect(remaining, isNull);
      await tester.runAsync(() => db.close());
    });
  });
}
