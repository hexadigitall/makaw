import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../../../core/platform/file_exclusion_filter.dart';
import '../../../../core/platform/platform_paths.dart';
import '../../domain/file_action_contract.dart';

/// Recoverable `.makaw_trash` manager (`FA1` / `FA2`) with non-indexed
/// `.nomedia` isolation, JSON manifest persistence, and safe collision restore.
class MakawTrashService {
  static final MakawTrashService instance = MakawTrashService();

  final String? _trashRootOverride;
  int _idCounter = 0;

  MakawTrashService({String? trashRootOverride})
      : _trashRootOverride = trashRootOverride;

  Future<Directory> _resolveTrashRoot() async {
    String rootPath;
    if (_trashRootOverride != null && _trashRootOverride.isNotEmpty) {
      rootPath = _trashRootOverride;
    } else if (Platform.isAndroid) {
      final storage = PlatformPaths.storageRoot();
      final candidate = p.join(storage, FileExclusionFilter.trashDirName);
      if (Directory(storage).existsSync()) {
        rootPath = candidate;
      } else {
        final docs = await getApplicationDocumentsDirectory();
        rootPath = p.join(docs.path, FileExclusionFilter.trashDirName);
      }
    } else {
      final docs = await getApplicationDocumentsDirectory();
      rootPath = p.join(docs.path, FileExclusionFilter.trashDirName);
    }

    final rootDir = Directory(rootPath);
    if (!rootDir.existsSync()) {
      rootDir.createSync(recursive: true);
    }
    final nomedia = File(p.join(rootDir.path, '.nomedia'));
    if (!nomedia.existsSync()) {
      try {
        nomedia.writeAsStringSync('');
      } catch (_) {}
    }
    final itemsDir = Directory(p.join(rootDir.path, 'items'));
    if (!itemsDir.existsSync()) {
      itemsDir.createSync(recursive: true);
    }
    return rootDir;
  }

  File _manifestFile(Directory root) => File(p.join(root.path, 'manifest.json'));

  Future<List<TrashedFileRecord>> _readManifestRaw(Directory root) async {
    final file = _manifestFile(root);
    if (!file.existsSync()) return [];
    try {
      final raw = await file.readAsString();
      final decoded = jsonDecode(raw);
      if (decoded is! List) return [];
      return decoded
          .whereType<Map<String, dynamic>>()
          .map(TrashedFileRecord.fromJson)
          .where((r) => r.id.isNotEmpty && r.trashedPath.isNotEmpty)
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> _writeManifest(Directory root, List<TrashedFileRecord> records) async {
    final file = _manifestFile(root);
    await file.writeAsString(jsonEncode(records.map((r) => r.toJson()).toList()));
  }

  Future<List<TrashedFileRecord>> listTrash() async {
    final root = await _resolveTrashRoot();
    final raw = await _readManifestRaw(root);
    final existing = <TrashedFileRecord>[];
    var pruned = false;
    for (final rec in raw) {
      final exists = rec.isDirectory
          ? Directory(rec.trashedPath).existsSync()
          : File(rec.trashedPath).existsSync();
      if (exists) {
        existing.add(rec);
      } else {
        pruned = true;
      }
    }
    if (pruned) {
      await _writeManifest(root, existing);
    }
    existing.sort((a, b) => b.deletedAtMs.compareTo(a.deletedAtMs));
    return existing;
  }

  Future<FileBatchResult> moveToTrash(
    List<String> paths, {
    String originWorkspace = 'files',
  }) async {
    final root = await _resolveTrashRoot();
    final manifest = await _readManifestRaw(root);
    final results = <FileActionItemResult>[];
    final itemsDir = p.join(root.path, 'items');

    for (final sourcePath in paths) {
      if (FileExclusionFilter.isPrivateManagedPath(sourcePath) ||
          FileExclusionFilter.isTrashManagedPath(sourcePath)) {
        results.add(FileActionItemResult(
          sourcePath: sourcePath,
          success: false,
          error: 'Protected storage path cannot be moved to Trash',
        ));
        continue;
      }

      final isDir = Directory(sourcePath).existsSync();
      final isFile = !isDir && File(sourcePath).existsSync();
      if (!isDir && !isFile) {
        results.add(FileActionItemResult(
          sourcePath: sourcePath,
          success: false,
          error: 'Item no longer exists',
        ));
        continue;
      }

      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final id = '${nowMs}_${_idCounter++}';
      final baseName = p.basename(sourcePath);
      final safeName = baseName.replaceAll(RegExp(r'[^\w.\- ()]'), '_');
      final destPath = p.join(itemsDir, '${id}_$safeName');

      try {
        final sizeBytes = _computeSizeBytes(sourcePath, isDirectory: isDir);
        await _moveEntityWithFallback(sourcePath, destPath, isDirectory: isDir);
        manifest.add(TrashedFileRecord(
          id: id,
          originalPath: sourcePath,
          trashedPath: destPath,
          displayName: baseName,
          isDirectory: isDir,
          sizeBytes: sizeBytes,
          deletedAtMs: nowMs,
          originWorkspace: originWorkspace,
        ));
        results.add(FileActionItemResult(
          sourcePath: sourcePath,
          destinationPath: destPath,
          success: true,
          trashId: id,
        ));
      } catch (e) {
        results.add(FileActionItemResult(
          sourcePath: sourcePath,
          success: false,
          error: '$e',
        ));
      }
    }

    await _writeManifest(root, manifest);
    return FileBatchResult(action: FileActionKind.moveToTrash, results: results);
  }

  Future<FileBatchResult> restoreFromTrash(List<String> ids) async {
    final root = await _resolveTrashRoot();
    final manifest = await _readManifestRaw(root);
    final results = <FileActionItemResult>[];
    final idSet = ids.toSet();
    final remaining = <TrashedFileRecord>[];

    for (final rec in manifest) {
      if (!idSet.contains(rec.id)) {
        remaining.add(rec);
        continue;
      }
      final exists = rec.isDirectory
          ? Directory(rec.trashedPath).existsSync()
          : File(rec.trashedPath).existsSync();
      if (!exists) {
        results.add(FileActionItemResult(
          sourcePath: rec.trashedPath,
          success: false,
          error: 'Trashed payload missing',
        ));
        continue;
      }

      try {
        final parent = Directory(p.dirname(rec.originalPath));
        if (!parent.existsSync()) {
          parent.createSync(recursive: true);
        }
        final targetPath = _resolveRestoreTarget(rec.originalPath);
        await _moveEntityWithFallback(
          rec.trashedPath,
          targetPath,
          isDirectory: rec.isDirectory,
        );
        results.add(FileActionItemResult(
          sourcePath: rec.trashedPath,
          destinationPath: targetPath,
          success: true,
        ));
      } catch (e) {
        remaining.add(rec);
        results.add(FileActionItemResult(
          sourcePath: rec.trashedPath,
          success: false,
          error: '$e',
        ));
      }
    }

    await _writeManifest(root, remaining);
    return FileBatchResult(action: FileActionKind.restoreFromTrash, results: results);
  }

  Future<FileBatchResult> deletePermanently(List<String> ids) async {
    final root = await _resolveTrashRoot();
    final manifest = await _readManifestRaw(root);
    final results = <FileActionItemResult>[];
    final idSet = ids.toSet();
    final remaining = <TrashedFileRecord>[];

    for (final rec in manifest) {
      if (!idSet.contains(rec.id)) {
        remaining.add(rec);
        continue;
      }
      try {
        if (rec.isDirectory && Directory(rec.trashedPath).existsSync()) {
          Directory(rec.trashedPath).deleteSync(recursive: true);
        } else if (!rec.isDirectory && File(rec.trashedPath).existsSync()) {
          File(rec.trashedPath).deleteSync();
        }
        results.add(FileActionItemResult(
          sourcePath: rec.trashedPath,
          success: true,
        ));
      } catch (e) {
        remaining.add(rec);
        results.add(FileActionItemResult(
          sourcePath: rec.trashedPath,
          success: false,
          error: '$e',
        ));
      }
    }

    await _writeManifest(root, remaining);
    return FileBatchResult(action: FileActionKind.deletePermanently, results: results);
  }

  Future<FileBatchResult> emptyTrash() async {
    final items = await listTrash();
    return deletePermanently(items.map((e) => e.id).toList());
  }

  static String _resolveRestoreTarget(String originalPath) {
    if (!File(originalPath).existsSync() && !Directory(originalPath).existsSync()) {
      return originalPath;
    }
    final dir = p.dirname(originalPath);
    final base = p.basenameWithoutExtension(originalPath);
    final ext = p.extension(originalPath);
    var candidate = p.join(dir, '$base (restored)$ext');
    var idx = 2;
    while (File(candidate).existsSync() || Directory(candidate).existsSync()) {
      candidate = p.join(dir, '$base (restored $idx)$ext');
      idx++;
    }
    return candidate;
  }

  static int _computeSizeBytes(String path, {required bool isDirectory}) {
    if (!isDirectory) {
      try {
        return File(path).lengthSync();
      } catch (_) {
        return 0;
      }
    }
    var total = 0;
    try {
      for (final entity in Directory(path).listSync(recursive: true, followLinks: false)) {
        if (entity is File) {
          total += entity.lengthSync();
        }
      }
    } catch (_) {}
    return total;
  }

  static Future<void> _moveEntityWithFallback(
    String src,
    String dest, {
    required bool isDirectory,
  }) async {
    if (isDirectory) {
      try {
        await Directory(src).rename(dest);
        return;
      } catch (_) {
        await _copyDirectoryRecursive(Directory(src), Directory(dest));
        Directory(src).deleteSync(recursive: true);
        return;
      }
    }
    try {
      await File(src).rename(dest);
    } catch (_) {
      final copied = await File(src).copy(dest);
      if (copied.lengthSync() != File(src).lengthSync()) {
        throw const FileSystemException('Cross-storage copy size mismatch');
      }
      File(src).deleteSync();
    }
  }

  static Future<void> _copyDirectoryRecursive(Directory src, Directory dest) async {
    if (!dest.existsSync()) {
      dest.createSync(recursive: true);
    }
    await for (final entity in src.list(recursive: false, followLinks: false)) {
      final name = p.basename(entity.path);
      final targetPath = p.join(dest.path, name);
      if (entity is Directory) {
        await _copyDirectoryRecursive(entity, Directory(targetPath));
      } else if (entity is File) {
        await entity.copy(targetPath);
      }
    }
  }
}
