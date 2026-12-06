import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../core/platform/file_exclusion_filter.dart';
import 'media_continuity_handoff.dart';
import 'video_series_continuity.dart';

/// Metadata for an aired or upcoming TV episode returned by TVMaze (`VD1`).
class TvMazeEpisodeInfo {
  final String name;
  final int season;
  final int number;
  final String? airdate;
  final int? runtimeMinutes;
  final String? summary;

  const TvMazeEpisodeInfo({
    required this.name,
    required this.season,
    required this.number,
    this.airdate,
    this.runtimeMinutes,
    this.summary,
  });

  String get episodeCode =>
      'S${season.toString().padLeft(2, '0')}E${number.toString().padLeft(2, '0')}';

  Map<String, dynamic> toJson() => {
        'name': name,
        'season': season,
        'number': number,
        if (airdate != null) 'airdate': airdate,
        if (runtimeMinutes != null) 'runtimeMinutes': runtimeMinutes,
        if (summary != null) 'summary': summary,
      };

  factory TvMazeEpisodeInfo.fromJson(Map<String, dynamic> json) {
    return TvMazeEpisodeInfo(
      name: (json['name']?.toString() ?? '').trim(),
      season: (json['season'] as num?)?.toInt() ?? 0,
      number: (json['number'] as num?)?.toInt() ?? 0,
      airdate: _nonEmpty(json['airdate']?.toString()),
      runtimeMinutes: (json['runtimeMinutes'] ?? json['runtime']) is num
          ? ((json['runtimeMinutes'] ?? json['runtime']) as num).toInt()
          : null,
      summary: TvMazeCatalogService.stripHtml(json['summary']?.toString()),
    );
  }
}

/// Public TVMaze show summary, poster, episode guide & next-episode metadata (`VD1`).
class TvMazeShowSummary {
  final int id;
  final String name;
  final String? status;
  final int? premieredYear;
  final List<String> genres;
  final String? summary;
  final String? officialSite;
  final String? networkName;
  final String? posterUrl;
  final double? rating;
  final TvMazeEpisodeInfo? nextEpisode;
  final List<TvMazeEpisodeInfo> episodes;
  final bool fromCache;

  const TvMazeShowSummary({
    required this.id,
    required this.name,
    this.status,
    this.premieredYear,
    this.genres = const [],
    this.summary,
    this.officialSite,
    this.networkName,
    this.posterUrl,
    this.rating,
    this.nextEpisode,
    this.episodes = const [],
    this.fromCache = false,
  });

  TvMazeShowSummary copyWith({bool? fromCache}) => TvMazeShowSummary(
        id: id,
        name: name,
        status: status,
        premieredYear: premieredYear,
        genres: genres,
        summary: summary,
        officialSite: officialSite,
        networkName: networkName,
        posterUrl: posterUrl,
        rating: rating,
        nextEpisode: nextEpisode,
        episodes: episodes,
        fromCache: fromCache ?? this.fromCache,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        if (status != null) 'status': status,
        if (premieredYear != null) 'premieredYear': premieredYear,
        'genres': genres,
        if (summary != null) 'summary': summary,
        if (officialSite != null) 'officialSite': officialSite,
        if (networkName != null) 'networkName': networkName,
        if (posterUrl != null) 'posterUrl': posterUrl,
        if (rating != null) 'rating': rating,
        if (nextEpisode != null) 'nextEpisode': nextEpisode!.toJson(),
        if (episodes.isNotEmpty)
          'episodes': [for (final ep in episodes) ep.toJson()],
      };

  factory TvMazeShowSummary.fromJson(
    Map<String, dynamic> json, {
    bool fromCache = false,
  }) {
    final premieredRaw = json['premiered']?.toString();
    final parsedYear = (json['premieredYear'] as num?)?.toInt() ??
        (premieredRaw != null && premieredRaw.length >= 4
            ? int.tryParse(premieredRaw.substring(0, 4))
            : null);

    final embedded = json['_embedded'];
    final nextEpRaw = json['nextEpisode'] ??
        (embedded is Map ? embedded['nextepisode'] : null);
    TvMazeEpisodeInfo? nextEp;
    if (nextEpRaw is Map) {
      nextEp = TvMazeEpisodeInfo.fromJson(Map<String, dynamic>.from(nextEpRaw));
    }

    final rawEpisodes = json['episodes'] ??
        (embedded is Map ? embedded['episodes'] : null);
    final parsedEpisodes = <TvMazeEpisodeInfo>[];
    if (rawEpisodes is List) {
      for (final e in rawEpisodes) {
        if (e is Map) {
          final parsed = TvMazeEpisodeInfo.fromJson(Map<String, dynamic>.from(e));
          if (parsed.season > 0 && parsed.number > 0) {
            parsedEpisodes.add(parsed);
          }
        }
      }
    }

    final network = json['network'];
    final webChannel = json['webChannel'];
    final resolvedNetwork = _nonEmpty(json['networkName']?.toString()) ??
        (network is Map ? _nonEmpty(network['name']?.toString()) : null) ??
        (webChannel is Map ? _nonEmpty(webChannel['name']?.toString()) : null);

    final imageRaw = json['image'];
    final poster = _nonEmpty(json['posterUrl']?.toString()) ??
        (imageRaw is Map
            ? (_nonEmpty(imageRaw['medium']?.toString()) ??
                _nonEmpty(imageRaw['original']?.toString()))
            : null);

    final ratingRaw = json['rating'];
    final double? rating = ratingRaw is num
        ? ratingRaw.toDouble()
        : (ratingRaw is Map && ratingRaw['average'] is num
            ? (ratingRaw['average'] as num).toDouble()
            : null);

    return TvMazeShowSummary(
      id: (json['id'] as num?)?.toInt() ?? 0,
      name: (json['name']?.toString() ?? '').trim(),
      status: _nonEmpty(json['status']?.toString()),
      premieredYear: parsedYear,
      genres: (json['genres'] is List)
          ? (json['genres'] as List)
              .map((g) => g.toString().trim())
              .where((g) => g.isNotEmpty)
              .toList()
          : const [],
      summary: TvMazeCatalogService.stripHtml(json['summary']?.toString()),
      officialSite: _nonEmpty(json['officialSite']?.toString()),
      networkName: resolvedNetwork,
      posterUrl: poster,
      rating: rating,
      nextEpisode: nextEp,
      episodes: parsedEpisodes,
      fromCache: fromCache,
    );
  }
}

/// Real episode reconciliation report contrasting local files against TVMaze.
class SeriesEpisodeGapReport {
  final TvMazeShowSummary show;
  final List<TvMazeEpisodeInfo> missingEarlierAired;
  final List<TvMazeEpisodeInfo> nextAiredToDownload;
  final TvMazeEpisodeInfo? nextUpcoming;

  const SeriesEpisodeGapReport({
    required this.show,
    this.missingEarlierAired = const [],
    this.nextAiredToDownload = const [],
    this.nextUpcoming,
  });

  List<TvMazeEpisodeInfo> get allActionable => [
        ...nextAiredToDownload,
        ...missingEarlierAired,
      ];
}

String? _nonEmpty(String? value) {
  if (value == null) return null;
  final trimmed = value.trim();
  return trimmed.isEmpty ? null : trimmed;
}

/// Live TVMaze public series lookup, episode guide reconciliation, search,
/// and personalized Discover cache (`VD1`).
///
/// Strictly rejects Private / Incognito / excluded titles so no private item
/// names ever leave the device.
class TvMazeCatalogService {
  static const String cachePrefKey = 'tvmaze_cache_v1';
  static const String guideCachePrefKey = 'tvmaze_guide_cache_v1';
  static const String discoverCachePrefKey = 'tvmaze_discover_cache_v1';
  static const Duration requestTimeout = Duration(seconds: 6);
  static const int _maxCachedEntries = 40;

  final http.Client _client;

  TvMazeCatalogService({http.Client? client})
      : _client = client ?? http.Client();

  void close() => _client.close();

  static String? stripHtml(String? raw) {
    if (raw == null) return null;
    final stripped = raw
        .replaceAll(RegExp(r'</?(p|div|br|li|ul|ol|h[1-6])\b[^>]*>', caseSensitive: false), ' ')
        .replaceAll(RegExp(r'<[^>]*>'), '')
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll('&apos;', "'")
        .replaceAll('&nbsp;', ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return stripped.isEmpty ? null : stripped;
  }

  static bool isBlockedQuery(String rawTitle) {
    final trimmed = rawTitle.trim();
    if (trimmed.isEmpty) return true;
    if (MediaProgressMerger.isPrivateOrExcludedKey(trimmed)) return true;
    if (RegExp(r'\bincognito\b', caseSensitive: false).hasMatch(trimmed)) {
      return true;
    }
    for (final token in trimmed.split(RegExp(r'\s+'))) {
      if (FileExclusionFilter.shouldExclude(token)) return true;
    }
    return false;
  }

  /// Compares remote TVMaze [remoteShow.episodes] against [localSeries] to
  /// surface ONLY unowned episodes (`missingEarlierAired` & `nextAiredToDownload`)
  /// plus the next scheduled future episode.
  static SeriesEpisodeGapReport reconcileEpisodes({
    required VideoSeriesSummary localSeries,
    required TvMazeShowSummary remoteShow,
    DateTime? now,
  }) {
    final today = now ?? DateTime.now();
    final todayIso =
        '${today.year.toString().padLeft(4, '0')}-${today.month.toString().padLeft(2, '0')}-${today.day.toString().padLeft(2, '0')}';

    final owned = localSeries.ownedEpisodeCodes;
    final highRank =
        localSeries.highestSeason * 10000 + localSeries.highestEpisodeInLatestSeason;

    final missingEarlier = <TvMazeEpisodeInfo>[];
    final nextAired = <TvMazeEpisodeInfo>[];
    TvMazeEpisodeInfo? upcoming = remoteShow.nextEpisode;

    for (final ep in remoteShow.episodes) {
      if (ep.season <= 0 || ep.number <= 0) continue;
      if (owned.contains(ep.episodeCode.toUpperCase())) continue;

      final air = ep.airdate;
      final isFuture = air != null && air.isNotEmpty && air.compareTo(todayIso) > 0;
      if (isFuture) {
        if (upcoming == null ||
            (upcoming.airdate ?? '').compareTo(air) > 0) {
          upcoming = ep;
        }
        continue;
      }

      final rank = ep.season * 10000 + ep.number;
      if (rank < highRank) {
        missingEarlier.add(ep);
      } else if (rank > highRank) {
        nextAired.add(ep);
      }
    }

    return SeriesEpisodeGapReport(
      show: remoteShow,
      missingEarlierAired: missingEarlier,
      nextAiredToDownload: nextAired,
      nextUpcoming: upcoming,
    );
  }

  /// Fetches live show summary & embedded `nextepisode` from TVMaze.
  Future<TvMazeShowSummary?> lookupShowWithEpisodes(String showTitle) async {
    final cleanTitle = showTitle.trim();
    if (isBlockedQuery(cleanTitle)) return null;

    final cacheKey = cleanTitle.toLowerCase();
    final uri = Uri.https(
      'api.tvmaze.com',
      '/singlesearch/shows',
      <String, String>{
        'q': cleanTitle,
        'embed': 'nextepisode',
      },
    );

    try {
      final response = await _client.get(uri).timeout(requestTimeout);
      if (response.statusCode == 200 && response.body.trim().isNotEmpty) {
        final decoded = jsonDecode(response.body);
        if (decoded is Map) {
          final summary = TvMazeShowSummary.fromJson(
            Map<String, dynamic>.from(decoded),
            fromCache: false,
          );
          if (summary.name.isNotEmpty) {
            await _saveCachedSummary(cachePrefKey, cacheKey, summary);
            return summary;
          }
        }
      }
    } catch (_) {}

    return _readCachedSummary(cachePrefKey, cacheKey);
  }

  /// Fetches full episode guide (`episodes` + `nextepisode`) for real gap reconciliation.
  Future<TvMazeShowSummary?> lookupShowGuide(String showTitle) async {
    final cleanTitle = showTitle.trim();
    if (isBlockedQuery(cleanTitle)) return null;

    final cacheKey = cleanTitle.toLowerCase();
    final uri = Uri.https(
      'api.tvmaze.com',
      '/singlesearch/shows',
      <String, dynamic>{
        'q': cleanTitle,
        'embed[]': ['episodes', 'nextepisode'],
      },
    );

    try {
      final response = await _client.get(uri).timeout(requestTimeout);
      if (response.statusCode == 200 && response.body.trim().isNotEmpty) {
        final decoded = jsonDecode(response.body);
        if (decoded is Map) {
          final summary = TvMazeShowSummary.fromJson(
            Map<String, dynamic>.from(decoded),
            fromCache: false,
          );
          if (summary.name.isNotEmpty) {
            await _saveCachedSummary(guideCachePrefKey, cacheKey, summary);
            return summary;
          }
        }
      }
    } catch (_) {}

    return (await _readCachedSummary(guideCachePrefKey, cacheKey)) ??
        (await _readCachedSummary(cachePrefKey, cacheKey));
  }

  /// Searches TVMaze live catalog for series, anthologies, and specials.
  Future<List<TvMazeShowSummary>> searchShows(String query) async {
    final clean = query.trim();
    if (isBlockedQuery(clean)) return const [];

    final uri = Uri.https(
      'api.tvmaze.com',
      '/search/shows',
      <String, String>{'q': clean},
    );
    try {
      final response = await _client.get(uri).timeout(requestTimeout);
      if (response.statusCode != 200 || response.body.trim().isEmpty) {
        return const [];
      }
      final decoded = jsonDecode(response.body);
      if (decoded is! List) return const [];
      final out = <TvMazeShowSummary>[];
      for (final row in decoded) {
        if (row is Map && row['show'] is Map) {
          final parsed = TvMazeShowSummary.fromJson(
            Map<String, dynamic>.from(row['show'] as Map),
          );
          if (parsed.name.isNotEmpty) out.add(parsed);
        }
      }
      return out;
    } catch (_) {
      return const [];
    }
  }

  /// Fetches popular/high-rated series recommendations sorted by user genre match.
  Future<List<TvMazeShowSummary>> fetchRecommendedShows({
    List<String> preferredGenres = const [],
    int limit = 20,
  }) async {
    final normalizedPrefs = preferredGenres
        .map((g) => g.trim().toLowerCase())
        .where((g) => g.isNotEmpty)
        .toSet();

    List<TvMazeShowSummary> rawList = const [];
    try {
      final uri = Uri.https('api.tvmaze.com', '/shows', {'page': '0'});
      final response = await _client.get(uri).timeout(requestTimeout);
      if (response.statusCode == 200 && response.body.trim().isNotEmpty) {
        final decoded = jsonDecode(response.body);
        if (decoded is List) {
          rawList = [
            for (final row in decoded)
              if (row is Map)
                TvMazeShowSummary.fromJson(Map<String, dynamic>.from(row)),
          ]
              .where((s) => s.name.isNotEmpty && (s.rating ?? 0) >= 6.5)
              .take(80)
              .toList();
          await _saveDiscoverCache(rawList);
        }
      }
    } catch (_) {}

    if (rawList.isEmpty) {
      rawList = await _readDiscoverCache();
    }

    final sorted = List<TvMazeShowSummary>.from(rawList);
    sorted.sort((a, b) {
      final aHits = a.genres
          .where((g) => normalizedPrefs.contains(g.toLowerCase()))
          .length;
      final bHits = b.genres
          .where((g) => normalizedPrefs.contains(g.toLowerCase()))
          .length;
      if (aHits != bHits) return bHits.compareTo(aHits);
      return (b.rating ?? 0).compareTo(a.rating ?? 0);
    });
    return sorted.take(limit).toList();
  }

  Future<Map<String, dynamic>> _loadCacheMap(String prefKey) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(prefKey);
      if (raw == null || raw.isEmpty) return {};
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        return Map<String, dynamic>.from(decoded);
      }
    } catch (_) {}
    return {};
  }

  Future<TvMazeShowSummary?> _readCachedSummary(
    String prefKey,
    String cacheKey,
  ) async {
    final cache = await _loadCacheMap(prefKey);
    final entry = cache[cacheKey];
    if (entry is Map) {
      return TvMazeShowSummary.fromJson(
        Map<String, dynamic>.from(entry),
        fromCache: true,
      );
    }
    return null;
  }

  Future<void> _saveCachedSummary(
    String prefKey,
    String cacheKey,
    TvMazeShowSummary summary,
  ) async {
    try {
      final cache = await _loadCacheMap(prefKey);
      cache.remove(cacheKey);
      cache[cacheKey] = summary.toJson();
      while (cache.length > _maxCachedEntries) {
        cache.remove(cache.keys.first);
      }
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(prefKey, jsonEncode(cache));
    } catch (_) {}
  }

  Future<void> _saveDiscoverCache(List<TvMazeShowSummary> items) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        discoverCachePrefKey,
        jsonEncode([for (final s in items) s.toJson()]),
      );
    } catch (_) {}
  }

  Future<List<TvMazeShowSummary>> _readDiscoverCache() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(discoverCachePrefKey);
      if (raw == null || raw.isEmpty) return const [];
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return [
          for (final item in decoded)
            if (item is Map)
              TvMazeShowSummary.fromJson(
                Map<String, dynamic>.from(item),
                fromCache: true,
              ),
        ];
      }
    } catch (_) {}
    return const [];
  }
}
