import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../../core/platform/file_exclusion_filter.dart';
import '../domain/model_registry.dart';

/// Imports one GGUF into app-owned storage. Discovery never confers ownership.
class ModelInstallerService {
  ModelInstallerService({
    http.Client? httpClient,
    this.defaultInstallDir,
    this.onProgress,
    this.timeout = const Duration(seconds: 60),
  }) : _client = httpClient ?? http.Client();
  final http.Client _client;
  final String? defaultInstallDir;
  final Duration timeout;
  final void Function(ModelInstallProgress)? onProgress;
  final _active = <String, Completer<void>>{};
  final _progress = <String, ModelInstallProgress>{};
  ModelInstallProgress? getProgress(String id) => _progress[id];
  void cancelInstall(String id) {
    final abort = _active[id];
    if (abort != null && !abort.isCompleted) abort.complete();
  }

  void dispose() {
    for (final id in _active.keys.toList()) {
      cancelInstall(id);
    }
    _client.close();
  }

  Future<Directory> _root() async {
    final configured =
        defaultInstallDir ?? Platform.environment['MAKAW_MODELS_DIR'];
    final location =
        configured ??
        (Platform.isWindows
            ? p.join(
              r'D:\',
              'Makaw',
              Platform.environment['USERNAME'] ?? 'local',
              'models',
            )
            : p.join((await getApplicationSupportDirectory()).path, 'models'));
    if (!p.isAbsolute(location)) {
      throw StateError('Model storage must be an absolute path');
    }
    final root = Directory(p.normalize(location));
    await root.create(recursive: true);
    if (await FileSystemEntity.type(root.path, followLinks: false) !=
        FileSystemEntityType.directory) {
      throw StateError('Model storage cannot be a link');
    }
    return Directory(await root.resolveSymbolicLinks());
  }

  File _target(Directory root, String id) =>
      File(p.join(root.path, '${sha256.convert(utf8.encode(id))}.gguf'));

  Future<bool> _validHeader(File f) async {
    final handle = await f.open();
    try {
      final bytes = await handle.read(24);
      if (bytes.length != 24 ||
          ascii.decode(bytes.sublist(0, 4), allowInvalid: true) != 'GGUF') {
        return false;
      }
      final header = ByteData.sublistView(bytes);
      return {2, 3}.contains(header.getUint32(4, Endian.little)) &&
          header.getUint64(8, Endian.little) > 0 &&
          await handle.length() > 24;
    } finally {
      await handle.close();
    }
  }

  Future<File> _ownedTarget(ModelEntry entry) async {
    final file = _target(await _root(), entry.id);
    if (entry.managedSha256 == null ||
        entry.installPath == null ||
        !p.equals(file.path, entry.installPath!)) {
      throw StateError('Not a Makaw-managed copy');
    }
    return file;
  }

  Future<bool> verifyIntegrity(ModelEntry entry) async {
    final file = await _ownedTarget(entry);
    if (await FileSystemEntity.type(file.path, followLinks: false) !=
            FileSystemEntityType.file ||
        !await _validHeader(file)) {
      return false;
    }
    return (await sha256.bind(file.openRead()).first).toString() ==
        entry.managedSha256;
  }

  Future<ModelEntry> uninstallModel(ModelEntry entry) async {
    // Never use an arbitrary registry path as the deletion target. Unmanaged
    // sources (including legacy discoveries and Ollama) are registration only.
    if (entry.managedSha256 != null) {
      final file = await _ownedTarget(entry);
      final type = await FileSystemEntity.type(file.path, followLinks: false);
      if (type != FileSystemEntityType.notFound) {
        if (type != FileSystemEntityType.file ||
            !await verifyIntegrity(entry)) {
          throw StateError('Managed copy changed; no file was removed');
        }
        await file.delete();
      }
    }
    return entry.copyWith(
      installStatus: ModelInstallStatus.notInstalled,
      clearInstallation: true,
    );
  }

  Future<ModelEntry> installModel(ModelEntry entry) async {
    if (_active.containsKey(entry.id)) {
      throw StateError('Installation already in progress');
    }
    final abort = _active[entry.id] = Completer<void>();
    void checkCancelled() {
      if (abort.isCompleted) throw StateError('Install cancelled');
    }

    void emit(
      ModelInstallStatus status,
      String text, [
      int bytes = 0,
      int total = 0,
    ]) {
      final event = ModelInstallProgress(
        modelEntryId: entry.id,
        status: status,
        message: text,
        progress: total > 0 ? (bytes / total).clamp(0.0, 1.0) : 0,
        bytesDownloaded: bytes,
        totalBytes: total,
      );
      _progress[entry.id] = event;
      onProgress?.call(event);
    }

    File? staging;
    File? lock;
    try {
      if (entry.format != ModelFormat.gguf) {
        throw UnsupportedError('Only single-file GGUF imports are supported');
      }
      final root = await _root();
      final target = _target(root, entry.id);
      // An exclusive lock also prevents two sheets from publishing the same ID.
      lock = await File('${target.path}.lock').create(exclusive: true);
      if (await FileSystemEntity.type(target.path, followLinks: false) !=
          FileSystemEntityType.notFound) {
        throw StateError('Destination already exists; refusing to overwrite');
      }
      staging = await File('${target.path}.part').create(exclusive: true);
      String? expected = entry.sha256;
      late Stream<List<int>> stream;
      int total;
      if (entry.source == ModelSource.localFile) {
        final source = entry.sourcePath;
        if (source == null ||
            FileExclusionFilter.shouldExclude(source) ||
            await FileSystemEntity.type(source, followLinks: false) !=
                FileSystemEntityType.file) {
          throw StateError('Local model source is unavailable');
        }
        final file = File(source);
        total = await file.length();
        stream = file.openRead();
      } else if (entry.source == ModelSource.huggingFace) {
        final repo = entry.repoId ?? '',
            filename = entry.ggufFileName ?? '',
            revision = entry.version;
        if (!RegExp(
              r'^[A-Za-z0-9_-][A-Za-z0-9_.-]*/[A-Za-z0-9_-][A-Za-z0-9_.-]*$',
            ).hasMatch(repo) ||
            !RegExp(r'^[0-9a-f]{40}$').hasMatch(revision) ||
            !RegExp(
              r'^[A-Za-z0-9_-][A-Za-z0-9_.-]*\.gguf$',
              caseSensitive: false,
            ).hasMatch(filename)) {
          throw const FormatException('Invalid GGUF catalog entry');
        }
        if (expected == null) {
          final uri = Uri.https(
            'huggingface.co',
            '/api/models/$repo/revision/$revision',
            {'blobs': 'true'},
          );
          final meta = await _client.get(uri).timeout(timeout);
          if (meta.statusCode != 200) {
            throw StateError(
              'Cannot retrieve model checksums (${meta.statusCode})',
            );
          }
          final files = jsonDecode(meta.body)['siblings'] as List;
          expected =
              files
                      .whereType<Map>()
                      .where((m) => m['rfilename'] == filename)
                      .firstOrNull?['lfs']?['sha256']
                  as String?;
        }
        if (expected == null ||
            !RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(expected)) {
          throw StateError('No trusted SHA-256 for this download');
        }
        checkCancelled();
        final req = http.AbortableRequest(
          'GET',
          Uri.https('huggingface.co', '/$repo/resolve/$revision/$filename'),
          abortTrigger: abort.future,
        );
        final res = await _client.send(req).timeout(timeout);
        if (res.statusCode != 200) {
          await res.stream.listen(null).cancel();
          throw StateError('Download failed (${res.statusCode})');
        }
        total = res.contentLength ?? 0;
        stream = res.stream.timeout(timeout);
      } else {
        throw UnsupportedError('This source is managed by its provider');
      }
      final status =
          entry.source == ModelSource.localFile
              ? ModelInstallStatus.installing
              : ModelInstallStatus.downloading;
      emit(status, 'Writing managed copy', 0, total);
      int received = 0;
      final output = await staging.open(mode: FileMode.write);
      try {
        await for (final chunk in stream) {
          checkCancelled();
          await output.writeFrom(chunk);
          received += chunk.length;
          emit(status, 'Writing managed copy', received, total);
        }
      } finally {
        await output.close();
      }
      checkCancelled();
      if (total > 0 && received != total) {
        throw const FormatException('Incomplete model');
      }
      emit(ModelInstallStatus.verifying, 'Checking GGUF header and SHA-256');
      if (!await _validHeader(staging)) {
        throw const FormatException('Not a supported GGUF header');
      }
      final digest = (await sha256.bind(staging.openRead()).first).toString();
      if (expected != null && digest != expected.toLowerCase()) {
        throw const FormatException('SHA-256 mismatch');
      }
      checkCancelled();
      await staging.rename(target.path);
      staging = null;
      return entry.copyWith(
        installStatus: ModelInstallStatus.installed,
        installPath: target.path,
        installedAt: DateTime.now(),
        managedSha256: digest,
      );
    } finally {
      _active.remove(entry.id);
      _progress.remove(entry.id);
      try {
        if (staging != null) await staging.delete();
      } finally {
        if (lock != null) await lock.delete();
      }
    }
  }
}
