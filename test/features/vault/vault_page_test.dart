import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/core/services/privacy_gate_service.dart';
import 'package:makaw/features/vault/data/services/vault_service.dart';
import 'package:makaw/features/vault/domain/vault_models.dart';
import 'package:makaw/features/vault/presentation/pages/vault_page.dart';
import 'package:path/path.dart' as p;

/// In-memory double so widget tests never await real file I/O inside the
/// fake-async zone. Real file behaviour is covered by vault_service_test.
class _FakeVaultService extends VaultService {
  _FakeVaultService(this.publicDownloadsPath, List<String> names) {
    var tick = 0;
    for (final name in names) {
      final entry = VaultEntry(
        relativePath: name,
        name: name,
        extension: vaultExtensionOf(name),
        category: vaultCategoryForPath(name),
        sizeBytes: 1024,
        modifiedAt: DateTime(2026, 12, 16, 12),
        addedAt: DateTime(2026, 12, 16, 12).add(Duration(seconds: tick++)),
        source: VaultSource.added,
      );
      _fake[entry.id] = entry;
    }
  }

  final String publicDownloadsPath;
  final Map<String, VaultEntry> _fake = {};

  @override
  bool get isInitialized => true;

  @override
  bool get isLoading => false;

  @override
  String get rootPath => 'vault';

  @override
  List<VaultEntry> get entries =>
      List.unmodifiable(_fake.values.toList().reversed);

  @override
  List<VaultEntry> entriesIn(VaultCategory? category) {
    final all = entries;
    if (category == null) return all;
    return List.unmodifiable(all.where((e) => e.category == category));
  }

  @override
  int countIn(VaultCategory? category) => entriesIn(category).length;

  @override
  int get totalBytes => _fake.values.fold(0, (sum, e) => sum + e.sizeBytes);

  @override
  int get totalCount => _fake.length;

  @override
  bool get isEmpty => _fake.isEmpty;

  @override
  String absolutePath(VaultEntry entry) => p.join('vault', entry.relativePath);

  void injectForTest(VaultEntry entry) {
    _fake[entry.id] = entry;
    notifyListeners();
  }

  @override
  Future<void> ensureInitialized() async {}

  @override
  Future<void> reconcile() async => notifyListeners();

  @override
  Future<VaultRemoveResult> removeEntries(List<String> relativePaths) async {
    final errors = <String>[];
    final removedPaths = <String>[];
    var failed = 0;
    for (final id in relativePaths.toSet()) {
      final entry = _fake.remove(id);
      if (entry == null) {
        failed++;
        errors.add('$id: not in Vault');
      } else {
        removedPaths.add(absolutePath(entry));
      }
    }
    notifyListeners();
    return VaultRemoveResult(
      removedCount: removedPaths.length,
      failedCount: failed,
      errors: errors,
      removedPaths: removedPaths,
    );
  }

  @override
  Future<VaultRestoreResult> restoreEntries(
    List<String> relativePaths, {
    String? destinationDirectory,
  }) async {
    final errors = <String>[];
    final restoredPaths = <String>[];
    final restoredEntries = <VaultEntry>[];
    var failed = 0;
    for (final id in relativePaths.toSet()) {
      final entry = _fake.remove(id);
      if (entry == null) {
        failed++;
        errors.add('$id: not in Vault');
        continue;
      }
      final dest = p.join(
        destinationDirectory ?? publicDownloadsPath,
        entry.name,
      );
      try {
        File(dest).writeAsBytesSync(const [1, 2, 3]);
        restoredPaths.add(dest);
        restoredEntries.add(entry);
      } catch (e) {
        failed++;
        errors.add('${entry.name}: $e');
      }
    }
    notifyListeners();
    return VaultRestoreResult(
      restoredCount: restoredPaths.length,
      failedCount: failed,
      errors: errors,
      restoredPaths: restoredPaths,
      restoredEntries: restoredEntries,
    );
  }

  @override
  Future<VaultRestoreResult> restoreAll({String? destinationDirectory}) =>
      restoreEntries(_fake.keys.toList(), destinationDirectory: destinationDirectory);

  @override
  Future<VaultRemoveResult> removeAll() => removeEntries(_fake.keys.toList());
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory sandbox;
  late Directory publicDownloads;
  late _FakeVaultService service;

  Future<void> pumpVault(
    WidgetTester tester, {
    Future<void> Function(String absolutePath)? onOpenFile,
    Future<void> Function(List<String> paths)? onRestored,
    Future<void> Function(List<String> paths)? onRemoved,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1080, 2400);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(MaterialApp(
      home: VaultPage(
        service: service,
        onOpenFile: onOpenFile,
        onEntriesRestored: onRestored,
        onEntriesRemoved: onRemoved,
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
  }

  Future<void> unmount(WidgetTester tester) async {
    // Let any MakawToast dismiss timer complete before the test ends.
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  }

  Finder appBarMenu() => find.descendant(
        of: find.byType(AppBar),
        matching: find.byIcon(Icons.more_vert_rounded),
      );

  setUp(() {
    privacyGateService.markUnlocked();
    sandbox = Directory.systemTemp.createTempSync('makaw_vault_ui_');
    publicDownloads = Directory(p.join(sandbox.path, 'downloads'))
      ..createSync();
  });

  tearDown(() {
    privacyGateService.lockNow();
    if (sandbox.existsSync()) sandbox.deleteSync(recursive: true);
  });

  testWidgets('exists with an inviting empty state and all categories',
      (tester) async {
    service = _FakeVaultService(publicDownloads.path, const []);
    await pumpVault(tester);
    await tester.pumpAndSettle();
    expect(find.text('Vault'), findsWidgets);
    expect(find.text('Your Vault is empty'), findsOneWidget);
    expect(find.text('All (0)'), findsOneWidget);
    expect(find.text('Cinema (0)'), findsOneWidget);
    expect(find.text('Iris (0)'), findsOneWidget);
    expect(find.text('Echo (0)'), findsOneWidget);
    expect(find.text('Folio (0)'), findsOneWidget);
    expect(find.text('Other (0)'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('lists categorized entries, filters by category and opens them',
      (tester) async {
    service = _FakeVaultService(publicDownloads.path,
        ['movie.mp4', 'photo.png', 'song.mp3', 'doc.pdf', 'pack.zip']);
    String? opened;
    await pumpVault(tester, onOpenFile: (path) async => opened = path);
    await tester.pumpAndSettle();

    expect(find.text('All (5)'), findsOneWidget);
    expect(find.text('Cinema (1)'), findsOneWidget);
    expect(find.text('Iris (1)'), findsOneWidget);
    expect(find.text('Echo (1)'), findsOneWidget);
    expect(find.text('Folio (1)'), findsOneWidget);
    expect(find.text('Other (1)'), findsOneWidget);
    for (final name in ['movie.mp4', 'photo.png', 'song.mp3', 'doc.pdf', 'pack.zip']) {
      expect(find.text(name), findsOneWidget);
    }

    await tester.tap(find.text('Cinema (1)'));
    await tester.pumpAndSettle();
    expect(find.text('movie.mp4'), findsOneWidget);
    expect(find.text('photo.png'), findsNothing);

    await tester.tap(find.text('All (5)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('movie.mp4'));
    await tester.pumpAndSettle();
    final entry = service.entries.firstWhere((e) => e.name == 'movie.mp4');
    expect(opened, service.absolutePath(entry));
    await unmount(tester);
  });

  testWidgets('long-press selects single/multiple and deletes after confirm',
      (tester) async {
    service = _FakeVaultService(
        publicDownloads.path, ['v1.mp4', 'v2.mp4', 'v3.mp4']);
    List<String>? removedPaths;
    await pumpVault(tester, onRemoved: (paths) async => removedPaths = paths);
    await tester.pumpAndSettle();

    await tester.longPress(find.text('v1.mp4'));
    await tester.pumpAndSettle();
    expect(find.text('1 selected'), findsOneWidget);
    expect(find.text('Delete'), findsOneWidget);
    expect(find.text('Restore'), findsOneWidget);

    await tester.tap(find.text('v2.mp4'));
    await tester.pumpAndSettle();
    expect(find.text('2 selected'), findsOneWidget);
    expect(find.text('Delete'), findsOneWidget);

    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(find.text('Delete from Vault?'), findsOneWidget);
    await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.widgetWithText(FilledButton, 'Delete')));
    await tester.pumpAndSettle();

    expect(removedPaths, isNotNull);
    expect(removedPaths!.length, 2);
    expect(service.totalCount, 1);
    expect(service.entries.single.name, 'v3.mp4');
    expect(find.text('All (1)'), findsOneWidget);
    expect(find.text('v1.mp4'), findsNothing);
    expect(find.text('v2.mp4'), findsNothing);

    // Single-item delete through the item menu.
    await tester.tap(find.descendant(
      of: find.byType(ListTile),
      matching: find.byIcon(Icons.more_vert_rounded),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete permanently'));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.widgetWithText(FilledButton, 'Delete')));
    await tester.pumpAndSettle();
    expect(service.entries, isEmpty);
    expect(find.text('Your Vault is empty'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('restore single selection moves the file back to public storage',
      (tester) async {
    service = _FakeVaultService(publicDownloads.path, ['holiday.jpg']);
    List<String>? restoredPaths;
    await pumpVault(tester, onRestored: (paths) async => restoredPaths = paths);
    await tester.pumpAndSettle();

    await tester.longPress(find.text('holiday.jpg'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Restore'));
    await tester.pumpAndSettle();
    expect(find.text('Restore to device?'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Restore'));
    await tester.pumpAndSettle();

    expect(restoredPaths, isNotNull);
    expect(restoredPaths!.length, 1);
    expect(p.dirname(restoredPaths!.single), publicDownloads.path);
    expect(File(restoredPaths!.single).existsSync(), isTrue);
    expect(service.entries, isEmpty);
    await unmount(tester);
  });

  testWidgets('overflow menu restores all and deletes all', (tester) async {
    service = _FakeVaultService(publicDownloads.path, ['a.pdf', 'b.mp4']);
    List<String>? restored;
    List<String>? removed;
    await pumpVault(
      tester,
      onRestored: (paths) async => restored = paths,
      onRemoved: (paths) async => removed = paths,
    );
    await tester.pumpAndSettle();

    await tester.tap(appBarMenu());
    await tester.pumpAndSettle();
    await tester.tap(find.text('Restore all to device'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Restore'));
    await tester.pumpAndSettle();
    expect(restored, isNotNull);
    expect(restored!.length, 2);
    expect(service.entries, isEmpty);
    expect(find.text('Your Vault is empty'), findsOneWidget);

    // Re-seed and delete all from the overflow menu.
    for (final name in ['c.jpg', 'd.mp3']) {
      final entry = VaultEntry(
        relativePath: name,
        name: name,
        extension: vaultExtensionOf(name),
        category: vaultCategoryForPath(name),
        sizeBytes: 512,
        modifiedAt: DateTime(2026, 12, 16, 12),
        addedAt: DateTime(2026, 12, 16, 12, 1),
        source: VaultSource.added,
      );
      service.injectForTest(entry);
    }
    await tester.pumpAndSettle();
    await tester.tap(appBarMenu());
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete all from Vault'));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.widgetWithText(FilledButton, 'Delete')));
    await tester.pumpAndSettle();
    expect(removed, isNotNull);
    expect(removed!.length, 2);
    expect(service.entries, isEmpty);
    expect(find.text('Your Vault is empty'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('locks and conceals content when the gate session ends',
      (tester) async {
    service = _FakeVaultService(publicDownloads.path, ['secret.mp4']);
    await pumpVault(tester);
    await tester.pumpAndSettle();
    expect(find.text('secret.mp4'), findsOneWidget);

    privacyGateService.lockNow();
    await tester.pumpAndSettle();
    expect(find.text('Vault is locked'), findsOneWidget);
    expect(find.text('Unlock Vault'), findsOneWidget);
    expect(find.text('secret.mp4'), findsNothing);
    await unmount(tester);
  });
}
