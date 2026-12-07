import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

/// Rate-limiter enforcing a configurable bytes/sec cap while remaining instant
/// on pause or cancellation (`MP4`).
class BandwidthThrottle {
  BandwidthThrottle({this.bytesPerSecondProvider, this.divisor = 1});

  final int Function()? bytesPerSecondProvider;
  final int divisor;

  DateTime? _windowStart;
  int _windowBytes = 0;

  Future<void> consume(int bytes, CancelToken token) async {
    final rawLimit = bytesPerSecondProvider?.call() ?? 0;
    if (rawLimit <= 0 || bytes <= 0) {
      _windowStart = null;
      _windowBytes = 0;
      return;
    }
    final safeDivisor = divisor < 1 ? 1 : divisor;
    final cap = (rawLimit / safeDivisor).ceil().clamp(1024, rawLimit);
    final now = DateTime.now();
    _windowStart ??= now;
    _windowBytes += bytes;

    final expectedMs = (_windowBytes * 1000 / cap).round();
    final elapsedMs = now.difference(_windowStart!).inMilliseconds;
    var waitMs = expectedMs - elapsedMs;
    while (waitMs > 0) {
      if (token.isCancelled) throw token.cancelError!;
      final slice = waitMs > 50 ? 50 : waitMs;
      await Future<void>.delayed(Duration(milliseconds: slice));
      if (token.isCancelled) throw token.cancelError!;
      final currentLimit = bytesPerSecondProvider?.call() ?? 0;
      if (currentLimit <= 0) {
        _windowStart = null;
        _windowBytes = 0;
        return;
      }
      waitMs =
          expectedMs - DateTime.now().difference(_windowStart!).inMilliseconds;
    }

    if (DateTime.now().difference(_windowStart!).inMilliseconds >= 2000) {
      _windowStart = DateTime.now();
      _windowBytes = 0;
    }
  }
}

/// One live job's staging area. Never infer ownership from a history row or a
/// neighbouring .part file: either may belong to another program.
class DownloadTransfer {
  DownloadTransfer(this.directory, this.filename);

  final Directory directory;
  final String filename;
  Directory? _stage;
  String? _etag;
  @visibleForTesting
  int lastUsedSegmentCount = 1;

  static bool validFilename(String name) =>
      name.isNotEmpty &&
      !RegExp(r'[\\/:*?"<>|\x00-\x1f]|[. ]$').hasMatch(name) &&
      !RegExp(
        r'^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(\.|$)',
        caseSensitive: false,
      ).hasMatch(name);

  Future<File> run(
    Dio dio,
    String url,
    CancelToken token,
    ProgressCallback progress, {
    String? Function(String? contentDisposition, String? contentType)?
        resolveResponseFilename,
    String? Function({
      required String finalUrl,
      String? contentDisposition,
      String? contentType,
      required List<int> headBytes,
    })? resolveFinalFilename,
    void Function(String resolvedFilename)? onFilenameUpdated,
    int segmentedSegments = 1,
    int segmentedMinBytes = 4 * 1024 * 1024,
    int Function()? maxBytesPerSecond,
    Map<String, String>? requestHeaders,
  }) async {
    if (!validFilename(filename) || !p.isAbsolute(directory.path)) {
      throw const FileSystemException('Invalid download destination');
    }
    final target = File(p.join(directory.path, filename));
    if (await FileSystemEntity.type(target.path, followLinks: false) !=
        FileSystemEntityType.notFound) {
      throw const FileSystemException(
        'File already exists. Choose Download again to keep both.',
      );
    }
    await directory.create(recursive: true);
    _stage ??= await directory.createTemp('.makaw-transfer-');
    final part = File(p.join(_stage!.path, 'payload.part'));
    final offset =
        _etag != null && await part.exists() ? await part.length() : 0;
    lastUsedSegmentCount = 1;

    var completedBySegments = false;
    String? effectiveContentDisposition;
    String? effectiveContentType;
    var effectiveRealUrl = url;

    if (offset == 0 && segmentedSegments > 1) {
      final probe = await _probeSegmentedEligibility(
        dio,
        url,
        token,
        minBytes: segmentedMinBytes,
        requestHeaders: requestHeaders,
      );
      if (probe != null) {
        final segCount = segmentedSegments.clamp(2, 4);
        final segOutcome = await _tryRunSegmented(
          dio: dio,
          url: url,
          token: token,
          part: part,
          totalBytes: probe.totalBytes,
          strongEtag: probe.etag,
          segCount: segCount,
          progress: progress,
          maxBytesPerSecond: maxBytesPerSecond,
          requestHeaders: requestHeaders,
        );
        if (segOutcome != null) {
          completedBySegments = true;
          lastUsedSegmentCount = segCount;
          effectiveContentDisposition =
              segOutcome.contentDisposition ?? probe.contentDisposition;
          effectiveContentType = segOutcome.contentType ?? probe.contentType;
          effectiveRealUrl = segOutcome.finalUrl ?? url;
        }
      }
    }

    var resumed = false;
    if (!completedBySegments) {
      final response = await dio.get<ResponseBody>(
        url,
        cancelToken: token,
        options: Options(
          responseType: ResponseType.stream,
          receiveTimeout: const Duration(seconds: 120),
          headers: {
            if (requestHeaders != null) ...requestHeaders,
            'Accept-Encoding': 'identity',
            if (offset > 0) ...{'Range': 'bytes=$offset-', 'If-Range': _etag},
          },
        ),
      );
      final body = response.data!;
      final headers = response.headers;
      effectiveContentDisposition = headers.value('content-disposition');
      effectiveContentType = headers.value('content-type');
      effectiveRealUrl = response.realUri.toString();
      final etag = headers.value('etag');
      int received = 0;
      final encoded =
          (headers.value('content-encoding') ?? 'identity') != 'identity';
      int total =
          encoded
              ? -1
              : int.tryParse(headers.value('content-length') ?? '') ?? -1;
      resumed = response.statusCode == 206;
      if (resumed) {
        final range = RegExp(
          r'^bytes (\d+)-(\d+)/(\d+)$',
        ).firstMatch(headers.value('content-range') ?? '');
        if (offset == 0 ||
            encoded ||
            range == null ||
            int.tryParse(range[1]!) != offset ||
            (int.tryParse(range[2]!) ?? -1) < offset ||
            (etag != null && etag != _etag) ||
            int.tryParse(range[2]!) != (int.tryParse(range[3]!) ?? 0) - 1) {
          await body.stream.listen(null).cancel();
          throw const FormatException(
            'Cannot safely resume this response. Retry to start over.',
          );
        }
        received = offset;
        total = int.parse(range[3]!);
      } else if (response.statusCode != 200) {
        await body.stream.listen(null).cancel();
        throw HttpException('HTTP ${response.statusCode}');
      } else {
        // Full response (including a server ignoring Range): replace only our own partial.
        _etag =
            !encoded && etag != null && etag.startsWith('"') && etag.endsWith('"')
                ? etag
                : null;
      }
      progress(received, total);
      final throttle = BandwidthThrottle(
        bytesPerSecondProvider: maxBytesPerSecond,
      );
      final out = await part.open(
        mode: resumed ? FileMode.append : FileMode.write,
      );
      try {
        await for (final bytes in body.stream) {
          if (token.isCancelled) throw token.cancelError!;
          await out.writeFrom(bytes);
          received += bytes.length;
          progress(received, total);
          await throttle.consume(bytes.length, token);
        }
        if (total >= 0 && received != total) {
          throw const FormatException('Incomplete download');
        }
        await out.flush();
      } finally {
        await out.close();
      }
    }
    if (token.isCancelled) throw token.cancelError!;
    var effectiveTarget = target;
    if (!resumed && (resolveFinalFilename != null || resolveResponseFilename != null)) {
      String? improved;
      if (resolveFinalFilename != null) {
        final headBytes = await _readHeadBytes(part, 64);
        improved = resolveFinalFilename(
          finalUrl: effectiveRealUrl,
          contentDisposition: effectiveContentDisposition,
          contentType: effectiveContentType,
          headBytes: headBytes,
        );
      } else {
        improved = resolveResponseFilename?.call(
          effectiveContentDisposition,
          effectiveContentType,
        );
      }
      if (improved != null &&
          improved.isNotEmpty &&
          improved != filename &&
          validFilename(improved)) {
        effectiveTarget = _uniqueFileInDir(directory, improved);
        onFilenameUpdated?.call(p.basename(effectiveTarget.path));
      }
    }
    // Same-volume commit. An exclusive reservation, not an exists/rename
    // pair, rejects another job or file that arrived during the transfer.
    try {
      effectiveTarget.createSync(exclusive: true);
    } on PathExistsException {
      throw const FileSystemException(
        'File already exists. Choose Download again to keep both.',
      );
    }
    part.renameSync(effectiveTarget.path);
    return effectiveTarget;
  }

  Future<
      ({
        int totalBytes,
        String etag,
        String? contentDisposition,
        String? contentType,
      })?> _probeSegmentedEligibility(
    Dio dio,
    String url,
    CancelToken token, {
    required int minBytes,
    Map<String, String>? requestHeaders,
  }) async {
    try {
      final resp = await dio.head<void>(
        url,
        cancelToken: token,
        options: Options(
          headers: {
            if (requestHeaders != null) ...requestHeaders,
            'Accept-Encoding': 'identity',
          },
          receiveTimeout: const Duration(seconds: 15),
        ),
      );
      if (resp.statusCode != 200) return null;
      final acceptRanges =
          (resp.headers.value('accept-ranges') ?? '').toLowerCase();
      if (!acceptRanges.contains('bytes')) return null;
      final encoding = (resp.headers.value('content-encoding') ?? '').trim();
      if (encoding.isNotEmpty && encoding.toLowerCase() != 'identity') {
        return null;
      }
      final etag = resp.headers.value('etag')?.trim() ?? '';
      if (!etag.startsWith('"') || !etag.endsWith('"') || etag.startsWith('W/')) {
        return null;
      }
      final total = int.tryParse(resp.headers.value('content-length') ?? '') ?? 0;
      if (total < minBytes) return null;
      return (
        totalBytes: total,
        etag: etag,
        contentDisposition: resp.headers.value('content-disposition'),
        contentType: resp.headers.value('content-type'),
      );
    } catch (_) {
      if (token.isCancelled) rethrow;
      return null;
    }
  }

  Future<({String? contentDisposition, String? contentType, String? finalUrl})?>
      _tryRunSegmented({
    required Dio dio,
    required String url,
    required CancelToken token,
    required File part,
    required int totalBytes,
    required String strongEtag,
    required int segCount,
    required ProgressCallback progress,
    int Function()? maxBytesPerSecond,
    Map<String, String>? requestHeaders,
  }) async {
    final stage = _stage!;
    final chunkFiles = <File>[];
    try {
      final slice = totalBytes ~/ segCount;
      final ranges = <({int start, int end})>[];
      for (int i = 0; i < segCount; i++) {
        final start = i * slice;
        final end = i == segCount - 1 ? totalBytes - 1 : ((i + 1) * slice) - 1;
        ranges.add((start: start, end: end));
        chunkFiles.add(File(p.join(stage.path, 'chunk_$i.part')));
      }
      final receivedPerSeg = List<int>.filled(segCount, 0);
      progress(0, totalBytes);

      final metas = await Future.wait(
        List.generate(segCount, (idx) async {
          final range = ranges[idx];
          final expectedLen = range.end - range.start + 1;
          final resp = await dio.get<ResponseBody>(
            url,
            cancelToken: token,
            options: Options(
              responseType: ResponseType.stream,
              receiveTimeout: const Duration(seconds: 120),
              headers: {
                if (requestHeaders != null) ...requestHeaders,
                'Accept-Encoding': 'identity',
                'Range': 'bytes=${range.start}-${range.end}',
                'If-Range': strongEtag,
              },
            ),
          );
          final body = resp.data!;
          if (resp.statusCode != 206) {
            await body.stream.listen(null).cancel();
            throw HttpException('Segment HTTP ${resp.statusCode}');
          }
          final encoding =
              (resp.headers.value('content-encoding') ?? 'identity').trim();
          if (encoding.toLowerCase() != 'identity') {
            await body.stream.listen(null).cancel();
            throw const FormatException('Encoded segment not supported');
          }
          final match = RegExp(
            r'^bytes (\d+)-(\d+)/(\d+)$',
          ).firstMatch(resp.headers.value('content-range') ?? '');
          if (match == null ||
              int.tryParse(match[1]!) != range.start ||
              int.tryParse(match[2]!) != range.end ||
              int.tryParse(match[3]!) != totalBytes) {
            await body.stream.listen(null).cancel();
            throw const FormatException('Segment Content-Range mismatch');
          }
          final segThrottle = BandwidthThrottle(
            bytesPerSecondProvider: maxBytesPerSecond,
            divisor: segCount,
          );
          final segOut = await chunkFiles[idx].open(mode: FileMode.write);
          try {
            await for (final bytes in body.stream) {
              if (token.isCancelled) throw token.cancelError!;
              await segOut.writeFrom(bytes);
              receivedPerSeg[idx] += bytes.length;
              final sum = receivedPerSeg.fold<int>(0, (a, b) => a + b);
              progress(sum, totalBytes);
              await segThrottle.consume(bytes.length, token);
            }
            if (receivedPerSeg[idx] != expectedLen) {
              throw const FormatException('Incomplete segment');
            }
            await segOut.flush();
          } finally {
            await segOut.close();
          }
          return (
            contentDisposition: resp.headers.value('content-disposition'),
            contentType: resp.headers.value('content-type'),
            finalUrl: resp.realUri.toString(),
          );
        }),
      );

      final combined = await part.open(mode: FileMode.write);
      try {
        for (final cf in chunkFiles) {
          await for (final bytes in cf.openRead()) {
            await combined.writeFrom(bytes);
          }
        }
        await combined.flush();
      } finally {
        await combined.close();
      }
      if (await part.length() != totalBytes) {
        throw const FormatException('Combined segmented file size mismatch');
      }
      for (final cf in chunkFiles) {
        if (await cf.exists()) await cf.delete();
      }
      return metas.first;
    } catch (_) {
      for (final cf in chunkFiles) {
        try {
          if (await cf.exists()) await cf.delete();
        } catch (_) {}
      }
      try {
        if (await part.exists()) await part.delete();
      } catch (_) {}
      if (token.isCancelled) rethrow;
      return null;
    }
  }

  static Future<List<int>> _readHeadBytes(File file, int maxBytes) async {
    try {
      final raf = await file.open();
      try {
        return await raf.read(maxBytes);
      } finally {
        await raf.close();
      }
    } catch (_) {
      return const [];
    }
  }

  static File _uniqueFileInDir(Directory dir, String preferredName) {
    final ext = p.extension(preferredName);
    final base = p.basenameWithoutExtension(preferredName);
    final lowerExisting = <String>{};
    try {
      for (final entity in dir.listSync(followLinks: false)) {
        lowerExisting.add(p.basename(entity.path).toLowerCase());
      }
    } catch (_) {}
    var candidate = preferredName;
    var counter = 1;
    while (lowerExisting.contains(candidate.toLowerCase()) ||
        FileSystemEntity.typeSync(
              p.join(dir.path, candidate),
              followLinks: false,
            ) !=
            FileSystemEntityType.notFound) {
      candidate = '$base ($counter)$ext';
      counter++;
    }
    return File(p.join(dir.path, candidate));
  }

  Future<void> discard() async {
    final dir = _stage;
    if (dir == null) return;
    final kind = await FileSystemEntity.type(dir.path, followLinks: false);
    if (kind == FileSystemEntityType.notFound) return;
    if (kind != FileSystemEntityType.directory) {
      throw const FileSystemException('Temporary directory was replaced');
    }
    final part = File(p.join(dir.path, 'payload.part'));
    if (await part.exists()) await part.delete();
    for (int i = 0; i < 4; i++) {
      final chunk = File(p.join(dir.path, 'chunk_$i.part'));
      if (await chunk.exists()) await chunk.delete();
    }
    if (await dir.exists()) {
      await dir.delete(); // Never recursively remove other entries.
    }
    _stage = null;
  }
}
