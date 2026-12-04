import '../../../../core/utils/natural_sort.dart';
import '../domain/entities/video_file_info.dart';

enum VideoCategory { series, movie, clip }

enum VideoFolderKind { movies, series, clips, storageFolder }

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

  static const int movieSizeThresholdBytes = 150 * 1024 * 1024;
  static const int movieDurationThresholdMs = 40 * 60 * 1000;

  static const Set<String> _personalFolders = {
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

  static const String _noisePattern =
      r'2160p|1080p|720p|480p|360p|4k|uhd|hdr10?|fhd|hdts|hdtv|hdrip|hd|sd|'
      r'bluray|blu-ray|bdrip|brrip|web-dl|webdl|webrip|dvdrip|camrip|cam|ts|'
      r'x264|x265|h264|h265|hevc|av1|aac|ac3|ddp5|10bit|'
      r'dual[\s._-]*audio|subbed|dubbed|extended|unrated|repack|proper|'
      r'yify|yts|rarbg|naijaprey(?:\.tv|\.net)?|netnaija(?:\.com)?|'
      r'fzmovies(?:\.net)?|nkiri(?:\.com)?|awafim(?:\.tv)?|'
      r'tvshows4mobile(?:\.com)?|toxicwap|o2tvseries|sabishare|thenetnaija';

  static final RegExp _movieTokenRegex = RegExp(
    '(?<![a-z0-9])(?:$_noisePattern)(?![a-z0-9])',
    caseSensitive: false,
  );

  static final RegExp _bracketedTagRegex = RegExp(r'[\(\[][^\)\]]*[\)\]]');
  static final RegExp _trailingHashRegex = RegExp(
    r'[\s._-]+[a-z0-9]{2,4}-[a-z0-9]{4,}$',
    caseSensitive: false,
  );

  static ParsedVideoTitle parse(VideoFileInfo video, {int? durationMs}) {
    final raw = video.fileName;
    final lastDot = raw.lastIndexOf('.');
    final stem = lastDot > 0 ? raw.substring(0, lastDot) : raw;

    final folderLower = video.folder.trim().toLowerCase();
    final pathLower = video.filePath.toLowerCase();
    final pathSegments = pathLower
        .split(RegExp(r'[/\\]+'))
        .where((s) => s.isNotEmpty)
        .toList();

    final isPersonalFolder =
        _personalFolders.contains(folderLower) ||
        pathSegments.any(_personalFolders.contains);
    final isInMoviesFolder =
        folderLower == 'movies' ||
        folderLower == 'films' ||
        pathSegments.contains('movies') ||
        pathSegments.contains('films');

    // 1. Series / TV Shows first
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

    if (epMatch != null && season != null && episode != null) {
      final rawPrefix = stem.substring(0, epMatch.start);
      final cleanedSeries = _cleanHumanTitle(rawPrefix.isNotEmpty ? rawPrefix : stem);
      final displaySeries = cleanedSeries.isNotEmpty ? cleanedSeries : 'Series';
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

    // 2. Movie detection
    final yearMatch = _yearRegex.firstMatch(stem);
    final year = yearMatch != null ? int.tryParse(yearMatch.group(1)!) : null;
    final tokenMatch = _movieTokenRegex.firstMatch(stem);
    final hasMovieToken = tokenMatch != null;
    final meetsFeatureLength =
        (durationMs != null && durationMs >= movieDurationThresholdMs) ||
        video.fileSize >= movieSizeThresholdBytes;

    final isMovie = isInMoviesFolder ||
        (!isPersonalFolder && (hasMovieToken || year != null || meetsFeatureLength));

    if (isMovie) {
      int cutIndex = stem.length;
      if (yearMatch != null && yearMatch.start > 0) {
        cutIndex = yearMatch.start;
      }
      if (tokenMatch != null && tokenMatch.start > 0 && tokenMatch.start < cutIndex) {
        cutIndex = tokenMatch.start;
      }
      var candidate = stem.substring(0, cutIndex);
      var cleaned = _cleanHumanTitle(candidate);
      if (cleaned.isEmpty) {
        cleaned = _cleanHumanTitle(stem);
      }
      return ParsedVideoTitle(
        rawFileName: raw,
        cleanTitle: cleaned.isNotEmpty ? cleaned : stem,
        year: year,
        category: VideoCategory.movie,
      );
    }

    // 3. Personal / Clip fallback
    final cleanedClip = _cleanHumanTitle(stem, stripMovieTokens: false);
    return ParsedVideoTitle(
      rawFileName: raw,
      cleanTitle: cleanedClip.isNotEmpty ? cleanedClip : raw,
      category: VideoCategory.clip,
    );
  }

  static String _cleanHumanTitle(String input, {bool stripMovieTokens = true}) {
    var s = input.replaceAll(_bracketedTagRegex, ' ');
    s = s.replaceAll(_trailingHashRegex, '');
    if (stripMovieTokens) {
      s = s.replaceAll(_movieTokenRegex, ' ');
    }
    s = s.replaceAll(RegExp(r'[._]+'), ' ');
    s = s.replaceAll(RegExp(r'[\s\-]+$'), '');
    s = s.replaceAll(RegExp(r'^[\s\-]+'), '');
    s = s.replaceAll(RegExp(r'\s{2,}'), ' ').trim();
    if (s.isNotEmpty && s == s.toLowerCase()) {
      s = _toTitleCase(s);
    }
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

  static List<VideoVirtualFolder> buildSmartFolders(
    List<VideoFileInfo> videos, {
    required bool Function(String path) isWatched,
    required bool Function(String path) isNew,
    Map<String, int>? durationMsByPath,
  }) {
    final movieVideos = <VideoFileInfo>[];
    final seriesBuckets = <String, List<({VideoFileInfo video, ParsedVideoTitle parsed})>>{};
    final seriesDisplayNames = <String, String>{};
    final clipBuckets = <String, List<VideoFileInfo>>{};

    for (final v in videos) {
      final parsed = VideoTitleParser.parse(
        v,
        durationMs: durationMsByPath?[v.filePath],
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
        case VideoCategory.clip:
          clipBuckets.putIfAbsent(v.folder, () => []).add(v);
          break;
      }
    }

    final result = <VideoVirtualFolder>[];

    if (movieVideos.isNotEmpty) {
      movieVideos.sort((a, b) => naturalCompare(
            VideoTitleParser.parse(a).displayTitle,
            VideoTitleParser.parse(b).displayTitle,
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

    final clipFolders = clipBuckets.entries.toList()
      ..sort((a, b) {
        final cCmp = b.value.length.compareTo(a.value.length);
        if (cCmp != 0) return cCmp;
        return naturalCompare(a.key, b.key);
      });
    for (final entry in clipFolders) {
      final list = List<VideoFileInfo>.from(entry.value)
        ..sort((a, b) => naturalCompare(a.fileName, b.fileName));
      result.add(_buildFolder(
        id: 'smart:clip:${entry.key}',
        title: entry.key.isEmpty ? 'Other' : entry.key,
        kind: VideoFolderKind.clips,
        videos: list,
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
    var totalSize = 0;
    var watched = 0;
    var newCount = 0;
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
