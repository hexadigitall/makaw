import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:makaw/features/terminal/presentation/widgets/terminal_models_tab.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:makaw/features/terminal/data/model_discovery_service.dart';
import 'package:makaw/features/terminal/data/model_installer_service.dart';
import 'package:makaw/features/terminal/data/model_registry_repository.dart';
import 'package:makaw/features/terminal/domain/model_registry.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

// A GGUF v3 container with one one-element F32 tensor, no metadata, and
// aligned data. This is a format fixture, not a runnable language model.
Uint8List tinyGguf() {
  final bytes = Uint8List(68)..setRange(0, 4, ascii.encode('GGUF'));
  final b =
      ByteData.sublistView(bytes)
        ..setUint32(4, 3, Endian.little)
        ..setUint64(8, 1, Endian.little)
        ..setUint64(24, 1, Endian.little);
  bytes[32] = 0x78;
  b.setUint32(33, 1, Endian.little);
  b.setUint64(37, 1, Endian.little);
  b.setFloat32(64, 1, Endian.little);
  return bytes;
}

class _TestRegistry extends Mock implements ModelRegistryRepository {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp, sources, managed;
  late ModelDiscoveryService discovery;
  late ModelInstallerService installer;
  late File original;
  Future<ModelEntry> discoverOne() async =>
      (await discovery.discover(
        const ModelDiscoveryQuery(sources: [ModelSource.localFile]),
      )).models.single;
  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('makaw_models_test_');
    sources = await Directory(p.join(tmp.path, 'incoming')).create();
    managed = Directory(p.join(tmp.path, 'managed'));
    original = await File(
      p.join(sources.path, 'tiny.gguf'),
    ).writeAsBytes(tinyGguf());
    discovery = ModelDiscoveryService(searchDirectories: [sources.path]);
    installer = ModelInstallerService(defaultInstallDir: managed.path);
  });
  tearDown(() async {
    discovery.dispose();
    installer.dispose();
    await tmp.delete(recursive: true);
  });

  test(
    'discover, import, reopen SQLite registry, verify and uninstall keeps original and neighbors',
    () async {
      final entry = await discoverOne();
      expect(entry.installStatus, ModelInstallStatus.notInstalled);
      expect(entry.installPath, isNull);
      final installed = await installer.installModel(entry);
      expect(p.isWithin(managed.path, installed.installPath!), isTrue);
      final neighbor = await File(
        p.join(managed.path, 'other.gguf'),
      ).writeAsString('unrelated');
      final dbPath = p.join(tmp.path, 'makaw.db');
      final db = await databaseFactoryFfi.openDatabase(dbPath);
      await db.execute('CREATE TABLE history (url TEXT)');
      await db.insert('history', {'url': 'existing'});
      await ModelRegistryRepositoryImpl.createSchema(db);
      await ModelRegistryRepositoryImpl.createSchema(db);
      await ModelRegistryRepositoryImpl(database: db).upsertEntry(installed);
      await db.close();
      final reopened = await databaseFactoryFfi.openDatabase(dbPath);
      addTearDown(reopened.close);
      final registry = ModelRegistryRepositoryImpl(database: reopened);
      final saved = (await registry.getEntry(entry.id))!;
      expect(await installer.verifyIntegrity(saved), isTrue);
      expect(await reopened.query('history'), [
        {'url': 'existing'},
      ]);
      final removed = await installer.uninstallModel(saved);
      await registry.deleteEntry(entry.id);
      expect(removed.managedSha256, isNull);
      expect(await registry.getAllEntries(), isEmpty);
      expect(await File(saved.installPath!).exists(), isFalse);
      expect(await original.readAsBytes(), tinyGguf());
      expect(await neighbor.readAsString(), 'unrelated');
    },
  );
  test('local search filters before counting and paging', () async {
    for (final name in ['a-first', 'orbit-a', 'orbit-b']) {
      await File(p.join(sources.path, '$name.gguf')).writeAsBytes(tinyGguf());
    }
    final result = await discovery.discover(
      const ModelDiscoveryQuery(
        sources: [ModelSource.localFile],
        searchText: '  OrBiT ',
        limit: 1,
        offset: 1,
      ),
    );
    expect(result.totalCount, 2);
    expect(result.countsBySource?[ModelSource.localFile], 2);
    expect(result.models.single.name, 'orbit-b');
    expect(result.hasMore, isFalse);
  });
  test(
    'prunes excluded directories and credential files and ignores executables',
    () async {
      for (final rel in [
        '.git/hidden.gguf',
        'build/nested.gguf',
        'credentials/private.gguf',
        'model-password.gguf',
        '.hidden.gguf',
        'helper.exe',
        'desktop.ini',
        'keys.pem',
      ]) {
        final file = File(p.join(sources.path, rel));
        await file.parent.create(recursive: true);
        await file.writeAsString('not a model');
      }
      expect((await discoverOne()).name, 'tiny');
    },
  );
  test(
    'unmanaged legacy paths, even inside managed root, never confer deletion authority',
    () async {
      final entry = await discoverOne();
      await managed.create();
      final other = await File(
        p.join(managed.path, 'other.gguf'),
      ).writeAsBytes(tinyGguf());
      for (final file in [original, other]) {
        final legacy = entry.copyWith(
          installStatus: ModelInstallStatus.installed,
          installPath: file.path,
        );
        expect((await installer.uninstallModel(legacy)).installPath, isNull);
        expect(await file.exists(), isTrue);
        await expectLater(
          installer.uninstallModel(
            legacy.copyWith(
              managedSha256: sha256.convert(tinyGguf()).toString(),
            ),
          ),
          throwsStateError,
        );
        expect(await file.exists(), isTrue);
      }
    },
  );
  test(
    'modified or colliding managed file is never overwritten or deleted',
    () async {
      final entry = await discoverOne();
      final installed = await installer.installModel(entry);
      final target = File(installed.installPath!);
      await expectLater(installer.installModel(entry), throwsStateError);
      await target.writeAsString('replacement');
      expect(await installer.verifyIntegrity(installed), isFalse);
      await expectLater(installer.uninstallModel(installed), throwsStateError);
      expect(await target.readAsString(), 'replacement');
    },
  );
  test('bad GGUF rolls back staging and allows retry', () async {
    final entry = await discoverOne();
    await original.writeAsString('not a gguf');
    await expectLater(installer.installModel(entry), throwsFormatException);
    expect(await managed.list().toList(), isEmpty);
    await original.writeAsBytes(tinyGguf());
    expect(
      await installer.verifyIntegrity(await installer.installModel(entry)),
      isTrue,
    );
  });
  test('cancel cleans up only the partial copy', () async {
    final entry = await discoverOne();
    late ModelInstallerService cancelling;
    cancelling = ModelInstallerService(
      defaultInstallDir: managed.path,
      onProgress: (e) => cancelling.cancelInstall(e.modelEntryId),
    );
    addTearDown(cancelling.dispose);
    await expectLater(cancelling.installModel(entry), throwsStateError);
    expect(await managed.list().toList(), isEmpty);
    expect(await original.readAsBytes(), tinyGguf());
  });
  test(
    'catalog variants pin revision, exclude shards and paths; corrupt download cannot publish',
    () async {
      final bytes = tinyGguf();
      final revision = 'a' * 40;
      bool corrupt = true;
      final requested = <String>[];
      final client = MockClient((req) async {
        requested.add(req.url.path);
        if (req.url.path == '/api/models') {
          return http.Response(
            jsonEncode([
              {
                'id': 'org/tiny',
                'sha': revision,
                'siblings': [
                  {'rfilename': 'tiny.gguf'},
                  {'rfilename': 'tiny-00001-of-00002.gguf'},
                  {'rfilename': '../outside.gguf'},
                ],
              },
            ]),
            200,
          );
        }
        if (req.url.path == '/api/models/org/tiny/revision/$revision') {
          return http.Response(
            jsonEncode({
              'siblings': [
                {
                  'rfilename': 'tiny.gguf',
                  'lfs': {'sha256': sha256.convert(bytes).toString()},
                },
              ],
            }),
            200,
          );
        }
        expect(req.url.path, '/org/tiny/resolve/$revision/tiny.gguf');
        return http.Response.bytes(corrupt ? [...bytes, 0] : bytes, 200);
      });
      final catalog = ModelDiscoveryService(httpClient: client);
      final remote = ModelInstallerService(
        defaultInstallDir: managed.path,
        httpClient: client,
      );
      addTearDown(catalog.dispose);
      addTearDown(remote.dispose);
      final entry =
          (await catalog.discover(
            const ModelDiscoveryQuery(sources: [ModelSource.huggingFace]),
          )).models.single;
      expect(entry.ggufFileName, 'tiny.gguf');
      await expectLater(remote.installModel(entry), throwsFormatException);
      expect(await managed.list().toList(), isEmpty);
      corrupt = false;
      final saved = await remote.installModel(entry);
      expect(await remote.verifyIntegrity(saved), isTrue);
      await remote.uninstallModel(saved);
      expect(await managed.list().toList(), isEmpty);
      expect(requested.length, 5);
    },
  );
  testWidgets(
    'Models tab shows a managed copy on a narrow screen and cancel does not uninstall',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 640);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final registry = _TestRegistry();
      const model = ModelEntry(
        id: 'test',
        name: 'Tiny model',
        source: ModelSource.localFile,
        format: ModelFormat.gguf,
        version: 'local',
        sizeHuman: '68 B',
        sizeBytes: 68,
        capabilities: [ModelCapability.chat],
        description: 'Fixture',
        installStatus: ModelInstallStatus.installed,
        managedSha256: 'fixture',
      );
      when(registry.getAllEntries).thenAnswer((_) async => [model]);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: TerminalModelsTab(repository: registry)),
        ),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Tiny model'));
      await tester.tap(find.text('Tiny model'));
      await tester.pumpAndSettle();
      expect(find.text('Verify'), findsOneWidget);
      final uninstall = find.byTooltip('Uninstall');
      await tester.ensureVisible(uninstall);
      await tester.tap(uninstall);
      await tester.pumpAndSettle();
      expect(
        find.textContaining('original file will not be removed'),
        findsOneWidget,
      );
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      verifyNever(() => registry.deleteEntry(any()));
    },
  );
}
