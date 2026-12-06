import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../core/platform/file_exclusion_filter.dart';
import 'media_continuity_handoff.dart';

/// Metadata for an upcoming or scheduled TV episode returned by TVMaze (`VD1`).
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

/// Public TVMaze show summary & next-episode metadata for `VD1` discovery.
class TvMazeShowSummary {
  final int id;
  final String name;
  final String? status;
  final int? premieredYear;
  final List<String> genres;
  final String? summary;
  final String? officialSite;
  final String? networkName;
  final TvMazeEpisodeInfo? nextEpisode;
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
    this.nextEpisode,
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
        nextEpisode: nextEpisode,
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
        if (nextEpisode != null) 'nextEpisode': nextEpisode!.toJson(),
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

    final network = json['network'];
    final webChannel = json['webChannel'];
    final resolvedNetwork = _nonEmpty(json['networkName']?.toString()) ??
        (network is Map ? _nonEmpty(network['name']?.toString()) : null) ??
        (webChannel is Map ? _nonEmpty(webChannel['name']?.toString()) : null);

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
      nextEpisode: nextEp,
      fromCache: fromCache,
    );
  }
}

String? _nonEmpty(String? value) {
  if (value == null) return null;
  final trimmed = value.trim();
  return trimmed.isEmpty ? null : trimmed;
}

/// Live TVMaze public series lookup with `SharedPreferences` offline fallback.
///
/// Strictly rejects Private / Incognito / excluded titles so no private item
/// names ever leave the device.
class TvMazeCatalogService {
  static const String cachePrefKey = 'tvmaze_cache_v1';
  static const Duration requestTimeout = Duration(seconds: 6);
  static const int _maxCachedEntries = 40;

  final http.Client _client;

  TvMazeCatalogService({http.Client? client})
      : _client = client ?? http.Client();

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

  /// Fetches live show summary & embedded `nextepisode` from TVMaze.
  ///
  /// Falls back to `tvmaze_cache_v1` in `SharedPreferences` when offline or on
  /// non-200 responses. Returns `null` for Private/excluded titles or misses.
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
            await _saveCachedSummary(cacheKey, summary);
            return summary;
          }
        }
      }
    } catch (_) {
      // Offline, timeout, or parse failure -> serve cached summary below.
    }

    return _readCachedSummary(cacheKey);
  }

  Future<Map<String, dynamic>> _loadCacheMap() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(cachePrefKey);
      if (raw == null || raw.isEmpty) return {};
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        return Map<String, dynamic>.from(decoded);
      }
    } catch (_) {}
    return {};
  }

  Future<TvMazeShowSummary?> _readCachedSummary(String cacheKey) async {
    final cache = await _loadCacheMap();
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
    String cacheKey,
    TvMazeShowSummary summary,
  ) async {
    try {
      final cache = await _loadCacheMap();
      cache.remove(cacheKey);
      cache[cacheKey] = summary.toJson();
      while (cache.length > _maxCachedEntries) {
        cache.remove(cache.keys.first);
      }
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(cachePrefKey, jsonEncode(cache));
    } catch (_) {}
  }
}
