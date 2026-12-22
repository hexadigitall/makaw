import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/app/providers/service_providers.dart';
import 'package:makaw/features/documents/data/services/document_service.dart';
import 'package:makaw/features/documents/data/services/document_state_service.dart';
import 'package:makaw/features/documents/presentation/pages/document_page.dart';
import 'package:makaw/features/media/application/media_freshness_tracker.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final now = DateTime(2026, 12, 22, 12);
  late DateTime clockNow;
  late Directory root;

  setUp(() {
    clockNow = now;
    MediaFreshnessTracker.instance.resetForTest(clock: () => clockNow);
    root = Directory.systemTemp.createTempSync('makaw_newbadge_');
  });

  tearDown(() {
    for (var attempt = 0; attempt < 5; attempt++) {
      try {
        if (root.existsSync()) root.deleteSync(recursive: true);
        break;
      } catch (_) {
        sleep(const Duration(milliseconds: 100));
      }
    }
  });

  File makeFile(String relPath, DateTime modified) {
    final f = File('${root.path}${Platform.pathSeparator}$relPath');
    f.parent.createSync(recursive: true);
    f.writeAsStringSync('x');
    f.setLastModifiedSync(modified);
    return f;
  }

  DocumentService seeded(List<File> files) {
    final svc = DocumentService();
    var id = 0;
    svc.seedDocumentsForTest([
      for (final f in files)
        DocumentFileInfo(
          id: ++id,
          filePath: f.path,
          fileName: f.uri.pathSegments.last,
          folder: f.parent.path,
          dateTime: f.statSync().modified,
          fileSize: f.lengthSync(),
          category: 'text',
        ),
    ]);
    return svc;
  }

  Widget app(DocumentService svc) => ProviderScope(
        overrides: [documentServiceProvider.overrideWith((ref) => svc)],
        child: MaterialApp(
          home: DocumentWidget(autoScan: false, openFile: (_) {}),
        ),
      );

  testWidgets('old file in a Download folder is no longer NEW',
      (tester) async {
    final old = makeFile(
        'Download${Platform.pathSeparator}old-note.md',
        now.subtract(const Duration(days: 30)));
    await tester.pumpWidget(app(seeded([old])));
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('NEW'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('fresh unseen file shows NEW', (tester) async {
    final fresh = makeFile(
        'fresh.md', now.subtract(const Duration(hours: 2)));
    await tester.pumpWidget(app(seeded([fresh])));
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('NEW'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('fresh but already-seen file is not NEW', (tester) async {
    final fresh = makeFile(
        'seen.md', now.subtract(const Duration(hours: 2)));
    await DocumentStateService.saveProgress(
      fresh.path,
      title: 'seen.md',
      scrollProgress: 0.4,
    );
    await tester.pumpWidget(app(seeded([fresh])));
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('NEW'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  group('tracker ceilings (shared rules)', () {
    test('49h arrival expires; 47h + sighted 25h ago expires', () {
      final path = '${root.path}${Platform.pathSeparator}a.md';
      final modified = now.subtract(const Duration(hours: 47));
      expect(
        MediaFreshnessTracker.instance
            .isNew(path, fileModifiedAt: modified),
        isTrue,
      );
      MediaFreshnessTracker.instance.markSighted(path);
      clockNow = now.add(const Duration(hours: 26));
      expect(
        MediaFreshnessTracker.instance
            .isNew(path, fileModifiedAt: modified),
        isFalse,
        reason: 'sighted >24h ago must expire even inside 48h arrival',
      );
    });

    test('opened files are never NEW again', () {
      final path = '${root.path}${Platform.pathSeparator}b.md';
      final modified = now.subtract(const Duration(hours: 1));
      expect(
        MediaFreshnessTracker.instance
            .isNew(path, fileModifiedAt: modified),
        isTrue,
      );
      MediaFreshnessTracker.instance.markOpened(path);
      expect(
        MediaFreshnessTracker.instance
            .isNew(path, fileModifiedAt: modified),
        isFalse,
      );
    });
  });
}
