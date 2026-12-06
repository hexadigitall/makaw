import 'dart:io';

import 'package:dio/dio.dart';
import 'package:path/path.dart' as p;

/// One live job's staging area. Never infer ownership from a history row or a
/// neighbouring .part file: either may belong to another program.
class DownloadTransfer {
  DownloadTransfer(this.directory, this.filename);

  final Directory directory;
  final String filename;
  Directory? _stage;
  String? _etag;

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
    final response = await dio.get<ResponseBody>(
      url,
      cancelToken: token,
      options: Options(
        responseType: ResponseType.stream,
        receiveTimeout: const Duration(seconds: 120),
        headers: {
          'Accept-Encoding': 'identity',
          if (offset > 0) ...{'Range': 'bytes=$offset-', 'If-Range': _etag},
        },
      ),
    );
    final body = response.data!;
    final headers = response.headers;
    final etag = headers.value('etag');
    int received = 0;
    final encoded =
        (headers.value('content-encoding') ?? 'identity') != 'identity';
    int total =
        encoded
            ? -1
            : int.tryParse(headers.value('content-length') ?? '') ?? -1;
    final resumed = response.statusCode == 206;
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
    final out = await part.open(
      mode: resumed ? FileMode.append : FileMode.write,
    );
    try {
      await for (final bytes in body.stream) {
        if (token.isCancelled) throw token.cancelError!;
        await out.writeFrom(bytes);
        received += bytes.length;
        progress(received, total);
      }
      if (total >= 0 && received != total) {
        throw const FormatException('Incomplete download');
      }
      await out.flush();
    } finally {
      await out.close();
    }
    if (token.isCancelled) throw token.cancelError!;
    var effectiveTarget = target;
    if (!resumed && (resolveFinalFilename != null || resolveResponseFilename != null)) {
      String? improved;
      if (resolveFinalFilename != null) {
        final headBytes = await _readHeadBytes(part, 64);
        improved = resolveFinalFilename(
          finalUrl: response.realUri.toString(),
          contentDisposition: headers.value('content-disposition'),
          contentType: headers.value('content-type'),
          headBytes: headBytes,
        );
      } else {
        improved = resolveResponseFilename?.call(
          headers.value('content-disposition'),
          headers.value('content-type'),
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
    if (await dir.exists()) {
      await dir.delete(); // Never recursively remove other entries.
    }
    _stage = null;
  }
}
