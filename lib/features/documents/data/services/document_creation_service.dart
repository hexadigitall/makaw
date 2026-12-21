import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../../../core/platform/file_exclusion_filter.dart';
import '../../../../core/platform/platform_paths.dart';
import '../../domain/document_creation_policy.dart';
import '../../domain/file_action_contract.dart';
import 'file_action_service.dart';

/// Filesystem side of Folio creation: template files and folders with
/// collision-safe names inside already-scanned library directories.
class DocumentCreationService {
  DocumentCreationService._();

  /// Default directory for new Folio entries when the user is not browsing a
  /// specific folder. Android prefers the scanned Documents root, then the
  /// scanned Makaw root; desktop uses the first OS document scan dir; other
  /// platforms fall back to the app documents `Makaw` folder.
  static Future<String> resolveDefaultDir() async {
    if (Platform.isAndroid) {
      for (final candidate in [
        '/storage/emulated/0/Documents',
        '/storage/emulated/0/Makaw',
      ]) {
        try {
          Directory(candidate).createSync(recursive: true);
          return candidate;
        } catch (_) {
          // Try the next scanned root.
        }
      }
      return '/storage/emulated/0/Documents';
    }
    final dirs = PlatformPaths.documentScanDirs();
    if (dirs.isNotEmpty) {
      try {
        Directory(dirs.first).createSync(recursive: true);
        return dirs.first;
      } catch (_) {
        // Fall through to the app documents folder.
      }
    }
    try {
      final docs = await getApplicationDocumentsDirectory();
      final makaw = Directory(p.join(docs.path, 'Makaw'));
      await makaw.create(recursive: true);
      return makaw.path;
    } catch (_) {
      return dirs.isNotEmpty ? dirs.first : Directory.current.path;
    }
  }

  /// Creates a folder or template file of [kind] in [dirPath] with a
  /// collision-safe sanitized name. Existing entries are never overwritten:
  /// repeats gain ` (1)`, ` (2)`, ... suffixes via
  /// [FileActionService.resolveNonCollidingPath].
  static Future<FileActionItemResult> createDocument({
    required String dirPath,
    required FolioCreateKind kind,
    required String rawName,
  }) {
    final name = fileNameForCreate(kind, rawName);
    final title = p.basenameWithoutExtension(name);
    return createEntry(
      dirPath: dirPath,
      kind: kind,
      rawName: rawName,
      content: kind.isFolder ? '' : templateFor(kind, title),
    );
  }

  /// Creates an entry with caller-provided text content (Jot editor save).
  /// Empty content falls back to the kind template so the scanner never
  /// skips the new file as zero-byte.
  static Future<FileActionItemResult> createEntry({
    required String dirPath,
    required FolioCreateKind kind,
    required String rawName,
    required String content,
  }) async {
    final name = fileNameForCreate(kind, rawName);
    final probe = p.join(dirPath, name);
    if (FileExclusionFilter.shouldExclude(probe)) {
      return FileActionItemResult(
        sourcePath: dirPath,
        success: false,
        error: 'That name is blocked by Makaw safety filters.',
      );
    }
    try {
      Directory(dirPath).createSync(recursive: true);
      final dest = FileActionService.resolveNonCollidingPath(dirPath, name);
      if (kind.isFolder) {
        Directory(dest).createSync(recursive: true);
      } else {
        final effective = content.isEmpty
            ? templateFor(kind, p.basenameWithoutExtension(name))
            : content;
        // Synchronous: created entries are tiny templates/notes, and sync
        // completion keeps create-then-open flows deterministic.
        File(dest).writeAsStringSync(effective, flush: true);
      }
      return FileActionItemResult(
        sourcePath: dirPath,
        destinationPath: dest,
        success: true,
      );
    } catch (e) {
      return FileActionItemResult(
        sourcePath: dirPath,
        success: false,
        error: '$e',
      );
    }
  }
}
