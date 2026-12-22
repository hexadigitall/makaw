import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;

/// Centralized service for audio album artwork and video thumbnail extraction
/// with bounded concurrency and an in-memory LRU cache.
class MediaThumbnailService {
  MediaThumbnailService._();
  static final MediaThumbnailService instance = MediaThumbnailService._();

  static const _channel = MethodChannel('com.hexadigitall.makaw/metadata');
  static const int maxCacheEntries = 120;
  static const int _maxConcurrent = 3;

  final LinkedHashMap<String, Uint8List?> _cache = LinkedHashMap<String, Uint8List?>();
  final Map<String, Future<Uint8List?>> _inFlight = {};
  final Queue<Completer<void>> _waitQueue = Queue<Completer<void>>();
  int _activeWorkers = 0;

  /// Synchronous cache probes so widgets can render cached artwork on frame 0
  /// without flashing placeholder icons on re-entry.
  bool hasCached(String filePath) =>
      filePath.isNotEmpty && _cache.containsKey(filePath);

  Uint8List? peekThumbnail(String filePath) {
    if (!_cache.containsKey(filePath)) return null;
    final val = _cache.remove(filePath);
    _cache[filePath] = val;
    return val;
  }

  void _putCache(String filePath, Uint8List? bytes) {
    _cache.remove(filePath);
    _cache[filePath] = bytes;
    while (_cache.length > maxCacheEntries) {
      _cache.remove(_cache.keys.first);
    }
  }

  @visibleForTesting
  int get cachedEntryCount => _cache.length;

  @visibleForTesting
  void seedThumbnailForTest(String filePath, Uint8List? bytes) {
    _putCache(filePath, bytes);
  }

  /// Retrieves album artwork bytes (for audio) or frame thumbnail bytes (for video),
  /// deduplicating concurrent requests and throttling native workers.
  Future<Uint8List?> getThumbnail(String filePath, {bool isVideo = false}) {
    if (filePath.isEmpty) return Future.value(null);
    if (_cache.containsKey(filePath)) {
      return Future.value(peekThumbnail(filePath));
    }
    final existing = _inFlight[filePath];
    if (existing != null) return existing;
    final future = _loadThumbnailThrottled(filePath, isVideo: isVideo);
    _inFlight[filePath] = future;
    return future;
  }

  Future<void> _acquireSlot() async {
    if (_activeWorkers < _maxConcurrent) {
      _activeWorkers++;
      return;
    }
    final waiter = Completer<void>();
    _waitQueue.add(waiter);
    await waiter.future;
  }

  void _releaseSlot() {
    if (_waitQueue.isNotEmpty) {
      final next = _waitQueue.removeFirst();
      next.complete();
    } else if (_activeWorkers > 0) {
      _activeWorkers--;
    }
  }

  Future<Uint8List?> _loadThumbnailThrottled(String filePath, {required bool isVideo}) async {
    await _acquireSlot();
    try {
      if (Platform.isAndroid) {
        final method = isVideo ? 'extractVideoThumbnail' : 'extractArtwork';
        var bytes = await _channel.invokeMethod<Uint8List>(method, {'path': filePath});
        if (isVideo && (bytes == null || bytes.isEmpty)) {
          // MediaMetadataRetriever silently fails on many MKV/HEVC files;
          // fall back to an FFmpeg frame grab (throttled + cached here).
          bytes = await _ffmpegFrameFallback(filePath);
        }
        if (isVideo && bytes != null && bytes.isNotEmpty && isNearBlackFrame(bytes)) {
          // A t=1s retriever frame is often pure black (fade-in); retry
          // deeper in via FFmpeg, and if that is black too, return null so
          // tiles fall back to generated monogram art instead of a black box.
          final alt = await _ffmpegFrameFallback(filePath, seekSeconds: 5);
          bytes = (alt != null && alt.isNotEmpty && !isNearBlackFrame(alt))
              ? alt
              : null;
        }
        _putCache(filePath, bytes);
        return bytes;
      }
    } catch (_) {
      if (isVideo) {
        try {
          final bytes = await _ffmpegFrameFallback(filePath);
          _putCache(filePath, bytes);
          return bytes;
        } catch (_) {}
      }
    } finally {
      _inFlight.remove(filePath);
      _releaseSlot();
    }
    _putCache(filePath, null);
    return null;
  }

  /// True when [bytes] decode to a near-black frame (mean sampled
  /// luminance < 10/255) — retriever frames at t=1s are commonly black
  /// fade-ins, which render as useless black tiles if accepted.
  static bool isNearBlackFrame(List<int> bytes) {
    try {
      final decoded = img.decodeImage(Uint8List.fromList(bytes));
      if (decoded == null || decoded.width == 0 || decoded.height == 0) {
        return false;
      }
      var sum = 0.0;
      var count = 0;
      final stepX = (decoded.width / 16).ceil().clamp(1, decoded.width);
      final stepY = (decoded.height / 16).ceil().clamp(1, decoded.height);
      for (var y = 0; y < decoded.height; y += stepY) {
        for (var x = 0; x < decoded.width; x += stepX) {
          final px = decoded.getPixel(x, y);
          sum += 0.2126 * px.r + 0.587 * px.g + 0.0722 * px.b;
          count++;
        }
      }
      return count > 0 && (sum / count) < 10;
    } catch (_) {
      return false;
    }
  }

  Future<Uint8List?> _ffmpegFrameFallback(String path,
      {int seekSeconds = 1}) async {
    Directory? tmp;
    try {
      tmp = Directory.systemTemp.createTempSync('makaw_thumb_');
      final out = p.join(tmp.path, 'frame.jpg');
      final session = await FFmpegKit.executeWithArguments([
        '-ss', '$seekSeconds',
        '-i', path,
        '-frames:v', '1',
        '-vf', 'scale=320:-1',
        '-q:v', '4',
        out,
      ]);
      final code = await session.getReturnCode();
      if (code != null && code.getValue() == 0) {
        final f = File(out);
        if (f.existsSync() && f.lengthSync() > 0) {
          return f.readAsBytesSync();
        }
      }
      return null;
    } catch (_) {
      return null;
    } finally {
      try {
        tmp?.deleteSync(recursive: true);
      } catch (_) {}
    }
  }

  void clearCache() {
    _cache.clear();
    _inFlight.clear();
  }
}

/// Unified Widget to render media artwork (album art or video thumbnail)
/// with smooth fallback to themed icons and zero blank tiles.
class MediaArtworkWidget extends StatefulWidget {
  final String filePath;
  final bool isVideo;
  final double? width;
  final double? height;
  final BorderRadius? borderRadius;
  final BoxFit fit;
  final Widget? fallback;
  final IconData? fallbackIcon;
  final Color? fallbackColor;
  final Color? iconColor;

  /// Optional remote cover art URL (Discover/streamed tracks). When set and
  /// [filePath] is not a local file, the network image is shown instead.
  final String? artworkUrl;

  const MediaArtworkWidget({
    super.key,
    required this.filePath,
    this.isVideo = false,
    this.width,
    this.height,
    this.borderRadius,
    this.fit = BoxFit.cover,
    this.fallback,
    this.fallbackIcon,
    this.fallbackColor,
    this.iconColor,
    this.artworkUrl,
  });

  @override
  State<MediaArtworkWidget> createState() => _MediaArtworkWidgetState();
}

class _MediaArtworkWidgetState extends State<MediaArtworkWidget> {
  Uint8List? _bytes;
  bool _fetchScheduled = false;
  Animation<double>? _routeAnimation;

  @override
  void initState() {
    super.initState();
    if (MediaThumbnailService.instance.hasCached(widget.filePath)) {
      _bytes = MediaThumbnailService.instance.peekThumbnail(widget.filePath);
      _fetchScheduled = true;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_fetchScheduled) {
      _fetchScheduled = true;
      _scheduleDeferredFetch();
    }
  }

  @override
  void didUpdateWidget(covariant MediaArtworkWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.filePath != widget.filePath || oldWidget.isVideo != widget.isVideo) {
      _detachRouteListener();
      if (MediaThumbnailService.instance.hasCached(widget.filePath)) {
        _bytes = MediaThumbnailService.instance.peekThumbnail(widget.filePath);
        _fetchScheduled = true;
      } else {
        _bytes = null;
        _fetchScheduled = true;
        _scheduleDeferredFetch();
      }
    }
  }

  void _scheduleDeferredFetch() {
    final anim = ModalRoute.of(context)?.animation;
    if (anim != null && !anim.isCompleted) {
      _routeAnimation = anim;
      anim.addStatusListener(_onRouteAnimationStatus);
      return;
    }
    _fetch();
  }

  void _onRouteAnimationStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed || status == AnimationStatus.dismissed) {
      _detachRouteListener();
      if (mounted && status == AnimationStatus.completed) {
        _fetch();
      }
    }
  }

  void _detachRouteListener() {
    _routeAnimation?.removeStatusListener(_onRouteAnimationStatus);
    _routeAnimation = null;
  }

  @override
  void dispose() {
    _detachRouteListener();
    super.dispose();
  }

  Future<void> _fetch() async {
    final targetPath = widget.filePath;
    final bytes = await MediaThumbnailService.instance.getThumbnail(
      targetPath,
      isVideo: widget.isVideo,
    );
    if (mounted && widget.filePath == targetPath) {
      setState(() {
        _bytes = bytes;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final radius = widget.borderRadius ?? BorderRadius.circular(8);
    final fallbackBg = widget.fallbackColor ?? const Color(0xFF1E293B);
    final iconCol = widget.iconColor ?? (widget.isVideo ? const Color(0xFF6366F1) : const Color(0xFFF87171));
    final icon = widget.fallbackIcon ?? (widget.isVideo ? Icons.videocam_rounded : Icons.music_note_rounded);

    Widget content;
    final fallbackWidget = widget.fallback ?? _buildFallback(fallbackBg, icon, iconCol);
    final remote = widget.artworkUrl?.trim() ?? '';
    final localStream = widget.filePath.startsWith('http://') ||
        widget.filePath.startsWith('https://') ||
        widget.filePath.startsWith('yt-resolve:');
    if (remote.isNotEmpty && localStream) {
      content = Image.network(
        remote,
        width: widget.width,
        height: widget.height,
        fit: widget.fit,
        gaplessPlayback: true,
        errorBuilder: (_, __, ___) => fallbackWidget,
        loadingBuilder: (_, child, progress) =>
            progress == null ? child : fallbackWidget,
      );
    } else if (_bytes != null && _bytes!.isNotEmpty) {
      final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 2.0;
      final decodeW = ((widget.width ?? 160) * dpr).round().clamp(96, 360);
      content = Image.memory(
        _bytes!,
        width: widget.width,
        height: widget.height,
        cacheWidth: decodeW,
        fit: widget.fit,
        gaplessPlayback: true,
        errorBuilder: (_, __, ___) => fallbackWidget,
      );
    } else {
      content = fallbackWidget;
    }

    return ClipRRect(
      borderRadius: radius,
      child: SizedBox(
        width: widget.width,
        height: widget.height,
        child: content,
      ),
    );
  }

  Widget _buildFallback(Color bg, IconData icon, Color iconColor) {
    return Container(
      width: widget.width,
      height: widget.height,
      color: bg,
      child: Center(
        child: Icon(
          icon,
          color: iconColor.withValues(alpha: 0.8),
          size: (widget.width != null && widget.width! < 60) ? 22 : 32,
        ),
      ),
    );
  }
}
