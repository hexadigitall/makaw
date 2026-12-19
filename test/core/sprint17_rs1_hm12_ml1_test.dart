import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/core/services/session_restore_state.dart';
import 'package:makaw/core/theme/makaw_theme.dart';
import 'package:makaw/features/manager/presentation/pages/settings_page.dart';
import 'package:makaw/features/media/data/services/image_viewer_service.dart';
import 'package:makaw/features/media/data/services/media_store_observer.dart';
import 'package:makaw/features/media/data/services/video_player_service.dart';
import 'package:makaw/features/music/data/services/music_player_service.dart';
import 'package:makaw/features/portal/domain/home_activity.dart';
import 'package:makaw/features/portal/domain/home_quick_actions.dart';
import 'package:makaw/features/portal/presentation/pages/makaw_home_portal_page.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('RS1 — 5-Workspace Session Restore & Startup Behavior Setting', () {
    test('sanitizes blocked/sensitive workspaces and paths and honors StartupBehavior', () {
      final blocked = const SessionRestoreState(
        workspace: 'passwords',
        browserUrl: 'https://secret.example',
      ).sanitize(behavior: StartupBehavior.resumeLastWorkspace);
      expect(blocked.workspace, 'home');

      final incognitoUrl = const SessionRestoreState(
        workspace: 'browser',
        browserUrl: '   ',
      ).sanitize(behavior: StartupBehavior.resumeLastWorkspace);
      expect(incognitoUrl.workspace, 'home');

      expect(
        SessionRestoreState.isSensitiveOrPrivatePath('/storage/emulated/0/Download/.makaw_private_downloads/secret.mp4'),
        isTrue,
      );
      expect(
        SessionRestoreState.isSensitiveOrPrivatePath('/storage/emulated/0/Android/data/com.whatsapp/Media'),
        isTrue,
      );
      expect(
        SessionRestoreState.isSensitiveOrPrivatePath('/storage/emulated/0/project/.env'),
        isTrue,
      );
      expect(
        SessionRestoreState.isSensitiveOrPrivatePath('/storage/emulated/0/Android/data/com.hexadigitall.makaw/files'),
        isFalse,
      );

      final tmp = Directory.systemTemp.createTempSync('makaw_rs1_dir_');
      addTearDown(() {
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      });

      final filesState = SessionRestoreState(
        workspace: 'files',
        explorerPath: tmp.path,
        savedAtMs: 123456,
      );
      final encoded = filesState.toJsonString();
      final decoded = SessionRestoreState.fromJsonString(encoded)
          .sanitize(behavior: StartupBehavior.resumeLastWorkspace);
      expect(decoded.workspace, 'files');
      expect(decoded.explorerPath, tmp.path);

      // Missing folder falls back safely to Files root without dead-end crash.
      final missingDir = SessionRestoreState(
        workspace: 'files',
        explorerPath: p.join(tmp.path, 'deleted_folder'),
      ).sanitize(behavior: StartupBehavior.resumeLastWorkspace);
      expect(missingDir.workspace, 'files');
      expect(missingDir.explorerPath, isNull);

      // Sensitive folder is stripped from explorerPath.
      final privateFiles = const SessionRestoreState(
        workspace: 'files',
        explorerPath: '/storage/emulated/0/Download/.makaw_private_downloads',
      ).sanitize(
        behavior: StartupBehavior.resumeLastWorkspace,
        directoryExists: (_) => true,
      );
      expect(privateFiles.workspace, 'files');
      expect(privateFiles.explorerPath, isNull);

      // Start at Makaw Home overrides all workspace restoration.
      final startHome = const SessionRestoreState(
        workspace: 'studio',
        savedAtMs: 999,
      ).sanitize(behavior: StartupBehavior.startAtHome);
      expect(startHome.workspace, 'home');
    });

    testWidgets('SettingsPage exposes Startup behavior dialog and persists choice', (tester) async {
      SharedPreferences.setMockInitialValues({});
      StartupBehavior? latest;

      await tester.pumpWidget(
        MaterialApp(
          theme: MakawTheme.materialDarkTheme,
          home: SettingsPage(
            themeMode: 'dark',
            onThemeChanged: (_) {},
            onStartupBehaviorChanged: (b) => latest = b,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Startup behavior'), findsOneWidget);
      expect(find.text('Resume last workspace'), findsOneWidget);

      await tester.tap(find.text('Startup behavior'));
      await tester.pumpAndSettle();
      expect(find.text('Start at Perch (Home)'), findsOneWidget);

      await tester.tap(find.text('Start at Perch (Home)'));
      await tester.pumpAndSettle();

      expect(latest, StartupBehavior.startAtHome);
      expect(await SessionRestoreService.loadStartupBehavior(), StartupBehavior.startAtHome);
      expect(find.text('Start at Perch (Home)'), findsOneWidget);
    });
  });

  group('HM1 & HM2 — Home Activity Projection & Customizable Quick Actions', () {
    test('HomeQuickActionsStore enforces defaults, bounds (2..4), save & reset', () async {
      SharedPreferences.setMockInitialValues({});

      expect(await HomeQuickActionsStore.load(), HomeQuickActionsStore.defaultIds);

      // Too few items (<2) or unknown keys fall back to defaults cleanly.
      expect(HomeQuickActionsStore.sanitize(['music', 'bogus']), HomeQuickActionsStore.defaultIds);
      expect(
        HomeQuickActionsStore.sanitize(['music', 'video', 'music', 'ai', 'terminal', 'files']),
        [
          HomeQuickActionId.music,
          HomeQuickActionId.video,
          HomeQuickActionId.ai,
          HomeQuickActionId.terminal,
        ],
      );

      await HomeQuickActionsStore.save([
        HomeQuickActionId.files,
        HomeQuickActionId.studio,
        HomeQuickActionId.terminal,
      ]);
      expect(
        await HomeQuickActionsStore.load(),
        [HomeQuickActionId.files, HomeQuickActionId.studio, HomeQuickActionId.terminal],
      );

      expect(await HomeQuickActionsStore.reset(), HomeQuickActionsStore.defaultIds);
    });

    testWidgets('MakawHomePortalPage Customize sheet & History shortcut fit 360x640 portrait and 780x360 landscape', (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      var pinned = List<HomeQuickActionId>.from(HomeQuickActionsStore.defaultIds);
      var historyClicked = 0;

      await tester.pumpWidget(
        StatefulBuilder(
          builder: (_, setState) => MaterialApp(
            theme: MakawTheme.materialDarkTheme,
            home: MakawHomePortalPage(
              onNavigate: (_) {},
              onOpenEcosystem: (_) {},
              onOpenQrScanner: () {},
              onToggleIncognito: () {},
              onOpenAiAssistant: () {},
              onOpenSearch: () {},
              onNewTab: () {},
              quickActionIds: pinned,
              onQuickActionsChanged: (next) => setState(() => pinned = next),
              continueItems: [
                HomeActivityItem(
                  id: 'browser_https://example.com',
                  title: 'Example Article',
                  subtitle: 'Continue browsing',
                  icon: Icons.language_rounded,
                  accent: const Color(0xFF38BDF8),
                  onTap: () {},
                  onDismiss: () {},
                  secondaryActionLabel: 'View browser history',
                  secondaryActionIcon: Icons.history_rounded,
                  onSecondaryAction: () => historyClicked++,
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('New Tab'), findsOneWidget);
      expect(find.text('Search'), findsOneWidget);
      expect(find.text('Echo'), findsOneWidget);
      expect(find.text('Cinema'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Tap View browser history shortcut on Continue tile.
      await tester.tap(find.byTooltip('View browser history'));
      await tester.pumpAndSettle();
      expect(historyClicked, 1);

      // Open Customize sheet, unpin Video, pin Studio, and save.
      await tester.tap(find.text('Customize'));
      await tester.pumpAndSettle();
      expect(find.text('Customize Quick Actions'), findsOneWidget);

      final videoTile = find.widgetWithText(ListTile, 'Open Cinema (Video) library');
      final unpinVideo = find.descendant(of: videoTile, matching: find.byTooltip('Unpin'));
      await tester.tap(unpinVideo);
      await tester.pumpAndSettle();

      final filesTile = find.widgetWithText(ListTile, 'Browse device folders');
      final pinFiles = find.descendant(of: filesTile, matching: find.byTooltip('Pin action'));
      await tester.dragUntilVisible(
        pinFiles,
        find.byType(ListView).last,
        const Offset(0, -100),
      );
      await tester.pumpAndSettle();
      await tester.tap(pinFiles);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();

      expect(pinned.contains(HomeQuickActionId.files), isTrue);
      expect(pinned.contains(HomeQuickActionId.video), isFalse);
      expect(tester.takeException(), isNull);

      // Rotate to 780x360 landscape -> zero overflow.
      tester.view.physicalSize = const Size(780, 360);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });

  group('ML1 — Live MediaStore Change Coordinator & Service Reconciliation', () {
    test('coalesces dirty media kinds, prevents overlapping runs, and re-runs if invalidated mid-flight', () async {
      final coordinator = MediaStoreChangeCoordinator();
      var videoCalls = 0;
      var audioCalls = 0;
      var imageCalls = 0;
      final blocker = Completer<void>();

      coordinator.bind(
        onReconcileVideo: () async {
          videoCalls++;
          if (videoCalls == 1) {
            await blocker.future;
          }
        },
        onReconcileAudio: () async {
          audioCalls++;
        },
        onReconcileImages: () async {
          imageCalls++;
        },
      );

      coordinator.markDirty(['video', 'audio']);
      final firstPass = coordinator.reconcileDirty();
      // Coalesced second call returns the active pass instead of overlapping.
      final coalesced = coordinator.reconcileDirty();
      expect(identical(firstPass, coalesced), isTrue);

      // Event arriving mid-reconcile stays dirty for the next pass.
      coordinator.markDirty(['images']);
      blocker.complete();
      await firstPass;

      expect(videoCalls, 1);
      expect(audioCalls, 1);
      expect(imageCalls, 0);
      expect(coordinator.hasDirtyImages, isTrue);

      await coordinator.reconcileDirty();
      expect(imageCalls, 1);
      expect(coordinator.hasAnyDirty, isFalse);

      // MediaStoreObserver handleNativeChange marks dirty cleanly.
      var marked = <String>{};
      MediaStoreObserver.instance.attach(
        onReconcileVideo: () async {},
        onReconcileAudio: () async {},
        onReconcileImages: () async {},
        onMarkedDirty: (k) => marked = k,
      );
      MediaStoreObserver.instance.handleNativeChange(['video', 'audio']);
      expect(marked, {'video', 'audio'});
      await MediaStoreObserver.instance.reconcileOnResume();
    });

    test('Video, Music, and Image services skip idle reconcile and rescan cleanly when marked dirty', () async {
      SharedPreferences.setMockInitialValues({});
      final root = Directory.systemTemp.createTempSync('makaw_ml1_media_');
      addTearDown(() {
        if (root.existsSync()) root.deleteSync(recursive: true);
      });

      final payload = List<int>.filled(2048, 7);
      final videoFile = File(p.join(root.path, 'clip.mp4'))..writeAsBytesSync(payload);
      final songFile = File(p.join(root.path, 'track.mp3'))..writeAsBytesSync(payload);
      final imgFile = File(p.join(root.path, 'photo.jpg'))..writeAsBytesSync(payload);

      final videoSvc = VideoPlayerService();
      final musicSvc = MusicPlayerService();
      final imgSvc = ImageViewerService();

      await videoSvc.scanAllVideos(scanRootsOverride: [root.path]);
      await musicSvc.scanAllSongs(scanRootsOverride: [root.path]);
      await imgSvc.scanAllImages(scanRootsOverride: [root.path]);

      expect(videoSvc.allVideos.length, 1);
      expect(musicSvc.allSongs.length, 1);
      expect(imgSvc.allImages.length, 1);

      // Create new files on disk -> clean reconcileIfDirty does nothing until marked dirty.
      File(p.join(root.path, 'clip2.mp4')).writeAsBytesSync(payload);
      File(p.join(root.path, 'track2.mp3')).writeAsBytesSync(payload);
      File(p.join(root.path, 'photo2.jpg')).writeAsBytesSync(payload);

      await videoSvc.reconcileIfDirty(scanRootsOverride: [root.path]);
      expect(videoSvc.allVideos.length, 1);

      // Marking dirty reconciles new files non-destructively.
      videoSvc.markCatalogDirty();
      musicSvc.markCatalogDirty();
      imgSvc.markCatalogDirty();
      expect(videoSvc.isCatalogDirty, isTrue);
      expect(musicSvc.isCatalogDirty, isTrue);
      expect(imgSvc.isCatalogDirty, isTrue);

      await Future.wait([
        videoSvc.reconcileIfDirty(scanRootsOverride: [root.path]),
        musicSvc.reconcileIfDirty(scanRootsOverride: [root.path]),
        imgSvc.reconcileIfDirty(scanRootsOverride: [root.path]),
      ]);

      expect(videoSvc.isCatalogDirty, isFalse);
      expect(musicSvc.isCatalogDirty, isFalse);
      expect(imgSvc.isCatalogDirty, isFalse);
      expect(videoSvc.allVideos.any((v) => v.filePath == videoFile.path), isTrue);
      expect(videoSvc.allVideos.length, 2);
      expect(musicSvc.allSongs.any((s) => s.filePath == songFile.path), isTrue);
      expect(musicSvc.allSongs.length, 2);
      expect(imgSvc.allImages.any((i) => i.filePath == imgFile.path), isTrue);
      expect(imgSvc.allImages.length, 2);
    });
  });
}
