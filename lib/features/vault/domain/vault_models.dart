/// Domain models for Makaw's Private Vault — the single app-private store for
/// Incognito downloads and media moved out of the public libraries.
enum VaultCategory {
  video('video', 'Cinema'),
  photo('photo', 'Iris'),
  music('music', 'Echo'),
  document('document', 'Folio'),
  other('other', 'Other');

  const VaultCategory(this.id, this.label);

  final String id;
  final String label;

  static VaultCategory? fromId(String? id) {
    if (id == null) return null;
    for (final c in VaultCategory.values) {
      if (c.id == id) return c;
    }
    return null;
  }
}

/// How an entry entered the Vault.
enum VaultSource {
  incognitoDownload('incognito_download', 'Incognito download'),
  videoMove('video_move', 'Moved from Cinema (Video)'),
  migrated('migrated', 'Migrated private file'),
  added('added', 'Added to Vault');

  const VaultSource(this.id, this.label);

  final String id;
  final String label;

  static VaultSource fromId(String? id) {
    if (id == null) return VaultSource.added;
    for (final s in VaultSource.values) {
      if (s.id == id) return s;
    }
    return VaultSource.added;
  }
}

const Set<String> _videoExtensions = {
  'mp4', 'mkv', 'webm', 'avi', 'mov', 'flv', 'wmv', '3gp', 'm4v', 'ts',
  'mpg', 'mpeg', 'm2ts', 'ogv', '3g2', 'asf', 'vob',
};

const Set<String> _photoExtensions = {
  'jpg', 'jpeg', 'png', 'gif', 'webp', 'bmp', 'heic', 'heif', 'tif', 'tiff',
  'svg', 'ico', 'raw', 'dng',
};

const Set<String> _musicExtensions = {
  'mp3', 'wav', 'aac', 'flac', 'ogg', 'm4a', 'wma', 'opus', 'mid', 'midi',
  'amr', 'aiff', 'alac', 'ape',
};

const Set<String> _documentExtensions = {
  'pdf', 'epub', 'mobi', 'doc', 'docx', 'rtf', 'txt', 'md', 'markdown', 'odt',
  'xls', 'xlsx', 'csv', 'tsv', 'ppt', 'pptx', 'odp', 'ods', 'html', 'htm',
  'xml', 'json', 'log', 'yaml', 'yml', 'tex', 'srt', 'vtt', 'ass', 'ssa',
  'sub', 'lrc', 'cbr', 'cbz', 'pages', 'numbers', 'key', 'xps', 'djvu',
};

String vaultExtensionOf(String pathOrName) {
  final base = pathOrName.replaceAll('\\', '/').split('/').last;
  final dot = base.lastIndexOf('.');
  if (dot <= 0 || dot == base.length - 1) return '';
  return base.substring(dot + 1).toLowerCase();
}

/// Classifies a file into a Vault media category by its extension. Anything
/// unrecognised (archives, installers, opaque downloads) lands in [other].
VaultCategory vaultCategoryForPath(String pathOrName) {
  final ext = vaultExtensionOf(pathOrName);
  if (_videoExtensions.contains(ext)) return VaultCategory.video;
  if (_photoExtensions.contains(ext)) return VaultCategory.photo;
  if (_musicExtensions.contains(ext)) return VaultCategory.music;
  if (_documentExtensions.contains(ext)) return VaultCategory.document;
  return VaultCategory.other;
}

class VaultEntry {
  const VaultEntry({
    required this.relativePath,
    required this.name,
    required this.extension,
    required this.category,
    required this.sizeBytes,
    required this.modifiedAt,
    required this.addedAt,
    required this.source,
    this.originalPath,
    this.originalName,
  });

  /// POSIX-style path relative to the vault root; also the entry's stable id.
  final String relativePath;
  final String name;
  final String extension;
  final VaultCategory category;
  final int sizeBytes;
  final DateTime modifiedAt;
  final DateTime addedAt;
  final VaultSource source;
  final String? originalPath;
  final String? originalName;

  String get id => relativePath;

  VaultEntry copyWith({
    String? relativePath,
    String? name,
    String? extension,
    VaultCategory? category,
    int? sizeBytes,
    DateTime? modifiedAt,
    DateTime? addedAt,
    VaultSource? source,
    String? originalPath,
    String? originalName,
  }) {
    return VaultEntry(
      relativePath: relativePath ?? this.relativePath,
      name: name ?? this.name,
      extension: extension ?? this.extension,
      category: category ?? this.category,
      sizeBytes: sizeBytes ?? this.sizeBytes,
      modifiedAt: modifiedAt ?? this.modifiedAt,
      addedAt: addedAt ?? this.addedAt,
      source: source ?? this.source,
      originalPath: originalPath ?? this.originalPath,
      originalName: originalName ?? this.originalName,
    );
  }

  Map<String, dynamic> toJson() => {
        'relativePath': relativePath,
        'name': name,
        'extension': extension,
        'category': category.id,
        'sizeBytes': sizeBytes,
        'modifiedAtMs': modifiedAt.millisecondsSinceEpoch,
        'addedAtMs': addedAt.millisecondsSinceEpoch,
        'source': source.id,
        if (originalPath != null) 'originalPath': originalPath,
        if (originalName != null) 'originalName': originalName,
      };

  factory VaultEntry.fromJson(Map<String, dynamic> json) {
    final relative = json['relativePath']?.toString() ?? '';
    final name = json['name']?.toString() ?? relative;
    final addedAtMs = (json['addedAtMs'] as num?)?.toInt() ??
        DateTime.fromMillisecondsSinceEpoch(0).millisecondsSinceEpoch;
    final modifiedAtMs = (json['modifiedAtMs'] as num?)?.toInt() ?? addedAtMs;
    return VaultEntry(
      relativePath: relative,
      name: name,
      extension: json['extension']?.toString() ?? vaultExtensionOf(name),
      category: VaultCategory.fromId(json['category']?.toString()) ??
          vaultCategoryForPath(name),
      sizeBytes: (json['sizeBytes'] as num?)?.toInt() ?? 0,
      modifiedAt: DateTime.fromMillisecondsSinceEpoch(modifiedAtMs),
      addedAt: DateTime.fromMillisecondsSinceEpoch(addedAtMs),
      source: VaultSource.fromId(json['source']?.toString()),
      originalPath: json['originalPath']?.toString(),
      originalName: json['originalName']?.toString(),
    );
  }
}

class VaultMoveResult {
  const VaultMoveResult({
    required this.movedCount,
    required this.skippedCount,
    required this.failedCount,
    required this.errors,
    required this.movedSourcePaths,
    required this.movedEntries,
  });

  final int movedCount;
  final int skippedCount;
  final int failedCount;
  final List<String> errors;
  final List<String> movedSourcePaths;
  final List<VaultEntry> movedEntries;
}

class VaultRestoreResult {
  const VaultRestoreResult({
    required this.restoredCount,
    required this.failedCount,
    required this.errors,
    required this.restoredPaths,
    required this.restoredEntries,
  });

  final int restoredCount;
  final int failedCount;
  final List<String> errors;
  final List<String> restoredPaths;
  final List<VaultEntry> restoredEntries;
}

class VaultRemoveResult {
  const VaultRemoveResult({
    required this.removedCount,
    required this.failedCount,
    required this.errors,
    required this.removedPaths,
  });

  final int removedCount;
  final int failedCount;
  final List<String> errors;
  final List<String> removedPaths;
}
