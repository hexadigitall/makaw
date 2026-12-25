import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../../../../core/platform/file_exclusion_filter.dart';
import '../../../../../core/platform/platform_paths.dart';
import '../../../../documents/data/services/file_action_service.dart';
import '../../../../documents/domain/document_creation_policy.dart';
import '../../../application/audio_tag_editor_service.dart';
import '../../../application/song_title_cleaner.dart';
import 'echo_catalog.dart';
import 'echo_library_resolver.dart';

enum EchoTrackJobStatus {
  queued,
  downloading,
  transcoding,
  tagging,
  paused,
  completed,
  skippedExisting,
  failed,
  cancelled,
}

extension EchoTrackJobStatusX on EchoTrackJobStatus {
  bool get isTerminal =>
      this == EchoTrackJobStatus.completed ||
      this == EchoTrackJobStatus.skippedExisting ||
      this == EchoTrackJobStatus.failed ||
      this == EchoTrackJobStatus.cancelled;

  String get label => switch (this) {
        EchoTrackJobStatus.queued => 'Queued',
        EchoTrackJobStatus.downloading => 'Downloading',
        EchoTrackJobStatus.transcoding => 'Converting to MP3',
        EchoTrackJobStatus.tagging => 'Tagging',
        EchoTrackJobStatus.paused => 'Paused',
        EchoTrackJobStatus.completed => 'Downloaded',
        EchoTrackJobStatus.skippedExisting => 'Already downloaded',
        EchoTrackJobStatus.failed => 'Failed',
        EchoTrackJobStatus.cancelled => 'Cancelled',
      };
}

class EchoTrackJob {
  final String trackId;
  final String title;
  final String artist;
  final String album;
  final String genre;
  final int year;
  final int trackNumber;
  final String? coverArtUrl;
  final String? downloadUrl;
  final String sourceFormat;

  EchoTrackJobStatus status = EchoTrackJobStatus.queued;
  String? finalPath;
  String? partPath;
  String? etag;
  int bytesDone = 0;
  int bytesTotal = -1;
  String? error;
  bool savedNativeFormat = false;

  EchoTrackJob({
    required this.trackId,
    required this.title,
    required this.artist,
    this.album = '',
    this.genre = '',
    this.year = 0,
    this.trackNumber = 0,
    this.coverArtUrl,
    this.downloadUrl,
    this.sourceFormat = 'mp3',
  });

  double get progress {
    if (bytesTotal > 0) {
      return (bytesDone / bytesTotal).clamp(0.0, 1.0);
    }
    return status == EchoTrackJobStatus.completed ||
            status == EchoTrackJobStatus.skippedExisting
        ? 1.0
        : 0.0;
  }

  Map<String, dynamic> toJson() => {
        'trackId': trackId,
        'title': title,
        'artist': artist,
        'album': album,
        'genre': genre,
        'year': year,
        'trackNumber': trackNumber,
        'coverArtUrl': coverArtUrl,
        'downloadUrl': downloadUrl,
        'sourceFormat': sourceFormat,
        'status': status.name,
        'finalPath': finalPath,
        'partPath': partPath,
        'etag': etag,
        'bytesDone': bytesDone,
        'bytesTotal': bytesTotal,
        'error': error,
        'savedNativeFormat': savedNativeFormat,
      };

  factory EchoTrackJob.fromJson(Map<String, dynamic> json) {
    final job = EchoTrackJob(
      trackId: json['trackId']?.toString() ?? '',
      title: json['title']?.toString() ?? '',
      artist: json['artist']?.toString() ?? '',
      album: json['album']?.toString() ?? '',
      genre: json['genre']?.toString() ?? '',
      year: (json['year'] as num?)?.toInt() ?? 0,
      trackNumber: (json['trackNumber'] as num?)?.toInt() ?? 0,
      coverArtUrl: json['coverArtUrl']?.toString(),
      downloadUrl: json['downloadUrl']?.toString(),
      sourceFormat: json['sourceFormat']?.toString() ?? 'mp3',
    );
    job.status = EchoTrackJobStatus.values.firstWhere(
      (s) => s.name == json['status'],
      orElse: () => EchoTrackJobStatus.queued,
    );
    job.finalPath = json['finalPath']?.toString();
    job.partPath = json['partPath']?.toString();
    job.etag = json['etag']?.toString();
    job.bytesDone = (json['bytesDone'] as num?)?.toInt() ?? 0;
    job.bytesTotal = (json['bytesTotal'] as num?)?.toInt() ?? -1;
    job.error = json['error']?.toString();
    job.savedNativeFormat = json['savedNativeFormat'] == true;
    return job;
  }
}

class EchoPlaylistJob {
  final String id;
  final String playlistId;
  final String title;
  final String folderPath;
  final int createdAtMs;
  final List<EchoTrackJob> tracks;
  bool finalized = false;

  EchoPlaylistJob({
    required this.id,
    this.playlistId = '',
    required this.title,
    required this.folderPath,
    required this.createdAtMs,
    required this.tracks,
  });

  int get doneCount => tracks
      .where((t) =>
          t.status == EchoTrackJobStatus.completed ||
          t.status == EchoTrackJobStatus.skippedExisting)
      .length;

  double get progress {
    if (tracks.isEmpty) return 1;
    var done = 0.0;
    for (final t in tracks) {
      done += t.progress;
    }
    return (done / tracks.length).clamp(0.0, 1.0);
  }

  bool get isFinished => tracks.every((t) => t.status.isTerminal);

  Map<String, dynamic> toJson() => {
        'id': id,
        'playlistId': playlistId,
        'title': title,
        'folderPath': folderPath,
        'createdAtMs': createdAtMs,
        'finalized': finalized,
        'tracks': tracks.map((t) => t.toJson()).toList(),
      };

  factory EchoPlaylistJob.fromJson(Map<String, dynamic> json) {
    final raw = json['tracks'];
    return EchoPlaylistJob(
      id: json['id']?.toString() ?? '',
      playlistId: json['playlistId']?.toString() ?? '',
      title: json['title']?.toString() ?? '',
      folderPath: json['folderPath']?.toString() ?? '',
      createdAtMs: (json['createdAtMs'] as num?)?.toInt() ?? 0,
      tracks: raw is List
          ? raw.whereType<Map<String, dynamic>>().map(EchoTrackJob.fromJson).toList()
          : <EchoTrackJob>[],
    )..finalized = json['finalized'] == true;
  }
}

/// Optional lookup for tracks already available in the user's music library
/// (e.g. the same song downloaded earlier or present on device). Returning a
/// non-empty path marks the track as `skippedExisting` without any network.
typedef EchoExistingDownloadResolver = Future<String?> Function(
    String trackId, String title, String artist);

typedef EchoPlaylistReadyCallback = Future<void> Function(
  String folderPath,
  String title,
  List<String> downloadedPaths,
);

/// Resolves a fresh direct stream URL for ephemeral-source tracks
/// (YouTube googlevideo URLs expire; see `yt-resolve:` sentinels).
typedef EchoStreamResolver = Future<({String url, String format})?>
    Function(String videoId);

class _PauseSignal implements Exception {}

/// Bounded (2-worker) offline MP3 playlist downloader with a persistent
/// JSON journal, HTTP Range resume with ETag validation, SkipExisting,
/// optional FFmpeg libmp3lame transcoding (graceful native fallback),
/// automatic ID3v2.3+APIC tagging, sibling `.m3u8`, and best-effort
/// LRCLIB `.lrc` fetch. Mirrors Windows `EchoPlaylistDownloadManager`.
class EchoPlaylistDownloadManager extends ChangeNotifier {
  EchoPlaylistDownloadManager({
    http.Client Function()? clientFactory,
    Directory? journalDirOverride,
    Directory? targetRootOverride,
    this.onPlaylistReady,
    this.onResolveStream,
    this.existingDownloadResolver,
    this.transcodeBitrateKbps = 192,
  })  : _clientFactory = clientFactory ?? http.Client.new,
        _journalDirOverride = journalDirOverride,
        _targetRootOverride = targetRootOverride;

  final EchoPlaylistReadyCallback? onPlaylistReady;
  final EchoStreamResolver? onResolveStream;
  final EchoExistingDownloadResolver? existingDownloadResolver;
  final int transcodeBitrateKbps;
  final http.Client Function() _clientFactory;
  final Directory? _journalDirOverride;
  final Directory? _targetRootOverride;

  static const int maxWorkers = 2;
  static const String journalFileName = 'echo-discover-queue.json';

  final List<EchoPlaylistJob> _jobs = [];
  List<EchoPlaylistJob> get jobs => List.unmodifiable(_jobs);

  bool _loaded = false;
  int _activeWorkers = 0;
  int _idSeq = 0;
  int _lastSaveMs = 0;
  final Set<String> _pauseFlags = {};
  final Set<String> _cancelFlags = {};

  String _key(EchoPlaylistJob job, EchoTrackJob track) =>
      '${job.id}:${track.trackId}';

  Future<Directory> _journalDir() async {
    if (_journalDirOverride != null) return _journalDirOverride;
    final docs = await getApplicationDocumentsDirectory();
    return Directory(p.join(docs.path, 'Makaw'));
  }

  Future<Directory> _targetRoot() async {
    if (_targetRootOverride != null) return _targetRootOverride;
    if (Platform.isAndroid) {
      final root = Directory(p.join(
        PlatformPaths.storageRoot(),
        'Music',
        'Makaw Downloads',
      ));
      try {
        root.createSync(recursive: true);
        return root;
      } catch (_) {}
    }
    final docs = await getApplicationDocumentsDirectory();
    final fallback = Directory(p.join(docs.path, 'Makaw Downloads'));
    fallback.createSync(recursive: true);
    return fallback;
  }

  Future<File> _journalFile() async =>
      File(p.join((await _journalDir()).path, journalFileName));

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final file = await _journalFile();
      if (await file.exists()) {
        final decoded = jsonDecode(await file.readAsString());
        if (decoded is List) {
          _jobs
            ..clear()
            ..addAll(decoded
                .whereType<Map<String, dynamic>>()
                .map(EchoPlaylistJob.fromJson)
                .where((j) => j.id.isNotEmpty));
        }
      }
    } catch (_) {
      _jobs.clear();
    }
    // Interrupted workers resume as queued (their .part files survive).
    for (final job in _jobs) {
      for (final track in job.tracks) {
        if (track.status == EchoTrackJobStatus.downloading ||
            track.status == EchoTrackJobStatus.transcoding ||
            track.status == EchoTrackJobStatus.tagging) {
          track.status = EchoTrackJobStatus.queued;
        }
      }
    }
    notifyListeners();
    _pump();
  }

  Future<void> _persist({bool force = false}) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (!force && now - _lastSaveMs < 800) return;
    _lastSaveMs = now;
    try {
      final file = await _journalFile();
      await file.parent.create(recursive: true);
      final tmp = File('${file.path}.tmp');
      await tmp.writeAsString(
        jsonEncode(_jobs.map((j) => j.toJson()).toList()),
        flush: true,
      );
      try {
        await tmp.rename(file.path);
      } catch (_) {
        await file.writeAsString(await tmp.readAsString(), flush: true);
        try {
          await tmp.delete();
        } catch (_) {}
      }
    } catch (_) {}
  }

  static const Set<String> _audioExts = {
    '.mp3',
    '.m4a',
    '.mp4',
    '.webm',
    '.opus',
    '.wav',
    '.flac',
    '.ogg',
    '.aac',
  };

  /// Real container sniffed from file bytes (Windows `EchoAudioSniffer`
  /// parity). Declared formats lie often enough (AAC/MP4 served as .mp3)
  /// that naming/transcode decisions must trust bytes over metadata.
  static String sniffExtensionForBytes(List<int> head) {
    bool has(int i, int v) => head.length > i && head[i] == v;
    if (head.length >= 3 && has(0, 0x49) && has(1, 0x44) && has(2, 0x33)) return '.mp3'; // ID3
    if (head.length >= 8 &&
        has(4, 0x66) && has(5, 0x74) && has(6, 0x79) && has(7, 0x70)) {
      return '.m4a'; // ftyp box
    }
    if (head.length >= 4 && has(0, 0x4F) && has(1, 0x67) && has(2, 0x67) && has(3, 0x53)) return '.ogg'; // OggS
    if (head.length >= 4 && has(0, 0x66) && has(1, 0x4C) && has(2, 0x61) && has(3, 0x43)) return '.flac'; // fLaC
    if (head.length >= 12 &&
        has(0, 0x52) && has(1, 0x49) && has(2, 0x46) && has(3, 0x46) &&
        has(8, 0x57) && has(9, 0x41) && has(10, 0x56) && has(11, 0x45)) {
      return '.wav'; // RIFF....WAVE
    }
    if (head.length >= 4 && has(0, 0x1A) && has(1, 0x45) && has(2, 0xDF) && has(3, 0xA3)) return '.webm'; // EBML
    if (head.length >= 2 && head[0] == 0xFF) {
      // MPEG Layer III frame sync (excludes ADTS AAC 0xF1/0xF9).
      if ([0xFB, 0xF3, 0xF2, 0xFA, 0xEA, 0xE2].contains(head[1])) return '.mp3';
      if (head[1] == 0xF1 || head[1] == 0xF9) return '.aac';
    }
    return '';
  }

  static String sniffExtensionForFile(String path) {
    try {
      final file = File(path);
      if (!file.existsSync() || file.lengthSync() == 0) return '';
      final raf = file.openSync();
      try {
        final len = raf.lengthSync();
        final read = raf.readSync(len < 16 ? len : 16);
        return sniffExtensionForBytes(read);
      } finally {
        raf.closeSync();
      }
    } catch (_) {
      return '';
    }
  }

  static String _normTrackKey(String title, String artist) {
    final cleaned = SongTitleCleaner.clean(rawTitle: title, rawArtist: artist);
    return EchoLibraryResolver.normalizeKey(cleaned.title, cleaned.artist);
  }

  static String _safeStemFor(String title, String artist) {
    final cleaned = SongTitleCleaner.clean(rawTitle: title, rawArtist: artist);
    final stem = sanitizeEntryStem('${cleaned.artist} - ${cleaned.title}');
    return stem.isEmpty ? 'track' : stem;
  }

  static String _normalizeStem(String value) =>
      value.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '');

  Future<String?> _findExistingInFolder(
    String folderPath,
    String safeStem,
    String sourceExt,
  ) async {
    final candidates = <String>{
      '$safeStem.mp3',
      '$safeStem$sourceExt',
    };
    for (final name in candidates) {
      final f = File(p.join(folderPath, name));
      if (f.existsSync() && f.lengthSync() > 0) return f.path;
    }
    try {
      final dir = Directory(folderPath);
      if (!dir.existsSync()) return null;
      final normStem = _normalizeStem(safeStem);
      for (final entity in dir.listSync()) {
        if (entity is! File) continue;
        final ext = p.extension(entity.path).toLowerCase();
        if (!_audioExts.contains(ext)) continue;
        if (_normalizeStem(p.basenameWithoutExtension(entity.path)) ==
                normStem &&
            entity.lengthSync() > 0) {
          return entity.path;
        }
      }
    } catch (_) {}
    // Legacy layout: pre-flat downloads used a per-playlist subfolder under
    // the same root. Check one level down so those files still SkipExisting.
    try {
      final dir = Directory(folderPath);
      if (dir.existsSync()) {
        for (final entity in dir.listSync()) {
          if (entity is! Directory) continue;
          for (final name in candidates) {
            final f = File(p.join(entity.path, name));
            if (f.existsSync() && f.lengthSync() > 0) return f.path;
          }
        }
      }
    } catch (_) {}
    return null;
  }

  /// Detects a track already saved for this playlist, in a previous journal
  /// job (same track id or normalized title/artist), or in the user's music
  /// library, so playlist downloads never fetch the same song twice.
  Future<String?> _findExistingDownload(
    EchoPlaylistJob job,
    EchoTrackJob track,
    String safeStem,
    String sourceExt,
  ) async {
    final inFolder =
        await _findExistingInFolder(job.folderPath, safeStem, sourceExt);
    if (inFolder != null) return inFolder;

    final key = _normTrackKey(track.title, track.artist);
    bool matches(EchoTrackJob t) =>
        t.trackId == track.trackId ||
        _normTrackKey(t.title, t.artist) == key;
    bool usable(EchoTrackJob t) =>
        t.status == EchoTrackJobStatus.completed ||
        t.status == EchoTrackJobStatus.skippedExisting;

    for (final otherJob in _jobs) {
      for (final other in otherJob.tracks) {
        if (identical(other, track) || !usable(other) || !matches(other)) {
          continue;
        }
        final path = other.finalPath;
        if (path == null || path.isEmpty) continue;
        final file = File(path);
        if (file.existsSync() && file.lengthSync() > 0) return path;
      }
    }

    final resolver = existingDownloadResolver;
    if (resolver != null) {
      try {
        final path = await resolver(track.trackId, track.title, track.artist);
        if (path != null && path.isNotEmpty && File(path).existsSync()) {
          return path;
        }
      } catch (_) {}
    }
    return null;
  }

  Future<EchoPlaylistJob> enqueuePlaylist(EchoCuratedPlaylist playlist) async {
    await load();
    // Never duplicate an active job for the same playlist (e.g. double tap).
    final existingActive = _jobs
        .where((j) =>
            !j.isFinished &&
            ((playlist.id.isNotEmpty && j.playlistId == playlist.id) ||
                j.title == playlist.title))
        .firstOrNull;
    if (existingActive != null) {
      _pump();
      return existingActive;
    }
    final root = await _targetRoot();
    // Flat single-file layout (Windows parity): files land directly in the
    // downloads root as `Artist - Title.ext` singles — no playlist
    // subfolder. Grouping remains via the sibling .m3u8 manifest and Echo
    // playlist registration. Legacy journaled jobs keep their subfolder paths.
    final folder = root;
    folder.createSync(recursive: true);
    final tracks = <EchoTrackJob>[];
    final seenKeys = <String>{};
    for (var i = 0; i < playlist.tracks.length; i++) {
      final src = playlist.tracks[i];
      if (!src.canDownloadMp3) continue;
      final key = _normTrackKey(src.title, src.artist);
      if (key.isNotEmpty && !seenKeys.add(key)) continue;
      final jobTrack = EchoTrackJob(
        trackId: src.id,
        title: src.title,
        artist: src.artist,
        album: src.album,
        genre: src.genre,
        year: src.year,
        trackNumber: i + 1,
        coverArtUrl: src.coverArtUrl,
        downloadUrl: src.downloadUrl,
        sourceFormat: (src.sourceFormat ?? 'mp3').toLowerCase(),
      );
      final safeStem = _safeStemFor(src.title, src.artist);
      final format = jobTrack.sourceFormat.toLowerCase();
      final sourceExt = format.startsWith('.') ? format : '.$format';
      final existing = await _findExistingDownload(
          EchoPlaylistJob(
            id: '',
            playlistId: playlist.id,
            title: playlist.title,
            folderPath: folder.path,
            createdAtMs: 0,
            tracks: tracks,
          ),
          jobTrack,
          safeStem,
          sourceExt);
      if (existing != null) {
        jobTrack.status = EchoTrackJobStatus.skippedExisting;
        jobTrack.finalPath = existing;
        try {
          final len = File(existing).lengthSync();
          jobTrack.bytesDone = len;
          jobTrack.bytesTotal = len;
        } catch (_) {}
      }
      tracks.add(jobTrack);
    }
    final job = EchoPlaylistJob(
      id: 'dl-${DateTime.now().millisecondsSinceEpoch}-${_idSeq++}',
      playlistId: playlist.id,
      title: playlist.title,
      folderPath: folder.path,
      createdAtMs: DateTime.now().millisecondsSinceEpoch,
      tracks: tracks,
    );
    _jobs.insert(0, job);
    await _persist(force: true);
    notifyListeners();
    _pump();
    unawaited(_maybeFinalize(job));
    return job;
  }

  void pauseTrack(String jobId, String trackId) {
    _pauseFlags.add('$jobId:$trackId');
    final track = _findTrack(jobId, trackId);
    if (track != null &&
        track.status != EchoTrackJobStatus.completed &&
        track.status != EchoTrackJobStatus.skippedExisting) {
      track.status = EchoTrackJobStatus.paused;
      _persist(force: true);
      notifyListeners();
    }
  }

  void resumeTrack(String jobId, String trackId) {
    _pauseFlags.remove('$jobId:$trackId');
    _cancelFlags.remove('$jobId:$trackId');
    final track = _findTrack(jobId, trackId);
    if (track != null && track.status == EchoTrackJobStatus.paused) {
      track.status = EchoTrackJobStatus.queued;
      track.error = null;
      _persist(force: true);
      notifyListeners();
      _pump();
    }
  }

  void retryTrack(String jobId, String trackId) {
    _pauseFlags.remove('$jobId:$trackId');
    _cancelFlags.remove('$jobId:$trackId');
    final track = _findTrack(jobId, trackId);
    if (track != null &&
        (track.status == EchoTrackJobStatus.failed ||
            track.status == EchoTrackJobStatus.cancelled)) {
      track.status = EchoTrackJobStatus.queued;
      track.error = null;
      _persist(force: true);
      notifyListeners();
      _pump();
    }
  }

  void cancelTrack(String jobId, String trackId) {
    _cancelFlags.add('$jobId:$trackId');
    final track = _findTrack(jobId, trackId);
    if (track != null &&
        (track.status == EchoTrackJobStatus.queued ||
            track.status == EchoTrackJobStatus.paused)) {
      track.status = EchoTrackJobStatus.cancelled;
      _persist(force: true);
      notifyListeners();
    }
  }

  /// Removes one track from its job and deletes its leftover partial
  /// file. Used by the "delete failed download" action; drops the job
  /// entirely when its last track is removed.
  Future<bool> removeTrack(String jobId, String trackId) async {
    _cancelFlags.add('$jobId:$trackId');
    final job = _findJob(jobId);
    if (job == null) return false;
    final idx = job.tracks.indexWhere((t) => t.trackId == trackId);
    if (idx < 0) return false;
    final track = job.tracks.removeAt(idx);
    await _deleteLeftover(track);
    if (job.tracks.isEmpty) _jobs.remove(job);
    await _persist(force: true);
    notifyListeners();
    return true;
  }

  /// Removes a whole job from the queue and deletes its leftover
  /// partial files. Completed downloads on disk are kept.
  Future<bool> removeJob(String jobId) async {
    final idx = _jobs.indexWhere((j) => j.id == jobId);
    if (idx < 0) return false;
    final job = _jobs.removeAt(idx);
    for (final track in job.tracks) {
      _cancelFlags.add('${job.id}:${track.trackId}');
      await _deleteLeftover(track);
    }
    await _persist(force: true);
    notifyListeners();
    return true;
  }

  Future<void> _deleteLeftover(EchoTrackJob track) async {
    for (final path in [track.partPath]) {
      if (path == null || path.isEmpty) continue;
      try {
        final f = File(path);
        if (await f.exists()) await f.delete();
      } catch (_) {}
    }
  }

  void pauseAll(String jobId) {
    final job = _findJob(jobId);
    if (job == null) return;
    for (final t in job.tracks) {
      if (t.status == EchoTrackJobStatus.queued ||
          t.status == EchoTrackJobStatus.downloading) {
        pauseTrack(jobId, t.trackId);
      }
    }
  }

  void resumeAll(String jobId) {
    final job = _findJob(jobId);
    if (job == null) return;
    for (final t in job.tracks) {
      if (t.status == EchoTrackJobStatus.paused) {
        resumeTrack(jobId, t.trackId);
      }
    }
  }

  EchoPlaylistJob? _findJob(String jobId) {
    for (final j in _jobs) {
      if (j.id == jobId) return j;
    }
    return null;
  }

  EchoTrackJob? _findTrack(String jobId, String trackId) {
    final job = _findJob(jobId);
    if (job == null) return null;
    for (final t in job.tracks) {
      if (t.trackId == trackId) return t;
    }
    return null;
  }

  void _pump() {
    while (_activeWorkers < maxWorkers) {
      EchoPlaylistJob? foundJob;
      EchoTrackJob? foundTrack;
      for (final job in _jobs) {
        for (final track in job.tracks) {
          if (track.status == EchoTrackJobStatus.queued &&
              !_pauseFlags.contains(_key(job, track))) {
            foundJob = job;
            foundTrack = track;
            break;
          }
        }
        if (foundTrack != null) break;
      }
      if (foundJob == null || foundTrack == null) return;
      _activeWorkers++;
      unawaited(_runTrack(foundJob, foundTrack));
    }
  }

  Future<void> _runTrack(EchoPlaylistJob job, EchoTrackJob track) async {
    final key = _key(job, track);
    // Flip synchronously before any await (resolver/download) so the
    // pump can never pick the same track twice concurrently.
    track.status = EchoTrackJobStatus.downloading;
    try {
      await _downloadTrack(job, track, key);
    } on _PauseSignal {
      track.status = _cancelFlags.contains(key)
          ? EchoTrackJobStatus.cancelled
          : EchoTrackJobStatus.paused;
    } catch (e) {
      track.status = _cancelFlags.contains(key)
          ? EchoTrackJobStatus.cancelled
          : EchoTrackJobStatus.failed;
      track.error = '$e';
    } finally {
      _activeWorkers--;
      await _persist(force: true);
      notifyListeners();
      await _maybeFinalize(job);
      _pump();
    }
  }

  Future<void> _downloadTrack(
    EchoPlaylistJob job,
    EchoTrackJob track,
    String key,
  ) async {
    if (track.downloadUrl == null || track.downloadUrl!.isEmpty) {
      throw StateError('No download URL for this track.');
    }
    var effectiveUrl = track.downloadUrl!;
    var effectiveFormat = track.sourceFormat;
    var ephemeral = false;
    final safeStem = _safeStemFor(track.title, track.artist);
    final sourceExt = effectiveFormat.toLowerCase().startsWith('.')
        ? effectiveFormat.toLowerCase()
        : '.${effectiveFormat.toLowerCase()}';
    // Detect already-downloaded tracks BEFORE resolving ephemeral streams or
    // hitting the network (same folder, earlier jobs, or local library).
    final existing = await _findExistingDownload(
        job, track, safeStem, sourceExt);
    if (existing != null) {
      track.finalPath = existing;
      track.status = EchoTrackJobStatus.skippedExisting;
      try {
        final len = File(existing).lengthSync();
        track.bytesDone = len;
        track.bytesTotal = len;
      } catch (_) {}
      return;
    }
    if (effectiveUrl.startsWith('yt-resolve:')) {
      final videoId = effectiveUrl.substring('yt-resolve:'.length);
      final resolved =
          onResolveStream == null ? null : await onResolveStream!(videoId);
      if (resolved == null || resolved.url.isEmpty) {
        throw StateError('Could not resolve a fresh stream URL.');
      }
      effectiveUrl = resolved.url;
      effectiveFormat = resolved.format;
      ephemeral = true;
    }
    final resolvedExt = effectiveFormat.toLowerCase().startsWith('.')
        ? effectiveFormat.toLowerCase()
        : '.${effectiveFormat.toLowerCase()}';
    var finalPath = p.join(job.folderPath, '$safeStem$resolvedExt');
    if (FileExclusionFilter.shouldExclude(finalPath)) {
      throw StateError('That filename is blocked by Makaw safety filters.');
    }
    final existingFinal = File(finalPath);
    if (existingFinal.existsSync() && existingFinal.lengthSync() > 0) {
      track.finalPath = finalPath;
      track.status = EchoTrackJobStatus.skippedExisting;
      track.bytesDone = existingFinal.lengthSync();
      track.bytesTotal = track.bytesDone;
      return;
    }

    final partPath = '$finalPath.part';
    track.partPath = partPath;
    track.status = EchoTrackJobStatus.downloading;
    notifyListeners();

    final client = _clientFactory();
    try {
      final part = File(partPath);
      var offset = part.existsSync() ? await part.length() : 0;
      // Ephemeral proxy streams may not honour Range — restart cleanly.
      if (ephemeral && offset > 0) {
        try {
          await part.delete();
        } catch (_) {}
        offset = 0;
      }
      if (offset == 0) track.bytesDone = 0;
      final uri = Uri.parse(effectiveUrl);
      final headers = <String, String>{};
      if (offset > 0) {
        headers['Range'] = 'bytes=$offset-';
        if (track.etag != null) headers['If-Range'] = track.etag!;
      }
      final request = http.Request('GET', uri)..headers.addAll(headers);
      final response = await client.send(request);
      var append = false;
      if (response.statusCode == 206) {
        append = true;
        track.etag = response.headers['etag'] ?? track.etag;
        final rangeTotal = _parseContentRangeTotal(
            response.headers['content-range']);
        if (rangeTotal != null) track.bytesTotal = rangeTotal;
        if (track.bytesTotal <= 0 && response.contentLength != null) {
          track.bytesTotal = offset + response.contentLength!;
        }
      } else if (response.statusCode == 200) {
        append = false;
        offset = 0;
        track.bytesDone = 0;
        track.etag = response.headers['etag'];
        track.bytesTotal = response.contentLength ?? -1;
      } else {
        throw StateError('Server returned HTTP ${response.statusCode}.');
      }

      final sink = part.openWrite(mode: append ? FileMode.append : FileMode.write);
      var written = 0;
      try {
        await for (final chunk in response.stream) {
          if (_cancelFlags.contains(key) || _pauseFlags.contains(key)) {
            throw _PauseSignal();
          }
          sink.add(chunk);
          written += chunk.length;
          track.bytesDone = offset + written;
          await _persist();
          notifyListeners();
        }
        await sink.flush();
      } finally {
        await sink.close();
      }
      if (_cancelFlags.contains(key) || _pauseFlags.contains(key)) {
        throw _PauseSignal();
      }
    } finally {
      client.close();
    }

    var producedPath = partPath;
    // Trust bytes over declared format: AAC/MP4 payloads served as .mp3
    // previously landed misnamed and unplayable (Windows sniffing parity).
    final sniffedExt = sniffExtensionForFile(partPath);
    final effectiveExt = sniffedExt.isNotEmpty ? sniffedExt : sourceExt;
    if (effectiveExt != '.mp3') {
      track.status = EchoTrackJobStatus.transcoding;
      notifyListeners();
      final mp3Path = p.join(
        job.folderPath,
        '$safeStem.mp3',
      );
      final ok = await _transcodeToMp3(partPath, mp3Path);
      if (ok) {
        producedPath = mp3Path;
        finalPath = mp3Path;
      } else {
        track.savedNativeFormat = true;
        finalPath = p.join(job.folderPath, '$safeStem$effectiveExt');
      }
    }

    final destPath = FileActionService.resolveNonCollidingPath(
      job.folderPath,
      p.basename(finalPath),
    );
    await _moveProduced(producedPath, destPath);
    track.finalPath = destPath;
    finalPath = destPath;

    if (destPath.toLowerCase().endsWith('.mp3')) {
      track.status = EchoTrackJobStatus.tagging;
      notifyListeners();
      await _tagAndLyrics(job, track, destPath);
    }
    track.status = EchoTrackJobStatus.completed;
    track.bytesDone = track.bytesTotal > 0
        ? track.bytesTotal
        : File(destPath).lengthSync();
    track.bytesTotal = track.bytesDone;
  }

  int? _parseContentRangeTotal(String? header) {
    if (header == null) return null;
    final slash = header.lastIndexOf('/');
    if (slash < 0) return null;
    return int.tryParse(header.substring(slash + 1).trim());
  }

  Future<void> _moveProduced(String from, String to) async {
    final src = File(from);
    if (p.equals(from, to)) return;
    try {
      await src.rename(to);
    } catch (_) {
      await src.copy(to);
      await src.delete();
    }
  }

  Future<bool> _transcodeToMp3(String sourcePath, String mp3Path) async {
    try {
      final session = await FFmpegKit.executeWithArguments([
        '-y',
        '-i',
        sourcePath,
        '-vn',
        '-c:a',
        'libmp3lame',
        '-b:a',
        '${transcodeBitrateKbps}k',
        mp3Path,
      ]);
      final code = await session.getReturnCode();
      return code != null &&
          code.getValue() == 0 &&
          File(mp3Path).existsSync() &&
          File(mp3Path).lengthSync() > 0;
    } catch (_) {
      return false;
    }
  }

  Future<void> _tagAndLyrics(
    EchoPlaylistJob job,
    EchoTrackJob track,
    String finalPath,
  ) async {
    Directory? tmpDir;
    try {
      String? coverPath;
      final coverUrl = track.coverArtUrl;
      if (coverUrl != null && coverUrl.isNotEmpty) {
        try {
          final client = _clientFactory();
          try {
            final res = await client
                .get(Uri.parse(coverUrl))
                .timeout(const Duration(seconds: 15));
            if (res.statusCode == 200 && res.bodyBytes.isNotEmpty) {
              tmpDir = Directory.systemTemp.createTempSync('makaw_cover_');
              final coverFile = File(p.join(tmpDir.path, 'cover.jpg'))
                ..writeAsBytesSync(res.bodyBytes);
              coverPath = coverFile.path;
            }
          } finally {
            client.close();
          }
        } catch (_) {}
      }
      await AudioTagEditorService.writeMp3Id3Tags(
        File(finalPath),
        AudioTagMetadata(
          title: SongTitleCleaner.clean(
                  rawTitle: track.title, rawArtist: track.artist)
              .title,
          artist: SongTitleCleaner.clean(
                  rawTitle: track.title, rawArtist: track.artist)
              .artist,
          album: track.album.isNotEmpty ? track.album : job.title,
          year: track.year > 0 ? '${track.year}' : null,
          genre: track.genre.isNotEmpty ? track.genre : null,
          trackNumber: track.trackNumber > 0 ? '${track.trackNumber}' : null,
          coverPath: coverPath,
        ),
      );
    } catch (_) {
    } finally {
      try {
        tmpDir?.deleteSync(recursive: true);
      } catch (_) {}
    }
    await _fetchLrc(finalPath, track);
  }

  Future<void> _fetchLrc(String finalPath, EchoTrackJob track) async {
    final candidates = SongTitleCleaner.lyricsCandidates(
        track.title, track.artist);
    if (candidates.isEmpty) return;
    final client = _clientFactory();
    try {
      for (final c in candidates.take(2)) {
        try {
          final uri = Uri.parse('https://lrclib.net/api/get').replace(
            queryParameters: {
              'track_name': c.title,
              'artist_name': c.artist,
            },
          );
          final res = await client.get(
            uri,
            headers: {'User-Agent': 'Makaw/1.0.31 (Android)'},
          ).timeout(const Duration(seconds: 15));
          if (res.statusCode != 200) continue;
          final decoded = jsonDecode(res.body);
          if (decoded is! Map<String, dynamic>) continue;
          final synced = decoded['syncedLyrics']?.toString().trim() ?? '';
          if (synced.isEmpty) continue;
          final lrcPath = '${p.withoutExtension(finalPath)}.lrc';
          File(lrcPath).writeAsStringSync(synced, flush: true);
          return;
        } catch (_) {}
      }
      // Search fallback (e.g. unknown/cleaned artist mismatch).
      final c = candidates.first;
      final q = Uri.encodeQueryComponent(
          c.artist.isNotEmpty ? '${c.artist} ${c.title}' : c.title);
      final res = await client.get(
        Uri.parse('https://lrclib.net/api/search?q=$q'),
        headers: {'User-Agent': 'Makaw/1.0.31 (Android)'},
      ).timeout(const Duration(seconds: 15));
      if (res.statusCode != 200) return;
      final list = jsonDecode(res.body);
      if (list is! List) return;
      for (final item in list) {
        if (item is! Map<String, dynamic>) continue;
        final synced = item['syncedLyrics']?.toString().trim() ?? '';
        if (synced.isEmpty) continue;
        final lrcPath = '${p.withoutExtension(finalPath)}.lrc';
        File(lrcPath).writeAsStringSync(synced, flush: true);
        return;
      }
    } catch (_) {
    } finally {
      client.close();
    }
  }

  Future<void> _maybeFinalize(EchoPlaylistJob job) async {
    if (job.finalized || !job.isFinished) return;
    job.finalized = true;
    final downloaded = <String>[];
    final m3u8 = StringBuffer('#EXTM3U\n');
    for (final track in job.tracks) {
      final path = track.finalPath;
      if (path == null) continue;
      if (track.status == EchoTrackJobStatus.completed ||
          track.status == EchoTrackJobStatus.skippedExisting) {
        downloaded.add(path);
        m3u8.writeln('#EXTINF:-1,${track.artist} - ${track.title}');
        m3u8.writeln(p.basename(path));
      }
    }
    try {
      final folder = Directory(job.folderPath)..createSync(recursive: true);
      final stem = sanitizeEntryStem(job.title).isEmpty
          ? 'Playlist'
          : sanitizeEntryStem(job.title);
      File(p.join(folder.path, '$stem.m3u8'))
          .writeAsStringSync(m3u8.toString(), flush: true);
    } catch (_) {}
    await _persist(force: true);
    notifyListeners();
    final callback = onPlaylistReady;
    if (callback != null && downloaded.isNotEmpty) {
      unawaited(callback(job.folderPath, job.title, downloaded));
    }
  }
}
