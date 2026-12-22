import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_code_editor/flutter_code_editor.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/features/browser/application/download_naming_resolver.dart';
import 'package:makaw/features/browser/presentation/providers/download_service.dart';
import 'package:makaw/features/studio/application/studio_workspace_index.dart';
import 'package:makaw/features/studio/data/studio_project.dart';
import 'package:makaw/features/studio/data/terminal_engine.dart';
import 'package:makaw/features/studio/presentation/pages/makaw_ide_workspace.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

class _NoProcessEngine extends MakawTerminalEngine {
  @override
  void startSession({
    String workingDirectory = '',
    String? executable,
    List<String> arguments = const [],
  }) {
    terminal.write('Studio Quick Open fixture shell\r\n');
  }
}

void main() {
  group('DN1 — DownloadNamingResolver & Transfer Verification', () {
    test('resolves RFC 5987 filename*, explicit rename + variantLabel, batch isolation, UTF-8 byte bound & reserved names', () {
      // 1. RFC 5987 UTF-8 filename* beats opaque URL leaf
      final utfCd = DownloadNamingResolver.resolve(
        url: 'https://cdn.example.org/get/9876543210',
        contentDisposition: "attachment; filename*=UTF-8''Caf%C3%A9%20Guide.pdf; filename=\"fallback.bin\"",
        contentType: 'application/pdf',
      );
      expect(utfCd.filename, 'Café Guide.pdf');
      expect(utfCd.displayTitle, 'Café Guide');

      // 2. Explicit user rename preserves base & appends clean variant label
      final userRenamed = DownloadNamingResolver.resolve(
        url: 'https://cdn.example.org/streams/483920.mp4',
        explicitUserName: 'Harbour Documentary',
        variantLabel: '720p',
        pageTitle: 'Some Unrelated Page Title',
        contentType: 'video/mp4',
      );
      expect(userRenamed.filename, 'Harbour Documentary (720p).mp4');
      expect(userRenamed.displayTitle, 'Harbour Documentary');

      // 3. Batch mode does NOT smudge generic page title across multiple assets
      final batchItem = DownloadNamingResolver.resolve(
        url: 'https://cdn.example.org/assets/83729104.mp4',
        pageTitle: 'Awesome Series Season 1 Downloads',
        contentType: 'video/mp4',
        isBatch: true,
      );
      expect(batchItem.filename, 'Video.mp4');

      // 4. Multi-byte UTF-8 leaf stays <= 180 UTF-8 bytes without splitting runes
      final longUnicode = '${'漢' * 80}.pdf';
      final bounded = DownloadNamingResolver.resolve(
        url: 'https://example.org/files/doc.pdf',
        explicitUserName: longUnicode,
        contentType: 'application/pdf',
      );
      expect(utf8.encode(bounded.filename).length, lessThanOrEqualTo(180));
      expect(bounded.filename.endsWith('.pdf'), isTrue);

      // 5. Windows reserved names are safely prefixed
      final reserved = DownloadNamingResolver.resolve(
        url: 'https://example.org/files/CON.pdf',
        contentType: 'application/pdf',
      );
      expect(reserved.filename, 'file_CON.pdf');
    });

    test('live HTTP streaming applies post-redirect leaf, prevents HTML/HLS disguises, and preserves non-clobber bytes', () async {
      HttpOverrides.global = null;

      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      final pdfBytes = utf8.encode('%PDF-1.7\n1 0 obj\n<< /Type /Catalog >>\nendobj\n%%EOF\n');
      final firstReportBytes = utf8.encode('%PDF-1.7\nEXISTING_BYTES_MUST_SURVIVE\n');
      final htmlBytes = utf8.encode('<!DOCTYPE html><html><body>Login required</body></html>');
      final m3u8Bytes = utf8.encode('#EXTM3U\n#EXT-X-VERSION:3\n#EXTINF:5.0,\nseg0.ts\n');

      server.listen((req) async {
        final path = req.uri.path;
        if (path == '/dl/999') {
          req.response.statusCode = HttpStatus.found;
          req.response.headers.set(
            HttpHeaders.locationHeader,
            'http://127.0.0.1:${server.port}/files/Annual_Report_2026.pdf',
          );
          await req.response.close();
          return;
        }
        if (path == '/files/Annual_Report_2026.pdf') {
          req.response.headers.contentType = ContentType('application', 'pdf');
          req.response.contentLength = pdfBytes.length;
          req.response.add(pdfBytes);
          await req.response.close();
          return;
        }
        if (path == '/invoice.pdf') {
          req.response.headers.contentType = ContentType('text', 'html', charset: 'utf-8');
          req.response.contentLength = htmlBytes.length;
          req.response.add(htmlBytes);
          await req.response.close();
          return;
        }
        if (path == '/clip.mp4') {
          req.response.headers.contentType = ContentType('application', 'octet-stream');
          req.response.contentLength = m3u8Bytes.length;
          req.response.add(m3u8Bytes);
          await req.response.close();
          return;
        }
        req.response.statusCode = HttpStatus.notFound;
        await req.response.close();
      });

      final tempDir = await Directory.systemTemp.createTemp('makaw_dn1_http_');
      final dlService = DownloadService(
        dio: Dio(),
        getDownloadDir: () => tempDir.path,
        historyDirectory: () async => tempDir,
        showNotification: (_) {},
      );
      addTearDown(() async {
        dlService.dispose();
        await dlService.ready;
        await dlService.flushHistory();
        try {
          await tempDir.delete(recursive: true);
        } catch (_) {}
      });

      Future<DownloadItem> runAndWait(
        String url, {
        String? explicitUserName,
      }) async {
        final item = await dlService.enqueue(
          url,
          explicitUserName: explicitUserName,
        );
        for (var i = 0; i < 320; i++) {
          if (item.state == DownloadState.completed ||
              item.state == DownloadState.failed) {
            return item;
          }
          await Future<void>.delayed(const Duration(milliseconds: 25));
        }
        return item;
      }

      final base = 'http://127.0.0.1:${server.port}';

      // Pre-seed Annual_Report_2026.pdf so redirected /dl/999 must commit without clobbering it!
      final existing = File(p.join(tempDir.path, 'Annual_Report_2026.pdf'));
      await existing.writeAsBytes(firstReportBytes, flush: true);

      final redirected = await runAndWait('$base/dl/999');
      expect(redirected.state, DownloadState.completed, reason: redirected.error);
      expect(redirected.filename, 'Annual_Report_2026 (1).pdf');
      expect(File(redirected.savePath!).readAsBytesSync(), pdfBytes);
      expect(existing.readAsBytesSync(), firstReportBytes);

      // HTML response pretending to be invoice.pdf -> forced to .html
      final htmlErr = await runAndWait('$base/invoice.pdf');
      expect(htmlErr.state, DownloadState.completed, reason: htmlErr.error);
      expect(htmlErr.filename, 'invoice.html');
      expect(File(htmlErr.savePath!).readAsBytesSync(), htmlBytes);

      // HLS playlist pretending to be clip.mp4 -> forced to .m3u8
      final playlist = await runAndWait(
        '$base/clip.mp4',
        explicitUserName: 'Concert Clip.mp4',
      );
      expect(playlist.state, DownloadState.completed, reason: playlist.error);
      expect(playlist.filename, 'Concert Clip.m3u8');
      expect(File(playlist.savePath!).readAsBytesSync(), m3u8Bytes);
    });
  });

  group('CS1 — StudioWorkspaceIndex & Fuzzy Quick Open', () {
    test('scanAsync respects FileExclusionFilter/.gitignore and supports incremental upsert/remove & fuzzy ranking', () async {
      final root = await Directory.systemTemp.createTemp('makaw_cs1_index_');
      addTearDown(() async {
        try {
          await root.delete(recursive: true);
        } catch (_) {}
      });

      await File(p.join(root.path, '.gitignore')).writeAsString('ignored_dir/\n*.log\n');
      await File(p.join(root.path, '.env')).writeAsString('SECRET=123\n');
      await File(p.join(root.path, 'prod.key')).writeAsString('PRIVATE\n');
      await File(p.join(root.path, 'debug.log')).writeAsString('trace\n');
      await Directory(p.join(root.path, 'node_modules', 'pkg')).create(recursive: true);
      await File(p.join(root.path, 'node_modules', 'pkg', 'index.js')).writeAsString('x');
      await Directory(p.join(root.path, 'ignored_dir')).create(recursive: true);
      await File(p.join(root.path, 'ignored_dir', 'cache.txt')).writeAsString('ignored');
      await Directory(p.join(root.path, 'lib', 'features')).create(recursive: true);
      final targetFile = File(p.join(root.path, 'lib', 'makaw_ide_workspace.dart'));
      await targetFile.writeAsString('class MakawIdeWorkspace {}');
      final readme = File(p.join(root.path, 'README.md'));
      await readme.writeAsString('# Workspace');

      final index = await StudioWorkspaceIndex.scanAsync(root);
      final rels = [for (final f in index.files) f.relativePath];
      expect(rels, containsAll(['README.md', 'lib/makaw_ide_workspace.dart']));
      expect(rels.any((r) => r.contains('.env')), isFalse);
      expect(rels.any((r) => r.contains('prod.key')), isFalse);
      expect(rels.any((r) => r.contains('debug.log')), isFalse);
      expect(rels.any((r) => r.contains('node_modules')), isFalse);
      expect(rels.any((r) => r.contains('ignored_dir')), isFalse);

      // Incremental upsert allows new safe file, refuses sensitive .env
      final added = File(p.join(root.path, 'lib', 'features', 'new_widget.dart'));
      await added.writeAsString('class NewWidget {}');
      expect(index.upsertFile(added), isTrue);
      expect(index.upsertFile(File(p.join(root.path, '.env.local'))), isFalse);

      // Fuzzy ranking matches camel/snake word boundaries cleanly
      final fuzzy = index.search('miw');
      expect(fuzzy, isNotEmpty);
      expect(fuzzy.first.file.relativePath, 'lib/makaw_ide_workspace.dart');

      // Empty query ranks open and recent files first
      final emptyRanked = index.search(
        '',
        openPaths: [added.path],
        recentPaths: [readme.path],
      );
      expect(emptyRanked[0].file.path, added.path);
      expect(emptyRanked[1].file.path, readme.path);

      // Incremental removal clears directory subtrees
      expect(index.removePath(p.join(root.path, 'lib')), 2);
      expect(
        index.files.map((e) => e.relativePath).toList(),
        isNot(contains('lib/makaw_ide_workspace.dart')),
      );
    });

    testWidgets('MakawIdeWorkspace Quick Open fuzzy-finds nested file and opens it in editor', (tester) async {
      FlutterSecureStorage.setMockInitialValues({});
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final root = Directory.systemTemp.createTempSync('makaw_cs1_widget_');
      addTearDown(() {
        try {
          root.deleteSync(recursive: true);
        } catch (_) {}
      });
      File(p.join(root.path, 'App.jsx')).writeAsStringSync('export default function App() {}');
      Directory(p.join(root.path, 'src', 'utils')).createSync(recursive: true);
      File(p.join(root.path, 'src', 'utils', 'quick_helper.dart'))
          .writeAsStringSync('String quickHelper() => "ready";');

      await tester.pumpWidget(
        MaterialApp(
          home: MakawIdeWorkspace(
            project: StudioProject(root),
            createTerminalEngine: _NoProcessEngine.new,
          ),
        ),
      );

      // Wait for Isolate.run workspace index scan to complete.
      await tester.runAsync(() async {
        for (var i = 0; i < 80; i++) {
          await tester.pump(const Duration(milliseconds: 16));
          if (find.byType(CodeField).evaluate().isNotEmpty) {
            await Future<void>.delayed(const Duration(milliseconds: 25));
            break;
          }
          await Future<void>.delayed(const Duration(milliseconds: 15));
        }
      });
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Quick Open'));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField).last, 'qhlp');
      await tester.pumpAndSettle();

      expect(find.text('quick_helper.dart'), findsOneWidget);
      expect(find.text('src/utils/quick_helper.dart'), findsOneWidget);

      await tester.tap(find.text('quick_helper.dart'));
      await tester.pumpAndSettle();

      final codeField = tester.widget<CodeField>(find.byType(CodeField));
      expect(codeField.controller.text, contains('quickHelper()'));
    });
  });
}
