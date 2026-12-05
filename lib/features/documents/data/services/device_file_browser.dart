import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'package:permission_handler/permission_handler.dart';

import '../../../../core/platform/file_exclusion_filter.dart';
import '../../../../core/platform/platform_paths.dart';
import '../../../../core/utils/natural_sort.dart';

/// A single entry in a directory listing produced by [DeviceFileBrowser].
class DeviceEntry {
  final String path;
  final String name;
  final bool isDirectory;
  final int size;
  final DateTime modified;
  final String ext;
  const DeviceEntry({
    required this.path,
    required this.name,
    required this.isDirectory,
    this.size = 0,
    required this.modified,
    this.ext = '',
  });

  /// Display-friendly file size (B/KB/MB/GB).
  String get sizeLabel {
    if (isDirectory) return '';
    const units = ['B', 'KB', 'MB', 'GB', 'TB'];
    double s = size.toDouble();
    int u = 0;
    while (s >= 1024 && u < units.length - 1) {
      s /= 1024;
      u++;
    }
    return s.toStringAsFixed(s < 10 && u > 0 ? 1 : 0) + ' ' + units[u];
  }
}

/// A "quick access" root shown at the top of the device File Explorer.
class QuickAccessRoot {
  final String label;
  final String path;
  final IconKind kind;
  const QuickAccessRoot(this.label, this.path, this.kind);
}

enum IconKind { home, download, doc, picture, music, video, android, root }

/// Classifies why a directory could not be listed so File Explorer renders
/// accurate guidance instead of a misleading `Grant access` dead-end.
enum DirectoryAccessIssue {
  none,
  missingPermission,
  androidProtectedSandbox,
  osProtectedSystemPath,
  notFound,
  ioError,
}

/// Structured directory listing + access classification for [DeviceFileBrowser].
class DirectoryListingResult {
  final List<DeviceEntry> entries;
  final DirectoryAccessIssue issue;
  final String? message;

  const DirectoryListingResult({
    this.entries = const [],
    this.issue = DirectoryAccessIssue.none,
    this.message,
  });

  bool get isOk => issue == DirectoryAccessIssue.none;
}

/// Full-device file explorer helper.
///
/// Uses Android's All-Files-Access (MANAGE_EXTERNAL_STORAGE) permission to
/// browse the entire filesystem tree (including root-level system directories),
/// listing **all** file types — not just documents.
class DeviceFileBrowser {
  DeviceFileBrowser._();

  /// Convenience quick-access roots pointing at common storage locations,
  /// resolved per platform (Android legacy emulated storage, or the OS-native
  /// user folders + drives on desktop).
  static List<QuickAccessRoot> quickAccessRoots() {
    const names = {
      'download': IconKind.download,
      'doc': IconKind.doc,
      'picture': IconKind.picture,
      'music': IconKind.music,
      'video': IconKind.video,
      'android': IconKind.android,
      'root': IconKind.root,
      'home': IconKind.home,
    };
    return PlatformPaths.quickAccessRoots()
        .map((r) => QuickAccessRoot(r.label, r.path, names[r.kind] ?? IconKind.home))
        .toList();
  }

  /// Returns `true` when [dirPath] can actually be opened & listed without
  /// triggering OS/SELinux permission denials (unlike `existsSync()`, which
  /// returns `true` for `/` and `/storage/emulated/0/Android/data` on Android 11+).
  static bool isDirectoryReadable(String dirPath) {
    try {
      final dir = Directory(dirPath);
      if (!dir.existsSync()) return false;
      dir.listSync(followLinks: false);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Whether [path] targets an Android 11+ scoped app-sandbox directory
  /// (`Android/data` or `Android/obb`) outside Makaw's own package folder.
  static bool isAndroidRestrictedPath(String path) {
    final norm = path.replaceAll('\\', '/').replaceAll(RegExp(r'/+$'), '').toLowerCase();
    const restrictedPrefixes = [
      '/storage/emulated/0/android/data',
      '/storage/emulated/0/android/obb',
      '/sdcard/android/data',
      '/sdcard/android/obb',
    ];
    for (final prefix in restrictedPrefixes) {
      if (norm == prefix) return true;
      if (norm.startsWith('$prefix/')) {
        if (norm == '$prefix/com.hexadigitall.makaw' ||
            norm.startsWith('$prefix/com.hexadigitall.makaw/')) {
          return false;
        }
        return true;
      }
    }
    return false;
  }

  /// Whether [path] is an OS/SELinux-protected Android system location that
  /// non-rooted apps cannot list even with All-Files Access granted.
  static bool isOsSystemProtectedPath(String path) {
    final norm = path.replaceAll('\\', '/').replaceAll(RegExp(r'/+$'), '');
    final lower = norm.isEmpty ? '/' : norm.toLowerCase();
    const protected = {
      '/',
      '/storage',
      '/storage/emulated',
      '/data',
      '/system',
      '/vendor',
      '/product',
      '/cache',
      '/root',
      '/proc',
      '/sys',
      '/dev',
      '/mnt',
    };
    return protected.contains(lower);
  }

  /// Whether the device root (/) is reachable for browsing.
  static bool get canBrowseRoot => isDirectoryReadable('/');

  /// Ensures All-Files-Access is granted. Returns `true` if usable.
  static Future<bool> ensureManageStoragePermission() async {
    if (!Platform.isAndroid) return true;
    try {
      var status = await Permission.manageExternalStorage.status;
      if (status.isGranted) return true;
      status = await Permission.manageExternalStorage.request();
      return status.isGranted;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> hasManageStoragePermission() async {
    if (!Platform.isAndroid) return true;
    try {
      return await Permission.manageExternalStorage.isGranted;
    } catch (_) {
      return false;
    }
  }

  /// Inspects [dirPath] and classifies any access failure cleanly.
  static Future<DirectoryListingResult> inspectDirectory(
    String dirPath, {
    bool? hasPermissionOverride,
  }) async {
    final dir = Directory(dirPath);
    if (!dir.existsSync()) {
      return DirectoryListingResult(
        issue: DirectoryAccessIssue.notFound,
        message: 'Folder no longer exists: $dirPath',
      );
    }
    try {
      final entries = listDirectory(dirPath);
      return DirectoryListingResult(entries: entries);
    } catch (e) {
      final hasPerm = hasPermissionOverride ?? await hasManageStoragePermission();
      if (!hasPerm) {
        return DirectoryListingResult(
          issue: DirectoryAccessIssue.missingPermission,
          message: 'All files access is required to read $dirPath',
        );
      }
      if (isAndroidRestrictedPath(dirPath)) {
        return DirectoryListingResult(
          issue: DirectoryAccessIssue.androidProtectedSandbox,
          message: 'Android 11+ restricts access to other apps\' data folders ($dirPath).',
        );
      }
      if (isOsSystemProtectedPath(dirPath)) {
        return DirectoryListingResult(
          issue: DirectoryAccessIssue.osProtectedSystemPath,
          message: 'System location ($dirPath) is protected on non-rooted Android devices.',
        );
      }
      return DirectoryListingResult(
        issue: DirectoryAccessIssue.ioError,
        message: 'Cannot read $dirPath ($e)',
      );
    }
  }

  /// Lists the immediate contents of [dirPath]. Directories first (sorted
  /// alphabetically), then files (sorted alphabetically). Throws on error.
  static List<DeviceEntry> listDirectory(String dirPath) {
    final out = <DeviceEntry>[];
    final dir = Directory(dirPath);
    if (!dir.existsSync()) return out;
    final dirs = <DeviceEntry>[];
    final files = <DeviceEntry>[];
    final entities = dir.listSync(followLinks: false);
    for (final entity in entities) {
      try {
        final name = _nameOf(entity.path);
        if (name.startsWith('.') && name != '.') continue;
        if (entity is Directory) {
          dirs.add(DeviceEntry(
            path: entity.path,
            name: name,
            isDirectory: true,
            modified: entity.statSync().modified,
          ));
        } else if (entity is File) {
          final stat = entity.statSync();
          final fname = name;
          final dot = fname.lastIndexOf('.');
          files.add(DeviceEntry(
            path: entity.path,
            name: fname,
            isDirectory: false,
            size: stat.size,
            modified: stat.modified,
            ext: dot >= 0 ? fname.substring(dot + 1).toLowerCase() : '',
          ));
        }
      } catch (_) {}
    }
    dirs.sort((a, b) => naturalCompare(a.name, b.name));
    files.sort((a, b) => naturalCompare(a.name, b.name));
    out.addAll(dirs);
    out.addAll(files);
    return out;
  }

  /// Fast background-isolate recursive file & folder search starting from [rootPath].
  /// Excludes OS metadata & sensitive files via [FileExclusionFilter] and skips
  /// virtual Android/system mount trees to stay sub-second on mobile devices.
  static Future<List<DeviceEntry>> searchRecursive({
    required String rootPath,
    required String query,
    String category = 'all',
    int maxResults = 250,
  }) async {
    final q = query.trim().toLowerCase();
    if (q.isEmpty && category == 'all') return const [];

    return Isolate.run(() {
      final results = <DeviceEntry>[];
      final root = Directory(rootPath == '/' ? PlatformPaths.storageRoot() : rootPath);
      if (!root.existsSync()) return results;

      const docExts = {'pdf', 'epub', 'doc', 'docx', 'odt', 'rtf', 'txt', 'md', 'xls', 'xlsx', 'csv'};
      const mediaExts = {'mp4', 'mkv', 'webm', 'avi', 'mov', '3gp', 'm4v', 'mp3', 'flac', 'wav', 'aac', 'm4a', 'ogg', 'opus', 'jpg', 'jpeg', 'png', 'webp', 'gif'};
      const archiveExts = {'zip', 'rar', '7z', 'tar', 'gz', 'tgz', 'bz2', 'xz'};
      const codeExts = {'dart', 'py', 'js', 'ts', 'java', 'kt', 'html', 'css', 'json', 'yaml', 'yml', 'xml', 'sh', 'sql', 'lrc', 'srt'};

      bool matchesCategory(DeviceEntry e) {
        switch (category) {
          case 'folders': return e.isDirectory;
          case 'docs': return !e.isDirectory && docExts.contains(e.ext);
          case 'media': return !e.isDirectory && mediaExts.contains(e.ext);
          case 'archives': return !e.isDirectory && archiveExts.contains(e.ext);
          case 'code': return !e.isDirectory && codeExts.contains(e.ext);
          default: return true;
        }
      }

      final queue = <Directory>[root];
      final visited = <String>{};

      while (queue.isNotEmpty && results.length < maxResults) {
        final current = queue.removeAt(0);
        final canon = current.path;
        if (!visited.add(canon)) continue;
        // Skip Android/data private sandboxes & hidden dot dirs unless searching them explicitly
        final lowerDir = canon.toLowerCase();
        if (lowerDir.contains('/android/data') && !rootPath.toLowerCase().contains('/android/data')) continue;
        if (lowerDir.contains('/android/obb') && !rootPath.toLowerCase().contains('/android/obb')) continue;

        List<FileSystemEntity> children;
        try {
          children = current.listSync(followLinks: false);
        } catch (_) {
          continue;
        }

        for (final entity in children) {
          if (results.length >= maxResults) break;
          final name = _nameOf(entity.path);
          if (name.startsWith('.')) continue;
          if (FileExclusionFilter.shouldExclude(entity.path)) continue;

          try {
            if (entity is Directory) {
              if (FileExclusionFilter.isSystemDirectory(name)) continue;
              final entry = DeviceEntry(
                path: entity.path,
                name: name,
                isDirectory: true,
                modified: entity.statSync().modified,
              );
              if ((q.isEmpty || name.toLowerCase().contains(q)) && matchesCategory(entry)) {
                results.add(entry);
              }
              queue.add(entity);
            } else if (entity is File) {
              final dot = name.lastIndexOf('.');
              final ext = dot >= 0 ? name.substring(dot + 1).toLowerCase() : '';
              final matchesName = q.isEmpty || name.toLowerCase().contains(q);
              if (!matchesName) continue;
              final stat = entity.statSync();
              final entry = DeviceEntry(
                path: entity.path,
                name: name,
                isDirectory: false,
                size: stat.size,
                modified: stat.modified,
                ext: ext,
              );
              if (matchesCategory(entry)) {
                results.add(entry);
              }
            }
          } catch (_) {}
        }
      }

      results.sort((a, b) {
        if (a.isDirectory != b.isDirectory) return a.isDirectory ? -1 : 1;
        return naturalCompare(a.name, b.name);
      });
      return results;
    });
  }

  static String _nameOf(String path) {
    final parts = path.split(RegExp(r'[\\/]'));
    return parts.isNotEmpty ? parts.last : path;
  }
}