import 'dart:convert';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:http/http.dart' as http;

import '../../../domain/entities/song_info.dart';
import 'echo_catalog.dart';

String? _str(dynamic v) {
  if (v == null) return null;
  final s = v.toString().trim();
  return s.isEmpty ? null : s;
}

String _strOr(dynamic v, String fallback) => _str(v) ?? fallback;

int _yearOf(dynamic v) {
  final s = _str(v) ?? '';
  if (s.length < 4) return 0;
  return int.tryParse(s.substring(0, 4)) ?? 0;
}

int _intOf(dynamic v) {
  if (v is num) return v.toInt();
  return int.tryParse(v?.toString() ?? '') ?? 0;
}

/// Deezer public charts (Global Top Tracks). Preview-only by design:
/// Deezer serves 30s previews, never full downloads.
class DeezerChartCatalogProvider implements EchoCatalogProvider {
  const DeezerChartCatalogProvider();

  @override
  String get sourceName => 'Deezer';

  @override
  Future<List<EchoCuratedPlaylist>> fetchPlaylists({
    required String region,
    required http.Client client,
  }) async {
    final res = await client.get(
      Uri.parse('https://api.deezer.com/chart/0/tracks?limit=50'),
    );
    if (res.statusCode != 200) {
      throw StateError('Deezer charts unavailable (HTTP ${res.statusCode}).');
    }
    final decoded = jsonDecode(res.body);
    final playlist = parseChart(decoded, region: region);
    debugPrint(
        '[EchoDiscover] Deezer HTTP ${res.statusCode} body=${res.body.length} tracks=${playlist?.tracks.length}');
    return playlist == null ? const [] : [playlist];
  }

  static EchoCuratedPlaylist? parseChart(dynamic decoded, {String region = 'Global'}) {
    if (decoded is! Map<String, dynamic>) return null;
    // /chart/0 nests under tracks.data; /chart/0/tracks returns data[].
    final tracksNode = decoded['tracks'];
    final data = tracksNode is Map<String, dynamic>
        ? tracksNode['data']
        : decoded['data'];
    if (data is! List || data.isEmpty) return null;
    final tracks = <EchoCatalogTrack>[];
    for (final item in data.whereType<Map<String, dynamic>>()) {
      final album = item['album'];
      final artist = item['artist'];
      tracks.add(EchoCatalogTrack(
        id: 'deezer-${item['id'] ?? tracks.length}',
        title: _strOr(item['title'], 'Unknown title'),
        artist: _strOr(artist is Map ? artist['name'] : null, 'Unknown Artist'),
        album: _strOr(album is Map ? album['title'] : null, ''),
        durationSeconds: _intOf(item['duration']),
        sourceName: 'Deezer',
        coverArtUrl: _str(album is Map ? album['cover_medium'] : null),
        previewUrl: _str(item['preview']),
        availability: EchoAvailability.preview30sOnly,
      ));
    }
    if (tracks.isEmpty) return null;
    return EchoCuratedPlaylist(
      id: 'deezer-top-$region',
      title: 'Deezer Top Tracks',
      subtitle: 'Global chart · 30s previews',
      category: 'Charts',
      region: region,
      sourceName: 'Deezer',
      coverArtUrl: tracks.first.coverArtUrl,
      tracks: tracks,
    );
  }
}

/// Apple Music / iTunes marketing RSS most-played songs per storefront.
/// Preview-only (official 30s previews where the feed provides them).
class AppleRssChartProvider implements EchoCatalogProvider {
  const AppleRssChartProvider();

  @override
  String get sourceName => 'Apple Music';

  @override
  Future<List<EchoCuratedPlaylist>> fetchPlaylists({
    required String region,
    required http.Client client,
  }) async {
    final cc = EchoRegions.appleStorefront(region);
    final res = await client.get(
      Uri.parse(
          'https://rss.marketingtools.apple.com/api/v2/$cc/music/most-played/25/songs.json'),
    );
    if (res.statusCode != 200) {
      throw StateError('Apple charts unavailable (HTTP ${res.statusCode}).');
    }
    final playlist = parseFeed(jsonDecode(res.body), region: region);
    if (playlist == null) return const [];
    await _enrichPreviews(playlist.tracks, client);
    return [playlist];
  }

  /// The marketing RSS carries no audio previews; enrich each entry via
  /// the iTunes Search API (official 30s preview clips + 600px artwork)
  /// so chart rows are actually playable. Best-effort per track.
  Future<void> _enrichPreviews(
      List<EchoCatalogTrack> tracks, http.Client client) async {
    for (final track in tracks) {
      if (track.previewUrl != null && track.previewUrl!.isNotEmpty) continue;
      try {
        final uri = Uri.parse('https://itunes.apple.com/search').replace(
          queryParameters: {
            'term': '${track.title} ${track.artist}',
            'entity': 'song',
            'limit': '1',
          },
        );
        final res =
            await client.get(uri).timeout(const Duration(seconds: 8));
        if (res.statusCode != 200) continue;
        final found = parseSearchResults(jsonDecode(res.body));
        if (found.isEmpty) continue;
        track.previewUrl = found.first.previewUrl;
        if (found.first.coverArtUrl != null) {
          track.coverArtUrl = found.first.coverArtUrl;
        }
        if (track.album.isEmpty && found.first.album.isNotEmpty) {
          // album is final on the catalog model; leave chart album as-is.
        }
      } catch (_) {}
    }
  }

  /// Parses iTunes Search API song results (previewUrl + artwork).
  static List<EchoCatalogTrack> parseSearchResults(dynamic decoded) {
    if (decoded is! Map<String, dynamic>) return const [];
    final results = decoded['results'];
    if (results is! List) return const [];
    final tracks = <EchoCatalogTrack>[];
    for (final item in results.whereType<Map<String, dynamic>>()) {
      final artwork = _str(item['artworkUrl100']);
      tracks.add(EchoCatalogTrack(
        id: 'itunes-${item['trackId'] ?? tracks.length}',
        title: _strOr(item['trackName'], 'Unknown title'),
        artist: _strOr(item['artistName'], 'Unknown Artist'),
        album: _strOr(item['collectionName'], ''),
        genre: _strOr(item['primaryGenreName'], ''),
        year: _yearOf(item['releaseDate']),
        durationSeconds: _intOf(item['trackTimeMillis']) ~/ 1000,
        sourceName: 'Apple Music',
        coverArtUrl:
            artwork?.replaceAll('100x100bb.jpg', '600x600bb.jpg') ?? artwork,
        previewUrl: _str(item['previewUrl']),
        availability: EchoAvailability.preview30sOnly,
      ));
    }
    return tracks;
  }

  static EchoCuratedPlaylist? parseFeed(dynamic decoded, {String region = 'Global'}) {
    if (decoded is! Map<String, dynamic>) return null;
    final feed = decoded['feed'];
    if (feed is! Map<String, dynamic>) return null;
    final results = feed['results'];
    if (results is! List || results.isEmpty) return null;
    final tracks = <EchoCatalogTrack>[];
    for (final item in results.whereType<Map<String, dynamic>>()) {
      String? preview;
      final previews = item['previews'];
      if (previews is List && previews.isNotEmpty) {
        final first = previews.first;
        if (first is Map<String, dynamic>) preview = _str(first['url']);
      }
      String genre = '';
      final genres = item['genres'];
      if (genres is List && genres.isNotEmpty && genres.first is Map) {
        genre = _strOr((genres.first as Map)['name'], '');
      }
      tracks.add(EchoCatalogTrack(
        id: 'apple-${item['id'] ?? tracks.length}',
        title: _strOr(item['name'], 'Unknown title'),
        artist: _strOr(item['artistName'], 'Unknown Artist'),
        album: _strOr(item['collectionName'], ''),
        genre: genre,
        sourceName: 'Apple Music',
        coverArtUrl: _str(item['artworkUrl100']),
        previewUrl: preview,
        availability: EchoAvailability.preview30sOnly,
      ));
    }
    if (tracks.isEmpty) return null;
    return EchoCuratedPlaylist(
      id: 'apple-top-$region',
      title: 'Apple Music Top Songs',
      subtitle: 'Most played · 30s previews',
      category: 'Charts',
      region: region,
      sourceName: 'Apple Music',
      coverArtUrl: tracks.first.coverArtUrl,
      tracks: tracks,
    );
  }
}

/// Audius trending tracks with full downloadable streams for tracks the
/// artist marked downloadable.
class AudiusDownloadableProvider implements EchoCatalogProvider {
  const AudiusDownloadableProvider();

  @override
  String get sourceName => 'Audius';

  static String streamUrlFor(String trackId) =>
      'https://discoveryprovider.audius.co/v1/tracks/${Uri.encodeComponent(trackId)}/stream?app_name=Makaw';

  /// Full-track trending for one Audius genre taxonomy label
  /// (Electronic, Rock, Pop, Jazz, Classical, Ambient, Latin…).
  Future<EchoCuratedPlaylist?> fetchGenre(
    String genre,
    http.Client client, {
    required String region,
  }) async {
    final res = await client.get(
      Uri.parse('https://discoveryprovider.audius.co/v1/tracks/trending')
          .replace(queryParameters: {
        'app_name': 'Makaw',
        'limit': '25',
        'genre': genre,
      }),
    );
    if (res.statusCode != 200) return null;
    final parsed = parseTrending(jsonDecode(res.body), region: region);
    if (parsed == null) return null;
    return EchoCuratedPlaylist(
      id: 'audius-genre-$genre',
      title: 'Audius · $genre',
      subtitle: parsed.subtitle,
      category: 'Genre',
      region: region,
      sourceName: 'Audius',
      coverArtUrl: parsed.coverArtUrl,
      supportsFullMp3: true,
      tracks: parsed.tracks,
    );
  }

  @override
  Future<List<EchoCuratedPlaylist>> fetchPlaylists({
    required String region,
    required http.Client client,
  }) async {
    final res = await client.get(
      Uri.parse(
          'https://discoveryprovider.audius.co/v1/tracks/trending?app_name=Makaw&limit=25'),
    );
    if (res.statusCode != 200) {
      throw StateError('Audius unavailable (HTTP ${res.statusCode}).');
    }
    final playlist = parseTrending(jsonDecode(res.body), region: region);
    debugPrint(
        '[EchoDiscover] Audius HTTP ${res.statusCode} tracks=${playlist?.tracks.length} downloadable=${playlist?.downloadableCount}');
    return playlist == null ? const [] : [playlist];
  }

  static EchoCuratedPlaylist? parseTrending(dynamic decoded,
      {String region = 'Global'}) {
    if (decoded is! Map<String, dynamic>) return null;
    final data = decoded['data'];
    if (data is! List || data.isEmpty) return null;
    final tracks = <EchoCatalogTrack>[];
    for (final item in data.whereType<Map<String, dynamic>>()) {
      final user = item['user'];
      final artwork = item['artwork'];
      String? cover;
      if (artwork is Map<String, dynamic>) {
        cover = _str(artwork['480x480']) ??
            _str(artwork['1000x1000']) ??
            _str(artwork['150x150']);
      }
      final id = _strOr(item['id'], 'audius-${tracks.length}');
      // Live API field is `is_downloadable` (older dumps used `downloadable`).
      final downloadable =
          item['is_downloadable'] == true || item['downloadable'] == true;
      final streamable = item['is_streamable'] != false;
      // Audius `stream` is null or a {url: <signed CDN>} map. Bare
      // /stream and /download endpoints are 403-gated for some tracks,
      // so only payload-signed URLs are used for playback; downloads
      // fall back to the /download endpoint when no signed URL exists.
      String? stream;
      final rawStream = item['stream'];
      if (rawStream is Map) {
        stream = _str(rawStream['url']);
      } else {
        stream = _str(rawStream);
      }
      final downloadEndpoint =
          'https://discoveryprovider.audius.co/v1/tracks/${Uri.encodeComponent(id)}/download?app_name=Makaw';
      final yearText = _str(item['release_date']) ?? '';
      tracks.add(EchoCatalogTrack(
        id: 'audius-$id',
        title: _strOr(item['title'], 'Unknown title'),
        artist: _strOr(user is Map ? user['name'] : null, 'Unknown Artist'),
        genre: _strOr(item['genre'], ''),
        year: yearText.length >= 4
            ? int.tryParse(yearText.substring(0, 4)) ?? 0
            : 0,
        durationSeconds: _intOf(item['duration']),
        sourceName: 'Audius',
        coverArtUrl: cover,
        // Signed CDN stream URLs play the full track in-app when the
        // payload carries one; downloadable tracks save offline (signed
        // URL preferred, /download endpoint as fallback).
        previewUrl: streamable ? stream : null,
        downloadUrl: downloadable ? (stream ?? downloadEndpoint) : null,
        sourceFormat: downloadable ? 'mp3' : null,
        availability: downloadable
            ? EchoAvailability.freeMp3Download
            : EchoAvailability.preview30sOnly,
      ));
    }
    if (tracks.isEmpty) return null;
    return EchoCuratedPlaylist(
      id: 'audius-trending-$region',
      title: 'Audius Trending',
      subtitle: 'Free indie downloads where artists allow',
      category: 'Trending',
      region: region,
      sourceName: 'Audius',
      coverArtUrl: tracks.first.coverArtUrl,
      supportsFullMp3: true,
      tracks: tracks,
    );
  }
}

/// Internet Archive netlabel / CC audio collections with direct file
/// downloads (MP3 saved as-is, FLAC/OGG transcoded by the manager).
class InternetArchiveAudioProvider implements EchoCatalogProvider {
  const InternetArchiveAudioProvider();

  @override
  String get sourceName => 'Internet Archive';

  @override
  Future<List<EchoCuratedPlaylist>> fetchPlaylists({
    required String region,
    required http.Client client,
  }) async {
    final tracks = await _collectTracks(
      client,
      'mediatype:audio+AND+collection:(netlabels+OR+audio_music)',
    );
    debugPrint('[EchoDiscover] InternetArchive tracks=${tracks.length}');
    if (tracks.isEmpty) return const [];
    return [
      EchoCuratedPlaylist(
        id: 'ia-netlabels-$region',
        title: 'Internet Archive Netlabels',
        subtitle: 'Creative Commons audio',
        category: 'Netlabels',
        region: region,
        sourceName: 'Internet Archive',
        coverArtUrl: tracks.first.coverArtUrl,
        supportsFullMp3: true,
        tracks: tracks,
      ),
    ];
  }

  /// Full-length CC/netlabel tracks matching a free-text term
  /// (genre pills), each with a direct archive.org download URL.
  Future<List<EchoCatalogTrack>> fetchByTerm(
      String term, http.Client client) async {
    return _collectTracks(
      client,
      'mediatype:audio+AND+${Uri.encodeComponent(term)}',
      maxTracks: 10,
    );
  }

  Future<List<EchoCatalogTrack>> _collectTracks(
    http.Client client,
    String query, {
    int maxTracks = 6,
  }) async {
    final searchUri = Uri.parse(
      'https://archive.org/advancedsearch.php'
      '?q=$query'
      '&fl[]=identifier,title,creator&rows=20&page=1&output=json',
    );
    final res = await client.get(searchUri);
    if (res.statusCode != 200) {
      throw StateError(
          'Internet Archive unavailable (HTTP ${res.statusCode}).');
    }
    final docs = parseSearch(jsonDecode(res.body));
    final tracks = <EchoCatalogTrack>[];
    var attempts = 0;
    for (final doc in docs) {
      if (tracks.length >= maxTracks || attempts >= 12) break;
      attempts++;
      final track = await _trackForIdentifier(doc, client);
      if (track != null) tracks.add(track);
    }
    return tracks;
  }

  static List<({String identifier, String title, String creator})> parseSearch(
      dynamic decoded) {
    if (decoded is! Map<String, dynamic>) return const [];
    final response = decoded['response'];
    if (response is! Map<String, dynamic>) return const [];
    final docs = response['docs'];
    if (docs is! List) return const [];
    return [
      for (final d in docs.whereType<Map<String, dynamic>>())
        (
          identifier: _strOr(d['identifier'], ''),
          title: _strOr(d['title'], 'Unknown title'),
          creator: _strOr(d['creator'], 'Unknown Artist'),
        ),
    ].where((d) => d.identifier.isNotEmpty).toList();
  }

  /// Picks the best audio file from an IA metadata payload: largest MP3,
  /// else largest FLAC/OGG (transcode), else null.
  static ({String fileName, String format, int size})? pickAudioFile(
      dynamic decoded) {
    if (decoded is! Map<String, dynamic>) return null;
    final files = decoded['files'];
    if (files is! List) return null;
    ({String fileName, String format, int size})? best;
    var bestScore = -1;
    for (final f in files.whereType<Map<String, dynamic>>()) {
      final name = _str(f['name']);
      if (name == null) continue;
      final lower = name.toLowerCase();
      String? format;
      var score = 0;
      if (lower.endsWith('.mp3')) {
        format = 'mp3';
        score = 2;
      } else if (lower.endsWith('.flac')) {
        format = 'flac';
        score = 1;
      } else if (lower.endsWith('.ogg')) {
        format = 'ogg';
        score = 1;
      }
      if (format == null) continue;
      final size = int.tryParse(f['size']?.toString() ?? '') ?? 0;
      final rank = score * 1000000000 + size;
      if (rank > bestScore) {
        bestScore = rank;
        best = (fileName: name, format: format, size: size);
      }
    }
    return best;
  }

  Future<EchoCatalogTrack?> _trackForIdentifier(
    ({String identifier, String title, String creator}) doc,
    http.Client client,
  ) async {
    try {
      final metaRes = await client.get(
        Uri.parse(
            'https://archive.org/metadata/${Uri.encodeComponent(doc.identifier)}'),
      );
      if (metaRes.statusCode != 200) return null;
      final picked = pickAudioFile(jsonDecode(metaRes.body));
      if (picked == null) return null;
      final isMp3 = picked.format == 'mp3';
      return EchoCatalogTrack(
        id: 'ia-${doc.identifier}',
        title: doc.title,
        artist: doc.creator,
        sourceName: 'Internet Archive',
        coverArtUrl:
            'https://archive.org/services/img/${Uri.encodeComponent(doc.identifier)}',
        downloadUrl:
            'https://archive.org/download/${Uri.encodeComponent(doc.identifier)}/${Uri.encodeComponent(picked.fileName)}',
        sourceFormat: picked.format,
        durationSeconds: 0,
        availability: isMp3
            ? EchoAvailability.freeMp3Download
            : EchoAvailability.transcodeToMp3,
      );
    } catch (_) {
      return null;
    }
  }
}

/// User self-hosted libraries: OpenSubsonic/Navidrome (token auth) and
/// custom JSON playlist URLs. Credentials never leave secure storage.
class CustomAndSelfHostedProvider implements EchoCatalogProvider {
  CustomAndSelfHostedProvider({required this.configLoader});

  final Future<EchoSelfHostedConfig> Function() configLoader;

  @override
  String get sourceName => 'Self-Hosted';

  @override
  Future<List<EchoCuratedPlaylist>> fetchPlaylists({
    required String region,
    required http.Client client,
  }) async {
    final config = await configLoader();
    final out = <EchoCuratedPlaylist>[];
    if (config.hasSubsonic) {
      final pl = await _fetchSubsonic(config, region, client);
      if (pl != null) out.add(pl);
    }
    if (config.hasCustomJson) {
      final pl = await _fetchCustomJson(config, region, client);
      if (pl != null) out.add(pl);
    }
    return out;
  }

  ({String salt, String token}) _subsonicAuth(String password) {
    final salt = DateTime.now().microsecondsSinceEpoch.toRadixString(16);
    // md5(password + salt) per Subsonic spec.
    final token = crypto.md5.convert(utf8.encode('$password$salt')).toString();
    return (salt: salt, token: token);
  }

  Future<EchoCuratedPlaylist?> _fetchSubsonic(
    EchoSelfHostedConfig config,
    String region,
    http.Client client,
  ) async {
    try {
      final auth = _subsonicAuth(config.password);
      final base = config.baseUrl.replaceAll(RegExp(r'/+$'), '');
      final uri = Uri.parse('$base/rest/getRandomSongs').replace(
        queryParameters: {
          'u': config.username,
          't': auth.token,
          's': auth.salt,
          'v': '1.16.1',
          'c': 'Makaw',
          'size': '25',
        },
      );
      final res = await client.get(uri);
      if (res.statusCode != 200) return null;
      final tracks = parseSubsonicSongs(jsonDecode(res.body),
          baseUrl: base, auth: auth, user: config.username);
      if (tracks.isEmpty) return null;
      return EchoCuratedPlaylist(
        id: 'subsonic-random-$region',
        title: 'From Your Server',
        subtitle: 'OpenSubsonic random songs',
        category: 'Self-Hosted',
        region: region,
        sourceName: 'Self-Hosted',
        coverArtUrl: tracks.first.coverArtUrl,
        supportsFullMp3: true,
        tracks: tracks,
      );
    } catch (_) {
      return null;
    }
  }

  static List<EchoCatalogTrack> parseSubsonicSongs(
    dynamic decoded, {
    required String baseUrl,
    required ({String salt, String token}) auth,
    required String user,
  }) {
    final root = decoded is Map<String, dynamic> ? decoded['subsonic-response'] : null;
    if (root is! Map<String, dynamic>) return const [];
    final data = root['data'];
    if (data is! Map<String, dynamic>) return const [];
    final random = data['randomSongs'];
    if (random is! Map<String, dynamic>) return const [];
    final songs = random['song'];
    if (songs is! List) return const [];
    final base = baseUrl.replaceAll(RegExp(r'/+$'), '');
    String authed(String path, Map<String, String> extra) {
      final uri = Uri.parse('$base$path').replace(queryParameters: {
        'u': user,
        't': auth.token,
        's': auth.salt,
        'v': '1.16.1',
        'c': 'Makaw',
        ...extra,
      });
      return uri.toString();
    }

    final tracks = <EchoCatalogTrack>[];
    for (final s in songs.whereType<Map<String, dynamic>>()) {
      final id = _strOr(s['id'], 'sub-${tracks.length}');
      final suffix = (_str(s['suffix']) ?? 'mp3').toLowerCase();
      final isMp3 = suffix == 'mp3';
      tracks.add(EchoCatalogTrack(
        id: 'subsonic-$id',
        title: _strOr(s['title'], 'Unknown title'),
        artist: _strOr(s['artist'], 'Unknown Artist'),
        album: _strOr(s['album'], ''),
        genre: _strOr(s['genre'], ''),
        year: _intOf(s['year']),
        durationSeconds: _intOf(s['duration']),
        sourceName: 'Self-Hosted',
        coverArtUrl: s['coverArt'] != null
            ? authed('/rest/getCoverArt',
                {'id': s['coverArt'].toString(), 'size': '400'})
            : null,
        downloadUrl: authed('/rest/stream', {'id': id}),
        sourceFormat: suffix,
        availability: isMp3
            ? EchoAvailability.freeMp3Download
            : EchoAvailability.transcodeToMp3,
      ));
    }
    return tracks;
  }

  Future<EchoCuratedPlaylist?> _fetchCustomJson(
    EchoSelfHostedConfig config,
    String region,
    http.Client client,
  ) async {
    try {
      final res = await client.get(Uri.parse(config.customJsonUrl.trim()));
      if (res.statusCode != 200) return null;
      final tracks = parseCustomJson(jsonDecode(res.body));
      if (tracks.isEmpty) return null;
      return EchoCuratedPlaylist(
        id: 'custom-json-$region',
        title: 'Custom Playlist',
        subtitle: 'Your JSON source',
        category: 'Custom',
        region: region,
        sourceName: 'Self-Hosted',
        coverArtUrl: tracks.first.coverArtUrl,
        supportsFullMp3: true,
        tracks: tracks,
      );
    } catch (_) {
      return null;
    }
  }

  /// Tolerant custom-JSON parser: accepts a bare list or `{tracks:[…]}`
  /// with title/artist/album/url|audioUrl|downloadUrl/artwork fields.
  static List<EchoCatalogTrack> parseCustomJson(dynamic decoded) {
    final List<dynamic> items;
    if (decoded is List) {
      items = decoded;
    } else if (decoded is Map<String, dynamic> && decoded['tracks'] is List) {
      items = decoded['tracks'] as List;
    } else {
      return const [];
    }
    final tracks = <EchoCatalogTrack>[];
    for (final it in items.whereType<Map<String, dynamic>>()) {
      final url = _str(it['url']) ??
          _str(it['audioUrl']) ??
          _str(it['downloadUrl']) ??
          _str(it['streamUrl']);
      final preview = _str(it['preview']) ?? _str(it['previewUrl']);
      final isMp3 = url != null && url.toLowerCase().endsWith('.mp3');
      tracks.add(EchoCatalogTrack(
        id: 'custom-${it['id'] ?? tracks.length}',
        title: _strOr(it['title'], 'Unknown title'),
        artist: _strOr(it['artist'], 'Unknown Artist'),
        album: _strOr(it['album'], ''),
        genre: _strOr(it['genre'], ''),
        year: _intOf(it['year']),
        durationSeconds: _intOf(it['duration']) != 0
            ? _intOf(it['duration'])
            : _intOf(it['durationSeconds']),
        sourceName: 'Self-Hosted',
        coverArtUrl: _str(it['artwork']) ?? _str(it['artworkUrl']) ?? _str(it['coverArtUrl']),
        previewUrl: preview,
        downloadUrl: url,
        sourceFormat: url == null
            ? null
            : (isMp3 ? 'mp3' : (url.contains('.flac') ? 'flac' : 'mp3')),
        availability: url != null
            ? (isMp3
                ? EchoAvailability.freeMp3Download
                : EchoAvailability.transcodeToMp3)
            : EchoAvailability.preview30sOnly,
      ));
    }
    return tracks;
  }
}

/// Zero-network curated collections (also the offline fallback when no
/// provider is configured/reachable). Tracks stay playable when matched
/// to the local library by the resolver.
class BuiltInOfflineCuratedCatalog implements EchoCatalogProvider {
  const BuiltInOfflineCuratedCatalog({this.localChartsLoader});

  /// Builds playable charts from the device's own Echo library
  /// (most played / recently played / favorites). When it returns
  /// nothing, the static offline collections below are used instead.
  final List<EchoCuratedPlaylist> Function(String region)? localChartsLoader;

  @override
  String get sourceName => 'Curated Charts';

  @override
  Future<List<EchoCuratedPlaylist>> fetchPlaylists({
    required String region,
    required http.Client client,
  }) async {
    final local = localChartsLoader?.call(region);
    debugPrint(
        '[EchoDiscover] BuiltIn local charts=${local?.length} loader=${localChartsLoader != null}');
    if (local != null && local.isNotEmpty) return local;
    final ng = region == EchoRegions.nigeria;
    final tracks = ng ? _nigeria() : _global();
    return [
      EchoCuratedPlaylist(
        id: ng ? 'builtin-ng' : 'builtin-global',
        title: ng ? 'Naija Essentials' : 'Global Essentials',
        subtitle: 'Built-in · works offline',
        category: 'Curated',
        region: region,
        sourceName: 'Curated Charts',
        tracks: tracks,
      ),
    ];
  }

  List<EchoCatalogTrack> _nigeria() => [
        _t('cur-ng-1', 'Last Last', 'Burna Boy', 'Love, Damini', 'Afrobeats', 2022, 172),
        _t('cur-ng-2', 'Essence', 'Wizkid (feat. Tems)', 'Made in Lagos', 'Afrobeats', 2020, 248),
        _t('cur-ng-3', 'Calm Down', 'Rema', 'Rave & Roses', 'Afrobeats', 2022, 219),
        _t('cur-ng-4', 'Unavailable', 'Davido', 'Timeless', 'Afrobeats', 2023, 169),
        _t('cur-ng-5', 'Bandana', 'Fireboy DML', 'Playboy', 'Afrobeats', 2022, 170),
        _t('cur-ng-6', 'Peru', 'Fireboy DML', 'Apollo', 'Afrobeats', 2021, 172),
      ];

  List<EchoCatalogTrack> _global() => [
        _t('cur-gl-1', 'Blinding Lights', 'The Weeknd', 'After Hours', 'Pop', 2019, 202),
        _t('cur-gl-2', 'Levitating', 'Dua Lipa', 'Future Nostalgia', 'Pop', 2020, 203),
        _t('cur-gl-3', 'As It Was', "Harry Styles", "Harry's House", 'Pop', 2022, 167),
        _t('cur-gl-4', 'Stay', 'The Kid LAROI, Justin Bieber', 'F*CK LOVE 3', 'Pop', 2021, 141),
        _t('cur-gl-5', 'Good 4 U', 'Olivia Rodrigo', 'SOUR', 'Pop', 2021, 178),
        _t('cur-gl-6', 'Heat Waves', 'Glass Animals', 'Dreamland', 'Indie', 2020, 238),
      ];

  EchoCatalogTrack _t(
    String id,
    String title,
    String artist,
    String album,
    String genre,
    int year,
    int durationSeconds,
  ) =>
      EchoCatalogTrack(
        id: id,
        title: title,
        artist: artist,
        album: album,
        genre: genre,
        year: year,
        durationSeconds: durationSeconds,
        sourceName: 'Curated Charts',
        availability: EchoAvailability.preview30sOnly,
      );
}

/// Playable offline charts built from the local Echo library:
/// Most Played, Recently Played, and Favorites (all resolve to local
/// files, so every row plays immediately with zero network).
class EchoLocalCharts {
  EchoLocalCharts._();

  static List<EchoCuratedPlaylist> build({
    required List<SongInfo> songs,
    required Map<String, int> playCounts,
    required Map<String, int> lastPlayedMs,
    required List<int> favoriteIds,
    required String region,
  }) {
    if (songs.isEmpty) return const [];
    EchoCatalogTrack toTrack(SongInfo s) => EchoCatalogTrack(
          id: 'local-${s.id}',
          title: s.displayTitle,
          artist: s.displayArtist,
          album: s.displayAlbum == 'Unknown Album' ? '' : s.displayAlbum,
          durationSeconds: s.duration ~/ 1000,
          sourceName: 'Your Library',
          resolvedLocalPath: s.filePath,
          availability: EchoAvailability.inLocalLibrary,
        );

    EchoCuratedPlaylist chart(String id, String title, List<SongInfo> items) =>
        EchoCuratedPlaylist(
          id: id,
          title: title,
          subtitle: 'From your library · plays offline',
          category: 'Your Library',
          region: region,
          sourceName: 'Your Library',
          tracks: items.map(toTrack).toList(),
        );

    final out = <EchoCuratedPlaylist>[];
    final mostPlayed = songs.where((s) => (playCounts[s.filePath] ?? 0) > 0).toList()
      ..sort((a, b) =>
          (playCounts[b.filePath] ?? 0).compareTo(playCounts[a.filePath] ?? 0));
    if (mostPlayed.isNotEmpty) {
      out.add(chart('local-most-played', 'Most Played', mostPlayed.take(25).toList()));
    }
    final recent = songs.where((s) => (lastPlayedMs[s.filePath] ?? 0) > 0).toList()
      ..sort((a, b) => (lastPlayedMs[b.filePath] ?? 0)
          .compareTo(lastPlayedMs[a.filePath] ?? 0));
    if (recent.isNotEmpty) {
      out.add(chart('local-recent', 'Recently Played', recent.take(25).toList()));
    }
    final favSet = favoriteIds.toSet();
    final favorites = songs.where((s) => favSet.contains(s.id)).toList();
    if (favorites.isNotEmpty) {
      out.add(chart('local-favorites', 'Favorites', favorites.take(25).toList()));
    }
    return out;
  }
}
