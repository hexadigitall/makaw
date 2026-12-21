import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/app/providers/service_providers.dart';
import 'package:makaw/core/theme/makaw_theme.dart';
import 'package:makaw/core/ui/makaw_toast.dart';
import 'package:makaw/features/documents/data/services/makaw_trash_service.dart';
import 'package:makaw/features/music/data/services/music_player_service.dart';
import 'package:makaw/features/music/presentation/pages/music_player_page.dart';
import 'package:makaw/features/music/presentation/pages/music_playlist_page.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

class _MusicFixture {
  final Directory root;
  final Directory trashRoot;
  final Directory emptyScans;
  final File alphaFile;
  final File betaFile;
  final MusicPlayerService service;
  final MakawTrashService trash;

  _MusicFixture({
    required this.root,
    required this.trashRoot,
    required this.emptyScans,
    required this.alphaFile,
    required this.betaFile,
    required this.service,
    required this.trash,
  });

  void dispose() {
    service.dispose();
    for (final dir in [root, trashRoot, emptyScans]) {
      try {
        if (dir.existsSync()) dir.deleteSync(recursive: true);
      } catch (_) {}
    }
  }
}

_MusicFixture _seedMusic() {
  SharedPreferences.setMockInitialValues({});
  final root = Directory.systemTemp.createTempSync('makaw_music_sel_');
  final trashRoot = Directory.systemTemp.createTempSync('makaw_music_sel_trash_');
  final emptyScans = Directory.systemTemp.createTempSync('makaw_music_sel_scan_');
  final alphaFile = File(p.join(root.path, 'alpha.mp3'))
    ..writeAsBytesSync(List<int>.filled(512, 1));
  final betaFile = File(p.join(root.path, 'beta.mp3'))
    ..writeAsBytesSync(List<int>.filled(512, 2));
  final service = MusicPlayerService()..debugSkipAudioPlayerPlayback = true;
  service.debugScanRootsOverride = [emptyScans.path];
  service.setSongsForTest([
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
  service.addToPlaylist('Road', 1);
  service.addToPlaylist('Road', 2);
  return _MusicFixture(
    root: root,
    trashRoot: trashRoot,
    emptyScans: emptyScans,
    alphaFile: alphaFile,
    betaFile: betaFile,
    service: service,
    trash: MakawTrashService(trashRootOverride: trashRoot.path),
  );
}

Future<void> _settleRealIo(WidgetTester tester, int iterations, bool Function() done) async {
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
      'Echo library selection bar is labeled, exposes Select toggle, and Move to Trash Undo restores tracks',
      (tester) async {
    final fx = _seedMusic();
    addTearDown(fx.dispose);
    tester.view.physicalSize = const Size(720, 1640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      MakawToast.dismiss();
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          musicPlayerServiceProvider.overrideWith((ref) => fx.service),
        ],
        child: MaterialApp(
          theme: MakawTheme.materialDarkTheme,
          home: Scaffold(
            body: MusicPlayerWidget(trashService: fx.trash),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('Alpha Song'), findsOneWidget);
    expect(find.text('Beta Song'), findsOneWidget);

    await tester.tap(find.byTooltip('Select songs'));
    await tester.pump();
    expect(find.text('0 selected'), findsOneWidget);
    for (final label in ['Play next', 'Queue', 'Playlist', 'Share', 'Delete']) {
      expect(find.text(label), findsOneWidget);
    }
    expect(find.byTooltip('Delete selected'), findsOneWidget);
    expect(find.byTooltip('Close selection'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('Select all'));
    await tester.pump();
    expect(find.text('2 selected'), findsOneWidget);
    expect(find.text('Deselect all'), findsOneWidget);

    await tester.tap(find.text('Deselect all'));
    await tester.pump();
    expect(find.text('0 selected'), findsOneWidget);
    expect(find.text('Select all'), findsOneWidget);
    expect(find.text('of 2 shown'), findsOneWidget);

    await tester.tap(find.text('Alpha Song'));
    await tester.pump();
    expect(find.text('1 selected'), findsOneWidget);
    expect(find.text('of 2 shown'), findsOneWidget);

    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(find.text('Remove 1 selected track?'), findsOneWidget);
    await tester.tap(find.text('Move to Trash'));
    await tester.pump();

    var undoFound = false;
    await _settleRealIo(tester, 40, () {
      undoFound = find.text('Undo').evaluate().isNotEmpty;
      return undoFound;
    });
    expect(fx.alphaFile.existsSync(), isFalse);
    expect(fx.betaFile.existsSync(), isTrue);
    expect(undoFound, isTrue);
    await tester.pump(const Duration(milliseconds: 400));

    await tester.tap(find.text('Undo'));
    await tester.pump();
    var restored = false;
    await _settleRealIo(tester, 40, () {
      restored = fx.alphaFile.existsSync();
      return restored;
    });
    expect(restored, isTrue);
    expect(fx.alphaFile.readAsBytesSync().length, 512);
    await tester.pump(const Duration(seconds: 7));
    MakawToast.dismiss();
    await tester.pump();
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
      'Playlist selection bar clarifies Remove vs Delete files, disables single-only Properties in multi-select, and Undo restores playlist membership',
      (tester) async {
    final fx = _seedMusic();
    addTearDown(fx.dispose);
    tester.view.physicalSize = const Size(720, 1640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      MakawToast.dismiss();
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: MakawTheme.materialDarkTheme,
        home: Scaffold(
          body: MusicPlaylistPage(
            service: fx.service,
            playlistName: 'Road',
            trashService: fx.trash,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Alpha Song'), findsOneWidget);
    expect(find.text('Beta Song'), findsOneWidget);

    await tester.tap(find.byTooltip('Select songs'));
    await tester.pump();
    expect(find.text('0 selected'), findsOneWidget);
    for (final label in [
      'Play next',
      'Queue',
      'Playlist',
      'Share',
      'Properties',
      'Remove',
      'Delete files',
    ]) {
      expect(find.text(label), findsOneWidget);
    }
    final propertiesButton = tester.widget<OutlinedButton>(
      find.ancestor(
        of: find.text('Properties'),
        matching: find.byType(OutlinedButton),
      ),
    );
    expect(propertiesButton.onPressed, isNull);
    expect(tester.takeException(), isNull);

    // Single selection enables Properties.
    await tester.tap(find.text('Alpha Song'));
    await tester.pump();
    expect(find.text('1 selected'), findsOneWidget);
    expect(find.text('of 2 in playlist'), findsOneWidget);
    final singleProperties = tester.widget<OutlinedButton>(
      find.ancestor(
        of: find.text('Properties'),
        matching: find.byType(OutlinedButton),
      ),
    );
    expect(singleProperties.onPressed, isNotNull);

    // Multi-selection disables Properties again.
    await tester.tap(find.text('Select all'));
    await tester.pump();
    expect(find.text('2 selected'), findsOneWidget);
    final multiProperties = tester.widget<OutlinedButton>(
      find.ancestor(
        of: find.text('Properties'),
        matching: find.byType(OutlinedButton),
      ),
    );
    expect(multiProperties.onPressed, isNull);

    // Remove from playlist (files stay) with Undo restoring membership.
    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();
    expect(find.text('Remove selected songs?'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'Remove'));
    await tester.pumpAndSettle();
    expect(fx.service.getPlaylistSongIds('Road'), isEmpty);
    expect(fx.alphaFile.existsSync(), isTrue);
    expect(fx.betaFile.existsSync(), isTrue);
    expect(find.text('Undo'), findsOneWidget);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(fx.service.getPlaylistSongIds('Road').toSet(), {1, 2});
    expect(find.text('Alpha Song'), findsOneWidget);

    // Delete files → Move to Trash → Undo restores the files on disk.
    await tester.tap(find.byTooltip('Select songs'));
    await tester.pump();
    await tester.tap(find.text('Select all'));
    await tester.pump();
    await tester.tap(find.text('Delete files'));
    await tester.pumpAndSettle();
    expect(find.text('Remove 2 tracks?'), findsOneWidget);
    await tester.tap(find.text('Move to Trash'));
    await tester.pump();

    var undoFound = false;
    await _settleRealIo(tester, 40, () {
      undoFound = find.text('Undo').evaluate().isNotEmpty;
      return undoFound;
    });
    expect(fx.alphaFile.existsSync(), isFalse);
    expect(fx.betaFile.existsSync(), isFalse);
    expect(undoFound, isTrue);
    await tester.pump(const Duration(milliseconds: 400));

    await tester.tap(find.text('Undo'));
    await tester.pump();
    var restored = false;
    await _settleRealIo(tester, 40, () {
      restored = fx.alphaFile.existsSync() && fx.betaFile.existsSync();
      return restored;
    });
    expect(restored, isTrue);
    await tester.pump(const Duration(seconds: 7));
    MakawToast.dismiss();
    await tester.pump();
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
