import 'dart:convert';

import 'package:http/http.dart' as http;

/// Artist/album facts for the Now Playing tap-info sheets, sourced from
/// keyless public APIs (Deezer catalog/search + Wikipedia intro extracts).
/// Everything degrades gracefully: any failed lookup yields null/empty
/// sections rather than an error wall, so offline use simply says so.
class ArtistAlbumInfo {
  final String title;
  final String coverUrl;
  final String releaseDate;
  final String link;
  final int trackCount;

  const ArtistAlbumInfo({
    required this.title,
    this.coverUrl = '',
    this.releaseDate = '',
    this.link = '',
    this.trackCount = 0,
  });
}

class ArtistTopTrack {
  final String title;
  final String previewUrl;
  final String link;

  const ArtistTopTrack({
    required this.title,
    this.previewUrl = '',
    this.link = '',
  });
}

class AlbumTrackInfo {
  final String title;
  final String previewUrl;
  final int durationSec;

  const AlbumTrackInfo({
    required this.title,
    this.previewUrl = '',
    this.durationSec = 0,
  });
}

class ArtistInfo {
  final String name;
  final String pictureUrl;
  final int fans;
  final String link;
  final String bio;
  final List<ArtistAlbumInfo> albums;
  final List<ArtistTopTrack> topTracks;

  const ArtistInfo({
    required this.name,
    this.pictureUrl = '',
    this.fans = 0,
    this.link = '',
    this.bio = '',
    this.albums = const [],
    this.topTracks = const [],
  });
}

class AlbumInfo {
  final String title;
  final String artist;
  final String coverUrl;
  final String releaseDate;
  final String link;
  final List<AlbumTrackInfo> tracks;

  const AlbumInfo({
    required this.title,
    this.artist = '',
    this.coverUrl = '',
    this.releaseDate = '',
    this.link = '',
    this.tracks = const [],
  });
}

class ArtistInfoService {
  ArtistInfoService({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  Future<Map<String, dynamic>?> _getJson(Uri uri) async {
    try {
      final resp = await _client.get(uri).timeout(const Duration(seconds: 10));
      if (resp.statusCode < 200 || resp.statusCode >= 300) return null;
      final decoded = jsonDecode(resp.body);
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (_) {
      return null;
    }
  }

  /// Parses a Deezer artist object (`/search/artist` first hit).
  static ArtistInfo? parseDeezerArtist(Map<String, dynamic>? json) {
    if (json == null) return null;
    final name = json['name']?.toString().trim() ?? '';
    if (name.isEmpty) return null;
    return ArtistInfo(
      name: name,
      pictureUrl: (json['picture_xl'] ?? json['picture_medium'] ?? '')
          .toString(),
      fans: (json['nb_fan'] as num?)?.toInt() ?? 0,
      link: (json['link'] ?? '').toString(),
    );
  }

  static List<ArtistAlbumInfo> parseDeezerAlbums(Map<String, dynamic>? json) {
    final data = json?['data'];
    if (data is! List) return const [];
    return [
      for (final item in data.whereType<Map<String, dynamic>>())
        ArtistAlbumInfo(
          title: (item['title'] ?? '').toString(),
          coverUrl: (item['cover_xl'] ?? item['cover_medium'] ?? '')
              .toString(),
          releaseDate: (item['release_date'] ?? '').toString(),
          link: (item['link'] ?? '').toString(),
          trackCount: (item['nb_tracks'] as num?)?.toInt() ?? 0,
        ),
    ];
  }

  static List<ArtistTopTrack> parseDeezerTopTracks(
      Map<String, dynamic>? json) {
    final data = json?['data'];
    if (data is! List) return const [];
    return [
      for (final item in data.whereType<Map<String, dynamic>>())
        ArtistTopTrack(
          title: (item['title'] ?? '').toString(),
          previewUrl: (item['preview'] ?? '').toString(),
          link: (item['link'] ?? '').toString(),
        ),
    ];
  }

  static String parseWikipediaIntro(Map<String, dynamic>? json) {
    final query = json?['query'];
    if (query is! Map<String, dynamic>) return '';
    final pages = query['pages'];
    if (pages is! Map<String, dynamic>) return '';
    for (final page in pages.values.whereType<Map<String, dynamic>>()) {
      final extract = page['extract']?.toString().trim() ?? '';
      if (extract.isNotEmpty) return extract;
    }
    return '';
  }

  Future<ArtistInfo?> fetchArtist(String artistName) async {
    final name = artistName.trim();
    if (name.isEmpty || name.toLowerCase() == 'unknown artist') return null;
    final search = await _getJson(Uri.parse(
        'https://api.deezer.com/search/artist?q=${Uri.encodeQueryComponent(name)}&limit=1'));
    final hit = (search?['data'] as List?)?.whereType<Map<String, dynamic>>().firstOrNull;
    final base = parseDeezerArtist(hit);
    if (base == null) return null;
    final artistId = hit?['id']?.toString() ?? '';

    final results = await Future.wait([
      artistId.isEmpty
          ? Future<Map<String, dynamic>?>.value(null)
          : _getJson(Uri.parse(
              'https://api.deezer.com/artist/$artistId/albums?limit=12')),
      artistId.isEmpty
          ? Future<Map<String, dynamic>?>.value(null)
          : _getJson(Uri.parse(
              'https://api.deezer.com/artist/$artistId/top?limit=5')),
      _getJson(Uri.parse(
          'https://en.wikipedia.org/w/api.php?action=query&prop=extracts&explaintext=1&exintro=1&redirects=1&format=json&titles=${Uri.encodeQueryComponent(name)}')),
    ]);
    return ArtistInfo(
      name: base.name,
      pictureUrl: base.pictureUrl,
      fans: base.fans,
      link: base.link,
      bio: parseWikipediaIntro(results[2]),
      albums: parseDeezerAlbums(results[0]),
      topTracks: parseDeezerTopTracks(results[1]),
    );
  }

  Future<AlbumInfo?> fetchAlbum(String album, String artist) async {
    final q = Uri.encodeQueryComponent('album:"$album" artist:"$artist"');
    final search =
        await _getJson(Uri.parse('https://api.deezer.com/search/album?q=$q&limit=1'));
    final hit = (search?['data'] as List?)?.whereType<Map<String, dynamic>>().firstOrNull;
    if (hit == null) return null;
    final id = hit['id']?.toString() ?? '';
    if (id.isEmpty) return null;
    final detail = await _getJson(Uri.parse('https://api.deezer.com/album/$id'));
    final tracksJson = detail?['tracks'];
    final tracks = <AlbumTrackInfo>[];
    if (tracksJson is Map<String, dynamic>) {
      final data = tracksJson['data'];
      if (data is List) {
        for (final item in data.whereType<Map<String, dynamic>>()) {
          tracks.add(AlbumTrackInfo(
            title: (item['title'] ?? '').toString(),
            previewUrl: (item['preview'] ?? '').toString(),
            durationSec: (item['duration'] as num?)?.toInt() ?? 0,
          ));
        }
      }
    }
    return AlbumInfo(
      title: (hit['title'] ?? album).toString(),
      artist: ((hit['artist'] as Map?)?['name'] ?? artist).toString(),
      coverUrl: (hit['cover_xl'] ?? hit['cover_medium'] ?? '').toString(),
      releaseDate: (hit['release_date'] ?? detail?['release_date'] ?? '')
          .toString(),
      link: (hit['link'] ?? detail?['link'] ?? '').toString(),
      tracks: tracks,
    );
  }
}
