import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../../core/platform/file_exclusion_filter.dart';

/// Unified stateful freshness tracker for `"NEW"` badges across Video, Music,
/// and Media Library.
///
/// Status-wise disqualifiers (immediate `false`):
///   1. Currently active / playing (`isCurrentlyActive == true`)
///   2. Has any watch/listen progress (`hasResumeOrProgress == true`)
///   3. Ever opened or played even once (`markOpened(path)` persisted at 0ms)
///
/// Duration-wise bounds (BOTH must hold simultaneously):
///   1. Arrival ceiling: `<= 48 hours` since effective arrival
///      (`downloadedAt` for explicit in-app downloads, otherwise
///       `min(clampedFileModifiedAt, firstDiscoveredAt)`).
///   2. Sighting ceiling: `<= 24 hours` after the item was first sighted on a
///      visible list/grid (`markSighted(path)`), strictly capped by the 48h
///      arrival ceiling.
class MediaFreshnessTracker {
  MediaFreshnessTracker({DateTime Function()? clock})
      : _clock = clock ?? DateTime.now;

  static final MediaFreshnessTracker instance = MediaFreshnessTracker();

  static const Duration maxArrivalAge = Duration(hours: 48);
  static const Duration maxSightedAge = Duration(hours: 24);
  static const String prefsKey = 'media_freshness_v1';

  DateTime Function() _clock;
  bool _loaded = false;
  bool _saveScheduled = false;
  Future<void>? _inFlightSave;
  bool _dirty = false;

  final Map<String, int> _openedAtMs = {};
  final Map<String, int> _firstDiscoveredAtMs = {};
  final Map<String, int> _firstSightedAtMs = {};
  final Map<String, int> _downloadedAtMs = {};
  final Map<String, DateTime?> _knownModified = {};

  bool _isExcluded(String path) {
    if (path.isEmpty) return true;
    return FileExclusionFilter.isPrivateManagedPath(path) ||
        FileExclusionFilter.shouldExclude(path);
  }

  /// Loads persisted freshness ledgers from [SharedPreferences].
  Future<void> load({bool forceReload = false}) async {
    if (_loaded && !forceReload) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(prefsKey);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return;
      _mergeIntMap(decoded['opened'], _openedAtMs);
      _mergeIntMap(decoded['discovered'], _firstDiscoveredAtMs);
      _mergeIntMap(decoded['sighted'], _firstSightedAtMs);
      _mergeIntMap(decoded['downloaded'], _downloadedAtMs);
    } catch (_) {}
  }

  void _mergeIntMap(Object? raw, Map<String, int> target) {
    if (raw is! Map) return;
    for (final entry in raw.entries) {
      final path = entry.key.toString();
      if (_isExcluded(path)) continue;
      final val = entry.value;
      if (val is num) {
        target.putIfAbsent(path, () => val.toInt());
      }
    }
  }

  /// Records catalog items discovered on scan/hydration so baseline discovery
  /// timestamps are anchored once and future `mtime` mutations cannot resurrect
  /// stale `"NEW"` badges.
  void recordCatalog(Map<String, DateTime?> modifiedByPath) {
    final nowMs = _clock().millisecondsSinceEpoch;
    var changed = false;
    for (final entry in modifiedByPath.entries) {
      final path = entry.key;
      if (_isExcluded(path)) continue;
      _knownModified[path] = entry.value;
      if (!_firstDiscoveredAtMs.containsKey(path)) {
        _firstDiscoveredAtMs[path] = nowMs;
        changed = true;
      }
    }
    if (changed) _scheduleSave();
  }

  /// Marks an explicit in-app public download as freshly arrived right now.
  void markDownloaded(String path) {
    if (_isExcluded(path)) return;
    final nowMs = _clock().millisecondsSinceEpoch;
    _downloadedAtMs[path] = nowMs;
    _firstDiscoveredAtMs[path] = nowMs;
    _openedAtMs.remove(path);
    _firstSightedAtMs.remove(path);
    _scheduleSave();
  }

  /// Marks a media file as opened/played at 0ms so `"NEW"` clears immediately.
  /// Returns `true` if the state transitioned from unopened to opened.
  bool markOpened(String path) {
    if (_isExcluded(path)) return false;
    final hadOpened = _openedAtMs.containsKey(path);
    final hadDownload = _downloadedAtMs.remove(path) != null;
    if (hadOpened && !hadDownload) return false;
    _openedAtMs[path] = _clock().millisecondsSinceEpoch;
    _scheduleSave();
    return true;
  }

  /// Lazily records the first timestamp a user sighted [path] in a list/grid.
  /// Intentionally O(1) and side-effect-free for already-sighted/opened paths
  /// so it is safe to call from `ListView.builder` / `GridView.builder`.
  void markSighted(String path) {
    if (_isExcluded(path)) return;
    if (_openedAtMs.containsKey(path) || _firstSightedAtMs.containsKey(path)) {
      return;
    }
    _firstSightedAtMs[path] = _clock().millisecondsSinceEpoch;
    _scheduleSave();
  }

  /// Evaluates whether [path] qualifies for the `"NEW"` badge under both
  /// status-wise and dual-bounded duration-wise rules.
  bool isNew(
    String path, {
    DateTime? fileModifiedAt,
    bool hasResumeOrProgress = false,
    bool isCurrentlyActive = false,
  }) {
    if (_isExcluded(path)) return false;
    if (isCurrentlyActive ||
        hasResumeOrProgress ||
        _openedAtMs.containsKey(path)) {
      return false;
    }

    final now = _clock();
    DateTime? mod = fileModifiedAt ?? _knownModified[path];
    if (mod != null && mod.isAfter(now)) {
      // Clamp clock-skewed future mtimes so they never stay NEW forever.
      mod = now;
    }

    final dlMs = _downloadedAtMs[path];
    final discMs = _firstDiscoveredAtMs[path];
    DateTime? effectiveArrival;
    if (dlMs != null) {
      effectiveArrival = DateTime.fromMillisecondsSinceEpoch(dlMs);
    } else if (mod != null && discMs != null) {
      final disc = DateTime.fromMillisecondsSinceEpoch(discMs);
      effectiveArrival = mod.isBefore(disc) ? mod : disc;
    } else if (mod != null) {
      effectiveArrival = mod;
    } else if (discMs != null) {
      effectiveArrival = DateTime.fromMillisecondsSinceEpoch(discMs);
    }

    if (effectiveArrival == null) return false;
    final arrivalAge = now.difference(effectiveArrival);
    if (arrivalAge > maxArrivalAge) return false;

    final sightedMs = _firstSightedAtMs[path];
    if (sightedMs != null) {
      final sightedAt = DateTime.fromMillisecondsSinceEpoch(sightedMs);
      if (now.difference(sightedAt) > maxSightedAge) {
        return false;
      }
    }

    return true;
  }

  /// Migrates freshness metadata when a user explicitly moves a file on disk.
  void migratePath(String oldPath, String newPath) {
    if (oldPath == newPath || oldPath.isEmpty || _isExcluded(newPath)) return;
    var changed = false;
    void moveInt(Map<String, int> map) {
      if (map.containsKey(oldPath)) {
        final val = map.remove(oldPath)!;
        map.putIfAbsent(newPath, () => val);
        changed = true;
      }
    }

    moveInt(_openedAtMs);
    moveInt(_firstDiscoveredAtMs);
    moveInt(_firstSightedAtMs);
    moveInt(_downloadedAtMs);
    if (_knownModified.containsKey(oldPath)) {
      _knownModified[newPath] = _knownModified.remove(oldPath);
    }
    if (changed) _scheduleSave();
  }

  void _scheduleSave() {
    _dirty = true;
    if (_saveScheduled) return;
    _saveScheduled = true;
    scheduleMicrotask(() {
      _saveScheduled = false;
      unawaited(_persistNow());
    });
  }

  Future<void> _persistNow() async {
    if (!_dirty) return;
    _dirty = false;
    final saveFuture = () async {
      try {
        final prefs = await SharedPreferences.getInstance();
        final payload = jsonEncode({
          'opened': _openedAtMs,
          'discovered': _firstDiscoveredAtMs,
          'sighted': _firstSightedAtMs,
          'downloaded': _downloadedAtMs,
        });
        await prefs.setString(prefsKey, payload);
      } catch (_) {}
    }();
    _inFlightSave = saveFuture;
    await saveFuture;
  }

  /// Flushes any pending coalesced write immediately.
  Future<void> flush() async {
    _saveScheduled = false;
    if (_dirty) {
      await _persistNow();
    } else if (_inFlightSave != null) {
      await _inFlightSave;
    }
  }

  @visibleForTesting
  void resetForTest({DateTime Function()? clock}) {
    _saveScheduled = false;
    _dirty = false;
    _loaded = false;
    _openedAtMs.clear();
    _firstDiscoveredAtMs.clear();
    _firstSightedAtMs.clear();
    _downloadedAtMs.clear();
    _knownModified.clear();
    if (clock != null) _clock = clock;
  }

  @visibleForTesting
  void setClockForTest(DateTime Function() clock) {
    _clock = clock;
  }
}
