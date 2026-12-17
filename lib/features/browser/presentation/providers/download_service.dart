import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../core/platform/file_exclusion_filter.dart';
import '../../../../core/utils/media_filename_heuristics.dart';
import '../../application/download_naming_resolver.dart';
import '../../data/services/download_transfer.dart';

enum DownloadState { queued, downloading, paused, completed, failed }

class DownloadItem {
  final String id;
  final String url;
  String filename;
  String? displayTitle;
  final bool isPrivate;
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
    this.displayTitle,
    this.isPrivate = false,
    this.state = DownloadState.queued,
    this.progress = 0,
    this.receivedBytes = 0,
    this.totalBytes = 0,
    this.savePath,
    this.error,
    DateTime? createdAt,
    this.completedAt,
    this.speed = 0,
  }) : createdAt = createdAt ?? DateTime.now(),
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
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'url': url,
    'filename': filename,
    if (displayTitle != null) 'displayTitle': displayTitle,
    'isPrivate': isPrivate,
    'state': state.name,
    'progress': progress,
    'receivedBytes': receivedBytes,
    'totalBytes': totalBytes,
    'savePath': savePath,
    'error': error,
    'createdAt': createdAt.toIso8601String(),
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
  final List<DownloadItem> _privateDownloads = [];
  final Dio _dio;
  final String Function() _getDownloadDir;
  final void Function(String message) _showNotification;
  final void Function(DownloadItem item)? onStarted;
  final void Function(DownloadItem item)? onComplete;
  final bool enableSegmentedDownloads;
  Timer? _speedTimer;
  int _maxParallel = 3;
  final Future<Directory> Function() _historyDirectory;
  final Future<Directory> Function()? _privateDownloadDirectory;
  Directory? _resolvedPrivateDir;
  late final Future<void> ready;
  Future<void>? _historyWrite;
  Future<void>? _privateHistoryWrite;
  final _transfers = <DownloadItem, DownloadTransfer>{};
  final _workers = <DownloadItem, Completer<void>>{};
  final _pendingContext =
      <
        DownloadItem,
        ({
          String? suggestedFilename,
          String? explicitUserName,
          String? variantLabel,
          String? linkText,
          String? pageTitle,
          String? pageUrl,
          String? originPageTitle,
          String? originPageUrl,
          bool isBatch,
          Map<String, String>? requestHeaders,
        })
      >{};

  static const _publicHistoryFilename = 'makaw_downloads.json';
  static const _privateHistoryFilename = '.private_downloads.json';
  static const String bandwidthCapPrefKey = 'download_bandwidth_cap_bps_v1';

  int _maxBytesPerSecond = 0;
  int get maxBytesPerSecond => _maxBytesPerSecond;

  Future<void> setMaxBytesPerSecond(int bytesPerSecond) async {
    final clamped = bytesPerSecond <= 0 ? 0 : bytesPerSecond;
    if (_maxBytesPerSecond == clamped) return;
    _maxBytesPerSecond = clamped;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(bandwidthCapPrefKey, clamped);
    } catch (_) {}
  }

  DownloadService({
    required Dio dio,
    required String Function() getDownloadDir,
    required void Function(String message) showNotification,
    Future<Directory> Function() historyDirectory =
        getApplicationDocumentsDirectory,
    Future<Directory> Function()? privateDownloadDirectory,
    this.onStarted,
    this.onComplete,
    this.enableSegmentedDownloads = false,
  }) : _historyDirectory = historyDirectory,
       _privateDownloadDirectory = privateDownloadDirectory,
       _dio = dio,
       _getDownloadDir = getDownloadDir,
       _showNotification = showNotification {
    _speedTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      bool changed = false;
      for (final d in [
        ..._downloads,
        ..._privateDownloads,
      ].where((d) => d.state == DownloadState.downloading)) {
        d.updateSpeed();
        changed = true;
      }
      if (changed) notifyListeners();
    });
    ready = _loadAllHistories();
  }

  /// Wait for previously requested history mutations before handing off storage.
  Future<void> flushHistory() async {
    final pub = _historyWrite;
    if (pub != null) await pub;
    final priv = _privateHistoryWrite;
    if (priv != null) await priv;
  }

  int get maxParallel => _maxParallel;
  set maxParallel(int v) {
    _maxParallel = v;
    _processQueue();
  }

  // Public downloads (regular profile only).
  List<DownloadItem> get downloads => List.unmodifiable(_downloads);
  List<DownloadItem> get activeDownloads => _downloads
      .where(
        (d) =>
            d.state == DownloadState.downloading ||
            d.state == DownloadState.queued,
      )
      .toList();
  List<DownloadItem> get completedDownloads =>
      _downloads.where((d) => d.state == DownloadState.completed).toList();
  List<DownloadItem> get failedDownloads =>
      _downloads.where((d) => d.state == DownloadState.failed).toList();

  // Private downloads (Incognito profile only, stored in app-private non-indexed folder).
  List<DownloadItem> get privateDownloads =>
      List.unmodifiable(_privateDownloads);
  List<DownloadItem> get activePrivateDownloads => _privateDownloads
      .where(
        (d) =>
            d.state == DownloadState.downloading ||
            d.state == DownloadState.queued,
      )
      .toList();
  List<DownloadItem> get completedPrivateDownloads => _privateDownloads
      .where((d) => d.state == DownloadState.completed)
      .toList();
  List<DownloadItem> get failedPrivateDownloads =>
      _privateDownloads.where((d) => d.state == DownloadState.failed).toList();

  int get activeCount => activeDownloads.length;
  int get maxSimultaneous => _maxParallel;

  List<DownloadItem> _listFor(bool isPrivate) =>
      isPrivate ? _privateDownloads : _downloads;

  /// Resolves and initializes the app-private, non-indexed directory used for
  /// Incognito downloads (`.makaw_private_downloads` + `.nomedia` marker).
  Future<Directory> ensurePrivateDownloadDir() async {
    final existing = _resolvedPrivateDir;
    if (existing != null && existing.existsSync()) return existing;
    final Directory dir;
    if (_privateDownloadDirectory != null) {
      dir = await _privateDownloadDirectory();
    } else {
      final base = await _historyDirectory();
      dir = Directory(
        p.join(base.path, FileExclusionFilter.privateDownloadsDirName),
      );
    }
    if (!dir.existsSync()) {
      await dir.create(recursive: true);
    }
    final nomedia = File(p.join(dir.path, '.nomedia'));
    if (!nomedia.existsSync()) {
      try {
        await nomedia.writeAsString('', flush: true);
      } catch (_) {}
    }
    _resolvedPrivateDir = dir;
    return dir;
  }

  String _mimeFromUrl(String url) {
    final u = url.toLowerCase();
    final mimeMap = {
      'mp4': 'video/mp4',
      'webm': 'video/webm',
      'mkv': 'video/x-matroska',
      'avi': 'video/x-msvideo',
      'mov': 'video/quicktime',
      '3gp': 'video/3gpp',
      'ts': 'video/mp2t',
      'm3u8': 'application/x-mpegURL',
      'mp3': 'audio/mpeg',
      'wav': 'audio/wav',
      'ogg': 'audio/ogg',
      'aac': 'audio/aac',
      'flac': 'audio/flac',
      'wma': 'audio/x-ms-wma',
      'jpg': 'image/jpeg',
      'jpeg': 'image/jpeg',
      'png': 'image/png',
      'gif': 'image/gif',
      'webp': 'image/webp',
      'pdf': 'application/pdf',
      'zip': 'application/zip',
      'gz': 'application/gzip',
      '7z': 'application/x-7z-compressed',
      'rar': 'application/vnd.rar',
      'tar': 'application/x-tar',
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

  /// Resolves a clean display title and safe physical filename with verified
  /// extension using URL, server headers, link text, and origin page context.
  DownloadNamingResult resolveNaming(
    String url, {
    String? finalUrl,
    String? filename,
    String? explicitUserName,
    String? variantLabel,
    String? contentDisposition,
    String? linkText,
    String? pageTitle,
    String? pageUrl,
    String? originPageTitle,
    String? originPageUrl,
    String? contentType,
    List<int>? headBytes,
    bool isBatch = false,
  }) => DownloadNamingResolver.resolve(
    url: url,
    finalUrl: finalUrl,
    suggestedFilename: filename,
    explicitUserName: explicitUserName,
    variantLabel: variantLabel,
    contentDisposition: contentDisposition,
    contentType: contentType,
    headBytes: headBytes,
    linkText: linkText,
    pageTitle: pageTitle,
    pageUrl: pageUrl,
    originPageTitle: originPageTitle,
    originPageUrl: originPageUrl,
    isBatch: isBatch,
  );

  /// Resolves the final safe filename with proper extension using URL,
  /// server headers, link text, and origin page context.
  String resolveFilename(
    String url, {
    String? finalUrl,
    String? filename,
    String? explicitUserName,
    String? variantLabel,
    String? contentDisposition,
    String? linkText,
    String? pageTitle,
    String? pageUrl,
    String? originPageTitle,
    String? originPageUrl,
    String? contentType,
    List<int>? headBytes,
    bool isBatch = false,
  }) => resolveNaming(
    url,
    finalUrl: finalUrl,
    filename: filename,
    explicitUserName: explicitUserName,
    variantLabel: variantLabel,
    contentDisposition: contentDisposition,
    linkText: linkText,
    pageTitle: pageTitle,
    pageUrl: pageUrl,
    originPageTitle: originPageTitle,
    originPageUrl: originPageUrl,
    contentType: contentType,
    headBytes: headBytes,
    isBatch: isBatch,
  ).filename;

  /// Checks whether a download for the given URL or resolved filename already exists
  /// within the same profile ([isPrivate] vs public).
  bool isDuplicate(
    String url, {
    String? filename,
    String? explicitUserName,
    String? variantLabel,
    bool isBatch = false,
    bool isPrivate = false,
    String? contentDisposition,
    String? linkText,
    String? pageTitle,
    String? pageUrl,
    String? originPageTitle,
    String? originPageUrl,
    String? contentType,
  }) {
    final resolvedName = resolveFilename(
      url,
      filename: filename,
      explicitUserName: explicitUserName,
      variantLabel: variantLabel,
      contentDisposition: contentDisposition,
      linkText: linkText,
      pageTitle: pageTitle,
      pageUrl: pageUrl,
      originPageTitle: originPageTitle,
      originPageUrl: originPageUrl,
      contentType: contentType,
      isBatch: isBatch,
    );
    final dirPath = isPrivate ? _resolvedPrivateDir?.path : _getDownloadDir();
    if (dirPath != null && dirPath.isNotEmpty) {
      final filePath = p.join(dirPath, resolvedName);
      if (FileSystemEntity.typeSync(filePath, followLinks: false) !=
          FileSystemEntityType.notFound) {
        return true;
      }
    }
    return _listFor(isPrivate).any(
      (d) =>
          (d.url == url || d.filename == resolvedName) &&
          (d.state == DownloadState.completed ||
              d.state == DownloadState.downloading ||
              d.state == DownloadState.queued),
    );
  }

  /// Generates a non-colliding filename if a file already exists on disk or in active downloads:
  /// e.g. "report.pdf" -> "report (1).pdf"
  String getUniqueFilename(
    String filename, {
    String? directoryPath,
    bool isPrivate = false,
  }) {
    final dir = directoryPath ?? _getDownloadDir();
    final ext = p.extension(filename);
    final base = p.basenameWithoutExtension(filename);
    var candidate = filename;
    int counter = 1;
    final list = _listFor(isPrivate);
    while (FileSystemEntity.typeSync(
              p.join(dir, candidate),
              followLinks: false,
            ) !=
            FileSystemEntityType.notFound ||
        list.any(
          (d) => d.filename == candidate && d.state != DownloadState.failed,
        )) {
      candidate = '$base ($counter)$ext';
      counter++;
    }
    return candidate;
  }

  Future<DownloadItem> enqueue(
    String url, {
    String? filename,
    String? explicitUserName,
    String? variantLabel,
    bool isBatch = false,
    bool forceNew = false,
    bool isPrivate = false,
    String? contentDisposition,
    String? linkText,
    String? pageTitle,
    String? pageUrl,
    String? originPageTitle,
    String? originPageUrl,
    String? contentType,
    Map<String, String>? requestHeaders,
  }) async {
    await ready;
    if (_isDisposed) throw StateError('Download manager is closed');
    final id = DateTime.now().microsecondsSinceEpoch.toString();
    final initialNaming = resolveNaming(
      url,
      filename: filename,
      explicitUserName: explicitUserName,
      variantLabel: variantLabel,
      contentDisposition: contentDisposition,
      linkText: linkText,
      pageTitle: pageTitle,
      pageUrl: pageUrl,
      originPageTitle: originPageTitle,
      originPageUrl: originPageUrl,
      contentType: contentType,
      isBatch: isBatch,
    );
    var safeName = initialNaming.filename;
    if (isPrivate) {
      final privDir = await ensurePrivateDownloadDir();
      if (forceNew) {
        safeName = getUniqueFilename(
          safeName,
          directoryPath: privDir.path,
          isPrivate: true,
        );
      }
    } else if (forceNew) {
      safeName = getUniqueFilename(safeName);
    }
    final item = DownloadItem(
      id: id,
      url: url,
      filename: safeName,
      displayTitle: initialNaming.displayTitle,
      isPrivate: isPrivate,
    );
    _pendingContext[item] = (
      suggestedFilename: filename,
      explicitUserName: explicitUserName,
      variantLabel: variantLabel,
      linkText: linkText,
      pageTitle: pageTitle,
      pageUrl: pageUrl,
      originPageTitle: originPageTitle,
      originPageUrl: originPageUrl,
      isBatch: isBatch,
      requestHeaders: requestHeaders,
    );
    _listFor(isPrivate).insert(0, item);
    notifyListeners();
    if (isPrivate) {
      unawaited(_savePrivateHistory());
    } else {
      unawaited(_saveHistory());
    }
    _processQueue();
    return item;
  }

  void _processQueue() {
    if (_isDisposed) return;
    for (final item in [..._downloads, ..._privateDownloads]) {
      if (_workers.length >= _maxParallel) break;
      if (item.state == DownloadState.queued && !_workers.containsKey(item)) {
        unawaited(_run(item));
      }
    }
  }

  Future<void> _run(DownloadItem item) async {
    final done = _workers[item] = Completer<void>();
    final token = item.cancelToken = CancelToken();
    final ownerList = _listFor(item.isPrivate);
    item.state = DownloadState.downloading;
    item.savePath = null; // Publish a path to Open/Recents only after commit.
    item.error = null;
    try {
      notifyListeners();
      onStarted?.call(item);
      final targetDir = item.isPrivate
          ? await ensurePrivateDownloadDir()
          : Directory(_getDownloadDir());
      final transfer = _transfers.putIfAbsent(
        item,
        () => DownloadTransfer(targetDir, item.filename),
      );
      final ctx = _pendingContext[item];
      final result = await transfer.run(
        _dio,
        item.url,
        token,
        (received, total) {
          if (token.isCancelled) return;
          item.receivedBytes = received;
          item.totalBytes = total > 0 ? total : 0;
          item.progress = total > 0 ? received / total : 0;
          notifyListeners();
        },
        segmentedSegments: enableSegmentedDownloads ? 3 : 1,
        maxBytesPerSecond: () => _maxBytesPerSecond,
        requestHeaders: ctx?.requestHeaders,
        resolveFinalFilename: ({
          required finalUrl,
          contentDisposition,
          contentType,
          required headBytes,
        }) {
          final currentStem = MediaFilenameHeuristics.stripExtension(item.filename);
          final currentIsOpaqueOrBin =
              MediaFilenameHeuristics.isOpaqueOrGenericFilename(currentStem) ||
              item.filename.toLowerCase().endsWith('.bin');
          final next = resolveNaming(
            item.url,
            finalUrl: finalUrl,
            filename: ctx?.suggestedFilename,
            explicitUserName: ctx?.explicitUserName,
            variantLabel: ctx?.variantLabel,
            contentDisposition: contentDisposition,
            linkText: ctx?.linkText,
            pageTitle: ctx?.pageTitle,
            pageUrl: ctx?.pageUrl,
            originPageTitle: ctx?.originPageTitle,
            originPageUrl: ctx?.originPageUrl,
            contentType: contentType,
            headBytes: headBytes,
            isBatch: ctx?.isBatch ?? false,
          );
          final nextExt = p.extension(next.filename).toLowerCase();
          final oldExt = p.extension(item.filename).toLowerCase();
          final extImproved = nextExt != oldExt && nextExt != '.bin';
          final hasCd = contentDisposition != null && contentDisposition.trim().isNotEmpty;
          final stemImproved =
              ctx?.explicitUserName == null &&
              (currentIsOpaqueOrBin || hasCd) &&
              !MediaFilenameHeuristics.isOpaqueOrGenericFilename(next.filename);
          if (extImproved || stemImproved) {
            item.displayTitle = next.displayTitle;
            return next.filename;
          }
          return null;
        },
        onFilenameUpdated: (newName) {
          item.filename = newName;
        },
      );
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
            ? 'HTTP ${e.response!.statusCode}'
            : e.toString();
      }
    } finally {
      final terminal =
          item.state == DownloadState.completed ||
          item.state == DownloadState.failed;
      if (terminal || _isDisposed || !ownerList.contains(item)) {
        _pendingContext.remove(item);
        await _discardTransfer(item);
      }
      item.cancelToken = null;
      _workers.remove(item);
      done.complete();
      if (!_isDisposed &&
          ownerList.contains(item) &&
          (item.state == DownloadState.completed ||
              item.state == DownloadState.failed)) {
        if (onComplete == null && item.state == DownloadState.completed) {
          _showNotification(
            item.isPrivate
                ? 'Saved privately: ${item.filename}'
                : 'Downloaded: ${item.filename}',
          );
        }
        onComplete?.call(item);
      }
      notifyListeners();
      if (!_isDisposed && ownerList.contains(item)) {
        unawaited(item.isPrivate ? _savePrivateHistory() : _saveHistory());
      }
      _processQueue();
    }
  }

  Future<void> _discardTransfer(DownloadItem item) async {
    final transfer = _transfers.remove(item);
    try {
      await transfer?.discard();
    } on FileSystemException {
      if (!_isDisposed) {
        _showNotification('Could not clear temporary download data.');
      }
    }
  }

  void pause(DownloadItem item) {
    final list = _listFor(item.isPrivate);
    if (!list.contains(item) || item.state != DownloadState.downloading) return;
    item.state = DownloadState.paused;
    item.cancelToken?.cancel('Paused by user');
    notifyListeners();
    unawaited(item.isPrivate ? _savePrivateHistory() : _saveHistory());
  }

  void resume(DownloadItem item) {
    final list = _listFor(item.isPrivate);
    if (!list.contains(item) || item.state != DownloadState.paused) return;
    item.state = DownloadState.queued;
    notifyListeners();
    _processQueue();
  }

  Iterable<DownloadItem> _matchingQueueItems({bool? isPrivate}) sync* {
    if (isPrivate == null || !isPrivate) yield* _downloads;
    if (isPrivate == null || isPrivate) yield* _privateDownloads;
  }

  bool hasActiveDownloads({bool? isPrivate}) => _matchingQueueItems(
        isPrivate: isPrivate,
      ).any(
        (d) =>
            d.state == DownloadState.downloading ||
            d.state == DownloadState.queued,
      );

  bool hasPausedDownloads({bool? isPrivate}) => _matchingQueueItems(
        isPrivate: isPrivate,
      ).any((d) => d.state == DownloadState.paused);

  /// Pauses all active or queued downloads cleanly across selected profile(s).
  int pauseAll({bool? isPrivate}) {
    var count = 0;
    var touchedPublic = false;
    var touchedPrivate = false;
    for (final item in _matchingQueueItems(isPrivate: isPrivate).toList()) {
      if (item.state == DownloadState.downloading ||
          item.state == DownloadState.queued) {
        item.state = DownloadState.paused;
        if (item.cancelToken?.isCancelled == false) {
          item.cancelToken!.cancel('Paused by user');
        }
        count++;
        if (item.isPrivate) {
          touchedPrivate = true;
        } else {
          touchedPublic = true;
        }
      }
    }
    if (count > 0) {
      notifyListeners();
      if (touchedPublic) unawaited(_saveHistory());
      if (touchedPrivate) unawaited(_savePrivateHistory());
    }
    return count;
  }

  /// Re-queues all paused downloads cleanly across selected profile(s).
  int resumeAll({bool? isPrivate}) {
    var count = 0;
    for (final item in _matchingQueueItems(isPrivate: isPrivate).toList()) {
      if (item.state == DownloadState.paused) {
        item.state = DownloadState.queued;
        count++;
      }
    }
    if (count > 0) {
      notifyListeners();
      _processQueue();
    }
    return count;
  }

  /// Stop an unfinished transfer. Only the worker knows its temporary files.
  Future<void> cancel(DownloadItem item) async {
    final list = _listFor(item.isPrivate);
    if (item.state == DownloadState.completed ||
        item.state == DownloadState.failed ||
        !list.remove(item)) {
      return;
    }
    final worker = _workers[item];
    if (item.cancelToken?.isCancelled == false) {
      item.cancelToken!.cancel('Cancelled by user');
    }
    notifyListeners();
    final saved = item.isPrivate ? _savePrivateHistory() : _saveHistory();
    if (worker != null) await worker.future;
    await _discardTransfer(item);
    await saved;
  }

  void retry(DownloadItem item) {
    final list = _listFor(item.isPrivate);
    if (!list.contains(item) || item.state != DownloadState.failed) return;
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
    if (item.state != DownloadState.completed &&
        item.state != DownloadState.failed) {
      return;
    }
    final list = _listFor(item.isPrivate);
    if (!list.remove(item)) return;
    notifyListeners();
    await (item.isPrivate ? _savePrivateHistory() : _saveHistory());
  }

  // Older callers used Remove for completed rows. It is record-only now.
  Future<void> remove(DownloadItem item) => removeFromHistory(item);

  Future<void> clearCompleted({bool isPrivate = false}) async {
    _listFor(isPrivate).removeWhere((d) => d.state == DownloadState.completed);
    notifyListeners();
    await (isPrivate ? _savePrivateHistory() : _saveHistory());
  }

  /// Explicitly copies a completed private download into the public Downloads
  /// folder using a collision-free filename, preserving the private original.
  Future<File> exportPrivateToPublic(DownloadItem item) async {
    if (!item.isPrivate) {
      throw ArgumentError('Item is already a public download.');
    }
    final sourcePath = item.savePath;
    if (item.state != DownloadState.completed || sourcePath == null) {
      throw StateError('Private download is not completed.');
    }
    final source = File(sourcePath);
    if (!source.existsSync()) {
      throw FileSystemException('Private download file not found', sourcePath);
    }
    final publicDir = Directory(_getDownloadDir());
    if (!publicDir.existsSync()) {
      await publicDir.create(recursive: true);
    }
    final uniqueName = getUniqueFilename(
      item.filename,
      directoryPath: publicDir.path,
      isPrivate: false,
    );
    final destPath = p.join(publicDir.path, uniqueName);
    return source.copy(destPath);
  }

  /// Explicitly deletes a private download record and its app-private file.
  Future<bool> deletePrivateFile(DownloadItem item) async {
    if (!item.isPrivate) return false;
    final path = item.savePath;
    if (path != null && FileExclusionFilter.isPrivateManagedPath(path)) {
      final file = File(path);
      if (file.existsSync()) {
        await file.delete();
      }
    }
    _privateDownloads.remove(item);
    notifyListeners();
    await _savePrivateHistory();
    return true;
  }

  /// Forgets private download records whose files were removed or restored by
  /// the unified Vault. The Vault already moved/deleted the bytes, so this
  /// only clears stale history entries.
  Future<void> forgetPrivateRecordsForPaths(Iterable<String> paths) async {
    final targets = paths.toSet();
    if (targets.isEmpty) return;
    final before = _privateDownloads.length;
    _privateDownloads.removeWhere(
      (item) => item.savePath != null && targets.contains(item.savePath),
    );
    if (_privateDownloads.length == before) return;
    notifyListeners();
    await _savePrivateHistory();
  }

  void retryAllFailed({bool isPrivate = false}) {
    for (final d in _listFor(
      isPrivate,
    ).where((d) => d.state == DownloadState.failed)) {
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
      if (item.cancelToken?.isCancelled == false) {
        item.cancelToken!.cancel('Disposed');
      }
    }
    for (final item in _transfers.keys.toList()) {
      if (!_workers.containsKey(item)) unawaited(_discardTransfer(item));
    }
    super.dispose();
  }

  Future<void> _saveHistory() {
    // Queue writes in mutation order. Never include private items in public history.
    final json = jsonEncode(
      _downloads.where((d) => !d.isPrivate).map((d) => d.toJson()).toList(),
    );
    final prev = _historyWrite ?? Future<void>.value();
    return _historyWrite = prev.then((_) async {
      try {
        final dir = await _historyDirectory();
        await File(
          p.join(dir.path, _publicHistoryFilename),
        ).writeAsString(json, flush: true);
      } catch (_) {
        if (!_isDisposed) _showNotification('Could not save download history.');
      }
    });
  }

  Future<void> _savePrivateHistory() {
    final json = jsonEncode(
      _privateDownloads
          .where((d) => d.isPrivate)
          .map((d) => d.toJson())
          .toList(),
    );
    final prev = _privateHistoryWrite ?? Future<void>.value();
    return _privateHistoryWrite = prev.then((_) async {
      try {
        final dir = await ensurePrivateDownloadDir();
        await File(
          p.join(dir.path, _privateHistoryFilename),
        ).writeAsString(json, flush: true);
      } catch (_) {
        if (!_isDisposed) {
          _showNotification('Could not save private download history.');
        }
      }
    });
  }

  Future<void> _loadAllHistories() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final savedCap = prefs.getInt(bandwidthCapPrefKey) ?? 0;
      if (savedCap > 0) {
        _maxBytesPerSecond = savedCap;
      }
    } catch (_) {}
    await _loadHistoryList(isPrivate: false);
    await _loadHistoryList(isPrivate: true);
  }

  Future<void> _loadHistoryList({required bool isPrivate}) async {
    try {
      final File file;
      if (isPrivate) {
        final base = _privateDownloadDirectory != null
            ? await _privateDownloadDirectory()
            : Directory(
                p.join(
                  (await _historyDirectory()).path,
                  FileExclusionFilter.privateDownloadsDirName,
                ),
              );
        if (!base.existsSync()) return;
        _resolvedPrivateDir = base;
        file = File(p.join(base.path, _privateHistoryFilename));
      } else {
        final dir = await _historyDirectory();
        file = File(p.join(dir.path, _publicHistoryFilename));
      }
      if (!file.existsSync()) return;
      final data = jsonDecode(await file.readAsString()) as List;
      final targetList = _listFor(isPrivate);
      for (final d in data) {
        final item = DownloadItem(
          id: d['id'],
          url: d['url'],
          filename: d['filename'],
          displayTitle: d['displayTitle'] as String?,
          isPrivate: isPrivate || (d['isPrivate'] as bool? ?? false),
          state: switch (d['state']) {
            'completed' => DownloadState.completed,
            'failed' => DownloadState.failed,
            _ => DownloadState.paused,
          },
          progress: (d['progress'] as num).toDouble(),
          receivedBytes: d['receivedBytes'],
          totalBytes: d['totalBytes'],
          savePath: d['savePath'],
          error: d['error'],
          createdAt: DateTime.parse(d['createdAt']),
          completedAt: d['completedAt'] != null
              ? DateTime.parse(d['completedAt'])
              : null,
        );
        targetList.add(item);
      }
      notifyListeners();
    } catch (_) {}
  }
}
