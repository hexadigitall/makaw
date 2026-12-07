import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'online_subtitle_service.dart';
import 'video_source_adapter.dart';

/// Supported user-configured direct-link video source protocols (`VD2`).
enum VideoConnectorType {
  stremioAddon('Stremio Addon'),
  jellyfin('Jellyfin / Emby'),
  companion('Makaw PC Companion');

  final String label;
  const VideoConnectorType(this.label);
}

/// Persisted direct-link connector configured explicitly by the user.
///
/// Makaw bundles zero third-party commercial/piracy connectors (`[]` default).
class VideoSourceConnector {
  final String id;
  final String name;
  final VideoConnectorType type;
  final String baseUrl;
  final String? apiKeyOrToken;
  final bool enabled;

  const VideoSourceConnector({
    required this.id,
    required this.name,
    required this.type,
    required this.baseUrl,
    this.apiKeyOrToken,
    this.enabled = true,
  });

  VideoSourceConnector copyWith({
    String? name,
    String? baseUrl,
    String? apiKeyOrToken,
    bool? enabled,
  }) {
    return VideoSourceConnector(
      id: id,
      name: name ?? this.name,
      type: type,
      baseUrl: baseUrl ?? this.baseUrl,
      apiKeyOrToken: apiKeyOrToken ?? this.apiKeyOrToken,
      enabled: enabled ?? this.enabled,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'type': type.name,
        'baseUrl': baseUrl,
        if (apiKeyOrToken != null) 'apiKeyOrToken': apiKeyOrToken,
        'enabled': enabled,
      };

  static VideoSourceConnector? fromJson(Map<String, dynamic> json) {
    final id = json['id']?.toString() ?? '';
    final name = json['name']?.toString() ?? '';
    final rawType = json['type']?.toString() ?? '';
    final baseUrl = json['baseUrl']?.toString() ?? '';
    if (id.isEmpty || name.isEmpty || baseUrl.isEmpty) return null;
    final type = VideoConnectorType.values
        .where((t) => t.name == rawType)
        .firstOrNull;
    if (type == null) return null;
    return VideoSourceConnector(
      id: id,
      name: name,
      type: type,
      baseUrl: baseUrl,
      apiKeyOrToken: json['apiKeyOrToken']?.toString(),
      enabled: json['enabled'] != false,
    );
  }
}

/// Persisted registry of user-added direct video download connectors (`VD2`).
class VideoConnectorRegistry extends ChangeNotifier {
  static final VideoConnectorRegistry instance = VideoConnectorRegistry();
  static const String _storageKey = 'video_direct_connectors_v1';

  final List<VideoSourceConnector> _connectors = [];
  int _revision = 0;

  List<VideoSourceConnector> get connectors => List.unmodifiable(_connectors);
  List<VideoSourceConnector> get enabledConnectors =>
      _connectors.where((c) => c.enabled).toList(growable: false);
  int get revision => _revision;

  static bool isValidHttpBaseUrl(String raw) {
    final uri = Uri.tryParse(raw.trim());
    if (uri == null) return false;
    return (uri.scheme == 'http' || uri.scheme == 'https') &&
        uri.host.isNotEmpty;
  }

  static String _normalizeBaseUrl(String raw) {
    var trimmed = raw.trim();
    while (trimmed.endsWith('/')) {
      trimmed = trimmed.substring(0, trimmed.length - 1);
    }
    return trimmed;
  }

  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_storageKey);
      _connectors.clear();
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          for (final item in decoded) {
            if (item is Map) {
              final parsed = VideoSourceConnector.fromJson(
                Map<String, dynamic>.from(item),
              );
              if (parsed != null) _connectors.add(parsed);
            }
          }
        }
      }
      _revision++;
      notifyListeners();
    } catch (_) {}
  }

  Future<void> _save() async {
    _revision++;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _storageKey,
        jsonEncode(_connectors.map((c) => c.toJson()).toList()),
      );
    } catch (_) {}
  }

  /// Validates and registers any user-supplied Stremio-protocol `manifest.json` addon URL.
  Future<({VideoSourceConnector? connector, String? error})> addStremioAddon(
    String rawManifestUrl, {
    http.Client? client,
  }) async {
    var clean = rawManifestUrl.trim();
    if (clean.toLowerCase().startsWith('stremio://')) {
      clean = 'https://${clean.substring('stremio://'.length)}';
    }
    if (!isValidHttpBaseUrl(clean)) {
      return (connector: null, error: 'Enter a valid http:// or https:// URL.');
    }
    final manifestUrl = clean.toLowerCase().endsWith('/manifest.json')
        ? clean
        : '${_normalizeBaseUrl(clean)}/manifest.json';

    final ownClient = client == null;
    final c = client ?? http.Client();
    try {
      final resp = await c
          .get(Uri.parse(manifestUrl))
          .timeout(const Duration(seconds: 8));
      if (resp.statusCode != 200) {
        return (
          connector: null,
          error: 'Manifest check failed (HTTP ${resp.statusCode}).',
        );
      }
      final decoded = jsonDecode(resp.body);
      if (decoded is! Map) {
        return (connector: null, error: 'Invalid manifest JSON.');
      }
      final name = decoded['name']?.toString().trim();
      final resources = decoded['resources'];
      var supportsStream = false;
      if (resources is List) {
        for (final r in resources) {
          if (r == 'stream' || (r is Map && r['name'] == 'stream')) {
            supportsStream = true;
            break;
          }
        }
      }
      if (!supportsStream) {
        return (
          connector: null,
          error: 'This manifest does not advertise a "stream" resource.',
        );
      }
      final baseUrl = _normalizeBaseUrl(
        manifestUrl.replaceFirst(
          RegExp(r'/manifest\.json$', caseSensitive: false),
          '',
        ),
      );
      final connector = VideoSourceConnector(
        id: 'stremio_${baseUrl.hashCode.abs()}',
        name: (name != null && name.isNotEmpty) ? name : Uri.parse(baseUrl).host,
        type: VideoConnectorType.stremioAddon,
        baseUrl: baseUrl,
      );
      _upsert(connector);
      await _save();
      return (connector: connector, error: null);
    } catch (e) {
      return (connector: null, error: 'Could not reach manifest: $e');
    } finally {
      if (ownClient) c.close();
    }
  }

  Future<({VideoSourceConnector? connector, String? error})> addJellyfinServer({
    required String name,
    required String baseUrl,
    String? apiKey,
  }) async {
    if (!isValidHttpBaseUrl(baseUrl)) {
      return (connector: null, error: 'Enter a valid server http(s) URL.');
    }
    final cleanBase = _normalizeBaseUrl(baseUrl);
    final label = name.trim().isNotEmpty
        ? name.trim()
        : 'Jellyfin (${Uri.parse(cleanBase).host})';
    final connector = VideoSourceConnector(
      id: 'jf_${cleanBase.hashCode.abs()}',
      name: label,
      type: VideoConnectorType.jellyfin,
      baseUrl: cleanBase,
      apiKeyOrToken: apiKey?.trim().isEmpty == true ? null : apiKey?.trim(),
    );
    _upsert(connector);
    await _save();
    return (connector: connector, error: null);
  }

  Future<({VideoSourceConnector? connector, String? error})> addCompanionServer({
    required String name,
    required String baseUrl,
    required String token,
  }) async {
    if (!isValidHttpBaseUrl(baseUrl)) {
      return (connector: null, error: 'Enter a valid Companion http(s) URL.');
    }
    if (token.trim().isEmpty) {
      return (connector: null, error: 'Companion Bearer token is required.');
    }
    final cleanBase = _normalizeBaseUrl(baseUrl);
    final label = name.trim().isNotEmpty
        ? name.trim()
        : 'PC Companion (${Uri.parse(cleanBase).host})';
    final connector = VideoSourceConnector(
      id: 'comp_${cleanBase.hashCode.abs()}',
      name: label,
      type: VideoConnectorType.companion,
      baseUrl: cleanBase,
      apiKeyOrToken: token.trim(),
    );
    _upsert(connector);
    await _save();
    return (connector: connector, error: null);
  }

  void _upsert(VideoSourceConnector next) {
    final idx = _connectors.indexWhere(
      (c) => c.baseUrl.toLowerCase() == next.baseUrl.toLowerCase() &&
          c.type == next.type,
    );
    if (idx >= 0) {
      _connectors[idx] = next;
    } else {
      _connectors.add(next);
    }
  }

  Future<void> toggleConnector(String id, bool enabled) async {
    final idx = _connectors.indexWhere((c) => c.id == id);
    if (idx < 0) return;
    _connectors[idx] = _connectors[idx].copyWith(enabled: enabled);
    await _save();
  }

  Future<void> removeConnector(String id) async {
    final before = _connectors.length;
    _connectors.removeWhere((c) => c.id == id);
    if (_connectors.length != before) {
      await _save();
    }
  }
}

/// Resolution request describing a movie, series episode, or open cinema title.
class VideoResolutionQuery {
  final String title;
  final String? imdbId;
  final bool isSeries;
  final int? season;
  final int? episode;
  final String? episodeCode;
  final int? year;
  final String? archiveIdentifier;
  final String? directHintUrl;

  const VideoResolutionQuery({
    required this.title,
    this.imdbId,
    this.isSeries = false,
    this.season,
    this.episode,
    this.episodeCode,
    this.year,
    this.archiveIdentifier,
    this.directHintUrl,
  });

  ({int season, int episode})? get parsedEpisode {
    if (season != null && episode != null) {
      return (season: season!, episode: episode!);
    }
    final raw = episodeCode;
    if (raw == null || raw.isEmpty) return null;
    final m = RegExp(r'S(\d{1,2})E(\d{1,3})', caseSensitive: false)
        .firstMatch(raw);
    if (m == null) return null;
    final s = int.tryParse(m.group(1)!);
    final e = int.tryParse(m.group(2)!);
    if (s == null || e == null) return null;
    return (season: s, episode: e);
  }

  String? get normalizedEpisodeCode {
    final ep = parsedEpisode;
    if (ep != null) {
      return 'S${ep.season.toString().padLeft(2, '0')}E${ep.episode.toString().padLeft(2, '0')}';
    }
    return episodeCode?.toUpperCase();
  }

  String get cacheKey => [
        title.trim().toLowerCase(),
        imdbId?.toLowerCase() ?? '',
        isSeries ? 'tv' : 'mv',
        normalizedEpisodeCode ?? '',
        year?.toString() ?? '',
        archiveIdentifier ?? '',
        directHintUrl ?? '',
      ].join('|');
}

/// A real, HEAD/Range-verified downloadable video file attached to a Discover card.
class VerifiedDownloadOffer {
  final String url;
  final String sourceName;
  final String filename;
  final int? sizeBytes;
  final int? height;
  final String? codec;
  final bool supportsRange;
  final bool verified;
  final Map<String, String> headers;
  final bool withinBudget;

  const VerifiedDownloadOffer({
    required this.url,
    required this.sourceName,
    required this.filename,
    this.sizeBytes,
    this.height,
    this.codec,
    this.supportsRange = false,
    this.verified = true,
    this.headers = const {},
    this.withinBudget = true,
  });

  String get sizeLabel {
    final b = sizeBytes;
    if (b == null || b <= 0) return '';
    if (b < 1024 * 1024) {
      return '${(b / 1024).toStringAsFixed(0)} KB';
    }
    if (b < 1024 * 1024 * 1024) {
      return '${(b / (1024 * 1024)).toStringAsFixed(0)} MB';
    }
    return '${(b / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }

  String get qualityLabel {
    final parts = <String>[];
    if (height != null && height! > 0) parts.add('${height}p');
    if (codec != null && codec!.isNotEmpty) parts.add(codec!);
    if (parts.isEmpty) {
      final dot = filename.lastIndexOf('.');
      if (dot >= 0 && dot < filename.length - 1) {
        return filename.substring(dot + 1).toUpperCase();
      }
      return 'MP4';
    }
    return parts.join(' ');
  }

  String get compactLabel {
    final parts = <String>[];
    if (sizeLabel.isNotEmpty) parts.add(sizeLabel);
    if (qualityLabel.isNotEmpty) parts.add(qualityLabel);
    return parts.isEmpty ? 'Direct Video' : parts.join(' · ');
  }
}

class VideoResolutionResult {
  final VideoResolutionQuery query;
  final List<VerifiedDownloadOffer> offers;
  final bool fromCache;
  final int checkedSourcesCount;

  const VideoResolutionResult({
    required this.query,
    required this.offers,
    this.fromCache = false,
    this.checkedSourcesCount = 0,
  });

  VerifiedDownloadOffer? get bestOffer =>
      offers.isEmpty ? null : offers.first;
}

class _CachedResolutionEntry {
  final VideoResolutionResult result;
  final DateTime expiresAt;
  const _CachedResolutionEntry(this.result, this.expiresAt);
}

class _UnverifiedCandidate {
  final String url;
  final String sourceName;
  final String? suggestedFilename;
  final int? hintedSizeBytes;
  final int? height;
  final String? codec;
  final Map<String, String> headers;

  const _UnverifiedCandidate({
    required this.url,
    required this.sourceName,
    this.suggestedFilename,
    this.hintedSizeBytes,
    this.height,
    this.codec,
    this.headers = const {},
  });
}

/// Resolves, verifies via HTTP HEAD/Range, and ranks real direct-download video
/// URLs in the background across built-in open archives, user RSS feeds,
/// Jellyfin/Emby servers, Makaw Desktop Companion, and Stremio addons.
class VideoDownloadResolver {
  static const int episodeTargetBytes = 200 * 1024 * 1024;
  static const int movieTargetBytes = 400 * 1024 * 1024;
  static const Duration probeTimeout = Duration(seconds: 12);
  static const Duration cacheTtl = Duration(minutes: 15);
  static const int maxConcurrentProbes = 3;

  final http.Client _client;
  final VideoConnectorRegistry _connectors;
  final VideoFeedRegistryService _feedRegistry;

  final Map<String, _CachedResolutionEntry> _cache = {};
  final Map<String, Future<VideoResolutionResult>> _inFlight = {};
  final Map<String, ({List<VideoCatalogItem> items, DateTime expiresAt})>
      _rssCache = {};

  VideoDownloadResolver({
    http.Client? client,
    VideoConnectorRegistry? connectors,
    VideoFeedRegistryService? feedRegistry,
  })  : _client = client ?? http.Client(),
        _connectors = connectors ?? VideoConnectorRegistry.instance,
        _feedRegistry = feedRegistry ?? VideoFeedRegistryService.instance;

  void close() => _client.close();

  void clearCache() {
    _cache.clear();
    _rssCache.clear();
  }

  /// Resolves and verifies direct downloadable offers for [query].
  Future<VideoResolutionResult> resolve(
    VideoResolutionQuery query, {
    bool forceRefresh = false,
  }) async {
    if (OnlineSubtitleService.isBlockedQuery(query.title)) {
      return VideoResolutionResult(query: query, offers: const []);
    }

    final rssKey = _feedRegistry.feedUrls.join(',');
    final fullKey = '${query.cacheKey}|rev=${_connectors.revision}|rss=$rssKey';

    if (!forceRefresh) {
      final hit = _cache[fullKey];
      if (hit != null && hit.expiresAt.isAfter(DateTime.now())) {
        return VideoResolutionResult(
          query: query,
          offers: hit.result.offers,
          fromCache: true,
          checkedSourcesCount: hit.result.checkedSourcesCount,
        );
      }
      final pending = _inFlight[fullKey];
      if (pending != null) return pending;
    }

    final fut = _resolveUncached(query);
    _inFlight[fullKey] = fut;
    try {
      final res = await fut;
      _cache[fullKey] =
          _CachedResolutionEntry(res, DateTime.now().add(cacheTtl));
      return res;
    } finally {
      _inFlight.remove(fullKey);
    }
  }

  Future<VideoResolutionResult> _resolveUncached(
    VideoResolutionQuery query,
  ) async {
    final candidates = <_UnverifiedCandidate>[];
    var checkedSources = 0;

    final enabled = _connectors.enabledConnectors;
    final stremioAddons = enabled
        .where((c) => c.type == VideoConnectorType.stremioAddon)
        .toList();
    final jellyfinServers =
        enabled.where((c) => c.type == VideoConnectorType.jellyfin).toList();
    final companionServers =
        enabled.where((c) => c.type == VideoConnectorType.companion).toList();

    final tasks = <Future<void>>[];

    if (query.directHintUrl != null &&
        VideoConnectorRegistry.isValidHttpBaseUrl(query.directHintUrl!)) {
      checkedSources++;
      candidates.add(
        _UnverifiedCandidate(
          url: query.directHintUrl!.trim(),
          sourceName: 'Direct Link',
        ),
      );
    }

    if (query.archiveIdentifier != null &&
        query.archiveIdentifier!.trim().isNotEmpty) {
      checkedSources++;
      tasks.add(() async {
        candidates.addAll(
          await _fetchArchiveMetadataCandidates(
            query.archiveIdentifier!.trim(),
            sourceName: 'Internet Archive',
          ),
        );
      }());
    } else if (!query.isSeries &&
        query.directHintUrl == null &&
        (query.year == null || query.year! <= 1985)) {
      checkedSources++;
      tasks.add(() async {
        candidates.addAll(await _searchPublicDomainArchiveMovie(query));
      }());
    }

    if (_feedRegistry.feedUrls.isNotEmpty) {
      checkedSources += _feedRegistry.feedUrls.length;
      tasks.add(() async {
        candidates.addAll(await _collectRssCandidates(query));
      }());
    }

    for (final jf in jellyfinServers) {
      checkedSources++;
      tasks.add(() async {
        candidates.addAll(await _collectJellyfinCandidates(jf, query));
      }());
    }

    for (final comp in companionServers) {
      checkedSources++;
      tasks.add(() async {
        candidates.addAll(await _collectCompanionCandidates(comp, query));
      }());
    }

    if (stremioAddons.isNotEmpty) {
      checkedSources += stremioAddons.length;
      tasks.add(() async {
        final imdb = (query.imdbId != null && query.imdbId!.startsWith('tt'))
            ? query.imdbId!
            : await _lookupImdbId(query);
        if (imdb == null) return;
        await Future.wait(
          stremioAddons.map((addon) async {
            candidates.addAll(
              await _collectStremioAddonCandidates(addon, query, imdb),
            );
          }),
        );
      }());
    }

    await Future.wait(tasks);

    // Deduplicate URLs before running bounded HEAD verification.
    final deduped = <String, _UnverifiedCandidate>{};
    for (final cand in candidates) {
      if (!VideoConnectorRegistry.isValidHttpBaseUrl(cand.url)) continue;
      deduped.putIfAbsent(cand.url, () => cand);
    }

    final limited = deduped.values.take(10).toList(growable: false);
    final verified = await _verifyInBoundedPool(limited, query);
    final ranked = rankOffers(verified, isSeries: query.isSeries);

    return VideoResolutionResult(
      query: query,
      offers: ranked,
      checkedSourcesCount: checkedSources,
    );
  }

  Future<List<VerifiedDownloadOffer>> _verifyInBoundedPool(
    List<_UnverifiedCandidate> candidates,
    VideoResolutionQuery query,
  ) async {
    if (candidates.isEmpty) return const [];
    final results = <VerifiedDownloadOffer>[];
    var cursor = 0;

    Future<void> worker() async {
      while (true) {
        if (cursor >= candidates.length) return;
        final item = candidates[cursor++];
        final offer = await _verifyCandidate(item, query);
        if (offer != null) results.add(offer);
      }
    }

    final workerCount = candidates.length < maxConcurrentProbes
        ? candidates.length
        : maxConcurrentProbes;
    await Future.wait(List.generate(workerCount, (_) => worker()));
    return results;
  }

  /// Verifies that [candidate] resolves to a real direct media stream (never
  /// an HTML/CAPTCHA interstitial) using `HEAD`, with a 1-byte `Range` GET
  /// fallback when the origin replies `405` or `501`.
  Future<VerifiedDownloadOffer?> _verifyCandidate(
    _UnverifiedCandidate candidate,
    VideoResolutionQuery query,
  ) async {
    final uri = Uri.tryParse(candidate.url);
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      return null;
    }

    try {
      var headResp = await _client
          .head(uri, headers: candidate.headers)
          .timeout(probeTimeout);
      var status = headResp.statusCode;
      var respHeaders = headResp.headers;

      if (status == 405 || status == 501) {
        final req = http.Request('GET', uri);
        req.headers.addAll(candidate.headers);
        req.headers['Range'] = 'bytes=0-0';
        final streamed = await _client.send(req).timeout(probeTimeout);
        status = streamed.statusCode;
        respHeaders = streamed.headers;
        await streamed.stream.drain<void>().catchError((_) {});
      }

      if (status < 200 || status >= 300) return null;

      final contentType = (respHeaders['content-type'] ?? '').toLowerCase();
      if (_isNonMediaContentType(contentType)) return null;

      final looksLikeMedia = contentType.startsWith('video/') ||
          contentType.contains('octet-stream') ||
          contentType.contains('matroska') ||
          _hasVideoExtension(uri.path) ||
          _hasVideoExtension(candidate.suggestedFilename ?? '');
      if (!looksLikeMedia) return null;

      final lenFromHeader = _parseSizeFromHeaders(respHeaders);
      final effectiveSize = lenFromHeader ?? candidate.hintedSizeBytes;
      final acceptRanges =
          (respHeaders['accept-ranges'] ?? '').toLowerCase();
      final supportsRange =
          status == 206 || acceptRanges.contains('bytes');

      final rawExt = _pickExtension(
        urlPath: uri.path,
        suggestedFilename: candidate.suggestedFilename,
        contentType: contentType,
      );
      final targetBudget =
          query.isSeries ? episodeTargetBytes : movieTargetBytes;
      final withinBudget =
          effectiveSize == null || effectiveSize <= targetBudget;

      final filename = suggestTargetFilename(
        query,
        serverFilename: _extractFilenameFromDisposition(
              respHeaders['content-disposition'],
            ) ??
            candidate.suggestedFilename,
        height: candidate.height,
        extension: rawExt,
      );

      return VerifiedDownloadOffer(
        url: candidate.url,
        sourceName: candidate.sourceName,
        filename: filename,
        sizeBytes: effectiveSize,
        height: candidate.height,
        codec: candidate.codec,
        supportsRange: supportsRange,
        verified: true,
        headers: candidate.headers,
        withinBudget: withinBudget,
      );
    } catch (_) {
      return null;
    }
  }

  /// Flexible ranking: prefers verified files inside budget (720p/1080p HEVC
  /// highest), while ALWAYS preserving verified larger/alternative files ranked
  /// sensibly so no valid direct download is ever dropped just for size.
  static List<VerifiedDownloadOffer> rankOffers(
    List<VerifiedDownloadOffer> offers, {
    required bool isSeries,
  }) {
    if (offers.length <= 1) return List<VerifiedDownloadOffer>.from(offers);
    final target = isSeries ? episodeTargetBytes : movieTargetBytes;

    int score(VerifiedDownloadOffer o) {
      var pts = 0;
      if (o.verified) pts += 10000;
      if (o.supportsRange) pts += 200;

      final codec = (o.codec ?? '').toLowerCase();
      if (codec.contains('hevc') || codec.contains('265') || codec.contains('av1')) {
        pts += 600;
      } else if (codec.contains('264')) {
        pts += 200;
      }

      switch (o.height) {
        case 720:
          pts += 800;
          break;
        case 1080:
          pts += 750;
          break;
        case 480:
          pts += 450;
          break;
        case 360:
        case 240:
          pts += 150;
          break;
        default:
          pts += (o.height != null && o.height! > 1080) ? 500 : 250;
      }

      final size = o.sizeBytes;
      if (size != null && size > 0) {
        if (size <= target) {
          pts += 4000;
          pts += ((size / target) * 120).round();
        } else {
          final excessMb = (size - target) / (1024 * 1024);
          pts -= (excessMb * 1.5).round().clamp(1, 3500);
        }
      }
      return pts;
    }

    final sorted = List<VerifiedDownloadOffer>.from(offers);
    sorted.sort((a, b) => score(b).compareTo(score(a)));
    return sorted;
  }

  static String suggestTargetFilename(
    VideoResolutionQuery query, {
    String? serverFilename,
    int? height,
    String extension = '.mp4',
  }) {
    final cleanTitle = query.title
        .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    final safeBase = cleanTitle.isNotEmpty ? cleanTitle : 'Video';
    final ep = query.normalizedEpisodeCode;
    final resTag = (height != null && height > 0) ? ' ${height}p' : '';
    final ext = extension.startsWith('.') ? extension : '.$extension';
    if (query.isSeries && ep != null && ep.isNotEmpty) {
      return '$safeBase - $ep$resTag$ext';
    }
    if (query.year != null && !safeBase.contains('${query.year}')) {
      return '$safeBase (${query.year})$resTag$ext';
    }
    return '$safeBase$resTag$ext';
  }

  // ── Built-in Provider 1: Internet Archive Direct Metadata API ──────────────

  Future<List<_UnverifiedCandidate>> _fetchArchiveMetadataCandidates(
    String identifier, {
    required String sourceName,
  }) async {
    try {
      final resp = await _client
          .get(Uri.parse('https://archive.org/metadata/${Uri.encodeComponent(identifier)}'))
          .timeout(probeTimeout);
      if (resp.statusCode != 200) return const [];
      final decoded = jsonDecode(resp.body);
      if (decoded is! Map) return const [];
      final files = decoded['files'];
      if (files is! List) return const [];

      final out = <_UnverifiedCandidate>[];
      for (final raw in files) {
        if (raw is! Map) continue;
        final name = raw['name']?.toString() ?? '';
        if (!_hasVideoExtension(name)) continue;
        if (name.toLowerCase().contains('.thumbs/') ||
            name.toLowerCase().endsWith('_archive.torrent')) {
          continue;
        }
        final encodedSegments =
            name.split('/').map(Uri.encodeComponent).join('/');
        final url =
            'https://archive.org/download/${Uri.encodeComponent(identifier)}/$encodedSegments';
        final sizeBytes = int.tryParse(raw['size']?.toString() ?? '');
        final height = int.tryParse(raw['height']?.toString() ?? '') ??
            _extractHeightFromText(name);
        final fmt = (raw['format']?.toString() ?? '').toLowerCase();
        String? codec;
        if (fmt.contains('h.265') || name.toLowerCase().contains('hevc')) {
          codec = 'HEVC';
        } else if (fmt.contains('h.264') || fmt.contains('mpeg4')) {
          codec = 'H.264';
        }
        out.add(
          _UnverifiedCandidate(
            url: url,
            sourceName: sourceName,
            suggestedFilename: name.split('/').last,
            hintedSizeBytes: sizeBytes,
            height: height,
            codec: codec,
          ),
        );
      }
      // Prefer modern containers (.mp4/.m4v/.mkv/.webm) over legacy .ogv,
      // then <= 400 MB budget, then highest resolution descending.
      int containerRank(String u) {
        final lower = u.toLowerCase();
        if (lower.endsWith('.mp4') ||
            lower.endsWith('.m4v') ||
            lower.endsWith('.mkv') ||
            lower.endsWith('.webm')) {
          return 0;
        }
        return 1;
      }

      out.sort((a, b) {
        final cDiff = containerRank(a.url).compareTo(containerRank(b.url));
        if (cDiff != 0) return cDiff;
        final aOk = (a.hintedSizeBytes ?? 0) <= movieTargetBytes ? 0 : 1;
        final bOk = (b.hintedSizeBytes ?? 0) <= movieTargetBytes ? 0 : 1;
        if (aOk != bOk) return aOk.compareTo(bOk);
        return (b.height ?? 0).compareTo(a.height ?? 0);
      });
      return out.take(3).toList(growable: false);
    } catch (_) {
      return const [];
    }
  }

  Future<List<_UnverifiedCandidate>> _searchPublicDomainArchiveMovie(
    VideoResolutionQuery query,
  ) async {
    final normQuery = _normalizeTitleForMatch(query.title);
    if (normQuery.length < 3) return const [];
    try {
      final qStr =
          'title:("${query.title.replaceAll('"', '')}") AND mediatype:(movies)';
      final uri = Uri.https('archive.org', '/advancedsearch.php', {
        'q': qStr,
        'fl[]': ['identifier', 'title', 'year'],
        'rows': '3',
        'output': 'json',
      });
      final resp = await _client.get(uri).timeout(probeTimeout);
      if (resp.statusCode != 200) return const [];
      final decoded = jsonDecode(resp.body);
      final docs = decoded is Map
          ? (decoded['response'] is Map ? decoded['response']['docs'] : null)
          : null;
      if (docs is! List) return const [];
      for (final d in docs) {
        if (d is! Map) continue;
        final id = d['identifier']?.toString() ?? '';
        final title = d['title']?.toString() ?? '';
        if (id.isEmpty || _normalizeTitleForMatch(title) != normQuery) {
          continue;
        }
        if (query.year != null) {
          final dy = int.tryParse(d['year']?.toString() ?? '');
          if (dy != null && (dy - query.year!).abs() > 2) continue;
        }
        return _fetchArchiveMetadataCandidates(id, sourceName: 'Internet Archive');
      }
    } catch (_) {}
    return const [];
  }

  // ── User Connector 2: RSS / Atom Video Feeds ──────────────────────────────

  Future<List<_UnverifiedCandidate>> _collectRssCandidates(
    VideoResolutionQuery query,
  ) async {
    final normTitle = _normalizeTitleForMatch(query.title);
    final normEp = query.normalizedEpisodeCode?.toLowerCase();
    final out = <_UnverifiedCandidate>[];

    for (final feedUrl in _feedRegistry.feedUrls) {
      try {
        var cached = _rssCache[feedUrl];
        List<VideoCatalogItem> items;
        if (cached != null && cached.expiresAt.isAfter(DateTime.now())) {
          items = cached.items;
        } else {
          final resp = await _client
              .get(Uri.parse(feedUrl))
              .timeout(probeTimeout);
          if (resp.statusCode != 200) continue;
          items = RssVideoFeedParser.parseXml(
            resp.body,
            sourceName: Uri.parse(feedUrl).host,
          );
          _rssCache[feedUrl] = (
            items: items,
            expiresAt: DateTime.now().add(const Duration(minutes: 5)),
          );
        }
        for (final ep in items) {
          final lower = ep.title.toLowerCase();
          final normItem = _normalizeTitleForMatch(ep.title);
          if (!normItem.contains(normTitle)) continue;
          if (query.isSeries && normEp != null && !lower.contains(normEp)) {
            continue;
          }
          out.add(
            _UnverifiedCandidate(
              url: ep.url,
              sourceName: ep.sourceName,
              suggestedFilename: ep.title,
              height: _extractHeightFromText(ep.title),
              codec: _extractCodecFromText(ep.title),
            ),
          );
        }
      } catch (_) {}
    }
    return out;
  }

  // ── User Connector 3: Personal Jellyfin / Emby Server ─────────────────────

  Future<List<_UnverifiedCandidate>> _collectJellyfinCandidates(
    VideoSourceConnector connector,
    VideoResolutionQuery query,
  ) async {
    final token = connector.apiKeyOrToken ?? '';
    final out = <_UnverifiedCandidate>[];
    try {
      final params = <String, String>{
        'SearchTerm': query.title,
        'Recursive': 'true',
        'IncludeItemTypes': query.isSeries ? 'Episode' : 'Movie',
        'Fields': 'MediaSources,ProviderIds',
        'Limit': '12',
        if (token.isNotEmpty) 'api_key': token,
      };
      final searchUri = Uri.parse('${connector.baseUrl}/Items')
          .replace(queryParameters: params);
      final resp = await _client
          .get(
            searchUri,
            headers: token.isNotEmpty ? {'X-Emby-Token': token} : const {},
          )
          .timeout(probeTimeout);
      if (resp.statusCode != 200) return const [];
      final decoded = jsonDecode(resp.body);
      final items = decoded is Map ? decoded['Items'] : null;
      if (items is! List) return const [];

      final normTitle = _normalizeTitleForMatch(query.title);
      final ep = query.parsedEpisode;

      for (final raw in items) {
        if (raw is! Map) continue;
        final id = raw['Id']?.toString() ?? '';
        if (id.isEmpty) continue;
        final itemName = _normalizeTitleForMatch(raw['Name']?.toString() ?? '');
        final seriesName =
            _normalizeTitleForMatch(raw['SeriesName']?.toString() ?? '');
        final imdb = (raw['ProviderIds'] is Map)
            ? raw['ProviderIds']['Imdb']?.toString()
            : null;
        if (query.isSeries && ep != null) {
          final sIdx = raw['ParentIndexNumber'];
          final eIdx = raw['IndexNumber'];
          if (sIdx != ep.season || eIdx != ep.episode) continue;
          if (seriesName.isNotEmpty && !seriesName.contains(normTitle)) {
            continue;
          }
        } else {
          final imdbMatches = query.imdbId != null && imdb == query.imdbId;
          if (!imdbMatches && !itemName.contains(normTitle)) continue;
        }

        final sources = raw['MediaSources'];
        int? sizeBytes;
        int? height;
        String? codec;
        if (sources is List && sources.isNotEmpty && sources.first is Map) {
          final src = sources.first as Map;
          if (src['Size'] is num) sizeBytes = (src['Size'] as num).toInt();
          final streams = src['MediaStreams'];
          if (streams is List) {
            for (final st in streams) {
              if (st is Map && st['Type'] == 'Video') {
                if (st['Height'] is num) height = (st['Height'] as num).toInt();
                codec = st['Codec']?.toString().toUpperCase();
                break;
              }
            }
          }
        }
        final streamUri = Uri.parse('${connector.baseUrl}/Videos/$id/stream')
            .replace(queryParameters: {
          'static': 'true',
          if (token.isNotEmpty) 'api_key': token,
        });
        out.add(
          _UnverifiedCandidate(
            url: streamUri.toString(),
            sourceName: connector.name,
            suggestedFilename: raw['Name']?.toString(),
            hintedSizeBytes: sizeBytes,
            height: height,
            codec: codec,
            headers: token.isNotEmpty ? {'X-Emby-Token': token} : const {},
          ),
        );
      }
    } catch (_) {}
    return out;
  }

  // ── User Connector 4: Makaw Desktop Companion (`CN0`) ─────────────────────

  Future<List<_UnverifiedCandidate>> _collectCompanionCandidates(
    VideoSourceConnector connector,
    VideoResolutionQuery query,
  ) async {
    final token = connector.apiKeyOrToken ?? '';
    if (token.isEmpty) return const [];
    final out = <_UnverifiedCandidate>[];
    try {
      final headers = {'Authorization': 'Bearer $token'};
      final resp = await _client
          .get(Uri.parse('${connector.baseUrl}/v1/media/list'), headers: headers)
          .timeout(probeTimeout);
      if (resp.statusCode != 200) return const [];
      final decoded = jsonDecode(resp.body);
      final files = decoded is Map ? decoded['files'] : decoded;
      if (files is! List) return const [];

      final normTitle = _normalizeTitleForMatch(query.title);
      final normEp = query.normalizedEpisodeCode?.toLowerCase();

      for (final raw in files) {
        if (raw is! Map) continue;
        final path = raw['path']?.toString() ?? '';
        final name = raw['name']?.toString() ?? path.split('/').last;
        if (!_hasVideoExtension(name)) continue;
        if (!_normalizeTitleForMatch(name).contains(normTitle)) continue;
        if (query.isSeries &&
            normEp != null &&
            !name.toLowerCase().contains(normEp)) {
          continue;
        }
        final sizeBytes = raw['size'] is num ? (raw['size'] as num).toInt() : null;
        final streamUrl = Uri.parse('${connector.baseUrl}/v1/media/stream')
            .replace(queryParameters: {'path': path})
            .toString();
        out.add(
          _UnverifiedCandidate(
            url: streamUrl,
            sourceName: connector.name,
            suggestedFilename: name,
            hintedSizeBytes: sizeBytes,
            height: _extractHeightFromText(name),
            codec: _extractCodecFromText(name),
            headers: headers,
          ),
        );
      }
    } catch (_) {}
    return out;
  }

  // ── User Connector 5: Stremio-Protocol HTTP Stream Addons ─────────────────

  Future<String?> _lookupImdbId(VideoResolutionQuery query) async {
    try {
      final type = query.isSeries ? 'series' : 'movie';
      final url = Uri.parse(
        'https://v3-cinemeta.strem.io/catalog/$type/top/search=${Uri.encodeComponent(query.title)}.json',
      );
      final resp = await _client.get(url).timeout(probeTimeout);
      if (resp.statusCode != 200) return null;
      final decoded = jsonDecode(resp.body);
      final metas = decoded is Map ? decoded['metas'] : null;
      if (metas is! List || metas.isEmpty) return null;
      final normTarget = _normalizeTitleForMatch(query.title);
      for (final m in metas) {
        if (m is! Map) continue;
        final id = m['id']?.toString() ?? '';
        final name = m['name']?.toString() ?? '';
        if (id.startsWith('tt') && _normalizeTitleForMatch(name) == normTarget) {
          return id;
        }
      }
      final firstId = metas.first is Map ? metas.first['id']?.toString() : null;
      return (firstId != null && firstId.startsWith('tt')) ? firstId : null;
    } catch (_) {
      return null;
    }
  }

  Future<List<_UnverifiedCandidate>> _collectStremioAddonCandidates(
    VideoSourceConnector addon,
    VideoResolutionQuery query,
    String imdbId,
  ) async {
    final ep = query.parsedEpisode;
    final streamUrl = (query.isSeries && ep != null)
        ? '${addon.baseUrl}/stream/series/$imdbId:${ep.season}:${ep.episode}.json'
        : '${addon.baseUrl}/stream/movie/$imdbId.json';
    try {
      final resp = await _client
          .get(Uri.parse(streamUrl))
          .timeout(probeTimeout);
      if (resp.statusCode != 200) return const [];
      final decoded = jsonDecode(resp.body);
      final streams = decoded is Map ? decoded['streams'] : null;
      if (streams is! List) return const [];

      final out = <_UnverifiedCandidate>[];
      for (final raw in streams) {
        if (raw is! Map) continue;
        final url = raw['url']?.toString().trim() ?? '';
        if (!VideoConnectorRegistry.isValidHttpBaseUrl(url)) continue;

        final hints = raw['behaviorHints'] is Map
            ? Map<String, dynamic>.from(raw['behaviorHints'] as Map)
            : const <String, dynamic>{};
        final labelText =
            '${raw['name'] ?? ''} ${raw['title'] ?? ''} ${raw['description'] ?? ''} ${hints['filename'] ?? ''}';
        final hintedSize = (hints['videoSize'] is num)
            ? (hints['videoSize'] as num).toInt()
            : _extractSizeFromText(labelText);
        final headers = <String, String>{};
        final proxyHeaders = hints['proxyHeaders'];
        if (proxyHeaders is Map && proxyHeaders['request'] is Map) {
          final reqMap = proxyHeaders['request'] as Map;
          for (final e in reqMap.entries) {
            if (e.key != null && e.value != null) {
              headers[e.key.toString()] = e.value.toString();
            }
          }
        }
        out.add(
          _UnverifiedCandidate(
            url: url,
            sourceName: addon.name,
            suggestedFilename: hints['filename']?.toString(),
            hintedSizeBytes: hintedSize,
            height: _extractHeightFromText(labelText),
            codec: _extractCodecFromText(labelText),
            headers: headers,
          ),
        );
      }
      return out.take(6).toList(growable: false);
    } catch (_) {
      return const [];
    }
  }

  // ── Pure-Dart Parsing Helpers ─────────────────────────────────────────────

  static bool _isNonMediaContentType(String contentType) {
    if (contentType.isEmpty) return false;
    return contentType.contains('text/html') ||
        contentType.contains('application/xhtml') ||
        contentType.contains('text/plain') ||
        contentType.contains('application/json') ||
        contentType.contains('application/xml');
  }

  static bool _hasVideoExtension(String pathOrName) {
    final lower = pathOrName.toLowerCase();
    return lower.endsWith('.mp4') ||
        lower.endsWith('.mkv') ||
        lower.endsWith('.m4v') ||
        lower.endsWith('.webm') ||
        lower.endsWith('.mov') ||
        lower.endsWith('.avi');
  }

  static int? _parseSizeFromHeaders(Map<String, String> headers) {
    final range = headers['content-range'];
    if (range != null) {
      final m = RegExp(r'/(\d+)\s*$').firstMatch(range);
      if (m != null) return int.tryParse(m.group(1)!);
    }
    final len = headers['content-length'];
    if (len != null) return int.tryParse(len.trim());
    return null;
  }

  static String _pickExtension({
    required String urlPath,
    String? suggestedFilename,
    required String contentType,
  }) {
    for (final src in [suggestedFilename ?? '', urlPath]) {
      final m = RegExp(r'\.(mp4|mkv|m4v|webm|mov|avi)$', caseSensitive: false)
          .firstMatch(src);
      if (m != null) return '.${m.group(1)!.toLowerCase()}';
    }
    if (contentType.contains('matroska')) return '.mkv';
    if (contentType.contains('webm')) return '.webm';
    return '.mp4';
  }

  static String? _extractFilenameFromDisposition(String? header) {
    if (header == null || header.isEmpty) return null;
    final m = RegExp(r'filename="?([^";]+)"?', caseSensitive: false)
        .firstMatch(header);
    return m?.group(1)?.trim();
  }

  static int? _extractHeightFromText(String text) {
    final m = RegExp(r'(2160|1080|720|480|360)p', caseSensitive: false)
        .firstMatch(text);
    if (m != null) return int.tryParse(m.group(1)!);
    if (RegExp(r'\b4k\b', caseSensitive: false).hasMatch(text)) return 2160;
    return null;
  }

  static String? _extractCodecFromText(String text) {
    final lower = text.toLowerCase();
    if (lower.contains('hevc') ||
        lower.contains('x265') ||
        lower.contains('h265') ||
        lower.contains('h.265')) {
      return 'HEVC';
    }
    if (lower.contains('av1')) return 'AV1';
    if (lower.contains('x264') ||
        lower.contains('h264') ||
        lower.contains('h.264')) {
      return 'H.264';
    }
    return null;
  }

  static int? _extractSizeFromText(String text) {
    final gbMatch = RegExp(r'(\d+(?:\.\d+)?)\s*gb\b', caseSensitive: false)
        .firstMatch(text);
    if (gbMatch != null) {
      final val = double.tryParse(gbMatch.group(1)!);
      if (val != null) return (val * 1024 * 1024 * 1024).round();
    }
    final mbMatch = RegExp(r'(\d+(?:\.\d+)?)\s*mb\b', caseSensitive: false)
        .firstMatch(text);
    if (mbMatch != null) {
      final val = double.tryParse(mbMatch.group(1)!);
      if (val != null) return (val * 1024 * 1024).round();
    }
    return null;
  }

  static String _normalizeTitleForMatch(String raw) {
    return raw
        .toLowerCase()
        .replaceAll(RegExp(r'\.(mp4|mkv|m4v|webm|mov|avi)$'), '')
        .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
        .trim();
  }
}
