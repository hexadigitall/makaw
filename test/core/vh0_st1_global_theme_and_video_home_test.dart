import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/core/theme/makaw_theme.dart';
import 'package:makaw/features/browser/presentation/pages/browser_active_page.dart';
import 'package:makaw/features/browser/presentation/pages/browser_new_tab_view.dart';
import 'package:makaw/features/documents/presentation/pages/document_page.dart';
import 'package:makaw/features/history/presentation/pages/makaw_history_page.dart';
import 'package:makaw/features/manager/presentation/pages/bookmarks_page.dart';
import 'package:makaw/features/manager/presentation/pages/downloads_page.dart';
import 'package:makaw/features/media/data/services/image_viewer_service.dart';
import 'package:makaw/features/media/data/services/video_player_service.dart';
import 'package:makaw/features/media/presentation/pages/media_library_page.dart';
import 'package:makaw/features/media/presentation/pages/video_player_page.dart';
import 'package:makaw/features/music/data/services/music_player_service.dart';
import 'package:makaw/features/music/presentation/pages/music_player_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget _lightHost(Widget child) {
  return ProviderScope(
    child: MaterialApp(
      theme: MakawTheme.materialLightTheme,
      darkTheme: MakawTheme.materialDarkTheme,
      themeMode: ThemeMode.light,
      home: child,
    ),
  );
}

class _TearDownNotifyHost extends StatefulWidget {
  final VideoPlayerService service;
  final Widget child;
  const _TearDownNotifyHost({required this.service, required this.child});

  @override
  State<_TearDownNotifyHost> createState() => _TearDownNotifyHostState();
}

class _TearDownNotifyHostState extends State<_TearDownNotifyHost> {
  @override
  void initState() {
    super.initState();
    widget.service.addListener(_onServiceChange);
  }

  void _onServiceChange() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.service.removeListener(_onServiceChange);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _DisposeCallerWidget extends StatefulWidget {
  final VideoPlayerService service;
  const _DisposeCallerWidget({required this.service});

  @override
  State<_DisposeCallerWidget> createState() => _DisposeCallerWidgetState();
}

class _DisposeCallerWidgetState extends State<_DisposeCallerWidget> {
  @override
  void dispose() {
    widget.service.stopActiveVideo(deferNotify: true);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('VH0 — Video resume safety & teardown', () {
    test('lastInProgress skips non-existent and completed entries and prunes missing files', () async {
      SharedPreferences.setMockInitialValues({});
      final tempDir = await Directory.systemTemp.createTemp('makaw_vh0_test_');
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      final missingFile = File('${tempDir.path}/Carrie - S01E06.mp4')..writeAsBytesSync([0, 1, 2]);
      final completedFile = File('${tempDir.path}/CompletedMovie.mp4')..writeAsBytesSync([0, 1, 2]);
      final validFile = File('${tempDir.path}/InProgressShow.mp4')..writeAsBytesSync([0, 1, 2]);

      final service = VideoPlayerService();
      service.saveResume(missingFile.path, 500000, 1000000);
      service.saveResume(completedFile.path, 980000, 1000000); // within 45s of end
      service.saveResume(validFile.path, 250000, 1000000);

      // Delete the furthest-watched file on disk.
      missingFile.deleteSync();

      expect(service.lastInProgress, equals(validFile.path));
      expect(service.hasResume(missingFile.path), isTrue);

      service.pruneMissingResumeEntries();
      expect(service.hasResume(missingFile.path), isFalse);
      expect(service.hasResume(validFile.path), isTrue);
    });

    testWidgets('stopActiveVideo(deferNotify: true) inside dispose() throws no locked-tree exception', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final service = VideoPlayerService();
      service.setActiveVideo(
        path: '/tmp/sample.mp4',
        title: 'Sample',
        isPlaying: true,
        positionMs: 1000,
        durationMs: 10000,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: _TearDownNotifyHost(
            service: service,
            child: _DisposeCallerWidget(service: service),
          ),
        ),
      );

      // Replace the subtree so _DisposeCallerWidget.dispose() executes during teardown.
      await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
      await tester.pump();
      expect(tester.takeException(), isNull);
    });

    testWidgets('DirectVideoPlayer on a missing file shows AppBar Back and Go Back button', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final missingPath = '${Directory.systemTemp.path}/nonexistent_makaw_${DateTime.now().microsecondsSinceEpoch}.mp4';

      await tester.pumpWidget(
        MaterialApp(
          theme: MakawTheme.materialLightTheme,
          home: DirectVideoPlayer(
            filePath: missingPath,
            title: 'Carrie - S01E06.mp4',
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(
        find.descendant(
          of: find.byType(AppBar),
          matching: find.byIcon(Icons.arrow_back),
        ),
        findsOneWidget,
      );
      expect(find.text('Go Back'), findsOneWidget);
    });
  });

  group('ST1 — Global Light theme across core workspaces', () {
    testWidgets('MediaLibraryPage renders with Light surface background', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final musicSvc = MusicPlayerService();
      final videoSvc = VideoPlayerService();
      final imageSvc = ImageViewerService();

      await tester.pumpWidget(
        _lightHost(
          MediaLibraryPage(
            musicService: musicSvc,
            videoService: videoSvc,
            imageService: imageSvc,
            onPlaySong: (_, __) {},
            onPlayVideo: (_) {},
            onOpenImage: (_) {},
            onHome: () {},
          ),
        ),
      );
      await tester.pump();

      expect(tester.takeException(), isNull);
      final scaffold = tester.widget<Scaffold>(find.byType(Scaffold).first);
      expect(scaffold.backgroundColor, MakawColors.light.bg);
    });

    testWidgets('BrowserNewTabView and BrowserActivePage render in Light mode cleanly', (tester) async {
      SharedPreferences.setMockInitialValues({});
      await tester.pumpWidget(
        _lightHost(
          BrowserNewTabView(
            onOpenMenu: () {},
            onShowTabs: () {},
            onNewTab: () {},
            onGoHome: () {},
            onNavigate: (_) {},
            onOpenBookmarks: () {},
            recentPages: const [],
            shortcuts: const [],
            tabCount: 1,
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      final ntpBg = tester.widget<ColoredBox>(
        find.descendant(
          of: find.byType(BrowserNewTabView),
          matching: find.byType(ColoredBox),
        ).first,
      );
      expect(ntpBg.color, MakawColors.light.bg);

      await tester.pumpWidget(
        _lightHost(
          Scaffold(
            body: BrowserActivePage(
              onBack: () {},
              onForward: () {},
              onHome: () {},
              onTabs: () {},
              onMenu: () {},
              onStop: () {},
              onReload: () {},
              onMediaTap: () {},
              onAi: () {},
              child: const SizedBox.shrink(),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
    });

    testWidgets('DownloadsPage, DocumentWidget, MakawHistoryPage, and BookmarksPage use Light surfaces', (tester) async {
      SharedPreferences.setMockInitialValues({});

      await tester.pumpWidget(_lightHost(const DownloadsPage()));
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(tester.widget<Scaffold>(find.byType(Scaffold).first).backgroundColor, MakawColors.light.bg);

      await tester.pumpWidget(
        _lightHost(
          DocumentWidget(
            openFile: (_) {},
            autoScan: false,
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(tester.widget<Scaffold>(find.byType(Scaffold).first).backgroundColor, MakawColors.light.bg);

      await tester.pumpWidget(_lightHost(MakawHistoryPage(onNavigate: (_) {})));
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(tester.widget<Scaffold>(find.byType(Scaffold).first).backgroundColor, MakawColors.light.bg);

      await tester.pumpWidget(_lightHost(const BookmarksPage()));
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(tester.widget<Scaffold>(find.byType(Scaffold).first).backgroundColor, MakawColors.light.bg);
    });

    testWidgets('VideoPlayerWidget and MusicPlayerWidget browse screens use Light background under LightTheme', (tester) async {
      SharedPreferences.setMockInitialValues({});

      await tester.pumpWidget(_lightHost(const VideoPlayerWidget()));
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(tester.widget<Scaffold>(find.byType(Scaffold).first).backgroundColor, MakawColors.light.bg);

      await tester.pumpWidget(_lightHost(const MusicPlayerWidget()));
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(tester.widget<Scaffold>(find.byType(Scaffold).first).backgroundColor, MakawColors.light.bg);
    });
  });
}
