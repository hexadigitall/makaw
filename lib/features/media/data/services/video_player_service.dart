import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../application/media_continuity_handoff.dart';
import '../../application/media_freshness_tracker.dart';
import '../../application/video_library_organizer.dart';
import '../../domain/entities/video_file_info.dart';
import '../../../../core/platform/file_exclusion_filter.dart';
import '../../../../core/platform/platform_paths.dart';
import '../../../../core/utils/natural_sort.dart';
import '../../../../core/services/media_notification_service.dart';
import '../../../../core/utils/stable_path_id.dart';
import '../../../documents/data/services/file_action_service.dart';
import '../../../documents/domain/file_action_contract.dart';
import '../../../music/data/services/music_player_service.dart';
export '../../domain/entities/video_file_info.dart';

class VideoPlayerService extends ChangeNotifier {
  /// App-wide instance so pushed player routes can persist/restore watch
  /// positions without threading the service through every constructor.
  static VideoPlayerService? shared;

  /// When set, scans without an explicit root override use these roots
  /// (host tests point it at temp directories).
  @visibleForTesting
  List<String>? debugScanRootsOverride;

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

  static const Duration defaultScanTtl = Duration(minutes: 15);
  static const String _cachedVideosPrefKey = 'cached_videos_v1';
  static const String _durationsCachePrefKey = 'video_durations_cache_v1';
  static const String _categoryOverridesPrefKey = 'video_category_overrides_v1';
  static const String _seriesOverridesPrefKey = 'video_series_overrides_v1';
  static const String _watchHistoryPrefKey = 'video_watch_history_v1';
  static const String seriesSpeedsPrefKey = 'video_series_speed_v1';
  static const String seriesIntroMsPrefKey = 'video_series_intro_ms_v1';
  static const String seriesSubPrefKey = 'video_series_sub_pref_v1';
  static const MethodChannel _metadataChannel = MethodChannel('com.hexadigitall.makaw/metadata');

  final List<String> _videoExts = [
    '.mp4', '.mkv', '.webm', '.avi', '.mov', '.flv', '.wmv', '.3gp', '.m4v', '.ts'
  ];
  final Map<String, DateTime?> _knownModifiedByPath = {};
  final Map<String, int> _mediaStoreDurations = {};
  final Map<String, VideoCategory> _categoryOverrides = {};
  final Map<String, String> _seriesOverrides = {};
  final Map<String, int> _watchHistory = {};
  final Map<String, double> _seriesSpeeds = {};
  final Map<String, int> _seriesIntroMs = {};
  final Map<String, bool> _seriesSubPrefs = {};
  List<VideoFileInfo>? _cachedPublicVideos;
  String? _cachedLastInProgress;
  bool _hasLastInProgressCache = false;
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

  void _invalidatePublicVideosCache() {
    _cachedPublicVideos = null;
  }

  void _invalidateLastInProgressCache() {
    _cachedLastInProgress = null;
    _hasLastInProgressCache = false;
  }

  Map<String, VideoCategory> get categoryOverrides =>
      Map.unmodifiable(_categoryOverrides);

  Map<String, String> get seriesOverrides =>
      Map.unmodifiable(_seriesOverrides);

  Future<void> setVideoSeriesOverride(String filePath, String? series) async {
    final trimmed = series?.trim() ?? '';
    if (trimmed.isEmpty) {
      _seriesOverrides.remove(filePath);
    } else {
      _seriesOverrides[filePath] = trimmed;
    }
    _invalidatePublicVideosCache();
    _invalidateLastInProgressCache();
    notifyListeners();
    await _saveSeriesOverrides();
  }

  void setVideoDurationForTest(String filePath, int durationMs) {
    if (durationMs > 0) {
      _mediaStoreDurations[filePath] = durationMs;
      _invalidatePublicVideosCache();
    }
  }

  Future<void> setVideoCategoryOverride(
    String filePath,
    VideoCategory? category,
  ) async {
    if (category == null) {
      _categoryOverrides.remove(filePath);
    } else {
      _categoryOverrides[filePath] = category;
    }
    var seriesCleared = false;
    if (category != null &&
        category != VideoCategory.series &&
        _seriesOverrides.remove(filePath) != null) {
      seriesCleared = true;
    }
    _invalidatePublicVideosCache();
    _invalidateLastInProgressCache();
    notifyListeners();
    await _saveCategoryOverrides();
    if (seriesCleared) {
      await _saveSeriesOverrides();
    }
  }

  bool isPrivatePath(String filePath) {
    if (FileExclusionFilter.isPrivateManagedPath(filePath)) return true;
    final override = _categoryOverrides[filePath];
    if (override == VideoCategory.privateVideo) return true;
    if (override != null) return false;
    final folder = p.basename(p.dirname(filePath));
    return VideoTitleParser.parse(
      VideoFileInfo(
        id: stablePathId(filePath),
        filePath: filePath,
        fileName: p.basename(filePath),
        folder: folder,
        fileSize: 0,
      ),
    ).category == VideoCategory.privateVideo;
  }

  bool isPrivateVideo(VideoFileInfo v) {
    final override = _categoryOverrides[v.filePath];
    if (override == VideoCategory.privateVideo) return true;
    if (override != null) return false;
    final dur = videoDuration(v.filePath);
    return VideoTitleParser.parse(
      v,
      durationMs: dur > 0 ? dur : null,
    ).category == VideoCategory.privateVideo;
  }

  List<VideoFileInfo> get publicVideos =>
      _cachedPublicVideos ??= _allVideos.where((v) => !isPrivateVideo(v)).toList();

  void registerNewDownload(String path) {
    if (FileExclusionFilter.isPrivateManagedPath(path)) return;
    MediaFreshnessTracker.instance.markDownloaded(path);
    scanAllVideos(force: true);
  }

  void markVideoOpened(String filePath) {
    final isNewHistoryEntry = _recordWatchHistory(filePath);
    if (MediaFreshnessTracker.instance.markOpened(filePath) ||
        isNewHistoryEntry) {
      notifyListeners();
    }
  }

  bool _recordWatchHistory(String filePath) {
    if (filePath.trim().isEmpty) return false;
    if (FileExclusionFilter.isPrivateManagedPath(filePath)) return false;
    if (isPrivatePath(filePath)) return false;
    final isNewEntry = !_watchHistory.containsKey(filePath);
    _watchHistory[filePath] = DateTime.now().millisecondsSinceEpoch;
    unawaited(_saveWatchHistory());
    return isNewEntry;
  }

  void markVideoSighted(String filePath) {
    MediaFreshnessTracker.instance.markSighted(filePath);
  }

  bool _isValidVideoFile(String path, int size) {
    if (FileExclusionFilter.isPrivateManagedPath(path)) return false;
    if (FileExclusionFilter.shouldExclude(path)) return false;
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
  bool _resumeDirty = false;
  Timer? _resumeFlushTimer;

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

  bool _ownsMediaNotification = false;

  bool get _musicOwnsNotification =>
      MusicPlayerService.shared?.isPlaying ?? false;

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
    MediaFreshnessTracker.instance.markOpened(path);
    _activeVideoPath = path;
    _activeVideoTitle = title;
    _isVideoPlaying = isPlaying;
    _activePositionMs = positionMs;
    _activeDurationMs = durationMs;
    if (onToggle != null) onTogglePlayback = onToggle;
    if (onStop != null) onStopPlayback = onStop;
    notifyListeners();
    // Surface video playback in the system media notification/session so
    // play/pause work from the shade and lockscreen, unless the music
    // player currently owns the session.
    if (!_musicOwnsNotification) {
      _ownsMediaNotification = true;
      unawaited(
        MediaNotificationService.instance.show(
          title: title,
          artist: 'Video',
          album: '',
          filePath: path,
          isPlaying: isPlaying,
          position: Duration(milliseconds: positionMs),
          duration: Duration(milliseconds: durationMs),
        ),
      );
    }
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
      // The system session must follow play/pause transitions promptly;
      // position-only updates are already covered by PlaybackState speed.
      if (_ownsMediaNotification && !_musicOwnsNotification) {
        unawaited(
          MediaNotificationService.instance.syncPlaybackState(
            isPlaying: _isVideoPlaying,
            position: Duration(milliseconds: _activePositionMs),
          ),
        );
      }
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

  void stopActiveVideo({bool deferNotify = false}) {
    if (onStopPlayback != null) {
      try {
        onStopPlayback!();
      } catch (_) {}
    }
    if (_ownsMediaNotification && !_musicOwnsNotification) {
      unawaited(MediaNotificationService.instance.hide());
    }
    _ownsMediaNotification = false;
    unawaited(flushPendingResume());
    _activeVideoPath = null;
    _activeVideoTitle = null;
    _isVideoPlaying = false;
    _activePositionMs = 0;
    _activeDurationMs = 0;
    onTogglePlayback = null;
    onStopPlayback = null;
    if (deferNotify) {
      Future<void>.microtask(notifyListeners);
    } else {
      notifyListeners();
    }
  }

  int resumePosition(String filePath) => _resumeData[filePath]?['pos'] ?? 0;
  int videoDuration(String filePath) {
    final resDur = _resumeData[filePath]?['dur'] ?? 0;
    final msDur = _mediaStoreDurations[filePath] ?? 0;
    return resDur > msDur ? resDur : msDur;
  }
  bool hasResume(String filePath) => _resumeData.containsKey(filePath) && (_resumeData[filePath]?['pos'] ?? 0) > 0;

  double resumeProgress(String filePath) {
    final d = _resumeData[filePath];
    if (d == null) return 0;
    final pos = d['pos'] ?? 0;
    final dur = d['dur'] ?? 1;
    return dur > 0 ? (pos / dur).clamp(0.0, 1.0) : 0.0;
  }

  int resumeUpdatedAt(String filePath) => _resumeData[filePath]?['ts'] ?? 0;
  Iterable<String> get resumePaths => _resumeData.keys;

  Map<String, int> get watchHistory => Map.unmodifiable(_watchHistory);
  Iterable<String> get watchHistoryPaths => _watchHistory.keys;
  int watchUpdatedAt(String filePath) => _watchHistory[filePath] ?? 0;
  int historyUpdatedAt(String filePath) {
    final watchedAt = watchUpdatedAt(filePath);
    final resumedAt = resumeUpdatedAt(filePath);
    return watchedAt > resumedAt ? watchedAt : resumedAt;
  }

  /// Videos shown in History: every opened video plus in-progress resumes,
  /// including files that are no longer in the scanned library but still exist.
  List<VideoFileInfo> get historyVideos {
    final byPath = <String, VideoFileInfo>{
      for (final video in _allVideos) video.filePath: video,
    };
    final paths = <String>{..._watchHistory.keys, ..._resumeData.keys};
    final items = <VideoFileInfo>[];
    for (final path in paths) {
      if (path.trim().isEmpty || isPrivatePath(path)) continue;
      final known = byPath[path];
      if (known != null) {
        items.add(known);
        continue;
      }
      try {
        if (!File(path).existsSync()) continue;
      } catch (_) {
        continue;
      }
      items.add(VideoFileInfo(
        id: path.hashCode,
        filePath: path,
        fileName: p.basename(path),
        folder: p.basename(p.dirname(path)),
        fileSize: 0,
      ));
    }
    items.sort(
      (a, b) => historyUpdatedAt(b.filePath).compareTo(
            historyUpdatedAt(a.filePath),
          ),
    );
    return items;
  }

  /// Path of the in-progress video with the furthest watch position, if any.
  /// Used by Home to offer a real "Continue watching" entry. Excludes private
  /// items, completed items, and files no longer present on disk.
  String? get lastInProgress {
    if (_hasLastInProgressCache) {
      final cached = _cachedLastInProgress;
      if (cached == null) return null;
      try {
        if (File(cached).existsSync()) return cached;
      } catch (_) {}
      _invalidateLastInProgressCache();
    }
    String? best;
    var bestPos = 0;
    _resumeData.forEach((path, data) {
      if (isPrivatePath(path)) return;
      if (isCompleted(path)) return;
      final pos = data['pos'] ?? 0;
      if (pos <= bestPos) return;
      try {
        if (!File(path).existsSync()) return;
      } catch (_) {
        return;
      }
      bestPos = pos;
      best = path;
    });
    _cachedLastInProgress = best;
    _hasLastInProgressCache = true;
    return best;
  }

  /// Removes stale resume entries whose files no longer exist on disk.
  void pruneMissingResumeEntries() {
    final toRemove = <String>[];
    for (final path in _resumeData.keys) {
      try {
        if (!File(path).existsSync()) toRemove.add(path);
      } catch (_) {
        toRemove.add(path);
      }
    }
    if (toRemove.isEmpty) return;
    for (final path in toRemove) {
      _resumeData.remove(path);
    }
    _invalidateLastInProgressCache();
    _saveResumePositions();
  }

  bool isCompleted(String filePath, {int thresholdSec = 45}) {
    final d = _resumeData[filePath];
    if (d == null) return false;
    final pos = d['pos'] ?? 0;
    final dur = d['dur'] ?? 0;
    return dur > 0 && (dur - pos) <= (thresholdSec * 1000);
  }

  DateTime? _lookupModifiedMemoized(String filePath) {
    if (_knownModifiedByPath.containsKey(filePath)) {
      return _knownModifiedByPath[filePath];
    }
    try {
      final f = File(filePath);
      if (!f.existsSync()) {
        _knownModifiedByPath[filePath] = null;
        return null;
      }
      final modified = f.statSync().modified;
      _knownModifiedByPath[filePath] = modified;
      return modified;
    } catch (_) {
      return null;
    }
  }

  bool isNewFile(String filePath, {int hours = 48}) {
    return MediaFreshnessTracker.instance.isNew(
      filePath,
      fileModifiedAt: _lookupModifiedMemoized(filePath),
      hasResumeOrProgress: hasResume(filePath),
      isCurrentlyActive: _activeVideoPath == filePath,
    );
  }

  void saveResume(
    String filePath,
    int positionMs,
    int durationMs, {
    bool flush = true,
    bool notify = true,
  }) {
    if (FileExclusionFilter.isPrivateManagedPath(filePath)) return;
    MediaFreshnessTracker.instance.markOpened(filePath);
    if (positionMs <= 0) return;
    final existing = _resumeData[filePath];
    final wasFirst = existing == null;
    if (!flush &&
        existing != null &&
        existing['dur'] == durationMs &&
        ((existing['pos'] ?? 0) - positionMs).abs() < 1500) {
      return;
    }
    _resumeData[filePath] = {
      'pos': positionMs,
      'dur': durationMs,
      'ts': DateTime.now().millisecondsSinceEpoch,
    };
    _invalidateLastInProgressCache();
    if (flush) {
      _resumeFlushTimer?.cancel();
      _resumeFlushTimer = null;
      _resumeDirty = false;
      unawaited(_saveResumePositions());
    } else {
      _resumeDirty = true;
      if (_resumeFlushTimer?.isActive != true) {
        _resumeFlushTimer = Timer(const Duration(seconds: 15), () {
          flushPendingResume();
        });
      }
    }
    if (notify || wasFirst) {
      notifyListeners();
    }
  }

  /// Persists any debounced resume progress updates immediately.
  Future<void> flushPendingResume() async {
    _resumeFlushTimer?.cancel();
    _resumeFlushTimer = null;
    if (!_resumeDirty) return;
    _resumeDirty = false;
    await _saveResumePositions();
  }

  void clearResume(String filePath) {
    _resumeFlushTimer?.cancel();
    _resumeFlushTimer = null;
    _resumeDirty = false;
    _resumeData.remove(filePath);
    _invalidateLastInProgressCache();
    unawaited(_saveResumePositions());
    notifyListeners();
  }

  /// Exports non-private video resume & completion progress for LAN sync (`CN0`).
  MediaProgressSyncPayload exportContinuityPayload({String? deviceName}) {
    final entries = <String, MediaProgressRecord>{};
    var latestTs = 0;
    for (final entry in _resumeData.entries) {
      final path = entry.key;
      if (MediaProgressMerger.isPrivateOrExcludedKey(path)) continue;
      final matchedVideo = _allVideos.where((v) => v.filePath == path).firstOrNull;
      if (matchedVideo != null && isPrivateVideo(matchedVideo)) continue;
      final pos = entry.value['pos'] ?? 0;
      final dur = entry.value['dur'] ?? 0;
      final ts = entry.value['ts'] ?? 0;
      if (pos <= 0) continue;
      final key = p.basename(path);
      if (MediaProgressMerger.isPrivateOrExcludedKey(key)) continue;
      if (ts > latestTs) latestTs = ts;
      entries[key] = MediaProgressRecord(
        mediaKey: key,
        kind: 'video',
        positionMs: pos,
        durationMs: dur,
        completed: isCompleted(path),
        updatedAtMs: ts,
      );
    }
    return MediaProgressSyncPayload(
      deviceName: deviceName ?? Platform.localHostname,
      updatedAtMs: latestTs,
      entries: Map.unmodifiable(entries),
    );
  }

  /// Applies newer non-private video watch progress received from a paired peer (`CN0`).
  int applyContinuityPayload(MediaProgressSyncPayload payload) {
    final byBasename = <String, VideoFileInfo>{};
    for (final v in publicVideos) {
      byBasename[p.basename(v.filePath).toLowerCase()] = v;
    }
    var updated = 0;
    for (final rec in payload.entries.values) {
      if (rec.kind != 'video' ||
          rec.positionMs <= 0 ||
          MediaProgressMerger.isPrivateOrExcludedKey(rec.mediaKey)) {
        continue;
      }
      final localVideo =
          byBasename[p.basename(rec.mediaKey).toLowerCase()];
      if (localVideo == null) continue;
      final localTs = _resumeData[localVideo.filePath]?['ts'] ?? 0;
      if (rec.updatedAtMs > localTs) {
        _resumeData[localVideo.filePath] = {
          'pos': rec.positionMs,
          'dur': rec.durationMs,
          'ts': rec.updatedAtMs,
        };
        updated++;
      }
    }
    if (updated > 0) {
      _invalidateLastInProgressCache();
      unawaited(_saveResumePositions());
      notifyListeners();
    }
    return updated;
  }

  @override
  void dispose() {
    _resumeFlushTimer?.cancel();
    _resumeFlushTimer = null;
    super.dispose();
  }

  Future<void> reconcileIfDirty({List<String>? scanRootsOverride}) async {
    if (!_catalogDirty) return;
    await scanAllVideos(force: true, scanRootsOverride: scanRootsOverride);
  }

  Future<void> scanAllVideos({
    bool force = false,
    List<String>? scanRootsOverride,
  }) {
    if (_activeScan != null) {
      if (!force) return _activeScan!;
      // A forced scan (e.g. right after a delete) must not be satisfied by
      // the in-flight scan, which enumerated files before the change.
      return _activeScan!.then(
        (_) => scanAllVideos(force: true, scanRootsOverride: scanRootsOverride),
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
    final future = _performScanAllVideos(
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

  Future<void> _performScanAllVideos({
    required bool force,
    List<String>? scanRootsOverride,
  }) async {
    final bool streamIncrementally = _allVideos.isEmpty;
    _isScanning = true;
    if (streamIncrementally || force) {
      notifyListeners();
    }
    final found = <VideoFileInfo>{};
    final seenPaths = <String>{};
    final dirsToScan = <String>{};
    final rootsOverride = scanRootsOverride ?? debugScanRootsOverride;

    if (rootsOverride != null) {
      dirsToScan.addAll(rootsOverride);
    } else {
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
    }

    // Scan each directory async; only stream partial chunks when library starts empty
    for (final dirPath in dirsToScan) {
      final dir = Directory(dirPath);
      if (!await dir.exists()) continue;
      await _scanDirStream(
        dir,
        found,
        seenPaths,
        streamIncrementally: streamIncrementally,
      );
    }

    // SD card if accessible (Android only, skipped in hermetic test overrides)
    if (rootsOverride == null && Platform.isAndroid) {
      for (final sd in ['/storage/0000-0000', '/storage/extSdCard', '/sdcard1', '/external_sd']) {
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
                    id: stablePathId(entity.path), filePath: entity.path,
                    fileName: entity.uri.pathSegments.last,
                    folder: f == 'emulated' ? entity.parent.parent.uri.pathSegments.last : f,
                    dateTime: stat.modified, fileSize: stat.size,
                  ));
                } catch (_) {}
                if (streamIncrementally && found.length % 3 == 0) {
                  _allVideos = found.toList();
                  _organize();
                  notifyListeners();
                }
              }
            }
          } catch (_) {}
        }
      }
    }

    // Fetch real video runtime durations from Android MediaStore in ~15ms so
    // classification does not depend on playback or raw file size alone.
    if (rootsOverride == null && Platform.isAndroid) {
      await _fetchMediaStoreDurations();
    }

    _allVideos = found.toList();
    _organize();
    _hasCompletedScan = true;
    _lastScanTime = DateTime.now();
    _isScanning = false;
    await _saveVideosToCache();
    notifyListeners();
  }

  Future<void> _fetchMediaStoreDurations() async {
    try {
      final raw = await _metadataChannel
          .invokeMethod<Map<Object?, Object?>>('getVideoDurations')
          .timeout(const Duration(seconds: 3));
      if (raw == null || raw.isEmpty) return;
      for (final entry in raw.entries) {
        final key = entry.key?.toString();
        final val = entry.value;
        if (key != null && val is num && val > 0) {
          _mediaStoreDurations[key] = val.toInt();
        }
      }
    } catch (_) {}
  }

  Future<void> _scanDirStream(
    Directory dir,
    Set<VideoFileInfo> found,
    Set<String> seenPaths, {
    int depth = 0,
    bool streamIncrementally = false,
  }) async {
    if (depth > 6) return;
    try {
      await for (final entity in dir.list(recursive: false, followLinks: false)) {
        if (entity is Directory) {
          await _scanDirStream(
            entity,
            found,
            seenPaths,
            depth: depth + 1,
            streamIncrementally: streamIncrementally,
          );
        } else if (entity is File && seenPaths.add(entity.path)) {
          try {
            final stat = await entity.stat();
            if (!_isValidVideoFile(entity.path, stat.size)) continue;
            final f = entity.parent.uri.pathSegments.last;
            found.add(VideoFileInfo(
              id: stablePathId(entity.path), filePath: entity.path,
              fileName: entity.uri.pathSegments.last,
              folder: f == 'emulated' ? entity.parent.parent.uri.pathSegments.last : f,
              dateTime: stat.modified, fileSize: stat.size,
            ));
          } catch (_) {}
          if (streamIncrementally && found.length % 5 == 0) {
            _allVideos = found.toList();
            _organize();
            notifyListeners();
          }
        }
      }
    } catch (_) {}
  }

  /// Remaps persisted favorite ids from the legacy path-hashCode scheme
  /// to stablePathId values once the catalog is known. Idempotent:
  /// already-stable ids pass through, unrecognized ids are dropped.
  void _normalizeFavoriteIds() {
    if (_favoriteIds.isEmpty || _allVideos.isEmpty) return;
    final byStable = {for (final v in _allVideos) v.id};
    final byLegacyHash = {
      for (final v in _allVideos) v.filePath.hashCode: stablePathId(v.filePath),
    };
    final normalized = <int>[];
    for (final id in _favoriteIds) {
      final mapped = byStable.contains(id) ? id : byLegacyHash[id];
      if (mapped != null && !normalized.contains(mapped)) normalized.add(mapped);
    }
    if (!listEquals(normalized, _favoriteIds)) {
      _favoriteIds = normalized;
      unawaited(_saveFavorites());
    }
  }

  void _organize() {
    _invalidatePublicVideosCache();
    _invalidateLastInProgressCache();
    _normalizeFavoriteIds();
    _folders = {};
    _knownModifiedByPath.clear();
    for (final v in _allVideos) {
      _folders.putIfAbsent(v.folder, () => []).add(v);
      _knownModifiedByPath[v.filePath] = v.dateTime;
    }
    for (final f in _folders.values) {
      f.sort((a, b) => naturalCompare(a.fileName, b.fileName));
    }
    _allVideos.sort((a, b) => naturalCompare(a.fileName, b.fileName));
    MediaFreshnessTracker.instance.recordCatalog(_knownModifiedByPath);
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

  Future<void> loadCachedVideos() async {
    await MediaFreshnessTracker.instance.load();
    try {
      final prefs = await SharedPreferences.getInstance();
      final durRaw = prefs.getString(_durationsCachePrefKey);
      if (durRaw != null && durRaw.isNotEmpty) {
        final durDecoded = jsonDecode(durRaw);
        if (durDecoded is Map) {
          for (final e in durDecoded.entries) {
            final v = e.value;
            if (v is num && v > 0) {
              _mediaStoreDurations[e.key.toString()] = v.toInt();
            }
          }
        }
      }
      final ovRaw = prefs.getString(_categoryOverridesPrefKey);
      if (ovRaw != null && ovRaw.isNotEmpty) {
        final ovDecoded = jsonDecode(ovRaw);
        if (ovDecoded is Map) {
          for (final e in ovDecoded.entries) {
            final catName = e.value?.toString();
            final cat = VideoCategory.values.where((c) => c.name == catName).firstOrNull;
            if (cat != null) {
              _categoryOverrides[e.key.toString()] = cat;
            }
          }
        }
      }
      _loadSeriesOverrides(prefs);
      final raw = prefs.getString(_cachedVideosPrefKey);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw) as List<dynamic>;
      final loaded = decoded
          .map((e) => VideoFileInfo.fromJson(Map<String, dynamic>.from(e as Map)))
          .where((v) =>
              !FileExclusionFilter.isPrivateManagedPath(v.filePath) &&
              !FileExclusionFilter.shouldExclude(v.filePath))
          .toList();
      if (loaded.isNotEmpty || _allVideos.isEmpty) {
        _allVideos = loaded;
        _organize();
        notifyListeners();
      }
    } catch (_) {}
  }

  Future<void> _saveVideosToCache() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final encoded = jsonEncode(_allVideos.map((v) => v.toJson()).toList());
      await prefs.setString(_cachedVideosPrefKey, encoded);
      if (_mediaStoreDurations.isNotEmpty) {
        await prefs.setString(_durationsCachePrefKey, jsonEncode(_mediaStoreDurations));
      }
    } catch (_) {}
  }

  Future<void> _saveCategoryOverrides() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final mapped = _categoryOverrides.map((k, v) => MapEntry(k, v.name));
      await prefs.setString(_categoryOverridesPrefKey, jsonEncode(mapped));
    } catch (_) {}
  }

  Future<void> _saveSeriesOverrides() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _seriesOverridesPrefKey,
        jsonEncode(_seriesOverrides),
      );
    } catch (_) {}
  }

  void _loadSeriesOverrides(SharedPreferences prefs) {
    try {
      final seriesRaw = prefs.getString(_seriesOverridesPrefKey);
      if (seriesRaw == null || seriesRaw.isEmpty) return;
      final seriesDecoded = jsonDecode(seriesRaw);
      if (seriesDecoded is! Map) return;
      for (final e in seriesDecoded.entries) {
        final name = e.value?.toString().trim() ?? '';
        if (name.isNotEmpty) {
          _seriesOverrides[e.key.toString()] = name;
        }
      }
    } catch (_) {}
  }

  Future<void> _saveWatchHistory() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_watchHistoryPrefKey, jsonEncode(_watchHistory));
    } catch (_) {}
  }

  Future<void> _saveResumePositions() async {
    _resumeFlushTimer?.cancel();
    _resumeFlushTimer = null;
    _resumeDirty = false;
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
    final historyRaw = prefs.getString(_watchHistoryPrefKey);
    if (historyRaw != null && historyRaw.isNotEmpty) {
      try {
        final decodedHistory = jsonDecode(historyRaw);
        if (decodedHistory is Map) {
          for (final entry in decodedHistory.entries) {
            final ts = entry.value;
            if (ts is num && ts > 0) {
              _watchHistory[entry.key.toString()] = ts.toInt();
            }
          }
        }
      } catch (_) {}
    }
    _loadSeriesOverrides(prefs);
    await loadSeriesSpeeds();
    await loadSeriesIntroMarkers();
    await loadSeriesSubtitlePrefs();
    _invalidateLastInProgressCache();
    pruneMissingResumeEntries();
  }

  /// Derives a normalized lowercase series key for episodic non-private videos.
  String? seriesKeyForVideo(String filePath) {
    if (filePath.trim().isEmpty || isPrivatePath(filePath)) return null;
    final folder = p.basename(p.dirname(filePath));
    final info = VideoFileInfo(
      id: stablePathId(filePath),
      filePath: filePath,
      fileName: p.basename(filePath),
      folder: folder,
      fileSize: 0,
    );
    final parsed = VideoTitleParser.parse(
      info,
      seriesOverride: _seriesOverrides[filePath],
    );
    if (parsed.category != VideoCategory.series) return null;
    final key = parsed.seriesKey?.trim().toLowerCase();
    return (key == null || key.isEmpty) ? null : key;
  }

  double? preferredSpeedForVideo(String filePath) {
    final key = seriesKeyForVideo(filePath);
    if (key == null) return null;
    return _seriesSpeeds[key];
  }

  Future<void> setPreferredSpeedForVideo(String filePath, double speed) async {
    final key = seriesKeyForVideo(filePath);
    if (key == null) return;
    final clamped = speed.clamp(0.25, 4.0).toDouble();
    if ((clamped - 1.0).abs() < 0.01) {
      _seriesSpeeds.remove(key);
    } else {
      _seriesSpeeds[key] = double.parse(clamped.toStringAsFixed(2));
    }
    await _saveSeriesSpeeds();
  }

  Future<void> loadSeriesSpeeds() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(seriesSpeedsPrefKey);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        for (final entry in decoded.entries) {
          final v = entry.value;
          if (v is num && v >= 0.25 && v <= 4.0) {
            _seriesSpeeds[entry.key.toString()] = v.toDouble();
          }
        }
      }
    } catch (_) {}
  }

  Future<void> _saveSeriesSpeeds() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(seriesSpeedsPrefKey, jsonEncode(_seriesSpeeds));
    } catch (_) {}
  }

  /// Returns saved intro end offset in milliseconds for episodic series (`VD3`).
  int? introSkipMsForVideo(String filePath) {
    final key = seriesKeyForVideo(filePath);
    if (key == null) return null;
    return _seriesIntroMs[key];
  }

  /// Persists or clears (when [introEndMs] <= 0) per-series intro skip markers.
  Future<void> setIntroSkipMsForVideo(String filePath, int introEndMs) async {
    final key = seriesKeyForVideo(filePath);
    if (key == null) return;
    if (introEndMs <= 0) {
      _seriesIntroMs.remove(key);
    } else {
      _seriesIntroMs[key] = introEndMs.clamp(0, 600000).toInt();
    }
    await _saveSeriesIntroMarkers();
  }

  Future<void> loadSeriesIntroMarkers() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(seriesIntroMsPrefKey);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        for (final entry in decoded.entries) {
          final v = entry.value;
          if (v is num && v > 0 && v <= 600000) {
            _seriesIntroMs[entry.key.toString()] = v.toInt();
          }
        }
      }
    } catch (_) {}
  }

  Future<void> _saveSeriesIntroMarkers() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(seriesIntroMsPrefKey, jsonEncode(_seriesIntroMs));
    } catch (_) {}
  }

  /// Returns per-series subtitle enabled preference (`VD3`), or null if unset/excluded.
  bool? preferredSubtitlesForVideo(String filePath) {
    final key = seriesKeyForVideo(filePath);
    if (key == null) return null;
    return _seriesSubPrefs[key];
  }

  Future<void> setPreferredSubtitlesForVideo(
    String filePath,
    bool enabled,
  ) async {
    final key = seriesKeyForVideo(filePath);
    if (key == null) return;
    _seriesSubPrefs[key] = enabled;
    await _saveSeriesSubtitlePrefs();
  }

  Future<void> loadSeriesSubtitlePrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(seriesSubPrefKey);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        for (final entry in decoded.entries) {
          if (entry.value is bool) {
            _seriesSubPrefs[entry.key.toString()] = entry.value as bool;
          }
        }
      }
    } catch (_) {}
  }

  Future<void> _saveSeriesSubtitlePrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(seriesSubPrefKey, jsonEncode(_seriesSubPrefs));
    } catch (_) {}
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

  static const List<String> _subtitleSidecarExts = [
    '.srt',
    '.vtt',
    '.ass',
    '.ssa',
    '.sub',
  ];

  String defaultMoviesDirectory() {
    if (Platform.isAndroid) {
      return '/storage/emulated/0/Movies';
    }
    final home = PlatformPaths.home();
    if (home.isNotEmpty) {
      return p.join(home, 'Movies');
    }
    return p.join(Directory.current.path, 'Movies');
  }

  List<VideoMovePlanItem> buildOrganizeMoviesPlan({
    String? targetMoviesDir,
    bool groupSeriesInSubfolders = true,
  }) {
    final targetRoot = targetMoviesDir ?? defaultMoviesDirectory();
    final reserved = <String>{};
    final plan = <VideoMovePlanItem>[];

    for (final v in _allVideos) {
      if (FileExclusionFilter.isPrivateManagedPath(v.filePath) ||
          FileExclusionFilter.shouldExclude(v.filePath)) {
        continue;
      }
      final dur = videoDuration(v.filePath);
      final parsed = VideoTitleParser.parse(
        v,
        durationMs: dur > 0 ? dur : null,
        categoryOverride: _categoryOverrides[v.filePath],
      );
      if (parsed.category != VideoCategory.movie &&
          parsed.category != VideoCategory.series) {
        continue;
      }

      final destDir = (parsed.category == VideoCategory.series &&
              groupSeriesInSubfolders &&
              parsed.seriesDisplayName != null)
          ? p.join(
              targetRoot,
              VideoTitleParser.sanitizeFolderSegment(parsed.seriesDisplayName!),
            )
          : targetRoot;

      if (p.normalize(p.dirname(v.filePath)).toLowerCase() ==
          p.normalize(destDir).toLowerCase()) {
        continue;
      }

      final item = _buildPlanItem(
        video: v,
        parsed: parsed,
        destDir: destDir,
        reservedPaths: reserved,
      );
      plan.add(item);
    }

    return plan;
  }

  List<VideoMovePlanItem> buildMoveVideosPlan(
    List<VideoFileInfo> videos,
    String destinationDir,
  ) {
    final reserved = <String>{};
    final plan = <VideoMovePlanItem>[];
    final targetNorm = p.normalize(destinationDir).toLowerCase();

    for (final v in videos) {
      if (FileExclusionFilter.isPrivateManagedPath(v.filePath) ||
          FileExclusionFilter.shouldExclude(v.filePath)) {
        continue;
      }
      if (p.normalize(p.dirname(v.filePath)).toLowerCase() == targetNorm) {
        continue;
      }
      final dur = videoDuration(v.filePath);
      final parsed = VideoTitleParser.parse(
        v,
        durationMs: dur > 0 ? dur : null,
        categoryOverride: _categoryOverrides[v.filePath],
      );
      plan.add(
        _buildPlanItem(
          video: v,
          parsed: parsed,
          destDir: destinationDir,
          reservedPaths: reserved,
        ),
      );
    }
    return plan;
  }

  VideoMovePlanItem _buildPlanItem({
    required VideoFileInfo video,
    required ParsedVideoTitle parsed,
    required String destDir,
    required Set<String> reservedPaths,
  }) {
    final destPath = _uniqueDestinationPath(
      destDir,
      p.basename(video.filePath),
      reservedPaths,
    );
    reservedPaths.add(destPath.toLowerCase());

    final srcDir = p.dirname(video.filePath);
    final srcBase = p.basenameWithoutExtension(video.filePath);
    final dstBase = p.basenameWithoutExtension(destPath);
    final sidecars = <({String source, String destination})>[];

    for (final ext in _subtitleSidecarExts) {
      for (final suffix in [ext, ext.toUpperCase()]) {
        final cand = p.join(srcDir, '$srcBase$suffix');
        if (File(cand).existsSync()) {
          final dstSidecar = p.join(destDir, '$dstBase$suffix');
          sidecars.add((source: cand, destination: dstSidecar));
          break;
        }
      }
    }

    return VideoMovePlanItem(
      sourcePath: video.filePath,
      destinationPath: destPath,
      sidecarMoves: sidecars,
      displayTitle: parsed.displayTitle,
      category: parsed.category,
      video: video,
    );
  }

  String _uniqueDestinationPath(
    String destDir,
    String fileName,
    Set<String> reservedLower,
  ) {
    final ext = p.extension(fileName);
    final base = p.basenameWithoutExtension(fileName);
    var candidate = p.join(destDir, fileName);
    var counter = 1;
    while (reservedLower.contains(candidate.toLowerCase()) ||
        File(candidate).existsSync()) {
      candidate = p.join(destDir, '$base ($counter)$ext');
      counter++;
    }
    return candidate;
  }

  Future<void> _safeMoveFile(String sourcePath, String destinationPath) async {
    final srcFile = File(sourcePath);
    try {
      await srcFile.rename(destinationPath);
      return;
    } on FileSystemException {
      final srcLength = await srcFile.length();
      final copied = await srcFile.copy(destinationPath);
      final dstLength = await copied.length();
      if (dstLength != srcLength) {
        try {
          if (await copied.exists()) await copied.delete();
        } catch (_) {}
        throw FileSystemException(
          'Size verification failed while moving file',
          destinationPath,
        );
      }
      await srcFile.delete();
    }
  }

  Future<VideoMoveResult> executeMovePlan(List<VideoMovePlanItem> plan) async {
    var moved = 0;
    var skipped = 0;
    var failed = 0;
    final errors = <String>[];
    final movedMap = <String, String>{};
    var resumeDirty = false;
    var favsDirty = false;
    var playlistsDirty = false;
    var historyDirty = false;

    for (final item in plan) {
      final srcFile = File(item.sourcePath);
      if (!srcFile.existsSync()) {
        skipped++;
        continue;
      }

      try {
        await Directory(p.dirname(item.destinationPath)).create(recursive: true);
        await _safeMoveFile(item.sourcePath, item.destinationPath);

        for (final sidecar in item.sidecarMoves) {
          if (File(sidecar.source).existsSync()) {
            try {
              await _safeMoveFile(sidecar.source, sidecar.destination);
            } catch (_) {}
          }
        }

        final oldPath = item.sourcePath;
        final newPath = item.destinationPath;
        final oldId = item.video.id;
        final newId = newPath.hashCode;

        if (_resumeData.containsKey(oldPath)) {
          _resumeData[newPath] = _resumeData.remove(oldPath)!;
          _invalidateLastInProgressCache();
          resumeDirty = true;
        }
        if (_watchHistory.containsKey(oldPath)) {
          _watchHistory[newPath] = _watchHistory.remove(oldPath)!;
          historyDirty = true;
        }
        if (_activeVideoPath == oldPath) {
          _activeVideoPath = newPath;
        }
        if (_recentlyAddedPathsRemove(oldPath)) {
          _knownModifiedByPath[newPath] = item.video.dateTime;
        }

        final favIdx = _favoriteIds.indexOf(oldId);
        if (favIdx >= 0) {
          _favoriteIds[favIdx] = newId;
          favsDirty = true;
        }

        for (final pl in _playlists) {
          final ids = pl['videoIds'];
          if (ids is List) {
            final idx = ids.indexOf(oldId);
            if (idx >= 0) {
              ids[idx] = newId;
              playlistsDirty = true;
            }
          }
        }

        MediaFreshnessTracker.instance.migratePath(oldPath, newPath);
        if (_mediaStoreDurations.containsKey(oldPath)) {
          _mediaStoreDurations[newPath] = _mediaStoreDurations.remove(oldPath)!;
        }
        var overrideDirty = false;
        if (_categoryOverrides.containsKey(oldPath)) {
          _categoryOverrides[newPath] = _categoryOverrides.remove(oldPath)!;
          overrideDirty = true;
        }
        var seriesOverrideDirty = false;
        if (_seriesOverrides.containsKey(oldPath)) {
          _seriesOverrides[newPath] = _seriesOverrides.remove(oldPath)!;
          seriesOverrideDirty = true;
        }

        final listIdx = _allVideos.indexWhere((v) => v.filePath == oldPath);
        final updatedFolder = p.basename(p.dirname(newPath));
        final updatedInfo = item.video.copyWith(
          id: newId,
          filePath: newPath,
          fileName: p.basename(newPath),
          folder: updatedFolder,
        );
        if (listIdx >= 0) {
          if (FileExclusionFilter.isPrivateManagedPath(newPath)) {
            _allVideos.removeAt(listIdx);
          } else {
            _allVideos[listIdx] = updatedInfo;
          }
        }
        if (overrideDirty) {
          unawaited(_saveCategoryOverrides());
        }
        if (seriesOverrideDirty) {
          unawaited(_saveSeriesOverrides());
        }

        movedMap[oldPath] = newPath;
        moved++;
      } catch (e) {
        failed++;
        errors.add('${p.basename(item.sourcePath)}: $e');
      }
    }

    if (moved > 0) {
      _organize();
      await _saveVideosToCache();
      if (resumeDirty) await _saveResumePositions();
      if (historyDirty) await _saveWatchHistory();
      if (favsDirty) await _saveFavorites();
      if (playlistsDirty) await _savePlaylists();
      await MediaFreshnessTracker.instance.flush();
      notifyListeners();
    }

    return VideoMoveResult(
      movedCount: moved,
      skippedCount: skipped,
      failedCount: failed,
      errors: errors,
      movedPathMap: movedMap,
    );
  }

  /// Renames a video file in place (same folder) and remaps every
  /// path-keyed record (resume, history, category/series overrides,
  /// favourites, playlists) so no library state is lost. Returns the
  /// [FileActionItemResult] from the underlying rename.
  Future<FileActionItemResult> renameVideoFile(
    String oldPath,
    String newName,
  ) async {
    final ext = p.extension(oldPath);
    var clean = newName
        .trim()
        .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), ' ')
        .replaceAll(RegExp(r'\s{2,}'), ' ')
        .trim();
    clean = clean.replaceAll(RegExp(r'[.\s]+$'), '');
    if (clean.isEmpty) {
      return FileActionItemResult(
        sourcePath: oldPath,
        success: false,
        error: 'Enter a valid file name.',
      );
    }
    if (!clean.toLowerCase().endsWith(ext.toLowerCase())) {
      clean = '$clean$ext';
    }
    final res = await FileActionService.renameItem(oldPath, clean);
    if (!res.success || res.destinationPath == null) return res;
    final newPath = res.destinationPath!;
    if (newPath == oldPath) return res;

    final listIdx = _allVideos.indexWhere((v) => v.filePath == oldPath);
    final oldId = listIdx >= 0 ? _allVideos[listIdx].id : oldPath.hashCode;
    final newId = stablePathId(newPath);

    if (_resumeData.containsKey(oldPath)) {
      _resumeData[newPath] = _resumeData.remove(oldPath)!;
      _invalidateLastInProgressCache();
      unawaited(_saveResumePositions());
    }
    if (_watchHistory.containsKey(oldPath)) {
      _watchHistory[newPath] = _watchHistory.remove(oldPath)!;
      unawaited(_saveWatchHistory());
    }
    if (_activeVideoPath == oldPath) _activeVideoPath = newPath;
    if (_recentlyAddedPathsRemove(oldPath)) {
      final info = listIdx >= 0 ? _allVideos[listIdx] : null;
      _knownModifiedByPath[newPath] = info?.dateTime;
    }
    final favIdx = _favoriteIds.indexOf(oldId);
    if (favIdx >= 0) {
      _favoriteIds[favIdx] = newId;
      unawaited(_saveFavorites());
    }
    var playlistsDirty = false;
    for (final pl in _playlists) {
      final ids = pl['videoIds'];
      if (ids is List) {
        final idx = ids.indexOf(oldId);
        if (idx >= 0) {
          ids[idx] = newId;
          playlistsDirty = true;
        }
      }
    }
    if (playlistsDirty) unawaited(_savePlaylists());
    MediaFreshnessTracker.instance.migratePath(oldPath, newPath);
    if (_mediaStoreDurations.containsKey(oldPath)) {
      _mediaStoreDurations[newPath] = _mediaStoreDurations.remove(oldPath)!;
    }
    var overridesDirty = false;
    if (_categoryOverrides.containsKey(oldPath)) {
      _categoryOverrides[newPath] = _categoryOverrides.remove(oldPath)!;
      overridesDirty = true;
    }
    if (_seriesOverrides.containsKey(oldPath)) {
      _seriesOverrides[newPath] = _seriesOverrides.remove(oldPath)!;
      overridesDirty = true;
    }
    if (overridesDirty) {
      unawaited(_saveCategoryOverrides());
      unawaited(_saveSeriesOverrides());
    }
    if (listIdx >= 0) {
      _allVideos[listIdx] = _allVideos[listIdx].copyWith(
        id: newId,
        filePath: newPath,
        fileName: p.basename(newPath),
        folder: p.basename(p.dirname(newPath)),
      );
    }
    _organize();
    unawaited(_saveVideosToCache());
    notifyListeners();
    return res;
  }

  bool _recentlyAddedPathsRemove(String path) {
    return _knownModifiedByPath.remove(path) != null;
  }

  /// Drops all public-library records for videos moved into the Private Vault.
  /// Those files now live in the app-private Vault and must not remain in
  /// video lists, folders, resume history, favourites or playlists.
  Future<void> detachMovedToVault(List<String> oldPaths) async {
    if (oldPaths.isEmpty) return;
    final paths = oldPaths.toSet();
    final removedIds = <int>{};
    var changed = false;
    final kept = <VideoFileInfo>[];
    for (final video in _allVideos) {
      if (paths.contains(video.filePath)) {
        removedIds.add(video.id);
        changed = true;
      } else {
        kept.add(video);
      }
    }
    if (changed) {
      _allVideos = kept;
    }
    for (final path in paths) {
      if (_resumeData.remove(path) != null) changed = true;
      if (_watchHistory.remove(path) != null) changed = true;
      if (_categoryOverrides.remove(path) != null) changed = true;
      if (_seriesOverrides.remove(path) != null) changed = true;
      if (_mediaStoreDurations.remove(path) != null) changed = true;
      if (_knownModifiedByPath.remove(path) != null) changed = true;
    }
    if (removedIds.isNotEmpty) {
      _favoriteIds.removeWhere(removedIds.contains);
      for (final playlist in _playlists) {
        final ids = playlist['videoIds'];
        if (ids is List) ids.removeWhere(removedIds.contains);
      }
    }
    if (_activeVideoPath != null && paths.contains(_activeVideoPath)) {
      stopActiveVideo(deferNotify: true);
    }
    if (!changed) return;
    _organize();
    notifyListeners();
    await _saveVideosToCache();
    await _saveResumePositions();
    await _saveWatchHistory();
    await _saveCategoryOverrides();
    await _saveSeriesOverrides();
    await _saveFavorites();
    await _savePlaylists();
    await MediaFreshnessTracker.instance.flush();
  }

  /// Moves explicit/private videos (and subtitle sidecars) out of public shared
  /// storage into Makaw's `.nomedia` app-private directory so Gallery/Photos
  /// hide them immediately while preserving metadata links until Vault lock.
  Future<VideoMoveResult> moveVideosToPrivateStorage(
    List<VideoFileInfo> videos, {
    Directory? privateDirOverride,
  }) async {
    Directory targetDir;
    if (privateDirOverride != null) {
      targetDir = privateDirOverride;
    } else {
      final support = await getApplicationSupportDirectory();
      targetDir = Directory(p.join(support.path, '.makaw_private_downloads'));
    }
    if (!targetDir.existsSync()) {
      targetDir.createSync(recursive: true);
    }
    final nomedia = File(p.join(targetDir.path, '.nomedia'));
    if (!nomedia.existsSync()) {
      try {
        await nomedia.writeAsString('', flush: true);
      } catch (_) {}
    }
    final plan = buildMoveVideosPlan(videos, targetDir.path);
    return executeMovePlan(plan);
  }
}

class VideoMovePlanItem {
  final String sourcePath;
  final String destinationPath;
  final List<({String source, String destination})> sidecarMoves;
  final String displayTitle;
  final VideoCategory category;
  final VideoFileInfo video;

  const VideoMovePlanItem({
    required this.sourcePath,
    required this.destinationPath,
    required this.sidecarMoves,
    required this.displayTitle,
    required this.category,
    required this.video,
  });
}

class VideoMoveResult {
  final int movedCount;
  final int skippedCount;
  final int failedCount;
  final List<String> errors;
  final Map<String, String> movedPathMap;

  const VideoMoveResult({
    required this.movedCount,
    required this.skippedCount,
    required this.failedCount,
    required this.errors,
    required this.movedPathMap,
  });
}
