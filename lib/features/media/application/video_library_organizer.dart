import '../../../../core/utils/media_filename_heuristics.dart';
import '../../../../core/utils/natural_sort.dart';
import '../domain/entities/video_file_info.dart';

enum VideoCategory { privateVideo, series, movie, other }

enum VideoFolderKind { movies, series, other, privateFolder, storageFolder }

class ParsedVideoTitle {
  final String rawFileName;
  final String cleanTitle;
  final int? year;
  final int? season;
  final int? episode;
  final String? seriesKey;
  final String? seriesDisplayName;
  final VideoCategory category;

  const ParsedVideoTitle({
    required this.rawFileName,
    required this.cleanTitle,
    this.year,
    this.season,
    this.episode,
    this.seriesKey,
    this.seriesDisplayName,
    required this.category,
  });

  String get displayTitle {
    if (category == VideoCategory.series &&
        seriesDisplayName != null &&
        season != null &&
        episode != null) {
      final s = season!.toString().padLeft(2, '0');
      final e = episode!.toString().padLeft(2, '0');
      return '$seriesDisplayName · S${s}E$e';
    }
    if (category == VideoCategory.movie && year != null) {
      return '$cleanTitle ($year)';
    }
    return cleanTitle.isNotEmpty ? cleanTitle : rawFileName;
  }
}

class VideoTitleParser {
  VideoTitleParser._();

  static const int movieSizeThresholdBytes = 250 * 1024 * 1024;
  static const int movieMinSizeWithTagBytes = 120 * 1024 * 1024;
  static const int movieDurationThresholdMs = 50 * 60 * 1000;
  static const int movieMinDurationMs = 45 * 60 * 1000;
  static const int movieTaggedDurationMs = 40 * 60 * 1000;

  // Telegram is intentionally omitted so full movies/series saved from Telegram
  // channels are classified purely by title & duration rather than penalized.
  static const Set<String> _socialOrCameraFolders = {
    'dcim',
    'camera',
    'whatsapp',
    'whatsapp video',
    'whatsapp animated gifs',
    'whatsapp business',
    'screenrecorder',
    'screen recordings',
    'screenshots',
    'tiktok',
    'instagram',
    'snapchat',
    'facebook',
    'likee',
    'sharechat',
    'recordings',
    'status',
    'statuses',
    'vllo',
    'capcut',
    'snaptube',
    'inshot',
  };

  static final RegExp _sEeRegex = RegExp(
    r'\bS(\d{1,2})[\s._-]*E(\d{1,3})\b',
    caseSensitive: false,
  );
  static final RegExp _xEpRegex = RegExp(
    r'\b(\d{1,2})x(\d{1,3})\b',
    caseSensitive: false,
  );
  static final RegExp _seasonEpRegex = RegExp(
    r'\bSeason[\s._-]*(\d{1,2})[\s._-]*(?:Episode|Ep)[\s._-]*(\d{1,3})\b',
    caseSensitive: false,
  );
  static final RegExp _epOnlyRegex = RegExp(
    r'\b(?:Episode|Ep)[\s._-]+(\d{1,3})\b',
    caseSensitive: false,
  );
  static final RegExp _yearRegex = RegExp(r'\b(19[5-9]\d|20[0-2]\d)\b');

  // Strong cinema release metadata only — generic resolution tokens (hd, sd, ts,
  // 720p, 1080p) do NOT by themselves promote a clip to Movies.
  static const String _strongMoviePattern =
      r'bluray|blu-ray|bdrip|brrip|web-dl|webdl|webrip|dvdrip|hdrip|camrip|'
      r'dual[\s._-]*audio|extended|unrated|repack|proper|'
      r'yify|yts|rarbg|naijaprey(?:\.tv|\.net)?|netnaija(?:\.com)?|'
      r'fzmovies(?:\.net)?|nkiri(?:\.com)?|awafim(?:\.tv)?|'
      r'tvshows4mobile(?:\.com)?|toxicwap|o2tvseries|sabishare|thenetnaija';

  static const String _allNoisePattern =
      '2160p|1080p|720p|480p|360p|4k|uhd|hdr10?|fhd|hdts|hdtv|hd|sd|ts|'
      'x264|x265|h264|h265|hevc|av1|aac|ac3|ddp5|10bit|subbed|dubbed|'
      '$_strongMoviePattern';

  static final RegExp _strongMovieTokenRegex = RegExp(
    '(?<![a-z0-9])(?:$_strongMoviePattern)(?![a-z0-9])',
    caseSensitive: false,
  );

  static final RegExp _movieTokenRegex = RegExp(
    '(?<![a-z0-9])(?:$_allNoisePattern)(?![a-z0-9])',
    caseSensitive: false,
  );

  static final RegExp _bracketedTagRegex = RegExp(r'[\(\[][^\)\]]*[\)\]]');
  static final RegExp _trailingHashRegex = RegExp(
    r'[\s._-]+[a-z0-9]{2,4}-[a-z0-9]{4,}$',
    caseSensitive: false,
  );

  static ParsedVideoTitle parse(
    VideoFileInfo video, {
    int? durationMs,
    VideoCategory? categoryOverride,
    String? seriesOverride,
  }) {
    final raw = video.fileName;
    final stem = MediaFilenameHeuristics.stripExtension(raw);

    final folderLower = video.folder.trim().toLowerCase();
    final pathSegments = video.filePath
        .toLowerCase()
        .split(RegExp(r'[/\\]+'))
        .where((s) => s.isNotEmpty)
        .toList();

    final isSocialOrCameraFolder =
        _socialOrCameraFolders.contains(folderLower) ||
        pathSegments.any(_socialOrCameraFolders.contains);

    final isCaptureOrSocial = MediaFilenameHeuristics.isCaptureOrSocialFilename(stem);
    final isOpaqueStem = MediaFilenameHeuristics.isOpaqueOrGenericFilename(stem);
    final isExplicit = MediaFilenameHeuristics.isExplicitFilename(
      stem,
      folder: video.folder,
    );

    // 1. Explicit / Private triage unless overridden
    if (categoryOverride == VideoCategory.privateVideo ||
        (categoryOverride == null && isExplicit)) {
      final cleaned = _cleanHumanTitle(stem, stripMovieTokens: false);
      return ParsedVideoTitle(
        rawFileName: raw,
        cleanTitle: cleaned.isNotEmpty ? cleaned : raw,
        category: VideoCategory.privateVideo,
      );
    }

    // Extract series metadata (if present) for series classification or override
    RegExpMatch? epMatch = _sEeRegex.firstMatch(stem);
    int? season;
    int? episode;
    if (epMatch != null) {
      season = int.tryParse(epMatch.group(1)!);
      episode = int.tryParse(epMatch.group(2)!);
    } else if ((epMatch = _xEpRegex.firstMatch(stem)) != null) {
      season = int.tryParse(epMatch!.group(1)!);
      episode = int.tryParse(epMatch.group(2)!);
    } else if ((epMatch = _seasonEpRegex.firstMatch(stem)) != null) {
      season = int.tryParse(epMatch!.group(1)!);
      episode = int.tryParse(epMatch.group(2)!);
    } else if ((epMatch = _epOnlyRegex.firstMatch(stem)) != null) {
      season = 1;
      episode = int.tryParse(epMatch!.group(1)!);
    }

    final normalizedSeriesOverride = seriesOverride?.trim() ?? '';
    final hasSeriesOverride = normalizedSeriesOverride.isNotEmpty &&
        (categoryOverride == null || categoryOverride == VideoCategory.series);
    if (categoryOverride == VideoCategory.series ||
        hasSeriesOverride ||
        (categoryOverride == null &&
            epMatch != null &&
            season != null &&
            episode != null &&
            !isCaptureOrSocial)) {
      final rawPrefix = epMatch != null ? stem.substring(0, epMatch.start) : stem;
      final cleanedSeries = _cleanHumanTitle(rawPrefix.isNotEmpty ? rawPrefix : stem);
      if (hasSeriesOverride ||
          categoryOverride == VideoCategory.series ||
          (cleanedSeries.isNotEmpty &&
              !MediaFilenameHeuristics.isOpaqueOrGenericFilename(cleanedSeries))) {
        final displaySeries = hasSeriesOverride
            ? normalizedSeriesOverride
            : (cleanedSeries.isNotEmpty ? cleanedSeries : 'Series');
        final key = displaySeries
            .toLowerCase()
            .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
            .trim();
        return ParsedVideoTitle(
          rawFileName: raw,
          cleanTitle: displaySeries,
          season: season,
          episode: episode,
          seriesKey: key.isNotEmpty ? key : 'series',
          seriesDisplayName: displaySeries,
          category: VideoCategory.series,
        );
      }
    }

    // 2. Movie candidate extraction & strict full-length gate
    final yearMatch = _yearRegex.firstMatch(stem);
    final year = yearMatch != null ? int.tryParse(yearMatch.group(1)!) : null;
    final tokenMatch = _movieTokenRegex.firstMatch(stem);
    final hasStrongMovieToken = _strongMovieTokenRegex.hasMatch(stem);

    int cutIndex = stem.length;
    if (yearMatch != null && yearMatch.start > 0) {
      cutIndex = yearMatch.start;
    }
    if (tokenMatch != null && tokenMatch.start > 0 && tokenMatch.start < cutIndex) {
      cutIndex = tokenMatch.start;
    }
    var movieTitle = _cleanHumanTitle(stem.substring(0, cutIndex));
    if (movieTitle.isEmpty) {
      movieTitle = _cleanHumanTitle(stem);
    }

    if (categoryOverride == VideoCategory.movie) {
      return ParsedVideoTitle(
        rawFileName: raw,
        cleanTitle: movieTitle.isNotEmpty ? movieTitle : stem,
        year: year,
        category: VideoCategory.movie,
      );
    }

    if (categoryOverride == VideoCategory.other) {
      final cleanedOther = _cleanHumanTitle(stem, stripMovieTokens: false);
      return ParsedVideoTitle(
        rawFileName: raw,
        cleanTitle: cleanedOther.isNotEmpty ? cleanedOther : raw,
        category: VideoCategory.other,
      );
    }

    // Strict automatic Movies gate: full-length feature films exclusively.
    final bool hasKnownDuration = durationMs != null && durationMs > 0;
    bool hardDisqualified = isCaptureOrSocial ||
        isOpaqueStem ||
        movieTitle.isEmpty ||
        MediaFilenameHeuristics.isOpaqueOrGenericFilename(movieTitle);

    if (hasKnownDuration && durationMs < movieTaggedDurationMs) {
      hardDisqualified = true;
    }
    if (!hasKnownDuration && video.fileSize < movieMinSizeWithTagBytes) {
      hardDisqualified = true;
    }
    if (isSocialOrCameraFolder &&
        !(hasKnownDuration && durationMs >= movieDurationThresholdMs)) {
      hardDisqualified = true;
    }

    bool qualifiesAsFeatureMovie = false;
    if (!hardDisqualified) {
      if (hasKnownDuration) {
        if (durationMs >= movieDurationThresholdMs) {
          qualifiesAsFeatureMovie = true;
        } else if (durationMs >= movieMinDurationMs &&
            (year != null || hasStrongMovieToken)) {
          qualifiesAsFeatureMovie = true;
        } else if (durationMs >= movieTaggedDurationMs &&
            year != null &&
            hasStrongMovieToken) {
          qualifiesAsFeatureMovie = true;
        }
      } else {
        // Fallback when MediaStore duration is unavailable (e.g. brand new download before scan):
        // require >= 250 MB or >= 120 MB with strong release metadata/year AND non-opaque title.
        if (video.fileSize >= movieSizeThresholdBytes &&
            (year != null || hasStrongMovieToken)) {
          qualifiesAsFeatureMovie = true;
        } else if (video.fileSize >= movieMinSizeWithTagBytes &&
            year != null &&
            hasStrongMovieToken) {
          qualifiesAsFeatureMovie = true;
        }
      }
    }

    if (qualifiesAsFeatureMovie) {
      return ParsedVideoTitle(
        rawFileName: raw,
        cleanTitle: movieTitle,
        year: year,
        category: VideoCategory.movie,
      );
    }

    // 3. Other (default bucket for captures, screen recordings, opaque IDs, social clips, short vids)
    final cleanedOther = _cleanHumanTitle(stem, stripMovieTokens: false);
    return ParsedVideoTitle(
      rawFileName: raw,
      cleanTitle: cleanedOther.isNotEmpty ? cleanedOther : raw,
      category: VideoCategory.other,
    );
  }

  static String _cleanHumanTitle(String input, {bool stripMovieTokens = true}) {
    var s = input.replaceAll(_bracketedTagRegex, ' ');
    s = s.replaceAll(_trailingHashRegex, '');
    if (stripMovieTokens) {
      s = s.replaceAll(_movieTokenRegex, ' ');
    }
    s = MediaFilenameHeuristics.separatorsToSpaces(s);
    s = s.replaceAll(RegExp(r'[\s\-]+$'), '');
    s = s.replaceAll(RegExp(r'^[\s\-]+'), '');
    s = s.replaceAll(RegExp(r'\s{2,}'), ' ').trim();
    if (s.isNotEmpty && s == s.toLowerCase()) {
      s = _toTitleCase(s);
    }
    s = MediaFilenameHeuristics.stripAppendedSiteName(s);
    s = MediaFilenameHeuristics.restoreContractions(s);
    return s;
  }

  static String _toTitleCase(String input) {
    return input
        .split(' ')
        .where((w) => w.isNotEmpty)
        .map((w) => w[0].toUpperCase() + w.substring(1))
        .join(' ');
  }

  static String sanitizeFolderSegment(String raw) {
    var s = raw.replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1F]'), ' ');
    s = s.replaceAll(RegExp(r'\s+'), ' ').trim();
    s = s.replaceAll(RegExp(r'[.\s]+$'), '');
    return s.isEmpty ? 'Series' : s;
  }
}

class VideoVirtualFolder {
  final String id;
  final String title;
  final VideoFolderKind kind;
  final List<VideoFileInfo> videos;
  final int totalSizeBytes;
  final int watchedCount;
  final int newCount;

  const VideoVirtualFolder({
    required this.id,
    required this.title,
    required this.kind,
    required this.videos,
    required this.totalSizeBytes,
    required this.watchedCount,
    required this.newCount,
  });

  VideoFileInfo? get coverVideo => videos.isEmpty ? null : videos.first;
}

class VideoLibraryOrganizer {
  VideoLibraryOrganizer._();

  /// Picks a sidecar poster image for a virtual folder from the file names
  /// in its directory, preferring poster > folder > cover > backdrop
  /// (case-insensitive). Returns the original-cased file name or null.
  static String? pickFolderPosterFile(Iterable<String> fileNames) {
    const stems = ['poster', 'folder', 'cover', 'backdrop'];
    const exts = ['.jpg', '.jpeg', '.png', '.webp'];
    final byLower = <String, String>{
      for (final n in fileNames) n.toLowerCase(): n,
    };
    for (final stem in stems) {
      for (final ext in exts) {
        final hit = byLower['$stem$ext'];
        if (hit != null) return hit;
      }
    }
    return null;
  }

  static List<VideoVirtualFolder> buildSmartFolders(
    List<VideoFileInfo> videos, {
    required bool Function(String path) isWatched,
    required bool Function(String path) isNew,
    Map<String, int>? durationMsByPath,
    Map<String, VideoCategory>? categoryOverrides,
    Map<String, String>? seriesOverrides,
    bool includePrivate = true,
  }) {
    final movieVideos = <VideoFileInfo>[];
    final seriesBuckets = <String, List<({VideoFileInfo video, ParsedVideoTitle parsed})>>{};
    final seriesDisplayNames = <String, String>{};
    final otherVideos = <VideoFileInfo>[];
    final privateVideos = <VideoFileInfo>[];

    for (final v in videos) {
      final dur = durationMsByPath?[v.filePath];
      final override = categoryOverrides?[v.filePath];
      final parsed = VideoTitleParser.parse(
        v,
        durationMs: dur,
        categoryOverride: override,
        seriesOverride: seriesOverrides?[v.filePath],
      );
      switch (parsed.category) {
        case VideoCategory.series:
          final key = parsed.seriesKey ?? 'series';
          seriesBuckets.putIfAbsent(key, () => []).add((video: v, parsed: parsed));
          seriesDisplayNames.putIfAbsent(
            key,
            () => parsed.seriesDisplayName ?? 'Series',
          );
          break;
        case VideoCategory.movie:
          movieVideos.add(v);
          break;
        case VideoCategory.other:
          otherVideos.add(v);
          break;
        case VideoCategory.privateVideo:
          privateVideos.add(v);
          break;
      }
    }

    final result = <VideoVirtualFolder>[];

    if (movieVideos.isNotEmpty) {
      movieVideos.sort((a, b) => naturalCompare(
            VideoTitleParser.parse(
              a,
              durationMs: durationMsByPath?[a.filePath],
              categoryOverride: categoryOverrides?[a.filePath],
            ).displayTitle,
            VideoTitleParser.parse(
              b,
              durationMs: durationMsByPath?[b.filePath],
              categoryOverride: categoryOverrides?[b.filePath],
            ).displayTitle,
          ));
      result.add(_buildFolder(
        id: 'smart:movies',
        title: 'Movies',
        kind: VideoFolderKind.movies,
        videos: movieVideos,
        isWatched: isWatched,
        isNew: isNew,
      ));
    }

    final seriesKeys = seriesBuckets.keys.toList()
      ..sort((a, b) => naturalCompare(
            seriesDisplayNames[a] ?? a,
            seriesDisplayNames[b] ?? b,
          ));
    for (final key in seriesKeys) {
      final entries = seriesBuckets[key]!;
      entries.sort((a, b) {
        final sCmp = (a.parsed.season ?? 0).compareTo(b.parsed.season ?? 0);
        if (sCmp != 0) return sCmp;
        final eCmp = (a.parsed.episode ?? 0).compareTo(b.parsed.episode ?? 0);
        if (eCmp != 0) return eCmp;
        return naturalCompare(a.video.fileName, b.video.fileName);
      });
      result.add(_buildFolder(
        id: 'smart:series:$key',
        title: seriesDisplayNames[key] ?? key,
        kind: VideoFolderKind.series,
        videos: entries.map((e) => e.video).toList(),
        isWatched: isWatched,
        isNew: isNew,
      ));
    }

    if (otherVideos.isNotEmpty) {
      otherVideos.sort((a, b) => naturalCompare(a.fileName, b.fileName));
      result.add(_buildFolder(
        id: 'smart:other',
        title: 'Other',
        kind: VideoFolderKind.other,
        videos: otherVideos,
        isWatched: isWatched,
        isNew: isNew,
      ));
    }

    if (includePrivate && privateVideos.isNotEmpty) {
      privateVideos.sort((a, b) => naturalCompare(a.fileName, b.fileName));
      result.add(_buildFolder(
        id: 'smart:private',
        title: 'Vault',
        kind: VideoFolderKind.privateFolder,
        videos: privateVideos,
        isWatched: isWatched,
        isNew: isNew,
      ));
    }

    return result;
  }

  static List<VideoVirtualFolder> buildStorageFolders(
    List<VideoFileInfo> videos, {
    required bool Function(String path) isWatched,
    required bool Function(String path) isNew,
  }) {
    final buckets = <String, List<VideoFileInfo>>{};
    for (final v in videos) {
      buckets.putIfAbsent(v.folder, () => []).add(v);
    }
    final entries = buckets.entries.toList()
      ..sort((a, b) {
        final cCmp = b.value.length.compareTo(a.value.length);
        if (cCmp != 0) return cCmp;
        return naturalCompare(a.key, b.key);
      });
    return [
      for (final e in entries)
        _buildFolder(
          id: 'storage:${e.key}',
          title: e.key.isEmpty ? 'Other' : e.key,
          kind: VideoFolderKind.storageFolder,
          videos: List<VideoFileInfo>.from(e.value)
            ..sort((a, b) => naturalCompare(a.fileName, b.fileName)),
          isWatched: isWatched,
          isNew: isNew,
        ),
    ];
  }

  static VideoVirtualFolder _buildFolder({
    required String id,
    required String title,
    required VideoFolderKind kind,
    required List<VideoFileInfo> videos,
    required bool Function(String path) isWatched,
    required bool Function(String path) isNew,
  }) {
    int totalSize = 0;
    int watched = 0;
    int newCount = 0;
    for (final v in videos) {
      totalSize += v.fileSize;
      if (isWatched(v.filePath)) watched++;
      if (isNew(v.filePath)) newCount++;
    }
    return VideoVirtualFolder(
      id: id,
      title: title,
      kind: kind,
      videos: videos,
      totalSizeBytes: totalSize,
      watchedCount: watched,
      newCount: newCount,
    );
  }
}
