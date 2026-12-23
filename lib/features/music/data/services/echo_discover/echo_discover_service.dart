import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../../../application/song_title_cleaner.dart';
import '../../../domain/entities/song_info.dart';
import '../music_player_service.dart' show MusicPlayerService;
import 'echo_catalog.dart';
import 'echo_library_resolver.dart';
import 'echo_playlist_download_manager.dart';
import 'echo_providers.dart';
import 'youtube_invidious_provider.dart';

class _CacheEntry {
  final DateTime at;
  final List<EchoCuratedPlaylist> playlists;
  const _CacheEntry(this.at, this.playlists);
}

/// Facade over the six catalog providers: 6-hour chart cache per region,
/// offline mode, library resolution, and playlist downloads. Mirrors the
/// Windows `EchoDiscoverService` contract (docs §8.5).
class EchoDiscoverService {
  EchoDiscoverService({
    MusicPlayerService? music,
    http.Client? client,
    List<EchoCatalogProvider>? providers,
    DateTime Function()? clock,
    Future<EchoSelfHostedConfig> Function()? selfHostedLoader,
    EchoPlaylistDownloadManager? manager,
    FlutterSecureStorage? secureStorage,
  })  : _music = music,
        _client = client,
        _clock = clock ?? DateTime.now,
        _secureStorage = secureStorage ?? const FlutterSecureStorage(),
        _manager = manager {
    _providers = providers ??
        [
          // TEMPORARY (owner-directed QA, remove before store): YouTube
          // trending/search first for real-world repertoire variety.
          const YouTubeInvidiousProvider(),
          // Full-track sources next: your library, Audius (full streams),
          // Internet Archive (direct downloads). Preview charts follow.
          BuiltInOfflineCuratedCatalog(
              localChartsLoader: _localChartsLoader),
          const AudiusDownloadableProvider(),
          const InternetArchiveAudioProvider(),
          const AppleRssChartProvider(),
          const DeezerChartCatalogProvider(),
          CustomAndSelfHostedProvider(
              configLoader: selfHostedLoader ?? _defaultSelfHostedConfig),
        ];
    // Ensure sentinel (`yt-resolve:`) playback works even when this
    // facade was created before the global registration in main.dart.
    _music?.externalStreamResolver ??= resolveYouTubeAudio;
  }

  static const Duration cacheTtl = Duration(hours: 6);
  // v6: richer templates, cleaned titles and download de-duplication.
  static const String cachePrefsKey = 'echo_discover_cache_v6';
  static const String offlineModeKey = 'echo_offline_mode';
  static const String customJsonUrlKey = 'echo_custom_json_url';

  final MusicPlayerService? _music;
  final http.Client? _client;
  final DateTime Function() _clock;
  final FlutterSecureStorage _secureStorage;
  late final List<EchoCatalogProvider> _providers;
  EchoPlaylistDownloadManager? _manager;

  bool _offlineMode = false;
  bool _offlineLoaded = false;

  MusicPlayerService? get musicService => _music;

  EchoPlaylistDownloadManager get manager =>
      _manager ??= EchoPlaylistDownloadManager(
        onPlaylistReady: _registerDownloadedPlaylist,
        onResolveStream: resolveYouTubeAudio,
        existingDownloadResolver: _findExistingInLibrary,
      );

  Future<String?> _findExistingInLibrary(
      String trackId, String title, String artist) async {
    final songs = _music?.allSongs ?? const <SongInfo>[];
    if (songs.isEmpty) return null;
    final key = EchoLibraryResolver.normalizeKey(title, artist);
    for (final s in songs) {
      final sKey = EchoLibraryResolver.normalizeKey(
          s.title.trim().isNotEmpty ? s.title : s.displayTitle, s.artist);
      if (sKey == key && await File(s.filePath).exists()) {
        return s.filePath;
      }
    }
    return null;
  }

  /// Builds a playable [SongInfo] for a catalog track: local library file
  /// when resolved, otherwise the preview/full stream URL (or `yt-resolve:`
  /// sentinel resolved lazily at play time). Titles/artists are cleaned so
  /// lyrics lookup and UI labels stay readable.
  SongInfo songForTrack(EchoCatalogTrack track) {
    final localPath = track.resolvedLocalPath;
    if (localPath != null && localPath.isNotEmpty) {
      final local = _music?.allSongs
          .where((s) => s.filePath == localPath)
          .firstOrNull;
      if (local != null) {
        final art = track.coverArtUrl;
        return local.copyWith(
          artworkUrl: (art != null && art.isNotEmpty)
              ? art
              : local.artworkUrl,
          sourceLabel: 'Makaw Discover',
        );
      }
    }
    final cleaned =
        SongTitleCleaner.clean(rawTitle: track.title, rawArtist: track.artist);
    var path = '';
    final preview = track.previewUrl?.trim() ?? '';
    if (preview.isNotEmpty) {
      path = preview;
    } else {
      final dl = track.downloadUrl?.trim() ?? '';
      if (dl.startsWith('http://') ||
          dl.startsWith('https://') ||
          dl.startsWith('yt-resolve:')) {
        path = dl;
      }
    }
    return SongInfo(
      id: track.id.hashCode.abs(),
      title: cleaned.title,
      artist: cleaned.artist,
      album: track.album,
      filePath: path,
      duration: track.durationSeconds * 1000,
      artworkUrl: track.coverArtUrl,
      sourceLabel: 'Makaw Discover',
    );
  }

  bool isPlayableTrack(EchoCatalogTrack track) {
    if (track.resolvedLocalPath != null &&
        track.resolvedLocalPath!.isNotEmpty) {
      return true;
    }
    final preview = track.previewUrl?.trim() ?? '';
    if (preview.isNotEmpty) return true;
    final dl = track.downloadUrl?.trim() ?? '';
    return dl.startsWith('http://') ||
        dl.startsWith('https://') ||
        dl.startsWith('yt-resolve:');
  }

  /// Resolves a fresh direct audio URL for a YouTube [videoId]
  /// (playback + download; URLs expire within hours).
  Future<({String url, String format})?> resolveYouTubeAudio(
      String videoId) async {
    final ownsClient = _client == null;
    final client = _client ?? http.Client();
    try {
      return await const YouTubeInvidiousProvider()
          .resolveAudio(videoId, client);
    } finally {
      if (ownsClient) client.close();
    }
  }

  bool get offlineMode => _offlineMode;

  Future<void> _ensureOfflineLoaded() async {
    if (_offlineLoaded) return;
    _offlineLoaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      _offlineMode = prefs.getBool(offlineModeKey) ?? false;
    } catch (_) {}
  }

  Future<void> setOfflineMode(bool value) async {
    _offlineMode = value;
    _offlineLoaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(offlineModeKey, value);
    } catch (_) {}
  }

  Future<List<EchoCuratedPlaylist>> fetchCharts(
    String region, {
    bool forceRefresh = false,
  }) async {
    await _ensureOfflineLoaded();
    final cache = await _readCache(region);
    final fresh =
        cache != null && _clock().difference(cache.at) < cacheTtl;
    if (!forceRefresh && (fresh || _offlineMode)) {
      if (cache != null) return _resolveAsync(cache.playlists);
      if (_offlineMode) return const [];
    }
    try {
      final fetched = await _fetchAll(region);
      await _writeCache(region, fetched);
      return _resolveAsync(fetched);
    } catch (_) {
      if (cache != null) return _resolveAsync(cache.playlists);
      return const [];
    }
  }

  Future<List<EchoCuratedPlaylist>> _fetchAll(String region) async {
    final ownsClient = _client == null;
    final client = _client ?? http.Client();
    try {
      final results = await Future.wait([
        for (final provider in _providers)
          provider.fetchPlaylists(region: region, client: client).catchError(
            (Object e) {
              debugPrint(
                  '[EchoDiscover] ${provider.sourceName} failed: $e');
              return <EchoCuratedPlaylist>[];
            },
          ),
      ]);
      return [for (final list in results) ...list];
    } finally {
      if (ownsClient) client.close();
    }
  }

  Future<List<EchoCuratedPlaylist>> _resolveAsync(
      List<EchoCuratedPlaylist> playlists) async {
    try {
      await manager.load().timeout(const Duration(milliseconds: 300));
    } catch (_) {}
    return _resolve(playlists);
  }

  List<EchoCuratedPlaylist> _resolve(List<EchoCuratedPlaylist> playlists) {
    final songs = _music?.allSongs ?? const [];
    final resolved = EchoLibraryResolver.resolvePlaylists(playlists, songs);
    _markDownloaded(resolved);
    return resolved;
  }

  /// Marks tracks already saved by completed/skipped download jobs and links
  /// their local path so playback/lyrics use the offline copy immediately.
  void _markDownloaded(List<EchoCuratedPlaylist> playlists) {
    final jobs = _manager?.jobs ?? const <EchoPlaylistJob>[];
    if (jobs.isEmpty) return;
    final downloadedPaths = <String>{};
    final downloadedByKey = <String, String>{};
    for (final job in jobs) {
      for (final t in job.tracks) {
        if (t.status != EchoTrackJobStatus.completed &&
            t.status != EchoTrackJobStatus.skippedExisting) {
          continue;
        }
        final path = t.finalPath;
        if (path == null || path.isEmpty) continue;
        if (!File(path).existsSync()) continue;
        downloadedPaths.add(path);
        downloadedByKey[EchoLibraryResolver.normalizeKey(t.title, t.artist)] =
            path;
      }
    }
    if (downloadedPaths.isEmpty) return;
    for (final playlist in playlists) {
      for (final track in playlist.tracks) {
        final local = track.resolvedLocalPath;
        if (local != null && downloadedPaths.contains(local)) {
          track.isDownloaded = true;
          continue;
        }
        final path = downloadedByKey[
            EchoLibraryResolver.normalizeKey(track.title, track.artist)];
        if (path != null) {
          track.isDownloaded = true;
          track.resolvedLocalPath ??= path;
        }
      }
    }
  }

  List<EchoCuratedPlaylist> _localChartsLoader(String region) {
    final music = _music;
    if (music == null) return const [];
    return EchoLocalCharts.build(
      songs: music.allSongs,
      playCounts: music.playCounts,
      lastPlayedMs: music.lastPlayedMs,
      favoriteIds: music.favoriteIds,
      region: region,
    );
  }

  /// Cross-source song search (Deezer + Audius + iTunes): one combined
  /// result playlist where every row is playable (30s preview for
  /// commercial catalogs, full stream for Audius) and downloadable
  /// where the source allows MP3 saving.
  Future<EchoCuratedPlaylist> searchDiscover(String query) async {
    final q = query.trim();
    EchoCuratedPlaylist empty() => EchoCuratedPlaylist(
          id: 'search-$q',
          title: q.isEmpty ? 'Results' : 'Results for "$q"',
          subtitle: '0 tracks',
          category: 'Search',
          region: 'Search',
          sourceName: 'Discover Search',
          tracks: const [],
        );
    if (q.isEmpty) return empty();
    final ownsClient = _client == null;
    final client = _client ?? http.Client();
    final tracks = <EchoCatalogTrack>[];
    try {
      try {
        tracks.addAll(await const YouTubeInvidiousProvider()
            .searchVideos(q, client, region: 'Search'));
      } catch (e) {
        debugPrint('[EchoDiscover] search YouTube failed: $e');
      }
      try {
        final res = await client.get(
          Uri.parse('https://api.deezer.com/search')
              .replace(queryParameters: {'q': q, 'limit': '25'}),
        );
        if (res.statusCode == 200) {
          final pl = DeezerChartCatalogProvider.parseChart(
              jsonDecode(res.body),
              region: 'Search');
          if (pl != null) tracks.addAll(pl.tracks);
        }
      } catch (_) {}
      try {
        final res = await client.get(
          Uri.parse('https://discoveryprovider.audius.co/v1/tracks/search')
              .replace(queryParameters: {
            'query': q,
            'app_name': 'Makaw',
            'limit': '25',
          }),
        );
        if (res.statusCode == 200) {
          final pl = AudiusDownloadableProvider.parseTrending(
              jsonDecode(res.body),
              region: 'Search');
          if (pl != null) tracks.addAll(pl.tracks);
        }
      } catch (_) {}
      try {
        final res = await client.get(
          Uri.parse('https://itunes.apple.com/search').replace(
            queryParameters: {'term': q, 'entity': 'song', 'limit': '25'},
          ),
        );
        if (res.statusCode == 200) {
          tracks.addAll(
              AppleRssChartProvider.parseSearchResults(jsonDecode(res.body)));
        }
      } catch (_) {}
    } finally {
      if (ownsClient) client.close();
    }
    final playlist = EchoCuratedPlaylist(
      id: 'search-$q',
      title: 'Results for "$q"',
      subtitle: '${tracks.length} tracks · YouTube, Deezer, Audius & Apple',
      category: 'Search',
      region: 'Search',
      sourceName: 'Discover Search',
      supportsFullMp3: tracks.any((t) => t.canDownloadMp3),
      tracks: tracks,
    );
    return (await _resolveAsync([playlist])).single;
  }

  /// Audius genre taxonomy labels served by the trending endpoint;
  /// other labels (Afrobeats, Amapiano, Hip-Hop…) use search + IA terms.
  static const Set<String> genreTaxonomy = {
    'Electronic',
    'Rock',
    'Pop',
    'Jazz',
    'Classical',
    'Ambient',
    'Latin',
  };

  /// Playlist template labels offered as chips on Discover.
  static Map<String, String> get playlistTemplates =>
      YouTubeInvidiousProvider.playlistTemplates;

  /// Playlist template view: "Best of <artiste>", "Top <genre> songs of
  /// <year>", "Award winning songs…" — real YouTube playlists expanded
  /// into individual tracks, resolved against the local library.
  Future<List<EchoCuratedPlaylist>> fetchPlaylistTemplate(
    String template, {
    String region = EchoRegions.global,
  }) async {
    await _ensureOfflineLoaded();
    if (_offlineMode) return const [];
    final ownsClient = _client == null;
    final client = _client ?? http.Client();
    try {
      final lists = await const YouTubeInvidiousProvider().fetchTemplate(
        template,
        region: region,
        client: client,
      );
      return _resolveAsync(lists);
    } catch (e) {
      debugPrint('[EchoDiscover] template $template failed: $e');
      return const [];
    } finally {
      if (ownsClient) client.close();
    }
  }

  /// Genre view: real YouTube playlists for the genre (each expanded
  /// into individual tracks) followed by the merged full-track section
  /// (YouTube search + playlists, Audius, Internet Archive).
  Future<List<EchoCuratedPlaylist>> fetchGenrePlaylists(String label) async {
    final out = <EchoCuratedPlaylist>[];
    final ownsClient = _client == null;
    final client = _client ?? http.Client();
    try {
      out.addAll(await const YouTubeInvidiousProvider().fetchPlaylistCategory(
        label,
        client,
        region: 'Genre',
        maxPlaylists: 3,
        maxTracks: 60,
      ));
    } catch (e) {
      debugPrint('[EchoDiscover] genre playlists failed: $e');
    } finally {
      if (ownsClient) client.close();
    }
    out.add(await fetchGenre(label));
    return out;
  }

  /// Full-track genre section: Audius trending/search (full streams)
  /// merged with Internet Archive term matches (direct downloads).
  /// Every row plays in full when a signed stream URL exists and
  /// downloads where the source allows it — no 30 s teasers here.
  Future<EchoCuratedPlaylist> fetchGenre(String label) async {
    final ownsClient = _client == null;
    final client = _client ?? http.Client();
    final tracks = <EchoCatalogTrack>[];
    final seen = <String>{};
    void addAll(List<EchoCatalogTrack> items) {
      for (final t in items) {
        if (seen.add('${t.title.toLowerCase()}|${t.artist.toLowerCase()}')) {
          tracks.add(t);
        }
      }
    }

    try {
      try {
        addAll(await const YouTubeInvidiousProvider()
            .fetchGenreTracks(label, client));
      } catch (e) {
        debugPrint('[EchoDiscover] genre YouTube failed: $e');
      }
      try {
        if (genreTaxonomy.contains(label)) {
          final pl = await const AudiusDownloadableProvider()
              .fetchGenre(label, client, region: 'Genre');
          if (pl != null) addAll(pl.tracks);
        } else {
          final res = await client.get(
            Uri.parse('https://discoveryprovider.audius.co/v1/tracks/search')
                .replace(queryParameters: {
              'query': label,
              'app_name': 'Makaw',
              'limit': '25',
            }),
          );
          if (res.statusCode == 200) {
            final pl = AudiusDownloadableProvider.parseTrending(
                jsonDecode(res.body),
                region: 'Genre');
            if (pl != null) addAll(pl.tracks);
          }
        }
      } catch (e) {
        debugPrint('[EchoDiscover] genre Audius failed: $e');
      }
      try {
        addAll(await const InternetArchiveAudioProvider()
            .fetchByTerm(label, client));
      } catch (e) {
        debugPrint('[EchoDiscover] genre IA failed: $e');
      }
    } finally {
      if (ownsClient) client.close();
    }
    final playlist = EchoCuratedPlaylist(
      id: 'genre-$label',
      title: label,
      subtitle:
          '${tracks.length} full tracks · YouTube, Audius & IA',
      category: 'Genre',
      region: 'Genre',
      sourceName: 'YouTube + Audius + Internet Archive',
      supportsFullMp3: tracks.any((t) => t.canDownloadMp3),
      tracks: tracks,
    );
    return (await _resolveAsync([playlist])).single;
  }

  Future<EchoPlaylistJob> downloadPlaylist(EchoCuratedPlaylist playlist) async {
    final job = await manager.enqueuePlaylist(playlist);
    // Reflect immediately-skipped (already downloaded) tracks in the UI.
    _markDownloaded([playlist]);
    return job;
  }

  Future<void> _registerDownloadedPlaylist(
    String folderPath,
    String title,
    List<String> downloadedPaths,
  ) async {
    final music = _music;
    if (music == null || downloadedPaths.isEmpty) return;
    try {
      await music.scanAllSongs(force: true);
      final ids = <int>[];
      for (final path in downloadedPaths) {
        final song = music.allSongs
            .where((s) => s.filePath == path)
            .firstOrNull;
        if (song != null) ids.add(song.id);
      }
      if (ids.isNotEmpty) music.createPlaylistWithSongs(title, ids);
    } catch (_) {}
  }

  Future<EchoSelfHostedConfig> _defaultSelfHostedConfig() async {
    String? base;
    String? user;
    String? pass;
    String custom = '';
    try {
      base = await _secureStorage.read(key: 'echo_subsonic_base');
      user = await _secureStorage.read(key: 'echo_subsonic_user');
      pass = await _secureStorage.read(key: 'echo_subsonic_pass');
    } catch (_) {}
    try {
      final prefs = await SharedPreferences.getInstance();
      custom = prefs.getString(customJsonUrlKey) ?? '';
    } catch (_) {}
    return EchoSelfHostedConfig(
      baseUrl: base ?? '',
      username: user ?? '',
      password: pass ?? '',
      customJsonUrl: custom,
    );
  }

  Future<_CacheEntry?> _readCache(String region) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(cachePrefsKey);
      if (raw == null || raw.isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return null;
      final entry = decoded[region];
      if (entry is! Map<String, dynamic>) return null;
      final atMs = (entry['atMs'] as num?)?.toInt();
      final lists = entry['playlists'];
      if (atMs == null || lists is! List) return null;
      return _CacheEntry(
        DateTime.fromMillisecondsSinceEpoch(atMs),
        lists
            .whereType<Map<String, dynamic>>()
            .map(EchoCuratedPlaylist.fromJson)
            .toList(),
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> _writeCache(
    String region,
    List<EchoCuratedPlaylist> playlists,
  ) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(cachePrefsKey);
      final root = (raw != null && raw.isNotEmpty)
          ? (jsonDecode(raw) as Map<String, dynamic>? ?? {})
          : <String, dynamic>{};
      root[region] = {
        'atMs': _clock().millisecondsSinceEpoch,
        'playlists': playlists.map((p) => p.toJson()).toList(),
      };
      await prefs.setString(cachePrefsKey, jsonEncode(root));
    } catch (_) {}
  }
}
