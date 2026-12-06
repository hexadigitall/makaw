import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../core/platform/file_exclusion_filter.dart';
import 'media_continuity_handoff.dart';

/// Movie or series catalog entry returned by [CinemetaCatalogService] (`VD1`).
class CinemetaTitle {
  final String id;
  final String type;
  final String name;
  final String? year;
  final String? posterUrl;
  final double? rating;
  final List<String> genres;
  final String? description;
  final bool fromCache;

  const CinemetaTitle({
    required this.id,
    required this.type,
    required this.name,
    this.year,
    this.posterUrl,
    this.rating,
    this.genres = const [],
    this.description,
    this.fromCache = false,
  });

  bool get isMovie => type == 'movie';
  bool get isSeries => type == 'series';

  Map<String, dynamic> toJson() => {
        'id': id,
        'type': type,
        'name': name,
        'releaseInfo': year,
        'poster': posterUrl,
        'imdbRating': rating?.toString(),
        'genres': genres,
        'description': description,
      };

  factory CinemetaTitle.fromJson(
    Map<String, dynamic> json, {
    bool fromCache = false,
  }) {
    final rawGenres = (json['genres'] as List?) ?? (json['genre'] as List?);
    final genres = rawGenres == null
        ? const <String>[]
        : rawGenres
            .map((e) => e.toString().trim())
            .where((e) => e.isNotEmpty)
            .toList(growable: false);

    final rawPoster = json['poster']?.toString().trim();
    final safePoster =
        (rawPoster != null && rawPoster.startsWith('https://')) ? rawPoster : null;

    return CinemetaTitle(
      id: (json['id'] ?? json['imdb_id'] ?? '').toString().trim(),
      type: (json['type'] ?? 'movie').toString().trim().toLowerCase(),
      name: (json['name'] ?? '').toString().trim(),
      year: _cleanYear(json['releaseInfo']?.toString() ?? json['year']?.toString()),
      posterUrl: safePoster,
      rating: double.tryParse(json['imdbRating']?.toString() ?? ''),
      genres: genres,
      description: _nonEmpty(json['description']?.toString()),
      fromCache: fromCache,
    );
  }
}

String? _nonEmpty(String? value) {
  if (value == null) return null;
  final t = value.trim();
  return t.isEmpty ? null : t;
}

String? _cleanYear(String? raw) {
  if (raw == null) return null;
  final m = RegExp(r'(19\d{2}|20\d{2})').firstMatch(raw);
  return m?.group(1);
}

/// Public Cinemeta metadata catalog for blockbuster movies, trending series,
/// genre-matched discovery, and franchise/anthology installment lookup (`VD1`).
///
/// Zero API key required; includes offline `SharedPreferences` caching and
/// strict Private / Incognito / credential query blocking.
class CinemetaCatalogService {
  static const String moviesCacheKey = 'cinemeta_movies_cache_v1';
  static const String seriesCacheKey = 'cinemeta_series_cache_v1';
  static const Duration requestTimeout = Duration(seconds: 8);

  final http.Client _client;

  CinemetaCatalogService({http.Client? client})
      : _client = client ?? http.Client();

  void close() => _client.close();

  static bool isBlockedQuery(String raw) {
    final trimmed = raw.trim();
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

  static String normalizeTitle(String title) => title
      .toLowerCase()
      .replaceAll(RegExp(r'\(\d{4}\)$'), '')
      .replaceAll(RegExp(r'[^a-z0-9]+'), '');

  Future<List<CinemetaTitle>> fetchTopMovies({
    List<String> preferredGenres = const [],
    int limit = 20,
  }) =>
      _fetchTopCatalog(
        type: 'movie',
        cacheKey: moviesCacheKey,
        preferredGenres: preferredGenres,
        limit: limit,
      );

  Future<List<CinemetaTitle>> fetchTopSeries({
    List<String> preferredGenres = const [],
    int limit = 20,
  }) =>
      _fetchTopCatalog(
        type: 'series',
        cacheKey: seriesCacheKey,
        preferredGenres: preferredGenres,
        limit: limit,
      );

  Future<List<CinemetaTitle>> searchTitles(
    String query, {
    int limit = 16,
  }) async {
    if (isBlockedQuery(query)) return const [];
    final clean = query.trim();
    final encoded = Uri.encodeComponent(clean);
    final results = await Future.wait([
      _fetchList(
        Uri.parse('https://v3-cinemeta.strem.io/catalog/movie/top/search=$encoded.json'),
      ),
      _fetchList(
        Uri.parse('https://v3-cinemeta.strem.io/catalog/series/top/search=$encoded.json'),
      ),
    ]);

    final seen = <String>{};
    final combined = <CinemetaTitle>[];
    for (final bucket in results) {
      for (final item in bucket) {
        if (item.name.isEmpty) continue;
        final key = item.id.isNotEmpty ? item.id : '${item.type}:${item.name}';
        if (seen.add(key)) {
          combined.add(item);
        }
      }
    }
    return combined.take(limit).toList(growable: false);
  }

  Future<List<CinemetaTitle>> fetchFranchiseInstallments(
    String franchiseName, {
    Set<String> ownedNormalizedTitles = const {},
    int limit = 10,
  }) async {
    if (isBlockedQuery(franchiseName)) return const [];
    final encoded = Uri.encodeComponent(franchiseName.trim().toLowerCase());
    final items = await _fetchList(
      Uri.parse('https://v3-cinemeta.strem.io/catalog/movie/top/search=$encoded.json'),
    );
    final normFranchise = normalizeTitle(franchiseName);
    final filtered = items.where((item) {
      final norm = normalizeTitle(item.name);
      if (norm.isEmpty) return false;
      if (ownedNormalizedTitles.contains(norm)) return false;
      return norm.contains(normFranchise);
    });
    return filtered.take(limit).toList(growable: false);
  }

  Future<List<CinemetaTitle>> _fetchTopCatalog({
    required String type,
    required String cacheKey,
    required List<String> preferredGenres,
    required int limit,
  }) async {
    final normalizedPrefs = preferredGenres
        .map((g) => g.trim().toLowerCase())
        .where((g) => g.isNotEmpty)
        .toSet();

    var items = await _fetchList(
      Uri.https('v3-cinemeta.strem.io', '/catalog/$type/top.json'),
    );
    if (items.isNotEmpty) {
      await _writeCache(cacheKey, items.take(60).toList(growable: false));
    } else {
      items = await _readCache(cacheKey);
    }

    final sorted = List<CinemetaTitle>.from(items);
    sorted.sort((a, b) {
      final aHits =
          a.genres.where((g) => normalizedPrefs.contains(g.toLowerCase())).length;
      final bHits =
          b.genres.where((g) => normalizedPrefs.contains(g.toLowerCase())).length;
      if (aHits != bHits) return bHits.compareTo(aHits);
      final cmpRating = (b.rating ?? 0).compareTo(a.rating ?? 0);
      if (cmpRating != 0) return cmpRating;
      return (b.year ?? '').compareTo(a.year ?? '');
    });
    return sorted.take(limit).toList(growable: false);
  }

  Future<List<CinemetaTitle>> _fetchList(Uri uri) async {
    try {
      final res = await _client.get(uri).timeout(requestTimeout);
      if (res.statusCode != 200 || res.body.trim().isEmpty) return const [];
      final decoded = jsonDecode(res.body);
      final metas =
          decoded is Map ? (decoded['metas'] as List? ?? const []) : const [];
      return [
        for (final row in metas)
          if (row is Map)
            CinemetaTitle.fromJson(Map<String, dynamic>.from(row)),
      ].where((m) => m.name.isNotEmpty).toList(growable: false);
    } catch (_) {
      return const [];
    }
  }

  Future<void> _writeCache(String key, List<CinemetaTitle> items) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        key,
        jsonEncode([for (final item in items) item.toJson()]),
      );
    } catch (_) {}
  }

  Future<List<CinemetaTitle>> _readCache(String key) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(key);
      if (raw == null || raw.isEmpty) return const [];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return [
        for (final row in decoded)
          if (row is Map)
            CinemetaTitle.fromJson(
              Map<String, dynamic>.from(row),
              fromCache: true,
            ),
      ];
    } catch (_) {
      return const [];
    }
  }
}
