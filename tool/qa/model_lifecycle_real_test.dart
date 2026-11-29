// Opt-in host gate: run explicitly with a verified public file (see README).
// No network, private file scans, inference, or installed app database access.
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/features/terminal/data/model_discovery_service.dart';
import 'package:makaw/features/terminal/data/model_installer_service.dart';
import 'package:makaw/features/terminal/data/model_registry_repository.dart';
import 'package:makaw/features/terminal/domain/model_registry.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _sha = '047bf46455a544931cff6fef14d7910154c56afbc23ab1c5e56a72e69912c04b';
const _bytes = 1185376;
Future<String> _digest(File f) async =>
    (await sha256.bind(f.openRead()).first).toString();

void main() {
  test(
    'real GGUF: import, reopen upgraded registry, verify, uninstall only the managed copy',
    () async {
      final path = Platform.environment['MAKAW_QA_GGUF'];
      if (path == null || !p.isAbsolute(path)) {
        fail(
          'Set MAKAW_QA_GGUF to the verified stories260K.gguf; see tool/qa/README.md.',
        );
      }
      final fixture = File(path);
      expect(await fixture.length(), _bytes);
      expect(await _digest(fixture), _sha);
      final sandbox = await Directory.systemTemp.createTemp(
        'makaw_s14_public_',
      );
      addTearDown(() => sandbox.delete(recursive: true));
      final incoming =
          await Directory(p.join(sandbox.path, 'incoming')).create();
      final source = await fixture.copy(
        p.join(incoming.path, 'stories260K.gguf'),
      );
      final root = await Directory(p.join(sandbox.path, 'managed')).create();
      final neighbor = await File(
        p.join(root.path, 'keep.txt'),
      ).writeAsString('keep');
      final discovery = ModelDiscoveryService(
        searchDirectories: [incoming.path],
      );
      final installer = ModelInstallerService(defaultInstallDir: root.path);
      addTearDown(discovery.dispose);
      addTearDown(installer.dispose);
      final entry =
          (await discovery.discover(
            const ModelDiscoveryQuery(sources: [ModelSource.localFile]),
          )).models.single;
      expect(entry.sourcePath, source.path);
      final file = p.join(sandbox.path, 'makaw.db');
      final v5 = await databaseFactoryFfi.openDatabase(
        file,
        options: OpenDatabaseOptions(
          version: 5,
          onCreate: (db, _) async {
            await db.execute('CREATE TABLE history (url TEXT PRIMARY KEY)');
            await db.insert('history', {'url': 'https://example.invalid/keep'});
          },
        ),
      );
      await v5.close();
      final upgraded = await databaseFactoryFfi.openDatabase(
        file,
        options: OpenDatabaseOptions(
          version: 6,
          onUpgrade: (db, old, next) async {
            expect([old, next], [5, 6]);
            await ModelRegistryRepositoryImpl.createSchema(db);
          },
        ),
      );
      try {
        final installed = await installer.installModel(entry);
        expect(installed.managedSha256, _sha);
        expect(p.isWithin(root.path, installed.installPath!), isTrue);
        await ModelRegistryRepositoryImpl(
          database: upgraded,
        ).upsertEntry(installed);
      } finally {
        await upgraded.close();
      }
      final reopened = await databaseFactoryFfi.openDatabase(file);
      addTearDown(reopened.close);
      final repo = ModelRegistryRepositoryImpl(database: reopened);
      final saved = (await repo.getAllEntries()).single;
      expect(saved.id, entry.id);
      expect(saved.sourcePath, source.path);
      expect(await installer.verifyIntegrity(saved), isTrue);
      await installer.uninstallModel(saved);
      await repo.deleteEntry(saved.id);
      expect(await File(saved.installPath!).exists(), isFalse);
      expect(await repo.getAllEntries(), isEmpty);
      expect(await reopened.query('history'), [
        {'url': 'https://example.invalid/keep'},
      ]);
      expect(await root.list().map((f) => f.path).toList(), [neighbor.path]);
      expect(await neighbor.readAsString(), 'keep');
      expect(await _digest(source), _sha);
      expect(await _digest(fixture), _sha);
    },
  );
}
