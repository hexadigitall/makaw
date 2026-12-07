import 'dart:math' as math;

import '../../../../core/platform/file_exclusion_filter.dart';
import '../../../../core/utils/media_filename_heuristics.dart';
import '../domain/entities/video_file_info.dart';
import 'video_library_organizer.dart';

/// A single episode inside an organized series season with watch continuity.
class VideoEpisodeSlot {
  final VideoFileInfo video;
  final ParsedVideoTitle parsed;
  final int season;
  final int episode;
  final bool isCompleted;
  final bool hasResume;
  final int resumeMs;

  const VideoEpisodeSlot({
    required this.video,
    required this.parsed,
    required this.season,
    required this.episode,
    required this.isCompleted,
    required this.hasResume,
    required this.resumeMs,
  });

  String get episodeCode =>
      'S${season.toString().padLeft(2, '0')}E${episode.toString().padLeft(2, '0')}';
}

/// Summary of one season including detected missing episode numbers.
class VideoSeasonSummary {
  final int season;
  final List<VideoEpisodeSlot> episodes;
  final List<String> missingEpisodeCodes;

  const VideoSeasonSummary({
    required this.season,
    required this.episodes,
    this.missingEpisodeCodes = const [],
  });
}

/// Series-level continuity, gap detection, and storage cleanup summary (`VD0`).
class VideoSeriesSummary {
  final String seriesKey;
  final String displayName;
  final List<VideoSeasonSummary> seasons;
  final int totalEpisodes;
  final int watchedCount;
  final int totalBytes;
  final int watchedBytes;
  final List<VideoFileInfo> watchedFiles;
  final VideoEpisodeSlot? upNext;
  final List<String> missingEpisodeCodes;

  const VideoSeriesSummary({
    required this.seriesKey,
    required this.displayName,
    required this.seasons,
    required this.totalEpisodes,
    required this.watchedCount,
    required this.totalBytes,
    required this.watchedBytes,
    required this.watchedFiles,
    this.upNext,
    this.missingEpisodeCodes = const [],
  });

  int get highestSeason => seasons.isEmpty ? 1 : seasons.last.season;

  int get highestEpisodeInLatestSeason {
    if (seasons.isEmpty || seasons.last.episodes.isEmpty) return 0;
    return seasons.last.episodes.last.episode;
  }

  /// Next unowned episode code immediately following the latest local episode
  /// (e.g. owning `S01E10` yields `S01E11`, never the owned `S01E10` file).
  String get nextEpisodeToGet =>
      'S${highestSeason.toString().padLeft(2, '0')}E${(highestEpisodeInLatestSeason + 1).toString().padLeft(2, '0')}';

  Set<String> get ownedEpisodeCodes => {
        for (final s in seasons)
          for (final ep in s.episodes) ep.episodeCode.toUpperCase(),
      };

  String get acquisitionBadge {
    final parts = <String>[];
    if (upNext != null && upNext!.hasResume) {
      parts.add('Resume ${upNext!.episodeCode}');
    }
    if (missingEpisodeCodes.isNotEmpty) {
      parts.add(
        missingEpisodeCodes.length == 1
            ? 'Missing ${missingEpisodeCodes.first}'
            : 'Missing ${missingEpisodeCodes.length} (${missingEpisodeCodes.first}…)',
      );
    }
    if (totalEpisodes > 0) {
      parts.add('Next needed: $nextEpisodeToGet');
    }
    return parts.join(' · ');
  }

  String get statusBadge {
    final parts = <String>[];
    if (upNext != null) {
      parts.add('Up Next: ${upNext!.episodeCode}');
    } else if (totalEpisodes > 0 && watchedCount >= totalEpisodes) {
      parts.add('All watched (${VideoSeriesContinuityEngine.formatBytes(totalBytes)})');
    }
    if (missingEpisodeCodes.isNotEmpty) {
      final first = missingEpisodeCodes.first;
      parts.add(
        missingEpisodeCodes.length == 1
            ? 'Missing $first'
            : 'Missing ${missingEpisodeCodes.length} ($first…)',
      );
    }
    return parts.join(' · ');
  }
}

/// Franchise / anthology / multi-part movie collection summary (`VD0`).
class VideoCollectionSummary {
  final String collectionKey;
  final String displayName;
  final List<VideoFileInfo> movies;
  final int totalBytes;

  const VideoCollectionSummary({
    required this.collectionKey,
    required this.displayName,
    required this.movies,
    required this.totalBytes,
  });
}

/// Pure-Dart zero-network local library intelligence for `VD0`:
/// series/season/episode continuity, missing episode gaps, Up Next picking,
/// watched storage hygiene, and movie collection/franchise grouping.
class VideoSeriesContinuityEngine {
  VideoSeriesContinuityEngine._();

  static final RegExp _franchiseSuffixRegex = RegExp(
    r'\s*(?::\s*[^:]+|\bPart\s+(?:\d+|One|Two|Three|Four|Five|Six)|'
    r'\bVol(?:ume)?\.?\s*\d+|\bChapter\s+\d+|\b(?:II|III|IV|V|VI)\b|\s+[2-9])$',
    caseSensitive: false,
  );

  /// Summarizes one series' episodes, gaps, Up Next target, and reclaimable storage.
  static VideoSeriesSummary? summarizeSeries(
    List<VideoFileInfo> videos, {
    bool Function(String path)? isCompleted,
    bool Function(String path)? hasResume,
    int Function(String path)? resumePositionMs,
    int? Function(String path)? durationMsOf,
  }) {
    final slots = <VideoEpisodeSlot>[];
    String? seriesKey;
    String? displayName;
    var totalBytes = 0;
    var watchedBytes = 0;
    var watchedCount = 0;
    final watchedFiles = <VideoFileInfo>[];

    for (final v in videos) {
      if (_isExcludedVideo(v)) continue;
      final parsed = VideoTitleParser.parse(
        v,
        durationMs: durationMsOf?.call(v.filePath),
      );
      if (parsed.category == VideoCategory.privateVideo) continue;

      final sNum = parsed.season ?? 1;
      final eNum = parsed.episode;
      if (eNum == null) continue;

      seriesKey ??= parsed.seriesKey ?? v.folder.toLowerCase();
      displayName ??= parsed.seriesDisplayName ?? v.folder;

      final completed = isCompleted?.call(v.filePath) ?? false;
      final resuming = hasResume?.call(v.filePath) ?? false;
      final resumeMs = resumePositionMs?.call(v.filePath) ?? 0;

      totalBytes += v.fileSize;
      if (completed) {
        watchedCount++;
        watchedBytes += v.fileSize;
        watchedFiles.add(v);
      }

      slots.add(VideoEpisodeSlot(
        video: v,
        parsed: parsed,
        season: sNum,
        episode: eNum,
        isCompleted: completed,
        hasResume: resuming,
        resumeMs: resumeMs,
      ));
    }

    if (slots.isEmpty) return null;

    slots.sort((a, b) {
      final bySeason = a.season.compareTo(b.season);
      if (bySeason != 0) return bySeason;
      return a.episode.compareTo(b.episode);
    });

    final bySeason = <int, List<VideoEpisodeSlot>>{};
    for (final slot in slots) {
      bySeason.putIfAbsent(slot.season, () => []).add(slot);
    }

    final seasonSummaries = <VideoSeasonSummary>[];
    final allMissing = <String>[];

    final sortedSeasons = bySeason.keys.toList()..sort();
    for (final seasonNum in sortedSeasons) {
      final eps = bySeason[seasonNum]!;
      final present = {for (final e in eps) e.episode};
      final minEp = eps.first.episode;
      final maxEp = eps.last.episode;

      final gaps = <String>[];
      // Surface earlier missing episodes whenever a season doesn't start at E01.
      final startCheck = minEp > 1 ? 1 : minEp;
      for (var epNum = startCheck; epNum < maxEp; epNum++) {
        if (!present.contains(epNum)) {
          gaps.add(
            'S${seasonNum.toString().padLeft(2, '0')}E${epNum.toString().padLeft(2, '0')}',
          );
          if (gaps.length >= 10) break;
        }
      }

      allMissing.addAll(gaps);
      seasonSummaries.add(VideoSeasonSummary(
        season: seasonNum,
        episodes: List.unmodifiable(eps),
        missingEpisodeCodes: List.unmodifiable(gaps),
      ));
    }

    final upNext = _pickUpNext(slots);

    return VideoSeriesSummary(
      seriesKey: seriesKey!,
      displayName: displayName!,
      seasons: List.unmodifiable(seasonSummaries),
      totalEpisodes: slots.length,
      watchedCount: watchedCount,
      totalBytes: totalBytes,
      watchedBytes: watchedBytes,
      watchedFiles: List.unmodifiable(watchedFiles),
      upNext: upNext,
      missingEpisodeCodes: List.unmodifiable(allMissing),
    );
  }

  /// Groups all non-private series episodes in [videos] by `seriesKey`.
  static List<VideoSeriesSummary> groupAllSeries(
    List<VideoFileInfo> videos, {
    bool Function(String path)? isCompleted,
    bool Function(String path)? hasResume,
    int Function(String path)? resumePositionMs,
    int? Function(String path)? durationMsOf,
  }) {
    final grouped = <String, List<VideoFileInfo>>{};
    for (final v in videos) {
      if (_isExcludedVideo(v)) continue;
      final parsed = VideoTitleParser.parse(
        v,
        durationMs: durationMsOf?.call(v.filePath),
      );
      if (parsed.category != VideoCategory.series) continue;
      final key = parsed.seriesKey;
      if (key == null || key.isEmpty) continue;
      grouped.putIfAbsent(key, () => []).add(v);
    }

    final out = <VideoSeriesSummary>[];
    for (final entries in grouped.values) {
      final summary = summarizeSeries(
        entries,
        isCompleted: isCompleted,
        hasResume: hasResume,
        resumePositionMs: resumePositionMs,
        durationMsOf: durationMsOf,
      );
      if (summary != null) out.add(summary);
    }
    out.sort((a, b) => a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase()));
    return out;
  }

  /// Detects movie franchises, trilogies, and anthologies sharing >= 2 entries.
  static List<VideoCollectionSummary> detectCollections(
    List<VideoFileInfo> videos, {
    int? Function(String path)? durationMsOf,
  }) {
    final buckets = <String, List<({VideoFileInfo video, int? year, String label})>>{};

    for (final v in videos) {
      if (_isExcludedVideo(v)) continue;
      final parsed = VideoTitleParser.parse(
        v,
        durationMs: durationMsOf?.call(v.filePath),
      );
      if (parsed.category != VideoCategory.movie &&
          parsed.category != VideoCategory.other) {
        continue;
      }
      if (parsed.category == VideoCategory.other &&
          v.fileSize < VideoTitleParser.movieMinSizeWithTagBytes) {
        continue;
      }

      final stem = _normalizeFranchiseBase(parsed.cleanTitle);
      if (stem.length < 4 || MediaFilenameHeuristics.isOpaqueOrGenericFilename(stem)) {
        continue;
      }
      final key = stem.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();
      if (key.length < 4) continue;
      buckets.putIfAbsent(key, () => []).add((video: v, year: parsed.year, label: stem));
    }

    final collections = <VideoCollectionSummary>[];
    for (final e in buckets.entries) {
      if (e.value.length < 2) continue;
      final sorted = List.of(e.value)
        ..sort((a, b) {
          final ay = a.year ?? 9999;
          final by = b.year ?? 9999;
          final yCmp = ay.compareTo(by);
          if (yCmp != 0) return yCmp;
          return a.video.fileName.compareTo(b.video.fileName);
        });
      final totalBytes = sorted.fold<int>(0, (sum, m) => sum + m.video.fileSize);
      collections.add(VideoCollectionSummary(
        collectionKey: e.key,
        displayName: sorted.first.label,
        movies: [for (final item in sorted) item.video],
        totalBytes: totalBytes,
      ));
    }
    collections.sort((a, b) => a.displayName.compareTo(b.displayName));
    return collections;
  }

  /// Picks the most recently active local series with an unwatched "Up Next"
  /// episode (`watchedCount > 0`), strictly excluding Private/adult items.
  static VideoSeriesSummary? pickMostRecentUpNextSeries(
    List<VideoFileInfo> videos, {
    required bool Function(String path) isCompleted,
    required bool Function(String path) hasResume,
    required int Function(String path) resumePositionMs,
    required int? Function(String path) resumeUpdatedAtMs,
    bool Function(String path)? isPrivatePath,
  }) {
    final safeVideos = videos.where((v) {
      if (_isExcludedVideo(v)) return false;
      if (isPrivatePath != null && isPrivatePath(v.filePath)) return false;
      return true;
    }).toList();
    if (safeVideos.isEmpty) return null;

    final seriesList = groupAllSeries(
      safeVideos,
      isCompleted: isCompleted,
      hasResume: hasResume,
      resumePositionMs: resumePositionMs,
    );

    VideoSeriesSummary? best;
    var bestTs = -1;
    for (final s in seriesList) {
      if (s.upNext == null || s.watchedCount <= 0) continue;
      var seriesTs = 0;
      for (final season in s.seasons) {
        for (final ep in season.episodes) {
          final ts = resumeUpdatedAtMs(ep.video.filePath) ?? 0;
          if (ts > seriesTs) seriesTs = ts;
        }
      }
      if (seriesTs > bestTs) {
        bestTs = seriesTs;
        best = s;
      }
    }
    return best;
  }

  static String formatBytes(int bytes) {
    if (bytes <= 0) return '0 B';
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(0)} KB';
    }
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }

  static VideoEpisodeSlot? _pickUpNext(List<VideoEpisodeSlot> sorted) {
    for (final ep in sorted) {
      if (ep.hasResume && !ep.isCompleted) return ep;
    }
    var lastCompletedIdx = -1;
    for (var i = 0; i < sorted.length; i++) {
      if (sorted[i].isCompleted) lastCompletedIdx = math.max(lastCompletedIdx, i);
    }
    for (var i = lastCompletedIdx + 1; i < sorted.length; i++) {
      if (!sorted[i].isCompleted) return sorted[i];
    }
    for (final ep in sorted) {
      if (!ep.isCompleted) return ep;
    }
    return null;
  }

  static bool _isExcludedVideo(VideoFileInfo v) {
    if (FileExclusionFilter.isPrivateManagedPath(v.filePath) ||
        FileExclusionFilter.shouldExclude(v.filePath)) {
      return true;
    }
    return v.folder.trim().toLowerCase() == 'private';
  }

  static String _normalizeFranchiseBase(String cleanTitle) {
    var base = cleanTitle.replaceAll(RegExp(r'[\s(\[\-–—:]+$'), '').trim();
    for (var i = 0; i < 2; i++) {
      final next = base
          .replaceFirst(_franchiseSuffixRegex, '')
          .replaceAll(RegExp(r'[\s(\[\-–—:]+$'), '')
          .trim();
      if (next.length >= 4 && next != base) {
        base = next;
      } else {
        break;
      }
    }
    return base;
  }
}
