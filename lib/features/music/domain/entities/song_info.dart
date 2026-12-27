import 'dart:io';

import '../../../../core/utils/media_filename_heuristics.dart';

class SongInfo {
  final int id;
  final String title;
  final String artist;
  final String album;
  final String filePath;
  final int duration;
  final int albumId;
  final int size;

  /// User-facing origin for streamed/Discover tracks (e.g. "Makaw Discover").
  /// Empty for ordinary local files.
  final String sourceLabel;

  /// Remote cover art URL for streamed tracks; local files use [filePath].
  final String? artworkUrl;

  SongInfo({
    required this.id,
    required this.title,
    required this.artist,
    required this.album,
    required this.filePath,
    this.duration = 0,
    this.albumId = -1,
    this.size = 0,
    this.sourceLabel = '',
    this.artworkUrl,
  });

  bool get isStream =>
      filePath.startsWith('http://') ||
      filePath.startsWith('https://') ||
      filePath.startsWith('yt-resolve:');

  String get displayTitle =>
      title.isNotEmpty
          ? title
          : MediaFilenameHeuristics.stripExtension(
              filePath.split(Platform.pathSeparator).last,
            );
  String get displayArtist =>
      artist.isNotEmpty && artist != '<unknown>' ? artist : 'Unknown Artist';
  String get displayAlbum {
    final a = album.trim();
    if (a.isEmpty || a == '<unknown>' || a.startsWith('http://') || a.startsWith('https://')) {
      return 'Unknown Album';
    }
    return a;
  }

  String get fileName {
    if (isStream) {
      final segs = Uri.tryParse(filePath)?.pathSegments;
      if (segs != null && segs.isNotEmpty) return segs.last;
    }
    return filePath.split(Platform.pathSeparator).last;
  }

  String get formatBadge {
    if (isStream) return '';
    final dot = filePath.lastIndexOf('.');
    final slash = filePath.lastIndexOf('/') > filePath.lastIndexOf('\\')
        ? filePath.lastIndexOf('/')
        : filePath.lastIndexOf('\\');
    if (dot > slash && dot < filePath.length - 1) {
      final ext = filePath.substring(dot + 1).toUpperCase();
      if (ext.isNotEmpty && ext.length <= 5 && RegExp(r'^[A-Z0-9]+$').hasMatch(ext)) {
        return ext;
      }
    }
    return '';
  }

  String get sourceBadge => sourceLabel.trim().isNotEmpty
      ? sourceLabel.trim()
      : (isStream ? 'Stream' : '');

  bool get isLossless {
    final ext = formatBadge.toUpperCase();
    return ext == 'FLAC' || ext == 'WAV' || ext == 'ALAC';
  }

  SongInfo copyWith({
    int? id,
    String? title,
    String? artist,
    String? album,
    String? filePath,
    int? duration,
    int? albumId,
    int? size,
    String? sourceLabel,
    String? artworkUrl,
  }) {
    return SongInfo(
      id: id ?? this.id,
      title: title ?? this.title,
      artist: artist ?? this.artist,
      album: album ?? this.album,
      filePath: filePath ?? this.filePath,
      duration: duration ?? this.duration,
      albumId: albumId ?? this.albumId,
      size: size ?? this.size,
      sourceLabel: sourceLabel ?? this.sourceLabel,
      artworkUrl: artworkUrl ?? this.artworkUrl,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'artist': artist,
    'album': album,
    'filePath': filePath,
    'duration': duration,
    'albumId': albumId,
    'size': size,
    if (sourceLabel.isNotEmpty) 'sourceLabel': sourceLabel,
    if (artworkUrl != null && artworkUrl!.isNotEmpty) 'artworkUrl': artworkUrl,
  };

  static SongInfo fromJson(Map<String, dynamic> j) => SongInfo(
    id: j['id'] ?? 0,
    title: j['title'] ?? '',
    artist: j['artist'] ?? '',
    album: j['album'] ?? '',
    filePath: j['filePath'] ?? '',
    duration: j['duration'] ?? 0,
    albumId: j['albumId'] ?? -1,
    size: j['size'] ?? 0,
    sourceLabel: j['sourceLabel']?.toString() ?? '',
    artworkUrl: j['artworkUrl']?.toString(),
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SongInfo && id == other.id && filePath == other.filePath;

  @override
  int get hashCode => Object.hash(id, filePath);

  @override
  String toString() => 'SongInfo(id: $id, title: $displayTitle, artist: $displayArtist)';
}
