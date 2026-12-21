import 'dart:io';

import 'package:path/path.dart' as p;

import '../../../../core/platform/file_exclusion_filter.dart';
import '../../domain/document_creation_policy.dart';
import '../../domain/file_action_contract.dart';
import 'makaw_trash_service.dart';

/// Unified file-mutation service (`FA1` / `FA2`) handling collision-safe copy,
/// move, cycle prevention, recoverable Trash, and explicit permanent delete.
class FileActionService {
  FileActionService._();

  static String resolveNonCollidingPath(String destDir, String fileName) {
    final direct = p.join(destDir, fileName);
    if (!File(direct).existsSync() && !Directory(direct).existsSync()) {
      return direct;
    }
    final stem = p.basenameWithoutExtension(fileName);
    final ext = p.extension(fileName);
    var idx = 1;
    while (true) {
      final candidate = p.join(destDir, '$stem ($idx)$ext');
      if (!File(candidate).existsSync() && !Directory(candidate).existsSync()) {
        return candidate;
      }
      idx++;
    }
  }

  static bool _isSelfOrDescendant(String sourceDirPath, String destinationDirPath) {
    return p.equals(sourceDirPath, destinationDirPath) ||
        p.isWithin(sourceDirPath, destinationDirPath);
  }

  static Future<FileBatchResult> copyItems(
    List<String> sources,
    String destinationDir,
  ) async {
    final destRoot = Directory(destinationDir);
    if (!destRoot.existsSync()) {
      destRoot.createSync(recursive: true);
    }

    final results = <FileActionItemResult>[];
    for (final sourcePath in sources) {
      final isDir = Directory(sourcePath).existsSync();
      final isFile = !isDir && File(sourcePath).existsSync();
      if (!isDir && !isFile) {
        results.add(FileActionItemResult(
          sourcePath: sourcePath,
          success: false,
          error: 'Source item not found',
        ));
        continue;
      }
      if (isDir && _isSelfOrDescendant(sourcePath, destinationDir)) {
        results.add(FileActionItemResult(
          sourcePath: sourcePath,
          success: false,
          error: 'Cannot copy a folder into itself',
        ));
        continue;
      }

      final destPath = resolveNonCollidingPath(destinationDir, p.basename(sourcePath));
      try {
        if (isDir) {
          await _copyDirectoryRecursive(Directory(sourcePath), Directory(destPath));
        } else {
          await File(sourcePath).copy(destPath);
        }
        results.add(FileActionItemResult(
          sourcePath: sourcePath,
          destinationPath: destPath,
          success: true,
        ));
      } catch (e) {
        results.add(FileActionItemResult(
          sourcePath: sourcePath,
          success: false,
          error: '$e',
        ));
      }
    }

    return FileBatchResult(action: FileActionKind.copy, results: results);
  }

  /// Creates a collision-safe in-place copy of each source item.
  ///
  /// Files duplicate into their own parent folder; directories copy
  /// recursively beside the original. Existing names are never overwritten.
  static Future<FileBatchResult> duplicateItems(List<String> sources) async {
    final results = <FileActionItemResult>[];
    for (final sourcePath in sources) {
      final isDir = Directory(sourcePath).existsSync();
      final isFile = !isDir && File(sourcePath).existsSync();
      if (!isDir && !isFile) {
        results.add(FileActionItemResult(
          sourcePath: sourcePath,
          success: false,
          error: 'Source item not found',
        ));
        continue;
      }
      final parentDir = p.dirname(sourcePath);
      final destPath = resolveNonCollidingPath(parentDir, p.basename(sourcePath));
      try {
        if (isDir) {
          await _copyDirectoryRecursive(Directory(sourcePath), Directory(destPath));
        } else {
          await File(sourcePath).copy(destPath);
        }
        results.add(FileActionItemResult(
          sourcePath: sourcePath,
          destinationPath: destPath,
          success: true,
        ));
      } catch (e) {
        results.add(FileActionItemResult(
          sourcePath: sourcePath,
          success: false,
          error: '$e',
        ));
      }
    }
    return FileBatchResult(action: FileActionKind.duplicate, results: results);
  }

  /// Renames items in place from a source-path to new-name map.
  ///
  /// Names are sanitized via [sanitizeRenameName]; renaming onto an existing
  /// sibling or a safety-filter blocked name fails explicitly instead of
  /// overwriting. Renaming to the current name is a skipped success.
  static Future<FileBatchResult> renameItems(
    Map<String, String> renames,
  ) async {
    final results = <FileActionItemResult>[];
    for (final entry in renames.entries) {
      final sourcePath = entry.key;
      final clean = sanitizeRenameName(entry.value);
      if (clean == null) {
        results.add(FileActionItemResult(
          sourcePath: sourcePath,
          success: false,
          error: 'Enter a valid name.',
        ));
        continue;
      }
      final isDir = Directory(sourcePath).existsSync();
      final isFile = !isDir && File(sourcePath).existsSync();
      if (!isDir && !isFile) {
        results.add(FileActionItemResult(
          sourcePath: sourcePath,
          success: false,
          error: 'Source item not found',
        ));
        continue;
      }
      if (clean == p.basename(sourcePath)) {
        results.add(FileActionItemResult(
          sourcePath: sourcePath,
          destinationPath: sourcePath,
          success: true,
          skipped: true,
        ));
        continue;
      }
      final destPath = p.join(p.dirname(sourcePath), clean);
      if (FileExclusionFilter.shouldExclude(destPath)) {
        results.add(FileActionItemResult(
          sourcePath: sourcePath,
          success: false,
          error: 'That name is blocked by Makaw safety filters.',
        ));
        continue;
      }
      if (File(destPath).existsSync() || Directory(destPath).existsSync()) {
        results.add(FileActionItemResult(
          sourcePath: sourcePath,
          success: false,
          error: 'An item named "$clean" already exists here.',
        ));
        continue;
      }
      try {
        if (isDir) {
          try {
            await Directory(sourcePath).rename(destPath);
          } catch (_) {
            await _copyDirectoryRecursive(
                Directory(sourcePath), Directory(destPath));
            Directory(sourcePath).deleteSync(recursive: true);
          }
        } else {
          try {
            await File(sourcePath).rename(destPath);
          } catch (_) {
            final copied = await File(sourcePath).copy(destPath);
            if (copied.lengthSync() != File(sourcePath).lengthSync()) {
              throw const FileSystemException('Rename verification failed');
            }
            File(sourcePath).deleteSync();
          }
        }
        results.add(FileActionItemResult(
          sourcePath: sourcePath,
          destinationPath: destPath,
          success: true,
        ));
      } catch (e) {
        results.add(FileActionItemResult(
          sourcePath: sourcePath,
          success: false,
          error: '$e',
        ));
      }
    }
    return FileBatchResult(action: FileActionKind.rename, results: results);
  }

  /// Single-item convenience wrapper around [renameItems].
  static Future<FileActionItemResult> renameItem(
    String sourcePath,
    String newName,
  ) async {
    final batch = await renameItems({sourcePath: newName});
    return batch.results.single;
  }

  static Future<FileBatchResult> moveItems(
    List<String> sources,
    String destinationDir,
  ) async {
    final destRoot = Directory(destinationDir);
    if (!destRoot.existsSync()) {
      destRoot.createSync(recursive: true);
    }

    final results = <FileActionItemResult>[];
    for (final sourcePath in sources) {
      final isDir = Directory(sourcePath).existsSync();
      final isFile = !isDir && File(sourcePath).existsSync();
      if (!isDir && !isFile) {
        results.add(FileActionItemResult(
          sourcePath: sourcePath,
          success: false,
          error: 'Source item not found',
        ));
        continue;
      }
      if (isDir && _isSelfOrDescendant(sourcePath, destinationDir)) {
        results.add(FileActionItemResult(
          sourcePath: sourcePath,
          success: false,
          error: 'Cannot move a folder into itself',
        ));
        continue;
      }
      if (p.equals(p.dirname(sourcePath), destinationDir)) {
        results.add(FileActionItemResult(
          sourcePath: sourcePath,
          destinationPath: sourcePath,
          success: true,
          skipped: true,
        ));
        continue;
      }

      final destPath = resolveNonCollidingPath(destinationDir, p.basename(sourcePath));
      try {
        if (isDir) {
          try {
            await Directory(sourcePath).rename(destPath);
          } catch (_) {
            await _copyDirectoryRecursive(Directory(sourcePath), Directory(destPath));
            Directory(sourcePath).deleteSync(recursive: true);
          }
        } else {
          try {
            await File(sourcePath).rename(destPath);
          } catch (_) {
            final copied = await File(sourcePath).copy(destPath);
            if (copied.lengthSync() != File(sourcePath).lengthSync()) {
              throw const FileSystemException('Cross-storage move verification failed');
            }
            File(sourcePath).deleteSync();
          }
        }
        results.add(FileActionItemResult(
          sourcePath: sourcePath,
          destinationPath: destPath,
          success: true,
        ));
      } catch (e) {
        results.add(FileActionItemResult(
          sourcePath: sourcePath,
          success: false,
          error: '$e',
        ));
      }
    }

    return FileBatchResult(action: FileActionKind.move, results: results);
  }

  static Future<FileBatchResult> deleteItems(
    List<String> paths, {
    bool permanent = false,
    String originWorkspace = 'files',
    MakawTrashService? trashService,
  }) async {
    if (!permanent) {
      return (trashService ?? MakawTrashService.instance)
          .moveToTrash(paths, originWorkspace: originWorkspace);
    }

    final results = <FileActionItemResult>[];
    for (final path in paths) {
      try {
        if (Directory(path).existsSync()) {
          Directory(path).deleteSync(recursive: true);
          results.add(FileActionItemResult(sourcePath: path, success: true));
        } else if (File(path).existsSync()) {
          File(path).deleteSync();
          results.add(FileActionItemResult(sourcePath: path, success: true));
        } else {
          results.add(FileActionItemResult(
            sourcePath: path,
            success: false,
            error: 'Item not found',
          ));
        }
      } catch (e) {
        results.add(FileActionItemResult(
          sourcePath: path,
          success: false,
          error: '$e',
        ));
      }
    }
    return FileBatchResult(
      action: FileActionKind.deletePermanently,
      results: results,
    );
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
