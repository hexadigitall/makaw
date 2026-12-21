import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/app/providers/service_providers.dart';
import 'package:makaw/core/theme/makaw_theme.dart';
import 'package:makaw/core/ui/makaw_toast.dart';
import 'package:makaw/features/documents/data/services/makaw_trash_service.dart';
import 'package:makaw/features/media/data/services/video_player_service.dart';
import 'package:makaw/features/media/presentation/pages/video_player_page.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

const _settle = Duration(milliseconds: 100);

Future<void> _pumpSettled(WidgetTester tester) async {
  await tester.pumpAndSettle(
    _settle,
    EnginePhase.sendSemanticsUpdate,
    const Duration(seconds: 3),
  );
}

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
      'Cinema selection bar is labeled, exposes More sheet, toggles select-all and restores trashed videos via Undo',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final tempDir = Directory.systemTemp.createTempSync('makaw_video_sel_');
    final trashRoot = Directory.systemTemp.createTempSync('makaw_video_sel_trash_');
    addTearDown(() {
      for (final dir in [tempDir, trashRoot]) {
        try {
          if (dir.existsSync()) dir.deleteSync(recursive: true);
        } catch (_) {}
      }
      MakawToast.dismiss();
    });
    final downloadDir = Directory(p.join(tempDir.path, 'Download'))..createSync();
    final inception = File(
      p.join(downloadDir.path, 'Inception.2010.1080p.WEB-DL.mp4'),
    )..writeAsBytesSync(List<int>.filled(8192, 1));
    final interstellar = File(
      p.join(downloadDir.path, 'Interstellar.2014.1080p.WEB-DL.mp4'),
    )..writeAsBytesSync(List<int>.filled(8192, 2));

    final service = VideoPlayerService();
    addTearDown(service.dispose);
    final emptyScans = Directory(p.join(tempDir.path, 'empty_scans'))..createSync();
    await tester.runAsync(
      () => service.scanAllVideos(force: true, scanRootsOverride: [tempDir.path]),
    );
    service.debugScanRootsOverride = [emptyScans.path];
    service.setVideoDurationForTest(inception.path, 148 * 60 * 1000);
    service.setVideoDurationForTest(interstellar.path, 169 * 60 * 1000);
    final trash = MakawTrashService(trashRootOverride: trashRoot.path);

    tester.view.physicalSize = const Size(720, 1640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          videoPlayerServiceProvider.overrideWith((ref) => service),
        ],
        child: MaterialApp(
          theme: MakawTheme.materialDarkTheme,
          home: Scaffold(
            body: VideoPlayerWidget(trashService: trash),
          ),
        ),
      ),
    );
    await _pumpSettled(tester);
    await tester.tap(find.text('All'));
    await _pumpSettled(tester);
    expect(find.text('Inception (2010)'), findsOneWidget);
    expect(find.text('Interstellar (2014)'), findsOneWidget);

    // Enter selection mode via the toolbar overflow -> Select.
    await tester.tap(find.byIcon(Icons.more_vert).first);
    await _pumpSettled(tester);
    await tester.tap(find.text('Select'));
    await _pumpSettled(tester);

    expect(find.text('0 selected'), findsOneWidget);
    expect(find.text('of 2 shown'), findsOneWidget);
    for (final label in ['Play', 'Move', 'Vault', 'Share', 'Delete']) {
      expect(find.text(label), findsOneWidget);
    }
    expect(find.byTooltip('More selection actions'), findsOneWidget);
    expect(find.byTooltip('Cancel selection'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('Select all'));
    await _pumpSettled(tester);
    expect(find.text('2 selected'), findsOneWidget);
    expect(find.text('Deselect all'), findsOneWidget);

    await tester.tap(find.text('Deselect all'));
    await _pumpSettled(tester);
    expect(find.text('0 selected'), findsOneWidget);
    expect(find.text('Select all'), findsOneWidget);

    await tester.tap(find.text('Inception (2010)'));
    await _pumpSettled(tester);
    expect(find.text('1 selected'), findsOneWidget);
    expect(find.text('of 2 shown'), findsOneWidget);

    // More sheet surfaces the secondary batch actions as labeled rows.
    await tester.tap(find.byTooltip('More selection actions'));
    await _pumpSettled(tester);
    expect(find.text('Add to play queue'), findsOneWidget);
    expect(find.text('Add to playlist…'), findsOneWidget);
    expect(find.text('Change category…'), findsOneWidget);
    expect(find.text('Set series name…'), findsOneWidget);
    await tester.tapAt(const Offset(10, 10));
    await _pumpSettled(tester);

    await tester.tap(find.text('Delete'));
    await _pumpSettled(tester);
    expect(find.text('Remove 1 video?'), findsOneWidget);
    await tester.tap(find.text('Move to Trash'));
    await tester.pump();

    var undoFound = false;
    await _settleRealIo(tester, 50, () {
      undoFound = find.text('Undo').evaluate().isNotEmpty;
      return undoFound;
    });
    expect(undoFound, isTrue);
    final deletedOne = !inception.existsSync() || !interstellar.existsSync();
    final bothGone = !inception.existsSync() && !interstellar.existsSync();
    expect(deletedOne, isTrue);
    expect(bothGone, isFalse);
    await tester.pump(const Duration(milliseconds: 400));

    await tester.tap(find.text('Undo'));
    await tester.pump();
    var restored = false;
    await _settleRealIo(tester, 50, () {
      restored = inception.existsSync() && interstellar.existsSync();
      return restored;
    });
    expect(restored, isTrue);
    await tester.pump(const Duration(seconds: 7));
    MakawToast.dismiss();
    await tester.pump();
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
