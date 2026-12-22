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
    String album = '',
  }) {
    final videoId = _videoIdOf(item);
    if (videoId.isEmpty) return null;
    final title = item['title']?.toString().trim() ?? '';
    if (title.isEmpty) return null;
    final lengthSeconds = _intOf(item['lengthSeconds']);
    final thumbnail = _thumbnailOf(item, base) ??
        'https://i.ytimg.com/vi/$videoId/mqdefault.jpg';
    return EchoCatalogTrack(
      id: 'yt-$videoId',
      title: title,
      artist: item['author']?.toString().trim() ?? 'Unknown Artist',
      album: album,
      durationSeconds: lengthSeconds,
      sourceName: 'YouTube',
      coverArtUrl: thumbnail,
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
    String album = '',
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
      final track =
          trackFromVideoItem(raw, base: base, region: region, album: album);
      if (track == null) continue;
      if (requireDuration && track.durationSeconds <= 0) continue;
      out.add(track);
    }
    return out;
  }

  /// Picks the best audio-only adaptive format: highest-bitrate AAC
  /// (`audio/mp4`) preferred, then highest-bitrate Opus (`audio/webm`).
  /// Carries the format `itag` so callers can build an Invidious
  /// proxied stream URL (see [resolveAudio]).
  static ({String url, String format, int bitrate, int itag})? pickBestAudio(
      dynamic streamsDecoded) {
    if (streamsDecoded is! Map<String, dynamic>) return null;
    final formats = streamsDecoded['adaptiveFormats'];
    if (formats is! List) return null;
    ({String url, String format, int bitrate, int itag})? bestMp4;
    ({String url, String format, int bitrate, int itag})? bestWebm;
    for (final raw in formats.whereType<Map<String, dynamic>>()) {
      final type = raw['type']?.toString() ?? '';
      if (!type.startsWith('audio/')) continue;
      final url = raw['url']?.toString() ?? '';
      final itag = _intOf(raw['itag']);
      if (url.isEmpty || itag <= 0) continue;
      final bitrate = _intOf(raw['bitrate']);
      if (type.startsWith('audio/mp4')) {
        if (bestMp4 == null || bitrate > bestMp4.bitrate) {
          bestMp4 =
              (url: url, format: 'm4a', bitrate: bitrate, itag: itag);
        }
      } else if (type.startsWith('audio/webm')) {
        if (bestWebm == null || bitrate > bestWebm.bitrate) {
          bestWebm =
              (url: url, format: 'opus', bitrate: bitrate, itag: itag);
        }
      }
    }
    return bestMp4 ?? bestWebm;
  }

  /// Builds the instance-proxied audio URL (`latest_version` with
  /// `local=true`): avoids googlevideo IP-binding/expiry (direct URLs
  /// 403 from devices whose egress IP differs from the resolver's).
  static String proxiedAudioUrl({
    required String instanceBase,
    required String videoId,
    required int itag,
  }) =>
      '$instanceBase/latest_version?id=${Uri.encodeComponent(videoId)}'
      '&itag=$itag&local=true';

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
    String album = '',
  }) async {
    final decoded = await _getJson(
      '/api/v1/playlists/${Uri.encodeComponent(playlistId)}',
      client,
    );
    return parseVideoItems(decoded,
        base: instanceBases.first, region: region, album: album);
  }

  /// Summaries from `/api/v1/search?type=playlist`: id, title, author,
  /// video count, thumbnail. Ignores non-playlist entries.
  static List<
      ({
        String id,
        String title,
        String author,
        int videoCount,
        String? thumbnail
      })> parsePlaylistSummaries(dynamic decoded) {
    final List<dynamic> items;
    if (decoded is List) {
      items = decoded;
    } else if (decoded is Map<String, dynamic>) {
      final p = decoded['playlists'];
      items = p is List ? p : const [];
    } else {
      return const [];
    }
    final out = <
        ({
          String id,
          String title,
          String author,
          int videoCount,
          String? thumbnail
        })>[];
    for (final raw in items.whereType<Map<String, dynamic>>()) {
      final id = raw['playlistId']?.toString().trim() ?? '';
      final title = raw['title']?.toString().trim() ?? '';
      if (id.isEmpty || title.isEmpty) continue;
      final thumbRaw =
          raw['playlistThumbnail'] ?? raw['playlistThumbnails'] ?? raw['thumbnail'];
      String? thumb;
      if (thumbRaw is String && thumbRaw.isNotEmpty) {
        thumb = thumbRaw;
      } else if (thumbRaw is List && thumbRaw.isNotEmpty) {
        final first = thumbRaw.first;
        if (first is Map) thumb = first['url']?.toString();
      }
      out.add((
        id: id,
        title: title,
        author: raw['author']?.toString().trim() ?? '',
        videoCount: _intOf(raw['videoCount']),
        thumbnail: (thumb != null && thumb.isNotEmpty)
            ? (thumb.startsWith('http')
                ? thumb
                : '${instanceBases.first}$thumb')
            : null,
      ));
    }
    return out;
  }

  /// Category → search query for curated individual-track playlists.
  static const Map<String, String> playlistCategories = {
    'Afrobeats': 'Afrobeats playlist',
    'Hip-Hop': 'Hip hop hits playlist',
    'Pop': 'Pop hits playlist',
    'R&B': 'R&B hits playlist',
    'Gospel': 'Gospel worship playlist',
    'Amapiano': 'Amapiano playlist',
    'Country': 'Country hits playlist',
    'Rock': 'Rock hits playlist',
    'Latin': 'Latin hits playlist',
    'Dancehall': 'Dancehall playlist',
    'Electronic': 'Electronic dance music playlist',
    'Classical': 'Classical music playlist',
  };

  /// Expands one YouTube playlist into a full `EchoCuratedPlaylist`
  /// containing its individual tracks (each playable + MP3-downloadable).
  Future<EchoCuratedPlaylist?> expandPlaylist(
    ({String id, String title, String author, int videoCount, String? thumbnail}) summary,
    http.Client client, {
    int maxTracks = 60,
    String region = 'Global',
    String category = 'Playlists',
  }) async {
    try {
      final decoded = await _getJson(
        '/api/v1/playlists/${Uri.encodeComponent(summary.id)}',
        client,
      );
      final title = (decoded is Map<String, dynamic>
                  ? decoded['title']?.toString().trim()
                  : null) ??
          summary.title;
      final author = (decoded is Map<String, dynamic>
                  ? decoded['author']?.toString().trim()
                  : null) ??
          summary.author;
      var tracks = parseVideoItems(
        decoded,
        base: instanceBases.first,
        region: region,
        album: title,
      );
      if (tracks.length > maxTracks) {
        tracks = tracks.sublist(0, maxTracks);
      }
      if (tracks.isEmpty) return null;
      return EchoCuratedPlaylist(
        id: 'yt-pl-${summary.id}',
        title: title,
        subtitle: author.isEmpty
            ? '${tracks.length} tracks'
            : '$author · ${tracks.length} tracks',
        category: category,
        region: region,
        sourceName: 'YouTube',
        coverArtUrl: summary.thumbnail ?? tracks.first.coverArtUrl,
        supportsFullMp3: true,
        tracks: tracks,
      );
    } catch (e) {
      debugPrint('[EchoDiscover] YouTube expandPlaylist failed: $e');
      return null;
    }
  }

  /// Region-appropriate category picks for the Discover home.
  static List<String> homeCategoriesFor(String region) => switch (region) {
        EchoRegions.nigeria => const [
            'Afrobeats',
            'Amapiano',
            'Gospel',
            'Hip-Hop',
            'Dancehall',
          ],
        EchoRegions.us => const [
            'Hip-Hop',
            'Pop',
            'Country',
            'R&B',
            'Rock',
          ],
        EchoRegions.uk => const [
            'Pop',
            'Hip-Hop',
            'Electronic',
            'Rock',
            'R&B',
          ],
        _ => const [
            'Afrobeats',
            'Hip-Hop',
            'Pop',
            'R&B',
            'Latin',
          ],
      };

  /// Playlist section for the Discover home: one real YouTube playlist
  /// per category (expanded into individual tracks), fetched in
  /// parallel and de-duplicated by playlist id.
  Future<List<EchoCuratedPlaylist>> fetchCatalogPlaylists({
    required String region,
    required http.Client client,
  }) async {
    final categories = homeCategoriesFor(region);
    final results = await Future.wait([
      for (final c in categories)
        fetchPlaylistCategory(c, client,
            region: region, maxPlaylists: 1, maxTracks: 60),
    ]);
    final seenIds = <String>{};
    final out = <EchoCuratedPlaylist>[];
    for (final list in results) {
      for (final pl in list) {
        if (seenIds.add(pl.id)) out.add(pl);
      }
    }
    debugPrint('[EchoDiscover] YouTube playlists=${out.length} ($region)');
    return out;
  }

  /// Searches one playlist per category query, then expands them in
  /// parallel; empty playlists are dropped. Bounded by [maxPlaylists].
  Future<List<EchoCuratedPlaylist>> fetchPlaylistCategory(
    String label,
    http.Client client, {
    String region = 'Global',
    int maxPlaylists = 2,
    int maxTracks = 60,
  }) async {
    final query = playlistCategories[label] ?? '$label playlist';
    try {
      final decoded = await _getJson(
        '/api/v1/search?q=${Uri.encodeQueryComponent(query)}&type=playlist',
        client,
      );
      final summaries = parsePlaylistSummaries(decoded)
          .where((s) => s.videoCount == 0 || s.videoCount >= 5)
          .take(maxPlaylists)
          .toList();
      if (summaries.isEmpty) return const [];
      final expanded = await Future.wait([
        for (final s in summaries)
          expandPlaylist(s, client,
              maxTracks: maxTracks, region: region, category: 'Playlists'),
      ]);
      return expanded.whereType<EchoCuratedPlaylist>().toList();
    } catch (e) {
      debugPrint('[EchoDiscover] YouTube playlist category failed: $e');
      return const [];
    }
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

  /// Resolves a fresh playable/downloadable audio URL for [videoId].
  /// Prefers the instance-proxied stream (stable across client IPs and
  /// avoids expiring googlevideo URLs); falls back to the direct URL
  /// only when no itag is available.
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
      final proxied = proxiedAudioUrl(
        instanceBase: instanceBases.first,
        videoId: videoId,
        itag: picked.itag,
      );
      return (url: proxied, format: picked.format);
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
    final out = <EchoCuratedPlaylist>[
      if (tracks.isNotEmpty)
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
    out.addAll(
        await fetchCatalogPlaylists(region: region, client: client));
    return out;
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
      final playlists = await fetchPlaylistCategory(
        label,
        client,
        region: 'Genre',
        maxPlaylists: 2,
        maxTracks: 25,
      );
      for (final pl in playlists) {
        addAll(pl.tracks);
        if (out.length >= maxTracks) break;
      }
    } catch (e) {
      debugPrint('[EchoDiscover] YouTube genre playlist failed: $e');
    }
    return out;
  }
}
