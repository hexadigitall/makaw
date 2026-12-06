import 'dart:io';
import 'dart:async';
import 'dart:math';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player/video_player.dart';
import '../../../../core/platform/session_paths.dart';
import '../../../../core/platform/platform_paths.dart';
import '../../../../core/ui/makaw_folder_picker.dart';
import '../../../../core/ui/makaw_toast.dart';
import '../../application/media_extraction_service.dart';
import '../../application/online_subtitle_service.dart';
import '../../application/subtitle_cue_index.dart';
import '../../application/tvmaze_catalog_service.dart';
import '../../application/video_library_organizer.dart';
import '../../application/video_series_continuity.dart';
import '../../application/video_source_adapter.dart';
import '../../application/video_watchlist_service.dart';
import '../../data/services/video_player_service.dart';
import '../../data/services/media_thumbnail_service.dart';
import '../../../documents/data/services/file_action_service.dart';
import '../../../music/data/services/music_player_service.dart';
import '../../../../app/providers/service_providers.dart';
import '../../../../features/browser/presentation/providers/download_manager_provider.dart';
import '../../../../features/browser/presentation/providers/download_service.dart';
import '../widgets/in_video_acquisition_sheet.dart';
import '../widgets/video_discover_view.dart';
import '../../../../core/storage/subtitle_service.dart';
import '../../../../core/theme/makaw_theme.dart';
import '../../../../core/utils/natural_sort.dart';

export '../../application/subtitle_cue_index.dart'
    show SubtitleLine, decodeSubtitleBytes, parseSubtitleContent;

typedef _SubtitleEntry = SubtitleLine;

List<_SubtitleEntry> _parseSrt(String data, {String? filePath}) =>
    parseSubtitleContent(data, filePath: filePath);

// ─── Thumbnail widget (placeholder for now) ─────────────────────────────
class _ThumbnailView extends StatelessWidget {
  final String filePath;
  final Map<String, String> thumbCache;
  const _ThumbnailView({required this.filePath, required this.thumbCache});

  @override
  Widget build(BuildContext context) {
    return MediaArtworkWidget(
      filePath: filePath,
      isVideo: true,
      fallbackColor: const Color(0xFF1A202C),
      iconColor: const Color(0xFF818CF8),
      fallbackIcon: Icons.videocam,
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Full-screen video player
// ─────────────────────────────────────────────────────────────────────────────
// Full-screen video player
// ─────────────────────────────────────────────────────────────────────────────
class DirectVideoPlayer extends StatefulWidget {
  final Uri? attachmentUri; // Borrowed, read-only, never part of the library.
  final String? filePath;
  final String? url;
  final String title;
  final List<String>? playlist;
  final int initialIndex;
  final VoidCallback? onClose;
  final VoidCallback? onDownload;
  const DirectVideoPlayer({super.key, this.attachmentUri, this.filePath, this.url, this.title = '', this.playlist, this.initialIndex = 0, this.onClose, this.onDownload});
  @override
  State<DirectVideoPlayer> createState() => _DirectVideoPlayerState();
}

class _DirectVideoPlayerState extends State<DirectVideoPlayer> {
  VideoPlayerController? _controller;
  bool _initialized = false;
  bool _isPlaying = false;
  bool _showControls = true;
  int _currentIndex = 0;
  String _dimensionMode = 'bestfit';
  static const _modes = ['bestfit', 'fit', 'fill', '16:9', '4:3', 'center'];
  static const _modeLabels = ['Best Fit', 'Fit Screen', 'Fill', '16:9', '4:3', 'Center'];
  bool _subtitleOn = false;
  bool _locked = false;
  List<_SubtitleEntry> _subtitles = [];
  SubtitleCueIndex _subtitleIndex = const SubtitleCueIndex.empty();
  int _subtitleLoadGeneration = 0;
  final ValueNotifier<String> _activeSubtitleNotifier = ValueNotifier<String>('');
  String _subtitlePath = '';
  String _subtitleFileLabel = '';
  Duration _subtitleOffset = Duration.zero;
  Timer? _subtitleTimer;
  double _subFontSize = 16;
  String _subFont = 'default';
  Color _subColor = Colors.white;
  bool _subShadow = true;
  bool _subBold = false;
  TextAlign _subAlign = TextAlign.center;
  bool _subBg = false;
  bool _subOutline = true;
  double _subOutlineSize = 1.0;
  Color _subOutlineColor = Colors.black87;

  // ─── Gesture / Volume / Brightness ──────────────────────────────────────
  static const _videoChannel = MethodChannel('com.hexadigitall.makaw/video_control');
  final GlobalKey _videoKey = GlobalKey();
  double _volume = 1.0;
  int _maxVolume = 15;
  double _brightness = 0.5;
  final ValueNotifier<double?> _volumeOverlayNotifier = ValueNotifier<double?>(null);
  final ValueNotifier<double?> _brightnessOverlayNotifier = ValueNotifier<double?>(null);
  bool _showSeekPreview = false;
  int _seekPreviewDelta = 0;
  Timer? _overlayTimer;
  bool _draggingVertical = false;
  double _dragStartY = 0;
  double _dragStartX = 0;
  String _dragSide = '';
  String _doubleTapSide = '';
  Timer? _doubleTapTimer;
  Timer? _hideTimer;
  bool _isScrubbing = false;
  double _scrubMs = 0;
  DateTime _lastChannelAdjust = DateTime.fromMillisecondsSinceEpoch(0);
  int _skipSeconds = 10;
  bool _bgPlay = false;
  bool _nightMode = false;
  bool _mirrorVideo = false;
  bool _loopVideo = false;
  bool _shufflePlaylist = false;
  int _autoHideSeconds = 4;
  int _sleepTimerMinutes = 0;
  Timer? _sleepTimer;
  Duration? _abPointA;
  Duration? _abPointB;
  bool _advancingNext = false;
  bool _showResumeBanner = false;
  String _resumeTimeLabel = '';
  Timer? _resumeBannerTimer;
  bool _showAspectBanner = false;
  String _aspectBannerLabel = '';
  Timer? _aspectBannerTimer;
  bool _showRemainingTime = false;
  bool _inPiPMode = false;
  Timer? _nextEpTimer;
  int _nextEpCountdown = 0;
  int? _pendingNextIndex;
  String _pendingNextTitle = '';
  int? _seriesIntroSkipMs;

  // Resume/watch-progress persistence
  final VideoPlayerService _resumeService =
      VideoPlayerService.shared ?? VideoPlayerService();
  DateTime _lastResumeSave = DateTime.fromMillisecondsSinceEpoch(0);

  @override
  void initState() {
    super.initState();
    _currentIndex = widget.initialIndex;
    _videoChannel.setMethodCallHandler(_handleVideoChannelCall);
    _loadVideoPrefs().then((_) {
      if (mounted) _initPlayer();
    });
    _loadSystemVolume();
    _loadSystemBrightness();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
      systemNavigationBarColor: Color(0xFF0F0F1A),
      systemNavigationBarIconBrightness: Brightness.light,
    ));
  }

  Future<void> _loadVideoPrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _bgPlay = prefs.getBool('video_bg_play') ?? false;
      _nightMode = prefs.getBool('video_night_mode') ?? false;
      _mirrorVideo = prefs.getBool('video_mirror') ?? false;
      _loopVideo = prefs.getBool('video_loop') ?? false;
      _shufflePlaylist = prefs.getBool('video_shuffle') ?? false;
      _skipSeconds = prefs.getInt('video_skip_seconds') ?? 10;
      _autoHideSeconds = prefs.getInt('video_auto_hide_sec') ?? 4;
      final savedDim = prefs.getString('video_dimension_mode');
      if (savedDim != null && _modes.contains(savedDim)) {
        _dimensionMode = savedDim;
      }
      await _resumeService.loadSeriesSpeeds();
      await _resumeService.loadSeriesIntroMarkers();
      await _resumeService.loadSeriesSubtitlePrefs();
    } catch (_) {}
  }

  Future<void> _saveVideoPref(String key, Object value) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (value is bool) await prefs.setBool(key, value);
      if (value is int) await prefs.setInt(key, value);
      if (value is String) await prefs.setString(key, value);
    } catch (_) {}
  }

  Future<void> _loadSystemVolume() async {
    try {
      _maxVolume = await _videoChannel.invokeMethod<int>('getMaxVolume') ?? 15;
      final vol = await _videoChannel.invokeMethod<int>('getVolume') ?? _maxVolume;
      _volume = vol / _maxVolume;
    } catch (_) {}
  }

  Future<void> _loadSystemBrightness() async {
    try {
      _brightness = (await _videoChannel.invokeMethod<double>('getScreenBrightness')) ?? 0.5;
    } catch (_) {}
  }

  Future<void> _setKeepScreenOn(bool keep) async {
    try {
      await _videoChannel.invokeMethod('setKeepScreenOn', {'keep': keep});
    } catch (_) {}
  }

  void _initPlayer() {
    // Pause background music cleanly so ExoPlayer gets clean AudioFocus without stuttering
    if (MusicPlayerService.shared?.isPlaying == true) {
      MusicPlayerService.shared?.player.pause();
    }
    final opts = VideoPlayerOptions(mixWithOthers: false, allowBackgroundPlayback: widget.attachmentUri == null && _bgPlay);
    final path = _currentFile();
    final attachment = widget.attachmentUri;
    if (attachment == null && path != null && path.isNotEmpty) {
      _resumeService.markVideoOpened(path);
    }
    if (attachment != null) {
      _controller = attachment.scheme == 'content'
          ? VideoPlayerController.contentUri(attachment, videoPlayerOptions: opts)
          : VideoPlayerController.file(File.fromUri(attachment), videoPlayerOptions: opts);
    } else if (path != null && File(path).existsSync()) {
      _controller = VideoPlayerController.file(File(path), videoPlayerOptions: opts);
    } else if (path != null && (path.startsWith('http://') || path.startsWith('https://'))) {
      _controller = VideoPlayerController.networkUrl(Uri.parse(path), videoPlayerOptions: opts);
    } else if (widget.url != null) {
      _controller = VideoPlayerController.networkUrl(Uri.parse(widget.url!), videoPlayerOptions: opts);
    }
    if (_controller == null) {
      setState(() => _initialized = true);
      return;
    }
    _controller!.initialize().then((_) {
      if (!mounted) return;
      _controller!.setLooping(_loopVideo);
      _controller!.addListener(_onVideoEvent);
      _restoreResume();
      _restoreSeriesPreferences();
      _controller!.play();
      _setKeepScreenOn(true);
      final cur = _currentFile();
      if (cur != null && cur.isNotEmpty) {
        _resumeService.setActiveVideo(
          path: cur,
          title: widget.title,
          isPlaying: true,
          onToggle: () {
            if (mounted) _togglePlay();
          },
        );
      }
      setState(() => _initialized = true);
      _startAutoHide();
      _loadSubtitlesForFile();
    }).catchError((e) {
      if (!mounted) return;
      print('Video init error: $e');
      setState(() => _initialized = true);
    });
    Future.delayed(const Duration(seconds: 10), () {
      if (mounted && !_initialized) {
        setState(() => _initialized = true);
      }
    });
  }

  void _onVideoEvent() {
    if (!mounted || _controller == null) return;
    final val = _controller!.value;
    final isPlayingNow = val.isPlaying;
    if (_isPlaying != isPlayingNow) {
      _isPlaying = isPlayingNow;
      _setKeepScreenOn(isPlayingNow);
      _syncSubtitleTimer();
      setState(() {});
    }

    _refreshActiveSubtitle();

    // AB Repeat loop
    if (_abPointA != null && _abPointB != null && _abPointB! > _abPointA!) {
      if (val.position >= _abPointB!) {
        _controller!.seekTo(_abPointA!);
      }
    }

    // Auto-advance playlist with a cancellable 5s Up Next countdown (`VD3`).
    if (!_loopVideo &&
        !_advancingNext &&
        _nextEpTimer == null &&
        val.isInitialized &&
        val.duration > Duration.zero &&
        !val.isPlaying &&
        val.position >= val.duration - const Duration(milliseconds: 250)) {
      final list = widget.playlist;
      if (list != null && list.length > 1) {
        final nextIdx = _shufflePlaylist
            ? Random().nextInt(list.length)
            : (_currentIndex + 1);
        if (nextIdx < list.length) {
          _startNextEpisodeCountdown(nextIdx);
        }
      }
    }

    if (isPlayingNow) {
      final now = DateTime.now();
      if (now.difference(_lastResumeSave).inSeconds >= 10) {
        _lastResumeSave = now;
        _persistWatchProgress(flush: false);
      }
    }
  }

  void _restoreResume() {
    final path = _currentFile();
    if (path == null || path.isEmpty) return;
    if (!_resumeService.hasResume(path)) return;
    final pos = _resumeService.resumePosition(path);
    if (pos <= 0) return;
    _controller?.seekTo(Duration(milliseconds: pos));
    _lastResumeSave = DateTime.now();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final dur = Duration(milliseconds: pos);
      final fmt = dur.inHours > 0
          ? '${dur.inHours}:${(dur.inMinutes % 60).toString().padLeft(2, '0')}:${(dur.inSeconds % 60).toString().padLeft(2, '0')}'
          : '${dur.inMinutes}:${(dur.inSeconds % 60).toString().padLeft(2, '0')}';
      _resumeBannerTimer?.cancel();
      setState(() {
        _resumeTimeLabel = fmt;
        _showResumeBanner = true;
      });
      _resumeBannerTimer = Timer(const Duration(seconds: 4), () {
        if (mounted && _showResumeBanner) {
          setState(() => _showResumeBanner = false);
        }
      });
    });
  }

  void _persistWatchProgress({bool flush = true}) {
    final c = _controller;
    final path = _currentFile();
    if (c == null || path == null || path.isEmpty) return;
    final value = c.value;
    if (!value.isInitialized) return;
    final pos = value.position.inMilliseconds;
    final dur = value.duration.inMilliseconds;
    if (pos <= 0 || dur <= 0) return;
    if (dur - pos <= 20000) {
      _resumeService.clearResume(path);
      return;
    }
    _resumeService.saveResume(path, pos, dur, flush: flush, notify: flush);
  }

  String? _currentFile() {
    if (widget.playlist != null && widget.playlist!.isNotEmpty) return widget.playlist![_currentIndex];
    return widget.filePath ?? widget.url;
  }

  String _currentTitle() {
    final path = _currentFile();
    if (path != null && path.isNotEmpty) {
      return path.split(RegExp(r'[/\\]')).last;
    }
    return widget.title;
  }

  Future<void> _handleVideoChannelCall(MethodCall call) async {
    if (call.method == 'onPiPChanged') {
      final args = call.arguments;
      final inPiP = args is Map ? (args['inPiP'] as bool? ?? false) : false;
      if (mounted) {
        setState(() {
          _inPiPMode = inPiP;
          if (inPiP) _showControls = false;
        });
      }
    }
  }

  Future<void> _enterPictureInPicture() async {
    if (!Platform.isAndroid) {
      _toast('Picture-in-Picture is available on Android');
      return;
    }
    final size = _controller?.value.size;
    final w = (size != null && size.width > 0) ? size.width.round() : 16;
    final h = (size != null && size.height > 0) ? size.height.round() : 9;
    try {
      final ok = await _videoChannel.invokeMethod<bool>('enterPiP', {
        'aspectW': w,
        'aspectH': h,
      });
      if (!mounted) return;
      if (ok == true) {
        setState(() {
          _inPiPMode = true;
          _showControls = false;
        });
      } else {
        _toast('Picture-in-Picture not supported on this device');
      }
    } catch (_) {
      if (mounted) _toast('Picture-in-Picture not available');
    }
  }

  Future<void> _playCurrentAsAudio() async {
    final path = _currentFile();
    if (path == null || path.isEmpty || widget.attachmentUri != null) return;
    _cancelNextEpisodeCountdown();
    _persistWatchProgress(flush: true);
    final pos = _controller?.value.position ?? Duration.zero;
    final dur = _controller?.value.duration ?? Duration.zero;
    try {
      await _controller?.pause();
    } catch (_) {}
    final musicSvc = MusicPlayerService.shared ?? MusicPlayerService();
    final ok = await musicSvc.playVideoAsAudio(
      filePath: path,
      title: _currentTitle(),
      startPosition: pos,
      duration: dur,
    );
    if (!mounted) return;
    if (ok) {
      _toast('Playing as audio — controls in Mini-Player & notification');
      if (widget.onClose != null) {
        widget.onClose!();
      } else {
        Navigator.of(context).maybePop();
      }
    } else {
      _toast('Could not switch to audio playback');
    }
  }

  Future<void> _extractAudioFromCurrent({bool useAbRange = false}) async {
    final path = _currentFile();
    if (path == null || path.isEmpty || widget.attachmentUri != null) return;
    final start = useAbRange ? _abPointA : null;
    final end = useAbRange ? _abPointB : null;
    final outDir = Directory(p.dirname(path));
    _toast(useAbRange ? 'Saving A-B audio clip…' : 'Extracting lossless audio (.m4a)…');
    final res = await MediaExtractionService.extractAudio(
      sourcePath: path,
      destinationDir: outDir,
      start: start,
      end: end,
    );
    if (!mounted) return;
    if (res.ok && res.outputPath != null) {
      _toast('Saved audio: ${p.basename(res.outputPath!)}');
      unawaited(MusicPlayerService.shared?.scanAllSongs(force: true));
    } else {
      _toast(res.error ?? 'Audio extraction failed');
    }
  }

  void _startNextEpisodeCountdown(int nextIdx) {
    final list = widget.playlist;
    if (list == null || nextIdx < 0 || nextIdx >= list.length) return;
    _cancelNextEpisodeCountdown(notify: false);
    final nextPath = list[nextIdx];
    final nextTitle = nextPath.split(RegExp(r'[/\\]')).last;
    setState(() {
      _advancingNext = true;
      _pendingNextIndex = nextIdx;
      _pendingNextTitle = nextTitle;
      _nextEpCountdown = 5;
    });
    _nextEpTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_nextEpCountdown <= 1) {
        final target = _pendingNextIndex;
        timer.cancel();
        _nextEpTimer = null;
        setState(() {
          _nextEpCountdown = 0;
          _pendingNextIndex = null;
          _pendingNextTitle = '';
        });
        if (target != null) {
          _switchVideo(target);
        }
      } else {
        setState(() => _nextEpCountdown--);
      }
    });
  }

  void _cancelNextEpisodeCountdown({bool notify = true}) {
    _nextEpTimer?.cancel();
    _nextEpTimer = null;
    if (!notify || !mounted) {
      _pendingNextIndex = null;
      _pendingNextTitle = '';
      _nextEpCountdown = 0;
      _advancingNext = false;
      return;
    }
    if (_pendingNextIndex != null || _nextEpCountdown > 0 || _advancingNext) {
      setState(() {
        _pendingNextIndex = null;
        _pendingNextTitle = '';
        _nextEpCountdown = 0;
        _advancingNext = false;
      });
    }
  }

  void _startAutoHide() {
    _hideTimer?.cancel();
    _hideTimer = Timer(Duration(seconds: _autoHideSeconds), () {
      if (mounted && _isPlaying && _showControls) {
        setState(() => _showControls = false);
      }
    });
  }

  /// "Wake" the controls: show them and restart the idle-hide countdown.
  ///
  /// Triggered by external input (mouse movement over the player on desktop,
  /// tap/click/touch on touch devices) so the header + controls reappear
  /// without requiring a separate toggle gesture.
  void _wakeControls() {
    if (_locked || !mounted) return;
    if (!_showControls) {
      setState(() => _showControls = true);
    }
    if (_isPlaying) _startAutoHide();
  }

  @override
  void dispose() {
    _videoChannel.setMethodCallHandler(null);
    _setKeepScreenOn(false);
    _nextEpTimer?.cancel();
    _sleepTimer?.cancel();
    _subtitleTimer?.cancel();
    _overlayTimer?.cancel();
    _doubleTapTimer?.cancel();
    _hideTimer?.cancel();
    _resumeBannerTimer?.cancel();
    _aspectBannerTimer?.cancel();
    _persistWatchProgress(flush: true);
    _activeSubtitleNotifier.dispose();
    _volumeOverlayNotifier.dispose();
    _brightnessOverlayNotifier.dispose();
    if (widget.attachmentUri == null) _resumeService.stopActiveVideo(deferNotify: true);
    _controller?.removeListener(_onVideoEvent);
    _controller?.dispose();
    SystemChrome.restoreSystemUIOverlays();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
      systemNavigationBarColor: Color(0xFF0B1119),
      systemNavigationBarIconBrightness: Brightness.light,
    ));
    SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp, DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]);
    super.dispose();
  }

  void _togglePlay() {
    if (_controller == null) return;
    if (_controller!.value.isPlaying) {
      _controller!.pause();
      _setKeepScreenOn(false);
      _persistWatchProgress(flush: true);
    } else {
      _controller!.play();
      _setKeepScreenOn(true);
    }
    _startAutoHide();
  }

  void _onToggleControls() {
    if (_locked) return;
    setState(() => _showControls = !_showControls);
    if (_showControls) {
      _startAutoHide();
    }
  }

  // ─── Double-tap seek ────────────────────────────────────────────────────
  void _onDoubleTapDown(TapDownDetails details) {
    if (_locked || _controller == null) return;
    final screenW = MediaQuery.of(context).size.width;
    final dx = details.globalPosition.dx;
    final isLeft = dx < screenW / 2;
    final delta = isLeft ? -_skipSeconds : _skipSeconds;
    final pos = _controller!.value.position;
    final maxMs = _controller!.value.duration.inMilliseconds;
    final targetMs = (pos.inMilliseconds + delta * 1000).clamp(0, maxMs);
    _controller!.seekTo(Duration(milliseconds: targetMs));
    setState(() {
      _doubleTapSide = isLeft ? 'left' : 'right';
      _seekPreviewDelta = delta;
      _showSeekPreview = true;
    });
    _doubleTapTimer?.cancel();
    _doubleTapTimer = Timer(const Duration(milliseconds: 550), () {
      if (mounted) setState(() => _showSeekPreview = false);
    });
  }

  // ─── Vertical drag (volume / brightness) ────────────────────────────────
  void _onVerticalDragStart(DragStartDetails details) {
    if (_locked || _controller == null) return;
    final screenW = MediaQuery.of(context).size.width;
    _dragStartX = details.globalPosition.dx;
    _dragSide = _dragStartX > screenW / 2 ? 'volume' : 'brightness';
    _dragStartY = details.globalPosition.dy;
    _draggingVertical = true;
    if (_dragSide == 'volume') {
      _brightnessOverlayNotifier.value = null;
      _volumeOverlayNotifier.value = _volume;
    } else {
      _volumeOverlayNotifier.value = null;
      _brightnessOverlayNotifier.value = _brightness;
    }
    _overlayTimer?.cancel();
  }

  void _onVerticalDragUpdate(DragUpdateDetails details) {
    if (!_draggingVertical) return;
    final dy = _dragStartY - details.globalPosition.dy;
    final sensitivity = MediaQuery.of(context).size.height * 0.6;
    final delta = (dy / sensitivity).clamp(-1.0, 1.0);
    final now = DateTime.now();
    final canInvokeChannel = now.difference(_lastChannelAdjust).inMilliseconds >= 45;

    if (_dragSide == 'volume') {
      _volume = (_volume + delta).clamp(0.0, 1.0);
      _volumeOverlayNotifier.value = _volume;
      if (canInvokeChannel) {
        _lastChannelAdjust = now;
        final vol = (_volume * _maxVolume).round();
        _videoChannel.invokeMethod('setVolume', {'volume': vol});
      }
    } else {
      _brightness = (_brightness + delta).clamp(0.01, 1.0);
      _brightnessOverlayNotifier.value = _brightness;
      if (canInvokeChannel) {
        _lastChannelAdjust = now;
        _videoChannel.invokeMethod('setScreenBrightness', {'brightness': _brightness});
      }
    }
    _dragStartY = details.globalPosition.dy;
  }

  void _onVerticalDragEnd(DragEndDetails details) {
    if (_draggingVertical) {
      if (_dragSide == 'volume') {
        final vol = (_volume * _maxVolume).round();
        _videoChannel.invokeMethod('setVolume', {'volume': vol});
      } else if (_dragSide == 'brightness') {
        _videoChannel.invokeMethod('setScreenBrightness', {'brightness': _brightness});
      }
    }
    _draggingVertical = false;
    _overlayTimer?.cancel();
    _overlayTimer = Timer(const Duration(milliseconds: 800), () {
      if (mounted) {
        _volumeOverlayNotifier.value = null;
        _brightnessOverlayNotifier.value = null;
      }
    });
  }

  Widget _buildVolumeOverlay(double volume) {
    final pct = (volume * 100).round();
    return Container(
      width: 52, height: 140,
      decoration: BoxDecoration(
        color: Colors.black54,
        borderRadius: BorderRadius.circular(26),
      ),
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(volume > 0 ? Icons.volume_up : Icons.volume_off, color: Colors.white, size: 18),
          const SizedBox(height: 6),
          Expanded(
            child: RotatedBox(
              quarterTurns: -1,
              child: SliderTheme(
                data: const SliderThemeData(trackHeight: 3, thumbShape: RoundSliderThumbShape(enabledThumbRadius: 5), activeTrackColor: Color(0xFF818CF8), inactiveTrackColor: Colors.white24, thumbColor: Color(0xFF818CF8)),
                child: Slider(value: volume, min: 0, max: 1, onChanged: null),
              ),
            ),
          ),
          Text('$pct', style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w600)),
        ],
      ),
    );
  }

  Widget _buildBrightnessOverlay(double brightness) {
    final pct = (brightness * 100).round();
    return Container(
      width: 52, height: 140,
      decoration: BoxDecoration(
        color: Colors.black54,
        borderRadius: BorderRadius.circular(26),
      ),
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(brightness > 0.5 ? Icons.brightness_high : Icons.brightness_low, color: Colors.white, size: 18),
          const SizedBox(height: 6),
          Expanded(
            child: RotatedBox(
              quarterTurns: -1,
              child: SliderTheme(
                data: const SliderThemeData(trackHeight: 3, thumbShape: RoundSliderThumbShape(enabledThumbRadius: 5), activeTrackColor: Color(0xFFFFC107), inactiveTrackColor: Colors.white24, thumbColor: Color(0xFFFFC107)),
                child: Slider(value: brightness, min: 0.01, max: 1, onChanged: null),
              ),
            ),
          ),
          Text('$pct%', style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w600)),
        ],
      ),
    );
  }

  String _fmt(Duration d) { final m = d.inMinutes.remainder(60).toString().padLeft(2, '0'); final s = d.inSeconds.remainder(60).toString().padLeft(2, '0'); return '${d.inHours > 0 ? '${d.inHours}:' : ''}$m:$s'; }

  void _cycleDim() {
    final idx = _modes.indexOf(_dimensionMode);
    final next = _modes[(idx + 1) % _modes.length];
    final nextLabel = _modeLabels[(idx + 1) % _modes.length];
    _aspectBannerTimer?.cancel();
    setState(() {
      _dimensionMode = next;
      _aspectBannerLabel = 'Aspect: $nextLabel';
      _showAspectBanner = true;
    });
    _aspectBannerTimer = Timer(const Duration(seconds: 2), () {
      if (mounted && _showAspectBanner) setState(() => _showAspectBanner = false);
    });
    _saveVideoPref('video_dimension_mode', _dimensionMode);
  }

  void _switchVideo(int index) {
    _cancelNextEpisodeCountdown(notify: false);
    _persistWatchProgress(flush: true);
    _subtitleLoadGeneration++;
    _subtitleTimer?.cancel();
    _subtitleTimer = null;
    _activeSubtitleNotifier.value = '';
    _controller?.removeListener(_onVideoEvent);
    _controller?.pause();
    _controller?.dispose();
    _abPointA = null;
    _abPointB = null;
    _advancingNext = false;
    setState(() { _currentIndex = index; _initialized = false; _isPlaying = false; });
    _initPlayer();
  }

  Widget _buildUnavailableScaffold(BuildContext context, {required bool loading}) {
    if (!loading) {
      SystemChrome.restoreSystemUIOverlays();
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
    final closeFn = widget.onClose ?? () => Navigator.of(context).maybePop();
    return Theme(
      data: MakawTheme.materialDarkTheme,
      child: Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(
          backgroundColor: Colors.black87,
          foregroundColor: Colors.white,
          elevation: 0,
          leading: IconButton(
            icon: const Icon(Icons.arrow_back, color: Colors.white),
            onPressed: closeFn,
          ),
          title: Text(
            widget.title.isNotEmpty ? widget.title : 'Video',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Colors.white, fontSize: 16),
          ),
        ),
        body: Center(
          child: loading
              ? const CircularProgressIndicator(color: Color(0xFF818CF8))
              : Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.videocam_off_outlined, color: Colors.white54, size: 48),
                      const SizedBox(height: 12),
                      const Text(
                        'Video file could not be loaded or was moved.',
                        style: TextStyle(color: Colors.white70, fontSize: 14),
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 16),
                      FilledButton.icon(
                        onPressed: closeFn,
                        icon: const Icon(Icons.arrow_back),
                        label: const Text('Go Back'),
                      ),
                    ],
                  ),
                ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!_initialized || _controller == null || !_controller!.value.isInitialized) {
      return _buildUnavailableScaffold(context, loading: !_initialized);
    }
    final hasMulti = widget.playlist != null && widget.playlist!.length > 1;
    final curTitle = _currentTitle();
    final isLandscape = MediaQuery.of(context).orientation == Orientation.landscape;
    final topPad = MediaQuery.of(context).padding.top;
    final bottomPad = MediaQuery.of(context).padding.bottom;
    final vidSize = _controller!.value.size;
    final vw = vidSize.width > 0 ? vidSize.width : 1280.0;
    final vh = vidSize.height > 0 ? vidSize.height : 720.0;

    Widget videoWidget;
    switch (_dimensionMode) {
      case 'fit':
        videoWidget = SizedBox.expand(
          child: FittedBox(
            fit: BoxFit.fill,
            child: SizedBox(width: vw, height: vh, child: VideoPlayer(_controller!)),
          ),
        );
        break;
      case 'fill':
        videoWidget = SizedBox.expand(
          child: FittedBox(
            fit: BoxFit.cover,
            clipBehavior: Clip.hardEdge,
            child: SizedBox(width: vw, height: vh, child: VideoPlayer(_controller!)),
          ),
        );
        break;
      case '16:9':
        videoWidget = Center(
          child: AspectRatio(
            aspectRatio: 16 / 9,
            child: FittedBox(
              fit: BoxFit.cover,
              clipBehavior: Clip.hardEdge,
              child: SizedBox(width: vw, height: vh, child: VideoPlayer(_controller!)),
            ),
          ),
        );
        break;
      case '4:3':
        videoWidget = Center(
          child: AspectRatio(
            aspectRatio: 4 / 3,
            child: FittedBox(
              fit: BoxFit.cover,
              clipBehavior: Clip.hardEdge,
              child: SizedBox(width: vw, height: vh, child: VideoPlayer(_controller!)),
            ),
          ),
        );
        break;
      case 'center':
        videoWidget = Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: MediaQuery.of(context).size.width * 0.9,
              maxHeight: MediaQuery.of(context).size.height * 0.85,
            ),
            child: AspectRatio(
              aspectRatio: vw / vh,
              child: VideoPlayer(_controller!),
            ),
          ),
        );
        break;
      default:
        videoWidget = Center(
          child: AspectRatio(
            aspectRatio: vw / vh,
            child: VideoPlayer(_controller!),
          ),
        );
    }

    final renderedVideo = _mirrorVideo
        ? Transform(
            alignment: Alignment.center,
            transform: Matrix4.diagonal3Values(-1.0, 1.0, 1.0),
            child: videoWidget,
          )
        : videoWidget;

    return Theme(
      data: MakawTheme.materialDarkTheme,
      child: Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          MouseRegion(
            onHover: (_) => _wakeControls(),
            child: GestureDetector(
              onTap: _onToggleControls,
              onDoubleTapDown: _onDoubleTapDown,
              onVerticalDragStart: _locked ? null : _onVerticalDragStart,
              onVerticalDragUpdate: _locked ? null : _onVerticalDragUpdate,
              onVerticalDragEnd: _locked ? null : _onVerticalDragEnd,
              child: Container(
                color: Colors.black,
                width: double.infinity,
                height: double.infinity,
                child: RepaintBoundary(
                  key: _videoKey,
                  child: renderedVideo,
                ),
              ),
            ),
          ),
          if (_nightMode)
            Positioned.fill(
              child: IgnorePointer(
                child: Container(color: const Color(0x28FF8F00)),
              ),
            ),
          if (_abPointA != null)
            Positioned(
              left: 16,
              top: topPad + 56,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.72),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: const Color(0xFF818CF8).withValues(alpha: 0.65)),
                ),
                child: Text(
                  'A ${_fmt(_abPointA!)}  ->  ${_abPointB != null ? 'B ${_fmt(_abPointB!)}' : 'B ...'}',
                  style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w600),
                ),
              ),
            ),
          if (_showAspectBanner)
            Center(
              child: IgnorePointer(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.78),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: const Color(0xFF818CF8).withValues(alpha: 0.6)),
                  ),
                  child: Text(
                    _aspectBannerLabel,
                    style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w700),
                  ),
                ),
              ),
            ),
          // Double-tap seek preview
          if (_showSeekPreview)
            Positioned(
              left: _doubleTapSide == 'left' ? 0 : null,
              right: _doubleTapSide == 'right' ? 0 : null,
              top: 0,
              bottom: 0,
              child: Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(24)),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(_doubleTapSide == 'left' ? Icons.replay_10 : Icons.forward_10, color: Colors.white, size: 20),
                      const SizedBox(width: 6),
                      Text('${_seekPreviewDelta > 0 ? '+' : ''}${_seekPreviewDelta}s',
                          style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w600)),
                    ],
                  ),
                ),
              ),
            ),
          ValueListenableBuilder<double?>(
            valueListenable: _volumeOverlayNotifier,
            builder: (_, vol, __) => vol == null
                ? const SizedBox.shrink()
                : Positioned(
                    right: 20,
                    top: MediaQuery.of(context).size.height * 0.25,
                    child: _buildVolumeOverlay(vol),
                  ),
          ),
          ValueListenableBuilder<double?>(
            valueListenable: _brightnessOverlayNotifier,
            builder: (_, bright, __) => bright == null
                ? const SizedBox.shrink()
                : Positioned(
                    left: 20,
                    top: MediaQuery.of(context).size.height * 0.25,
                    child: _buildBrightnessOverlay(bright),
                  ),
          ),
          if (_showResumeBanner)
            Positioned(
              left: 20,
              right: 20,
              bottom: bottomPad + (_showControls && !_locked ? 168 : 24),
              child: Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  decoration: BoxDecoration(
                    color: const Color(0xFF141826).withValues(alpha: 0.92),
                    borderRadius: BorderRadius.circular(24),
                    border: Border.all(color: const Color(0xFF818CF8).withValues(alpha: 0.5)),
                    boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 12)],
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.history_rounded, color: Color(0xFF818CF8), size: 17),
                      const SizedBox(width: 7),
                      Text(
                        'Resumed from $_resumeTimeLabel',
                        style: const TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w500),
                      ),
                      const SizedBox(width: 10),
                      TextButton(
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          backgroundColor: const Color(0xFF818CF8).withValues(alpha: 0.2),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                        ),
                        onPressed: () {
                          _resumeBannerTimer?.cancel();
                          _controller?.seekTo(Duration.zero);
                          final p = _currentFile();
                          if (p != null) _resumeService.clearResume(p);
                          setState(() => _showResumeBanner = false);
                        },
                        child: const Text('Start Over', style: TextStyle(color: Color(0xFFA5B4FC), fontSize: 12, fontWeight: FontWeight.w700)),
                      ),
                      const SizedBox(width: 4),
                      InkWell(
                        onTap: () {
                          _resumeBannerTimer?.cancel();
                          setState(() => _showResumeBanner = false);
                        },
                        child: const Padding(
                          padding: EdgeInsets.all(2),
                          child: Icon(Icons.close_rounded, color: Colors.white54, size: 16),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ValueListenableBuilder<String>(
            valueListenable: _activeSubtitleNotifier,
            builder: (_, activeText, __) {
              if (!_subtitleOn || activeText.isEmpty) {
                return const SizedBox.shrink();
              }
              return Positioned(
                left: 24,
                right: 24,
                bottom: (_showControls && !_locked) ? bottomPad + 168 : bottomPad + 28,
                child: IgnorePointer(
                  child: _buildStyledSubtitle(activeText),
                ),
              );
            },
          ),
          if (!_inPiPMode && _showControls && !_locked) ...[
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: Container(
                padding: EdgeInsets.only(top: topPad + 4, left: 6, right: 8, bottom: 14),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Colors.black.withValues(alpha: 0.84), Colors.transparent],
                  ),
                ),
                child: _buildTopBar(curTitle, isLandscape, hasMulti),
              ),
            ),
            Positioned(
              bottom: 0,
              left: 0,
              right: 0,
              child: ValueListenableBuilder<VideoPlayerValue>(
                valueListenable: _controller!,
                builder: (_, val, __) => Container(
                  padding: EdgeInsets.only(bottom: bottomPad + 8, top: 18),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Colors.transparent, Colors.black.withValues(alpha: 0.88)],
                    ),
                  ),
                  child: _buildBottomControls(val.position, val.duration, hasMulti, isLandscape),
                ),
              ),
            ),
          ],
          if (!_inPiPMode &&
              !_locked &&
              _seriesIntroSkipMs != null &&
              _controller != null)
            ValueListenableBuilder<VideoPlayerValue>(
              valueListenable: _controller!,
              builder: (_, val, __) {
                final targetMs = _seriesIntroSkipMs!;
                final posMs = val.position.inMilliseconds;
                if (posMs < 1000 || posMs >= targetMs - 1000) {
                  return const SizedBox.shrink();
                }
                return Positioned(
                  left: 16,
                  bottom: (_showControls && !_locked) ? bottomPad + 146 : bottomPad + 24,
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xEE1E293B),
                      foregroundColor: Colors.white,
                      side: BorderSide(
                        color: const Color(0xFF38BDF8).withValues(alpha: 0.75),
                      ),
                    ),
                    icon: const Icon(Icons.fast_forward_rounded, size: 18),
                    label: const Text('Skip Intro'),
                    onPressed: () {
                      _controller?.seekTo(Duration(milliseconds: targetMs));
                      _toast('Skipped intro');
                    },
                  ),
                );
              },
            ),
          if (!_inPiPMode && _pendingNextIndex != null && _nextEpCountdown > 0)
            Positioned(
              right: 16,
              bottom: (_showControls && !_locked) ? bottomPad + 146 : bottomPad + 24,
              child: Container(
                constraints: const BoxConstraints(maxWidth: 270),
                padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
                decoration: BoxDecoration(
                  color: const Color(0xEE141826),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: const Color(0xFF818CF8).withValues(alpha: 0.65)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'Up Next in ${_nextEpCountdown}s',
                      style: const TextStyle(
                        color: Color(0xFF38BDF8),
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      _pendingNextTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        TextButton(
                          onPressed: () => _cancelNextEpisodeCountdown(),
                          style: TextButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            foregroundColor: Colors.white70,
                          ),
                          child: const Text('Cancel'),
                        ),
                        const SizedBox(width: 6),
                        FilledButton(
                          onPressed: () {
                            final idx = _pendingNextIndex;
                            _cancelNextEpisodeCountdown();
                            if (idx != null) _switchVideo(idx);
                          },
                          style: FilledButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            backgroundColor: const Color(0xFF6366F1),
                          ),
                          child: const Text('Play Now'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          if (!_inPiPMode && _locked)
            Positioned(
              left: 20,
              bottom: bottomPad + 28,
              child: GestureDetector(
                onTap: () => setState(() => _locked = false),
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.72),
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.white24),
                  ),
                  child: const Icon(Icons.lock_rounded, color: Colors.white, size: 22),
                ),
              ),
            ),
        ],
      ),
    ),
    );
  }

  Widget _buildTopBar(String title, bool isLandscape, bool hasMulti) {
    final resH = _controller?.value.size.height.round() ?? 0;
    final speed = _controller?.value.playbackSpeed ?? 1.0;
    return Row(
      children: [
        IconButton(
          icon: const Icon(Icons.arrow_back_rounded, color: Colors.white, size: 22),
          tooltip: MaterialLocalizations.of(context).backButtonTooltip,
          onPressed: () => (widget.onClose ?? () => Navigator.pop(context))(),
        ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                title,
                style: const TextStyle(color: Colors.white, fontSize: 14.5, fontWeight: FontWeight.w700),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              if (resH > 0 || (speed - 1.0).abs() > 0.01)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Row(
                    children: [
                      if (resH > 0)
                        _playerMiniBadge('${resH}p'),
                      if ((speed - 1.0).abs() > 0.01) ...[
                        const SizedBox(width: 6),
                        _playerMiniBadge('${speed.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '')}x', color: const Color(0xFF38BDF8)),
                      ],
                    ],
                  ),
                ),
            ],
          ),
        ),
        if (widget.onDownload != null)
          IconButton(icon: const Icon(Icons.download_rounded, color: Colors.white, size: 20), onPressed: widget.onDownload),
        if (hasMulti)
          IconButton(
            icon: const Icon(Icons.playlist_play_rounded, color: Colors.white, size: 22),
            tooltip: 'Playlist (${widget.playlist!.length})',
            onPressed: _showPlaylistSheet,
          ),
        IconButton(
          icon: Icon(_isMuted ? Icons.volume_off_rounded : Icons.volume_up_rounded, color: Colors.white, size: 20),
          tooltip: _isMuted ? 'Unmute' : 'Mute',
          onPressed: _toastMute,
        ),
        if (widget.attachmentUri == null && Platform.isAndroid)
          IconButton(
            icon: const Icon(Icons.picture_in_picture_alt_rounded, color: Colors.white, size: 20),
            tooltip: 'Picture-in-Picture',
            onPressed: _enterPictureInPicture,
          ),
        IconButton(
          icon: const Icon(Icons.screen_rotation_rounded, color: Colors.white, size: 20),
          tooltip: 'Rotate',
          onPressed: () {
            final cur = MediaQuery.of(context).orientation;
            if (cur == Orientation.portrait) {
              SystemChrome.setPreferredOrientations([DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]);
            } else {
              SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
            }
          },
        ),
        IconButton(
          icon: const Icon(Icons.more_vert_rounded, color: Colors.white, size: 21),
          tooltip: 'Player Actions',
          onPressed: _showPlayerMoreSheet,
        ),
      ],
    );
  }

  Widget _playerMiniBadge(String label, {Color color = const Color(0xFF818CF8)}) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.22),
      borderRadius: BorderRadius.circular(6),
      border: Border.all(color: color.withValues(alpha: 0.6), width: 0.8),
    ),
    child: Text(label, style: TextStyle(color: color, fontSize: 10, fontWeight: FontWeight.w700)),
  );

  Widget _buildBottomControls(Duration pos, Duration dur, bool hasMulti, bool isLandscape) {
    final dimLabel = _modeLabels[_modes.indexOf(_dimensionMode)];
    final speed = _controller?.value.playbackSpeed ?? 1.0;
    final rem = dur > pos ? dur - pos : Duration.zero;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (dur > Duration.zero)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Row(
              children: [
                Text(
                  _fmt(_isScrubbing ? Duration(milliseconds: _scrubMs.round()) : pos),
                  style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w600, fontFeatures: [FontFeature.tabularFigures()]),
                ),
                Expanded(
                  child: SliderTheme(
                    data: const SliderThemeData(
                      trackHeight: 3.5,
                      thumbShape: RoundSliderThumbShape(enabledThumbRadius: 7),
                      overlayShape: RoundSliderOverlayShape(overlayRadius: 14),
                      activeTrackColor: Color(0xFF818CF8),
                      inactiveTrackColor: Colors.white24,
                      thumbColor: Colors.white,
                    ),
                    child: Slider(
                      value: (_isScrubbing ? _scrubMs : pos.inMilliseconds.toDouble())
                          .clamp(0.0, dur.inMilliseconds.toDouble().clamp(1.0, double.infinity)),
                      max: dur.inMilliseconds.toDouble().clamp(1.0, double.infinity),
                      onChangeStart: (v) {
                        _hideTimer?.cancel();
                        _cancelNextEpisodeCountdown();
                        setState(() {
                          _isScrubbing = true;
                          _scrubMs = v;
                        });
                      },
                      onChanged: (v) => setState(() => _scrubMs = v),
                      onChangeEnd: (v) {
                        _controller?.seekTo(Duration(milliseconds: v.round()));
                        setState(() => _isScrubbing = false);
                        _startAutoHide();
                      },
                    ),
                  ),
                ),
                GestureDetector(
                  onTap: () => setState(() => _showRemainingTime = !_showRemainingTime),
                  child: Text(
                    _showRemainingTime ? '-${_fmt(rem)}' : _fmt(dur),
                    style: const TextStyle(color: Colors.white70, fontSize: 11, fontFeatures: [FontFeature.tabularFigures()]),
                  ),
                ),
              ],
            ),
          ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: LayoutBuilder(
            builder: (_, box) {
              final narrowPortrait = !isLandscape && box.maxWidth < 390;
              final gap = narrowPortrait ? 2.0 : 8.0;
              final playSize = narrowPortrait ? 46.0 : 52.0;
              final sideConstraints = narrowPortrait
                  ? const BoxConstraints(minWidth: 34, minHeight: 34)
                  : const BoxConstraints(minWidth: 40, minHeight: 40);
              return Row(
                children: [
                  IconButton(
                    icon: const Icon(Icons.lock_open_rounded, color: Colors.white70, size: 20),
                    constraints: sideConstraints,
                    padding: EdgeInsets.zero,
                    tooltip: 'Lock Controls',
                    onPressed: () => setState(() => _locked = true),
                  ),
                  const Spacer(),
                  if (hasMulti)
                    IconButton(
                      icon: Icon(Icons.skip_previous_rounded, color: Colors.white, size: narrowPortrait ? 24 : 28),
                      constraints: sideConstraints,
                      padding: EdgeInsets.zero,
                      onPressed: _currentIndex > 0 ? () => _switchVideo(_currentIndex - 1) : null,
                    ),
                  IconButton(
                    icon: Icon(Icons.replay_10_rounded, color: Colors.white, size: narrowPortrait ? 22 : 25),
                    constraints: sideConstraints,
                    padding: EdgeInsets.zero,
                    tooltip: '-${_skipSeconds}s',
                    onPressed: () => _controller!.seekTo(Duration(seconds: (pos.inSeconds - _skipSeconds).clamp(0, 999999))),
                  ),
                  SizedBox(width: gap),
                  Container(
                    width: playSize,
                    height: playSize,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: const LinearGradient(colors: [Color(0xFF818CF8), Color(0xFF6366F1)]),
                      boxShadow: [BoxShadow(color: const Color(0xFF818CF8).withValues(alpha: 0.4), blurRadius: 14)],
                    ),
                    child: IconButton(
                      padding: EdgeInsets.zero,
                      icon: Icon(_isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded, color: Colors.white, size: narrowPortrait ? 28 : 32),
                      onPressed: _togglePlay,
                    ),
                  ),
                  SizedBox(width: gap),
                  IconButton(
                    icon: Icon(Icons.forward_10_rounded, color: Colors.white, size: narrowPortrait ? 22 : 25),
                    constraints: sideConstraints,
                    padding: EdgeInsets.zero,
                    tooltip: '+${_skipSeconds}s',
                    onPressed: () => _controller!.seekTo(Duration(seconds: pos.inSeconds + _skipSeconds)),
                  ),
                  if (hasMulti)
                    IconButton(
                      icon: Icon(Icons.skip_next_rounded, color: Colors.white, size: narrowPortrait ? 24 : 28),
                      constraints: sideConstraints,
                      padding: EdgeInsets.zero,
                      onPressed: _currentIndex < widget.playlist!.length - 1 ? () => _switchVideo(_currentIndex + 1) : null,
                    ),
                  const Spacer(),
                  IconButton(
                    icon: const Icon(Icons.screenshot_monitor_rounded, color: Colors.white70, size: 20),
                    constraints: sideConstraints,
                    padding: EdgeInsets.zero,
                    tooltip: 'Capture Frame',
                    onPressed: _toastCapture,
                  ),
                ],
              );
            },
          ),
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _controlPill(Icons.aspect_ratio_rounded, dimLabel, true, _cycleDim),
              const SizedBox(width: 8),
              _controlPill(Icons.speed_rounded, '${speed.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '')}x', (speed - 1.0).abs() > 0.01, _speedSheet),
              const SizedBox(width: 8),
              _controlPill(Icons.subtitles_rounded, 'Subtitles', _subtitleOn, _showSubtitlePanel),
              const SizedBox(width: 8),
              _controlPill(Icons.tune_rounded, 'Settings', false, _showVideoSettings),
            ],
          ),
        ),
      ],
    );
  }

  Widget _controlPill(IconData icon, String label, bool active, VoidCallback onTap) {
    return InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
        decoration: BoxDecoration(
          color: active ? const Color(0xFF818CF8).withValues(alpha: 0.22) : Colors.white.withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: active ? const Color(0xFF818CF8).withValues(alpha: 0.7) : Colors.white12),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: active ? const Color(0xFFA5B4FC) : Colors.white70, size: 15),
            const SizedBox(width: 5),
            Text(label, style: TextStyle(color: active ? Colors.white : Colors.white70, fontSize: 11.5, fontWeight: FontWeight.w600)),
          ],
        ),
      ),
    );
  }

  void _showPlayerMoreSheet() {
    final hasAb =
        _abPointA != null && _abPointB != null && _abPointB! > _abPointA!;
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF141826),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (widget.attachmentUri == null && Platform.isAndroid)
              ListTile(
                leading: const Icon(Icons.picture_in_picture_alt_rounded, color: Color(0xFF38BDF8)),
                title: const Text('Picture-in-Picture', style: TextStyle(color: Colors.white)),
                onTap: () { Navigator.pop(ctx); _enterPictureInPicture(); },
              ),
            if (widget.attachmentUri == null && _currentFile() != null)
              ListTile(
                leading: const Icon(Icons.headphones_rounded, color: Color(0xFF10B981)),
                title: const Text('Play as Audio (Background)', style: TextStyle(color: Colors.white)),
                subtitle: const Text(
                  'Keep listening screen-off in Mini-Player',
                  style: TextStyle(color: Colors.white54, fontSize: 11.5),
                ),
                onTap: () { Navigator.pop(ctx); _playCurrentAsAudio(); },
              ),
            if (widget.attachmentUri == null && _currentFile() != null)
              ListTile(
                leading: const Icon(Icons.music_note_rounded, color: Color(0xFFF59E0B)),
                title: Text(
                  hasAb ? 'Save A-B Audio Clip (.m4a)' : 'Extract Audio (.m4a)',
                  style: const TextStyle(color: Colors.white),
                ),
                subtitle: Text(
                  hasAb
                      ? 'Lossless clip ${_fmt(_abPointA!)} → ${_fmt(_abPointB!)}'
                      : 'Lossless local .m4a without altering video',
                  style: const TextStyle(color: Colors.white54, fontSize: 11.5),
                ),
                onTap: () { Navigator.pop(ctx); _extractAudioFromCurrent(useAbRange: hasAb); },
              ),
            if (widget.attachmentUri == null &&
                _currentFile() != null &&
                _resumeService.seriesKeyForVideo(_currentFile()!) != null) ...[
              ListTile(
                leading: const Icon(Icons.fast_forward_rounded, color: Color(0xFF38BDF8)),
                title: const Text('Mark Intro End Here', style: TextStyle(color: Colors.white)),
                subtitle: Text(
                  _seriesIntroSkipMs != null
                      ? 'Current intro skip: ${_fmt(Duration(milliseconds: _seriesIntroSkipMs!))}'
                      : 'Show a Skip Intro pill at this timestamp across this series',
                  style: const TextStyle(color: Colors.white54, fontSize: 11.5),
                ),
                onTap: () {
                  Navigator.pop(ctx);
                  final path = _currentFile();
                  final pos = _controller?.value.position ?? Duration.zero;
                  if (path == null || pos.inMilliseconds < 5000 || pos.inMilliseconds > 600000) {
                    _toast('Seek between 0:05 and 10:00 to mark intro end');
                    return;
                  }
                  unawaited(_resumeService.setIntroSkipMsForVideo(path, pos.inMilliseconds));
                  setState(() => _seriesIntroSkipMs = pos.inMilliseconds);
                  _toast('Saved intro skip at ${_fmt(pos)} for this series');
                },
              ),
              if (_seriesIntroSkipMs != null)
                ListTile(
                  leading: const Icon(Icons.clear_rounded, color: Colors.white70),
                  title: const Text('Clear Intro Skip Marker', style: TextStyle(color: Colors.white)),
                  onTap: () {
                    Navigator.pop(ctx);
                    final path = _currentFile();
                    if (path != null) {
                      unawaited(_resumeService.setIntroSkipMsForVideo(path, 0));
                    }
                    setState(() => _seriesIntroSkipMs = null);
                    _toast('Cleared intro skip marker');
                  },
                ),
            ],
            ListTile(
              leading: const Icon(Icons.info_outline_rounded, color: Color(0xFF38BDF8)),
              title: const Text('Video Information', style: TextStyle(color: Colors.white)),
              onTap: () { Navigator.pop(ctx); _showVideoInfo(); },
            ),
            ListTile(
              leading: const Icon(Icons.share_rounded, color: Colors.white70),
              title: const Text('Share Video', style: TextStyle(color: Colors.white)),
              onTap: () { Navigator.pop(ctx); _shareCurrentVideo(); },
            ),
            ListTile(
              leading: const Icon(Icons.graphic_eq_rounded, color: Colors.white70),
              title: const Text('Audio & Sound Controls', style: TextStyle(color: Colors.white)),
              onTap: () { Navigator.pop(ctx); _showAudioSoundSheet(); },
            ),
            ListTile(
              leading: const Icon(Icons.settings_rounded, color: Color(0xFF818CF8)),
              title: const Text('All Player Settings & Equalizer', style: TextStyle(color: Colors.white)),
              onTap: () { Navigator.pop(ctx); _showVideoSettings(); },
            ),
          ],
        ),
      ),
    );
  }

  // ─── Mute toggle ────────────────────────────────────────────────────────
  bool _isMuted = false;
  double _volumeBeforeMute = 1.0;

  Future<void> _shareCurrentVideo() async {
    final path = _currentFile();
    if (path == null || path.isEmpty) {
      _toast('No video selected');
      return;
    }
    try {
      if (widget.attachmentUri == null && File(path).existsSync()) {
        await Share.shareXFiles([XFile(path)], text: _currentTitle());
      } else {
        await Share.share('${_currentTitle()}\n$path');
      }
    } catch (_) {
      _toast('Unable to share video on this device');
    }
  }

  Future<void> _toastCapture() async {
    if (_controller == null || !_controller!.value.isInitialized) return;
    try {
      final boundary = _videoKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
      if (boundary == null) { _toast('Capture failed'); return; }
      final image = await boundary.toImage(pixelRatio: 1.0);
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      if (byteData == null) { _toast('Capture failed'); return; }
      final bytes = byteData.buffer.asUint8List();
      final dir = await SessionPaths.downloadsSubDir('Makaw');
      final ts = DateTime.now().millisecondsSinceEpoch;
      final file = File('$dir/screenshot_$ts.png');
      await file.writeAsBytes(bytes);
      image.dispose();
      if (mounted) {
        _toast('Screenshot saved: ${file.path.split('/').last}');
        Share.shareXFiles([XFile(file.path)], text: 'Screenshot from Makaw');
      }
    } catch (e) {
      _toast('Capture error: $e');
    }
  }

  Future<void> _toastMute() async {
    if (_controller == null) return;
    try {
      if (_isMuted) {
        _isMuted = false;
        final vol = (_volumeBeforeMute * _maxVolume).round();
        _videoChannel.invokeMethod('setVolume', {'volume': vol});
      } else {
        _isMuted = true;
        _volumeBeforeMute = _volume;
        _videoChannel.invokeMethod('setVolume', {'volume': 0});
      }
      _toast(_isMuted ? 'Muted' : 'Unmuted');
    } catch (_) {
      _toast('Volume control not available');
    }
  }

  Future<void> _showAudioSoundSheet() async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF141826),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Audio & Sound Controls',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    IconButton(
                      icon: Icon(
                        _isMuted ? Icons.volume_off_rounded : Icons.volume_up_rounded,
                        color: const Color(0xFF38BDF8),
                      ),
                      onPressed: () {
                        unawaited(_toastMute());
                        setSheet(() {});
                      },
                    ),
                    Expanded(
                      child: Slider(
                        value: (_isMuted ? 0.0 : _volume).clamp(0.0, 1.0),
                        activeColor: const Color(0xFF818CF8),
                        onChanged: (v) {
                          setState(() {
                            _isMuted = v <= 0.01;
                            _volume = v;
                          });
                          final vol = (_volume * _maxVolume).round();
                          _videoChannel.invokeMethod('setVolume', {'volume': vol});
                          setSheet(() {});
                        },
                      ),
                    ),
                  ],
                ),
                if (widget.attachmentUri == null && _currentFile() != null) ...[
                  ListTile(
                    dense: true,
                    leading: const Icon(Icons.headphones_rounded, color: Color(0xFF10B981)),
                    title: const Text('Play as Audio (Background)',
                        style: TextStyle(color: Colors.white)),
                    onTap: () {
                      Navigator.pop(ctx);
                      _playCurrentAsAudio();
                    },
                  ),
                  ListTile(
                    dense: true,
                    leading: const Icon(Icons.music_note_rounded, color: Color(0xFFF59E0B)),
                    title: const Text('Extract Lossless Audio (.m4a)',
                        style: TextStyle(color: Colors.white)),
                    onTap: () {
                      Navigator.pop(ctx);
                      _extractAudioFromCurrent();
                    },
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _showPlaylistSheet() {
    final list = widget.playlist;
    if (list == null || list.isEmpty) {
      _toast('No playlist loaded');
      return;
    }
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF141826),
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.55,
        maxChildSize: 0.85,
        minChildSize: 0.35,
        builder: (_, sc) => Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
              child: Row(
                children: [
                  const Icon(Icons.playlist_play_rounded, color: Color(0xFF818CF8)),
                  const SizedBox(width: 8),
                  Text('Up Next (${list.length})', style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w700)),
                ],
              ),
            ),
            const Divider(color: Color(0xFF283148), height: 1),
            Expanded(
              child: ListView.builder(
                controller: sc,
                itemCount: list.length,
                itemBuilder: (_, idx) {
                  final p = list[idx];
                  final name = p.split('\\').last.split('/').last;
                  final active = idx == _currentIndex;
                  return ListTile(
                    dense: true,
                    leading: Icon(active ? Icons.play_circle_filled_rounded : Icons.movie_outlined, color: active ? const Color(0xFF818CF8) : Colors.white54),
                    title: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: active ? const Color(0xFFA5B4FC) : Colors.white, fontWeight: active ? FontWeight.w700 : FontWeight.w400)),
                    onTap: () {
                      Navigator.pop(ctx);
                      _switchVideo(idx);
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showVideoInfo() {
    final path = _currentFile() ?? '';
    final name = path.split('\\').last.split('/').last;
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1A1A2E),
        title: Text(widget.attachmentUri != null ? widget.title : name, style: const TextStyle(color: Colors.white, fontSize: 15)),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (widget.attachmentUri == null) Text('Path: $path', style: const TextStyle(color: Colors.white70, fontSize: 12)),
          if (_controller != null && _controller!.value.isInitialized) ...[
            const SizedBox(height: 4),
            Text('Resolution: ${_controller!.value.size.width}x${_controller!.value.size.height}', style: const TextStyle(color: Colors.white70, fontSize: 12)),
            Text('Duration: ${_fmt(_controller!.value.duration)}', style: const TextStyle(color: Colors.white70, fontSize: 12)),
          ],
        ]),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close', style: TextStyle(color: Color(0xFF818CF8))))],
      ),
    );
  }

  void _restoreSeriesPreferences() {
    if (widget.attachmentUri != null) {
      _seriesIntroSkipMs = null;
      return;
    }
    final path = _currentFile();
    if (path == null || path.isEmpty) {
      _seriesIntroSkipMs = null;
      return;
    }
    final savedSpeed = _resumeService.preferredSpeedForVideo(path);
    if (savedSpeed != null && (savedSpeed - 1.0).abs() >= 0.01) {
      _controller?.setPlaybackSpeed(savedSpeed);
    }
    final savedIntro = _resumeService.introSkipMsForVideo(path);
    final savedSubPref = _resumeService.preferredSubtitlesForVideo(path);
    if (mounted) {
      setState(() {
        _seriesIntroSkipMs = savedIntro;
        if (savedSubPref != null) _subtitleOn = savedSubPref;
      });
    } else {
      _seriesIntroSkipMs = savedIntro;
      if (savedSubPref != null) _subtitleOn = savedSubPref;
    }
  }

  void _applyPlaybackSpeed(double speed) {
    final clamped = speed.clamp(0.25, 4.0).toDouble();
    _controller?.setPlaybackSpeed(clamped);
    if (widget.attachmentUri == null) {
      final path = _currentFile();
      if (path != null && path.isNotEmpty) {
        unawaited(_resumeService.setPreferredSpeedForVideo(path, clamped));
      }
    }
  }

  void _speedSheet() {
    final cur = _controller!.value.playbackSpeed;
    final presets = [0.25, 0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0, 2.5, 3.0, 3.5, 4.0];
    const accent = Color(0xFF818CF8);
    const card = Color(0xFF1A1A2E);
    showModalBottomSheet(
      context: context, backgroundColor: card, isScrollControlled: true,
      builder: (ctx) {
        double val = cur;
        return StatefulBuilder(
          builder: (ctx, setDlg) => DraggableScrollableSheet(
            expand: false,
            initialChildSize: 0.55, maxChildSize: 0.75, minChildSize: 0.3,
            builder: (_, sc) => ListView(
              controller: sc,
              padding: const EdgeInsets.all(16),
              children: [
                const Text('Playback Speed', style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold)),
                const SizedBox(height: 20),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    IconButton(
                      icon: const Icon(Icons.remove_circle_outline, color: Colors.white70, size: 28),
                      onPressed: () {
                        val = (val - 0.25).clamp(0.25, 4.0);
                        _applyPlaybackSpeed(val);
                        setDlg(() {});
                      },
                    ),
                    const SizedBox(width: 12),
                    GestureDetector(
                      onTap: () {
                        final ctrl = TextEditingController(text: val.toStringAsFixed(2));
                        showDialog(
                          context: ctx,
                          builder: (dCtx) => AlertDialog(
                            backgroundColor: card,
                            title: const Text('Enter speed', style: TextStyle(color: Colors.white, fontSize: 15)),
                            content: TextField(
                              controller: ctrl, autofocus: true, keyboardType: TextInputType.numberWithOptions(decimal: true),
                              style: const TextStyle(color: Colors.white, fontSize: 14),
                              decoration: const InputDecoration(hintText: 'e.g. 1.5', hintStyle: TextStyle(color: Color(0xFF666680)), border: OutlineInputBorder()),
                            ),
                            actions: [
                              TextButton(onPressed: () => Navigator.pop(dCtx), child: const Text('Cancel', style: TextStyle(color: Colors.white70))),
                              TextButton(
                                onPressed: () {
                                  final v = double.tryParse(ctrl.text.trim());
                                  if (v != null && v >= 0.25 && v <= 4.0) {
                                    val = v;
                                    _applyPlaybackSpeed(val);
                                    setDlg(() {});
                                  }
                                  Navigator.pop(dCtx);
                                },
                                child: const Text('Set', style: TextStyle(color: accent)),
                              ),
                            ],
                          ),
                        );
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 12),
                        decoration: BoxDecoration(color: accent, borderRadius: BorderRadius.circular(12)),
                        child: Text('${val.toStringAsFixed(2)}x'.replaceAll(RegExp(r'0*$'), '').replaceAll(RegExp(r'\.$'), ''), style: const TextStyle(color: Colors.black, fontSize: 28, fontWeight: FontWeight.bold)),
                      ),
                    ),
                    const SizedBox(width: 12),
                    IconButton(
                      icon: const Icon(Icons.add_circle_outline, color: Colors.white70, size: 28),
                      onPressed: () {
                        val = (val + 0.25).clamp(0.25, 4.0);
                        _applyPlaybackSpeed(val);
                        setDlg(() {});
                      },
                    ),
                    const SizedBox(width: 8),
                    IconButton(
                      icon: const Icon(Icons.edit, color: Colors.white54, size: 22),
                      onPressed: () {
                        final ctrl = TextEditingController(text: val.toStringAsFixed(2));
                        showDialog(
                          context: ctx,
                          builder: (dCtx) => AlertDialog(
                            backgroundColor: card,
                            title: const Text('Enter speed', style: TextStyle(color: Colors.white, fontSize: 15)),
                            content: TextField(
                              controller: ctrl, autofocus: true, keyboardType: TextInputType.numberWithOptions(decimal: true),
                              style: const TextStyle(color: Colors.white, fontSize: 14),
                              decoration: const InputDecoration(hintText: 'e.g. 1.5', hintStyle: TextStyle(color: Color(0xFF666680)), border: OutlineInputBorder()),
                            ),
                            actions: [
                              TextButton(onPressed: () => Navigator.pop(dCtx), child: const Text('Cancel', style: TextStyle(color: Colors.white70))),
                              TextButton(
                                onPressed: () {
                                  final v = double.tryParse(ctrl.text.trim());
                                  if (v != null && v >= 0.25 && v <= 4.0) {
                                    val = v;
                                    _applyPlaybackSpeed(val);
                                    setDlg(() {});
                                  }
                                  Navigator.pop(dCtx);
                                },
                                child: const Text('Set', style: TextStyle(color: accent)),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                SliderTheme(
                  data: const SliderThemeData(trackHeight: 3, thumbShape: RoundSliderThumbShape(enabledThumbRadius: 6), activeTrackColor: accent, inactiveTrackColor: Colors.white24, thumbColor: accent, overlayColor: Color(0x29818CF8)),
                  child: Slider(
                    value: val.toDouble(), min: 0.25, max: 4.0, divisions: 60,
                    label: '${val.toStringAsFixed(2)}x',
                    onChanged: (v) {
                      val = v;
                      _applyPlaybackSpeed(val);
                      setDlg(() {});
                    },
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: const [
                      Text('0.25x', style: TextStyle(color: Color(0xFF666680), fontSize: 10)),
                      Text('4x', style: TextStyle(color: Color(0xFF666680), fontSize: 10)),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 8, runSpacing: 8,
                  alignment: WrapAlignment.center,
                  children: presets.map((s) {
                    final active = (val - s).abs() < 0.01;
                    return GestureDetector(
                      onTap: () {
                        val = s;
                        _applyPlaybackSpeed(s);
                        setDlg(() {});
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                        decoration: BoxDecoration(
                          color: active ? accent : card,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: active ? accent : const Color(0xFF2D3748)),
                        ),
                        child: Text(
                          s == 1.0 ? '${s}x\n(normal)' : '${s}x',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: active ? Colors.black : Colors.white, fontSize: 13, fontWeight: active ? FontWeight.bold : FontWeight.normal),
                        ),
                      ),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 16),
              ],
            ),
          ),
        );
      },
    );
  }

  // ─── Subtitles ─────────────────────────────────────────────────────────────
  void _syncSubtitleTimer() {
    _subtitleTimer?.cancel();
    _subtitleTimer = null;
    if (_isPlaying && _subtitleOn && _subtitles.isNotEmpty) {
      _subtitleTimer = Timer.periodic(const Duration(milliseconds: 120), (_) {
        _refreshActiveSubtitle();
      });
    }
  }

  void _refreshActiveSubtitle() {
    final next = _activeSubtitle;
    if (_activeSubtitleNotifier.value != next) {
      _activeSubtitleNotifier.value = next;
    }
  }

  void _activateSubtitles(
    List<_SubtitleEntry> parsed,
    String subPath, {
    bool showNotice = false,
    bool forceEnable = false,
  }) {
    _subtitles = parsed;
    _subtitleIndex = SubtitleCueIndex.fromLines(parsed);
    _subtitlePath = subPath;
    _subtitleFileLabel = subPath.split('\\').last.split('/').last;
    final curPath = _currentFile();
    final savedSubPref = (widget.attachmentUri == null && curPath != null)
        ? _resumeService.preferredSubtitlesForVideo(curPath)
        : null;
    _subtitleOn = forceEnable ? true : (savedSubPref ?? true);
    _refreshActiveSubtitle();
    _syncSubtitleTimer();
    if (mounted) setState(() {});
    _persistSubtitles();
    if (showNotice && mounted) {
      MakawToast.success(context, 'Loaded $_subtitleFileLabel (${parsed.length} lines)', title: 'Subtitles Active');
    }
  }

  Future<void> _loadSubtitlesForFile() async {
    final gen = ++_subtitleLoadGeneration;
    _subtitles = [];
    _subtitleIndex = const SubtitleCueIndex.empty();
    _activeSubtitleNotifier.value = '';
    _subtitlePath = '';
    _subtitleFileLabel = '';
    _subtitleOffset = Duration.zero;
    _subtitleTimer?.cancel();
    _subtitleTimer = null;
    final path = _currentFile();
    if (path == null) return;
    final base = path.replaceAll(RegExp(r'\.[^.]+$'), '');

    // 1. Async sidecar discovery + parsing off the UI sync thread.
    final localMatch = await SubtitleCueIndex.loadSidecarAsync(path);
    if (!mounted || gen != _subtitleLoadGeneration) return;
    if (localMatch != null) {
      _activateSubtitles(localMatch.lines, localMatch.path);
      return;
    }

    // 2. Fallback to persisted cues in SubtitleService (if user previously synced/loaded one)
    try {
      final savedCues = await SubtitleService.cuesForMedia(path);
      if (!mounted || gen != _subtitleLoadGeneration) return;
      if (savedCues.isNotEmpty) {
        final parsed = savedCues
            .map((c) => _SubtitleEntry(
                  Duration(milliseconds: c.startMs),
                  Duration(milliseconds: c.endMs),
                  c.text,
                ))
            .toList()
          ..sort((a, b) => a.start.compareTo(b.start));
        _activateSubtitles(parsed, 'Saved Subtitle (${savedCues.length})');
        return;
      }
    } catch (_) {}

    // 3. Auto-search online if no local subtitle found
    await _autoSearchSubtitle(path, base, gen);
  }

  Future<void> _autoSearchSubtitle(String videoPath, String basePath, int generation) async {
    if (OnlineSubtitleService.isBlockedQuery(videoPath)) return;
    final rawName = videoPath.split('\\').last.split('/').last;
    final query = OnlineSubtitleService.suggestSearchQuery(rawName);
    if (query.isEmpty) return;
    final subService = OnlineSubtitleService();
    try {
      final results = await subService.search(query);
      if (!mounted || generation != _subtitleLoadGeneration || results.isEmpty) return;
      for (final candidate in results.take(3)) {
        final dl = await subService.downloadAndParse(candidate.downloadUrl);
        if (!mounted || generation != _subtitleLoadGeneration) return;
        if (dl.error != null || dl.cues.isEmpty) continue;
        final srtPath = '$basePath.srt';
        try {
          await File(srtPath).writeAsString(dl.rawText);
        } catch (_) {}
        if (!mounted || generation != _subtitleLoadGeneration) return;
        _activateSubtitles(dl.cues, srtPath, showNotice: true);
        return;
      }
    } catch (_) {
    } finally {
      subService.close();
    }
  }

  /// Persist the currently-loaded subtitles into the Subtitles manager so they
  /// appear in the Subtitles hub.
  void _persistSubtitles() {
    if (widget.attachmentUri != null) return;
    final mediaId = widget.filePath ?? widget.url ?? (_subtitlePath.isNotEmpty ? _subtitlePath : null);
    if (mediaId == null || mediaId.isEmpty || _subtitles.isEmpty) return;
    final mediaTitle = widget.title.isNotEmpty
        ? widget.title
        : mediaId.split('\\').last.split('/').last.replaceAll(RegExp(r'\.[^.]+$'), '');
    try {
      final cues = _subtitles.map((s) => SubtitleCue(
            mediaId: mediaId,
            mediaTitle: mediaTitle,
            text: s.text,
            startMs: s.start.inMilliseconds,
            endMs: s.end.inMilliseconds,
            createdAt: DateTime.now(),
            updatedAt: DateTime.now(),
          )).toList();
      SubtitleService.saveCues(mediaId, mediaTitle, cues);
    } catch (_) {}
  }

  String get _activeSubtitle {
    if (!_subtitleOn || _subtitleIndex.isEmpty) return '';
    final rawPos = _controller?.value.position;
    if (rawPos == null) return '';
    return _subtitleIndex.activeTextAt(rawPos, offset: _subtitleOffset);
  }

  void _showSubtitleSyncSheet() {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF141826),
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => SubtitleSyncControlsSheet(
          offset: _subtitleOffset,
          onNudge: (deltaSec) {
            final nextMs = (_subtitleOffset.inMilliseconds + (deltaSec * 1000).round()).clamp(-15000, 15000);
            _subtitleOffset = Duration(milliseconds: nextMs);
            _refreshActiveSubtitle();
            setDlg(() {});
          },
          onReset: () {
            _subtitleOffset = Duration.zero;
            _refreshActiveSubtitle();
            setDlg(() {});
          },
        ),
      ),
    );
  }

  void _setSubtitlesEnabled(bool enabled) {
    setState(() => _subtitleOn = enabled);
    _refreshActiveSubtitle();
    _syncSubtitleTimer();
    if (widget.attachmentUri == null) {
      final path = _currentFile();
      if (path != null && path.isNotEmpty) {
        unawaited(_resumeService.setPreferredSubtitlesForVideo(path, enabled));
      }
    }
  }

  void _showSubtitlePanel() {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF1A1A2E),
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.5,
          maxChildSize: 0.85,
          minChildSize: 0.3,
          builder: (_, sc) => ListView(
            controller: sc,
            children: [
              const SizedBox(height: 8),
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(2)),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 8, 8),
                child: Row(
                  children: [
                    const Text('Subtitles', style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold)),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _subtitlePath.isNotEmpty
                          ? Text(
                              _subtitleFileLabel,
                              textAlign: TextAlign.end,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: Color(0xFF818CF8), fontSize: 11),
                            )
                          : const SizedBox.shrink(),
                    ),
                    IconButton(icon: const Icon(Icons.close, color: Colors.white), onPressed: () => Navigator.pop(ctx)),
                  ],
                ),
              ),
              const Divider(color: Color(0xFF2D3748), height: 1),
              RadioListTile<bool>(
                title: const Text('Disable', style: TextStyle(color: Colors.white, fontSize: 14)),
                subtitle: const Text('Turn off subtitles', style: TextStyle(color: Colors.white54, fontSize: 11)),
                value: false,
                groupValue: _subtitleOn,
                activeColor: const Color(0xFF818CF8),
                onChanged: (v) {
                  _setSubtitlesEnabled(v ?? false);
                  setDlg(() {});
                },
              ),
              if (_subtitlePath.isNotEmpty)
                RadioListTile<bool>(
                  title: Text(_subtitleFileLabel, style: const TextStyle(color: Colors.white, fontSize: 14)),
                  subtitle: const Text('Current subtitle', style: TextStyle(color: Colors.white54, fontSize: 11)),
                  value: true,
                  groupValue: _subtitleOn,
                  activeColor: const Color(0xFF818CF8),
                  onChanged: (v) {
                    _setSubtitlesEnabled(v ?? false);
                    setDlg(() {});
                  },
                ),
              const Divider(color: Color(0xFF2D3748), height: 1),
              ListTile(
                leading: const Icon(Icons.file_open, color: Color(0xFF818CF8)),
                title: const Text('Import Local File', style: TextStyle(color: Colors.white, fontSize: 14)),
                trailing: const Icon(Icons.chevron_right, color: Colors.white38),
                onTap: () { Navigator.pop(ctx); _showImportLocalSubtitle(); },
              ),
              ListTile(
                leading: const Icon(Icons.download, color: Color(0xFF818CF8)),
                title: const Text('Download', style: TextStyle(color: Colors.white, fontSize: 14)),
                trailing: const Icon(Icons.chevron_right, color: Colors.white38),
                onTap: () { Navigator.pop(ctx); _showDownloadPage(); },
              ),
              ListTile(
                leading: const Icon(Icons.palette, color: Color(0xFF818CF8)),
                title: const Text('Customization', style: TextStyle(color: Colors.white, fontSize: 14)),
                trailing: const Icon(Icons.chevron_right, color: Colors.white38),
                onTap: () { Navigator.pop(ctx); _showSubtitleCustomization(); },
              ),
              ListTile(
                leading: const Icon(Icons.sync, color: Color(0xFF818CF8)),
                title: const Text('Synchronization', style: TextStyle(color: Colors.white, fontSize: 14)),
                subtitle: Text(
                  _subtitleOffset == Duration.zero
                      ? 'In sync (0.0s)'
                      : 'Offset: ${(_subtitleOffset.inMilliseconds / 1000).toStringAsFixed(1)}s',
                  style: const TextStyle(color: Colors.white54, fontSize: 11),
                ),
                trailing: const Icon(Icons.chevron_right, color: Colors.white38),
                onTap: () {
                  Navigator.pop(ctx);
                  _showSubtitleSyncSheet();
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showImportLocalSubtitle() {
    final subExts = ['.srt', '.vtt', '.ass', '.ssa', '.sub'];
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF1A1A2E),
      isScrollControlled: true,
      builder: (ctx) {
        final defaultSubPath = PlatformPaths.home().isEmpty
              ? '/storage/emulated/0/Download'
              : '${PlatformPaths.home()}${Platform.pathSeparator}Downloads';
        var currentPath = defaultSubPath;
        return StatefulBuilder(
          builder: (ctx, setDlg) {
            List<FileSystemEntity> entities = [];
            try { entities = Directory(currentPath).listSync(recursive: false, followLinks: false); } catch (_) {}
            final folders = entities.whereType<Directory>().where((d) => !d.path.contains('/.') && !d.path.contains('\\.')).toList()..sort((a, b) => a.path.compareTo(b.path));
            final subFiles = entities.whereType<File>().where((f) => subExts.any((e) => f.path.toLowerCase().endsWith(e))).toList()..sort((a, b) => a.path.compareTo(b.path));
            final segs = currentPath.split(RegExp(r'[/\\]')); final folderName = segs.isNotEmpty ? segs.last : currentPath;
            return DraggableScrollableSheet(
              expand: false,
              initialChildSize: 0.8,
              maxChildSize: 0.95,
              minChildSize: 0.4,
              builder: (_, sc) => ListView(
                controller: sc,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 8, 12, 4),
                    child: Row(
                      children: [
                        IconButton(icon: const Icon(Icons.arrow_back, color: Colors.white), onPressed: () => Navigator.pop(ctx)),
                        const SizedBox(width: 8),
                        const Expanded(
                          child: Text('Import subtitle', style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold), overflow: TextOverflow.ellipsis),
                        ),
                        const SizedBox(width: 8),
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 110),
                          child: Text(folderName, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11)),
                        ),
                      ],
                    ),
                  ),
                  const Divider(color: Color(0xFF2D3748), height: 1),
                  ListTile(
                    leading: const Icon(Icons.arrow_upward, color: Color(0xFF818CF8)),
                    title: const Text('Folder Up', style: TextStyle(color: Colors.white, fontSize: 14)),
                    onTap: () {
                      final parent = Directory(currentPath).parent.path;
                      if (parent != currentPath) { currentPath = parent; setDlg(() {}); }
                    },
                  ),
                  const Divider(color: Color(0xFF2D3748), height: 1),
                  if (folders.isEmpty && subFiles.isEmpty)
                    const Padding(
                      padding: EdgeInsets.all(32),
                      child: Center(child: Text('No subtitle files found', style: TextStyle(color: Color(0xFF666680)))),
                    ),
                  ...folders.map((f) => ListTile(
                    leading: const Icon(Icons.folder, color: Color(0xFF818CF8), size: 22),
                    title: Text(f.path.split(RegExp(r'[/\\]')).last, style: const TextStyle(color: Colors.white, fontSize: 13)),
                    onTap: () { currentPath = f.path; setDlg(() {}); },
                  )),
                  ...subFiles.map((f) {
                    final fName = f.path.split(RegExp(r'[/\\]')).last;
                    return ListTile(
                      leading: const Icon(Icons.subtitles, color: Colors.white54, size: 22),
                      title: Text(fName, style: const TextStyle(color: Colors.white, fontSize: 13)),
                      onTap: () {
                        try {
                          final raw = decodeSubtitleBytes(f.readAsBytesSync());
                          final parsed = parseSubtitleContent(raw, filePath: f.path);
                          if (parsed.isEmpty) {
                            MakawToast.warning(context, 'No timing cues found in $fName');
                            return;
                          }
                          _activateSubtitles(parsed, f.path, showNotice: true);
                        } catch (e) {
                          MakawToast.error(context, 'Could not load subtitle: $e');
                        }
                        Navigator.pop(ctx);
                      },
                    );
                  }),
                ],
              ),
            );
          },
        );
      },
    );
  }

  void _showDownloadPage() {
    final rawName = _currentFile()?.split('\\').last.split('/').last ?? '';
    final defaultQuery = OnlineSubtitleService.suggestSearchQuery(rawName);
    final queryCtrl = TextEditingController(text: defaultQuery);
    String selectedLang = 'English';
    final langs = ['English', 'All', 'Arabic', 'Bengali', 'Chinese', 'Dutch', 'French', 'German', 'Greek', 'Hebrew', 'Hindi', 'Indonesian', 'Italian', 'Japanese', 'Korean', 'Persian', 'Polish', 'Portuguese', 'Romanian', 'Russian', 'Spanish', 'Swedish', 'Thai', 'Turkish', 'Ukrainian', 'Vietnamese'];

    showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF1A1A2E),
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
        child: StatefulBuilder(
          builder: (ctx, setDlg) => DraggableScrollableSheet(
            expand: false,
            initialChildSize: 0.52,
            maxChildSize: 0.88,
            minChildSize: 0.32,
            builder: (_, sc) => ListView(
            controller: sc,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 8, 12, 4),
                child: Row(
                  children: [
                    IconButton(icon: const Icon(Icons.arrow_back, color: Colors.white), onPressed: () => Navigator.pop(ctx)),
                    const SizedBox(width: 8),
                    const Expanded(child: Text('Search Online Subtitles', style: TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.bold))),
                  ],
                ),
              ),
              const Divider(color: Color(0xFF2D3748), height: 1),
              ListTile(
                leading: const Icon(Icons.language, color: Color(0xFF818CF8)),
                title: const Text('Language', style: TextStyle(color: Colors.white, fontSize: 14)),
                subtitle: Text(selectedLang, style: const TextStyle(color: Color(0xFF818CF8), fontSize: 12)),
                trailing: const Icon(Icons.arrow_drop_down, color: Colors.white38),
                onTap: () {
                  showDialog(
                    context: ctx,
                    builder: (langCtx) => AlertDialog(
                      backgroundColor: const Color(0xFF1A1A2E),
                      title: const Text('Select Language', style: TextStyle(color: Colors.white, fontSize: 15)),
                      content: SizedBox(
                        width: double.maxFinite,
                        child: ListView(shrinkWrap: true, children: langs.map((l) => RadioListTile<String>(
                          title: Text(l, style: const TextStyle(color: Colors.white, fontSize: 13)),
                          value: l, groupValue: selectedLang,
                          activeColor: const Color(0xFF818CF8),
                          onChanged: (v) { selectedLang = v ?? 'English'; Navigator.pop(langCtx); setDlg(() {}); },
                        )).toList()),
                      ),
                    ),
                  );
                },
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                child: TextField(
                  controller: queryCtrl,
                  style: const TextStyle(color: Colors.white, fontSize: 14),
                  decoration: InputDecoration(
                    hintText: 'Search subtitles...',
                    hintStyle: const TextStyle(color: Color(0xFF666680)),
                    border: const OutlineInputBorder(),
                    suffixIcon: queryCtrl.text.isNotEmpty
                        ? IconButton(icon: const Icon(Icons.close, color: Colors.white54, size: 18), onPressed: () { queryCtrl.clear(); setDlg(() {}); })
                        : null,
                  ),
                  onChanged: (_) => setDlg(() {}),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    onPressed: () {
                      final q = queryCtrl.text.trim();
                      if (q.isEmpty) return;
                      Navigator.pop(ctx);
                      _showSearchResults(q, selectedLang);
                    },
                    icon: const Icon(Icons.search, size: 18),
                    label: const Text('Search', style: TextStyle(fontSize: 14)),
                    style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF818CF8), foregroundColor: Colors.black),
                  ),
                ),
              ),
              const SizedBox(height: 16),
            ],
          ),
        ),
      ),
      ),
    ).whenComplete(queryCtrl.dispose);
  }

  Future<void> _showSearchResults(String query, String lang) async {
    final subService = OnlineSubtitleService();
    final searchFuture = subService.search(query, language: lang);
    String? selectedUrl;
    bool isDownloading = false;

    try {
      await showModalBottomSheet<void>(
        context: context,
        backgroundColor: const Color(0xFF1A1A2E),
        isScrollControlled: true,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDlg) => DraggableScrollableSheet(
            expand: false,
            initialChildSize: 0.75,
            maxChildSize: 0.95,
            minChildSize: 0.4,
            builder: (_, sc) => Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 8, 12, 4),
                  child: Row(
                    children: [
                      IconButton(
                        icon: const Icon(Icons.arrow_back, color: Colors.white),
                        onPressed: () => Navigator.pop(ctx),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Results for "$query"',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 15,
                            fontWeight: FontWeight.bold,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
                const Divider(color: Color(0xFF2D3748), height: 1),
                Expanded(
                  child: FutureBuilder<List<OnlineSubtitleCandidate>>(
                    future: searchFuture,
                    builder: (_, snap) {
                      if (snap.connectionState == ConnectionState.waiting) {
                        return const Center(
                          child: CircularProgressIndicator(color: Color(0xFF818CF8)),
                        );
                      }
                      if (snap.hasError || snap.data == null || snap.data!.isEmpty) {
                        return const Center(
                          child: Text(
                            'No results found. Try simplifying title or switching Language to All.',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: Colors.white54),
                          ),
                        );
                      }
                      return ListView(
                        controller: sc,
                        children: snap.data!
                            .map(
                              (entry) => RadioListTile<String>(
                                title: Text(
                                  entry.title,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 13,
                                  ),
                                ),
                                subtitle: Text(
                                  '${entry.languageLabel}${entry.downloads > 0 ? ' • ${entry.downloads} downloads' : ''} • ${entry.source}',
                                  style: const TextStyle(
                                    color: Colors.white54,
                                    fontSize: 11,
                                  ),
                                ),
                                value: entry.downloadUrl,
                                groupValue: selectedUrl,
                                activeColor: const Color(0xFF818CF8),
                                onChanged: isDownloading
                                    ? null
                                    : (v) {
                                        selectedUrl = v;
                                        setDlg(() {});
                                      },
                              ),
                            )
                            .toList(),
                      );
                    },
                  ),
                ),
                const Divider(color: Color(0xFF2D3748), height: 1),
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: SizedBox(
                    width: double.infinity,
                    child: ElevatedButton.icon(
                      onPressed: (selectedUrl == null || isDownloading)
                          ? null
                          : () {
                              isDownloading = true;
                              setDlg(() {});
                              unawaited(
                                _downloadAndApplySubtitle(
                                  subService,
                                  selectedUrl!,
                                  ctx,
                                  onDone: () {
                                    if (ctx.mounted) {
                                      setDlg(() => isDownloading = false);
                                    }
                                  },
                                ),
                              );
                            },
                      icon: isDownloading
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.black,
                              ),
                            )
                          : const Icon(Icons.download, size: 18),
                      label: Text(
                        isDownloading ? 'Downloading...' : 'Download',
                        style: const TextStyle(fontSize: 14),
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF818CF8),
                        foregroundColor: Colors.black,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    } finally {
      subService.close();
    }
  }

  Future<void> _downloadAndApplySubtitle(
    OnlineSubtitleService subService,
    String url,
    BuildContext sheetCtx, {
    required VoidCallback onDone,
  }) async {
    final res = await subService.downloadAndParse(url);
    if (res.error != null || res.cues.isEmpty) {
      onDone();
      if (mounted) {
        MakawToast.error(
          context,
          res.error ?? 'Downloaded file had no readable subtitle cues',
        );
      }
      return;
    }

    final base = _currentFile()?.replaceAll(RegExp(r'\.[^.]+$'), '.srt') ?? '';
    if (base.isNotEmpty) {
      try {
        await File(base).writeAsString(res.rawText);
      } catch (_) {}
      if (mounted) _activateSubtitles(res.cues, base, forceEnable: true);
    } else if (mounted) {
      _activateSubtitles(res.cues, 'Downloaded Subtitle', forceEnable: true);
    }
    if (sheetCtx.mounted) Navigator.pop(sheetCtx);
    if (mounted) {
      MakawToast.success(
        context,
        'Subtitle downloaded (${res.cues.length} lines)',
        title: 'Subtitles Active',
      );
    }
  }

  Paint? _subBgPaint() => _subBg ? (Paint()..color = Colors.black54) : null;

  Widget _buildStyledSubtitle(String text) {
    final textStyle = TextStyle(
      color: _subColor,
      fontSize: _subFontSize,
      fontWeight: _subBold ? FontWeight.bold : FontWeight.normal,
      fontFamily: _subFont == 'default' ? null : _subFont,
      height: 1.4,
      shadows: _buildSubtitleShadows(),
      background: _subBgPaint(),
    );
    return Text(
      text,
      textAlign: _subAlign,
      style: textStyle,
    );
  }

  List<Shadow> _buildSubtitleShadows() {
    final list = <Shadow>[];
    if (_subShadow) {
      list.addAll([
        const Shadow(blurRadius: 4, color: Colors.black87),
        const Shadow(blurRadius: 8, color: Colors.black54),
      ]);
    }
    if (_subOutline) {
      final d = _subOutlineSize;
      list.addAll([
        Shadow(blurRadius: d, color: _subOutlineColor, offset: Offset(d, d)),
        Shadow(blurRadius: d, color: _subOutlineColor, offset: Offset(-d, d)),
        Shadow(blurRadius: d, color: _subOutlineColor, offset: Offset(d, -d)),
        Shadow(blurRadius: d, color: _subOutlineColor, offset: Offset(-d, -d)),
      ]);
    }
    return list;
  }

  void _showSubtitleCustomization() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => SubtitleCustomizationPage(
          fontSize: _subFontSize,
          font: _subFont,
          color: _subColor,
          shadow: _subShadow,
          bold: _subBold,
          align: _subAlign,
          bg: _subBg,
          outline: _subOutline,
          outlineSize: _subOutlineSize,
          outlineColor: _subOutlineColor,
        ),
      ),
    ).then((result) {
      if (result != null && mounted) {
        setState(() {
          _subFontSize = result['fontSize'] as double;
          _subFont = result['font'] as String;
          _subColor = result['color'] as Color;
          _subShadow = result['shadow'] as bool;
          _subBold = result['bold'] as bool;
          _subAlign = result['align'] as TextAlign;
          _subBg = result['bg'] as bool;
          _subOutline = result['outline'] as bool;
          _subOutlineSize = result['outlineSize'] as double;
          _subOutlineColor = result['outlineColor'] as Color;
        });
      }
    });
  }

  void _showVideoSettings() {
    const card = Color(0xFF131B2E);
    const accent = Color(0xFF818CF8);
    showModalBottomSheet(
      context: context,
      backgroundColor: card,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => DraggableScrollableSheet(
          initialChildSize: 0.78,
          maxChildSize: 0.94,
          minChildSize: 0.4,
          expand: false,
          builder: (_, sc) => ListView(
            controller: sc,
            children: [
              const SizedBox(height: 10),
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(2)),
                ),
              ),
              const Padding(
                padding: EdgeInsets.fromLTRB(20, 14, 16, 10),
                child: Text('Video Settings', style: TextStyle(color: Colors.white, fontSize: 19, fontWeight: FontWeight.bold)),
              ),
              const Divider(color: Color(0xFF2D3748), height: 1),
              if (widget.attachmentUri == null) SwitchListTile(
                secondary: const Icon(Icons.play_circle_outline, color: accent),
                title: const Text('Background play', style: TextStyle(color: Colors.white, fontSize: 14)),
                subtitle: const Text('Keep audio playing when switching apps (applies on next video load)', style: TextStyle(color: Colors.white54, fontSize: 11.5)),
                value: _bgPlay,
                activeColor: accent,
                onChanged: (v) {
                  setState(() => _bgPlay = v);
                  _saveVideoPref('video_bg_play', v);
                  setDlg(() {});
                },
              ),
              SwitchListTile(
                secondary: const Icon(Icons.nightlight_round, color: accent),
                title: const Text('Night Mode (Blue-light filter)', style: TextStyle(color: Colors.white, fontSize: 14)),
                subtitle: const Text('Warm amber overlay reduces eye strain in dark rooms', style: TextStyle(color: Colors.white54, fontSize: 11.5)),
                value: _nightMode,
                activeColor: accent,
                onChanged: (v) {
                  setState(() => _nightMode = v);
                  _saveVideoPref('video_night_mode', v);
                  setDlg(() {});
                },
              ),
              SwitchListTile(
                secondary: const Icon(Icons.flip, color: accent),
                title: const Text('Mirror flip horizontally', style: TextStyle(color: Colors.white, fontSize: 14)),
                value: _mirrorVideo,
                activeColor: accent,
                onChanged: (v) {
                  setState(() => _mirrorVideo = v);
                  _saveVideoPref('video_mirror', v);
                  setDlg(() {});
                },
              ),
              SwitchListTile(
                secondary: const Icon(Icons.loop, color: accent),
                title: const Text('Loop current video', style: TextStyle(color: Colors.white, fontSize: 14)),
                value: _loopVideo,
                activeColor: accent,
                onChanged: (v) {
                  setState(() => _loopVideo = v);
                  _controller?.setLooping(v);
                  _saveVideoPref('video_loop', v);
                  setDlg(() {});
                },
              ),
              SwitchListTile(
                secondary: const Icon(Icons.shuffle, color: accent),
                title: const Text('Shuffle playlist', style: TextStyle(color: Colors.white, fontSize: 14)),
                value: _shufflePlaylist,
                activeColor: accent,
                onChanged: (v) {
                  setState(() => _shufflePlaylist = v);
                  _saveVideoPref('video_shuffle', v);
                  setDlg(() {});
                },
              ),
              _settingsTile(
                Icons.repeat_one,
                _abPointA == null
                    ? 'AB Repeat: Off'
                    : _abPointB == null
                        ? 'AB Repeat: A=${_fmt(_abPointA!)} (Tap to set B)'
                        : 'AB Repeat: ${_fmt(_abPointA!)} – ${_fmt(_abPointB!)}',
                () {
                  final pos = _controller?.value.position ?? Duration.zero;
                  setState(() {
                    if (_abPointA == null) {
                      _abPointA = pos;
                      _abPointB = null;
                      _toast('Loop Point A set at ${_fmt(pos)}');
                    } else if (_abPointB == null) {
                      if (pos > _abPointA!) {
                        _abPointB = pos;
                        _controller?.seekTo(_abPointA!);
                        _toast('AB Repeat active');
                      } else {
                        _toast('Point B must be after Point A');
                      }
                    } else {
                      _abPointA = null;
                      _abPointB = null;
                      _toast('AB Repeat cleared');
                    }
                  });
                  setDlg(() {});
                },
              ),
              _settingsTile(
                Icons.fast_forward_outlined,
                'Double-tap skip interval: ${_skipSeconds}s',
                () {
                  final opts = [5, 10, 15, 30];
                  final next = opts[(opts.indexOf(_skipSeconds) + 1) % opts.length];
                  setState(() => _skipSeconds = next);
                  _saveVideoPref('video_skip_seconds', next);
                  setDlg(() {});
                },
              ),
              _settingsTile(
                Icons.timer_outlined,
                _sleepTimerMinutes > 0 ? 'Sleep timer: ${_sleepTimerMinutes}m' : 'Sleep timer: Off',
                () {
                  final opts = [0, 10, 15, 30, 60, 90];
                  final next = opts[(opts.indexOf(_sleepTimerMinutes) + 1) % opts.length];
                  _sleepTimer?.cancel();
                  setState(() => _sleepTimerMinutes = next);
                  if (next > 0) {
                    _sleepTimer = Timer(Duration(minutes: next), () {
                      if (mounted) {
                        _controller?.pause();
                        setState(() => _sleepTimerMinutes = 0);
                        _toast('Sleep timer paused playback');
                      }
                    });
                  }
                  setDlg(() {});
                },
              ),
              _settingsTile(
                Icons.visibility_outlined,
                'Auto-hide controls: ${_autoHideSeconds}s',
                () {
                  final opts = [2, 4, 6, 10];
                  final next = opts[(opts.indexOf(_autoHideSeconds) + 1) % opts.length];
                  setState(() => _autoHideSeconds = next);
                  _saveVideoPref('video_auto_hide_sec', next);
                  _startAutoHide();
                  setDlg(() {});
                },
              ),
              _settingsTile(
                Icons.aspect_ratio_rounded,
                'Aspect ratio: ${_modeLabels[_modes.indexOf(_dimensionMode)]}',
                () {
                  _cycleDim();
                  setDlg(() {});
                },
              ),
              const Divider(color: Color(0xFF2D3748), height: 16),
              _settingsTile(Icons.info_outline, 'Video properties', () { Navigator.pop(ctx); _showVideoInfo(); }),
              if (widget.attachmentUri == null) _settingsTile(Icons.share_outlined, 'Share video', () { Navigator.pop(ctx); _shareVideo(); }),
              if (widget.attachmentUri == null) _settingsTile(Icons.delete_outline, 'Delete video', () { Navigator.pop(ctx); _deleteVideo(); }),
              const SizedBox(height: 24),
            ],
          ),
        ),
      ),
    );
  }

  Widget _settingsTile(IconData icon, String title, VoidCallback onTap) {
    return ListTile(
      leading: Icon(icon, color: const Color(0xFF818CF8), size: 22),
      title: Text(title, style: const TextStyle(color: Colors.white, fontSize: 14)),
      trailing: const Icon(Icons.chevron_right, color: Colors.white24, size: 18),
      onTap: onTap,
    );
  }

  void _shareVideo() {
    final path = _currentFile();
    if (path == null || !File(path).existsSync()) { _toast('File not found'); return; }
    Share.shareXFiles([XFile(path)]);
  }

  void _deleteVideo() {
    final path = _currentFile();
    if (path == null || !File(path).existsSync()) { _toast('File not found'); return; }
    showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1A1A2E),
        title: const Text('Remove this video?', style: TextStyle(color: Colors.white, fontSize: 15)),
        content: const Text(
          'Move to Trash to keep it recoverable, or permanently delete from storage.',
          style: TextStyle(color: Colors.white70, fontSize: 13),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel', style: TextStyle(color: Colors.white70))),
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'permanent'),
            child: const Text('Delete permanently', style: TextStyle(color: Colors.redAccent)),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, 'trash'),
            child: const Text('Move to Trash'),
          ),
        ],
      ),
    ).then((choice) async {
      if (choice == null) return;
      final res = await FileActionService.deleteItems(
        [path],
        permanent: choice == 'permanent',
        originWorkspace: 'video',
      );
      if (!mounted) return;
      _toast(res.summaryMessage);
      (widget.onClose ?? () => Navigator.pop(context))();
    });
  }

  void _toast(String msg) {
    if (!mounted) return;
    MakawToast.info(context, msg);
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Subtitle Customization Page
// ─────────────────────────────────────────────────────────────────────────────
/// Portrait & landscape safe Subtitle Sync Offset sheet widget (`UI1-ORIENT`).
class SubtitleSyncControlsSheet extends StatelessWidget {
  final Duration offset;
  final void Function(double deltaSec) onNudge;
  final VoidCallback onReset;

  const SubtitleSyncControlsSheet({
    super.key,
    required this.offset,
    required this.onNudge,
    required this.onReset,
  });

  @override
  Widget build(BuildContext context) {
    final sec = offset.inMilliseconds / 1000.0;
    final statusLabel =
        '${sec >= 0 ? '+' : ''}${sec.toStringAsFixed(1)}s ${sec > 0 ? '(Delayed)' : sec < 0 ? '(Earlier)' : '(In Sync)'}';
    final compactStyle = OutlinedButton.styleFrom(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      minimumSize: const Size(56, 36),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );

    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(2)),
            ),
            const SizedBox(height: 12),
            const Text('Subtitle Sync Offset', style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            Text(
              statusLabel,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Color(0xFF818CF8), fontSize: 14, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                OutlinedButton(style: compactStyle, onPressed: () => onNudge(-0.5), child: const Text('-0.5s')),
                OutlinedButton(style: compactStyle, onPressed: () => onNudge(-0.1), child: const Text('-0.1s')),
                FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFF818CF8),
                    foregroundColor: Colors.black,
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                    minimumSize: const Size(68, 36),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  onPressed: onReset,
                  child: const Text('Reset'),
                ),
                OutlinedButton(style: compactStyle, onPressed: () => onNudge(0.1), child: const Text('+0.1s')),
                OutlinedButton(style: compactStyle, onPressed: () => onNudge(0.5), child: const Text('+0.5s')),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class SubtitleCustomizationPage extends StatefulWidget {
  final double fontSize;
  final String font;
  final Color color;
  final bool shadow;
  final bool bold;
  final TextAlign align;
  final bool bg;
  final bool outline;
  final double outlineSize;
  final Color outlineColor;

  const SubtitleCustomizationPage({
    super.key,
    required this.fontSize, required this.font, required this.color,
    required this.shadow, required this.bold, required this.align,
    required this.bg, required this.outline, required this.outlineSize,
    required this.outlineColor,
  });

  @override
  State<SubtitleCustomizationPage> createState() => _SubtitleCustomizationPageState();
}

class _SubtitleCustomizationPageState extends State<SubtitleCustomizationPage> {
  late double _fontSize;
  late String _font;
  late Color _color;
  late bool _shadow;
  late bool _bold;
  late TextAlign _align;
  late bool _bg;
  late bool _outline;
  late double _outlineSize;
  late Color _outlineColor;

  static const _kAccent = Color(0xFF818CF8);
  MakawColors get _c => MakawColors.of(context);

  static const _colors = [
    Colors.white, Color(0xFFE2E8F0), Color(0xFFCBD5E1), Color(0xFF94A3B8),
    Colors.black, Color(0xFF1E293B), Color(0xFF0F172A),
    Color(0xFFFCA5A5), Color(0xFFF87171), Color(0xFFEF4444),
    Color(0xFFFCD34D), Color(0xFFFBBF24), Color(0xFFF59E0B),
    Color(0xFF6EE7B7), Color(0xFF34D399), Color(0xFF10B981),
    Color(0xFF67E8F9), Color(0xFF22D3EE), Color(0xFF06B6D4),
    Color(0xFF93C5FD), Color(0xFF60A5FA), Color(0xFF3B82F6),
    Color(0xFFC4B5FD), Color(0xFFA78BFA), Color(0xFF8B5CF6),
    Color(0xFFF0ABFC), Color(0xFFE879F9), Color(0xFFD946EF),
    Color(0xFFFDBA74), Color(0xFFFB923C), Color(0xFFF97316),
  ];

  Paint? _bgPaint() => _bg ? (Paint()..color = Colors.black54) : null;

  List<Shadow> _buildPreviewShadows() {
    final list = <Shadow>[];
    if (_shadow) {
      list.addAll([
        const Shadow(blurRadius: 4, color: Colors.black87),
        const Shadow(blurRadius: 8, color: Colors.black54),
      ]);
    }
    if (_outline) {
      final d = _outlineSize;
      list.addAll([
        Shadow(blurRadius: d, color: _outlineColor, offset: Offset(d, d)),
        Shadow(blurRadius: d, color: _outlineColor, offset: Offset(-d, d)),
        Shadow(blurRadius: d, color: _outlineColor, offset: Offset(d, -d)),
        Shadow(blurRadius: d, color: _outlineColor, offset: Offset(-d, -d)),
      ]);
    }
    return list;
  }

  @override
  void initState() {
    super.initState();
    _fontSize = widget.fontSize;
    _font = widget.font;
    _color = widget.color;
    _shadow = widget.shadow;
    _bold = widget.bold;
    _align = widget.align;
    _bg = widget.bg;
    _outline = widget.outline;
    _outlineSize = widget.outlineSize;
    _outlineColor = widget.outlineColor;
  }

  void _accept() {
    Navigator.pop(context, {
      'fontSize': _fontSize, 'font': _font, 'color': _color,
      'shadow': _shadow, 'bold': _bold, 'align': _align,
      'bg': _bg, 'outline': _outline, 'outlineSize': _outlineSize,
      'outlineColor': _outlineColor,
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = _c;
    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(
        backgroundColor: c.surface,
        leading: IconButton(
          icon: Icon(Icons.close, color: c.textPrimary),
          onPressed: () => Navigator.pop(context),
        ),
        title: Text('Subtitle Customization', style: TextStyle(color: c.textPrimary, fontSize: 16)),
        actions: [
          IconButton(
            icon: const Icon(Icons.check, color: _kAccent),
            tooltip: 'Apply subtitle style',
            onPressed: _accept,
          ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            _buildPreview(),
            const SizedBox(height: 20),
            _buildSectionHeader('Text'),
            const SizedBox(height: 8),
            _buildSizeSlider(),
            const SizedBox(height: 4),
            _buildFontDropdown(),
            const SizedBox(height: 4),
            _buildColorPicker('Color', _color, (col) => setState(() => _color = col)),
            const SizedBox(height: 4),
            _buildSwitch('Shadow', _shadow, (v) => setState(() => _shadow = v)),
            const SizedBox(height: 4),
            _buildSwitch('Bold', _bold, (v) => setState(() => _bold = v)),
            const SizedBox(height: 4),
            _buildAlignmentPicker(),
            const SizedBox(height: 20),
            _buildSectionHeader('Background'),
            const SizedBox(height: 8),
            _buildSwitch('Background', _bg, (v) => setState(() => _bg = v)),
            const SizedBox(height: 20),
            _buildSectionHeader('Outline'),
            const SizedBox(height: 8),
            _buildSwitch('Outline', _outline, (v) => setState(() => _outline = v)),
            if (_outline) ...[
              const SizedBox(height: 4),
              _buildOutlineSizeSlider(),
              const SizedBox(height: 4),
              _buildColorPicker('Outline Color', _outlineColor, (col) => setState(() => _outlineColor = col)),
            ],
            const SizedBox(height: 20),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(8)),
              child: Text(
                'Styles cannot be customized for hardcoded subtitles or image-based tracks (e.g., PGS). For full styling options, please use external text-based subtitle files such as .srt or .ass.',
                style: TextStyle(color: c.textMuted, fontSize: 11),
              ),
            ),
            const SizedBox(height: 32),
          ],
        ),
      ),
    );
  }

  Widget _buildPreview() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 22),
      decoration: BoxDecoration(
        color: Colors.black,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _c.border),
      ),
      child: SizedBox(
        width: double.infinity,
        child: Text(
          'Sample subtitle text',
          textAlign: _align,
          style: TextStyle(
            color: _color,
            fontSize: _fontSize,
            fontWeight: _bold ? FontWeight.bold : FontWeight.normal,
            fontFamily: _font == 'default' ? null : _font,
            height: 1.4,
            shadows: _buildPreviewShadows(),
            background: _bgPaint(),
          ),
        ),
      ),
    );
  }

  Widget _buildSectionHeader(String title) {
    return Text(title, style: TextStyle(color: _c.textPrimary, fontSize: 14, fontWeight: FontWeight.bold));
  }

  Widget _buildSizeSlider() {
    return Row(
      children: [
        const SizedBox(width: 8),
        Text('Size', style: TextStyle(color: _c.textSecondary, fontSize: 13)),
        Expanded(
          child: SliderTheme(
            data: SliderThemeData(
              trackHeight: 3,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
              activeTrackColor: _kAccent,
              inactiveTrackColor: _c.border,
              thumbColor: _kAccent,
            ),
            child: Slider(value: _fontSize, min: 10, max: 40, divisions: 30, label: '${_fontSize.round()}', onChanged: (v) => setState(() => _fontSize = v)),
          ),
        ),
        SizedBox(width: 36, child: Text('${_fontSize.round()}', style: TextStyle(color: _c.textSecondary, fontSize: 12))),
      ],
    );
  }

  Widget _buildOutlineSizeSlider() {
    return Row(
      children: [
        const SizedBox(width: 8),
        Text('Size', style: TextStyle(color: _c.textSecondary, fontSize: 13)),
        Expanded(
          child: SliderTheme(
            data: SliderThemeData(
              trackHeight: 3,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
              activeTrackColor: _kAccent,
              inactiveTrackColor: _c.border,
              thumbColor: _kAccent,
            ),
            child: Slider(value: _outlineSize, min: 0.5, max: 4, divisions: 14, label: _outlineSize.toStringAsFixed(1), onChanged: (v) => setState(() => _outlineSize = v)),
          ),
        ),
        SizedBox(width: 36, child: Text(_outlineSize.toStringAsFixed(1), style: TextStyle(color: _c.textSecondary, fontSize: 12))),
      ],
    );
  }

  Widget _buildFontDropdown() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(
        children: [
          Text('Font', style: TextStyle(color: _c.textSecondary, fontSize: 13)),
          const SizedBox(width: 16),
          DropdownButton<String>(
            value: _font,
            dropdownColor: _c.surface,
            style: TextStyle(color: _c.textPrimary, fontSize: 13),
            underline: Container(height: 1, color: _c.border),
            items: ['default', 'monospace', 'serif', 'sans-serif'].map((f) => DropdownMenuItem(value: f, child: Text(f))).toList(),
            onChanged: (v) { if (v != null) setState(() => _font = v); },
          ),
        ],
      ),
    );
  }

  Widget _buildColorPicker(String label, Color current, ValueChanged<Color> onChanged) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text(label, style: TextStyle(color: _c.textSecondary, fontSize: 13)),
          ),
          Wrap(
            spacing: 6, runSpacing: 6,
            children: _colors.map((c) => GestureDetector(
              onTap: () => onChanged(c),
              child: Container(
                width: 28, height: 28,
                decoration: BoxDecoration(
                  color: c,
                  shape: BoxShape.circle,
                  border: Border.all(color: c == current ? _kAccent : _c.border, width: c == current ? 2.5 : 1),
                ),
              ),
            )).toList(),
          ),
        ],
      ),
    );
  }

  Widget _buildSwitch(String label, bool value, ValueChanged<bool> onChanged) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(
        children: [
          Text(label, style: TextStyle(color: _c.textSecondary, fontSize: 13)),
          const Spacer(),
          Switch(value: value, onChanged: onChanged, activeColor: _kAccent),
        ],
      ),
    );
  }

  Widget _buildAlignmentPicker() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: Row(
        children: [
          Text('Alignment', style: TextStyle(color: _c.textSecondary, fontSize: 13)),
          const SizedBox(width: 16),
          _alignBtn(Icons.format_align_left, TextAlign.left),
          const SizedBox(width: 4),
          _alignBtn(Icons.format_align_center, TextAlign.center),
          const SizedBox(width: 4),
          _alignBtn(Icons.format_align_right, TextAlign.right),
        ],
      ),
    );
  }

  Widget _alignBtn(IconData icon, TextAlign a) {
    final active = _align == a;
    return GestureDetector(
      onTap: () => setState(() => _align = a),
      child: Container(
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: active ? _kAccent : _c.surface,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Icon(icon, color: active ? Colors.black : _c.textSecondary, size: 20),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Main Video Player Widget
// ─────────────────────────────────────────────────────────────────────────────
class VideoPlayerWidget extends ConsumerStatefulWidget {
  final void Function()? onOpenMusic;
  final void Function()? onHome;
  final void Function(String url)? onOpenInBrowser;
  const VideoPlayerWidget({
    super.key,
    this.onOpenMusic,
    this.onHome,
    this.onOpenInBrowser,
  });

  /// Builds a clean search URL for Watchlist guided Browser intake (`VD2`),
  /// returning empty string when [title] is Private / Incognito / excluded.
  static String buildGuidedBrowserSearchUrl(
    String title, {
    String? episodeCode,
  }) {
    final clean = title.trim();
    if (clean.isEmpty || TvMazeCatalogService.isBlockedQuery(clean)) return '';
    final ep = episodeCode?.trim() ?? '';
    final query = ep.isNotEmpty ? '$clean $ep' : clean;
    return Uri.https('www.google.com', '/search', {'q': query}).toString();
  }

  @override
  ConsumerState<VideoPlayerWidget> createState() => _VideoPlayerWidgetState();
}

enum _VideoDisplayMode {
  details('Details', Icons.article_outlined),
  list('List', Icons.list),
  grid('Grid', Icons.grid_view);

  const _VideoDisplayMode(this.label, this.icon);
  final String label;
  final IconData icon;
}

enum _VideoBrowseMode {
  smart('Smart', Icons.auto_awesome_mosaic_outlined),
  discover('Discover', Icons.explore_rounded),
  folders('Folders', Icons.folder_outlined),
  all('All', Icons.video_library_outlined);

  const _VideoBrowseMode(this.label, this.icon);
  final String label;
  final IconData icon;
}

class _VideoPlayerWidgetState extends ConsumerState<VideoPlayerWidget> {
  static const _displayModeKey = 'video_library_display_mode';
  static const _browseModeKey = 'video_library_browse_mode';
  static const _sortModeKey = 'video_library_sort_mode';
  static const _hidePrivateKey = 'video_hide_private_folder';

  VideoPlayerService? _boundService;
  VideoPlayerService get _service => _boundService ?? ref.read(videoPlayerServiceProvider) ?? VideoPlayerService();
  String _page = 'home';
  String _homeTab = 'videos';
  String _browseSection = 'favourites';
  String _searchQuery = '';
  int _playIndex = 0;
  int _customPlayIndex = 0;
  _VideoDisplayMode _displayMode = _VideoDisplayMode.details;
  _VideoBrowseMode _browseMode = _VideoBrowseMode.smart;
  String? _openVirtualFolderId;
  bool _displayModeChanged = false;
  bool _browseModeChanged = false;
  bool _sortModeChanged = false;
  bool _hidePrivateFolder = false;
  bool _hidePrivateChanged = false;
  String _sortMode = 'name_az';
  bool _selectMode = false;
  bool _isPullRefreshing = false;
  final Set<String> _selectedVideoPaths = {};
  List<String>? _customPlayQueue;
  final Map<String, String> _thumbCache = {};
  final Map<String, VideoSeriesSummary?> _seriesSummaryCache = {};

  void _toggleSelectVideo(VideoFileInfo v) {
    setState(() {
      if (_selectedVideoPaths.contains(v.filePath)) {
        _selectedVideoPaths.remove(v.filePath);
        if (_selectedVideoPaths.isEmpty) _selectMode = false;
      } else {
        _selectMode = true;
        _selectedVideoPaths.add(v.filePath);
      }
    });
  }

  void _exitVideoSelectMode() => setState(() {
    _selectMode = false;
    _selectedVideoPaths.clear();
  });
  final _searchCtrl = TextEditingController();
  final _kAccent = const Color(0xFF818CF8);
  MakawColors get _c => MakawColors.of(context);
  Color get _kDark => _c.bg;
  Color get _kCard => _c.surface;
  Color get _kMuted => _c.textMuted;

  List<VideoFileInfo> get _sortedVideos => _sortVideoList(_service.publicVideos);

  ParsedVideoTitle _parsedFor(VideoFileInfo v) {
    final dur = _service.videoDuration(v.filePath);
    return VideoTitleParser.parse(
      v,
      durationMs: dur > 0 ? dur : null,
      categoryOverride: _service.categoryOverrides[v.filePath],
    );
  }

  List<VideoFileInfo> _sortVideoList(List<VideoFileInfo> source) {
    final list = List<VideoFileInfo>.from(source);
    switch (_sortMode) {
      case 'name_az':
        list.sort((a, b) => naturalCompare(a.fileName, b.fileName));
        break;
      case 'name_za':
        list.sort((a, b) => naturalCompare(b.fileName, a.fileName));
        break;
      case 'date_new':
        list.sort((a, b) => (b.dateTime ?? DateTime.fromMillisecondsSinceEpoch(0)).compareTo(a.dateTime ?? DateTime.fromMillisecondsSinceEpoch(0)));
        break;
      case 'date_old':
        list.sort((a, b) => (a.dateTime ?? DateTime.fromMillisecondsSinceEpoch(0)).compareTo(b.dateTime ?? DateTime.fromMillisecondsSinceEpoch(0)));
        break;
      case 'size_largest':
        list.sort((a, b) => b.fileSize.compareTo(a.fileSize));
        break;
      case 'size_smallest':
        list.sort((a, b) => a.fileSize.compareTo(b.fileSize));
        break;
      default:
        list.sort((a, b) => naturalCompare(a.fileName, b.fileName));
        break;
    }
    return list;
  }

  List<VideoVirtualFolder> _virtualFoldersForMode(_VideoBrowseMode mode) {
    final videos = _service.allVideos;
    if (mode == _VideoBrowseMode.folders) {
      return VideoLibraryOrganizer.buildStorageFolders(
        videos,
        isWatched: _service.hasResume,
        isNew: _service.isNewFile,
      );
    }
    final durMap = <String, int>{
      for (final v in videos)
        if (_service.videoDuration(v.filePath) > 0)
          v.filePath: _service.videoDuration(v.filePath),
    };
    return VideoLibraryOrganizer.buildSmartFolders(
      videos,
      isWatched: _service.hasResume,
      isNew: _service.isNewFile,
      durationMsByPath: durMap,
      categoryOverrides: _service.categoryOverrides,
      includePrivate: !_hidePrivateFolder,
    );
  }

  VideoVirtualFolder? _resolveOpenFolder() {
    final id = _openVirtualFolderId;
    if (id == null) return null;
    final mode = _browseMode == _VideoBrowseMode.folders
        ? _VideoBrowseMode.folders
        : _VideoBrowseMode.smart;
    for (final f in _virtualFoldersForMode(mode)) {
      if (f.id == id) return f;
    }
    return null;
  }

  List<VideoFileInfo> get _currentVisibleVideos {
    final openFolder = _resolveOpenFolder();
    if (openFolder != null) return _sortVideoList(openFolder.videos);
    return _sortedVideos;
  }

  @override
  void initState() {
    super.initState();
    _boundService = ref.read(videoPlayerServiceProvider) ?? VideoPlayerService();
    _service.addListener(_onServiceChanged);
    unawaited(_restoreLibraryPrefs());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _service.scanAllVideos(force: false);
    });
  }

  Future<void> _restoreLibraryPrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!mounted) return;
      var updated = false;
      if (!_displayModeChanged) {
        final rawMode = prefs.getString(_displayModeKey);
        final saved = _VideoDisplayMode.values.where((m) => m.name == rawMode).firstOrNull;
        if (saved != null && saved != _displayMode) {
          _displayMode = saved;
          updated = true;
        }
      }
      if (!_browseModeChanged) {
        final rawBrowse = prefs.getString(_browseModeKey);
        final saved = _VideoBrowseMode.values.where((m) => m.name == rawBrowse).firstOrNull;
        if (saved != null && saved != _browseMode) {
          _browseMode = saved;
          updated = true;
        }
      }
      if (!_sortModeChanged) {
        final rawSort = prefs.getString(_sortModeKey);
        if (rawSort != null && rawSort.isNotEmpty && rawSort != _sortMode) {
          _sortMode = rawSort;
          updated = true;
        }
      }
      if (!_hidePrivateChanged) {
        final savedHide = prefs.getBool(_hidePrivateKey);
        if (savedHide != null && savedHide != _hidePrivateFolder) {
          _hidePrivateFolder = savedHide;
          updated = true;
        }
      }
      if (updated && mounted) setState(() {});
    } catch (_) {}
  }

  Future<void> _toggleHidePrivateFolder() async {
    _hidePrivateChanged = true;
    final next = !_hidePrivateFolder;
    setState(() {
      _hidePrivateFolder = next;
      if (next && _openVirtualFolderId == 'smart:private') {
        _openVirtualFolderId = null;
      }
    });
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_hidePrivateKey, next);
    } catch (_) {}
  }

  Future<void> _setDisplayMode(_VideoDisplayMode mode) async {
    _displayModeChanged = true;
    setState(() => _displayMode = mode);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_displayModeKey, mode.name);
    } catch (_) {}
  }

  Future<void> _setBrowseMode(_VideoBrowseMode mode) async {
    _browseModeChanged = true;
    setState(() {
      _browseMode = mode;
      _openVirtualFolderId = null;
    });
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_browseModeKey, mode.name);
    } catch (_) {}
  }

  Future<void> _setSortMode(String mode) async {
    _sortModeChanged = true;
    setState(() => _sortMode = mode);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_sortModeKey, mode);
    } catch (_) {}
  }

  void _onServiceChanged() {
    _seriesSummaryCache.clear();
    if (mounted) setState(() {});
  }

  VideoSeriesSummary? _summaryForSeriesFolder(VideoVirtualFolder f) {
    if (f.kind != VideoFolderKind.series) return null;
    final key = '${f.id}:${f.videos.length}:${f.watchedCount}';
    if (_seriesSummaryCache.containsKey(key)) return _seriesSummaryCache[key];
    final summary = VideoSeriesContinuityEngine.summarizeSeries(
      f.videos,
      isCompleted: _service.isCompleted,
      hasResume: _service.hasResume,
      resumePositionMs: _service.resumePosition,
    );
    _seriesSummaryCache[key] = summary;
    return summary;
  }

  void _showSortMenu() {
    showModalBottomSheet(
      context: context,
      backgroundColor: _kCard,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: Text('Sort by', style: TextStyle(color: _c.textPrimary, fontSize: 16, fontWeight: FontWeight.bold)),
            ),
            Divider(color: _c.divider, height: 1),
            _sortOption('Name (A-Z)', 'name_az', ctx),
            _sortOption('Name (Z-A)', 'name_za', ctx),
            _sortOption('Date (newest)', 'date_new', ctx),
            _sortOption('Date (oldest)', 'date_old', ctx),
            _sortOption('Size (largest)', 'size_largest', ctx),
            _sortOption('Size (smallest)', 'size_smallest', ctx),
            const SizedBox(height: 16),
          ],
        ),
      ),
    );
  }

  Widget _sortOption(String label, String mode, BuildContext ctx) {
    return ListTile(
      title: Text(label, style: TextStyle(color: _sortMode == mode ? _kAccent : _c.textPrimary, fontSize: 14)),
      trailing: _sortMode == mode ? const Icon(Icons.check, color: Color(0xFF818CF8), size: 18) : null,
      onTap: () { Navigator.pop(ctx); unawaited(_setSortMode(mode)); },
    );
  }

  @override
  void dispose() {
    _service.removeListener(_onServiceChanged);
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_page == 'player') return Theme(
      data: MakawTheme.materialDarkTheme,
      child: PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) {
            SystemChrome.restoreSystemUIOverlays();
            SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
            SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
              systemNavigationBarColor: Color(0xFF0F0F1A),
              systemNavigationBarIconBrightness: Brightness.light,
            ));
            setState(() => _page = 'home');
          }
        },
        child: _buildFullPlayer(),
      ),
    );
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_selectMode) {
          _exitVideoSelectMode();
          return;
        }
        if (_page != 'home') {
          setState(() => _page = 'home');
          return;
        }
        if (_openVirtualFolderId != null) {
          setState(() => _openVirtualFolderId = null);
          return;
        }
        if (widget.onHome != null) {
          widget.onHome!();
        } else {
          Navigator.of(context).pop();
        }
      },
      child: Scaffold(
        backgroundColor: _kDark,
        appBar: _buildAppBar(),
        body: SafeArea(child: _buildBody()),
        floatingActionButton: _page == 'home' && _homeTab == 'videos' && _service.allVideos.isNotEmpty
            ? Padding(
                padding: EdgeInsets.only(bottom: MediaQuery.of(context).padding.bottom + 60),
                child: FloatingActionButton(
                  backgroundColor: _kAccent,
                  onPressed: () {
                    final visible = _currentVisibleVideos;
                    if (visible.isNotEmpty) {
                      _playVideoFromList(visible, 0);
                    } else {
                      setState(() { _page = 'player'; });
                    }
                  },
                  child: const Icon(Icons.play_arrow, color: Colors.black),
                ),
              )
            : null,
      ),
    );
  }

  PreferredSizeWidget _buildAppBar() {
    final isHome = _page == 'home';
    final isBrowse = _page == 'browse';
    final isSearch = _page == 'search';
    final openFolder = isHome && _homeTab == 'videos' ? _resolveOpenFolder() : null;
    String title;
    if (isSearch) title = 'Search Videos';
    else if (isBrowse) title = 'Browse';
    else if (_page == 'playlists_page') title = 'Playlists';
    else if (_page == 'more') title = 'More';
    else if (_page == 'settings') title = 'Settings';
    else if (_page == 'history') title = 'History';
    else if (openFolder != null) title = openFolder.title;
    else title = 'Makaw Video';

    return AppBar(
      backgroundColor: _kDark,
      foregroundColor: _c.textPrimary,
      title: isSearch ? TextField(
        controller: _searchCtrl,
        autofocus: true,
        style: TextStyle(color: _c.textPrimary, fontSize: 14),
        decoration: InputDecoration(hintText: 'Search videos...', hintStyle: TextStyle(color: _c.textSubtle), border: InputBorder.none),
        onChanged: (v) => setState(() => _searchQuery = v.toLowerCase()),
      ) : Text(title, style: TextStyle(color: _c.textPrimary, fontSize: 18, fontWeight: FontWeight.bold)),
      leading: isHome
          ? IconButton(
              icon: Icon(Icons.arrow_back, color: _c.textPrimary),
              onPressed: () {
                if (_selectMode) {
                  _exitVideoSelectMode();
                  return;
                }
                if (_openVirtualFolderId != null) {
                  setState(() => _openVirtualFolderId = null);
                  return;
                }
                if (widget.onHome != null) {
                  widget.onHome!();
                } else {
                  Navigator.of(context).pop();
                }
              },
            )
          : IconButton(icon: Icon(Icons.arrow_back, color: _c.textPrimary), onPressed: () => setState(() => _page = 'home')),
    );
  }

  Widget _buildBody() {
    if (_page == 'search') return _buildSearchPage();
    if (_page == 'browse') return _buildBrowsePage();
    if (_page == 'playlists_page') return _buildPlaylistsPage();
    if (_page == 'more') return _buildMorePage();
    if (_page == 'settings') return Center(child: Text('Settings', style: TextStyle(color: _c.textPrimary)));
    if (_page == 'history') return Center(child: Text('History', style: TextStyle(color: _c.textPrimary)));
    return _buildHomePage();
  }

  Future<void> _handlePullRefresh() async {
    if (_isPullRefreshing) return;
    setState(() => _isPullRefreshing = true);
    try {
      await _service.scanAllVideos(force: true);
    } finally {
      if (mounted) setState(() => _isPullRefreshing = false);
    }
  }

  Widget _buildFullPlayer() {
    final queue = _customPlayQueue;
    if (queue != null && queue.isNotEmpty) {
      final safeIdx = _customPlayIndex.clamp(0, queue.length - 1);
      return DirectVideoPlayer(
        filePath: queue[safeIdx],
        title: queue[safeIdx].split('\\').last.split('/').last,
        playlist: queue,
        initialIndex: safeIdx,
        onClose: () => setState(() {
          _customPlayQueue = null;
          _customPlayIndex = 0;
          _page = 'home';
        }),
      );
    }
    return DirectVideoPlayer(
      filePath: _service.allVideos[_playIndex].filePath,
      title: _service.allVideos[_playIndex].fileName,
      playlist: _service.allVideos.map((v) => v.filePath).toList(),
      initialIndex: _playIndex,
      onClose: () => setState(() => _page = 'home'),
    );
  }

  void _playVideoFromList(List<VideoFileInfo> list, int index) {
    if (list.isEmpty) return;
    final clamped = index.clamp(0, list.length - 1);
    setState(() {
      _customPlayQueue = list.map((v) => v.filePath).toList();
      _customPlayIndex = clamped;
      _page = 'player';
    });
  }

  Widget _buildVideoToolbar() {
    if (_selectMode) return _buildVideoSelectionBar();
    final visibleCount = _openVirtualFolderId != null
        ? (_resolveOpenFolder()?.videos.length ?? _service.allVideos.length)
        : _service.allVideos.length;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: Row(
        children: [
          PopupMenuButton<_VideoDisplayMode>(
            tooltip: 'View mode: ${_displayMode.label}',
            color: _c.popupBg,
            onSelected: (mode) => unawaited(_setDisplayMode(mode)),
            icon: Icon(_displayMode.icon, color: _c.textPrimary, size: 20),
            itemBuilder: (_) => [
              for (final mode in _VideoDisplayMode.values)
                PopupMenuItem<_VideoDisplayMode>(
                  value: mode,
                  child: Row(
                    children: [
                      Icon(mode.icon, color: _displayMode == mode ? _kAccent : _c.textSecondary, size: 18),
                      const SizedBox(width: 10),
                      Text(mode.label, style: TextStyle(color: _displayMode == mode ? _kAccent : _c.textPrimary, fontWeight: _displayMode == mode ? FontWeight.w600 : FontWeight.normal)),
                      if (_displayMode == mode) ...[
                        const Spacer(),
                        const Icon(Icons.check, color: Color(0xFF818CF8), size: 16),
                      ],
                    ],
                  ),
                ),
            ],
          ),
          IconButton(
            icon: Icon(Icons.sort, color: _c.textPrimary, size: 20),
            constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
            padding: EdgeInsets.zero,
            tooltip: 'Sort videos',
            onPressed: _showSortMenu,
          ),
          const SizedBox(width: 4),
          Expanded(
            child: Text(
              '$visibleCount videos',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: _c.textSubtle, fontSize: 12),
            ),
          ),
          IconButton(
            icon: Icon(Icons.bookmarks_outlined, color: _c.textPrimary, size: 20),
            constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
            padding: EdgeInsets.zero,
            tooltip: 'Watchlist & Continuity',
            onPressed: _openWatchlistSheet,
          ),
          IconButton(
            icon: Icon(Icons.search, color: _c.textPrimary, size: 21),
            constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
            padding: EdgeInsets.zero,
            tooltip: 'Search videos',
            onPressed: () => setState(() { _page = 'search'; _searchCtrl.clear(); _searchQuery = ''; }),
          ),
          PopupMenuButton<String>(
            icon: Icon(Icons.more_vert, color: _c.textPrimary),
            onSelected: (v) {
              if (v == 'refresh') _service.scanAllVideos(force: true);
              else if (v == 'select') setState(() => _selectMode = true);
              else if (v == 'organize') _showOrganizeMoviesDialog();
              else if (v == 'toggle_private') unawaited(_toggleHidePrivateFolder());
            },
            itemBuilder: (_) => [
              const PopupMenuItem(value: 'organize', child: ListTile(leading: Icon(Icons.drive_file_move_outlined), title: Text('Organize movies into folders…'))),
              PopupMenuItem(
                value: 'toggle_private',
                child: ListTile(
                  leading: Icon(_hidePrivateFolder ? Icons.visibility_outlined : Icons.visibility_off_outlined),
                  title: Text(_hidePrivateFolder ? 'Show Private folder' : 'Hide Private folder'),
                ),
              ),
              const PopupMenuItem(value: 'select', child: ListTile(leading: Icon(Icons.checklist), title: Text('Select'))),
              const PopupMenuItem(value: 'refresh', child: ListTile(leading: Icon(Icons.refresh), title: Text('Refresh'))),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildVideoSelectionBar() {
    final visible = _currentVisibleVideos;
    final selected = visible.where((v) => _selectedVideoPaths.contains(v.filePath)).toList();
    final allSelected = visible.isNotEmpty && selected.length == visible.length;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      color: _kCard,
      child: Row(
        children: [
          IconButton(
            icon: Icon(Icons.close_rounded, color: _c.textPrimary, size: 20),
            tooltip: 'Cancel selection',
            onPressed: _exitVideoSelectMode,
          ),
          Expanded(
            child: Text(
              '${selected.length} selected',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: _c.textPrimary, fontWeight: FontWeight.w700, fontSize: 13.5),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.play_arrow_rounded, color: Color(0xFF38BDF8), size: 24),
            tooltip: 'Play Selected',
            onPressed: selected.isEmpty
                ? null
                : () {
                    final paths = selected.map((v) => v.filePath).toList();
                    setState(() {
                      _customPlayQueue = paths;
                      _customPlayIndex = 0;
                      _selectMode = false;
                      _selectedVideoPaths.clear();
                      _page = 'player';
                    });
                  },
          ),
          IconButton(
            icon: const Icon(Icons.drive_file_move_outlined, color: Color(0xFFFBBF24), size: 21),
            tooltip: 'Move to folder',
            onPressed: selected.isEmpty ? null : () => _moveVideosWithPicker(selected),
          ),
          IconButton(
            icon: const Icon(Icons.delete_outline_rounded, color: Colors.redAccent, size: 21),
            tooltip: 'Delete Selected',
            onPressed: selected.isEmpty ? null : () => _deleteBatchDialog(selected),
          ),
          PopupMenuButton<String>(
            icon: Icon(Icons.more_vert, color: _c.textPrimary, size: 21),
            tooltip: 'More selection actions',
            color: _c.popupBg,
            onSelected: (opt) {
              if (opt == 'toggle_select_all') {
                setState(() {
                  if (allSelected) {
                    _selectedVideoPaths.clear();
                  } else {
                    _selectedVideoPaths.addAll(visible.map((v) => v.filePath));
                  }
                });
              } else if (opt == 'playlist' && selected.isNotEmpty) {
                _addBatchToPlaylistSheet(selected);
              } else if (opt == 'queue' && selected.isNotEmpty) {
                _service.addToQueue(selected);
                _exitVideoSelectMode();
                _toast('Added ${selected.length} videos to queue');
              } else if (opt == 'category' && selected.isNotEmpty) {
                _showBatchCategoryOverrideDialog(selected);
              } else if (opt == 'share' && selected.isNotEmpty) {
                Share.shareXFiles(selected.map((v) => XFile(v.filePath)).toList());
              }
            },
            itemBuilder: (_) => [
              PopupMenuItem(
                value: 'toggle_select_all',
                child: Row(
                  children: [
                    Icon(allSelected ? Icons.deselect_rounded : Icons.select_all_rounded, size: 18),
                    const SizedBox(width: 10),
                    Text(allSelected ? 'Deselect all' : 'Select all'),
                  ],
                ),
              ),
              PopupMenuItem(
                value: 'playlist',
                enabled: selected.isNotEmpty,
                child: const Row(
                  children: [
                    Icon(Icons.playlist_add_rounded, size: 18),
                    SizedBox(width: 10),
                    Text('Add to playlist'),
                  ],
                ),
              ),
              PopupMenuItem(
                value: 'queue',
                enabled: selected.isNotEmpty,
                child: const Row(
                  children: [
                    Icon(Icons.queue_play_next_rounded, size: 18),
                    SizedBox(width: 10),
                    Text('Add to play queue'),
                  ],
                ),
              ),
              PopupMenuItem(
                value: 'category',
                enabled: selected.isNotEmpty,
                child: const Row(
                  children: [
                    Icon(Icons.category_outlined, size: 18),
                    SizedBox(width: 10),
                    Text('Change category…'),
                  ],
                ),
              ),
              PopupMenuItem(
                value: 'share',
                enabled: selected.isNotEmpty,
                child: const Row(
                  children: [
                    Icon(Icons.share_rounded, size: 18),
                    SizedBox(width: 10),
                    Text('Share'),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _showBatchCategoryOverrideDialog(List<VideoFileInfo> videos) async {
    if (videos.isEmpty) return;
    final picked = await showDialog<({VideoCategory? cat, bool cleared})>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _kCard,
        title: Text(
          'Categorize ${videos.length} selected videos',
          style: TextStyle(color: _c.textPrimary, fontSize: 15),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final opt in [
              (label: 'Auto (Smart rule)', cat: null),
              (label: 'Movies', cat: VideoCategory.movie),
              (label: 'Other', cat: VideoCategory.other),
              (label: 'Private', cat: VideoCategory.privateVideo),
            ])
              ListTile(
                dense: true,
                title: Text(opt.label, style: TextStyle(color: _c.textPrimary)),
                onTap: () => Navigator.pop(ctx, (cat: opt.cat, cleared: opt.cat == null)),
              ),
          ],
        ),
      ),
    );
    if (picked == null || !mounted) return;
    for (final v in videos) {
      await _service.setVideoCategoryOverride(v.filePath, picked.cat);
    }
    if (!mounted) return;
    _exitVideoSelectMode();
    _toast(picked.cleared ? 'Reset selected to Auto category' : 'Updated category for ${videos.length} videos');
  }

  void _addBatchToPlaylistSheet(List<VideoFileInfo> videos) {
    showModalBottomSheet(
      context: context,
      backgroundColor: _kCard,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text('Add ${videos.length} Videos to Playlist', style: TextStyle(color: _c.textPrimary, fontSize: 16, fontWeight: FontWeight.bold)),
            ),
            for (final pl in _service.playlists)
              ListTile(
                leading: const Icon(Icons.playlist_play, color: Color(0xFF818CF8)),
                title: Text(pl['name'], style: TextStyle(color: _c.textPrimary)),
                onTap: () {
                  for (final v in videos) {
                    _service.addToPlaylist(pl['name'], v.id);
                  }
                  Navigator.pop(ctx);
                  _exitVideoSelectMode();
                  _toast('Added ${videos.length} videos to ${pl['name']}');
                },
              ),
            ListTile(
              leading: const Icon(Icons.add, color: Color(0xFF818CF8)),
              title: Text('New Playlist', style: TextStyle(color: _c.textPrimary)),
              onTap: () {
                Navigator.pop(ctx);
                _createPlaylistDialog(videoId: videos.first.id);
                _exitVideoSelectMode();
              },
            ),
          ],
        ),
      ),
    );
  }

  void _deleteBatchDialog(List<VideoFileInfo> videos) {
    showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _kCard,
        title: Text('Remove ${videos.length} video${videos.length == 1 ? '' : 's'}?', style: TextStyle(color: _c.textPrimary, fontSize: 15)),
        content: Text(
          'Move to Trash to keep files recoverable, or permanently remove them from storage.',
          style: TextStyle(color: _c.textSecondary, fontSize: 13),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text('Cancel', style: TextStyle(color: _c.textSecondary))),
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'permanent'),
            child: const Text('Delete permanently', style: TextStyle(color: Colors.redAccent)),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, 'trash'),
            child: const Text('Move to Trash'),
          ),
        ],
      ),
    ).then((choice) async {
      if (choice == null) return;
      final res = await FileActionService.deleteItems(
        videos.map((v) => v.filePath).toList(),
        permanent: choice == 'permanent',
        originWorkspace: 'video',
      );
      if (!mounted) return;
      _exitVideoSelectMode();
      await _service.scanAllVideos(force: true);
      if (mounted) _toast(res.summaryMessage);
    });
  }

  // ─── Home Page ─────────────────────────────────────────────────────────────
  Widget _buildHomePage() {
    final openFolder = _openVirtualFolderId != null ? _resolveOpenFolder() : null;
    return Column(
      children: [
        if (_service.isScanning && !_isPullRefreshing && _service.allVideos.isNotEmpty)
          const LinearProgressIndicator(
            minHeight: 2,
            color: Color(0xFF818CF8),
            backgroundColor: Colors.transparent,
          ),
        // Toolbar
        if (_homeTab == 'videos') _buildVideoToolbar(),
        if (_homeTab == 'videos' && openFolder == null)
          _buildBrowseModeStrip(),
        if (_homeTab == 'videos' && openFolder != null && openFolder.kind == VideoFolderKind.movies)
          _buildOrganizeMoviesBanner(),
        if (_homeTab == 'videos' && openFolder != null && openFolder.kind == VideoFolderKind.series)
          _buildSeriesFolderActionBanner(openFolder),
        if (_homeTab == 'videos' && openFolder != null && openFolder.kind == VideoFolderKind.privateFolder)
          _buildPrivateStorageBanner(openFolder.videos),
        Expanded(child: _homeTab == 'videos' ? _buildVideosTab() : _buildPlaylistsTab()),
        // Footer nav
        _buildFooter(),
      ],
    );
  }

  Widget _buildBrowseModeStrip() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      child: Align(
        alignment: Alignment.centerLeft,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final mode in _VideoBrowseMode.values) ...[
                if (mode != _VideoBrowseMode.values.first) const SizedBox(width: 6),
                Material(
                  color: _browseMode == mode ? _kAccent : _kCard,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                    side: BorderSide(color: _browseMode == mode ? _kAccent : _c.borderStrong),
                  ),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(16),
                    onTap: () => unawaited(_setBrowseMode(mode)),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            mode.icon,
                            size: 14,
                            color: _browseMode == mode ? Colors.black : _c.textSecondary,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            mode.label,
                            style: TextStyle(
                              color: _browseMode == mode ? Colors.black : _c.textSecondary,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildOrganizeMoviesBanner() {
    final plan = _service.buildOrganizeMoviesPlan();
    if (plan.isEmpty) return const SizedBox.shrink();
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 2, 12, 6),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: _kCard,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: _kAccent.withValues(alpha: 0.35)),
      ),
      child: Row(
        children: [
          const Icon(Icons.drive_file_move_outlined, color: Color(0xFF818CF8), size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '${plan.length} item${plan.length == 1 ? '' : 's'} can be moved into Movies folder',
              style: TextStyle(color: _c.textSecondary, fontSize: 12),
            ),
          ),
          TextButton(
            onPressed: _showOrganizeMoviesDialog,
            child: const Text('Organize…', style: TextStyle(color: Color(0xFF818CF8), fontWeight: FontWeight.w700, fontSize: 12)),
          ),
        ],
      ),
    );
  }

  Widget _buildPrivateStorageBanner(List<VideoFileInfo> videos) {
    if (videos.isEmpty) return const SizedBox.shrink();
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 2, 12, 6),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: _c.isDark ? const Color(0xFF261638) : const Color(0xFFF3E8FF),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFC084FC).withValues(alpha: 0.45)),
      ),
      child: Row(
        children: [
          const Icon(Icons.lock_outline_rounded, color: Color(0xFF9333EA), size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Hidden from public tabs. Move to Private Storage to hide from Android Gallery.',
              style: TextStyle(color: _c.textSecondary, fontSize: 11.5),
            ),
          ),
          TextButton(
            onPressed: () => _movePrivateToAppStorage(videos),
            child: Text(
              'Move to Vault',
              style: TextStyle(color: _c.isDark ? const Color(0xFFC084FC) : const Color(0xFF7E22CE), fontWeight: FontWeight.w700, fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSeriesFolderActionBanner(VideoVirtualFolder folder) {
    final continuity = _summaryForSeriesFolder(folder);
    if (continuity == null) return const SizedBox.shrink();
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 2, 12, 6),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: _kCard,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFF38BDF8).withValues(alpha: 0.35)),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            FilledButton.tonalIcon(
              style: FilledButton.styleFrom(visualDensity: VisualDensity.compact),
              onPressed: () => _launchInVideoAcquisition(
                title: folder.title,
                episodeCode: continuity.nextEpisodeToGet,
              ),
              icon: const Icon(Icons.download_rounded, size: 15),
              label: Text('Get ${continuity.nextEpisodeToGet}'),
            ),
            if (continuity.missingEpisodeCodes.isNotEmpty) ...[
              const SizedBox(width: 6),
              ActionChip(
                visualDensity: VisualDensity.compact,
                label: Text('Missing (${continuity.missingEpisodeCodes.length})'),
                onPressed: () => _openMissingEpisodesSheet(
                  folder.title,
                  continuity.missingEpisodeCodes,
                ),
              ),
            ],
            if (continuity.watchedFiles.isNotEmpty) ...[
              const SizedBox(width: 6),
              ActionChip(
                visualDensity: VisualDensity.compact,
                label: Text('Clean ${continuity.watchedFiles.length} watched'),
                onPressed: () => _confirmCleanWatchedSeries(folder.title, continuity),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _openMissingEpisodesSheet(
    String seriesTitle,
    List<String> missingCodes,
  ) async {
    if (missingCodes.isEmpty) return;
    if (missingCodes.length == 1) {
      _launchInVideoAcquisition(title: seriesTitle, episodeCode: missingCodes.first);
      return;
    }
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: _kCard,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.all(14),
          children: [
            Text(
              'Missing Episodes — $seriesTitle',
              style: TextStyle(
                color: _c.textPrimary,
                fontSize: 15.5,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            for (final code in missingCodes)
              ListTile(
                dense: true,
                leading: const Icon(Icons.new_releases_outlined, color: Color(0xFFFBBF24), size: 18),
                title: Text('$seriesTitle $code', style: TextStyle(color: _c.textPrimary, fontSize: 13)),
                trailing: FilledButton.tonal(
                  style: FilledButton.styleFrom(visualDensity: VisualDensity.compact),
                  onPressed: () {
                    Navigator.pop(ctx);
                    _launchInVideoAcquisition(title: seriesTitle, episodeCode: code);
                  },
                  child: const Text('Get'),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildDiscoverTabView() {
    return VideoDiscoverView(
      publicVideos: _service.publicVideos,
      isCompleted: _service.isCompleted,
      hasResume: _service.hasResume,
      resumePositionMs: _service.resumePosition,
      favoritePaths: _service.favorites.map((v) => v.filePath).toSet(),
      downloadService: ref.read(downloadServiceProvider),
      onAcquireVideo: _launchInVideoAcquisition,
      onPlayLocalVideo: (v) => _playVideoFromList([v], 0),
      onPlayDownloadedPath: (savePath, filename) {
        final match = _service.allVideos.where((v) => v.filePath == savePath).firstOrNull;
        final f = File(savePath);
        final info = match ??
            VideoFileInfo(
              id: savePath.hashCode,
              filePath: savePath,
              fileName: filename,
              folder: f.parent.path,
              fileSize: f.existsSync() ? f.lengthSync() : 0,
            );
        _playVideoFromList([info], 0);
      },
    );
  }

  // ─── Videos Tab ────────────────────────────────────────────────────────────
  Widget _buildVideosTab() {
    final openFolder = _resolveOpenFolder();
    if (_browseMode == _VideoBrowseMode.discover && openFolder == null) {
      return _buildDiscoverTabView();
    }

    if (_service.allVideos.isEmpty) {
      return RefreshIndicator(
        color: _kAccent,
        backgroundColor: _kCard,
        onRefresh: _handlePullRefresh,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          children: [
            SizedBox(
              height: 300,
              child: Center(
                child: Text(
                  _service.isScanning ? 'Scanning for videos...' : 'No videos found',
                  style: TextStyle(color: _c.textSubtle),
                ),
              ),
            ),
          ],
        ),
      );
    }

    if (_openVirtualFolderId != null && openFolder != null) {
      final videos = _sortVideoList(openFolder.videos);
      return RefreshIndicator(
        color: _kAccent,
        backgroundColor: _kCard,
        onRefresh: _handlePullRefresh,
        child: _renderVideosByDisplayMode(videos),
      );
    }

    if (_browseMode == _VideoBrowseMode.all) {
      return RefreshIndicator(
        color: _kAccent,
        backgroundColor: _kCard,
        onRefresh: _handlePullRefresh,
        child: _renderVideosByDisplayMode(_sortedVideos),
      );
    }

    final folders = _virtualFoldersForMode(_browseMode);
    return RefreshIndicator(
      color: _kAccent,
      backgroundColor: _kCard,
      onRefresh: _handlePullRefresh,
      child: _buildVirtualFolderList(folders),
    );
  }

  Widget _renderVideosByDisplayMode(List<VideoFileInfo> videos) {
    switch (_displayMode) {
      case _VideoDisplayMode.grid:
        return _buildGridVideos(videos);
      case _VideoDisplayMode.list:
        return _buildListVideos(videos);
      case _VideoDisplayMode.details:
        return _buildDetailsVideos(videos);
    }
  }

  Widget _buildVirtualFolderList(List<VideoVirtualFolder> folders) {
    return ListView.builder(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(10, 4, 10, 12),
      itemCount: folders.length,
      itemBuilder: (_, i) {
        final f = folders[i];
        final IconData icon;
        final Color badgeColor;
        switch (f.kind) {
          case VideoFolderKind.movies:
            icon = Icons.movie_creation_outlined;
            badgeColor = const Color(0xFF818CF8);
            break;
          case VideoFolderKind.series:
            icon = Icons.tv_rounded;
            badgeColor = const Color(0xFF38BDF8);
            break;
          case VideoFolderKind.other:
            icon = Icons.video_library_outlined;
            badgeColor = const Color(0xFF94A3B8);
            break;
          case VideoFolderKind.privateFolder:
            icon = Icons.lock_outline_rounded;
            badgeColor = const Color(0xFFC084FC);
            break;
          case VideoFolderKind.storageFolder:
            icon = Icons.folder_outlined;
            badgeColor = const Color(0xFFFBBF24);
            break;
        }
        final continuity = _summaryForSeriesFolder(f);
        return Container(
          margin: const EdgeInsets.only(bottom: 8),
          decoration: BoxDecoration(
            color: _kCard,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: _c.borderStrong, width: 0.6),
          ),
          child: Material(
            type: MaterialType.transparency,
            borderRadius: BorderRadius.circular(12),
            clipBehavior: Clip.antiAlias,
            child: ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            leading: Container(
              width: 52,
              height: 44,
              decoration: BoxDecoration(
                color: badgeColor.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: badgeColor.withValues(alpha: 0.45)),
              ),
              child: Icon(icon, color: badgeColor, size: 24),
            ),
            title: Row(
              children: [
                Expanded(
                  child: Text(
                    f.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: _c.textPrimary, fontSize: 15, fontWeight: FontWeight.w700),
                  ),
                ),
                if (f.newCount > 0) ...[
                  const SizedBox(width: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: const Color(0xFF10B981).withValues(alpha: 0.2),
                      borderRadius: BorderRadius.circular(5),
                      border: Border.all(color: const Color(0xFF10B981), width: 0.8),
                    ),
                    child: Text(
                      '${f.newCount} NEW',
                      style: const TextStyle(color: Color(0xFF10B981), fontSize: 9.5, fontWeight: FontWeight.bold),
                    ),
                  ),
                ],
              ],
            ),
            subtitle: Padding(
              padding: const EdgeInsets.only(top: 3),
              child: Builder(
                builder: (_) {
                  final baseText =
                      '${f.videos.length} video${f.videos.length == 1 ? '' : 's'}  •  ${_fmtSize(f.totalSizeBytes)}${f.watchedCount > 0 ? '  •  ${f.watchedCount} watched' : ''}';
                  if (continuity == null) {
                    return Text(
                      baseText,
                      style: TextStyle(color: _kMuted, fontSize: 12),
                    );
                  }
                  final sortedFolderVideos = _sortVideoList(f.videos);
                  final upNext = continuity.upNext;
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        baseText,
                        style: TextStyle(color: _kMuted, fontSize: 12),
                      ),
                      const SizedBox(height: 5),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          if (upNext != null)
                            _buildSeriesPill(
                              icon: Icons.play_arrow_rounded,
                              label: 'Play ${upNext.episodeCode}',
                              color: const Color(0xFF34D399),
                              onTap: () {
                                final idx = sortedFolderVideos.indexWhere(
                                  (v) => v.filePath == upNext.video.filePath,
                                );
                                _playVideoFromList(
                                  sortedFolderVideos,
                                  idx >= 0 ? idx : 0,
                                );
                              },
                            ),
                          if (continuity.totalEpisodes > 0)
                            _buildSeriesPill(
                              icon: Icons.download_rounded,
                              label: 'Get ${continuity.nextEpisodeToGet}',
                              color: const Color(0xFF38BDF8),
                              onTap: () => _launchInVideoAcquisition(
                                title: f.title,
                                episodeCode: continuity.nextEpisodeToGet,
                              ),
                            ),
                          if (continuity.missingEpisodeCodes.isNotEmpty)
                            _buildSeriesPill(
                              icon: Icons.warning_amber_rounded,
                              label: continuity.missingEpisodeCodes.length == 1
                                  ? 'Missing ${continuity.missingEpisodeCodes.first}'
                                  : 'Missing ${continuity.missingEpisodeCodes.first} (+${continuity.missingEpisodeCodes.length - 1})',
                              color: const Color(0xFFFBBF24),
                              onTap: () => _openMissingEpisodesSheet(
                                f.title,
                                continuity.missingEpisodeCodes,
                              ),
                            ),
                        ],
                      ),
                    ],
                  );
                },
              ),
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                PopupMenuButton<String>(
                  icon: Icon(Icons.more_vert, color: _c.textSubtle, size: 19),
                  color: _c.popupBg,
                  onSelected: (opt) {
                    if (opt == 'play_all') {
                      _playVideoFromList(f.videos, 0);
                    } else if (opt == 'queue') {
                      _service.addToQueue(f.videos);
                      _toast('Added ${f.videos.length} videos to queue');
                    } else if (opt == 'move') {
                      _moveVideosWithPicker(f.videos);
                    } else if (opt == 'clean_watched' && continuity != null) {
                      _confirmCleanWatchedSeries(f.title, continuity);
                    } else if (opt == 'select') {
                      setState(() {
                        _openVirtualFolderId = f.id;
                        _selectMode = true;
                        _selectedVideoPaths.clear();
                      });
                    }
                  },
                  itemBuilder: (_) => [
                    const PopupMenuItem(value: 'play_all', child: Text('Play all')),
                    const PopupMenuItem(value: 'queue', child: Text('Add to play queue')),
                    const PopupMenuItem(value: 'select', child: Text('Select videos')),
                    const PopupMenuItem(value: 'move', child: Text('Move folder videos…')),
                    if (continuity != null && continuity.watchedCount > 0)
                      PopupMenuItem(
                        value: 'clean_watched',
                        child: Text(
                          'Clean watched → Trash (${continuity.watchedCount})',
                          style: const TextStyle(
                            color: Color(0xFFF59E0B),
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                  ],
                ),
                Icon(Icons.chevron_right_rounded, color: _c.textSubtle),
              ],
            ),
            onTap: () => setState(() => _openVirtualFolderId = f.id),
            ),
          ),
        );
      },
    );
  }

  Widget _buildGridVideos([List<VideoFileInfo>? sourceVideos]) {
    final videos = sourceVideos ?? _sortedVideos;
    return LayoutBuilder(builder: (context, constraints) {
      final cols = _videoColumns(constraints.maxWidth);
      return GridView.builder(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(8),
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: cols, crossAxisSpacing: 8, mainAxisSpacing: 8, childAspectRatio: 0.85,
        ),
        itemCount: videos.length,
        itemBuilder: (_, i) => _gridCard(videos[i], i, videos),
      );
    });
  }

  /// Column count for the responsive video grid. Wider / landscape surfaces get
  /// more columns so tiles stay a reasonable size instead of stretching to the
  /// full panel width.
  int _videoColumns(double width) {
    if (width >= 1600) return 6;
    if (width >= 1280) return 5;
    if (width >= 1000) return 4;
    if (width >= 720) return 3;
    if (width >= 480) return 2;
    return 2;
  }

  Widget _gridCard(VideoFileInfo v, int index, List<VideoFileInfo> sourceList) {
    final isCurrent = _service.activeVideoPath == v.filePath;
    final isPlaying = isCurrent && _service.isVideoPlaying;
    final isNew = _service.isNewFile(v.filePath);
    _service.markVideoSighted(v.filePath);
    final progress = _service.resumeProgress(v.filePath);
    final selected = _selectedVideoPaths.contains(v.filePath);
    final parsed = _parsedFor(v);

    return GestureDetector(
      onLongPress: () => _toggleSelectVideo(v),
      onTap: () {
        if (_selectMode) {
          _toggleSelectVideo(v);
          return;
        }
        _playVideoFromList(sourceList, index);
      },
      child: Container(
        decoration: BoxDecoration(
          color: selected
              ? const Color(0xFF38BDF8).withValues(alpha: 0.16)
              : (isCurrent ? _kAccent.withValues(alpha: 0.12) : _kCard),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: selected
                ? const Color(0xFF38BDF8)
                : (isCurrent ? _kAccent : _c.borderStrong),
            width: (selected || isCurrent) ? 2 : 0.5,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  _ThumbnailView(filePath: v.filePath, thumbCache: _thumbCache),
                  if (isCurrent)
                    Container(
                      color: Colors.black38,
                      alignment: Alignment.center,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                        decoration: BoxDecoration(
                          color: _kAccent,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(isPlaying ? Icons.equalizer_rounded : Icons.pause_rounded, color: Colors.black, size: 13),
                            const SizedBox(width: 3),
                            Text(isPlaying ? 'PLAYING' : 'PAUSED', style: const TextStyle(color: Colors.black, fontSize: 9, fontWeight: FontWeight.bold)),
                          ],
                        ),
                      ),
                    ),
                  if (isNew)
                    Positioned(
                      top: 4,
                      left: 4,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                        decoration: BoxDecoration(
                          color: const Color(0xFF10B981),
                          borderRadius: BorderRadius.circular(4),
                          boxShadow: const [BoxShadow(color: Colors.black45, blurRadius: 2)],
                        ),
                        child: const Text('NEW', style: TextStyle(color: Colors.white, fontSize: 9, fontWeight: FontWeight.bold, letterSpacing: 0.5)),
                      ),
                    ),
                  if (_selectMode)
                    Positioned(
                      top: 6,
                      right: 6,
                      child: Icon(
                        selected ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
                        color: selected ? const Color(0xFF38BDF8) : Colors.white70,
                        size: 21,
                      ),
                    )
                  else
                    Positioned(
                      top: 4,
                      right: 4,
                      child: _buildVideoItemMenu(
                        v,
                        sourceVideos: sourceList,
                        iconColor: Colors.white,
                        iconSize: 18,
                      ),
                    ),
                  if (v.fileSize > 0)
                    Positioned(right: 4, bottom: progress > 0 ? 8 : 4, child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                      decoration: BoxDecoration(color: Colors.black87, borderRadius: BorderRadius.circular(4)),
                      child: Text(_fmtSize(v.fileSize), style: const TextStyle(color: Colors.white70, fontSize: 9)),
                    )),
                  if (progress > 0)
                    Positioned(
                      bottom: 0,
                      left: 0,
                      right: 0,
                      child: LinearProgressIndicator(
                        value: progress,
                        minHeight: 3.5,
                        color: _kAccent,
                        backgroundColor: Colors.black38,
                      ),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
              child: Text(parsed.displayTitle, style: TextStyle(color: isCurrent ? _kAccent : _c.textPrimary, fontSize: 12, fontWeight: isCurrent ? FontWeight.bold : FontWeight.w500), maxLines: 2, overflow: TextOverflow.ellipsis),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildListVideos([List<VideoFileInfo>? sourceVideos]) {
    final videos = sourceVideos ?? _sortedVideos;
    return ListView.builder(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.all(8),
      itemCount: videos.length,
      itemBuilder: (_, i) {
        final v = videos[i];
        final isCurrent = _service.activeVideoPath == v.filePath;
        final isPlaying = isCurrent && _service.isVideoPlaying;
        final isNew = _service.isNewFile(v.filePath);
        _service.markVideoSighted(v.filePath);
        final progress = _service.resumeProgress(v.filePath);
        final selected = _selectedVideoPaths.contains(v.filePath);
        final parsed = _parsedFor(v);

        return Container(
          margin: const EdgeInsets.only(bottom: 6),
          decoration: BoxDecoration(
            color: selected
                ? const Color(0xFF38BDF8).withValues(alpha: 0.16)
                : (isCurrent ? _kAccent.withValues(alpha: 0.12) : _kCard),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: selected
                  ? const Color(0xFF38BDF8)
                  : (isCurrent ? _kAccent : _c.borderStrong),
              width: (selected || isCurrent) ? 1.5 : 0.5,
            ),
          ),
          child: Material(
            type: MaterialType.transparency,
            borderRadius: BorderRadius.circular(10),
            clipBehavior: Clip.antiAlias,
            child: ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            onLongPress: () => _toggleSelectVideo(v),
            leading: Stack(
              alignment: Alignment.center,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: SizedBox(width: 52, height: 52, child: _ThumbnailView(filePath: v.filePath, thumbCache: _thumbCache)),
                ),
                if (isCurrent)
                  Container(
                    width: 52,
                    height: 52,
                    decoration: BoxDecoration(color: Colors.black45, borderRadius: BorderRadius.circular(6)),
                    child: Icon(isPlaying ? Icons.equalizer_rounded : Icons.play_arrow_rounded, color: _kAccent, size: 24),
                  ),
              ],
            ),
            title: Row(
              children: [
                Expanded(
                  child: Text(
                    parsed.displayTitle,
                    style: TextStyle(color: isCurrent ? _kAccent : _c.textPrimary, fontSize: 14, fontWeight: isCurrent ? FontWeight.bold : FontWeight.w500),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (isNew) ...[
                  const SizedBox(width: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                    decoration: BoxDecoration(
                      color: const Color(0xFF10B981).withValues(alpha: 0.2),
                      borderRadius: BorderRadius.circular(4),
                      border: Border.all(color: const Color(0xFF10B981), width: 0.8),
                    ),
                    child: const Text('NEW', style: TextStyle(color: Color(0xFF10B981), fontSize: 9, fontWeight: FontWeight.bold, letterSpacing: 0.5)),
                  ),
                ],
              ],
            ),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${v.folder}  •  ${_fmtSize(v.fileSize)}${progress > 0 ? '  •  ${(progress * 100).toInt()}% watched' : ''}',
                  style: TextStyle(color: isCurrent ? _kAccent.withValues(alpha: 0.8) : _kMuted, fontSize: 11),
                ),
                if (progress > 0) ...[
                  const SizedBox(height: 3),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(2),
                    child: LinearProgressIndicator(
                      value: progress,
                      minHeight: 2.5,
                      color: _kAccent,
                      backgroundColor: _c.surfaceHigh,
                    ),
                  ),
                ],
              ],
            ),
            trailing: _selectMode
                ? Icon(
                    selected ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
                    color: selected ? const Color(0xFF38BDF8) : _c.textSubtle,
                  )
                : _buildVideoItemMenu(v, sourceVideos: videos),
            onTap: () {
              if (_selectMode) {
                _toggleSelectVideo(v);
                return;
              }
              _playVideoFromList(videos, i);
            },
            ),
          ),
        );
      },
    );
  }

  Widget _buildDetailsVideos([List<VideoFileInfo>? sourceVideos]) {
    final videos = sourceVideos ?? _sortedVideos;
    return ListView.builder(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.all(8),
      itemCount: videos.length,
      itemBuilder: (_, i) {
        final v = videos[i];
        final isCurrent = _service.activeVideoPath == v.filePath;
        final isPlaying = isCurrent && _service.isVideoPlaying;
        final isNew = _service.isNewFile(v.filePath);
        _service.markVideoSighted(v.filePath);
        final progress = _service.resumeProgress(v.filePath);
        final selected = _selectedVideoPaths.contains(v.filePath);
        final parsed = _parsedFor(v);

        return Container(
          margin: const EdgeInsets.only(bottom: 8),
          decoration: BoxDecoration(
            color: selected
                ? const Color(0xFF38BDF8).withValues(alpha: 0.16)
                : (isCurrent ? _kAccent.withValues(alpha: 0.12) : _kCard),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: selected
                  ? const Color(0xFF38BDF8)
                  : (isCurrent ? _kAccent : _c.borderStrong),
              width: (selected || isCurrent) ? 1.5 : 0.5,
            ),
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onLongPress: () => _toggleSelectVideo(v),
            onTap: () {
              if (_selectMode) {
                _toggleSelectVideo(v);
                return;
              }
              _playVideoFromList(videos, i);
            },
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Stack(
                    alignment: Alignment.center,
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: SizedBox(width: 80, height: 60, child: _ThumbnailView(filePath: v.filePath, thumbCache: _thumbCache)),
                      ),
                      if (isCurrent)
                        Container(
                          width: 80,
                          height: 60,
                          decoration: BoxDecoration(color: Colors.black45, borderRadius: BorderRadius.circular(8)),
                          child: Icon(isPlaying ? Icons.equalizer_rounded : Icons.play_arrow_rounded, color: _kAccent, size: 28),
                        ),
                    ],
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                parsed.displayTitle,
                                style: TextStyle(color: isCurrent ? _kAccent : _c.textPrimary, fontSize: 14, fontWeight: isCurrent ? FontWeight.bold : FontWeight.w600),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            if (isNew) ...[
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF10B981).withValues(alpha: 0.2),
                                  borderRadius: BorderRadius.circular(4),
                                  border: Border.all(color: const Color(0xFF10B981), width: 0.8),
                                ),
                                child: const Text('NEW', style: TextStyle(color: Color(0xFF10B981), fontSize: 9, fontWeight: FontWeight.bold, letterSpacing: 0.5)),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 3),
                        Text(v.folder, style: TextStyle(color: isCurrent ? _kAccent.withValues(alpha: 0.8) : _kMuted, fontSize: 11), maxLines: 1, overflow: TextOverflow.ellipsis),
                        const SizedBox(height: 1),
                        Row(children: [
                          Text(_fmtSize(v.fileSize), style: TextStyle(color: _kMuted, fontSize: 10)),
                          if (progress > 0) ...[
                            Text('  •  ', style: TextStyle(color: _c.textSubtle, fontSize: 10)),
                            Text('${(progress * 100).toInt()}% watched', style: TextStyle(color: _kAccent, fontSize: 10, fontWeight: FontWeight.w600)),
                          ],
                          if (v.dateTime != null) ...[
                            Text('  •  ', style: TextStyle(color: _c.textSubtle, fontSize: 10)),
                            Flexible(
                              child: Text(
                                v.dateTime!.toString().split('.')[0],
                                style: TextStyle(color: _kMuted, fontSize: 10),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ]),
                        if (progress > 0) ...[
                          const SizedBox(height: 4),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(2),
                            child: LinearProgressIndicator(
                              value: progress,
                              minHeight: 2.5,
                              color: _kAccent,
                              backgroundColor: _c.surfaceHigh,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  _buildVideoItemMenu(v, sourceVideos: videos),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  PopupMenuItem<String> _buildPopupMenuRowItem(
    String value,
    IconData icon,
    String label, {
    Color? color,
  }) {
    return PopupMenuItem<String>(
      value: value,
      child: Row(
        children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: color != null ? TextStyle(color: color) : null,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildVideoItemMenu(
    VideoFileInfo v, {
    List<VideoFileInfo>? sourceVideos,
    Color? iconColor,
    double iconSize = 20,
  }) {
    final isFav = _service.isFavorite(v.id);
    final hasResume = _service.hasResume(v.filePath);
    return PopupMenuButton<String>(
      icon: Icon(Icons.more_vert, color: iconColor ?? _c.textSubtle, size: iconSize),
      color: _c.popupBg,
      onSelected: (opt) => _videoMenuAction(opt, v, sourceVideos: sourceVideos),
      itemBuilder: (_) => [
        if (hasResume) _buildPopupMenuRowItem('play_start', Icons.replay_rounded, 'Play from start'),
        _buildPopupMenuRowItem('queue', Icons.queue_play_next_rounded, 'Add to play queue'),
        _buildPopupMenuRowItem('playlist', Icons.playlist_add_rounded, 'Add to playlist'),
        _buildPopupMenuRowItem(
          'favorite',
          isFav ? Icons.favorite_rounded : Icons.favorite_border_rounded,
          isFav ? 'Remove from favourites' : 'Add to favourites',
        ),
        _buildPopupMenuRowItem('category', Icons.category_outlined, 'Change category…'),
        _buildPopupMenuRowItem('move', Icons.drive_file_move_outlined, 'Move to folder…'),
        _buildPopupMenuRowItem('subtitle', Icons.subtitles_outlined, 'Download subtitle'),
        _buildPopupMenuRowItem('info', Icons.info_outline_rounded, 'Details'),
        _buildPopupMenuRowItem('share', Icons.share_rounded, 'Share'),
        const PopupMenuDivider(),
        _buildPopupMenuRowItem('delete', Icons.delete_outline_rounded, 'Delete', color: Colors.redAccent),
      ],
    );
  }

  void _videoMenuAction(String opt, VideoFileInfo v, {List<VideoFileInfo>? sourceVideos}) {
    final queue = sourceVideos ?? _sortedVideos;
    final listIdx = queue.indexOf(v);
    final playList = listIdx >= 0 ? queue : _service.allVideos;
    final playIdx = listIdx >= 0 ? listIdx : _service.allVideos.indexOf(v).clamp(0, _service.allVideos.length - 1);
    if (opt == 'play') {
      _playVideoFromList(playList, playIdx);
    } else if (opt == 'play_start') {
      _service.clearResume(v.filePath);
      _playVideoFromList(playList, playIdx);
    } else if (opt == 'play_all') {
      _playVideoFromList(playList, 0);
    } else if (opt == 'favorite') {
      _service.toggleFavorite(v.id);
      _toast(_service.isFavorite(v.id) ? 'Added to favourites' : 'Removed from favourites');
    } else if (opt == 'share') {
      Share.shareXFiles([XFile(v.filePath)]);
    } else if (opt == 'delete') {
      _deleteDialog(v);
    } else if (opt == 'info') {
      _infoDialog(v);
    } else if (opt == 'category') {
      _showCategoryDialog(v);
    } else if (opt == 'move') {
      _moveVideosWithPicker([v]);
    } else if (opt == 'playlist') {
      _addToPlaylistSheet(v);
    } else if (opt == 'queue') {
      _service.addToQueue([v]);
      _toast('Added to play queue');
    } else if (opt == 'subtitle') {
      _subtitleDownloadDialog(v);
    }
  }

  void _deleteDialog(VideoFileInfo v) {
    showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _kCard,
        title: Text('Remove "${v.fileName}"?', maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: _c.textPrimary, fontSize: 15)),
        content: Text(
          'Move to Trash to keep it recoverable, or permanently delete from storage.',
          style: TextStyle(color: _c.textSecondary, fontSize: 13),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text('Cancel', style: TextStyle(color: _c.textSecondary))),
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'permanent'),
            child: const Text('Delete permanently', style: TextStyle(color: Colors.redAccent)),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, 'trash'),
            child: const Text('Move to Trash'),
          ),
        ],
      ),
    ).then((choice) async {
      if (choice == null) return;
      final res = await FileActionService.deleteItems(
        [v.filePath],
        permanent: choice == 'permanent',
        originWorkspace: 'video',
      );
      if (!mounted) return;
      await _service.scanAllVideos(force: true);
      if (mounted) _toast(res.summaryMessage);
    });
  }

  Future<void> _showOrganizeMoviesDialog() async {
    var targetDir = _service.defaultMoviesDirectory();
    var plan = _service.buildOrganizeMoviesPlan(targetMoviesDir: targetDir);
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) {
        var executing = false;
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            return AlertDialog(
              backgroundColor: _kCard,
              title: Text(
                'Organize Movies into Folders',
                style: TextStyle(color: _c.textPrimary, fontSize: 16, fontWeight: FontWeight.w700),
              ),
              content: SizedBox(
                width: 440,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Destination: $targetDir',
                            style: TextStyle(color: _kMuted, fontSize: 11),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 8),
                        TextButton(
                          onPressed: executing
                              ? null
                              : () async {
                                  final picked = await MakawFolderPicker.pickDirectory(
                                    ctx,
                                    title: 'Choose Movies Folder',
                                    initialPath: targetDir,
                                  );
                                  if (picked != null && picked.isNotEmpty) {
                                    setDialogState(() {
                                      targetDir = picked;
                                      plan = _service.buildOrganizeMoviesPlan(targetMoviesDir: targetDir);
                                    });
                                  }
                                },
                          child: Text('Change', style: TextStyle(color: _kAccent, fontSize: 12)),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    if (plan.isEmpty)
                      Text(
                        'All recognized movies and series episodes are already inside organized folders.',
                        style: TextStyle(color: _kMuted, fontSize: 13),
                      )
                    else ...[
                      Text(
                        '${plan.length} video${plan.length == 1 ? '' : 's'} will be moved with matching subtitles. Watch progress, favorites, and playlists stay linked.',
                        style: TextStyle(color: _c.textSecondary, fontSize: 12.5),
                      ),
                      const SizedBox(height: 10),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 240),
                        child: ListView.separated(
                          shrinkWrap: true,
                          itemCount: plan.length,
                          separatorBuilder: (_, __) => Divider(color: _c.divider, height: 1),
                          itemBuilder: (_, i) {
                            final item = plan[i];
                            final rel = p.relative(item.destinationPath, from: targetDir);
                            return Padding(
                              padding: const EdgeInsets.symmetric(vertical: 6),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    item.displayTitle,
                                    style: TextStyle(color: _c.textPrimary, fontSize: 12.5, fontWeight: FontWeight.w600),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    '→ $rel${item.sidecarMoves.isNotEmpty ? ' (+${item.sidecarMoves.length} sub)' : ''}',
                                    style: TextStyle(color: _kAccent.withValues(alpha: 0.9), fontSize: 11),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: executing ? null : () => Navigator.pop(ctx),
                  child: Text('Cancel', style: TextStyle(color: _c.textSecondary)),
                ),
                if (plan.isNotEmpty)
                  FilledButton(
                    style: FilledButton.styleFrom(backgroundColor: _kAccent),
                    onPressed: executing
                        ? null
                        : () async {
                            setDialogState(() => executing = true);
                            final res = await _service.executeMovePlan(plan);
                            if (!mounted) return;
                            if (ctx.mounted) Navigator.pop(ctx);
                            setState(() {
                              _openVirtualFolderId = null;
                            });
                            if (_selectMode) _exitVideoSelectMode();
                            _toast(
                              'Moved ${res.movedCount} video${res.movedCount == 1 ? '' : 's'}'
                              '${res.failedCount > 0 ? ' (${res.failedCount} failed)' : ''}',
                            );
                          },
                    child: Text(
                      executing
                          ? 'Moving…'
                          : 'Move ${plan.length} File${plan.length == 1 ? '' : 's'}',
                    ),
                  ),
              ],
            );
          },
        );
      },
    );
  }

  Future<void> _checkUpcomingTvMazeEpisode(
    String showTitle, {
    required VideoWatchlistService watchlist,
    required VoidCallback onUpdated,
  }) async {
    if (TvMazeCatalogService.isBlockedQuery(showTitle)) {
      _toast('Private titles are excluded from online lookup');
      return;
    }
    _toast('Checking TVMaze for "$showTitle"…');
    final summary = await TvMazeCatalogService().lookupShowWithEpisodes(showTitle);
    if (!mounted) return;
    if (summary == null) {
      _toast('No upcoming TVMaze info found for "$showTitle"');
      return;
    }

    final nextEp = summary.nextEpisode;
    final nextLabel = nextEp == null
        ? null
        : '${nextEp.episodeCode}${nextEp.airdate != null ? ' (${nextEp.airdate})' : ''}';

    await showDialog<void>(
      context: context,
      builder: (dCtx) => AlertDialog(
        backgroundColor: _kCard,
        title: Text(
          summary.name,
          style: TextStyle(
            color: _c.textPrimary,
            fontSize: 16,
            fontWeight: FontWeight.w700,
          ),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              [
                if (summary.status != null) summary.status!,
                if (summary.networkName != null) summary.networkName!,
                if (summary.fromCache) 'Cached',
              ].join(' • '),
              style: TextStyle(color: _c.textMuted, fontSize: 12),
            ),
            const SizedBox(height: 10),
            if (nextEp != null) ...[
              Text(
                'Next Episode: ${nextEp.episodeCode}${nextEp.name.isNotEmpty ? ' — ${nextEp.name}' : ''}',
                style: const TextStyle(
                  color: Color(0xFF38BDF8),
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (nextEp.airdate != null) ...[
                const SizedBox(height: 4),
                Text(
                  'Airs: ${nextEp.airdate}',
                  style: TextStyle(color: _c.textSecondary, fontSize: 12.5),
                ),
              ],
            ] else
              Text(
                'No upcoming episode scheduled yet on TVMaze.',
                style: TextStyle(color: _c.textSecondary, fontSize: 13),
              ),
            if (summary.summary != null && summary.summary!.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text(
                summary.summary!,
                maxLines: 4,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: _c.textMuted, fontSize: 12),
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dCtx),
            child: Text('Close', style: TextStyle(color: _c.textMuted)),
          ),
          if (nextLabel != null)
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFF38BDF8),
                foregroundColor: Colors.black,
              ),
              onPressed: () async {
                await watchlist.addEntry(
                  title: showTitle,
                  kind: WatchlistItemKind.series,
                  nextExpectedEpisode: nextLabel,
                  sourceHint: 'tvmaze',
                );
                onUpdated();
                if (dCtx.mounted) Navigator.pop(dCtx);
              },
              child: const Text('Update Watchlist'),
            ),
        ],
      ),
    );
  }

  void _launchInVideoAcquisition({
    required String title,
    String? episodeCode,
    String? episodeName,
    String? initialUrl,
  }) {
    final dlMgr = ref.read(downloadServiceProvider);
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => InVideoAcquisitionSheet(
        title: title,
        episodeCode: episodeCode,
        episodeName: episodeName,
        initialUrl: initialUrl,
        downloadService: dlMgr,
        onDownloadCompleted: (item) => unawaited(_onInVideoDownloadCompleted(item)),
      ),
    );
  }

  Future<void> _onInVideoDownloadCompleted(DownloadItem item) async {
    unawaited(_service.scanAllVideos(force: true));
    final savePath = item.savePath?.trim() ?? '';
    if (savePath.isEmpty || OnlineSubtitleService.isBlockedQuery(savePath)) return;
    final query = OnlineSubtitleService.suggestSearchQuery(item.filename);
    if (query.isEmpty) return;
    final subSvc = OnlineSubtitleService();
    try {
      final hits = await subSvc.search(query);
      for (final c in hits.take(2)) {
        final dl = await subSvc.downloadAndParse(c.downloadUrl);
        if (dl.error != null || dl.cues.isEmpty) continue;
        final srtPath = savePath.replaceAll(RegExp(r'\.[^.]+$'), '.srt');
        await File(srtPath).writeAsString(dl.rawText);
        break;
      }
    } catch (_) {
    } finally {
      subSvc.close();
    }
  }

  Widget _buildSeriesPill({
    required IconData icon,
    required String label,
    required Color color,
    required VoidCallback onTap,
  }) {
    return Material(
      color: color.withValues(alpha: 0.16),
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: color.withValues(alpha: 0.55), width: 0.8),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 13, color: color),
              const SizedBox(width: 4),
              Text(
                label,
                style: TextStyle(
                  color: color,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _openWatchlistSheet() async {
    final wl = VideoWatchlistService.instance;
    final feedReg = VideoFeedRegistryService.instance;
    await Future.wait([wl.load(), feedReg.load()]);
    if (!mounted) return;

    final profile = VideoTasteProfile.build(
      _service.publicVideos,
      isCompleted: _service.isCompleted,
      hasResume: _service.hasResume,
      resumePositionMs: _service.resumePosition,
      favoritePaths: _service.favorites.map((v) => v.filePath).toSet(),
    );

    final catalogService = TvMazeCatalogService();
    final dlMgr = ref.read(downloadServiceProvider);
    final discoverCtrl = TextEditingController();
    final directUrlCtrl = TextEditingController();

    final Map<String, SeriesEpisodeGapReport> reconciledMap = {};
    List<TvMazeShowSummary> recommended = const [];
    List<TvMazeShowSummary> searchResults = const [];
    List<VideoCatalogItem> rssItems = const [];
    bool loadingRecs = true;
    bool loadingSearch = false;
    bool loadingRss = false;
    bool initializedLoads = false;

    try {
      await showModalBottomSheet<void>(
      context: context,
      backgroundColor: _kCard,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetCtx) => StatefulBuilder(
        builder: (sheetCtx, setSheetState) {
          if (!initializedLoads) {
            initializedLoads = true;
            unawaited(() async {
              final recs = await catalogService.fetchRecommendedShows(limit: 16);
              if (sheetCtx.mounted) {
                setSheetState(() {
                  recommended = recs;
                  loadingRecs = false;
                });
              }
            }());
            for (final s in profile.activeSeries.take(5)) {
              unawaited(() async {
                final guide = await catalogService.lookupShowGuide(s.displayName);
                if (guide != null && sheetCtx.mounted) {
                  final report = TvMazeCatalogService.reconcileEpisodes(
                    localSeries: s,
                    remoteShow: guide,
                  );
                  setSheetState(() => reconciledMap[s.seriesKey] = report);
                }
              }());
            }
            if (feedReg.feedUrls.isNotEmpty) {
              loadingRss = true;
              unawaited(() async {
                final collected = <VideoCatalogItem>[];
                for (final feedUrl in feedReg.feedUrls.take(4)) {
                  try {
                    final resp = await http.get(Uri.parse(feedUrl)).timeout(const Duration(seconds: 6));
                    if (resp.statusCode == 200) {
                      collected.addAll(
                        RssVideoFeedParser.parseXml(
                          resp.body,
                          sourceName: Uri.tryParse(feedUrl)?.host ?? 'RSS',
                        ).take(8),
                      );
                    }
                  } catch (_) {}
                }
                if (sheetCtx.mounted) {
                  setSheetState(() {
                    rssItems = collected;
                    loadingRss = false;
                  });
                }
              }());
            }
          }

          final guard = wl.guardrails;
          final entries = wl.entries;
          final activeList = searchResults.isNotEmpty ? searchResults : recommended;

          return DefaultTabController(
            length: 3,
            child: DraggableScrollableSheet(
              expand: false,
              initialChildSize: 0.78,
              minChildSize: 0.45,
              maxChildSize: 0.94,
              builder: (_, scrollCtrl) => Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 14, 10, 6),
                    child: Row(
                      children: [
                        const Icon(Icons.explore_rounded, color: Color(0xFF38BDF8), size: 22),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Video Discover & Episodes',
                            style: TextStyle(
                              color: _c.textPrimary,
                              fontSize: 16.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        FilledButton.icon(
                          onPressed: () async {
                            await _promptAddWatchlistItem(sheetCtx, wl);
                            if (sheetCtx.mounted) setSheetState(() {});
                          },
                          icon: const Icon(Icons.add_rounded, size: 16),
                          label: const Text('Track'),
                          style: FilledButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            backgroundColor: _kAccent,
                          ),
                        ),
                      ],
                    ),
                  ),
                  TabBar(
                    labelColor: _kAccent,
                    unselectedLabelColor: _c.textMuted,
                    indicatorColor: _kAccent,
                    tabs: [
                      Tab(text: 'Episodes (${profile.activeSeries.length})'),
                      const Tab(text: 'Discover'),
                      const Tab(text: 'Downloads'),
                    ],
                  ),
                  Expanded(
                    child: TabBarView(
                      children: [
                        // Tab 1: Missing & Next Episodes + Watchlist
                        ListView(
                          controller: scrollCtrl,
                          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                          children: [
                            if (profile.activeSeries.isEmpty)
                              Text(
                                'No local episodic series detected yet. Use Discover or Track to queue upcoming series.',
                                style: TextStyle(color: _c.textMuted, fontSize: 12.5),
                              ),
                            for (final series in profile.activeSeries) ...[
                              () {
                                final report = reconciledMap[series.seriesKey];
                                final nextEp = report?.nextAiredToDownload.isNotEmpty == true
                                    ? report!.nextAiredToDownload.first.episodeCode
                                    : series.nextEpisodeToGet;
                                final nextEpName = report?.nextAiredToDownload.isNotEmpty == true
                                    ? report!.nextAiredToDownload.first.name
                                    : null;
                                final missingList = report != null
                                    ? report.missingEarlierAired.map((e) => e.episodeCode).toList()
                                    : series.missingEpisodeCodes;
                                final upcoming = report?.nextUpcoming;

                                return Container(
                                  margin: const EdgeInsets.only(bottom: 10),
                                  padding: const EdgeInsets.all(12),
                                  decoration: BoxDecoration(
                                    color: _c.surfaceAlt,
                                    borderRadius: BorderRadius.circular(14),
                                    border: Border.all(color: _c.divider, width: 0.7),
                                  ),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Expanded(
                                            child: Text(
                                              series.displayName,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                color: _c.textPrimary,
                                                fontWeight: FontWeight.w700,
                                                fontSize: 14,
                                              ),
                                            ),
                                          ),
                                          if (series.upNext != null)
                                            IconButton(
                                              icon: Icon(Icons.play_circle_fill_rounded,
                                                  color: _kAccent, size: 22),
                                              tooltip: 'Play ${series.upNext!.episodeCode}',
                                              onPressed: () {
                                                Navigator.pop(sheetCtx);
                                                final eps = series.seasons
                                                    .expand((s) => s.episodes.map((e) => e.video))
                                                    .toList();
                                                final idx = eps.indexWhere(
                                                  (v) => v.filePath == series.upNext!.video.filePath,
                                                );
                                                _playVideoFromList(eps, idx >= 0 ? idx : 0);
                                              },
                                            ),
                                        ],
                                      ),
                                      Text(
                                        'Owned: ${series.totalEpisodes} • Latest: S${series.highestSeason.toString().padLeft(2, '0')}E${series.highestEpisodeInLatestSeason.toString().padLeft(2, '0')}',
                                        style: TextStyle(color: _c.textMuted, fontSize: 11.5),
                                      ),
                                      if (upcoming != null) ...[
                                        const SizedBox(height: 3),
                                        Text(
                                          'Upcoming: ${upcoming.episodeCode}${upcoming.airdate != null ? ' • Airs ${upcoming.airdate}' : ''}',
                                          style: const TextStyle(color: Color(0xFF38BDF8), fontSize: 11.5),
                                        ),
                                      ],
                                      const SizedBox(height: 8),
                                      Wrap(
                                        spacing: 8,
                                        runSpacing: 6,
                                        children: [
                                          FilledButton.icon(
                                            style: FilledButton.styleFrom(
                                              visualDensity: VisualDensity.compact,
                                              backgroundColor: const Color(0xFF10B981),
                                              foregroundColor: Colors.black,
                                            ),
                                            icon: const Icon(Icons.download_rounded, size: 15),
                                            label: Text('Get $nextEp'),
                                            onPressed: () => _launchInVideoAcquisition(
                                              title: series.displayName,
                                              episodeCode: nextEp,
                                              episodeName: nextEpName,
                                            ),
                                          ),
                                          if (missingList.isNotEmpty)
                                            OutlinedButton.icon(
                                              style: OutlinedButton.styleFrom(
                                                visualDensity: VisualDensity.compact,
                                              ),
                                              icon: const Icon(Icons.playlist_add_check_rounded, size: 15),
                                              label: Text('Missing: ${missingList.first}${missingList.length > 1 ? ' (+${missingList.length - 1})' : ''}'),
                                              onPressed: () => _launchInVideoAcquisition(
                                                title: series.displayName,
                                                episodeCode: missingList.first,
                                              ),
                                            ),
                                          if (!wl.containsTitle(series.displayName))
                                            IconButton(
                                              icon: const Icon(Icons.bookmark_add_outlined,
                                                  color: Color(0xFF38BDF8), size: 20),
                                              tooltip: 'Track $nextEp',
                                              onPressed: () async {
                                                await wl.addEntry(
                                                  title: series.displayName,
                                                  kind: WatchlistItemKind.series,
                                                  nextExpectedEpisode: nextEp,
                                                );
                                                if (sheetCtx.mounted) setSheetState(() {});
                                              },
                                            ),
                                        ],
                                      ),
                                    ],
                                  ),
                                );
                              }(),
                            ],
                            const Divider(height: 22),
                            Text(
                              'My Watchlist (${entries.length})',
                              style: TextStyle(
                                color: _c.textSecondary,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 6),
                            if (entries.isEmpty)
                              Text(
                                'No tracked series, movies, or anthologies yet.',
                                style: TextStyle(color: _c.textMuted, fontSize: 12),
                              )
                            else
                              for (final entry in entries)
                                ListTile(
                                  dense: true,
                                  contentPadding: EdgeInsets.zero,
                                  leading: Icon(
                                    entry.kind == WatchlistItemKind.movie
                                        ? Icons.movie_outlined
                                        : (entry.kind == WatchlistItemKind.anthology
                                            ? Icons.collections_bookmark_outlined
                                            : Icons.tv_rounded),
                                    color: const Color(0xFF38BDF8),
                                    size: 20,
                                  ),
                                  title: Text(entry.title,
                                      style: TextStyle(color: _c.textPrimary, fontSize: 13.5)),
                                  subtitle: Text(
                                    '${entry.kind.label}${entry.nextExpectedEpisode != null ? ' • Need: ${entry.nextExpectedEpisode}' : ''}',
                                    style: TextStyle(color: _c.textMuted, fontSize: 11.5),
                                  ),
                                  trailing: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      IconButton(
                                        icon: const Icon(Icons.download_rounded,
                                            color: Color(0xFF34D399), size: 19),
                                        tooltip: 'Get in Video Tool',
                                        onPressed: () => _launchInVideoAcquisition(
                                          title: entry.title,
                                          episodeCode: entry.nextExpectedEpisode,
                                        ),
                                      ),
                                      if (entry.kind == WatchlistItemKind.series)
                                        IconButton(
                                          icon: const Icon(Icons.live_tv_rounded,
                                              color: Color(0xFF38BDF8), size: 19),
                                          tooltip: 'Check upcoming episode',
                                          onPressed: () => _checkUpcomingTvMazeEpisode(
                                            entry.title,
                                            watchlist: wl,
                                            onUpdated: () {
                                              if (sheetCtx.mounted) setSheetState(() {});
                                            },
                                          ),
                                        ),
                                      IconButton(
                                        icon: Icon(Icons.delete_outline_rounded,
                                            color: _c.textMuted, size: 19),
                                        onPressed: () async {
                                          await wl.removeEntry(entry.id);
                                          if (sheetCtx.mounted) setSheetState(() {});
                                        },
                                      ),
                                    ],
                                  ),
                                ),
                          ],
                        ),
                        // Tab 2: Live Discover Search & Recommendations
                        ListView(
                          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: TextField(
                                    controller: discoverCtrl,
                                    style: TextStyle(color: _c.textPrimary, fontSize: 13),
                                    decoration: const InputDecoration(
                                      isDense: true,
                                      hintText: 'Search series, anthologies, movies…',
                                      prefixIcon: Icon(Icons.search_rounded, size: 18),
                                      border: OutlineInputBorder(),
                                    ),
                                    onSubmitted: (q) async {
                                      setSheetState(() => loadingSearch = true);
                                      final found = await catalogService.searchShows(q);
                                      if (!sheetCtx.mounted) return;
                                      setSheetState(() {
                                        searchResults = found;
                                        loadingSearch = false;
                                      });
                                    },
                                  ),
                                ),
                                const SizedBox(width: 8),
                                FilledButton(
                                  onPressed: () async {
                                    setSheetState(() => loadingSearch = true);
                                    final found = await catalogService.searchShows(discoverCtrl.text);
                                    if (!sheetCtx.mounted) return;
                                    setSheetState(() {
                                      searchResults = found;
                                      loadingSearch = false;
                                    });
                                  },
                                  child: const Text('Find'),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            if (loadingSearch || loadingRecs)
                              const Padding(
                                padding: EdgeInsets.all(24),
                                child: Center(child: CircularProgressIndicator()),
                              )
                            else if (activeList.isEmpty)
                              Text(
                                'Offline or no results matched. Search or connect to Wi-Fi to browse series.',
                                style: TextStyle(color: _c.textMuted, fontSize: 12.5),
                              )
                            else
                              for (final show in activeList)
                                Card(
                                  color: _c.surfaceAlt,
                                  margin: const EdgeInsets.only(bottom: 8),
                                  child: ListTile(
                                    leading: (show.posterUrl != null)
                                        ? ClipRRect(
                                            borderRadius: BorderRadius.circular(6),
                                            child: Image.network(
                                              show.posterUrl!,
                                              width: 42,
                                              height: 60,
                                              fit: BoxFit.cover,
                                              errorBuilder: (_, __, ___) =>
                                                  const Icon(Icons.tv_rounded, size: 28),
                                            ),
                                          )
                                        : const Icon(Icons.tv_rounded, color: Color(0xFF38BDF8)),
                                    title: Text(
                                      show.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: _c.textPrimary,
                                        fontWeight: FontWeight.w600,
                                        fontSize: 13.5,
                                      ),
                                    ),
                                    subtitle: Text(
                                      [
                                        if (show.rating != null) '★ ${show.rating!.toStringAsFixed(1)}',
                                        if (show.premieredYear != null) '${show.premieredYear}',
                                        if (show.genres.isNotEmpty) show.genres.take(2).join(', '),
                                      ].join(' • '),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(color: _c.textMuted, fontSize: 11.5),
                                    ),
                                    trailing: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        FilledButton.tonal(
                                          style: FilledButton.styleFrom(
                                            visualDensity: VisualDensity.compact,
                                          ),
                                          onPressed: () => _launchInVideoAcquisition(title: show.name),
                                          child: const Text('Get'),
                                        ),
                                        IconButton(
                                          icon: Icon(
                                            wl.containsTitle(show.name)
                                                ? Icons.bookmark_added_rounded
                                                : Icons.bookmark_add_outlined,
                                            color: const Color(0xFF38BDF8),
                                            size: 20,
                                          ),
                                          onPressed: () async {
                                            await wl.addEntry(
                                              title: show.name,
                                              kind: WatchlistItemKind.series,
                                              sourceHint: show.officialSite,
                                            );
                                            if (sheetCtx.mounted) setSheetState(() {});
                                          },
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                          ],
                        ),
                        // Tab 3: In-Video Downloads, RSS Feeds & Guardrails
                        ListView(
                          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                          children: [
                            if (dlMgr != null)
                              ListenableBuilder(
                                listenable: dlMgr,
                                builder: (_, __) {
                                  final vDls = dlMgr.downloads
                                      .where((d) =>
                                          d.filename.toLowerCase().endsWith('.mp4') ||
                                          d.filename.toLowerCase().endsWith('.mkv') ||
                                          d.filename.toLowerCase().endsWith('.webm') ||
                                          d.state == DownloadState.downloading ||
                                          d.state == DownloadState.queued)
                                      .take(5)
                                      .toList();
                                  if (vDls.isEmpty) {
                                    return Text(
                                      'No active video downloads yet.',
                                      style: TextStyle(color: _c.textMuted, fontSize: 12),
                                    );
                                  }
                                  return Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        'Video Downloads (${vDls.length})',
                                        style: TextStyle(
                                          color: _c.textSecondary,
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                      const SizedBox(height: 6),
                                      for (final d in vDls)
                                        ListTile(
                                          dense: true,
                                          contentPadding: EdgeInsets.zero,
                                          title: Text(d.filename,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(color: _c.textPrimary, fontSize: 12.5)),
                                          subtitle: Text(
                                            d.state == DownloadState.completed
                                                ? 'Completed'
                                                : '${d.state.name} • ${(d.progress * 100).round()}%',
                                            style: TextStyle(color: _c.textMuted, fontSize: 11),
                                          ),
                                          trailing: d.state == DownloadState.completed && d.savePath != null
                                              ? IconButton(
                                                  icon: Icon(Icons.play_arrow_rounded, color: _kAccent),
                                                  onPressed: () {
                                                    Navigator.pop(sheetCtx);
                                                    final path = d.savePath!;
                                                    final match = _service.allVideos
                                                        .where((v) => v.filePath == path)
                                                        .firstOrNull;
                                                    final f = File(path);
                                                    final info = match ??
                                                        VideoFileInfo(
                                                          id: path.hashCode,
                                                          filePath: path,
                                                          fileName: d.filename,
                                                          folder: f.parent.path,
                                                          fileSize: f.existsSync()
                                                              ? f.lengthSync()
                                                              : 0,
                                                        );
                                                    if (match == null) {
                                                      unawaited(_service.scanAllVideos(force: true));
                                                    }
                                                    _playVideoFromList([info], 0);
                                                  },
                                                )
                                              : null,
                                        ),
                                      const Divider(height: 18),
                                    ],
                                  );
                                },
                              ),
                            Row(
                              children: [
                                Expanded(
                                  child: TextField(
                                    controller: directUrlCtrl,
                                    style: TextStyle(color: _c.textPrimary, fontSize: 12.5),
                                    decoration: const InputDecoration(
                                      isDense: true,
                                      hintText: 'Direct video URL (https://.../ep.mp4)',
                                      border: OutlineInputBorder(),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                FilledButton(
                                  onPressed: () {
                                    final u = directUrlCtrl.text.trim();
                                    if (!u.startsWith('http://') && !u.startsWith('https://')) {
                                      _toast('Enter a valid http:// or https:// video URL');
                                      return;
                                    }
                                    _launchInVideoAcquisition(
                                      title: Uri.tryParse(u)?.pathSegments.lastOrNull ?? 'Video',
                                      initialUrl: u,
                                    );
                                    directUrlCtrl.clear();
                                  },
                                  child: const Text('Get'),
                                ),
                              ],
                            ),
                            const Divider(height: 22),
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    'RSS / Video Podcast Feeds (${feedReg.feedUrls.length})',
                                    style: TextStyle(
                                      color: _c.textSecondary,
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                                TextButton.icon(
                                  onPressed: () async {
                                    await _promptAddRssFeed(sheetCtx, feedReg);
                                    if (sheetCtx.mounted) setSheetState(() {});
                                  },
                                  icon: const Icon(Icons.rss_feed_rounded, size: 16),
                                  label: const Text('Add RSS'),
                                ),
                              ],
                            ),
                            if (loadingRss)
                              const LinearProgressIndicator(minHeight: 2),
                            for (final ep in rssItems)
                              ListTile(
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                leading: const Icon(Icons.podcasts_rounded, color: Color(0xFFF59E0B), size: 18),
                                title: Text(ep.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(color: _c.textPrimary, fontSize: 12.5)),
                                subtitle: Text(ep.sourceName,
                                    style: TextStyle(color: _c.textMuted, fontSize: 11)),
                                trailing: FilledButton.tonal(
                                  style: FilledButton.styleFrom(visualDensity: VisualDensity.compact),
                                  onPressed: () => _launchInVideoAcquisition(
                                    title: ep.title,
                                    initialUrl: ep.url,
                                  ),
                                  child: const Text('Get'),
                                ),
                              ),
                            const Divider(height: 22),
                            Text(
                              'Auto-Download Guardrails',
                              style: TextStyle(
                                color: _c.textSecondary,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            SwitchListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              title: Text('Wi-Fi only', style: TextStyle(color: _c.textPrimary, fontSize: 13)),
                              value: guard.wifiOnly,
                              activeColor: _kAccent,
                              onChanged: (v) async {
                                await wl.updateGuardrails(guard.copyWith(wifiOnly: v));
                                if (sheetCtx.mounted) setSheetState(() {});
                              },
                            ),
                            SwitchListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              title: Text('Charging only', style: TextStyle(color: _c.textPrimary, fontSize: 13)),
                              value: guard.chargingOnly,
                              activeColor: _kAccent,
                              onChanged: (v) async {
                                await wl.updateGuardrails(guard.copyWith(chargingOnly: v));
                                if (sheetCtx.mounted) setSheetState(() {});
                              },
                            ),
                            SwitchListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              title: Text('Auto-archive watched → Trash',
                                  style: TextStyle(color: _c.textPrimary, fontSize: 13)),
                              value: guard.autoArchiveWatchedToTrash,
                              activeColor: _kAccent,
                              onChanged: (v) async {
                                await wl.updateGuardrails(guard.copyWith(autoArchiveWatchedToTrash: v));
                                if (sheetCtx.mounted) setSheetState(() {});
                              },
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    } finally {
      catalogService.close();
      discoverCtrl.dispose();
      directUrlCtrl.dispose();
    }
  }

  Future<void> _promptAddRssFeed(
    BuildContext parentCtx,
    VideoFeedRegistryService feedReg,
  ) async {
    final urlCtrl = TextEditingController();
    await showDialog<void>(
      context: parentCtx,
      builder: (dCtx) => AlertDialog(
        backgroundColor: _kCard,
        title: Text('Add Video RSS / Atom Feed',
            style: TextStyle(color: _c.textPrimary, fontSize: 15.5)),
        content: TextField(
          controller: urlCtrl,
          autofocus: true,
          style: TextStyle(color: _c.textPrimary),
          decoration: const InputDecoration(
            labelText: 'Feed URL (https://...)',
            hintText: 'https://example.org/feed.xml',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dCtx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () async {
              final ok = await feedReg.addFeedUrl(urlCtrl.text);
              if (!dCtx.mounted) return;
              Navigator.pop(dCtx);
              if (!ok && mounted) _toast('Enter a valid http:// or https:// feed URL');
            },
            child: const Text('Add'),
          ),
        ],
      ),
    );
    urlCtrl.dispose();
  }

  Future<void> _promptAddWatchlistItem(
    BuildContext parentCtx,
    VideoWatchlistService wl,
  ) async {
    final titleCtrl = TextEditingController();
    final epCtrl = TextEditingController();
    var kind = WatchlistItemKind.series;
    await showDialog<void>(
      context: parentCtx,
      builder: (dCtx) => StatefulBuilder(
        builder: (dCtx, setDlg) => AlertDialog(
          backgroundColor: _kCard,
          title: Text('Track Title', style: TextStyle(color: _c.textPrimary, fontSize: 15.5)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: titleCtrl,
                autofocus: true,
                style: TextStyle(color: _c.textPrimary),
                decoration: const InputDecoration(
                  labelText: 'Series / Movie / Anthology',
                  hintText: 'e.g. Severance',
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: epCtrl,
                style: TextStyle(color: _c.textPrimary),
                decoration: const InputDecoration(
                  labelText: 'Next episode / part (optional)',
                  hintText: 'e.g. S03E01',
                ),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 6,
                children: WatchlistItemKind.values.map((k) {
                  return ChoiceChip(
                    label: Text(k.label),
                    selected: kind == k,
                    onSelected: (_) => setDlg(() => kind = k),
                  );
                }).toList(),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dCtx),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () async {
                await wl.addEntry(
                  title: titleCtrl.text,
                  kind: kind,
                  nextExpectedEpisode: epCtrl.text,
                );
                if (dCtx.mounted) Navigator.pop(dCtx);
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    titleCtrl.dispose();
    epCtrl.dispose();
  }

  Future<void> _confirmCleanWatchedSeries(
    String seriesTitle,
    VideoSeriesSummary summary,
  ) async {
    if (summary.watchedFiles.isEmpty) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _kCard,
        title: Text(
          'Clean watched episodes?',
          style: TextStyle(color: _c.textPrimary, fontSize: 16),
        ),
        content: Text(
          'Move ${summary.watchedCount} watched episode${summary.watchedCount == 1 ? '' : 's'} of "$seriesTitle" (${_fmtSize(summary.watchedBytes)}) to Trash? Unwatched episodes stay untouched and you can restore trashed files anytime.',
          style: TextStyle(color: _c.textSecondary, fontSize: 13),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text(
              'Move to Trash',
              style: TextStyle(
                color: Color(0xFFF59E0B),
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final paths = summary.watchedFiles.map((v) => v.filePath).toList();
    final res = await FileActionService.deleteItems(
      paths,
      permanent: false,
      originWorkspace: 'videos',
    );
    if (!mounted) return;
    _toast(res.summaryMessage);
    if (res.succeeded > 0) {
      await _service.scanAllVideos(force: true);
    }
  }

  Future<void> _moveVideosWithPicker(List<VideoFileInfo> videos) async {
    if (videos.isEmpty) return;
    final initialDir = p.dirname(videos.first.filePath);
    final destDir = await MakawFolderPicker.pickDirectory(
      context,
      title: 'Move to folder',
      initialPath: initialDir.isNotEmpty ? initialDir : _service.defaultMoviesDirectory(),
    );
    if (destDir == null || destDir.isEmpty || !mounted) return;
    final plan = _service.buildMoveVideosPlan(videos, destDir);
    if (plan.isEmpty) {
      _toast('Videos are already in that folder');
      return;
    }
    final res = await _service.executeMovePlan(plan);
    if (!mounted) return;
    if (_selectMode) _exitVideoSelectMode();
    setState(() {});
    _toast(
      'Moved ${res.movedCount} video${res.movedCount == 1 ? '' : 's'}'
      '${res.failedCount > 0 ? ' (${res.failedCount} failed)' : ''}',
    );
  }

  Future<void> _showCategoryDialog(VideoFileInfo v) async {
    final current = _service.categoryOverrides[v.filePath];
    final picked = await showDialog<({VideoCategory? cat, bool cleared})>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _kCard,
        title: Text(
          'Categorize ${v.fileName}',
          style: TextStyle(color: _c.textPrimary, fontSize: 15),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final opt in [
              (label: 'Auto (Smart rule)', cat: null),
              (label: 'Movies', cat: VideoCategory.movie),
              (label: 'Other', cat: VideoCategory.other),
              (label: 'Private', cat: VideoCategory.privateVideo),
            ])
              ListTile(
                dense: true,
                title: Text(opt.label, style: TextStyle(color: _c.textPrimary)),
                trailing: (current == opt.cat)
                    ? const Icon(Icons.check_rounded, color: Color(0xFF818CF8))
                    : null,
                onTap: () => Navigator.pop(ctx, (cat: opt.cat, cleared: opt.cat == null)),
              ),
          ],
        ),
      ),
    );
    if (picked == null || !mounted) return;
    await _service.setVideoCategoryOverride(v.filePath, picked.cat);
    if (!mounted) return;
    _toast(picked.cleared ? 'Reset to Auto category' : 'Category updated');
  }

  Future<void> _movePrivateToAppStorage(List<VideoFileInfo> videos) async {
    if (videos.isEmpty) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _kCard,
        title: Text('Move to Private Storage?', style: TextStyle(color: _c.textPrimary, fontSize: 15)),
        content: Text(
          'Move ${videos.length} file${videos.length == 1 ? '' : 's'} into Makaw\'s .nomedia private storage so other gallery apps hide ${videos.length == 1 ? 'it' : 'them'} cleanly?',
          style: TextStyle(color: _c.textSecondary, fontSize: 13),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('Cancel', style: TextStyle(color: _c.textSecondary)),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: const Color(0xFFC084FC)),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Move'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final res = await _service.moveVideosToPrivateStorage(videos);
    if (!mounted) return;
    setState(() => _openVirtualFolderId = null);
    _toast('Moved ${res.movedCount} video${res.movedCount == 1 ? '' : 's'} to Private Storage');
  }

  void _infoDialog(VideoFileInfo v) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _kCard, title: Text(v.fileName, style: TextStyle(color: _c.textPrimary, fontSize: 15)),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          _infoRow('File', v.fileName),
          _infoRow('Folder', v.folder),
          _infoRow('Path', v.filePath),
          _infoRow('Size', _fmtSize(v.fileSize)),
          _infoRow('Modified', v.dateTime?.toString().split('.')[0] ?? ''),
        ]),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close', style: TextStyle(color: Color(0xFF818CF8))))],
      ),
    );
  }

  Widget _infoRow(String label, String val) { return Padding(padding: const EdgeInsets.symmetric(vertical: 2), child: Row(children: [SizedBox(width: 80, child: Text('$label:', style: TextStyle(color: _c.textSubtle, fontSize: 12))), Expanded(child: Text(val, style: TextStyle(color: _c.textPrimary, fontSize: 12)))])); }

  String _fmtSize(int bytes) { if (bytes < 1024) return '$bytes B'; if (bytes < 1048576) return '${(bytes / 1024).toStringAsFixed(1)} KB'; return '${(bytes / 1048576).toStringAsFixed(1)} MB'; }

  // ─── Playlists Tab ────────────────────────────────────────────────────────
  Widget _buildPlaylistsTab() {
    final pls = _service.playlists;
    if (pls.isEmpty) return Center(child: Text('No playlists', style: TextStyle(color: _c.textSubtle)));
    return ListView.builder(
      padding: const EdgeInsets.all(12),
      itemCount: pls.length,
      itemBuilder: (_, i) {
        final pl = pls[i];
        final count = (pl['videoIds'] as List).length;
        return Container(
          margin: const EdgeInsets.only(bottom: 10),
          decoration: BoxDecoration(color: _kCard, borderRadius: BorderRadius.circular(12)),
          child: ListTile(
            leading: const Icon(Icons.playlist_play, color: Color(0xFF818CF8)),
            title: Text(pl['name'], style: TextStyle(color: _c.textPrimary)),
            subtitle: Text('$count videos', style: TextStyle(color: _kMuted, fontSize: 12)),
            trailing: IconButton(
              icon: const Icon(Icons.delete_outline, color: Colors.redAccent, size: 20),
              onPressed: () { _service.deletePlaylist(pl['name']); _toast('Playlist deleted'); },
            ),
          ),
        );
      },
    );
  }

  // ─── Search Page ──────────────────────────────────────────────────────────
  Widget _buildSearchPage() {
    final filtered = _searchQuery.isEmpty ? _service.allVideos
        : _service.allVideos.where((v) => v.fileName.toLowerCase().contains(_searchQuery)).toList();
    if (filtered.isEmpty) return Center(child: Text('No results', style: TextStyle(color: _c.textSubtle)));
    return ListView.builder(
      padding: const EdgeInsets.all(12),
      itemCount: filtered.length,
      itemBuilder: (_, i) {
        final v = filtered[i];
        return Container(
          margin: const EdgeInsets.only(bottom: 8),
          decoration: BoxDecoration(color: _kCard, borderRadius: BorderRadius.circular(10)),
          child: ListTile(
            leading: ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: Container(width: 48, height: 48, color: _c.surfaceHigh, child: const Icon(Icons.videocam, color: Color(0xFF818CF8), size: 24)),
            ),
            title: Text(v.fileName, style: TextStyle(color: _c.textPrimary, fontSize: 13), overflow: TextOverflow.ellipsis),
            subtitle: Text(v.folder, style: TextStyle(color: _kMuted, fontSize: 11)),
            trailing: _buildVideoItemMenu(v, sourceVideos: filtered, iconSize: 18),
            onTap: () => setState(() { _playIndex = _service.allVideos.indexOf(v); _page = 'player'; }),
          ),
        );
      },
    );
  }

  // ─── Browse Page ──────────────────────────────────────────────────────────
  Widget _buildBrowsePage() {
    return Column(
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Row(children: [
            _browseTab('Favourites', _browseSection == 'favourites'),
            const SizedBox(width: 8),
            _browseTab('Storages', _browseSection == 'storages'),
          ]),
        ),
        Expanded(child: _buildBrowseSection()),
      ],
    );
  }

  Widget _browseTab(String label, bool active) {
    return GestureDetector(
      onTap: () => setState(() => _browseSection = label.toLowerCase()),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
        decoration: BoxDecoration(
          color: active ? _kAccent : _kCard,
          borderRadius: BorderRadius.circular(16),
          border: active ? null : Border.all(color: _c.border),
        ),
        child: Text(label, style: TextStyle(color: active ? Colors.black : _c.textPrimary, fontSize: 13, fontWeight: FontWeight.w500)),
      ),
    );
  }

  Widget _buildBrowseSection() {
    if (_browseSection == 'favourites') return _buildBrowseFavourites();
    if (_browseSection == 'storages') return _buildBrowseStorages();
    return _buildBrowseFavourites();
  }

  String _folderName(String path) {
    final sep = path.contains('\\') ? '\\' : '/';
    final segs = path.split(sep);
    return segs.where((s) => s.isNotEmpty).lastOrNull ?? path;
  }

  Widget _buildBrowseFavourites() {
    final favFolders = _service.favoriteFolders.entries.toList()..sort((a, b) => b.value.length.compareTo(a.value.length));
    if (favFolders.isEmpty) return Center(child: Text('No favourites yet', style: TextStyle(color: _c.textSubtle)));
    return ListView.builder(
      padding: const EdgeInsets.all(12),
      itemCount: favFolders.length,
      itemBuilder: (_, i) {
        final entry = favFolders[i];
        return Container(
          margin: const EdgeInsets.only(bottom: 10),
          decoration: BoxDecoration(color: _kCard, borderRadius: BorderRadius.circular(12)),
          child: ListTile(
            leading: const Icon(Icons.folder, color: Color(0xFF818CF8)),
            title: Text(_folderName(entry.key), style: TextStyle(color: _c.textPrimary, fontWeight: FontWeight.w500)),
            subtitle: Text('${entry.value.length} videos  •  ${entry.key}', style: TextStyle(color: _kMuted, fontSize: 11)),
            trailing: PopupMenuButton<String>(
              icon: Icon(Icons.more_vert, color: _c.textSubtle, size: 18),
              onSelected: (opt) {
                if (opt == 'play') { _service.setQueue(entry.value, 0); _openFolderSheet(entry.key, entry.value); }
                else if (opt == 'queue') { _service.addToQueue(entry.value); _toast('Added ${entry.value.length} videos to play queue'); }
                else if (opt == 'remove_fav') { _service.toggleFavoriteFolder(entry.key); _toast('Removed from favourites'); }
              },
              itemBuilder: (_) => [
                const PopupMenuItem(value: 'play', child: Text('Play')),
                const PopupMenuItem(value: 'queue', child: Text('Add to play queue')),
                const PopupMenuItem(value: 'remove_fav', child: Text('Remove from favourites')),
              ],
            ),
            onTap: () => _openFolderSheet(entry.key, entry.value),
          ),
        );
      },
    );
  }

  // Directory tree state for Storages
  String _storageRoot = '';
  String _storagePath = '';

  Widget _buildBrowseStorages() {
    if (_storageRoot.isEmpty) {
      return FutureBuilder<List<Map<String, String>>>(
        future: _getAvailableStorages(),
        builder: (context, snapshot) {
          final storages = snapshot.data ?? <Map<String, String>>[];
          if (!snapshot.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          if (storages.isEmpty) {
            return Center(child: Text('No external storage found', style: TextStyle(color: _kMuted)));
          }
          return ListView(
            padding: const EdgeInsets.all(12),
            children: [
              for (int i = 0; i < storages.length; i++) ...[
                if (i > 0) const SizedBox(height: 8),
                _storageRootTile(storages[i]['path']!, storages[i]['label']!),
              ],
            ],
          );
        },
      );
    }
    return Column(
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: Row(children: [
            IconButton(icon: const Icon(Icons.arrow_back, color: Colors.white, size: 20), constraints: const BoxConstraints(minWidth: 40, minHeight: 40), onPressed: () {
              if (_storagePath.isEmpty) setState(() { _storageRoot = ''; _storagePath = ''; });
              else { final p = _storagePath.substring(0, _storagePath.lastIndexOf(RegExp(r'[/\\]'))); setState(() => _storagePath = p.isEmpty ? _storageRoot : p); }
            }),
            const SizedBox(width: 8),
            Expanded(child: Text(_folderName(_storagePath.isEmpty ? _storageRoot : _storagePath), style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.bold), overflow: TextOverflow.ellipsis)),
          ]),
        ),
        Expanded(child: _buildStorageDirContent()),
      ],
    );
  }

  Future<List<Map<String, String>>> _getAvailableStorages() async {
    if (PlatformPaths.isDesktop) {
      final h = PlatformPaths.home();
      final result = <Map<String, String>>[];
      for (final dir in [PlatformPaths.home(), PlatformPaths.defaultDownloadsHint()]) {
        if (dir.isNotEmpty && await Directory(dir).exists()) {
          result.add({'path': dir, 'label': dir == h ? 'Home' : 'Downloads'});
        }
      }
      return result;
    }
    final candidates = [
      {'path': '/storage/emulated/0', 'label': 'Internal Storage'},
      {'path': '/storage/0000-0000', 'label': 'SD Card'},
      {'path': '/storage/extSdCard', 'label': 'External SD'},
    ];
    final result = <Map<String, String>>[];
    for (final c in candidates) {
      if (await Directory(c['path']!).exists()) {
        result.add(c);
      }
    }
    return result;
  }

  Widget _storageRootTile(String rootPath, String label) {
    return Container(
      decoration: BoxDecoration(color: _kCard, borderRadius: BorderRadius.circular(12)),
      child: ListTile(
        leading: const Icon(Icons.phone_android, color: Color(0xFF818CF8)),
        title: Text(label, style: TextStyle(color: _c.textPrimary, fontWeight: FontWeight.w600)),
        subtitle: Text(rootPath, style: TextStyle(color: _kMuted, fontSize: 11)),
        trailing: Icon(Icons.chevron_right, color: _c.textSubtle),
        onTap: () async {
          final dir = Directory(rootPath);
          if (await dir.exists()) setState(() { _storageRoot = rootPath; _storagePath = ''; });
          else _toast('Not available');
        },
      ),
    );
  }

  Widget _buildStorageDirContent() {
    final path = _storagePath.isEmpty ? _storageRoot : _storagePath;
    return FutureBuilder<List<FileSystemEntity>>(
      future: Directory(path).list(recursive: false, followLinks: false).toList(),
      builder: (_, snap) {
        if (!snap.hasData) return const Center(child: CircularProgressIndicator(color: Color(0xFF818CF8)));
        final items = snap.data!;
        final dirs = items.whereType<Directory>().where((d) => !d.path.contains('/.') && !d.path.contains('\\.')).toList()..sort((a, b) => a.path.compareTo(b.path));
        final videoFiles = items.whereType<File>().where((f) => ['.mp4', '.mkv', '.webm', '.avi', '.mov', '.flv', '.wmv', '.3gp'].any((e) => f.path.toLowerCase().endsWith(e))).toList()..sort((a, b) => a.path.compareTo(b.path));
        if (dirs.isEmpty && videoFiles.isEmpty) return Center(child: Text('Empty folder', style: TextStyle(color: _c.textSubtle)));
        return ListView.builder(
          padding: const EdgeInsets.all(12),
          itemCount: dirs.length + videoFiles.length,
          itemBuilder: (_, i) {
            if (i < dirs.length) {
              final d = dirs[i];
              final localVideos = (){ try { return Directory(d.path).listSync(recursive: false).whereType<File>().where((f) => ['.mp4', '.mkv', '.webm', '.avi', '.mov', '.flv', '.wmv', '.3gp'].any((e) => f.path.toLowerCase().endsWith(e))).length; } catch(_){return 0;} }();
              return Container(
                margin: const EdgeInsets.only(bottom: 6),
                decoration: BoxDecoration(color: _kCard, borderRadius: BorderRadius.circular(10)),
                child: ListTile(
                  dense: true,
                  leading: const Icon(Icons.folder, color: Color(0xFF818CF8), size: 22),
                  title: Text(_folderName(d.path), style: TextStyle(color: _c.textPrimary, fontSize: 13)),
                  subtitle: localVideos > 0 ? Text('$localVideos videos', style: TextStyle(color: _kMuted, fontSize: 10)) : null,
                  trailing: PopupMenuButton<String>(
                    icon: Icon(Icons.more_vert, color: _c.textSubtle, size: 16),
                    color: _c.popupBg,
                    onSelected: (opt) {
                      final folderName = _folderName(d.path);
                      final folderVideos = _service.allVideos
                          .where((v) => v.filePath.startsWith('${d.path}${Platform.pathSeparator}'))
                          .toList();
                      if (opt == 'play') {
                        if (folderVideos.isNotEmpty) {
                          _playVideoFromList(folderVideos, 0);
                        } else {
                          _toast('No indexed videos in this folder');
                        }
                      } else if (opt == 'queue') {
                        if (folderVideos.isNotEmpty) {
                          _service.addToQueue(folderVideos);
                          _toast('Added ${folderVideos.length} videos to play queue');
                        } else {
                          _toast('No indexed videos in this folder');
                        }
                      } else if (opt == 'fav') {
                        _service.toggleFavoriteFolder(folderName);
                        _toast(_service.isFavoriteFolder(folderName)
                            ? 'Added to favourites'
                            : 'Removed from favourites');
                      } else if (opt == 'scan') {
                        _service.scanAllVideos(force: true);
                        _toast('Scanning...');
                      }
                    },
                    itemBuilder: (_) {
                      final isFavFolder = _service.isFavoriteFolder(_folderName(d.path));
                      return [
                        const PopupMenuItem(value: 'play', child: Text('Play all')),
                        const PopupMenuItem(value: 'queue', child: Text('Add to play queue')),
                        PopupMenuItem(
                          value: 'fav',
                          child: Text(isFavFolder ? 'Remove from favourites' : 'Add to favourites'),
                        ),
                        const PopupMenuItem(value: 'scan', child: Text('Rescan folder')),
                      ];
                    },
                  ),
                  onTap: () => setState(() => _storagePath = d.path),
                ),
              );
            }
            final f = videoFiles[i - dirs.length];
            final v = _service.allVideos.where((v) => v.filePath == f.path).firstOrNull;
            return Container(
              margin: const EdgeInsets.only(bottom: 4),
              decoration: BoxDecoration(color: _kCard, borderRadius: BorderRadius.circular(8)),
              child: ListTile(
                dense: true,
                leading: Container(width: 36, height: 36, decoration: BoxDecoration(color: _c.surfaceHigh, borderRadius: BorderRadius.circular(4)), child: const Icon(Icons.videocam, color: Color(0xFF818CF8), size: 18)),
                title: Text(_folderName(f.path), style: TextStyle(color: _c.textPrimary, fontSize: 12), overflow: TextOverflow.ellipsis),
                onTap: () { if (v != null) { final idx = _service.allVideos.indexOf(v); setState(() { _playIndex = idx; _page = 'player'; }); } },
              ),
            );
          },
        );
      },
    );
  }

  void _openFolderSheet(String title, List<VideoFileInfo> videos) {
    showModalBottomSheet(
      context: context, backgroundColor: _kDark, isScrollControlled: true,
      builder: (_) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.85, maxChildSize: 0.95, minChildSize: 0.5,
        builder: (_, sc) => Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
              child: Row(children: [
                IconButton(icon: Icon(Icons.close, color: _c.textPrimary), onPressed: () => Navigator.pop(context)),
                const SizedBox(width: 8),
                Expanded(child: Text(title, style: TextStyle(color: _c.textPrimary, fontSize: 16, fontWeight: FontWeight.bold))),
                Text('${videos.length}', style: TextStyle(color: _c.textSubtle, fontSize: 12)),
                const SizedBox(width: 8),
              ]),
            ),
            Expanded(child: LayoutBuilder(
              builder: (_, constraints) => GridView.builder(
              controller: sc,
              padding: const EdgeInsets.all(12),
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: _videoColumns(constraints.maxWidth), mainAxisSpacing: 10, crossAxisSpacing: 10, childAspectRatio: 0.75,
              ),
              itemCount: videos.length,
              itemBuilder: (_, i) => GestureDetector(
                onTap: () { final idx = _service.allVideos.indexOf(videos[i]); Navigator.pop(context); setState(() { _playIndex = idx; _page = 'player'; }); },
                child: Container(
                  decoration: BoxDecoration(color: _kCard, borderRadius: BorderRadius.circular(10), border: Border.all(color: _c.borderStrong, width: 0.5)),
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Container(
                          width: double.infinity, color: _c.surfaceHigh,
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              Container(color: _c.surfaceHigh, child: const Icon(Icons.videocam, color: Color(0xFF818CF8), size: 36)),
                              Positioned(
                                right: 4, bottom: 4,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                                  decoration: BoxDecoration(color: Colors.black87, borderRadius: BorderRadius.circular(4)),
                                  child: Text(videos[i].fileSize > 0 ? '${(videos[i].fileSize / 1048576).toStringAsFixed(1)}MB' : '', style: const TextStyle(color: Colors.white70, fontSize: 9)),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.all(8),
                        child: Text(videos[i].fileName, style: TextStyle(color: _c.textPrimary, fontSize: 11), maxLines: 2, overflow: TextOverflow.ellipsis),
                      ),
                    ],
                  ),
                ),
              ),
            ))),
          ],
        ),
      ),
    );
  }

  // ─── Playlists Page ───────────────────────────────────────────────────────
  Widget _buildPlaylistsPage() {
    final pls = _service.playlists;
    return Stack(
      children: [
        pls.isEmpty
            ? Center(child: Text('No playlists', style: TextStyle(color: _c.textSubtle)))
            : ListView.builder(
                padding: const EdgeInsets.all(12),
                itemCount: pls.length,
                itemBuilder: (_, i) {
                  final pl = pls[i];
                  final videos = _service.getPlaylistVideos(pl['name']);
                  return Container(
                    margin: const EdgeInsets.only(bottom: 10),
                    decoration: BoxDecoration(color: _kCard, borderRadius: BorderRadius.circular(12)),
                    child: ListTile(
                      leading: const Icon(Icons.playlist_play, color: Color(0xFF818CF8)),
                      title: Text(pl['name'], style: TextStyle(color: _c.textPrimary)),
                      subtitle: Text('${videos.length} videos', style: TextStyle(color: _kMuted, fontSize: 12)),
                      onTap: videos.isNotEmpty ? () => _openPlaylistVideos(pl['name'], videos) : null,
                      trailing: IconButton(
                        icon: const Icon(Icons.delete_outline, color: Colors.redAccent, size: 20),
                        onPressed: () { _service.deletePlaylist(pl['name']); _toast('Playlist deleted'); },
                      ),
                    ),
                  );
                },
              ),
        Positioned(
          bottom: 16, right: 16,
          child: FloatingActionButton.small(
            backgroundColor: _kAccent,
            onPressed: () => _createPlaylistDialog(),
            child: const Icon(Icons.add, color: Colors.black),
          ),
        ),
      ],
    );
  }

  void _createPlaylistDialog({int? videoId}) {
    final ctrl = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _kCard,
        title: Text('New Playlist', style: TextStyle(color: _c.textPrimary)),
        content: TextField(controller: ctrl, autofocus: true, style: TextStyle(color: _c.textPrimary),
          decoration: InputDecoration(hintText: 'Playlist name', hintStyle: TextStyle(color: _c.textSubtle))),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text('Cancel', style: TextStyle(color: _c.textSecondary))),
          TextButton(onPressed: () {
            final name = ctrl.text.trim();
            if (name.isNotEmpty) {
              _service.createPlaylist(name);
              if (videoId != null && videoId > 0) {
                _service.addToPlaylist(name, videoId);
                _toast('Created "$name" and added video');
              } else {
                _toast('Playlist created');
              }
            }
            Navigator.pop(ctx);
          }, child: const Text('Create', style: TextStyle(color: Color(0xFF818CF8)))),
        ],
      ),
    );
  }

  void _openPlaylistVideos(String plName, List<VideoFileInfo> videos) {
    showModalBottomSheet(
      context: context, backgroundColor: _kDark, isScrollControlled: true,
      builder: (_) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.75, maxChildSize: 0.95, minChildSize: 0.5,
        builder: (_, sc) => Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(12),
              child: Row(children: [
                IconButton(icon: Icon(Icons.close, color: _c.textPrimary), onPressed: () => Navigator.pop(context)),
                const SizedBox(width: 8),
                Expanded(child: Text(plName, style: TextStyle(color: _c.textPrimary, fontSize: 16, fontWeight: FontWeight.bold))),
                TextButton.icon(onPressed: () { final first = videos.isNotEmpty ? _service.allVideos.indexOf(videos[0]) : 0; Navigator.pop(context); setState(() { _playIndex = first; _page = 'player'; }); }, icon: const Icon(Icons.play_arrow, size: 18, color: Color(0xFF818CF8)), label: const Text('Play All', style: TextStyle(color: Color(0xFF818CF8)))),
              ]),
            ),
            Expanded(child: ListView.builder(
              controller: sc, itemCount: videos.length,
              itemBuilder: (_, i) => ListTile(
                leading: ClipRRect(borderRadius: BorderRadius.circular(6), child: Container(width: 44, height: 44, color: _c.surfaceHigh, child: const Icon(Icons.videocam, color: Color(0xFF818CF8), size: 20))),
                title: Text(videos[i].fileName, style: TextStyle(color: _c.textPrimary, fontSize: 13), overflow: TextOverflow.ellipsis),
                trailing: IconButton(
                  icon: const Icon(Icons.remove_circle_outline, color: Colors.redAccent, size: 20),
                  tooltip: 'Remove from playlist',
                  onPressed: () {
                    _service.removeFromPlaylist(plName, videos[i].id);
                    _toast('Removed from $plName');
                    Navigator.pop(context);
                  },
                ),
                onTap: () { final idx = _service.allVideos.indexOf(videos[i]); Navigator.pop(context); setState(() { _playIndex = idx; _page = 'player'; }); },
              ),
            )),
          ],
        ),
      ),
    );
  }

  // ─── More Page ────────────────────────────────────────────────────────────
  Widget _buildMorePage() {
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        _moreTile(Icons.settings, 'Settings', () => setState(() => _page = 'settings')),
        const SizedBox(height: 8),
        _moreTile(Icons.history, 'History', () => setState(() => _page = 'history')),
      ],
    );
  }

  Widget _moreTile(IconData icon, String label, VoidCallback onTap) {
    return Container(
      decoration: BoxDecoration(color: _kCard, borderRadius: BorderRadius.circular(12)),
      child: ListTile(leading: Icon(icon, color: _kAccent), title: Text(label, style: TextStyle(color: _c.textPrimary)), trailing: Icon(Icons.chevron_right, color: _c.textSubtle), onTap: onTap),
    );
  }

  // ─── Footer ───────────────────────────────────────────────────────────────
  Widget _buildFooter() {
    return Container(
      color: _kCard,
      padding: const EdgeInsets.fromLTRB(0, 6, 0, 6),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceAround,
        children: [
          _navItem(Icons.videocam, 'Video', _page == 'home'),
          _navItem(Icons.music_note, 'My Music', false, onTap: widget.onOpenMusic ?? () {}),
          _navItem(Icons.explore, 'Browse', false, onTap: () => setState(() => _page = 'browse')),
          _navItem(Icons.playlist_play, 'Playlists', false, onTap: () => setState(() => _page = 'playlists_page')),
          _navItem(Icons.more_horiz, 'More', false, onTap: () => setState(() => _page = 'more')),
        ],
      ),
    );
  }

  Widget _navItem(IconData icon, String label, bool active, {VoidCallback? onTap}) {
    return GestureDetector(
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: active ? _kAccent : _kMuted, size: 26),
          Text(label, style: TextStyle(color: active ? _kAccent : _kMuted, fontSize: 11)),
        ],
      ),
    );
  }

  // ─── Add to Playlist Sheet ────────────────────────────────────────────────
  void _addToPlaylistSheet(VideoFileInfo v) {
    showModalBottomSheet(
      context: context, backgroundColor: _kCard, isScrollControlled: true,
      builder: (_) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.5, maxChildSize: 0.8, minChildSize: 0.3,
        builder: (_, sc) => CustomScrollView(controller: sc, slivers: [
          SliverToBoxAdapter(child: Padding(padding: const EdgeInsets.all(16), child: Text('Add to Playlist', style: TextStyle(color: _c.textPrimary, fontSize: 16, fontWeight: FontWeight.bold)))),
          SliverList(delegate: SliverChildBuilderDelegate((_, i) {
            final pl = _service.playlists[i];
            return ListTile(
              leading: const Icon(Icons.playlist_play, color: Color(0xFF818CF8)),
              title: Text(pl['name'], style: TextStyle(color: _c.textPrimary)),
              onTap: () { _service.addToPlaylist(pl['name'], v.id); Navigator.pop(context); _toast('Added to ${pl['name']}'); },
            );
          }, childCount: _service.playlists.length)),
          SliverToBoxAdapter(child: ListTile(
            leading: const Icon(Icons.add, color: Color(0xFF818CF8)),
            title: Text('New Playlist', style: TextStyle(color: _c.textPrimary)),
            onTap: () { Navigator.pop(context); _createPlaylistDialog(videoId: v.id); },
          )),
          const SliverToBoxAdapter(child: SizedBox(height: 16)),
        ]),
      ),
    );
  }

  void _subtitleDownloadDialog(VideoFileInfo v) {
    final ctrl = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _kCard,
        title: Text('Download Subtitle', style: TextStyle(color: _c.textPrimary, fontSize: 15)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('For: ${v.fileName}', style: TextStyle(color: _c.textSubtle, fontSize: 12)),
            const SizedBox(height: 8),
            Text('Paste subtitle URL (.srt):', style: TextStyle(color: _c.textSecondary, fontSize: 13)),
            const SizedBox(height: 8),
            TextField(
              controller: ctrl,
              style: TextStyle(color: _c.textPrimary, fontSize: 13),
              decoration: InputDecoration(hintText: 'https://.../subtitles.srt', hintStyle: TextStyle(color: _kMuted), border: const OutlineInputBorder()),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text('Cancel', style: TextStyle(color: _c.textSecondary))),
          TextButton(
            onPressed: () async {
              final url = ctrl.text.trim();
              if (url.isEmpty) return;
              try {
                final res = await http.get(Uri.parse(url)).timeout(const Duration(seconds: 15));
                if (res.statusCode == 200) {
                  final parsed = _parseSrt(res.body);
                  if (parsed.isEmpty) { _toast('Invalid subtitle file'); return; }
                  final srtPath = v.filePath.replaceAll(RegExp(r'\.[^.]+$'), '.srt');
                  File(srtPath).writeAsStringSync(res.body);
                  _toast('Subtitle saved! Will load on next play');
                } else {
                  _toast('Download failed (${res.statusCode})');
                }
              } catch (e) {
                _toast('Error: $e');
              }
              if (ctx.mounted) Navigator.pop(ctx);
            },
            child: const Text('Download', style: TextStyle(color: Color(0xFF818CF8))),
          ),
        ],
      ),
    );
  }

  void _toast(String msg) {
    if (!mounted) return;
    MakawToast.info(context, msg);
  }
}
