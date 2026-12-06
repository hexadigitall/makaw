import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../../../../core/platform/file_exclusion_filter.dart';
import '../../documents/data/services/file_action_service.dart';
import 'media_continuity_handoff.dart';

/// Outcome of lossless video-to-audio extraction or A-B clip trimming (`MP3`).
class MediaExtractionResult {
  final bool ok;
  final String? outputPath;
  final int bytes;
  final String? error;

  const MediaExtractionResult({
    required this.ok,
    this.outputPath,
    this.bytes = 0,
    this.error,
  });
}

/// Non-destructive local Video → Audio extraction & A-B clip trimmer (`MP3`).
/// Never mutates the source video file and commits output via collision-safe
/// naming (`FileActionService.resolveNonCollidingPath`).
class MediaExtractionService {
  MediaExtractionService._();

  static const _channel = MethodChannel('com.hexadigitall.makaw/media_extract');

  @visibleForTesting
  static bool debugForceAndroidChannel = false;

  static String _fmtStamp(Duration d) {
    final totalSec = d.inSeconds.clamp(0, 86400);
    final hrs = totalSec ~/ 3600;
    final mins = (totalSec % 3600) ~/ 60;
    final secs = totalSec % 60;
    if (hrs > 0) {
      return '${hrs}h${mins.toString().padLeft(2, '0')}m${secs.toString().padLeft(2, '0')}s';
    }
    return '${mins.toString().padLeft(2, '0')}m${secs.toString().padLeft(2, '0')}s';
  }

  /// Builds a collision-safe output `.m4a` filename for full track or A-B trim.
  static String buildOutputFilename(
    String sourcePath, {
    Duration? start,
    Duration? end,
  }) {
    final rawStem = p.basenameWithoutExtension(sourcePath).trim();
    final safeStem = (rawStem.isEmpty ? 'extracted_audio' : rawStem)
        .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '_')
        .trim();
    final hasValidAb = start != null && end != null && end > start;
    if (hasValidAb) {
      return '$safeStem [${_fmtStamp(start)}-${_fmtStamp(end)}].m4a';
    }
    return '$safeStem.m4a';
  }

  static Future<MediaExtractionResult> extractAudio({
    required String sourcePath,
    required Directory destinationDir,
    Duration? start,
    Duration? end,
  }) async {
    if (sourcePath.trim().isEmpty || !File(sourcePath).existsSync()) {
      return const MediaExtractionResult(
        ok: false,
        error: 'Source video file not found',
      );
    }
    if (FileExclusionFilter.shouldExclude(sourcePath) ||
        FileExclusionFilter.isPrivateManagedPath(sourcePath) ||
        FileExclusionFilter.isTrashManagedPath(sourcePath) ||
        MediaProgressMerger.isPrivateOrExcludedKey(sourcePath)) {
      return const MediaExtractionResult(
        ok: false,
        error: 'Protected or private files cannot be extracted',
      );
    }
    if (start != null && end != null && end <= start) {
      return const MediaExtractionResult(
        ok: false,
        error: 'Invalid A-B clip range: end must be after start',
      );
    }

    if (!destinationDir.existsSync()) {
      destinationDir.createSync(recursive: true);
    }

    final stagedPath = p.join(
      destinationDir.path,
      '.makaw-extract-${DateTime.now().microsecondsSinceEpoch}.m4a',
    );
    final stagedFile = File(stagedPath);

    try {
      if (Platform.isAndroid || debugForceAndroidChannel) {
        final res = await _channel.invokeMethod<Map<dynamic, dynamic>>(
          'extractAudioToM4a',
          {
            'sourcePath': sourcePath,
            'destPath': stagedPath,
            if (start != null) 'startMs': start.inMilliseconds,
            if (end != null) 'endMs': end.inMilliseconds,
          },
        );
        if (res == null || res['ok'] != true) {
          return MediaExtractionResult(
            ok: false,
            error: (res?['error'] as String?) ?? 'Audio extraction failed',
          );
        }
      } else {
        final args = <String>[
          '-y',
          '-i',
          sourcePath,
          if (start != null) ...[
            '-ss',
            (start.inMilliseconds / 1000.0).toStringAsFixed(3),
          ],
          if (end != null) ...[
            '-to',
            (end.inMilliseconds / 1000.0).toStringAsFixed(3),
          ],
          '-vn',
          '-c:a',
          'copy',
          stagedPath,
        ];
        final proc = await Process.run('ffmpeg', args);
        if (proc.exitCode != 0) {
          return MediaExtractionResult(
            ok: false,
            error: 'Audio extraction requires FFmpeg on desktop',
          );
        }
      }

      if (!stagedFile.existsSync() || stagedFile.lengthSync() <= 0) {
        return const MediaExtractionResult(
          ok: false,
          error: 'No audio output produced',
        );
      }

      final finalName = buildOutputFilename(sourcePath, start: start, end: end);
      final finalPath = FileActionService.resolveNonCollidingPath(
        destinationDir.path,
        finalName,
      );
      final committed = stagedFile.renameSync(finalPath);
      return MediaExtractionResult(
        ok: true,
        outputPath: committed.path,
        bytes: committed.lengthSync(),
      );
    } catch (e) {
      return MediaExtractionResult(
        ok: false,
        error: 'Audio extraction error: $e',
      );
    } finally {
      if (stagedFile.existsSync()) {
        try {
          stagedFile.deleteSync();
        } catch (_) {}
      }
    }
  }
}
