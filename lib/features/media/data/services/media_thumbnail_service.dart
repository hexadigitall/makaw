import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Centralized service for audio album artwork and video thumbnail extraction.
class MediaThumbnailService {
  MediaThumbnailService._();
  static final MediaThumbnailService instance = MediaThumbnailService._();

  static const _channel = MethodChannel('com.hexadigitall.makaw/metadata');
  final Map<String, Uint8List?> _cache = {};
  final Map<String, Future<Uint8List?>> _inFlight = {};

  /// Synchronous cache probes so widgets can render cached artwork on frame 0
  /// without flashing placeholder icons on re-entry.
  bool hasCached(String filePath) =>
      filePath.isNotEmpty && _cache.containsKey(filePath);

  Uint8List? peekThumbnail(String filePath) => _cache[filePath];

  @visibleForTesting
  void seedThumbnailForTest(String filePath, Uint8List? bytes) {
    _cache[filePath] = bytes;
  }

  /// Retrieves album artwork bytes (for audio) or frame thumbnail bytes (for video),
  /// deduplicating concurrent requests for the same path.
  Future<Uint8List?> getThumbnail(String filePath, {bool isVideo = false}) {
    if (filePath.isEmpty) return Future.value(null);
    if (_cache.containsKey(filePath)) {
      return Future.value(_cache[filePath]);
    }
    final existing = _inFlight[filePath];
    if (existing != null) return existing;
    final future = _loadThumbnail(filePath, isVideo: isVideo);
    _inFlight[filePath] = future;
    return future;
  }

  Future<Uint8List?> _loadThumbnail(String filePath, {required bool isVideo}) async {
    try {
      if (Platform.isAndroid) {
        final method = isVideo ? 'extractVideoThumbnail' : 'extractArtwork';
        final bytes = await _channel.invokeMethod<Uint8List>(method, {'path': filePath});
        _cache[filePath] = bytes;
        return bytes;
      }
    } catch (_) {
    } finally {
      _inFlight.remove(filePath);
    }
    _cache[filePath] = null;
    return null;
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
  });

  @override
  State<MediaArtworkWidget> createState() => _MediaArtworkWidgetState();
}

class _MediaArtworkWidgetState extends State<MediaArtworkWidget> {
  Uint8List? _bytes;

  @override
  void initState() {
    super.initState();
    if (MediaThumbnailService.instance.hasCached(widget.filePath)) {
      _bytes = MediaThumbnailService.instance.peekThumbnail(widget.filePath);
    } else {
      _fetch();
    }
  }

  @override
  void didUpdateWidget(covariant MediaArtworkWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.filePath != widget.filePath || oldWidget.isVideo != widget.isVideo) {
      if (MediaThumbnailService.instance.hasCached(widget.filePath)) {
        _bytes = MediaThumbnailService.instance.peekThumbnail(widget.filePath);
      } else {
        _bytes = null;
        _fetch();
      }
    }
  }

  Future<void> _fetch() async {
    final bytes = await MediaThumbnailService.instance.getThumbnail(
      widget.filePath,
      isVideo: widget.isVideo,
    );
    if (mounted) {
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
    if (_bytes != null && _bytes!.isNotEmpty) {
      content = Image.memory(
        _bytes!,
        width: widget.width,
        height: widget.height,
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
