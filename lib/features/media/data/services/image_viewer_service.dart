import 'dart:io';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:intl/intl.dart';
import '../../domain/entities/image_file_info.dart';
import '../../../../core/platform/platform_paths.dart';
import '../../../../core/utils/stable_path_id.dart';
export '../../domain/entities/image_file_info.dart';

class ImageViewerService extends ChangeNotifier {
  /// When set, scans without an explicit root override use these roots
  /// (host tests point it at temp directories).
  @visibleForTesting
  List<String>? debugScanRootsOverride;

  List<ImageFileInfo> _allImages = [];
  List<ImageFileInfo> get allImages => _allImages;

  Map<String, List<ImageFileInfo>> _folders = {};
  Map<String, List<ImageFileInfo>> get folders => _folders;

  Map<String, Map<String, List<ImageFileInfo>>> _byDate = {};
  Map<String, Map<String, List<ImageFileInfo>>> get byDate => _byDate;

  List<int> _favoriteIds = [];
  List<int> get favoriteIds => _favoriteIds;

  static const Duration defaultScanTtl = Duration(minutes: 15);
  bool _isScanning = false;
  bool get isScanning => _isScanning;
  DateTime? _lastScanTime;
  bool _hasCompletedScan = false;
  bool get hasCompletedScan => _hasCompletedScan;
  bool _catalogDirty = false;
  bool get isCatalogDirty => _catalogDirty;
  int _catalogGeneration = 0;
  void markCatalogDirty() {
    _catalogDirty = true;
    _catalogGeneration++;
  }
  Future<void>? _activeScan;

  Future<void> reconcileIfDirty({List<String>? scanRootsOverride}) async {
    if (!_catalogDirty) return;
    await scanAllImages(force: true, scanRootsOverride: scanRootsOverride);
  }

  Future<void> scanAllImages({
    bool force = false,
    List<String>? scanRootsOverride,
  }) {
    if (_activeScan != null) {
      if (!force) return _activeScan!;
      // A forced scan (e.g. right after a delete) must not be satisfied by
      // the in-flight scan, which enumerated files before the change.
      return _activeScan!.then(
        (_) => scanAllImages(force: true, scanRootsOverride: scanRootsOverride),
      );
    }
    if (!force &&
        !_catalogDirty &&
        _hasCompletedScan &&
        _lastScanTime != null &&
        DateTime.now().difference(_lastScanTime!) < defaultScanTtl) {
      return Future.value();
    }
    final generation = _catalogGeneration;
    final future = _performScanAllImages(
      force: force,
      scanRootsOverride: scanRootsOverride,
    );
    _activeScan = future;
    return future.whenComplete(() {
      if (identical(_activeScan, future)) {
        _activeScan = null;
      }
      // Only clear dirty when nothing marked it during this scan.
      if (_catalogGeneration == generation) {
        _catalogDirty = false;
      }
    });
  }

  Future<void> _performScanAllImages({
    required bool force,
    List<String>? scanRootsOverride,
  }) async {
    final hadCached = _allImages.isNotEmpty;
    _isScanning = true;
    if (!hadCached || force) {
      notifyListeners();
    }
    final dirs = scanRootsOverride ?? debugScanRootsOverride ?? PlatformPaths.imageScanRoots();
    // Scan in a background isolate (like DocumentService): enumerating and
    // stating thousands of files on the UI isolate is what made photo
    // scans feel like a hang on device.
    List<Map<String, dynamic>> foundMaps;
    try {
      foundMaps = await compute(_scanImagesInBackground, dirs);
    } catch (_) {
      // A failed isolate scan must never wedge _isScanning on: the gallery
      // would spin on "Scanning…" forever (the pull-refresh circle of
      // hell). Keep whatever catalog we already had.
      _isScanning = false;
      notifyListeners();
      return;
    }
    final found = <ImageFileInfo>{};
    for (final m in foundMaps) {
      final path = m['filePath'] as String;
      found.add(ImageFileInfo(
        id: stablePathId(path),
        filePath: path,
        fileName: m['fileName'] as String,
        folder: m['folder'] as String,
        dateTime: m['dateTime'] != null
            ? DateTime.tryParse(m['dateTime'] as String)
            : null,
        fileSize: (m['fileSize'] as num?)?.toInt() ?? 0,
      ));
    }
    _allImages = found.toList();
    _organize();
    _lastScanTime = DateTime.now();
    _hasCompletedScan = true;
    _isScanning = false;
    notifyListeners();
  }

  /// Remaps persisted favorite ids from the legacy path-hashCode scheme
  /// to stablePathId values once the catalog is known. Idempotent:
  /// already-stable ids pass through, unrecognized ids are dropped.
  void _normalizeFavoriteIds() {
    if (_favoriteIds.isEmpty || _allImages.isEmpty) return;
    final byStable = {for (final i in _allImages) i.id};
    final byLegacyHash = {
      for (final i in _allImages) i.filePath.hashCode: stablePathId(i.filePath),
    };
    final normalized = <int>[];
    for (final id in _favoriteIds) {
      final mapped = byStable.contains(id) ? id : byLegacyHash[id];
      if (mapped != null && !normalized.contains(mapped)) normalized.add(mapped);
    }
    if (!listEquals(normalized, _favoriteIds)) {
      _favoriteIds = normalized;
      _saveFavorites();
    }
  }

  void _organize() {
    _normalizeFavoriteIds();
    _folders = {};
    _byDate = {};
    for (final img in _allImages) {
      _folders.putIfAbsent(img.folder, () => []).add(img);
      final date = img.dateTime ?? DateTime.now();
      final year = DateFormat('yyyy').format(date);
      final month = DateFormat('MMMM yyyy').format(date);
      _byDate.putIfAbsent(year, () => {}).putIfAbsent(month, () => []).add(img);
    }
    for (final f in _folders.values) {
      f.sort((a, b) => (b.dateTime ?? DateTime.now()).compareTo(a.dateTime ?? DateTime.now()));
    }
    _byDate.forEach((_, months) {
      months.forEach((_, imgs) {
        imgs.sort((a, b) => (b.dateTime ?? DateTime.now()).compareTo(a.dateTime ?? DateTime.now()));
      });
    });
    _allImages.sort((a, b) => (b.dateTime ?? DateTime.now()).compareTo(a.dateTime ?? DateTime.now()));
  }

  void toggleFavorite(int id) {
    if (_favoriteIds.contains(id)) { _favoriteIds.remove(id); }
    else { _favoriteIds.add(id); }
    _saveFavorites();
    notifyListeners();
  }

  bool isFavorite(int id) => _favoriteIds.contains(id);
  List<ImageFileInfo> get favorites => _allImages.where((i) => _favoriteIds.contains(i.id)).toList();

  void moveToTrash(ImageFileInfo image) {
    _allImages.removeWhere((i) => i.id == image.id);
    _organize();
    _saveTrash();
    notifyListeners();
  }

  void restoreFromTrash(ImageFileInfo image) {
    _allImages.add(image);
    _organize();
    _saveTrash();
    notifyListeners();
  }

  void emptyTrash() { _saveTrash(); notifyListeners(); }

  Future<void> loadFavorites() async {
    final prefs = await SharedPreferences.getInstance();
    final data = prefs.getString('image_favorites');
    if (data != null) _favoriteIds = (jsonDecode(data) as List).cast<int>();
  }

  Future<void> _saveFavorites() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('image_favorites', jsonEncode(_favoriteIds));
  }

  List<Map<String, dynamic>> _trash = [];

  List<Map<String, dynamic>> get trash => _trash;

  List<ImageFileInfo> get trashImages {
    return _trash.map((e) => ImageFileInfo(
      id: e['id'] as int,
      filePath: e['path'] as String,
      fileName: e['name'] as String,
      folder: e['folder'] as String,
      fileSize: e['size'] as int,
    )).toList();
  }

  Future<void> loadTrash() async {
    final prefs = await SharedPreferences.getInstance();
    final data = prefs.getString('image_trash');
    if (data != null) _trash = (jsonDecode(data) as List).cast<Map<String, dynamic>>();
  }

  Future<void> _saveTrash() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('image_trash', jsonEncode(_trash));
  }

  void addTrashEntry(ImageFileInfo img) {
    _trash.add({'id': img.id, 'path': img.filePath, 'name': img.fileName, 'folder': img.folder, 'size': img.fileSize});
    _saveTrash();
  }

  void removeTrashEntry(int id) {
    _trash.removeWhere((e) => e['id'] == id);
    _saveTrash();
  }
}

const _imageExtsInBackground = <String>{
  '.jpg',
  '.jpeg',
  '.png',
  '.gif',
  '.webp',
  '.bmp',
  '.heic',
  '.heif',
};

/// Background-isolate photo scan. Returns plain maps so no Flutter types
/// cross the isolate boundary; the caller rebuilds [ImageFileInfo]s.
List<Map<String, dynamic>> _scanImagesInBackground(List<String> dirs) {
  final found = <Map<String, dynamic>>[];
  final seenPaths = <String>{};
  for (final dirPath in dirs) {
    _scanImageDirInBackground(dirPath, found, seenPaths, 0);
  }
  return found;
}

/// Parses a taken-date from common camera/share filename patterns
/// (`IMG_20261223_165858.jpg`, `Screenshot_2026-12-05-…`). Returns null
/// when no plausible timestamp is embedded in the name.
DateTime? parsePhotoDateFromFilename(String name) {
  final compact =
      RegExp(r'(\d{4})(\d{2})(\d{2})[_-]?(\d{2})(\d{2})(\d{2})')
          .firstMatch(name);
  if (compact != null) {
    final d = _safeDate(
      int.parse(compact.group(1)!),
      int.parse(compact.group(2)!),
      int.parse(compact.group(3)!),
      int.parse(compact.group(4)!),
      int.parse(compact.group(5)!),
      int.parse(compact.group(6)!),
    );
    if (d != null) return d;
  }
  final dashed = RegExp(r'(\d{4})-(\d{2})-(\d{2})').firstMatch(name);
  if (dashed != null) {
    final d = _safeDate(
      int.parse(dashed.group(1)!),
      int.parse(dashed.group(2)!),
      int.parse(dashed.group(3)!),
      0,
      0,
      0,
    );
    if (d != null) return d;
  }
  // Epoch-millis / epoch-seconds stems (Telegram/WhatsApp download names
  // like `1728199217945.jpg`): the whole stem is the timestamp.
  final stem = name.contains('.')
      ? name.substring(0, name.lastIndexOf('.'))
      : name;
  if (RegExp(r'^\d{13}$').hasMatch(stem)) {
    final ms = int.tryParse(stem);
    if (ms != null) {
      final d = DateTime.fromMillisecondsSinceEpoch(ms);
      if (d.year >= 2010) return d;
    }
  }
  if (RegExp(r'^\d{10}$').hasMatch(stem)) {
    final s = int.tryParse(stem);
    if (s != null) {
      final d = DateTime.fromMillisecondsSinceEpoch(s * 1000);
      if (d.year >= 2010) return d;
    }
  }
  // Date-only compact stamps (WhatsApp `IMG-20240907-WA0000.jpg`).
  final dateOnly = RegExp(r'(\d{4})(\d{2})(\d{2})').firstMatch(name);
  if (dateOnly != null) {
    return _safeDate(
      int.parse(dateOnly.group(1)!),
      int.parse(dateOnly.group(2)!),
      int.parse(dateOnly.group(3)!),
      0,
      0,
      0,
    );
  }
  return null;
}

/// True when [head] (first ~12 bytes of a file) carries a recognized image
/// signature. Used at scan time to drop truncated/mislabeled files that
/// would otherwise render as permanent broken thumbnails ("duds").
bool hasKnownImageMagic(List<int> head) {
  if (head.length >= 3 && head[0] == 0xFF && head[1] == 0xD8 && head[2] == 0xFF) {
    return true; // JPEG
  }
  if (head.length >= 8 &&
      head[0] == 0x89 && head[1] == 0x50 && head[2] == 0x4E && head[3] == 0x47) {
    return true; // PNG
  }
  if (head.length >= 6 &&
      head[0] == 0x47 && head[1] == 0x49 && head[2] == 0x46 && head[3] == 0x38) {
    return true; // GIF8
  }
  if (head.length >= 12 &&
      head[0] == 0x52 && head[1] == 0x49 && head[2] == 0x46 && head[3] == 0x46 &&
      head[8] == 0x57 && head[9] == 0x45 && head[10] == 0x42 && head[11] == 0x50) {
    return true; // RIFF....WEBP
  }
  if (head.length >= 12 &&
      head[4] == 0x66 && head[5] == 0x74 && head[6] == 0x79 && head[7] == 0x70) {
    // ftyp box: HEIC/HEIF/AVIF brands.
    final brand = String.fromCharCodes(head.sublist(8, 12));
    return ['heic', 'heix', 'hevc', 'mif1', 'msf1', 'avif', 'avis']
        .contains(brand);
  }
  if (head.length >= 2 && head[0] == 0x42 && head[1] == 0x4D) {
    return true; // BMP
  }
  return false;
}

DateTime? _safeDate(int y, int mo, int d, int h, int mi, int s) {
  if (y < 2010 || mo < 1 || mo > 12 || d < 1 || d > 31 || h > 23 || mi > 59 || s > 60) {
    return null;
  }
  final dt = DateTime(y, mo, d, h, mi, s);
  if (dt.month != mo || dt.day != d) return null;
  return dt;
}

/// Chooses the grouping date for a photo: EXIF taken-date first, then the
/// filename timestamp, then the file mtime — rejecting future-dated
/// candidates (sender clocks/setters ahead by months/years) and clamping
/// a future mtime to [now] so phantom future groups never appear.
DateTime resolvePhotoDate({
  DateTime? exifDate,
  DateTime? filenameDate,
  required DateTime modified,
  required DateTime now,
}) {
  final horizon = now.add(const Duration(days: 2));
  bool plausible(DateTime? d) =>
      d != null && !d.isBefore(DateTime(2010)) && !d.isAfter(horizon);
  if (plausible(exifDate)) return exifDate!;
  if (plausible(filenameDate)) return filenameDate!;
  if (plausible(modified)) return modified;
  return now;
}

String _resolvePhotoDateIso(File file, DateTime modified) {
  final now = DateTime.now();
  // Filename timestamps first (cheap, covers camera/WhatsApp/epoch names
  // — the vast majority); EXIF parsing only runs when the name carries no
  // date, which keeps large-library scans fast instead of reading a
  // quarter-megabyte from every JPEG.
  final filenameDate =
      parsePhotoDateFromFilename(file.uri.pathSegments.last);
  DateTime? exif;
  final lower = file.path.toLowerCase();
  if (filenameDate == null &&
      (lower.endsWith('.jpg') || lower.endsWith('.jpeg'))) {
    try {
      final raf = file.openSync();
      final head = raf.readSync(262144);
      raf.closeSync();
      exif = parseExifDateTimeOriginal(head);
    } catch (_) {}
  }
  final resolved = resolvePhotoDate(
    exifDate: exif,
    filenameDate: filenameDate,
    modified: modified,
    now: now,
  );
  return resolved.toIso8601String();
}

/// Reads the first [count] bytes of [file] (empty on any error).
List<int> _readHeadBytes(File file, int count) {
  try {
    final raf = file.openSync();
    final bytes = raf.readSync(count);
    raf.closeSync();
    return bytes;
  } catch (_) {
    return const [];
  }
}

/// Minimal JPEG EXIF reader for `DateTimeOriginal` (tag 0x9003). Returns
/// null for non-JPEG/truncated/malformed input — never throws.
DateTime? parseExifDateTimeOriginal(List<int> bytes) {
  try {
    if (bytes.length < 4 || bytes[0] != 0xFF || bytes[1] != 0xD8) return null;
    var offset = 2;
    while (offset + 4 <= bytes.length) {
      if (bytes[offset] != 0xFF) return null;
      final marker = bytes[offset + 1];
      if (marker == 0xDA) return null; // SOS: image data starts.
      final len = (bytes[offset + 2] << 8) | bytes[offset + 3];
      if (len < 2 || offset + 2 + len > bytes.length) return null;
      if (marker == 0xE1) {
        // APP1: "Exif\0\0" then TIFF header.
        final segStart = offset + 4;
        if (len >= 10 &&
            bytes[segStart] == 0x45 && // E
            bytes[segStart + 1] == 0x78 && // x
            bytes[segStart + 2] == 0x69 && // i
            bytes[segStart + 3] == 0x66) { // f
          return _parseTiffDate(bytes, segStart + 6);
        }
      }
      offset += 2 + len;
    }
    return null;
  } catch (_) {
    return null;
  }
}

DateTime? _parseTiffDate(List<int> bytes, int tiffStart) {
  if (tiffStart + 8 > bytes.length) return null;
  final littleEndian =
      bytes[tiffStart] == 0x49 && bytes[tiffStart + 1] == 0x49;
  if (!littleEndian &&
      !(bytes[tiffStart] == 0x4D && bytes[tiffStart + 1] == 0x4D)) {
    return null;
  }
  int read16(int at) => littleEndian
      ? bytes[at] | (bytes[at + 1] << 8)
      : (bytes[at] << 8) | bytes[at + 1];
  int read32(int at) => littleEndian
      ? bytes[at] |
          (bytes[at + 1] << 8) |
          (bytes[at + 2] << 16) |
          (bytes[at + 3] << 24)
      : (bytes[at] << 24) |
          (bytes[at + 1] << 16) |
          (bytes[at + 2] << 8) |
          bytes[at + 3];
  if (tiffStart + 8 > bytes.length || read16(tiffStart + 2) != 42) return null;
  final ifd0Offset = read32(tiffStart + 4);

  int? exifIfdOffset;
  final ifd0Base = tiffStart + ifd0Offset;
  if (ifd0Base + 2 <= bytes.length) {
    final count = read16(ifd0Base);
    for (var i = 0; i < count; i++) {
      final entry = ifd0Base + 2 + i * 12;
      if (entry + 12 > bytes.length) break;
      if (read16(entry) == 0x8769) {
        exifIfdOffset = read32(entry + 8);
        break;
      }
    }
  }
  if (exifIfdOffset == null) return null;
  final exifBase = tiffStart + exifIfdOffset;
  if (exifBase + 2 > bytes.length) return null;
  final count = read16(exifBase);
  for (var i = 0; i < count; i++) {
    final entry = exifBase + 2 + i * 12;
    if (entry + 12 > bytes.length) break;
    if (read16(entry) != 0x9003) continue;
    final countChars = read32(entry + 4);
    final valueOffset =
        countChars <= 4 ? entry + 8 : tiffStart + read32(entry + 8);
    if (valueOffset + countChars > bytes.length || countChars < 19) {
      return null;
    }
    final raw = String.fromCharCodes(
        bytes.sublist(valueOffset, valueOffset + countChars));
    final m = RegExp(r'(\d{4}):(\d{2}):(\d{2}) (\d{2}):(\d{2}):(\d{2})')
        .firstMatch(raw.trim());
    if (m == null) return null;
    return _safeDate(
      int.parse(m.group(1)!),
      int.parse(m.group(2)!),
      int.parse(m.group(3)!),
      int.parse(m.group(4)!),
      int.parse(m.group(5)!),
      int.parse(m.group(6)!),
    );
  }
  return null;
}

void _scanImageDirInBackground(
  String path,
  List<Map<String, dynamic>> found,
  Set<String> seenPaths,
  int depth,
) {
  if (depth > 5) return;
  try {
    final dir = Directory(path);
    if (!dir.existsSync()) return;
    for (final entity in dir.listSync(recursive: false, followLinks: false)) {
      if (entity is Directory) {
        _scanImageDirInBackground(entity.path, found, seenPaths, depth + 1);
      } else if (entity is File &&
          _imageExtsInBackground
              .any((e) => entity.path.toLowerCase().endsWith(e)) &&
          seenPaths.add(entity.path)) {
        try {
          final stat = entity.statSync();
          if (stat.size == 0) continue;
          if (!hasKnownImageMagic(_readHeadBytes(entity, 12))) continue;
          found.add({
            'filePath': entity.path,
            'fileName': entity.uri.pathSegments.last,
            'folder': entity.parent.uri.pathSegments.last,
            'dateTime': _resolvePhotoDateIso(entity, stat.modified),
            'fileSize': stat.size,
          });
        } catch (_) {}
      }
    }
  } catch (_) {}
}
