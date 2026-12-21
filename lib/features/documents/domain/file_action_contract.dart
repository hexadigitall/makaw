/// Pure-Dart domain contract for unified file actions (`FA1` / `FA2`).
enum FileActionKind {
  moveToTrash('Moved to Trash'),
  restoreFromTrash('Restored from Trash'),
  deletePermanently('Permanently deleted'),
  copy('Copied'),
  duplicate('Duplicated'),
  move('Moved'),
  rename('Renamed');

  final String pastTenseLabel;
  const FileActionKind(this.pastTenseLabel);
}

/// Per-item execution outcome for copy, move, trash, restore, or delete.
class FileActionItemResult {
  final String sourcePath;
  final String? destinationPath;
  final bool success;
  final bool skipped;
  final String? error;

  /// Trash manifest id when this item was moved to Makaw Trash; enables
  /// one-tap Undo (restore) without re-listing the manifest.
  final String? trashId;

  const FileActionItemResult({
    required this.sourcePath,
    this.destinationPath,
    required this.success,
    this.skipped = false,
    this.error,
    this.trashId,
  });
}

/// Aggregated batch result reporting exact succeeded/skipped/failed counts.
class FileBatchResult {
  final FileActionKind action;
  final List<FileActionItemResult> results;

  const FileBatchResult({
    required this.action,
    required this.results,
  });

  int get succeeded => results.where((r) => r.success && !r.skipped).length;
  int get skipped => results.where((r) => r.skipped).length;
  int get failed => results.where((r) => !r.success).length;
  bool get hasFailures => failed > 0;

  String get summaryMessage {
    final parts = <String>[];
    if (succeeded > 0) {
      parts.add('${action.pastTenseLabel} $succeeded item${succeeded == 1 ? '' : 's'}');
    }
    if (skipped > 0) {
      parts.add('$skipped skipped');
    }
    if (failed > 0) {
      parts.add('$failed failed');
    }
    if (parts.isEmpty) return 'No items processed';
    return parts.join(' · ');
  }
}

/// Metadata persisted for each item stored inside `.makaw_trash`.
class TrashedFileRecord {
  final String id;
  final String originalPath;
  final String trashedPath;
  final String displayName;
  final bool isDirectory;
  final int sizeBytes;
  final int deletedAtMs;
  final String originWorkspace;

  const TrashedFileRecord({
    required this.id,
    required this.originalPath,
    required this.trashedPath,
    required this.displayName,
    required this.isDirectory,
    required this.sizeBytes,
    required this.deletedAtMs,
    required this.originWorkspace,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'originalPath': originalPath,
        'trashedPath': trashedPath,
        'displayName': displayName,
        'isDirectory': isDirectory,
        'sizeBytes': sizeBytes,
        'deletedAtMs': deletedAtMs,
        'originWorkspace': originWorkspace,
      };

  factory TrashedFileRecord.fromJson(Map<String, dynamic> map) {
    return TrashedFileRecord(
      id: map['id']?.toString() ?? '',
      originalPath: map['originalPath']?.toString() ?? '',
      trashedPath: map['trashedPath']?.toString() ?? '',
      displayName: map['displayName']?.toString() ?? 'Unknown',
      isDirectory: map['isDirectory'] == true,
      sizeBytes: (map['sizeBytes'] as num?)?.toInt() ?? 0,
      deletedAtMs: (map['deletedAtMs'] as num?)?.toInt() ?? 0,
      originWorkspace: map['originWorkspace']?.toString() ?? 'files',
    );
  }
}
