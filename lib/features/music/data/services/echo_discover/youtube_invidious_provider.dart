import 'dart:convert';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:http/http.dart' as http;

import 'echo_catalog.dart';

/// TEMPORARY QA SOURCE — owner-directed 2026-12-22, remove before any
/// store submission (see COORDINATION Dec 22 removal checklist).
///
/// YouTube catalog access via a public Invidious instance: trending,
/// search (videos + playlists), playlist expansion, and adaptive audio
/// stream URLs for in-app playback and MP3 download (opus/AAC tracks are
/// transcoded to MP3 by `EchoPlaylistDownloadManager`). Invidious
/// instances churn constantly; only instances verified live at
/// implementation time are listed. Stream URLs expire — playback and
/// downloads resolve a fresh URL on demand via [resolveAudio].
class YouTubeInvidiousProvider implements EchoCatalogProvider {
  const YouTubeInvidiousProvider();

  @override
  String get sourceName => 'YouTube';

  /// Verified-working instance bases (extend as instances come/go).
  static const List<String> instanceBases = [
    'https://yt.chocolatemoo53.com',
  ];

  static int _intOf(dynamic v) {
    if (v is num) return v.toInt();
    return int.tryParse(v?.toString() ?? '') ?? 0;
  }

  static String _videoIdOf(Map<String, dynamic> item) {
    final direct = item['videoId']?.toString().trim() ?? '';
    if (direct.isNotEmpty) return direct;
    final url = item['url']?.toString() ?? '';
    final idx = url.indexOf('v=');
    return idx >= 0 ? url.substring(idx + 2) : '';
  }

  static String? _thumbnailOf(Map<String, dynamic> item, String base) {
    final thumbs = item['videoThumbnails'];
    if (thumbs is List && thumbs.isNotEmpty) {
      Map<String, dynamic>? best;
      var bestWidth = -1;
      for (final t in thumbs.whereType<Map<String, dynamic>>()) {
        final w = _intOf(t['width']);
        if (w >= bestWidth) {
          bestWidth = w;
          best = t;
        }
      }
      final url = best?['url']?.toString();
      if (url != null && url.isNotEmpty) {
        return url.startsWith('http') ? url : '$base$url';
      }
    }
    return item['thumbnail']?.toString();
  }

  static EchoCatalogTrack? trackFromVideoItem(
    Map<String, dynamic> item, {
    required String base,
    String region = 'Global',
  }) {
    final videoId = _videoIdOf(item);
    if (videoId.isEmpty) return null;
    final title = item['title']?.toString().trim() ?? '';
    if (title.isEmpty) return null;
    final lengthSeconds = _intOf(item['lengthSeconds']);
    return EchoCatalogTrack(
      id: 'yt-$videoId',
      title: title,
      artist: item['author']?.toString().trim() ?? 'Unknown Artist',
      durationSeconds: lengthSeconds,
      sourceName: 'YouTube',
      coverArtUrl: _thumbnailOf(item, base),
      // Sentinel: real googlevideo URLs expire within hours and are
      // resolved lazily at play/download time (see facade resolver).
      previewUrl: 'yt-resolve:$videoId',
      downloadUrl: 'yt-resolve:$videoId',
      sourceFormat: 'mp4',
      availability: EchoAvailability.transcodeToMp3,
    );
  }

  static List<EchoCatalogTrack> parseVideoItems(
    dynamic decoded, {
    required String base,
    String region = 'Global',
    bool requireDuration = false,
  }) {
    final List<dynamic> items;
    if (decoded is List) {
      items = decoded;
    } else if (decoded is Map<String, dynamic>) {
      final v = decoded['videos'];
      items = v is List ? v : const [];
    } else {
      return const [];
    }
    final out = <EchoCatalogTrack>[];
    for (final raw in items.whereType<Map<String, dynamic>>()) {
      if (raw['type'] != null && raw['type'] != 'video') continue;
      final track = trackFromVideoItem(raw, base: base, region: region);
      if (track == null) continue;
      if (requireDuration && track.durationSeconds <= 0) continue;
      out.add(track);
    }
    return out;
  }

  /// Picks the best audio-only adaptive format: highest-bitrate AAC
  /// (`audio/mp4`) preferred, then highest-bitrate Opus (`audio/webm`).
  static ({String url, String format, int bitrate})? pickBestAudio(
      dynamic streamsDecoded) {
    if (streamsDecoded is! Map<String, dynamic>) return null;
    final formats = streamsDecoded['adaptiveFormats'];
    if (formats is! List) return null;
    ({String url, String format, int bitrate})? bestMp4;
    ({String url, String format, int bitrate})? bestWebm;
    for (final raw in formats.whereType<Map<String, dynamic>>()) {
      final type = raw['type']?.toString() ?? '';
      if (!type.startsWith('audio/')) continue;
      final url = raw['url']?.toString() ?? '';
      if (url.isEmpty) continue;
      final bitrate = _intOf(raw['bitrate']);
      if (type.startsWith('audio/mp4')) {
        if (bestMp4 == null || bitrate > bestMp4.bitrate) {
          bestMp4 = (url: url, format: 'mp4', bitrate: bitrate);
        }
      } else if (type.startsWith('audio/webm')) {
        if (bestWebm == null || bitrate > bestWebm.bitrate) {
          bestWebm = (url: url, format: 'opus', bitrate: bitrate);
        }
      }
    }
    return bestMp4 ?? bestWebm;
  }

  Future<dynamic> _getJson(String path, http.Client client) async {
    Object? lastError;
    for (final base in instanceBases) {
      try {
        final res = await client
            .get(Uri.parse('$base$path'))
            .timeout(const Duration(seconds: 15));
        if (res.statusCode == 200) return jsonDecode(res.body);
        lastError = StateError('$base$path → HTTP ${res.statusCode}');
      } catch (e) {
        lastError = e;
      }
    }
    throw lastError ?? StateError('No YouTube instance available.');
  }

  Future<List<EchoCatalogTrack>> searchVideos(
    String query,
    http.Client client, {
    String region = 'Global',
  }) async {
    final decoded = await _getJson(
      '/api/v1/search?q=${Uri.encodeQueryComponent(query)}&type=video',
      client,
    );
    return parseVideoItems(decoded,
        base: instanceBases.first, region: region);
  }

  Future<List<EchoCatalogTrack>> playlistVideos(
    String playlistId,
    http.Client client, {
    String region = 'Global',
  }) async {
    final decoded = await _getJson(
      '/api/v1/playlists/${Uri.encodeComponent(playlistId)}',
      client,
    );
    return parseVideoItems(decoded,
        base: instanceBases.first, region: region);
  }

  Future<List<String>> searchPlaylistIds(
    String query,
    http.Client client, {
    int limit = 2,
  }) async {
    final decoded = await _getJson(
      '/api/v1/search?q=${Uri.encodeQueryComponent(query)}&type=playlist',
      client,
    );
    final items = decoded is List ? decoded : const [];
    final out = <String>[];
    for (final raw in items.whereType<Map<String, dynamic>>()) {
      final id = raw['playlistId']?.toString().trim() ?? '';
      if (id.isNotEmpty) out.add(id);
      if (out.length >= limit) break;
    }
    return out;
  }

  /// Resolves a fresh direct audio URL for [videoId] (playback/download).
  Future<({String url, String format})?> resolveAudio(
    String videoId,
    http.Client client,
  ) async {
    try {
      final decoded = await _getJson(
        '/api/v1/videos/${Uri.encodeComponent(videoId)}',
        client,
      );
      final picked = pickBestAudio(decoded);
      if (picked == null) return null;
      return (url: picked.url, format: picked.format);
    } catch (e) {
      debugPrint('[EchoDiscover] YouTube resolveAudio failed: $e');
      return null;
    }
  }

  static String _fallbackQueryForRegion(String region) {
    return switch (region) {
      EchoRegions.nigeria => 'Naija music 2026',
      EchoRegions.us => 'top hits 2026',
      EchoRegions.uk => 'UK hits 2026',
      _ => 'trending music 2026',
    };
  }

  @override
  Future<List<EchoCuratedPlaylist>> fetchPlaylists({
    required String region,
    required http.Client client,
  }) async {
    List<EchoCatalogTrack> tracks = const [];
    // Prefer the instance trending feed when it carries real videos
    // (some instances return livestreams only — then search fallback).
    try {
      final decoded = await _getJson(
        '/api/v1/trending?type=music&region=${Uri.encodeQueryComponent(region == EchoRegions.global ? 'US' : region)}',
        client,
      );
      tracks = parseVideoItems(decoded,
          base: instanceBases.first, region: region, requireDuration: true);
    } catch (e) {
      debugPrint('[EchoDiscover] YouTube trending failed: $e');
    }
    if (tracks.length < 5) {
      tracks = await searchVideos(
        _fallbackQueryForRegion(region),
        client,
        region: region,
      );
    }
    debugPrint('[EchoDiscover] YouTube tracks=${tracks.length} ($region)');
    if (tracks.isEmpty) return const [];
    return [
      EchoCuratedPlaylist(
        id: 'youtube-trending-$region',
        title: 'YouTube Trending',
        subtitle: 'Latest music videos · $region',
        category: 'Charts',
        region: region,
        sourceName: 'YouTube',
        coverArtUrl: tracks.first.coverArtUrl,
        supportsFullMp3: true,
        tracks: tracks,
      ),
    ];
  }

  /// Genre/category section: YouTube video search for [label] merged
  /// with the top matching YouTube playlist's videos (deduplicated).
  Future<List<EchoCatalogTrack>> fetchGenreTracks(
    String label,
    http.Client client, {
    int maxTracks = 30,
  }) async {
    final out = <EchoCatalogTrack>[];
    final seen = <String>{};
    void addAll(List<EchoCatalogTrack> items) {
      for (final t in items) {
        if (seen.add(t.id)) out.add(t);
        if (out.length >= maxTracks) return;
      }
    }

    addAll(await searchVideos('$label music', client, region: 'Genre'));
    try {
      final playlistIds = await searchPlaylistIds(label, client, limit: 1);
      if (playlistIds.isNotEmpty) {
        addAll(await playlistVideos(playlistIds.first, client,
            region: 'Genre'));
      }
    } catch (e) {
      debugPrint('[EchoDiscover] YouTube genre playlist failed: $e');
    }
    return out;
  }
}
