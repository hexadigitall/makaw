import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../../../core/platform/file_exclusion_filter.dart';
import '../../domain/vault_models.dart';

/// The single app-private store for Makaw's Private Vault.
///
/// Files live in `<app documents>/.makaw_private_downloads/` — the legacy
/// directory name is retained so existing Incognito downloads and every
/// privacy guard built on [FileExclusionFilter.isPrivateManagedPath] keep
/// working. That directory is the canonical Vault root:
/// - Incognito downloads already save here (DownloadService), so they appear
///   in the Vault automatically.
/// - Media moved from Video is relocated here and tracked in the manifest.
/// - `.nomedia` keeps the whole store out of Gallery / MediaStore indexing.
/// - `.private_downloads.json` remains owned by DownloadService for transfer
///   state; `.vault_index.json` holds Vault metadata (source, origin, addedAt).
class VaultService extends ChangeNotifier {
  VaultService({
    Future<Directory> Function()? documentsDirectory,
    Future<Directory> Function()? supportDirectory,
    Future<Directory> Function()? publicDownloadsDirectory,
    DateTime Function()? clock,
  })  : _documentsDirectory =
            documentsDirectory ?? getApplicationDocumentsDirectory,
        _supportDirectory = supportDirectory ?? getApplicationSupportDirectory,
        _publicDownloadsDirectory = publicDownloadsDirectory,
        _clock = clock ?? DateTime.now;

  static const String indexFilename = '.vault_index.json';
  static const String nomediaFilename = '.nomedia';
  static const List<String> sidecarExtensions = [
    '.srt',
    '.vtt',
    '.ass',
    '.ssa',
    '.sub',
  ];

  final Future<Directory> Function() _documentsDirectory;
  final Future<Directory> Function() _supportDirectory;
  final Future<Directory> Function()? _publicDownloadsDirectory;
  final DateTime Function() _clock;

  bool _initialized = false;
  bool _isLoading = false;
  bool _disposed = false;
  Future<void>? _initFuture;
  Future<void>? _reconcileFuture;
  Directory? _rootDir;
  String _rootPath = '';
  final Map<String, VaultEntry> _entries = {};
  final Map<String, VaultEntry> _manifest = {};

  bool get isInitialized => _initialized;
  bool get isLoading => _isLoading;
  String get rootPath => _rootPath;

  List<VaultEntry> get entries {
    final list = _entries.values.toList()
      ..sort((a, b) {
        final byAdded = b.addedAt.compareTo(a.addedAt);
        if (byAdded != 0) return byAdded;
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
    return List.unmodifiable(list);
  }

  List<VaultEntry> entriesIn(VaultCategory? category) {
    if (category == null) return entries;
    return List.unmodifiable(entries.where((e) => e.category == category));
  }

  int countIn(VaultCategory? category) => entriesIn(category).length;

  int get totalBytes => _entries.values.fold(0, (sum, e) => sum + e.sizeBytes);

  int get totalCount => _entries.length;

  bool get isEmpty => _entries.isEmpty;

  String absolutePath(VaultEntry entry) {
    if (_rootPath.isEmpty) return entry.relativePath;
    return p.join(_rootPath, entry.relativePath);
  }

  Future<void> ensureInitialized() {
    if (_initialized) return Future<void>.value();
    final pending = _initFuture;
    if (pending != null) return pending;
    final future = _initialize();
    _initFuture = future;
    return future.whenComplete(() {
      if (identical(_initFuture, future)) _initFuture = null;
    });
  }

  Future<void> _initialize() async {
    _isLoading = true;
    _safeNotify();
    try {
      await _resolveRoot();
      _loadManifest();
      await _migrateLegacyPrivateDir();
      await _scanAndReconcile();
      _initialized = true;
    } finally {
      _isLoading = false;
      _safeNotify();
    }
  }

  /// Re-reads the vault directory and merges manifest metadata. Safe to call
  /// whenever the Vault page opens, resumes or a private download completes.
  Future<void> reconcile() {
    final pending = _reconcileFuture;
    if (pending != null) return pending;
    final future = () async {
      if (!_initialized) {
        await ensureInitialized();
        return;
      }
      await _resolveRoot();
      _loadManifest();
      await _migrateLegacyPrivateDir();
      await _scanAndReconcile();
    }();
    _reconcileFuture = future;
    return future.whenComplete(() {
      if (identical(_reconcileFuture, future)) _reconcileFuture = null;
    });
  }

  Future<Directory> _resolveRoot() async {
    final existing = _rootDir;
    if (existing != null && existing.existsSync()) return existing;
    final docs = await _documentsDirectory();
    final dir = Directory(
      p.join(docs.path, FileExclusionFilter.privateDownloadsDirName),
    );
    if (!dir.existsSync()) {
      await dir.create(recursive: true);
    }
    final nomedia = File(p.join(dir.path, nomediaFilename));
    if (!nomedia.existsSync()) {
      try {
        await nomedia.writeAsString('', flush: true);
      } catch (_) {}
    }
    _rootDir = dir;
    _rootPath = dir.path;
    return dir;
  }

  void _loadManifest() {
    _manifest.clear();
    final root = _rootDir;
    if (root == null) return;
    final file = File(p.join(root.path, indexFilename));
    if (!file.existsSync()) return;
    try {
      final decoded = jsonDecode(file.readAsStringSync());
      final rawList = decoded is Map && decoded['entries'] is List
          ? decoded['entries'] as List
          : const [];
      for (final raw in rawList) {
        if (raw is! Map) continue;
        final entry = VaultEntry.fromJson(Map<String, dynamic>.from(raw));
        if (entry.relativePath.isNotEmpty) {
          _manifest[entry.relativePath] = entry;
        }
      }
    } catch (_) {
      _manifest.clear();
    }
  }

  Future<void> _saveManifest() async {
    final root = _rootDir;
    if (root == null) return;
    final payload = jsonEncode({
      'version': 1,
      'entries': _entries.values.map((e) => e.toJson()).toList(growable: false),
    });
    final target = File(p.join(root.path, indexFilename));
    final temp = File('${target.path}.tmp');
    try {
      await temp.writeAsString(payload, flush: true);
      if (await target.exists()) await target.delete();
      await temp.rename(target.path);
    } catch (_) {
      try {
        await target.writeAsString(payload, flush: true);
      } catch (_) {}
      try {
        if (await temp.exists()) await temp.delete();
      } catch (_) {}
    }
  }

  /// Moves files left in the previous per-media private directory
  /// (`<app support>/.makaw_private_downloads`) into the unified vault root.
  Future<void> _migrateLegacyPrivateDir() async {
    final root = _rootDir;
    if (root == null) return;
    Directory support;
    try {
      support = await _supportDirectory();
    } catch (_) {
      return;
    }
    final legacy = Directory(
      p.join(support.path, FileExclusionFilter.privateDownloadsDirName),
    );
    if (!legacy.existsSync()) return;
    if (p.equals(p.normalize(legacy.path), p.normalize(root.path))) return;
    final reserved = _reservedNames(root);
    var changed = false;
    for (final entity in legacy.listSync(followLinks: false)) {
      if (entity is! File) continue;
      final name = p.basename(entity.path);
      if (name.startsWith('.')) continue;
      try {
        final unique = _uniqueName(name, reserved);
        reserved.add(unique.toLowerCase());
        final dest = p.join(root.path, unique);
        await _moveFile(entity.path, dest);
        final stat = await File(dest).stat();
        final category = vaultCategoryForPath(unique);
        _manifest[unique] = VaultEntry(
          relativePath: unique,
          name: unique,
          extension: vaultExtensionOf(unique),
          category: category,
          sizeBytes: stat.size,
          modifiedAt: stat.modified,
          addedAt: _clock(),
          source: category == VaultCategory.video
              ? VaultSource.videoMove
              : VaultSource.migrated,
        );
        changed = true;
      } catch (_) {}
    }
    if (changed) {
      _entries
        ..clear()
        ..addAll(_manifest);
      await _saveManifest();
    }
  }

  Future<void> _scanAndReconcile() async {
    final root = _rootDir;
    if (root == null) return;
    final history = _readPrivateDownloadHistory(root);
    final discovered = <String, VaultEntry>{};
    if (root.existsSync()) {
      for (final entity in root.listSync(recursive: true, followLinks: false)) {
        if (entity is! File) continue;
        final rel = p.relative(entity.path, from: root.path).replaceAll('\\', '/');
        // Skip hidden files and directories (manifest, .nomedia, history).
        if (rel.split('/').any((segment) => segment.startsWith('.'))) continue;
        final name = p.basename(entity.path);
        final int size;
        final DateTime modified;
        try {
          final stat = entity.statSync();
          size = stat.size;
          modified = stat.modified;
        } catch (_) {
          continue;
        }
        final prior = _manifest[rel];
        final hist = history[p.normalize(entity.path)];
        discovered[rel] = VaultEntry(
          relativePath: rel,
          name: prior?.name ?? name,
          extension: prior?.extension ?? vaultExtensionOf(name),
          category: prior?.category ?? vaultCategoryForPath(name),
          sizeBytes: size,
          modifiedAt: modified,
          addedAt: prior?.addedAt ??
              hist?.completedAt ??
              hist?.createdAt ??
              modified,
          source: prior?.source ??
              (hist != null
                  ? VaultSource.incognitoDownload
                  : VaultSource.added),
          originalPath: prior?.originalPath,
          originalName: prior?.originalName,
        );
      }
    }
    _entries
      ..clear()
      ..addAll(discovered);
    _manifest
      ..clear()
      ..addAll(discovered);
    await _saveManifest();
    _safeNotify();
  }

  Map<String, ({DateTime? createdAt, DateTime? completedAt})>
      _readPrivateDownloadHistory(Directory root) {
    final result = <String, ({DateTime? createdAt, DateTime? completedAt})>{};
    final file = File(p.join(root.path, '.private_downloads.json'));
    if (!file.existsSync()) return result;
    try {
      final decoded = jsonDecode(file.readAsStringSync());
      if (decoded is! List) return result;
      for (final raw in decoded) {
        if (raw is! Map) continue;
        final savePath = raw['savePath']?.toString();
        if (savePath == null || savePath.isEmpty) continue;
        DateTime? created;
        DateTime? completed;
        try {
          created = raw['createdAt'] != null
              ? DateTime.parse(raw['createdAt'].toString())
              : null;
          completed = raw['completedAt'] != null
              ? DateTime.parse(raw['completedAt'].toString())
              : null;
        } catch (_) {}
        result[p.normalize(savePath)] = (
          createdAt: created,
          completedAt: completed,
        );
      }
    } catch (_) {}
    return result;
  }

  /// Moves [sourcePaths] into the vault. Sidecars (subtitles) are moved when
  /// [includeSidecars] is true.
  Future<VaultMoveResult> moveIntoVault(
    List<String> sourcePaths, {
    VaultSource source = VaultSource.added,
    bool includeSidecars = false,
  }) async {
    await ensureInitialized();
    final root = _rootDir!;
    final errors = <String>[];
    final movedSourcePaths = <String>[];
    final movedEntries = <VaultEntry>[];
    var moved = 0;
    var skipped = 0;
    var failed = 0;
    final reserved = _reservedNames(root);

    for (final raw in sourcePaths) {
      final srcPath = raw.trim();
      if (srcPath.isEmpty) continue;
      final normalized = p.normalize(srcPath);
      if (FileExclusionFilter.isPrivateManagedPath(normalized) ||
          p.isWithin(root.path, normalized) ||
          p.equals(root.path, normalized)) {
        skipped++;
        continue;
      }
      final src = File(normalized);
      if (!src.existsSync()) {
        skipped++;
        errors.add('${p.basename(normalized)}: file not found');
        continue;
      }
      try {
        final unique = _uniqueName(p.basename(normalized), reserved);
        reserved.add(unique.toLowerCase());
        final dest = p.join(root.path, unique);
        await _moveFile(normalized, dest);
        final stat = await File(dest).stat();
        final entry = VaultEntry(
          relativePath: unique,
          name: unique,
          extension: vaultExtensionOf(unique),
          category: vaultCategoryForPath(unique),
          sizeBytes: stat.size,
          modifiedAt: stat.modified,
          addedAt: _clock(),
          source: source,
          originalPath: normalized,
          originalName: p.basename(normalized),
        );
        _entries[unique] = entry;
        movedEntries.add(entry);
        movedSourcePaths.add(normalized);
        moved++;
        if (includeSidecars && entry.category == VaultCategory.video) {
          for (final sidecar in _findSidecars(normalized)) {
            try {
              final sidecarName = p.basename(sidecar);
              final sidecarUnique = _uniqueName(sidecarName, reserved);
              reserved.add(sidecarUnique.toLowerCase());
              final sidecarDest = p.join(root.path, sidecarUnique);
              await _moveFile(sidecar, sidecarDest);
              final sidecarStat = await File(sidecarDest).stat();
              final sidecarEntry = VaultEntry(
                relativePath: sidecarUnique,
                name: sidecarUnique,
                extension: vaultExtensionOf(sidecarUnique),
                category: vaultCategoryForPath(sidecarUnique),
                sizeBytes: sidecarStat.size,
                modifiedAt: sidecarStat.modified,
                addedAt: _clock(),
                source: source,
                originalPath: sidecar,
                originalName: sidecarName,
              );
              _entries[sidecarUnique] = sidecarEntry;
              movedEntries.add(sidecarEntry);
            } catch (e) {
              errors.add('${p.basename(sidecar)}: $e');
            }
          }
        }
      } catch (e) {
        failed++;
        errors.add('${p.basename(normalized)}: $e');
      }
    }
    _manifest
      ..clear()
      ..addAll(_entries);
    await _saveManifest();
    _safeNotify();
    return VaultMoveResult(
      movedCount: moved,
      skippedCount: skipped,
      failedCount: failed,
      errors: errors,
      movedSourcePaths: movedSourcePaths,
      movedEntries: movedEntries,
    );
  }

  /// Moves vault entries back to public storage ("general population").
  /// Defaults to the original folder when it still exists, otherwise the
  /// public Downloads directory.
  Future<VaultRestoreResult> restoreEntries(
    List<String> relativePaths, {
    String? destinationDirectory,
  }) async {
    await ensureInitialized();
    final root = _rootDir!;
    final errors = <String>[];
    final restoredPaths = <String>[];
    final restoredEntries = <VaultEntry>[];
    var restored = 0;
    var failed = 0;
    final reservedByDir = <String, Set<String>>{};

    for (final id in relativePaths.toSet()) {
      final entry = _entries[id];
      if (entry == null) {
        failed++;
        errors.add('$id: not in Vault');
        continue;
      }
      final srcFile = File(p.join(root.path, entry.relativePath));
      if (!srcFile.existsSync()) {
        failed++;
        errors.add('${entry.name}: file missing');
        _entries.remove(id);
        continue;
      }
      try {
        final dirPath = destinationDirectory ?? await _resolveRestoreDirectory(entry);
        final dir = Directory(dirPath);
        if (!dir.existsSync()) await dir.create(recursive: true);
        final reserved = reservedByDir.putIfAbsent(
          dir.path,
          () => _directoryNames(dir),
        );
        final unique = _uniqueName(entry.name, reserved);
        reserved.add(unique.toLowerCase());
        final destPath = p.join(dir.path, unique);
        await _moveFile(srcFile.path, destPath);
        restored++;
        restoredPaths.add(destPath);
        restoredEntries.add(entry);
        _entries.remove(id);
      } catch (e) {
        failed++;
        errors.add('${entry.name}: $e');
      }
    }
    _manifest
      ..clear()
      ..addAll(_entries);
    await _saveManifest();
    _safeNotify();
    return VaultRestoreResult(
      restoredCount: restored,
      failedCount: failed,
      errors: errors,
      restoredPaths: restoredPaths,
      restoredEntries: restoredEntries,
    );
  }

  Future<VaultRestoreResult> restoreAll({String? destinationDirectory}) {
    final ids = _entries.keys.toList(growable: false);
    return restoreEntries(ids, destinationDirectory: destinationDirectory);
  }

  Future<String> _resolveRestoreDirectory(VaultEntry entry) async {
    final original = entry.originalPath;
    if (original != null && original.isNotEmpty) {
      final parent = p.dirname(original);
      if (parent.isNotEmpty &&
          !FileExclusionFilter.isPrivateManagedPath(parent) &&
          !p.isWithin(_rootPath, parent) &&
          !p.equals(_rootPath, parent) &&
          Directory(parent).existsSync()) {
        return parent;
      }
    }
    Directory? downloads;
    if (_publicDownloadsDirectory != null) {
      try {
        downloads = await _publicDownloadsDirectory();
      } catch (_) {}
    }
    downloads ??= await _defaultPublicDownloadsDirectory();
    if (!downloads.existsSync()) {
      try {
        await downloads.create(recursive: true);
      } catch (_) {}
    }
    return downloads.path;
  }

  Future<Directory> _defaultPublicDownloadsDirectory() async {
    try {
      final directory = await getDownloadsDirectory();
      if (directory != null) return directory;
    } catch (_) {}
    if (Platform.isAndroid) {
      return Directory('/storage/emulated/0/Download');
    }
    final docs = await _documentsDirectory();
    return Directory(p.join(docs.path, 'VaultRestored'));
  }

  /// Permanently deletes vault entries (and their files).
  Future<VaultRemoveResult> removeEntries(List<String> relativePaths) async {
    await ensureInitialized();
    final root = _rootDir!;
    final errors = <String>[];
    final removedPaths = <String>[];
    var removed = 0;
    var failed = 0;
    for (final id in relativePaths.toSet()) {
      final entry = _entries[id];
      if (entry == null) {
        failed++;
        errors.add('$id: not in Vault');
        continue;
      }
      final file = File(p.join(root.path, entry.relativePath));
      try {
        if (await file.exists()) await file.delete();
        _entries.remove(id);
        removed++;
        removedPaths.add(file.path);
      } catch (e) {
        failed++;
        errors.add('${entry.name}: $e');
      }
    }
    _manifest
      ..clear()
      ..addAll(_entries);
    await _saveManifest();
    _safeNotify();
    return VaultRemoveResult(
      removedCount: removed,
      failedCount: failed,
      errors: errors,
      removedPaths: removedPaths,
    );
  }

  Future<VaultRemoveResult> removeAll() {
    final ids = _entries.keys.toList(growable: false);
    return removeEntries(ids);
  }

  List<String> _findSidecars(String videoPath) {
    final dir = p.dirname(videoPath);
    final stem = p.basenameWithoutExtension(videoPath);
    final found = <String>[];
    for (final ext in sidecarExtensions) {
      final candidate = File(p.join(dir, '$stem$ext'));
      if (candidate.existsSync()) found.add(candidate.path);
      final upper = File(p.join(dir, '$stem${ext.toUpperCase()}'));
      if (upper.existsSync() && upper.path != candidate.path) {
        found.add(upper.path);
      }
    }
    return found;
  }

  Set<String> _reservedNames(Directory dir) {
    final reserved = _directoryNames(dir);
    for (final id in _entries.keys) {
      reserved.add(p.basename(id).toLowerCase());
    }
    return reserved;
  }

  /// Basenames already present in a directory (lowercased) for collision-free
  /// naming in public restore destinations.
  Set<String> _directoryNames(Directory dir) {
    final names = <String>{};
    if (dir.existsSync()) {
      try {
        for (final entity in dir.listSync(followLinks: false)) {
          names.add(p.basename(entity.path).toLowerCase());
        }
      } catch (_) {}
    }
    return names;
  }

  String _uniqueName(String fileName, Set<String> reservedLower) {
    final ext = p.extension(fileName);
    final base = p.basenameWithoutExtension(fileName);
    var candidate = fileName;
    var counter = 1;
    while (reservedLower.contains(candidate.toLowerCase())) {
      candidate = '$base ($counter)$ext';
      counter++;
    }
    return candidate;
  }

  Future<void> _moveFile(String sourcePath, String destinationPath) async {
    final source = File(sourcePath);
    try {
      await source.rename(destinationPath);
      return;
    } on FileSystemException {
      // Cross-volume rename can fail; fall back to a verified copy + delete.
    }
    final sourceLength = await source.length();
    final copied = await source.copy(destinationPath);
    final destLength = await copied.length();
    if (destLength != sourceLength) {
      try {
        if (await copied.exists()) await copied.delete();
      } catch (_) {}
      throw FileSystemException(
        'Size verification failed while moving file',
        destinationPath,
      );
    }
    await source.delete();
  }

  void _safeNotify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
