import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/app/providers/service_providers.dart';
import 'package:makaw/core/services/privacy_gate_service.dart';
import 'package:makaw/features/media/data/services/video_player_service.dart';
import 'package:makaw/features/media/presentation/pages/video_player_page.dart';
import 'package:makaw/features/vault/data/services/vault_service.dart';
import 'package:makaw/features/vault/domain/vault_models.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

class _FakeVaultService extends VaultService {
  final List<String> movedInput = [];

  @override
  Future<VaultMoveResult> moveIntoVault(
    List<String> sourcePaths, {
    VaultSource source = VaultSource.added,
    bool includeSidecars = false,
  }) async {
    movedInput.addAll(sourcePaths);
    final entries = sourcePaths
        .map((path) => VaultEntry(
              relativePath: p.basename(path),
              name: p.basename(path),
              extension: vaultExtensionOf(path),
              category: vaultCategoryForPath(path),
              sizeBytes: 1,
              modifiedAt: DateTime(2026, 12, 16),
              addedAt: DateTime(2026, 12, 16),
              source: source,
              originalPath: path,
              originalName: p.basename(path),
            ))
        .toList(growable: false);
    return VaultMoveResult(
      movedCount: sourcePaths.length,
      skippedCount: 0,
      failedCount: 0,
      errors: const [],
      movedSourcePaths: List<String>.from(sourcePaths),
      movedEntries: entries,
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('detachMovedToVault clears public library records', () async {
    SharedPreferences.setMockInitialValues({});
    final dir = Directory.systemTemp.createTempSync('makaw_video_detach_');
    addTearDown(() {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });
    final movie = File(p.join(dir.path, 'holiday.mp4'))
      ..writeAsBytesSync(List<int>.filled(4096, 1));
    final service = VideoPlayerService();
    addTearDown(service.dispose);
    await service.scanAllVideos(force: true, scanRootsOverride: [dir.path]);
    final info =
        service.allVideos.firstWhere((v) => v.filePath == movie.path);
    service.saveResume(movie.path, 5000, 60000);
    service.toggleFavorite(info.id);
    expect(service.hasResume(movie.path), isTrue);
    expect(service.isFavorite(info.id), isTrue);

    await service.detachMovedToVault([movie.path]);
    expect(service.allVideos.any((v) => v.filePath == movie.path), isFalse);
    expect(service.hasResume(movie.path), isFalse);
    expect(service.isFavorite(info.id), isFalse);
  });

  testWidgets('video item menu and selection bar offer Move to Vault',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    privacyGateService.markUnlocked();
    addTearDown(privacyGateService.lockNow);
    final tempDir = Directory.systemTemp.createTempSync('makaw_video_vault_');
    addTearDown(() {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });
    final downloadDir = Directory(p.join(tempDir.path, 'Download'))
      ..createSync();
    final moviePath =
        p.join(downloadDir.path, 'Inception.2010.1080p.WEB-DL.mp4');
    File(moviePath).writeAsBytesSync(List<int>.filled(8192, 1));
    final service = VideoPlayerService();
    addTearDown(service.dispose);
    await tester.runAsync(
      () => service.scanAllVideos(force: true, scanRootsOverride: [tempDir.path]),
    );
    service.setVideoDurationForTest(moviePath, 148 * 60 * 1000);
    final fakeVault = _FakeVaultService();
    addTearDown(fakeVault.dispose);

    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1080, 2400);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(ProviderScope(
      overrides: [
        videoPlayerServiceProvider.overrideWith((ref) => service),
        vaultServiceProvider.overrideWith((ref) => fakeVault),
      ],
      child: const MaterialApp(
        home: Scaffold(body: VideoPlayerWidget()),
      ),
    ));
    await tester.pumpAndSettle(
      const Duration(milliseconds: 100),
      EnginePhase.sendSemanticsUpdate,
      const Duration(seconds: 3),
    );
    await tester.tap(find.text('Movies'));
    await tester.pumpAndSettle(
      const Duration(milliseconds: 100),
      EnginePhase.sendSemanticsUpdate,
      const Duration(seconds: 3),
    );
    expect(find.text('Inception (2010)'), findsOneWidget);

    // Selection mode exposes the Move to Vault action for single/multiple files.
    await tester.tap(find.byIcon(Icons.more_vert).first);
    await tester.pumpAndSettle(
      const Duration(milliseconds: 100),
      EnginePhase.sendSemanticsUpdate,
      const Duration(seconds: 3),
    );
    await tester.tap(find.text('Select'));
    await tester.pumpAndSettle(
      const Duration(milliseconds: 100),
      EnginePhase.sendSemanticsUpdate,
      const Duration(seconds: 3),
    );
    expect(find.byTooltip('Move to Vault'), findsOneWidget);
    await tester.tap(find.byTooltip('Cancel selection'));
    await tester.pumpAndSettle(
      const Duration(milliseconds: 100),
      EnginePhase.sendSemanticsUpdate,
      const Duration(seconds: 3),
    );

    // Single-item menu move.
    await tester.tap(find.byIcon(Icons.more_vert).last);
    await tester.pumpAndSettle(
      const Duration(milliseconds: 100),
      EnginePhase.sendSemanticsUpdate,
      const Duration(seconds: 3),
    );
    expect(find.text('Move to Vault'), findsOneWidget);
    await tester.tap(find.text('Move to Vault'));
    await tester.pumpAndSettle(
      const Duration(milliseconds: 100),
      EnginePhase.sendSemanticsUpdate,
      const Duration(seconds: 3),
    );
    expect(find.text('Move to Vault?'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Move to Vault'));
    await tester.pumpAndSettle(
      const Duration(milliseconds: 100),
      EnginePhase.sendSemanticsUpdate,
      const Duration(seconds: 3),
    );

    expect(fakeVault.movedInput, [moviePath]);
    expect(service.allVideos.any((v) => v.filePath == moviePath), isFalse);

    await tester.pump(const Duration(seconds: 3));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
}
