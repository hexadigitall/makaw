import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as p;

import '../../data/services/download_transfer.dart';

enum DownloadState { queued, downloading, paused, completed, failed }

class DownloadItem {
  final String id;
  final String url;
  final String filename;
  DownloadState state;
  double progress;
  int receivedBytes;
  int totalBytes;
  String? savePath;
  String? get filePath => savePath;
  String? error;
  DateTime createdAt;
  DateTime? completedAt;
  CancelToken? cancelToken;
  StreamSubscription? subscription;
  double speed;
  int _lastBytes;
  DateTime _lastTime;

  DownloadItem({
    required this.id,
    required this.url,
    required this.filename,
    this.state = DownloadState.queued,
    this.progress = 0,
    this.receivedBytes = 0,
    this.totalBytes = 0,
    this.savePath,
    this.error,
    DateTime? createdAt,
    this.completedAt,
    this.speed = 0,
  })  : createdAt = createdAt ?? DateTime.now(),
        _lastBytes = 0,
        _lastTime = DateTime.now();

  String get sizeStr {
    if (totalBytes <= 0) return '--';
    return _formatBytes(totalBytes);
  }

  String get receivedStr => _formatBytes(receivedBytes);

  String get speedStr => '${_formatBytes(speed.round())}/s';

  String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1024 * 1024 * 1024) return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
  }

  Map<String, dynamic> toJson() => {
    'id': id, 'url': url, 'filename': filename, 'state': state.name,
    'progress': progress, 'receivedBytes': receivedBytes, 'totalBytes': totalBytes,
    'savePath': savePath, 'error': error, 'createdAt': createdAt.toIso8601String(),
    'completedAt': completedAt?.toIso8601String(),
  };

  void updateSpeed() {
    final now = DateTime.now();
    final dt = now.difference(_lastTime).inMilliseconds / 1000.0;
    if (dt > 0) {
      speed = (receivedBytes - _lastBytes) / dt;
    }
    _lastBytes = receivedBytes;
    _lastTime = now;
  }
}

class DownloadService extends ChangeNotifier {
  bool _isDisposed = false;
  final List<DownloadItem> _downloads = [];
  final Dio _dio;
  final String Function() _getDownloadDir;
  final void Function(String message) _showNotification;
  final void Function(DownloadItem item)? onStarted;
  final void Function(DownloadItem item)? onComplete;
  Timer? _speedTimer;
  int _maxParallel = 3;
  final Future<Directory> Function() _historyDirectory;
  late final Future<void> ready;
  Future<void> _historyWrite = Future.value();
  final _transfers = <DownloadItem, DownloadTransfer>{};
  final _workers = <DownloadItem, Completer<void>>{};

  DownloadService({
    required Dio dio,
    required String Function() getDownloadDir,
    required void Function(String message) showNotification,
    Future<Directory> Function() historyDirectory = getApplicationDocumentsDirectory,
    this.onStarted,
    this.onComplete,
  }) : _historyDirectory = historyDirectory,
       _dio = dio,
       _getDownloadDir = getDownloadDir,
       _showNotification = showNotification {
    _speedTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      bool changed = false;
      for (final d in _downloads.where((d) => d.state == DownloadState.downloading)) {
        d.updateSpeed();
        changed = true;
      }
      if (changed) notifyListeners();
    });
    ready = _loadHistory();
  }

  /// Wait for previously requested history mutations before handing off storage.
  Future<void> flushHistory() => _historyWrite;

  int get maxParallel => _maxParallel;
  set maxParallel(int v) {
    _maxParallel = v;
    _processQueue();
  }

  List<DownloadItem> get downloads => List.unmodifiable(_downloads);
  List<DownloadItem> get activeDownloads => _downloads.where((d) => d.state == DownloadState.downloading || d.state == DownloadState.queued).toList();
  List<DownloadItem> get completedDownloads => _downloads.where((d) => d.state == DownloadState.completed).toList();
  List<DownloadItem> get failedDownloads => _downloads.where((d) => d.state == DownloadState.failed).toList();

  int get activeCount => activeDownloads.length;
  int get maxSimultaneous => _maxParallel;


  String _mimeFromUrl(String url) {
    final u = url.toLowerCase();
    final mimeMap = {
      'mp4': 'video/mp4', 'webm': 'video/webm', 'mkv': 'video/x-matroska',
      'avi': 'video/x-msvideo', 'mov': 'video/quicktime', '3gp': 'video/3gpp',
      'ts': 'video/mp2t', 'm3u8': 'application/x-mpegURL',
      'mp3': 'audio/mpeg', 'wav': 'audio/wav', 'ogg': 'audio/ogg',
      'aac': 'audio/aac', 'flac': 'audio/flac', 'wma': 'audio/x-ms-wma',
      'jpg': 'image/jpeg', 'jpeg': 'image/jpeg', 'png': 'image/png',
      'gif': 'image/gif', 'webp': 'image/webp', 'pdf': 'application/pdf',
      'zip': 'application/zip', 'gz': 'application/gzip', '7z': 'application/x-7z-compressed',
      'rar': 'application/vnd.rar', 'tar': 'application/x-tar',
    };
    for (final e in mimeMap.entries) {
      if (u.contains('.${e.key}') || u.contains('${e.key}/')) return e.value;
    }
    return 'application/octet-stream';
  }

  String ensureExtension(String url, String filename) {
    if (filename.contains('.')) return filename;
    final path = Uri.tryParse(url)?.path ?? '';
    final ext = p.extension(path);
    if (ext.isNotEmpty) return filename + ext;
    final mime = _mimeFromUrl(url);
    if (mime.contains('video/mp4')) return '$filename.mp4';
    if (mime.contains('video/webm')) return '$filename.webm';
    if (mime.contains('video/')) return '$filename.mp4';
    if (mime.contains('audio/')) return '$filename.mp3';
    if (mime.contains('image/')) return '$filename.jpg';
    if (mime.contains('pdf')) return '$filename.pdf';
    return '$filename.bin';
  }

  /// Resolves the final safe filename with proper extension.
  String resolveFilename(String url, {String? filename}) {
    final name = filename ?? url.split('/').last.split('?').first.split('#').first;
    var decoded = name;
    try { decoded = Uri.decodeComponent(name); } on FormatException { /* Literal percent in filename. */ } on ArgumentError { /* Malformed escape. */ }
    final leaf = decoded.split(RegExp(r'[\\/]')).last;
    final clean = ensureExtension(url, leaf.isEmpty ? 'download' : leaf);
    return DownloadTransfer.validFilename(clean) ? clean : 'download.bin';
  }

  /// Checks whether a download for the given URL or resolved filename already exists
  /// (either already completed on disk, currently downloading, or queued).
  bool isDuplicate(String url, {String? filename}) {
    final resolvedName = resolveFilename(url, filename: filename);
    final dir = _getDownloadDir();
    final filePath = p.join(dir, resolvedName);
    if (FileSystemEntity.typeSync(filePath, followLinks: false) != FileSystemEntityType.notFound) return true;
    return _downloads.any((d) =>
        (d.url == url || d.filename == resolvedName) &&
        (d.state == DownloadState.completed ||
            d.state == DownloadState.downloading ||
            d.state == DownloadState.queued));
  }

  /// Generates a non-colliding filename if a file already exists on disk or in active downloads:
  /// e.g. "report.pdf" -> "report (1).pdf"
  String getUniqueFilename(String filename) {
    final dir = _getDownloadDir();
    final ext = p.extension(filename);
    final base = p.basenameWithoutExtension(filename);
    var candidate = filename;
    int counter = 1;
    while (FileSystemEntity.typeSync(p.join(dir, candidate), followLinks: false) != FileSystemEntityType.notFound ||
        _downloads.any((d) => d.filename == candidate && d.state != DownloadState.failed)) {
      candidate = '$base ($counter)$ext';
      counter++;
    }
    return candidate;
  }

  Future<DownloadItem> enqueue(String url, {String? filename, bool forceNew = false}) async {
    await ready;
    if (_isDisposed) throw StateError('Download manager is closed');
    final id = DateTime.now().microsecondsSinceEpoch.toString();
    var safeName = resolveFilename(url, filename: filename);
    if (forceNew) {
      safeName = getUniqueFilename(safeName);
    }
    final item = DownloadItem(id: id, url: url, filename: safeName);
    _downloads.insert(0, item);
    notifyListeners();
    _saveHistory();
    _processQueue();
    return item;
  }

  void _processQueue() {
    if (_isDisposed) return;
    for (final item in List.of(_downloads)) {
      if (_workers.length >= _maxParallel) break;
      if (item.state == DownloadState.queued && !_workers.containsKey(item)) {
        unawaited(_run(item));
      }
    }
  }

  Future<void> _run(DownloadItem item) async {
    final done = _workers[item] = Completer<void>();
    final token = item.cancelToken = CancelToken();
    item.state = DownloadState.downloading;
    item.savePath = null; // Publish a path to Open/Recents only after commit.
    item.error = null;
    try {
      notifyListeners();
      onStarted?.call(item);
      final transfer = _transfers.putIfAbsent(item,
          () => DownloadTransfer(Directory(_getDownloadDir()), item.filename));
      final result = await transfer.run(_dio, item.url, token, (received, total) {
        if (token.isCancelled) return;
        item.receivedBytes = received;
        item.totalBytes = total > 0 ? total : 0;
        item.progress = total > 0 ? received / total : 0;
        notifyListeners();
      });
      item.savePath = result.path;
      item.totalBytes = item.receivedBytes;
      item.progress = 1;
      item.state = DownloadState.completed;
      item.completedAt = DateTime.now();
    } catch (e) {
      // pause/cancel/resume owns the state transition, not the old worker.
      if (!token.isCancelled) {
        // Also release a response whose output could not be opened (e.g. disk full).
        token.cancel('Download failed');
        item.state = DownloadState.failed;
        item.error = e is DioException && e.response?.statusCode != null
            ? 'HTTP ${e.response!.statusCode}' : e.toString();
      }
    } finally {
      final terminal = item.state == DownloadState.completed || item.state == DownloadState.failed;
      if (terminal || _isDisposed || !_downloads.contains(item)) {
        await _discardTransfer(item);
      }
      item.cancelToken = null;
      _workers.remove(item);
      done.complete();
      if (!_isDisposed && _downloads.contains(item) && (item.state == DownloadState.completed || item.state == DownloadState.failed)) {
        if (onComplete == null && item.state == DownloadState.completed) {
          _showNotification('Downloaded: ${item.filename}');
        }
        onComplete?.call(item);
      }
      notifyListeners();
      if (!_isDisposed && _downloads.contains(item)) unawaited(_saveHistory());
      _processQueue();
    }
  }

  Future<void> _discardTransfer(DownloadItem item) async {
    final transfer = _transfers.remove(item);
    try {
      await transfer?.discard();
    } on FileSystemException {
      if (!_isDisposed) _showNotification('Could not clear temporary download data.');
    }
  }

  void pause(DownloadItem item) {
    if (!_downloads.contains(item) || item.state != DownloadState.downloading) return;
    item.state = DownloadState.paused;
    item.cancelToken?.cancel('Paused by user');
    notifyListeners();
    unawaited(_saveHistory());
  }

  void resume(DownloadItem item) {
    if (!_downloads.contains(item) || item.state != DownloadState.paused) return;
    item.state = DownloadState.queued;
    notifyListeners();
    _processQueue();
  }

  /// Stop an unfinished transfer. Only the worker knows its temporary files.
  Future<void> cancel(DownloadItem item) async {
    if (item.state == DownloadState.completed || item.state == DownloadState.failed || !_downloads.remove(item)) return;
    final worker = _workers[item];
    if (item.cancelToken?.isCancelled == false) item.cancelToken!.cancel('Cancelled by user');
    notifyListeners();
    final saved = _saveHistory();
    if (worker != null) await worker.future;
    await _discardTransfer(item);
    await saved;
  }

  void retry(DownloadItem item) {
    if (!_downloads.contains(item) || item.state != DownloadState.failed) return;
    item.state = DownloadState.queued;
    item.progress = 0;
    item.receivedBytes = 0;
    item.totalBytes = 0;
    item.error = null;
    item.savePath = null;
    notifyListeners();
    _processQueue();
  }

  Future<void> removeFromHistory(DownloadItem item) async {
    if (item.state != DownloadState.completed && item.state != DownloadState.failed) return;
    if (!_downloads.remove(item)) return;
    notifyListeners();
    await _saveHistory();
  }

  // Older callers used Remove for completed rows. It is record-only now.
  Future<void> remove(DownloadItem item) => removeFromHistory(item);

  Future<void> clearCompleted() async {
    _downloads.removeWhere((d) => d.state == DownloadState.completed);
    notifyListeners();
    await _saveHistory();
  }

  void retryAllFailed() {
    for (final d in _downloads.where((d) => d.state == DownloadState.failed)) {
      retry(d);
    }
  }

  @override
  void notifyListeners() {
    if (_isDisposed) return;
    super.notifyListeners();
  }

  @override
  void dispose() {
    _isDisposed = true;
    _speedTimer?.cancel();
    for (final item in _workers.keys) {
      if (item.cancelToken?.isCancelled == false) item.cancelToken!.cancel('Disposed');
    }
    for (final item in _transfers.keys.toList()) {
      if (!_workers.containsKey(item)) unawaited(_discardTransfer(item));
    }
    super.dispose();
  }

  Future<void> _saveHistory() {
    // Queue writes in mutation order. An older enqueue/pause must not put a
    // removed row back after a newer history write has finished.
    final json = jsonEncode(_downloads.map((d) => d.toJson()).toList());
    return _historyWrite = _historyWrite.then((_) async {
      try {
        final dir = await _historyDirectory();
        await File(p.join(dir.path, 'makaw_downloads.json')).writeAsString(json, flush: true);
      } catch (_) {
        if (!_isDisposed) _showNotification('Could not save download history.');
      }
    });
  }

  Future<void> _loadHistory() async {
    try {
      final dir = await _historyDirectory();
      final file = File(p.join(dir.path, 'makaw_downloads.json'));
      if (!file.existsSync()) return;
      final data = jsonDecode(await file.readAsString()) as List;
      for (final d in data) {
        final item = DownloadItem(
          id: d['id'], url: d['url'], filename: d['filename'],
          state: switch (d['state']) { 'completed' => DownloadState.completed, 'failed' => DownloadState.failed, _ => DownloadState.paused },
          progress: (d['progress'] as num).toDouble(),
          receivedBytes: d['receivedBytes'], totalBytes: d['totalBytes'],
          savePath: d['savePath'], error: d['error'],
          createdAt: DateTime.parse(d['createdAt']),
          completedAt: d['completedAt'] != null ? DateTime.parse(d['completedAt']) : null,
        );
        _downloads.add(item);
      }
      notifyListeners();
    } catch (_) {}
  }
}
