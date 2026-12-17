import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/core/platform/file_exclusion_filter.dart';
import 'package:makaw/features/browser/presentation/providers/download_service.dart';
import 'package:makaw/features/vault/data/services/vault_service.dart';
import 'package:makaw/features/vault/domain/vault_models.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    HttpOverrides.global = null;
  });

  group('Vault domain categorization', () {
    test('maps extensions to media categories', () {
      expect(vaultCategoryForPath('clip.MKV'), VaultCategory.video);
      expect(vaultCategoryForPath('/x/photo.heic'), VaultCategory.photo);
      expect(vaultCategoryForPath('song.flac'), VaultCategory.music);
      expect(vaultCategoryForPath('report.PDF'), VaultCategory.document);
      expect(vaultCategoryForPath('archive.zip'), VaultCategory.other);
      expect(vaultCategoryForPath('README'), VaultCategory.other);
    });
  });

  group('VaultService', () {
    late Directory sandbox;
    late Directory docs;
    late Directory support;
    late Directory publicDownloads;
    late VaultService service;
    final fixedClock = DateTime(2026, 12, 16, 12);

    File writeFile(String path, [List<int>? bytes]) {
      final file = File(path);
      file.parent.createSync(recursive: true);
      file.writeAsBytesSync(bytes ?? List<int>.filled(64, 7));
      return file;
    }

    VaultService makeService() => VaultService(
          documentsDirectory: () async => docs,
          supportDirectory: () async => support,
          publicDownloadsDirectory: () async => publicDownloads,
          clock: () => fixedClock,
        );

    Directory vaultRoot() => Directory(
          p.join(docs.path, FileExclusionFilter.privateDownloadsDirName),
        );

    setUp(() {
      sandbox = Directory.systemTemp.createTempSync('makaw_vault_test_');
      docs = Directory(p.join(sandbox.path, 'docs'))..createSync();
      support = Directory(p.join(sandbox.path, 'support'))..createSync();
      publicDownloads = Directory(p.join(sandbox.path, 'downloads'))
        ..createSync();
      service = makeService();
    });

    tearDown(() {
      service.dispose();
      if (sandbox.existsSync()) sandbox.deleteSync(recursive: true);
    });

    test('initializes empty with .nomedia and zero entries', () async {
      await service.ensureInitialized();
      expect(service.isInitialized, isTrue);
      expect(service.entries, isEmpty);
      expect(service.totalBytes, 0);
      expect(
        File(p.join(vaultRoot().path, VaultService.nomediaFilename)).existsSync(),
        isTrue,
      );
      // Always-present tool: the store exists even with nothing in it.
      expect(vaultRoot().existsSync(), isTrue);
    });

    test('moves single and multiple files, categorizes and persists', () async {
      final video = writeFile(p.join(publicDownloads.path, 'clip.mp4'));
      final photo = writeFile(p.join(publicDownloads.path, 'pic.png'));
      final music = writeFile(p.join(publicDownloads.path, 'track.mp3'));
      final doc = writeFile(p.join(publicDownloads.path, 'notes.pdf'));
      final archive = writeFile(p.join(publicDownloads.path, 'bundle.zip'));

      final single = await service.moveIntoVault(
        [video.path],
        source: VaultSource.videoMove,
      );
      expect(single.movedCount, 1);
      expect(single.movedSourcePaths, [p.normalize(video.path)]);
      expect(video.existsSync(), isFalse);

      final batch = await service.moveIntoVault([
        photo.path,
        music.path,
        doc.path,
        archive.path,
      ]);
      expect(batch.movedCount, 4);
      expect(batch.failedCount, 0);
      expect(service.totalCount, 5);
      expect(service.countIn(VaultCategory.video), 1);
      expect(service.countIn(VaultCategory.photo), 1);
      expect(service.countIn(VaultCategory.music), 1);
      expect(service.countIn(VaultCategory.document), 1);
      expect(service.countIn(VaultCategory.other), 1);

      final movedVideo = service.entries.firstWhere((e) => e.name == 'clip.mp4');
      expect(movedVideo.category, VaultCategory.video);
      expect(movedVideo.source, VaultSource.videoMove);
      expect(movedVideo.originalPath, p.normalize(video.path));
      final abs = service.absolutePath(movedVideo);
      expect(File(abs).existsSync(), isTrue);
      expect(FileExclusionFilter.isPrivateManagedPath(abs), isTrue);
      expect(FileExclusionFilter.shouldExclude(abs), isTrue);

      // Cold restart: manifest restores metadata and entries stay categorized.
      final restarted = makeService();
      addTearDown(restarted.dispose);
      await restarted.ensureInitialized();
      expect(restarted.totalCount, 5);
      final reloaded = restarted.entries.firstWhere((e) => e.name == 'clip.mp4');
      expect(reloaded.category, VaultCategory.video);
      expect(reloaded.source, VaultSource.videoMove);
      expect(reloaded.originalPath, p.normalize(video.path));
      expect(reloaded.addedAt, fixedClock);
    });

    test('moves subtitle sidecars with a video', () async {
      final video = writeFile(p.join(publicDownloads.path, 'episode.mp4'));
      final subtitle = writeFile(p.join(publicDownloads.path, 'episode.srt'));

      final result = await service.moveIntoVault(
        [video.path],
        source: VaultSource.videoMove,
        includeSidecars: true,
      );
      expect(result.movedCount, 1);
      expect(result.movedEntries.length, 2);
      expect(video.existsSync(), isFalse);
      expect(subtitle.existsSync(), isFalse);
      expect(service.countIn(VaultCategory.video), 1);
      expect(service.countIn(VaultCategory.document), 1);
    });

    test('skips files already in Vault and missing paths', () async {
      final src = writeFile(p.join(publicDownloads.path, 'keep.mp4'));
      await service.moveIntoVault([src.path]);
      final movedAbs = service.absolutePath(service.entries.single);

      final result = await service.moveIntoVault([
        movedAbs,
        p.join(publicDownloads.path, 'missing.mp4'),
      ]);
      expect(result.movedCount, 0);
      expect(result.skippedCount, 2);
      expect(service.totalCount, 1);
      expect(result.errors, isNotEmpty);
    });

    test('restore moves single and all back to public storage safely', () async {
      final moviesDir = Directory(p.join(sandbox.path, 'Movies'))..createSync();
      final originalVideo = writeFile(p.join(moviesDir.path, 'film.mp4'));
      final plain = writeFile(p.join(publicDownloads.path, 'photo.jpg'));

      await service.moveIntoVault([originalVideo.path, plain.path]);
      final videoEntry = service.entries.firstWhere((e) => e.name == 'film.mp4');
      final photoEntry = service.entries.firstWhere((e) => e.name == 'photo.jpg');

      // Restore a single video: returns to its original public folder.
      final restoredVideo = await service.restoreEntries([videoEntry.id]);
      expect(restoredVideo.restoredCount, 1);
      expect(restoredVideo.restoredPaths.single, p.normalize(originalVideo.path));
      expect(originalVideo.existsSync(), isTrue);
      expect(service.entries.any((e) => e.id == videoEntry.id), isFalse);

      // Conflict at original location: collision-safe name, no overwrite.
      writeFile(plain.path, [1, 2, 3]);
      final restoredPhoto = await service.restoreEntries([photoEntry.id]);
      expect(restoredPhoto.restoredCount, 1);
      final restoredPath = restoredPhoto.restoredPaths.single;
      expect(File(restoredPath).existsSync(), isTrue);
      expect(p.basename(restoredPath), 'photo (1).jpg');
      expect(File(plain.path).readAsBytesSync(), [1, 2, 3]);

      // Entries with no known origin fall back to public Downloads.
      final orphan = writeFile(p.join(vaultRoot().path, 'orphan.mp3'));
      await service.reconcile();
      final orphanEntry = service.entries.firstWhere((e) => e.name == 'orphan.mp3');
      expect(service.absolutePath(orphanEntry), orphan.path);
      final restoredOrphan = await service.restoreEntries([orphanEntry.id]);
      expect(restoredOrphan.restoredCount, 1);
      expect(p.dirname(restoredOrphan.restoredPaths.single), publicDownloads.path);
      expect(service.entries, isEmpty);
    });

    test('restoreAll restores every entry', () async {
      for (final name in ['a.mp4', 'b.png', 'c.pdf']) {
        writeFile(p.join(publicDownloads.path, name));
      }
      await service.moveIntoVault(
        ['a.mp4', 'b.png', 'c.pdf']
            .map((n) => p.join(publicDownloads.path, n))
            .toList(),
      );
      expect(service.totalCount, 3);
      final result = await service.restoreAll();
      expect(result.restoredCount, 3);
      expect(result.failedCount, 0);
      expect(service.entries, isEmpty);
      for (final name in ['a.mp4', 'b.png', 'c.pdf']) {
        expect(File(p.join(publicDownloads.path, name)).existsSync(), isTrue);
      }
    });

    test('remove single, multiple and all deletes files permanently', () async {
      final paths = [
        p.join(publicDownloads.path, 'one.mp4'),
        p.join(publicDownloads.path, 'two.mp3'),
        p.join(publicDownloads.path, 'three.jpg'),
        p.join(publicDownloads.path, 'four.pdf'),
      ];
      for (final path in paths) {
        writeFile(path);
      }
      await service.moveIntoVault(paths);
      final entries = service.entries.toList();
      final firstAbs = service.absolutePath(entries.first);

      final one = await service.removeEntries([entries.first.id]);
      expect(one.removedCount, 1);
      expect(one.removedPaths.single, firstAbs);
      expect(File(firstAbs).existsSync(), isFalse);
      expect(service.totalCount, 3);

      final rest = await service.removeEntries(
        service.entries.take(2).map((e) => e.id).toList(),
      );
      expect(rest.removedCount, 2);
      expect(service.totalCount, 1);

      final all = await service.removeAll();
      expect(all.removedCount, 1);
      expect(service.entries, isEmpty);
      final remaining = vaultRoot()
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => !p.basename(f.path).startsWith('.'))
          .toList();
      expect(remaining, isEmpty);
    });

    test('migrates legacy app-support private files into the unified vault',
        () async {
      final legacyDir = Directory(
        p.join(support.path, FileExclusionFilter.privateDownloadsDirName),
      )..createSync(recursive: true);
      writeFile(p.join(legacyDir.path, 'legacy.mp4'));
      writeFile(p.join(legacyDir.path, '.nomedia'), const []);

      await service.ensureInitialized();
      final entry = service.entries.firstWhere((e) => e.name == 'legacy.mp4');
      expect(entry.category, VaultCategory.video);
      expect(entry.source, VaultSource.videoMove);
      expect(File(service.absolutePath(entry)).existsSync(), isTrue);
      expect(File(p.join(legacyDir.path, 'legacy.mp4')).existsSync(), isFalse);
    });

    test('survives a corrupt manifest and still discovers files', () async {
      vaultRoot().createSync(recursive: true);
      File(p.join(vaultRoot().path, VaultService.indexFilename))
          .writeAsStringSync('{not valid json');
      writeFile(p.join(vaultRoot().path, 'recovered.pdf'));

      await service.ensureInitialized();
      expect(service.totalCount, 1);
      expect(service.entries.single.category, VaultCategory.document);
    });
  });

  group('Incognito downloads land in the Vault automatically', () {
    late Directory sandbox;
    late Directory docs;
    late Directory support;
    late Directory publicDir;
    late HttpServer server;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      sandbox = Directory.systemTemp.createTempSync('makaw_vault_dl_');
      docs = Directory(p.join(sandbox.path, 'docs'))..createSync();
      support = Directory(p.join(sandbox.path, 'support'))..createSync();
      publicDir = Directory(p.join(sandbox.path, 'public'))..createSync();
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) async {
        req.response.headers.contentType = ContentType('application', 'pdf');
        req.response.add(utf8.encode('%PDF-1.4\nPrivate vault payload\n'));
        await req.response.close();
      });
    });

    tearDown(() async {
      await server.close(force: true);
      if (sandbox.existsSync()) sandbox.deleteSync(recursive: true);
    });

    test('private download appears categorized as an Incognito Vault item',
        () async {
      final completed = Completer<DownloadItem>();
      final downloads = DownloadService(
        dio: Dio(),
        getDownloadDir: () => publicDir.path,
        showNotification: (_) {},
        historyDirectory: () async => docs,
        onComplete: (item) {
          if (!completed.isCompleted) completed.complete(item);
        },
      );
      addTearDown(downloads.dispose);
      await downloads.ready;
      await downloads.enqueue(
        'http://127.0.0.1:${server.port}/secret.pdf',
        filename: 'secret.pdf',
        isPrivate: true,
      );
      final item = await completed.future.timeout(const Duration(seconds: 5));
      await downloads.flushHistory();
      expect(item.state, DownloadState.completed);
      expect(publicDir.listSync(), isEmpty);

      final vault = VaultService(
        documentsDirectory: () async => docs,
        supportDirectory: () async => support,
        publicDownloadsDirectory: () async => publicDir,
      );
      addTearDown(vault.dispose);
      await vault.ensureInitialized();
      expect(vault.totalCount, 1);
      final entry = vault.entries.single;
      expect(entry.category, VaultCategory.document);
      expect(entry.source, VaultSource.incognitoDownload);
      expect(entry.name, 'secret.pdf');
      expect(vault.absolutePath(entry), item.savePath);

      // Vault removal/restore sync: forgetting the stale record keeps the file.
      await downloads.forgetPrivateRecordsForPaths([item.savePath!]);
      expect(downloads.privateDownloads, isEmpty);
      expect(File(item.savePath!).existsSync(), isTrue);
    });
  });
}

