import 'package:http/http.dart' as http;

/// Shared Echo Discover catalog contract (`AN-PARITY-ECHODISCOVER`),
/// mirroring Windows `EchoDiscoverService.cs` records and badge logic so
/// both platforms present identical availability states.

enum EchoAvailability {
  freeMp3Download,
  transcodeToMp3,
  inLocalLibrary,
  preview30sOnly,
}

class EchoCatalogTrack {
  final String id;
  final String title;
  final String artist;
  final String album;
  final String genre;
  final int year;
  final int durationSeconds;
  final String sourceName;
  String? coverArtUrl;
  String? previewUrl;
  final String? downloadUrl;
  final String? sourceFormat;
  EchoAvailability availability;

  /// Set by [EchoLibraryResolver] when the track exists locally.
  String? resolvedLocalPath;

  /// Set by the download manager once saved offline.
  bool isDownloaded;

  EchoCatalogTrack({
    required this.id,
    required this.title,
    required this.artist,
    this.album = '',
    this.genre = '',
    this.year = 0,
    this.durationSeconds = 0,
    required this.sourceName,
    this.coverArtUrl,
    this.previewUrl,
    this.downloadUrl,
    this.sourceFormat,
    required this.availability,
    this.resolvedLocalPath,
    this.isDownloaded = false,
  });

  String get subtitleLabel => album.trim().isEmpty ? artist : '$artist · $album';

  String get durationLabel => durationSeconds > 0
      ? '${durationSeconds ~/ 60}:${(durationSeconds % 60).toString().padLeft(2, '0')}'
      : '—';

  bool get isInLocalLibrary =>
      resolvedLocalPath != null && resolvedLocalPath!.isNotEmpty;

  String get availabilityBadge {
    if (isDownloaded) return 'Downloaded ✓';
    return switch (availability) {
      EchoAvailability.inLocalLibrary => 'In Library ✓',
      EchoAvailability.freeMp3Download =>
        isInLocalLibrary ? 'Free MP3 · In Library ✓' : 'Free MP3',
      EchoAvailability.transcodeToMp3 =>
        isInLocalLibrary ? 'Free Audio · In Library ✓' : 'Free Audio → MP3',
      EchoAvailability.preview30sOnly =>
        (previewUrl != null && previewUrl!.isNotEmpty)
            ? (sourceName == 'Audius' ? 'Full Stream' : '30s Preview')
            : 'Chart Entry',
    };
  }

  bool get canDownloadMp3 =>
      (availability == EchoAvailability.freeMp3Download ||
          availability == EchoAvailability.transcodeToMp3) &&
      downloadUrl != null &&
      downloadUrl!.isNotEmpty;

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'artist': artist,
        'album': album,
        'genre': genre,
        'year': year,
        'durationSeconds': durationSeconds,
        'sourceName': sourceName,
        'coverArtUrl': coverArtUrl,
        'previewUrl': previewUrl,
        'downloadUrl': downloadUrl,
        'sourceFormat': sourceFormat,
        'availability': availability.name,
        'resolvedLocalPath': resolvedLocalPath,
        'isDownloaded': isDownloaded,
      };

  factory EchoCatalogTrack.fromJson(Map<String, dynamic> json) {
    return EchoCatalogTrack(
      id: json['id']?.toString() ?? '',
      title: json['title']?.toString() ?? '',
      artist: json['artist']?.toString() ?? '',
      album: json['album']?.toString() ?? '',
      genre: json['genre']?.toString() ?? '',
      year: (json['year'] as num?)?.toInt() ?? 0,
      durationSeconds: (json['durationSeconds'] as num?)?.toInt() ?? 0,
      sourceName: json['sourceName']?.toString() ?? '',
      coverArtUrl: json['coverArtUrl']?.toString(),
      previewUrl: json['previewUrl']?.toString(),
      downloadUrl: json['downloadUrl']?.toString(),
      sourceFormat: json['sourceFormat']?.toString(),
      availability: EchoAvailability.values.firstWhere(
        (a) => a.name == json['availability'],
        orElse: () => EchoAvailability.preview30sOnly,
      ),
      resolvedLocalPath: json['resolvedLocalPath']?.toString(),
      isDownloaded: json['isDownloaded'] == true,
    );
  }
}

class EchoCuratedPlaylist {
  final String id;
  final String title;
  final String subtitle;
  final String category;
  final String region;
  final String sourceName;
  final String? coverArtUrl;
  final bool supportsFullMp3;
  final List<EchoCatalogTrack> tracks;

  EchoCuratedPlaylist({
    required this.id,
    required this.title,
    this.subtitle = '',
    this.category = '',
    this.region = 'Global',
    required this.sourceName,
    this.coverArtUrl,
    this.supportsFullMp3 = false,
    required this.tracks,
  });

  String get trackCountBadge =>
      tracks.length == 1 ? '1 track' : '${tracks.length} tracks';

  int get downloadableCount => tracks.where((t) => t.canDownloadMp3).length;

  String get sourceBadge => supportsFullMp3 || downloadableCount > 0
      ? '$sourceName · $downloadableCount MP3'
      : '$sourceName · Charts & Previews';

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'subtitle': subtitle,
        'category': category,
        'region': region,
        'sourceName': sourceName,
        'coverArtUrl': coverArtUrl,
        'supportsFullMp3': supportsFullMp3,
        'tracks': tracks.map((t) => t.toJson()).toList(),
      };

  factory EchoCuratedPlaylist.fromJson(Map<String, dynamic> json) {
    final rawTracks = json['tracks'];
    return EchoCuratedPlaylist(
      id: json['id']?.toString() ?? '',
      title: json['title']?.toString() ?? '',
      subtitle: json['subtitle']?.toString() ?? '',
      category: json['category']?.toString() ?? '',
      region: json['region']?.toString() ?? 'Global',
      sourceName: json['sourceName']?.toString() ?? '',
      coverArtUrl: json['coverArtUrl']?.toString(),
      supportsFullMp3: json['supportsFullMp3'] == true,
      tracks: rawTracks is List
          ? rawTracks
              .whereType<Map<String, dynamic>>()
              .map(EchoCatalogTrack.fromJson)
              .toList()
          : <EchoCatalogTrack>[],
    );
  }
}

/// Self-hosted source configuration (OpenSubsonic/Navidrome or custom
/// JSON). Credentials live in flutter_secure_storage (facade-managed);
/// the base URL may live in prefs.
class EchoSelfHostedConfig {
  final String baseUrl;
  final String username;
  final String password;
  final String customJsonUrl;

  const EchoSelfHostedConfig({
    this.baseUrl = '',
    this.username = '',
    this.password = '',
    this.customJsonUrl = '',
  });

  bool get hasSubsonic =>
      baseUrl.trim().isNotEmpty && username.trim().isNotEmpty;

  bool get hasCustomJson => customJsonUrl.trim().isNotEmpty;

  bool get isConfigured => hasSubsonic || hasCustomJson;
}

/// Normalized catalog provider contract shared by every Echo Discover
/// source (charts, downloadable catalogs, self-hosted, offline built-in).
abstract class EchoCatalogProvider {
  String get sourceName;

  Future<List<EchoCuratedPlaylist>> fetchPlaylists({
    required String region,
    required http.Client client,
  });
}

/// Region keys used by the Discover UI and cache.
class EchoRegions {
  EchoRegions._();

  static const String global = 'Global';
  static const String nigeria = 'Nigeria';
  static const String us = 'US';
  static const String uk = 'UK';

  static const List<String> all = [global, nigeria, us, uk];

  static String appleStorefront(String region) => switch (region) {
        nigeria => 'ng',
        uk => 'gb',
        us => 'us',
        _ => 'us',
      };
}
