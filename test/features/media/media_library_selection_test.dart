import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/core/theme/makaw_theme.dart';
import 'package:makaw/core/ui/makaw_toast.dart';
import 'package:makaw/features/documents/data/services/makaw_trash_service.dart';
import 'package:makaw/features/media/data/services/image_viewer_service.dart';
import 'package:makaw/features/media/data/services/video_player_service.dart';
import 'package:makaw/features/media/presentation/pages/media_library_page.dart';
import 'package:makaw/features/music/data/services/music_player_service.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _settleRealIo(
  WidgetTester tester,
  int iterations,
  bool Function() done,
) async {
  for (var i = 0; i < iterations && !done(); i++) {
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await tester.pump(const Duration(milliseconds: 200));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
      'Lounge library selection bar is labeled, scoped to visible media, and Move to Trash Undo restores files',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final root = Directory.systemTemp.createTempSync('makaw_lounge_sel_');
    final trashRoot = Directory.systemTemp.createTempSync('makaw_lounge_sel_trash_');
    addTearDown(() {
      for (final dir in [root, trashRoot]) {
        try {
          if (dir.existsSync()) dir.deleteSync(recursive: true);
        } catch (_) {}
      }
      MakawToast.dismiss();
    });

    final alphaFile = File(p.join(root.path, 'alpha.mp3'))
      ..writeAsBytesSync(List<int>.filled(512, 1));
    final betaFile = File(p.join(root.path, 'beta.mp3'))
      ..writeAsBytesSync(List<int>.filled(512, 2));
    final emptyScans = Directory(p.join(root.path, 'empty_scans'))..createSync();
    final musicSvc = MusicPlayerService();
    addTearDown(musicSvc.dispose);
    musicSvc.debugScanRootsOverride = [emptyScans.path];
    musicSvc.setSongsForTest([
      SongInfo(
        id: 1,
        title: 'Alpha Song',
        artist: 'Artist',
        album: 'Album',
        filePath: alphaFile.path,
        duration: 61000,
        size: 512,
      ),
      SongInfo(
        id: 2,
        title: 'Beta Song',
        artist: 'Artist',
        album: 'Album',
        filePath: betaFile.path,
        duration: 62000,
        size: 512,
      ),
    ]);
    final videoSvc = VideoPlayerService();
    addTearDown(videoSvc.dispose);
    videoSvc.debugScanRootsOverride = [emptyScans.path];
    final emptyVideoRoot = Directory(p.join(root.path, 'empty_videos'))..createSync();
    await tester.runAsync(
      () => videoSvc.scanAllVideos(force: true, scanRootsOverride: [emptyVideoRoot.path]),
    );
    final imageSvc = ImageViewerService();
    addTearDown(imageSvc.dispose);
    imageSvc.debugScanRootsOverride = [emptyScans.path];
    final trash = MakawTrashService(trashRootOverride: trashRoot.path);

    tester.view.physicalSize = const Size(720, 1640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: MakawTheme.materialDarkTheme,
        home: MediaLibraryPage(
          musicService: musicSvc,
          videoService: videoSvc,
          imageService: imageSvc,
          onPlaySong: (_, __) {},
          onPlayVideo: (_) {},
          onOpenImage: (_) {},
          onHome: () {},
          initialCategory: MediaCategory.music,
          trashService: trash,
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Alpha Song'), findsOneWidget);
    expect(find.text('Beta Song'), findsOneWidget);

    expect(find.byTooltip('Select items'), findsOneWidget);
    await tester.tap(find.byTooltip('Select items'));
    await tester.pumpAndSettle();
    expect(find.text('0 selected'), findsOneWidget);
    expect(find.text('of 2 shown'), findsOneWidget);
    expect(find.text('Select all'), findsOneWidget);
    for (final label in ['Play', 'ZIP', 'Share', 'Delete']) {
      expect(find.text(label), findsOneWidget);
    }
    expect(find.byTooltip('Delete selected'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('Select all'));
    await tester.pump();
    expect(find.text('2 selected'), findsOneWidget);
    expect(find.text('Deselect all'), findsOneWidget);

    // Deselect Beta so only Alpha stays selected for the delete check.
    await tester.tap(find.text('Beta Song'));
    await tester.pump();
    expect(find.text('1 selected'), findsOneWidget);
    expect(find.text('of 2 shown'), findsOneWidget);

    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(find.text('Remove 1 file?'), findsOneWidget);
    await tester.tap(find.text('Move to Trash'));
    await tester.pump();

    var undoFound = false;
    await _settleRealIo(tester, 50, () {
      undoFound = find.text('Undo').evaluate().isNotEmpty;
      return undoFound;
    });
    expect(alphaFile.existsSync(), isFalse);
    expect(betaFile.existsSync(), isTrue);
    expect(undoFound, isTrue);
    await tester.pump(const Duration(milliseconds: 400));

    await tester.tap(find.text('Undo'));
    await tester.pump();
    var restored = false;
    await _settleRealIo(tester, 50, () {
      restored = alphaFile.existsSync();
      return restored;
    });
    expect(restored, isTrue);
    expect(alphaFile.readAsBytesSync().length, 512);
    await tester.pump(const Duration(seconds: 7));
    MakawToast.dismiss();
    await tester.pump();
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
