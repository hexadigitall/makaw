import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/core/brand/makaw_brand.dart';
import 'package:makaw/core/theme/makaw_theme.dart';
import 'package:makaw/features/media/data/services/image_viewer_service.dart';
import 'package:makaw/features/media/data/services/video_player_service.dart';
import 'package:makaw/features/media/presentation/pages/media_library_page.dart';
import 'package:makaw/features/music/data/services/music_player_service.dart';
import 'package:makaw/features/portal/domain/ecosystem.dart';
import 'package:makaw/features/portal/presentation/pages/makaw_home_portal_page.dart';
import 'package:makaw/features/portal/presentation/pages/universal_search_palette.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('universal brand labels keep plain workspace aliases', () {
    expect(MakawBrand.homeLabel, 'Perch (Home)');
    expect(MakawBrand.mediaLabel, 'Lounge (Media)');
    expect(MakawBrand.musicLabel, 'Echo (Music)');
    expect(MakawBrand.videoLabel, 'Cinema (Video)');
    expect(MakawBrand.documentsLabel, 'Folio (Documents)');
    expect(MakawBrand.browserLabel, 'Compass (Browser)');
    expect(MakawBrand.studioLabel, 'Anvil (Studio)');
    expect(MakawBrand.shellLabel, 'Shell (Terminal)');
    expect(MakawBrand.galleryLabel, 'Iris (Gallery)');
    expect(MakawBrand.photosLabel, 'Iris (Photos)');
    expect(MakawBrand.dual('Files', 'Files'), 'Files');
    expect(MakawBrand.matchesQuery('perch', 'Perch', 'Home'), isTrue);
    expect(MakawBrand.matchesQuery('home', 'Perch', 'Home'), isTrue);
    expect(MakawBrand.matchesQuery('terminal', 'Shell', 'Terminal'), isTrue);
    expect(MakawBrand.matchesQuery('folio', 'Folio', 'Documents', ['Docs']), isTrue);
    expect(MakawBrand.matchesQuery('docs', 'Folio', 'Documents', ['Docs']), isTrue);
    expect(MakawBrand.matchesQuery('unknown', 'Folio', 'Documents'), isFalse);
  });

  test('MakawSystem keeps stable internal ids with brand and alias labels', () {
    expect(
      MakawSystem.values.map((s) => s.id).toList(),
      [
        'browser',
        'media',
        'documents',
        'files',
        'code_studio',
        'terminal',
        'settings',
        'cloud',
      ],
    );
    final byId = {for (final s in MakawSystem.values) s.id: s};
    expect(byId['browser']!.name, 'Compass');
    expect(byId['browser']!.alias, 'Browser');
    expect(byId['browser']!.dualLabel, 'Compass (Browser)');
    expect(byId['media']!.dualLabel, 'Lounge (Media)');
    expect(byId['documents']!.dualLabel, 'Folio (Documents)');
    expect(byId['code_studio']!.dualLabel, 'Anvil (Studio)');
    expect(byId['terminal']!.dualLabel, 'Shell (Terminal)');
    expect(byId['files']!.dualLabel, 'Files (File Explorer)');
  });

  testWidgets('Home launcher tiles use universal brand names with dual-alias semantics',
      (tester) async {
    tester.view.physicalSize = const Size(390, 920);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: MakawTheme.materialDarkTheme,
        home: MakawHomePortalPage(
          onNavigate: (_) {},
          onOpenEcosystem: (_) {},
          onOpenQrScanner: () {},
          onToggleIncognito: () {},
          onOpenAiAssistant: () {},
          onOpenSearch: () {},
          onNewTab: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    for (final label in [
      'Anvil',
      'Shell',
      'Folio',
      'Lounge',
      'Compass',
      'Files',
    ]) {
      expect(find.text(label), findsOneWidget, reason: 'missing launcher tile $label');
    }
    for (final tooltip in [
      'Anvil (Studio)',
      'Shell (Terminal)',
      'Folio (Documents)',
      'Lounge (Media)',
      'Compass (Browser)',
      'Files (File Explorer)',
    ]) {
      expect(find.byTooltip(tooltip), findsOneWidget, reason: 'missing alias tooltip $tooltip');
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('Universal Search finds tools by brand name and plain alias',
      (tester) async {
    tester.view.physicalSize = const Size(390, 920);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final openedTools = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: MakawTheme.materialDarkTheme,
        home: UniversalSearchPalette(
          scanRootsOverride: const [],
          onOpenTool: openedTools.add,
          onOpenFile: (_) {},
          onSearchWeb: (_) {},
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    Future<void> expectTool(String query, String title) async {
      await tester.enterText(find.byType(TextField), query);
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text(title), findsWidgets, reason: 'query "$query" should find $title');
    }

    await expectTool('perch', 'Perch');
    await expectTool('home', 'Perch');
    await expectTool('compass', 'Compass');
    await expectTool('browser', 'Compass');
    await expectTool('anvil', 'Anvil');
    await expectTool('studio', 'Anvil');
    await expectTool('shell', 'Shell');
    await expectTool('terminal', 'Shell');
    await expectTool('folio', 'Folio');
    await expectTool('documents', 'Folio');
    await expectTool('lounge', 'Lounge');
    await expectTool('media', 'Lounge');
    await expectTool('echo', 'Echo');
    await expectTool('music', 'Echo');
    await expectTool('cinema', 'Cinema');
    await expectTool('video', 'Cinema');
    await expectTool('iris', 'Iris');
    await expectTool('photos', 'Iris');

    await tester.enterText(find.byType(TextField), 'perch');
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(find.text('Perch'));
    await tester.pump();
    expect(openedTools, ['home']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Lounge header and category pills expose Echo and Cinema only — Iris lives in its own tool',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: MakawTheme.materialLightTheme,
        home: MediaLibraryPage(
          musicService: MusicPlayerService(),
          videoService: VideoPlayerService(),
          onPlaySong: (_, __) {},
          onPlayVideo: (_) {},
          onHome: () {},
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Lounge'), findsOneWidget);
    expect(find.text('Media Library'), findsOneWidget);
    expect(find.text('Echo'), findsOneWidget);
    expect(find.text('Cinema'), findsOneWidget);
    expect(find.byTooltip('Echo (Music)'), findsOneWidget);
    expect(find.byTooltip('Cinema (Video)'), findsOneWidget);
    // Photos were removed from Lounge — Iris is the gallery/photo tool.
    expect(find.text('Iris'), findsNothing);
    expect(find.byTooltip('Iris (Photos)'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
