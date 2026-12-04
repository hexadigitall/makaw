import 'dart:io';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../domain/entities/video_file_info.dart';
import '../../../../core/platform/file_exclusion_filter.dart';
import '../../../../core/platform/platform_paths.dart';
import '../../../../core/utils/natural_sort.dart';
export '../../domain/entities/video_file_info.dart';

class VideoPlayerService extends ChangeNotifier {
  /// App-wide instance so pushed player routes can persist/restore watch
  /// positions without threading the service through every constructor.
  static VideoPlayerService? shared;

  List<VideoFileInfo> _allVideos = [];
  List<VideoFileInfo> get allVideos => _allVideos;

  Map<String, List<VideoFileInfo>> _folders = {};
  Map<String, List<VideoFileInfo>> get folders => _folders;

  Set<String> _favoriteFolders = {};
  Set<String> get favoriteFolderPaths => _favoriteFolders;

  List<int> _favoriteIds = [];
  List<int> get favoriteIds => _favoriteIds;

  List<Map<String, dynamic>> _playlists = [];
  List<Map<String, dynamic>> get playlists => _playlists;

  bool _isScanning = false;
  bool get isScanning => _isScanning;

  final List<String> _videoExts = [
    '.mp4', '.mkv', '.webm', '.avi', '.mov', '.flv', '.wmv', '.3gp', '.m4v', '.ts'
  ];
  final Set<String> _recentlyAddedPaths = {};
  DateTime? _lastScanTime;

  void registerNewDownload(String path) {
    if (FileExclusionFilter.isPrivateManagedPath(path)) return;
    _recentlyAddedPaths.add(path);
    scanAllVideos(force: true);
  }

  bool _isValidVideoFile(String path, int size) {
    if (FileExclusionFilter.isPrivateManagedPath(path)) return false;
    if (size <= 1024) return false; // Exclude 0-byte or corrupted dud files
    final lower = path.toLowerCase();
    final fileName = lower.split(Platform.pathSeparator).last;
    if (fileName.startsWith('.')) return false; // Exclude hidden files
    if (fileName.endsWith('.crdownload') ||
        fileName.endsWith('.part') ||
        fileName.endsWith('.tmp') ||
        fileName.endsWith('.download') ||
        fileName.endsWith('.pending')) {
      return false; // Exclude partial / temporary download files
    }
    return _videoExts.any((ext) => lower.endsWith(ext));
  }

  final Map<String, Map<String, int>> _resumeData = {};

  String? _activeVideoPath;
  String? get activeVideoPath => _activeVideoPath;
  String? _activeVideoTitle;
  String? get activeVideoTitle => _activeVideoTitle;
  bool _isVideoPlaying = false;
  bool get isVideoPlaying => _isVideoPlaying;
  int _activePositionMs = 0;
  int get activePositionMs => _activePositionMs;
  int _activeDurationMs = 0;
  int get activeDurationMs => _activeDurationMs;
  VoidCallback? onTogglePlayback;
  VoidCallback? onStopPlayback;

  void setActiveVideo({
    required String path,
    required String title,
    bool isPlaying = true,
    int positionMs = 0,
    int durationMs = 0,
    VoidCallback? onToggle,
    VoidCallback? onStop,
  }) {
    if (FileExclusionFilter.isPrivateManagedPath(path)) return;
    _activeVideoPath = path;
    _activeVideoTitle = title;
    _isVideoPlaying = isPlaying;
    _activePositionMs = positionMs;
    _activeDurationMs = durationMs;
    if (onToggle != null) onTogglePlayback = onToggle;
    if (onStop != null) onStopPlayback = onStop;
    notifyListeners();
  }

  void updateActiveProgress({
    int? positionMs,
    int? durationMs,
    bool? isPlaying,
  }) {
    var changed = false;
    if (positionMs != null && _activePositionMs != positionMs) {
      _activePositionMs = positionMs;
      changed = true;
    }
    if (durationMs != null && _activeDurationMs != durationMs) {
      _activeDurationMs = durationMs;
      changed = true;
    }
    if (isPlaying != null && _isVideoPlaying != isPlaying) {
      _isVideoPlaying = isPlaying;
      changed = true;
    }
    if (changed) notifyListeners();
  }

  void toggleActiveVideoPlayPause() {
    if (onTogglePlayback != null) {
      onTogglePlayback!();
    } else {
      _isVideoPlaying = !_isVideoPlaying;
      notifyListeners();
    }
  }

  void stopActiveVideo() {
    if (onStopPlayback != null) {
      try {
        onStopPlayback!();
      } catch (_) {}
    }
    _activeVideoPath = null;
    _activeVideoTitle = null;
    _isVideoPlaying = false;
    _activePositionMs = 0;
    _activeDurationMs = 0;
    onTogglePlayback = null;
    onStopPlayback = null;
    notifyListeners();
  }

  int resumePosition(String filePath) => _resumeData[filePath]?['pos'] ?? 0;
  int videoDuration(String filePath) => _resumeData[filePath]?['dur'] ?? 0;
  bool hasResume(String filePath) => _resumeData.containsKey(filePath) && (_resumeData[filePath]?['pos'] ?? 0) > 0;

  double resumeProgress(String filePath) {
    final d = _resumeData[filePath];
    if (d == null) return 0;
    final pos = d['pos'] ?? 0;
    final dur = d['dur'] ?? 1;
    return dur > 0 ? (pos / dur).clamp(0.0, 1.0) : 0.0;
  }

  /// Path of the in-progress video with the furthest watch position, if any.
  /// Used by Home to offer a real "Continue watching" entry.
  String? get lastInProgress {
    String? best;
    var bestPos = 0;
    _resumeData.forEach((path, data) {
      final pos = data['pos'] ?? 0;
      if (pos > bestPos) {
        bestPos = pos;
        best = path;
      }
    });
    return best;
  }

  bool isCompleted(String filePath, {int thresholdSec = 45}) {
    final d = _resumeData[filePath];
    if (d == null) return false;
    final pos = d['pos'] ?? 0;
    final dur = d['dur'] ?? 0;
    return dur > 0 && (dur - pos) <= (thresholdSec * 1000);
  }

  bool isNewFile(String filePath, {int hours = 48}) {
    if (_recentlyAddedPaths.contains(filePath)) return true;
    final f = File(filePath);
    if (!f.existsSync()) return false;
    try {
      final modified = f.statSync().modified;
      return DateTime.now().difference(modified).inHours < hours;
    } catch (_) {
      return false;
    }
  }

  void saveResume(String filePath, int positionMs, int durationMs) {
    if (FileExclusionFilter.isPrivateManagedPath(filePath)) return;
    if (positionMs <= 0) return;
    _resumeData[filePath] = {'pos': positionMs, 'dur': durationMs};
    _saveResumePositions();
    notifyListeners();
  }

  void clearResume(String filePath) {
    _resumeData.remove(filePath);
    _saveResumePositions();
    notifyListeners();
  }

  Future<void> scanAllVideos({bool force = false}) async {
    if (_isScanning) return;
    if (!force && _lastScanTime != null && DateTime.now().difference(_lastScanTime!).inSeconds < 5) {
      return;
    }
    _isScanning = true;
    notifyListeners();
    final found = <VideoFileInfo>{};
    final seenPaths = <String>{};
    final dirsToScan = <String>{};

    // Discover all top-level directories under root (fast — not recursive)
    try {
      final roots = PlatformPaths.videoScanRoots();
      for (final root in roots) {
        final r = Directory(root);
        if (await r.exists()) dirsToScan.add(root);
      }
    } catch (_) {}

    // Ensure common media dirs are always included (may be nested deeper)
    for (final d in ['DCIM', 'Movies', 'Download', 'WhatsApp', 'Pictures',
                     'Camera', 'Music', 'Videos', 'Video', 'Filmora',
                     'WhatsApp Business', 'Podcasts', 'Recordings', 'ScreenRecorder',
                     'Screenshots', 'Edited', 'Insave', 'ShareChat', 'MX Player',
                     'VMate', 'Likee', 'Clip', 'TikTok', 'CapCut', 'KineMaster',
                     'Alight Motion', 'PowerDirector', 'FilmoraGo', 'VLLO',
                     'Snapchat', 'Instagram', 'Facebook', 'Telegram']) {
      final base = Platform.isAndroid ? '/storage/emulated/0' : (PlatformPaths.home().isEmpty ? '' : PlatformPaths.home());
      if (base.isNotEmpty) dirsToScan.add('$base/$d');
    }

    // Scan each directory async with streaming
    for (final dirPath in dirsToScan) {
      final dir = Directory(dirPath);
      if (!await dir.exists()) continue;
      await _scanDirStream(dir, found, seenPaths);
    }

    // SD card if accessible (Android only)
    for (final sd in ['/storage/0000-0000', '/storage/extSdCard', '/sdcard1', '/external_sd']) {
      if (!Platform.isAndroid) break;
      final dir = Directory(sd);
      if (await dir.exists()) {
        try {
          await for (final entity in dir.list(recursive: true, followLinks: false)) {
            if (entity is File && seenPaths.add(entity.path)) {
              try {
                final stat = await entity.stat();
                if (!_isValidVideoFile(entity.path, stat.size)) continue;
                final f = entity.parent.uri.pathSegments.last;
                found.add(VideoFileInfo(
                  id: entity.path.hashCode, filePath: entity.path,
                  fileName: entity.uri.pathSegments.last,
                  folder: f == 'emulated' ? entity.parent.parent.uri.pathSegments.last : f,
                  dateTime: stat.modified, fileSize: stat.size,
                ));
              } catch (_) {}
              if (found.length % 3 == 0) { _allVideos = found.toList(); _organize(); notifyListeners(); }
            }
          }
        } catch (_) {}
      }
    }

    _allVideos = found.toList();
    _organize();
    _lastScanTime = DateTime.now();
    _isScanning = false;
    notifyListeners();
  }

  Future<void> _scanDirStream(Directory dir, Set<VideoFileInfo> found, Set<String> seenPaths, {int depth = 0}) async {
    if (depth > 6) return;
    try {
      await for (final entity in dir.list(recursive: false, followLinks: false)) {
        if (entity is Directory) {
          await _scanDirStream(entity, found, seenPaths, depth: depth + 1);
        } else if (entity is File && seenPaths.add(entity.path)) {
          try {
            final stat = await entity.stat();
            if (!_isValidVideoFile(entity.path, stat.size)) continue;
            final f = entity.parent.uri.pathSegments.last;
            found.add(VideoFileInfo(
              id: entity.path.hashCode, filePath: entity.path,
              fileName: entity.uri.pathSegments.last,
              folder: f == 'emulated' ? entity.parent.parent.uri.pathSegments.last : f,
              dateTime: stat.modified, fileSize: stat.size,
            ));
          } catch (_) {}
          if (found.length % 5 == 0) { _allVideos = found.toList(); _organize(); notifyListeners(); }
        }
      }
    } catch (_) {}
  }

  void _organize() {
    _folders = {};
    for (final v in _allVideos) {
      _folders.putIfAbsent(v.folder, () => []).add(v);
    }
    for (final f in _folders.values) {
      f.sort((a, b) => naturalCompare(a.fileName, b.fileName));
    }
    _allVideos.sort((a, b) => naturalCompare(a.fileName, b.fileName));
  }

  void toggleFavorite(int id) {
    if (_favoriteIds.contains(id)) { _favoriteIds.remove(id); }
    else { _favoriteIds.add(id); }
    _saveFavorites();
    notifyListeners();
  }

  bool isFavorite(int id) => _favoriteIds.contains(id);
  List<VideoFileInfo> get favorites => _allVideos.where((v) => _favoriteIds.contains(v.id)).toList();

  Map<String, List<VideoFileInfo>> get favoriteFolders {
    final map = <String, List<VideoFileInfo>>{};
    // Include folders with favourited videos
    for (final v in favorites) {
      map.putIfAbsent(v.folder, () => []).add(v);
    }
    // Also include explicitly favourited folders
    for (final f in _favoriteFolders) {
      if (_folders.containsKey(f) && !map.containsKey(f)) {
        map[f] = _folders[f]!;
      }
    }
    // Also auto-include common media folders that have videos
    for (final common in ['DCIM', 'Download', 'Movies', 'Music', 'Pictures', 'Camera', 'WhatsApp', 'Videos', 'Video', 'Filmora']) {
      if (_folders.containsKey(common) && !map.containsKey(common)) {
        map[common] = _folders[common]!;
      }
    }
    return map;
  }

  bool isFavoriteFolder(String path) => _favoriteFolders.contains(path);
  void toggleFavoriteFolder(String path) {
    if (_favoriteFolders.contains(path)) { _favoriteFolders.remove(path); }
    else { _favoriteFolders.add(path); }
    _saveFavorites();
    notifyListeners();
  }

  void setQueue(List<VideoFileInfo> videos, int index) {
    _currentQueue = videos;
    _queueIndex = index;
    notifyListeners();
  }

  void addToQueue(List<VideoFileInfo> videos) {
    _currentQueue.addAll(videos);
    notifyListeners();
  }

  List<VideoFileInfo> _currentQueue = [];
  List<VideoFileInfo> get currentQueue => _currentQueue;
  int _queueIndex = 0;
  int get queueIndex => _queueIndex;

  void createPlaylist(String name) {
    if (_playlists.any((p) => p['name'] == name)) return;
    _playlists.add({'name': name, 'videoIds': <int>[]});
    _savePlaylists();
    notifyListeners();
  }

  void addToPlaylist(String name, int videoId) {
    final pl = _playlists.where((p) => p['name'] == name).firstOrNull;
    if (pl != null && !(pl['videoIds'] as List).contains(videoId)) {
      (pl['videoIds'] as List).add(videoId);
      _savePlaylists();
      notifyListeners();
    }
  }

  void removeFromPlaylist(String name, int videoId) {
    final pl = _playlists.where((p) => p['name'] == name).firstOrNull;
    if (pl != null) {
      (pl['videoIds'] as List).remove(videoId);
      _savePlaylists();
      notifyListeners();
    }
  }

  void deletePlaylist(String name) {
    _playlists.removeWhere((p) => p['name'] == name);
    _savePlaylists();
    notifyListeners();
  }

  List<VideoFileInfo> getPlaylistVideos(String name) {
    final pl = _playlists.where((p) => p['name'] == name).firstOrNull;
    if (pl == null) return [];
    return (pl['videoIds'] as List).map<int>((e) => e as int)
        .map((id) => _allVideos.where((v) => v.id == id).firstOrNull)
        .whereType<VideoFileInfo>().toList();
  }

  Future<void> _saveResumePositions() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('video_resume', jsonEncode(_resumeData));
  }

  Future<void> loadResumePositions() async {
    final prefs = await SharedPreferences.getInstance();
    final data = prefs.getString('video_resume');
    if (data != null) {
      final decoded = jsonDecode(data);
      if (decoded is Map) {
        for (final entry in decoded.entries) {
          final v = entry.value;
          if (v is Map) {
            _resumeData[entry.key.toString()] = v.map((k, v) => MapEntry(k.toString(), (v as num).toInt()));
          }
        }
      }
    }
  }

  Future<void> loadFavorites() async {
    final prefs = await SharedPreferences.getInstance();
    final ids = prefs.getString('video_favorites');
    if (ids != null) _favoriteIds = (jsonDecode(ids) as List).cast<int>();
    final dirs = prefs.getString('video_favorite_folders');
    if (dirs != null) _favoriteFolders = (jsonDecode(dirs) as List).cast<String>().toSet();
  }

  Future<void> _saveFavorites() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('video_favorites', jsonEncode(_favoriteIds));
    await prefs.setString('video_favorite_folders', jsonEncode(_favoriteFolders.toList()));
  }

  Future<void> loadPlaylists() async {
    final prefs = await SharedPreferences.getInstance();
    final data = prefs.getString('video_playlists');
    if (data != null) _playlists = (jsonDecode(data) as List).cast<Map<String, dynamic>>();
  }

  Future<void> _savePlaylists() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('video_playlists', jsonEncode(_playlists));
  }
}
