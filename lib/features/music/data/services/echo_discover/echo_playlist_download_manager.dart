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
import 'echo_catalog.dart';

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
  final String title;
  final String folderPath;
  final int createdAtMs;
  final List<EchoTrackJob> tracks;
  bool finalized = false;

  EchoPlaylistJob({
    required this.id,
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
      title: json['title']?.toString() ?? '',
      folderPath: json['folderPath']?.toString() ?? '',
      createdAtMs: (json['createdAtMs'] as num?)?.toInt() ?? 0,
      tracks: raw is List
          ? raw.whereType<Map<String, dynamic>>().map(EchoTrackJob.fromJson).toList()
          : <EchoTrackJob>[],
    )..finalized = json['finalized'] == true;
  }
}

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
    this.transcodeBitrateKbps = 192,
  })  : _clientFactory = clientFactory ?? http.Client.new,
        _journalDirOverride = journalDirOverride,
        _targetRootOverride = targetRootOverride;

  final EchoPlaylistReadyCallback? onPlaylistReady;
  final EchoStreamResolver? onResolveStream;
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

  Future<EchoPlaylistJob> enqueuePlaylist(EchoCuratedPlaylist playlist) async {
    await load();
    final root = await _targetRoot();
    final folderName = sanitizeEntryStem(playlist.title).isEmpty
        ? 'Playlist'
        : sanitizeEntryStem(playlist.title);
    final folder = Directory(p.join(root.path, folderName));
    folder.createSync(recursive: true);
    final job = EchoPlaylistJob(
      id: 'dl-${DateTime.now().millisecondsSinceEpoch}-${_idSeq++}',
      title: playlist.title,
      folderPath: folder.path,
      createdAtMs: DateTime.now().millisecondsSinceEpoch,
      tracks: [
        for (var i = 0; i < playlist.tracks.length; i++)
          if (playlist.tracks[i].canDownloadMp3)
            EchoTrackJob(
              trackId: playlist.tracks[i].id,
              title: playlist.tracks[i].title,
              artist: playlist.tracks[i].artist,
              album: playlist.tracks[i].album,
              genre: playlist.tracks[i].genre,
              year: playlist.tracks[i].year,
              trackNumber: i + 1,
              coverArtUrl: playlist.tracks[i].coverArtUrl,
              downloadUrl: playlist.tracks[i].downloadUrl,
              sourceFormat:
                  (playlist.tracks[i].sourceFormat ?? 'mp3').toLowerCase(),
            ),
      ],
    );
    _jobs.insert(0, job);
    await _persist(force: true);
    notifyListeners();
    _pump();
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
    if (track != null && track.status == EchoTrackJobStatus.queued) {
      track.status = EchoTrackJobStatus.cancelled;
      _persist(force: true);
      notifyListeners();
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
    final stem = sanitizeEntryStem('${track.artist} - ${track.title}');
    final safeStem = stem.isEmpty ? 'track' : stem;
    final sourceExt = effectiveFormat.toLowerCase().startsWith('.')
        ? effectiveFormat.toLowerCase()
        : '.${effectiveFormat.toLowerCase()}';
    var finalPath = p.join(job.folderPath, '$safeStem$sourceExt');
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
    if (sourceExt != '.mp3') {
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
          title: track.title,
          artist: track.artist,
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
    try {
      final uri = Uri.parse('https://lrclib.net/api/get').replace(
        queryParameters: {
          'track_name': track.title,
          'artist_name': track.artist,
        },
      );
      final client = _clientFactory();
      try {
        final res = await client.get(
          uri,
          headers: {'User-Agent': 'Makaw/1.0.31 (Android)'},
        ).timeout(const Duration(seconds: 15));
        if (res.statusCode != 200) return;
        final decoded = jsonDecode(res.body);
        if (decoded is! Map<String, dynamic>) return;
        final synced = decoded['syncedLyrics']?.toString().trim() ?? '';
        if (synced.isEmpty) return;
        final lrcPath = '${p.withoutExtension(finalPath)}.lrc';
        File(lrcPath).writeAsStringSync(synced, flush: true);
      } finally {
        client.close();
      }
    } catch (_) {}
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
