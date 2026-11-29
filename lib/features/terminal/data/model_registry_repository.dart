import 'dart:convert';
import 'package:sqflite/sqflite.dart';
import '../domain/model_registry.dart';

/// Uses the same connection and versioned migrations as the main makaw.db.
class ModelRegistryRepositoryImpl implements ModelRegistryRepository {
  ModelRegistryRepositoryImpl({Database? database}) : _connection = database;
  final Database? _connection;
  static Database? _appDb;
  static void bind(Database database) => _appDb = database;
  Database get _db =>
      _connection ??
      _appDb ??
      (throw StateError('Model registry database not ready'));

  static Future<void> createSchema(DatabaseExecutor db) async {
    await db.execute(
      'CREATE TABLE IF NOT EXISTS model_registry (id TEXT PRIMARY KEY, payload TEXT NOT NULL)',
    );
    await db.execute(
      'CREATE TABLE IF NOT EXISTS model_instances (id TEXT PRIMARY KEY, payload TEXT NOT NULL)',
    );
  }

  Future<List<T>> _read<T>(
    String table,
    T Function(Map<String, dynamic>) decode, {
    String? id,
  }) async {
    final rows = await _db.query(
      table,
      columns: ['payload'],
      where: id == null ? null : 'id = ?',
      whereArgs: id == null ? null : [id],
    );
    return [
      for (final row in rows)
        decode(jsonDecode(row['payload'] as String) as Map<String, dynamic>),
    ];
  }

  Future<void> _save(
    DatabaseExecutor db,
    String table,
    String id,
    Map<String, dynamic> data,
  ) async {
    await db.insert(table, {
      'id': id,
      'payload': jsonEncode(data),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> _change<T>(
    String table,
    String id,
    T Function(Map<String, dynamic>) decode,
    Map<String, dynamic> Function(T) update,
  ) async {
    await _db.transaction((tx) async {
      final rows = await tx.query(table, where: 'id = ?', whereArgs: [id]);
      if (rows.isEmpty) return;
      await _save(
        tx,
        table,
        id,
        update(
          decode(
            jsonDecode(rows.single['payload'] as String)
                as Map<String, dynamic>,
          ),
        ),
      );
    });
  }

  @override
  Future<List<ModelEntry>> getAllEntries() =>
      _read('model_registry', ModelEntry.fromJson);
  @override
  Future<ModelEntry?> getEntry(String id) async =>
      (await _read('model_registry', ModelEntry.fromJson, id: id)).firstOrNull;
  @override
  Future<void> upsertEntry(ModelEntry entry) =>
      _save(_db, 'model_registry', entry.id, entry.toJson());
  @override
  Future<void> deleteEntry(String id) async {
    await _db.delete('model_registry', where: 'id = ?', whereArgs: [id]);
  }

  @override
  Future<void> updateInstallStatus(
    String id,
    ModelInstallStatus status, {
    String? installPath,
    String? error,
  }) => _change(
    'model_registry',
    id,
    ModelEntry.fromJson,
    (e) =>
        e
            .copyWith(
              installStatus: status,
              installPath: installPath,
              clearInstallation: status == ModelInstallStatus.notInstalled,
              metadata: {
                ...?e.metadata,
                if (error != null) 'installError': error,
              },
            )
            .toJson(),
  );
  @override
  Future<void> recordUsage(String id) => _change(
    'model_registry',
    id,
    ModelEntry.fromJson,
    (e) =>
        e
            .copyWith(lastUsedAt: DateTime.now(), useCount: e.useCount + 1)
            .toJson(),
  );
  @override
  Future<List<ModelInstance>> getAllInstances() =>
      _read('model_instances', ModelInstance.fromJson);
  @override
  Future<ModelInstance?> getInstance(String id) async =>
      (await _read(
        'model_instances',
        ModelInstance.fromJson,
        id: id,
      )).firstOrNull;
  @override
  Future<void> upsertInstance(ModelInstance instance) =>
      _save(_db, 'model_instances', instance.id, instance.toJson());
  @override
  Future<void> deleteInstance(String id) async {
    await _db.delete('model_instances', where: 'id = ?', whereArgs: [id]);
  }

  @override
  Future<void> updateInstanceRuntime(String id, Map<String, dynamic> config) =>
      _change(
        'model_instances',
        id,
        ModelInstance.fromJson,
        (e) =>
            e.copyWith(runtimeConfig: {...e.runtimeConfig, ...config}).toJson(),
      );
  @override
  Future<void> recordInstanceStart(String id) => _change(
    'model_instances',
    id,
    ModelInstance.fromJson,
    (e) =>
        e
            .copyWith(
              lastStartedAt: DateTime.now(),
              startCount: e.startCount + 1,
            )
            .toJson(),
  );
}
