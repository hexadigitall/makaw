import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../core/platform/file_exclusion_filter.dart';
import '../domain/entities/video_file_info.dart';
import 'video_library_organizer.dart';
import 'video_series_continuity.dart';

/// Category of an item tracked in Media -> Video -> Watchlist (`VD1`/`VD2`).
enum WatchlistItemKind {
  series('Series'),
  movie('Movie'),
  anthology('Anthology');

  final String label;
  const WatchlistItemKind(this.label);

  static WatchlistItemKind fromString(String? raw) {
    for (final k in WatchlistItemKind.values) {
      if (k.name == raw) return k;
    }
    return WatchlistItemKind.series;
  }
}

/// Decision returned by [WatchlistGuardrails.evaluateDownloadEligibility].
class GuardrailDecision {
  final bool allowed;
  final String reason;

  const GuardrailDecision({
    required this.allowed,
    required this.reason,
  });
}

/// Configurable safety, bandwidth, and storage guardrails for automated
/// watchlist intake & rolling offline episode buffers (`VD2`).
class WatchlistGuardrails {
  final bool wifiOnly;
  final bool chargingOnly;
  final int minFreeStorageMb;
  final String maxResolution;
  final int keepNextUnwatched;
  final bool autoArchiveWatchedToTrash;

  const WatchlistGuardrails({
    this.wifiOnly = true,
    this.chargingOnly = false,
    this.minFreeStorageMb = 1024,
    this.maxResolution = '1080p',
    this.keepNextUnwatched = 3,
    this.autoArchiveWatchedToTrash = false,
  });

  static const List<String> resolutionOptions = ['480p', '720p', '1080p', '2160p'];

  WatchlistGuardrails copyWith({
    bool? wifiOnly,
    bool? chargingOnly,
    int? minFreeStorageMb,
    String? maxResolution,
    int? keepNextUnwatched,
    bool? autoArchiveWatchedToTrash,
  }) {
    return WatchlistGuardrails(
      wifiOnly: wifiOnly ?? this.wifiOnly,
      chargingOnly: chargingOnly ?? this.chargingOnly,
      minFreeStorageMb: (minFreeStorageMb ?? this.minFreeStorageMb).clamp(256, 65536),
      maxResolution: resolutionOptions.contains(maxResolution)
          ? maxResolution!
          : this.maxResolution,
      keepNextUnwatched: (keepNextUnwatched ?? this.keepNextUnwatched).clamp(1, 10),
      autoArchiveWatchedToTrash:
          autoArchiveWatchedToTrash ?? this.autoArchiveWatchedToTrash,
    );
  }

  /// Evaluates whether a watchlist item is eligible for download under active
  /// privacy, network, power, storage-floor, and rolling buffer guardrails.
  GuardrailDecision evaluateDownloadEligibility({
    required bool onWifi,
    required bool isCharging,
    required int freeStorageMb,
    required int currentUnwatchedBuffered,
    required bool isPrivatePath,
  }) {
    if (isPrivatePath) {
      return const GuardrailDecision(
        allowed: false,
        reason: 'Private/Vault items are excluded from automated watchlist rules',
      );
    }
    if (wifiOnly && !onWifi) {
      return const GuardrailDecision(
        allowed: false,
        reason: 'Paused: Wi-Fi-only guardrail active',
      );
    }
    if (chargingOnly && !isCharging) {
      return const GuardrailDecision(
        allowed: false,
        reason: 'Paused: waiting for charger',
      );
    }
    if (freeStorageMb < minFreeStorageMb) {
      return GuardrailDecision(
        allowed: false,
        reason: 'Paused: free storage below $minFreeStorageMb MB floor',
      );
    }
    if (currentUnwatchedBuffered >= keepNextUnwatched) {
      return GuardrailDecision(
        allowed: false,
        reason:
            'Buffer full: $currentUnwatchedBuffered/$keepNextUnwatched unwatched episodes ready',
      );
    }
    return const GuardrailDecision(
      allowed: true,
      reason: 'Eligible under active guardrails',
    );
  }

  Map<String, dynamic> toJson() => {
        'wifiOnly': wifiOnly,
        'chargingOnly': chargingOnly,
        'minFreeStorageMb': minFreeStorageMb,
        'maxResolution': maxResolution,
        'keepNextUnwatched': keepNextUnwatched,
        'autoArchiveWatchedToTrash': autoArchiveWatchedToTrash,
      };

  factory WatchlistGuardrails.fromJson(Map<String, dynamic> json) {
    return const WatchlistGuardrails().copyWith(
      wifiOnly: json['wifiOnly'] as bool?,
      chargingOnly: json['chargingOnly'] as bool?,
      minFreeStorageMb: (json['minFreeStorageMb'] as num?)?.toInt(),
      maxResolution: json['maxResolution'] as String?,
      keepNextUnwatched: (json['keepNextUnwatched'] as num?)?.toInt(),
      autoArchiveWatchedToTrash: json['autoArchiveWatchedToTrash'] as bool?,
    );
  }
}

/// One user-tracked series, upcoming movie, or anthology release (`VD1`/`VD2`).
class WatchlistEntry {
  final String id;
  final String title;
  final WatchlistItemKind kind;
  final String? nextExpectedEpisode;
  final String? sourceHint;
  final int addedAtMs;
  final bool notifyOnNext;

  const WatchlistEntry({
    required this.id,
    required this.title,
    required this.kind,
    this.nextExpectedEpisode,
    this.sourceHint,
    required this.addedAtMs,
    this.notifyOnNext = true,
  });

  WatchlistEntry copyWith({
    String? title,
    WatchlistItemKind? kind,
    String? nextExpectedEpisode,
    String? sourceHint,
    bool? notifyOnNext,
  }) {
    return WatchlistEntry(
      id: id,
      title: title ?? this.title,
      kind: kind ?? this.kind,
      nextExpectedEpisode: nextExpectedEpisode ?? this.nextExpectedEpisode,
      sourceHint: sourceHint ?? this.sourceHint,
      addedAtMs: addedAtMs,
      notifyOnNext: notifyOnNext ?? this.notifyOnNext,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'kind': kind.name,
        'nextExpectedEpisode': nextExpectedEpisode,
        'sourceHint': sourceHint,
        'addedAtMs': addedAtMs,
        'notifyOnNext': notifyOnNext,
      };

  factory WatchlistEntry.fromJson(Map<String, dynamic> json) {
    return WatchlistEntry(
      id: json['id'] as String? ?? '',
      title: json['title'] as String? ?? '',
      kind: WatchlistItemKind.fromString(json['kind'] as String?),
      nextExpectedEpisode: json['nextExpectedEpisode'] as String?,
      sourceHint: json['sourceHint'] as String?,
      addedAtMs: (json['addedAtMs'] as num?)?.toInt() ?? 0,
      notifyOnNext: json['notifyOnNext'] as bool? ?? true,
    );
  }
}

/// Pure-Dart on-device taste, continuity, and missing-episode snapshot (`VD1`).
/// Strictly excludes `Private` / `VR1` vault paths and OS metadata.
class VideoTasteProfile {
  final List<VideoSeriesSummary> activeSeries;
  final List<({String seriesName, String episodeCode})> missingEpisodes;
  final List<VideoCollectionSummary> collections;
  final int totalWatchedEpisodes;
  final int totalReclaimableWatchedBytes;

  const VideoTasteProfile({
    required this.activeSeries,
    required this.missingEpisodes,
    required this.collections,
    required this.totalWatchedEpisodes,
    required this.totalReclaimableWatchedBytes,
  });

  static VideoTasteProfile build(
    List<VideoFileInfo> videos, {
    bool Function(String path)? isCompleted,
    bool Function(String path)? hasResume,
    int Function(String path)? resumePositionMs,
    Set<String> favoritePaths = const {},
  }) {
    final safeVideos = <VideoFileInfo>[];
    for (final v in videos) {
      if (FileExclusionFilter.shouldExclude(v.filePath) ||
          FileExclusionFilter.isPrivateManagedPath(v.filePath) ||
          FileExclusionFilter.isTrashManagedPath(v.filePath)) {
        continue;
      }
      final parsed = VideoTitleParser.parse(v);
      if (parsed.category == VideoCategory.privateVideo) {
        continue;
      }
      safeVideos.add(v);
    }

    final seriesList = VideoSeriesContinuityEngine.groupAllSeries(
      safeVideos,
      isCompleted: isCompleted,
      hasResume: hasResume,
      resumePositionMs: resumePositionMs,
    );

    final orderedSeries = List<VideoSeriesSummary>.from(seriesList)
      ..sort((a, b) {
        final aHasResume = a.upNext?.hasResume == true ? 0 : 1;
        final bHasResume = b.upNext?.hasResume == true ? 0 : 1;
        if (aHasResume != bHasResume) return aHasResume.compareTo(bHasResume);

        final aFav = a.seasons.any(
              (s) => s.episodes.any((e) => favoritePaths.contains(e.video.filePath)),
            )
            ? 0
            : 1;
        final bFav = b.seasons.any(
              (s) => s.episodes.any((e) => favoritePaths.contains(e.video.filePath)),
            )
            ? 0
            : 1;
        if (aFav != bFav) return aFav.compareTo(bFav);

        final aHasGaps = a.missingEpisodeCodes.isNotEmpty ? 0 : 1;
        final bHasGaps = b.missingEpisodeCodes.isNotEmpty ? 0 : 1;
        if (aHasGaps != bHasGaps) return aHasGaps.compareTo(bHasGaps);

        final byTotal = b.totalEpisodes.compareTo(a.totalEpisodes);
        if (byTotal != 0) return byTotal;
        return a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase());
      });

    final missing = <({String seriesName, String episodeCode})>[];
    var watchedEps = 0;
    var reclaimableBytes = 0;
    for (final s in orderedSeries) {
      watchedEps += s.watchedCount;
      reclaimableBytes += s.watchedBytes;
      for (final code in s.missingEpisodeCodes) {
        missing.add((seriesName: s.displayName, episodeCode: code));
      }
    }

    final collections = VideoSeriesContinuityEngine.detectCollections(safeVideos);

    return VideoTasteProfile(
      activeSeries: List.unmodifiable(orderedSeries),
      missingEpisodes: List.unmodifiable(missing),
      collections: List.unmodifiable(collections),
      totalWatchedEpisodes: watchedEps,
      totalReclaimableWatchedBytes: reclaimableBytes,
    );
  }
}

/// Persisted watchlist entries and smart download guardrails (`VD1`/`VD2`).
class VideoWatchlistService extends ChangeNotifier {
  static final VideoWatchlistService instance = VideoWatchlistService();

  static const String _entriesKey = 'video_watchlist_v1';
  static const String _guardrailsKey = 'video_watchlist_guardrails_v1';

  final List<WatchlistEntry> _entries = [];
  WatchlistGuardrails _guardrails = const WatchlistGuardrails();
  int _idSeed = 0;

  List<WatchlistEntry> get entries => List.unmodifiable(_entries);
  WatchlistGuardrails get guardrails => _guardrails;

  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final rawEntries = prefs.getString(_entriesKey);
      _entries.clear();
      if (rawEntries != null && rawEntries.isNotEmpty) {
        final decoded = jsonDecode(rawEntries) as List<dynamic>;
        for (final item in decoded) {
          if (item is Map) {
            final parsed = WatchlistEntry.fromJson(
              Map<String, dynamic>.from(item),
            );
            if (parsed.title.trim().isNotEmpty) {
              _entries.add(parsed);
            }
          }
        }
      }

      final rawGuard = prefs.getString(_guardrailsKey);
      if (rawGuard != null && rawGuard.isNotEmpty) {
        final decoded = jsonDecode(rawGuard) as Map<String, dynamic>;
        _guardrails = WatchlistGuardrails.fromJson(decoded);
      } else {
        _guardrails = const WatchlistGuardrails();
      }
      notifyListeners();
    } catch (_) {}
  }

  Future<void> _saveEntries() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _entriesKey,
        jsonEncode(_entries.map((e) => e.toJson()).toList()),
      );
    } catch (_) {}
  }

  Future<void> _saveGuardrails() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_guardrailsKey, jsonEncode(_guardrails.toJson()));
    } catch (_) {}
  }

  bool containsTitle(String title) {
    final norm = title.trim().toLowerCase();
    return _entries.any((e) => e.title.trim().toLowerCase() == norm);
  }

  Future<WatchlistEntry?> addEntry({
    required String title,
    WatchlistItemKind kind = WatchlistItemKind.series,
    String? nextExpectedEpisode,
    String? sourceHint,
  }) async {
    final trimmed = title.trim();
    if (trimmed.isEmpty) return null;

    final cleanNext = nextExpectedEpisode?.trim();
    final normTitle = trimmed.toLowerCase();
    final existingIdx = _entries.indexWhere(
      (e) => e.title.trim().toLowerCase() == normTitle && e.kind == kind,
    );

    if (existingIdx >= 0) {
      final updated = _entries[existingIdx].copyWith(
        nextExpectedEpisode: (cleanNext != null && cleanNext.isNotEmpty)
            ? cleanNext
            : _entries[existingIdx].nextExpectedEpisode,
        sourceHint: (sourceHint != null && sourceHint.trim().isNotEmpty)
            ? sourceHint.trim()
            : _entries[existingIdx].sourceHint,
      );
      _entries[existingIdx] = updated;
      await _saveEntries();
      notifyListeners();
      return updated;
    }

    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final entry = WatchlistEntry(
      id: 'wl_${nowMs}_${_idSeed++}',
      title: trimmed,
      kind: kind,
      nextExpectedEpisode:
          (cleanNext != null && cleanNext.isNotEmpty) ? cleanNext : null,
      sourceHint:
          (sourceHint != null && sourceHint.trim().isNotEmpty) ? sourceHint.trim() : null,
      addedAtMs: nowMs,
    );
    _entries.insert(0, entry);
    await _saveEntries();
    notifyListeners();
    return entry;
  }

  Future<void> removeEntry(String id) async {
    final before = _entries.length;
    _entries.removeWhere((e) => e.id == id);
    if (_entries.length != before) {
      await _saveEntries();
      notifyListeners();
    }
  }

  Future<void> updateGuardrails(WatchlistGuardrails next) async {
    _guardrails = next;
    await _saveGuardrails();
    notifyListeners();
  }
}
