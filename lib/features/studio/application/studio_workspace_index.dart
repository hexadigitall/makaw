import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import '../../../core/platform/file_exclusion_filter.dart';
import '../data/code_studio_service.dart';

/// Indexed file entry belonging to a Code Studio workspace root.
class StudioIndexedFile {
  final String path;
  final String relativePath;
  final String fileName;
  final String lowerName;
  final String lowerRelativePath;
  final int modifiedMs;
  final int sizeBytes;

  const StudioIndexedFile({
    required this.path,
    required this.relativePath,
    required this.fileName,
    required this.lowerName,
    required this.lowerRelativePath,
    this.modifiedMs = 0,
    this.sizeBytes = 0,
  });

  File toFile() => File(path);
}

/// Ranked Quick Open result with character match positions inside [StudioIndexedFile.relativePath].
class StudioQuickOpenMatch {
  final StudioIndexedFile file;
  final int score;
  final List<int> matchedIndices;

  const StudioQuickOpenMatch({
    required this.file,
    required this.score,
    this.matchedIndices = const [],
  });
}

/// Filtered, incrementally updatable workspace file index for Code Studio (`CS1`).
///
/// Honors [FileExclusionFilter], [CodeStudioService.skippedDirs], and root
/// `.gitignore` directory/glob exclusions while providing ranked fuzzy Quick Open.
class StudioWorkspaceIndex {
  final Directory root;
  final Map<String, StudioIndexedFile> _byPath;
  final bool truncated;
  final Set<String> _ignoredDirNames;
  final Set<String> _ignoredFileNames;
  final List<String> _ignoredExtensions;
  List<StudioIndexedFile>? _sortedCache;

  StudioWorkspaceIndex._({
    required this.root,
    required Map<String, StudioIndexedFile> byPath,
    this.truncated = false,
    Set<String> ignoredDirNames = const {},
    Set<String> ignoredFileNames = const {},
    List<String> ignoredExtensions = const [],
  })  : _byPath = byPath,
        _ignoredDirNames = ignoredDirNames,
        _ignoredFileNames = ignoredFileNames,
        _ignoredExtensions = ignoredExtensions;

  factory StudioWorkspaceIndex.fromFiles(Directory root, List<File> files) {
    final map = <String, StudioIndexedFile>{};
    for (final f in files) {
      final entry = _buildEntry(root, f.path, 0, 0);
      if (entry != null) map[entry.path] = entry;
    }
    return StudioWorkspaceIndex._(root: root, byPath: map);
  }

  List<StudioIndexedFile> get files {
    return _sortedCache ??= (_byPath.values.toList()
      ..sort((a, b) => a.lowerRelativePath.compareTo(b.lowerRelativePath)));
  }

  List<File> get fileObjects => [for (final entry in files) entry.toFile()];

  int get length => _byPath.length;

  /// Scans [root] off the UI isolate, excluding sensitive files, vendor/build
  /// caches, and simple `.gitignore` rules up to [maxFiles] entries.
  static Future<StudioWorkspaceIndex> scanAsync(
    Directory root, {
    int maxFiles = 20000,
  }) async {
    final rootPath = root.path;
    final payload = await Isolate.run(() {
      final r = Directory(rootPath);
      final ignore = _readRootGitignore(r);
      if (!r.existsSync()) {
        return (
          entries: <({String path, String rel, int mod, int size})>[],
          truncated: false,
          dirNames: ignore.dirNames,
          fileNames: ignore.fileNames,
          extensions: ignore.extensions,
        );
      }

      final entries = <({String path, String rel, int mod, int size})>[];
      var hitCap = false;
      final stack = <Directory>[r];

      while (stack.isNotEmpty && !hitCap) {
        final dir = stack.removeLast();
        List<FileSystemEntity> children;
        try {
          children = dir.listSync(followLinks: false);
        } catch (_) {
          continue;
        }
        for (final entity in children) {
          if (FileExclusionFilter.shouldExclude(entity.path)) continue;
          final name = CodeStudioService.baseName(entity.path);
          final lowerName = name.toLowerCase();
          if (entity is Directory) {
            if (CodeStudioService.skippedDirs.contains(lowerName) ||
                FileExclusionFilter.isSystemDirectory(lowerName) ||
                ignore.dirNames.contains(lowerName)) {
              continue;
            }
            stack.add(entity);
          } else if (entity is File) {
            if (_matchesIgnoreFile(
              lowerName,
              ignore.fileNames,
              ignore.extensions,
            )) {
              continue;
            }
            final rel = CodeStudioService.relativePath(r, entity);
            int mod = 0;
            int size = 0;
            try {
              final stat = entity.statSync();
              mod = stat.modified.millisecondsSinceEpoch;
              size = stat.size;
            } catch (_) {}
            entries.add((path: entity.path, rel: rel, mod: mod, size: size));
            if (entries.length >= maxFiles) {
              hitCap = true;
              break;
            }
          }
        }
      }
      return (
        entries: entries,
        truncated: hitCap,
        dirNames: ignore.dirNames,
        fileNames: ignore.fileNames,
        extensions: ignore.extensions,
      );
    });

    final map = <String, StudioIndexedFile>{};
    for (final e in payload.entries) {
      final fileName = CodeStudioService.baseName(e.path);
      final rel = e.rel.replaceAll('\\', '/');
      map[e.path] = StudioIndexedFile(
        path: e.path,
        relativePath: rel,
        fileName: fileName,
        lowerName: fileName.toLowerCase(),
        lowerRelativePath: rel.toLowerCase(),
        modifiedMs: e.mod,
        sizeBytes: e.size,
      );
    }

    return StudioWorkspaceIndex._(
      root: root,
      byPath: map,
      truncated: payload.truncated,
      ignoredDirNames: payload.dirNames,
      ignoredFileNames: payload.fileNames,
      ignoredExtensions: payload.extensions,
    );
  }

  /// Incrementally inserts or updates [file] if it belongs inside [root] and
  /// passes exclusion and `.gitignore` filters.
  bool upsertFile(File file) {
    final path = file.path;
    if (FileExclusionFilter.shouldExclude(path)) return false;
    final fileName = CodeStudioService.baseName(path);
    final lowerName = fileName.toLowerCase();
    if (_matchesIgnoreFile(lowerName, _ignoredFileNames, _ignoredExtensions)) {
      return false;
    }

    final rel = CodeStudioService.relativePath(root, file).replaceAll('\\', '/');
    if (rel == path && !path.startsWith(root.path)) return false;
    final segments = rel.split('/');
    for (var i = 0; i < segments.length - 1; i++) {
      final seg = segments[i].toLowerCase();
      if (CodeStudioService.skippedDirs.contains(seg) ||
          FileExclusionFilter.isSystemDirectory(seg) ||
          _ignoredDirNames.contains(seg)) {
        return false;
      }
    }

    int mod = 0;
    int size = 0;
    try {
      final stat = file.statSync();
      mod = stat.modified.millisecondsSinceEpoch;
      size = stat.size;
    } catch (_) {}

    _byPath[path] = StudioIndexedFile(
      path: path,
      relativePath: rel,
      fileName: fileName,
      lowerName: lowerName,
      lowerRelativePath: rel.toLowerCase(),
      modifiedMs: mod,
      sizeBytes: size,
    );
    _sortedCache = null;
    return true;
  }

  /// Incrementally removes [path] or all indexed entries under directory [path].
  int removePath(String path) {
    var removed = _byPath.remove(path) != null ? 1 : 0;
    final prefix = path.endsWith(Platform.pathSeparator)
        ? path
        : '$path${Platform.pathSeparator}';
    final slashPrefix = '${path.replaceAll('\\', '/')}/';
    final keysToRemove = <String>[
      for (final key in _byPath.keys)
        if (key.startsWith(prefix) ||
            key.replaceAll('\\', '/').startsWith(slashPrefix))
          key,
    ];
    for (final key in keysToRemove) {
      if (_byPath.remove(key) != null) removed++;
    }
    if (removed > 0) _sortedCache = null;
    return removed;
  }

  /// Ranked Quick Open search across indexed relative paths and basenames.
  List<StudioQuickOpenMatch> search(
    String query, {
    int limit = 50,
    Iterable<String> openPaths = const [],
    Iterable<String> recentPaths = const [],
  }) {
    final cleanQuery = query.trim().toLowerCase().replaceAll('\\', '/');
    final openSet = openPaths.toSet();
    final recentOrder = <String, int>{};
    var rIdx = 0;
    for (final p in recentPaths) {
      recentOrder.putIfAbsent(p, () => rIdx++);
    }

    if (cleanQuery.isEmpty) {
      final all = List<StudioIndexedFile>.from(files);
      all.sort((a, b) {
        final aOpen = openSet.contains(a.path) ? 0 : 1;
        final bOpen = openSet.contains(b.path) ? 0 : 1;
        if (aOpen != bOpen) return aOpen.compareTo(bOpen);
        final aRec = recentOrder[a.path];
        final bRec = recentOrder[b.path];
        if (aRec != null && bRec != null) return aRec.compareTo(bRec);
        if (aRec != null) return -1;
        if (bRec != null) return 1;
        return a.lowerRelativePath.compareTo(b.lowerRelativePath);
      });
      return [
        for (final f in all.take(limit))
          StudioQuickOpenMatch(file: f, score: 0),
      ];
    }

    final matches = <StudioQuickOpenMatch>[];
    for (final entry in _byPath.values) {
      final scored = _scoreEntry(
        entry,
        cleanQuery,
        isOpen: openSet.contains(entry.path),
        isRecent: recentOrder.containsKey(entry.path),
      );
      if (scored != null) {
        matches.add(scored);
      }
    }

    matches.sort((a, b) {
      final byScore = b.score.compareTo(a.score);
      if (byScore != 0) return byScore;
      return a.file.lowerRelativePath.compareTo(b.file.lowerRelativePath);
    });
    if (matches.length > limit) {
      return matches.sublist(0, limit);
    }
    return matches;
  }

  static StudioQuickOpenMatch? _scoreEntry(
    StudioIndexedFile entry,
    String q, {
    required bool isOpen,
    required bool isRecent,
  }) {
    final name = entry.lowerName;
    final rel = entry.lowerRelativePath;

    final seq = _fuzzySubsequenceMatch(entry.relativePath, q);
    if (seq == null) return null;

    var score = seq.score;
    if (name == q) {
      score += 1000;
    } else if (name.startsWith(q)) {
      score += 600;
    } else if (name.contains(q)) {
      score += 350;
    } else if (rel.contains(q)) {
      score += 180;
    }

    if (isOpen) score += 40;
    if (isRecent) score += 25;
    score -= math.min(entry.relativePath.length, 160);

    return StudioQuickOpenMatch(
      file: entry,
      score: score,
      matchedIndices: seq.indices,
    );
  }

  static ({int score, List<int> indices})? _fuzzySubsequenceMatch(
    String target,
    String query,
  ) {
    final lower = target.toLowerCase();
    final qLen = query.length;
    var tIdx = 0;
    var prevMatch = -2;
    var score = 0;
    final indices = <int>[];

    for (var qIdx = 0; qIdx < qLen; qIdx++) {
      final ch = query[qIdx];
      var found = -1;
      for (var i = tIdx; i < lower.length; i++) {
        if (lower[i] == ch) {
          found = i;
          break;
        }
      }
      if (found < 0) return null;

      indices.add(found);
      score += 10;
      if (found == prevMatch + 1) {
        score += 24;
      }
      if (_isWordBoundary(target, found)) {
        score += 32;
      }
      prevMatch = found;
      tIdx = found + 1;
    }
    return (score: score, indices: List.unmodifiable(indices));
  }

  static bool _isWordBoundary(String target, int index) {
    if (index == 0) return true;
    final prev = target[index - 1];
    if (prev == '/' || prev == '\\' || prev == '_' || prev == '-' || prev == '.') {
      return true;
    }
    final cur = target[index];
    return prev.toLowerCase() == prev && cur.toUpperCase() == cur && cur.toLowerCase() != cur;
  }

  static StudioIndexedFile? _buildEntry(
    Directory root,
    String path,
    int mod,
    int size,
  ) {
    if (FileExclusionFilter.shouldExclude(path)) return null;
    final rel = CodeStudioService.relativePath(root, File(path))
        .replaceAll('\\', '/');
    final fileName = CodeStudioService.baseName(path);
    return StudioIndexedFile(
      path: path,
      relativePath: rel,
      fileName: fileName,
      lowerName: fileName.toLowerCase(),
      lowerRelativePath: rel.toLowerCase(),
      modifiedMs: mod,
      sizeBytes: size,
    );
  }

  static ({
    Set<String> dirNames,
    Set<String> fileNames,
    List<String> extensions,
  }) _readRootGitignore(Directory root) {
    final dirs = <String>{};
    final files = <String>{};
    final exts = <String>[];
    try {
      final gi = File('${root.path}${Platform.pathSeparator}.gitignore');
      if (!gi.existsSync()) {
        return (dirNames: dirs, fileNames: files, extensions: exts);
      }
      for (final rawLine in gi.readAsLinesSync()) {
        var line = rawLine.trim();
        if (line.isEmpty || line.startsWith('#') || line.startsWith('!')) {
          continue;
        }
        if (line.startsWith('/')) line = line.substring(1);
        final isDirOnly = line.endsWith('/');
        if (isDirOnly) {
          line = line.substring(0, line.length - 1).trim();
        }
        if (line.isEmpty || line.contains('/')) continue;
        final lower = line.toLowerCase();
        if (lower.startsWith('*.') && !lower.substring(2).contains('*')) {
          exts.add(lower.substring(1));
        } else if (!lower.contains('*') && !lower.contains('?')) {
          if (isDirOnly) {
            dirs.add(lower);
          } else {
            dirs.add(lower);
            files.add(lower);
          }
        }
      }
    } catch (_) {}
    return (dirNames: dirs, fileNames: files, extensions: exts);
  }

  static bool _matchesIgnoreFile(
    String lowerName,
    Set<String> ignoredNames,
    List<String> ignoredExts,
  ) {
    if (ignoredNames.contains(lowerName)) return true;
    for (final ext in ignoredExts) {
      if (lowerName.endsWith(ext)) return true;
    }
    return false;
  }
}
