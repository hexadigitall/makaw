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
    final foundMaps = await compute(_scanImagesInBackground, dirs);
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
          found.add({
            'filePath': entity.path,
            'fileName': entity.uri.pathSegments.last,
            'folder': entity.parent.uri.pathSegments.last,
            'dateTime': stat.modified.toIso8601String(),
            'fileSize': stat.size,
          });
        } catch (_) {}
      }
    }
  } catch (_) {}
}
