import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../../core/platform/file_exclusion_filter.dart';

/// One literal text match inside a project file (AN-PARITY-FINDINFILES).
class ProjectSearchHit {
  /// Absolute path of the matched file.
  final String fullPath;

  /// Path relative to the searched project root, '/'-separated.
  final String relativePath;

  /// 1-based line number of the match.
  final int lineNumber;

  /// Character offset of the match within the normalized document text.
  final int charOffset;

  /// Trimmed preview of the matched line (at most ~140 chars).
  final String previewLine;

  const ProjectSearchHit({
    required this.fullPath,
    required this.relativePath,
    required this.lineNumber,
    required this.charOffset,
    required this.previewLine,
  });

  String get locationLabel => '$relativePath:$lineNumber';

  @override
  String toString() => locationLabel;
}

/// Outcome of a bounded project search.
class ProjectSearchResult {
  final List<ProjectSearchHit> hits;
  final int filesScanned;
  final int filesSkipped;

  /// True when scanning stopped at a bound before the tree was exhausted.
  final bool truncated;

  const ProjectSearchResult({
    required this.hits,
    required this.filesScanned,
    required this.filesSkipped,
    required this.truncated,
  });

  static const empty = ProjectSearchResult(
    hits: [],
    filesScanned: 0,
    filesSkipped: 0,
    truncated: false,
  );

  int get fileCount => hits.map((h) => h.fullPath).toSet().length;
}

/// Bounded, privacy-filtered project-wide text search for Anvil Find in
/// Files. Mirrors the Windows `ProjectSearch` contract (400 files scanned,
/// 200 matches, literal case-insensitive match, one hit per line) while
/// routing every path through [FileExclusionFilter] so system files,
/// credentials, the Private Vault store and the trash store are never
/// opened or surfaced.
class ProjectSearchService {
  static const int defaultMaxFilesScanned = 400;
  static const int defaultMaxMatches = 200;

  /// Files larger than this are skipped (mirrors the desktop text limit).
  static const int maxFileBytes = 1 << 20;

  /// Additional directory names pruned beyond [FileExclusionFilter]'s set,
  /// matching the Windows search skip list.
  static const Set<String> _extraSkippedDirs = {
    'bin',
    'obj',
    'packages',
    '.gradle',
    '.vs',
  };

  static const int _previewLimit = 140;
  static const int _binarySniffBytes = 8192;

  final Directory root;

  const ProjectSearchService(this.root);

  Future<ProjectSearchResult> search(
    String query, {
    bool caseSensitive = false,
    int maxFilesScanned = defaultMaxFilesScanned,
    int maxMatches = defaultMaxMatches,
  }) async {
    final needle = query.trim();
    if (needle.isEmpty || !root.existsSync()) {
      return ProjectSearchResult.empty;
    }

    final hits = <ProjectSearchHit>[];
    var filesScanned = 0;
    var filesSkipped = 0;
    var truncated = false;

    final queue = <Directory>[root];
    var head = 0;
    while (head < queue.length) {
      if (filesScanned >= maxFilesScanned || hits.length >= maxMatches) {
        truncated = true;
        break;
      }
      final dir = queue[head++];

      List<FileSystemEntity> entities;
      try {
        entities = dir.listSync(followLinks: false)
          ..sort((a, b) => a.path.compareTo(b.path));
      } catch (_) {
        continue;
      }

      for (final entity in entities) {
        final name = p.basename(entity.path);
        if (entity is Directory) {
          if (FileExclusionFilter.isSystemDirectory(name) ||
              _extraSkippedDirs.contains(name.toLowerCase()) ||
              FileExclusionFilter.shouldExclude(entity.path)) {
            continue;
          }
          queue.add(entity);
          continue;
        }
        if (entity is! File) continue;
        if (filesScanned >= maxFilesScanned || hits.length >= maxMatches) {
          truncated = true;
          break;
        }
        if (FileExclusionFilter.shouldExclude(entity.path)) {
          filesSkipped++;
          continue;
        }
        final text = await _readTextFile(entity);
        if (text == null) {
          filesSkipped++;
          continue;
        }
        filesScanned++;
        _scanDocument(
          fullPath: entity.path,
          relativePath: _relative(entity.path),
          text: text,
          needle: needle,
          caseSensitive: caseSensitive,
          maxMatches: maxMatches,
          hits: hits,
        );
        if (hits.length >= maxMatches) truncated = true;
      }
    }

    return ProjectSearchResult(
      hits: hits,
      filesScanned: filesScanned,
      filesSkipped: filesSkipped,
      truncated: truncated,
    );
  }

  String _relative(String path) {
    final rel = p.relative(path, from: root.path);
    return rel.replaceAll('\\', '/');
  }

  /// Reads [file] as UTF-8 text, or null when it should be skipped:
  /// empty, oversize, looks binary (NUL byte), or is not valid UTF-8.
  Future<String?> _readTextFile(File file) async {
    try {
      final length = await file.length();
      if (length <= 0 || length > maxFileBytes) return null;
      final bytes = await file.readAsBytes();
      final sniffLength =
          bytes.length < _binarySniffBytes ? bytes.length : _binarySniffBytes;
      for (var i = 0; i < sniffLength; i++) {
        if (bytes[i] == 0) return null;
      }
      final String text;
      try {
        text = utf8.decode(bytes);
      } on FormatException {
        return null;
      }
      // Normalize CRLF/CR so line numbers and offsets match the editor.
      return text.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    } catch (_) {
      return null;
    }
  }

  void _scanDocument({
    required String fullPath,
    required String relativePath,
    required String text,
    required String needle,
    required bool caseSensitive,
    required int maxMatches,
    required List<ProjectSearchHit> hits,
  }) {
    final effectiveNeedle = caseSensitive ? needle : needle.toLowerCase();
    var lineStart = 0;
    var lineNumber = 1;
    while (lineStart <= text.length && hits.length < maxMatches) {
      final nl = text.indexOf('\n', lineStart);
      final lineEnd = nl < 0 ? text.length : nl;
      final line = text.substring(lineStart, lineEnd);
      final haystack = caseSensitive ? line : line.toLowerCase();
      final hit = haystack.indexOf(effectiveNeedle);
      if (hit >= 0) {
        var preview = line.trim();
        if (preview.length > _previewLimit) {
          preview = '${preview.substring(0, _previewLimit)}…';
        }
        hits.add(ProjectSearchHit(
          fullPath: fullPath,
          relativePath: relativePath,
          lineNumber: lineNumber,
          charOffset: lineStart + hit,
          previewLine: preview,
        ));
      }
      if (nl < 0) break;
      lineStart = nl + 1;
      lineNumber++;
    }
  }
}
