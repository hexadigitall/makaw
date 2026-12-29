import 'features/viewer/presentation/external_file_viewer.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'features/browser/data/services/password_service.dart';
import 'features/browser/data/services/import_service.dart';
import 'features/browser/data/services/ad_blocker_service.dart';
import 'features/browser/data/services/suggestion_engine.dart';
import 'features/browser/data/models/suggestion_item.dart';
import 'features/viewer/presentation/pages/document_viewer_page.dart';
import 'features/history/data/history_service.dart';
import 'features/history/domain/history_item.dart';
import 'features/history/presentation/pages/makaw_history_page.dart';
import 'features/ai/presentation/pages/ai_chat_page.dart';
import 'features/ai/data/services/ai_provider_registry.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:sqflite/sqflite.dart';
import 'package:path_provider/path_provider.dart';
import 'package:git/git.dart';
import 'package:path/path.dart' as p;
import 'package:googleapis/drive/v3.dart' as drive;
import 'package:extension_google_sign_in_as_googleapis_auth/extension_google_sign_in_as_googleapis_auth.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'core/brand/makaw_brand.dart';
import 'core/platform/file_exclusion_filter.dart';
import 'core/platform/platform_paths.dart';
import 'core/platform/media_scanner.dart';
import 'core/utils/media_filename_heuristics.dart';
import 'dart:convert';
import 'dart:collection';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:share_plus/share_plus.dart';
import 'package:open_filex/open_filex.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:file_picker/file_picker.dart';
import 'features/browser/application/browser_auto_reload_policy.dart';
import 'features/browser/application/browser_dialog_shield.dart';
import 'features/browser/application/browser_navigation_policy.dart';
import 'features/browser/application/browser_viewport_policy.dart';
import 'features/browser/application/password_fill_policy.dart';
import 'features/browser/application/shared_url_intent_parser.dart';
import 'features/browser/data/services/content_blocker_service.dart';
import 'features/browser/presentation/providers/download_service.dart';
import 'features/media/application/video_series_continuity.dart';
import 'core/services/app_update_controller.dart';
import 'core/services/update_service.dart';
import 'core/services/media_notification_service.dart';
import 'core/services/session_restore_state.dart';
import 'core/ui/floating_update_fab.dart';
import 'core/ui/makaw_folder_picker.dart';
import 'core/ui/makaw_toast.dart';
import 'core/services/privacy_gate_service.dart';
import 'core/ui/privacy_gate_dialog.dart';
import 'features/media/application/media_freshness_tracker.dart';
import 'features/media/data/services/media_store_observer.dart';
import 'features/media/presentation/pages/video_player_page.dart';
import 'features/media/presentation/pages/media_library_page.dart';
import 'features/pdf/presentation/pages/pdf_viewer_page.dart';
import 'features/viewer/presentation/pages/epub_viewer_page.dart';
import 'features/viewer/presentation/pages/text_viewer_page.dart';
import 'features/viewer/presentation/pages/spreadsheet_viewer_page.dart';
import 'features/viewer/presentation/pages/html_viewer_page.dart';
import 'features/viewer/presentation/pages/comic_viewer_page.dart';
import 'features/viewer/presentation/pages/slide_viewer_page.dart';
import 'features/viewer/presentation/pages/pim_viewer_page.dart';
import 'features/viewer/presentation/pages/vector_cad_viewer_page.dart';
import 'features/documents/data/services/document_state_service.dart';
import 'features/documents/domain/document_format_registry.dart';
import 'core/services/text_action_service.dart';
import 'features/music/presentation/pages/music_player_page.dart';
import 'features/portal/domain/home_clear_state.dart';
import 'features/music/presentation/widgets/music_visualizer_bars.dart';
import 'features/media/presentation/pages/image_viewer_page.dart';
import 'features/media/data/services/media_thumbnail_service.dart';
import 'features/music/data/services/music_player_service.dart';
import 'features/music/data/services/echo_discover/youtube_invidious_provider.dart';
import 'features/media/data/services/image_viewer_service.dart';
import 'features/media/data/services/video_player_service.dart';
import 'features/documents/data/services/document_service.dart';
import 'features/documents/presentation/pages/document_page.dart';
import 'features/documents/presentation/pages/docs_pro_page.dart';
import 'features/documents/presentation/pages/folders_page.dart';
import 'features/documents/presentation/pages/trash_page.dart';
import 'features/terminal/data/model_registry_repository.dart';
import 'features/terminal/presentation/terminal_sessions_page.dart';
import 'features/studio/presentation/pages/makaw_ide_workspace.dart';
import 'features/studio/presentation/pages/makaw_desktop_ide_screen.dart';
import 'features/studio/data/studio_project.dart';
import 'features/browser/application/browser_tabs.dart';
import 'features/browser/application/tab_close_transition.dart';
import 'features/browser/application/tab_navigation.dart';
import 'features/browser/presentation/widgets/new_tab_trace.dart';
import 'features/browser/presentation/widgets/tab_viewport.dart';
import 'features/browser/domain/entities/entities.dart';
import 'features/browser/presentation/pages/tab_tray_page.dart';
import 'features/browser/presentation/pages/qr_scanner_page.dart';
import 'features/browser/presentation/pages/browser_active_page.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'core/theme/makaw_theme.dart';
import 'features/browser/presentation/pages/browser_new_tab_view.dart';
import 'features/news/data/services/news_feed_service.dart';
import 'features/browser/presentation/providers/download_manager_provider.dart';
import 'features/browser/data/services/ffmpeg_stitch_service.dart';
import 'app/providers/service_providers.dart';
import 'features/browser/presentation/pages/media_sniffer_page.dart';
import 'core/widgets/responsive.dart';
import 'core/widgets/widgets.dart';
import 'core/services/global_player_state.dart';
import 'features/portal/domain/home_activity.dart';
import 'features/portal/domain/home_quick_actions.dart';
import 'features/portal/presentation/pages/makaw_home_portal_page.dart';
import 'features/portal/presentation/pages/universal_search_palette.dart';
import 'features/vault/data/services/vault_service.dart';
import 'features/vault/presentation/pages/vault_page.dart';
import 'features/portal/presentation/pages/desktop_portal_shell.dart';
import 'core/storage/makaw_manager_db.dart';
import 'core/storage/bookmark_service.dart';
import 'core/storage/settings_service.dart';
import 'core/storage/lyric_service.dart';
import 'core/storage/subtitle_service.dart';
import 'core/storage/file_recents_service.dart';
import 'features/manager/presentation/pages/bookmarks_page.dart';
import 'features/manager/presentation/pages/passwords_page.dart';
import 'features/manager/presentation/pages/downloads_page.dart';
import 'features/manager/presentation/pages/settings_page.dart';
import 'features/manager/presentation/pages/lyrics_page.dart';
import 'features/manager/presentation/pages/subtitles_page.dart';

class _AppRouteObserver extends NavigatorObserver {
  int _routeDepth = 0;
  bool get hasPushedRoutes => _routeDepth > 0;
  VoidCallback? onRouteChange;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is PageRoute && previousRoute != null) {
      _routeDepth++;
      onRouteChange?.call();
    }
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is PageRoute && _routeDepth > 0) {
      _routeDepth--;
      onRouteChange?.call();
    }
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is PageRoute && _routeDepth > 0) {
      _routeDepth--;
      onRouteChange?.call();
    }
  }
}

final _appRouteObserver = _AppRouteObserver();
final GlobalKey<NavigatorState> globalNavigatorKey = GlobalKey<NavigatorState>();

// ── Makaw Design Tokens ─────────────────────────────────────────────────────

// ─── Colors ──────────────────────────────────────────────────────────────────
// Primary / Accent
const kAccentTeal = Color(0xFF00A7C2);
const kAccentOrange = Color(0xFFD44D33);
const kPrimaryBlue = Color(0xFF818CF8);
const kPrimaryBlueDark = Color(0xFF6366F1);

// Surfaces (Dark)
const kSurfaceBase = Color(0xFF0F172A);      // Deepest background
const kSurfaceCard = Color(0xFF1A1A2E);      // Card backgrounds
const kSurfaceElevated = Color(0xFF1E293B);  // Elevated surfaces, dialogs
const kSurfaceBorder = Color(0xFF334155);    // Borders, input outlines

// Text
const kTextPrimary = Color(0xFFFFFFFF);       // Primary text on dark
const kTextSecondary = Color(0xFF94A3B8);     // Muted / secondary text
const kTextTertiary = Color(0xFF666680);      // Tertiary / disabled text

// Semantic
const kDanger = Color(0xFFF87171);            // Errors, delete, video accent
const kSuccess = Color(0xFF34D399);           // Success, gallery accent
const kWarning = Color(0xFFFBBF24);           // Warning, document accent
const kInfo = Color(0xFF60A5FA);              // Info, links

// Feature Accents
const kMusicAccent = kPrimaryBlue;
const kVideoAccent = kDanger;
const kImageAccent = Color(0xFF34D399);
const kDocumentAccent = Color(0xFFFBBF24);
const kStudioAccent = kPrimaryBlue;
const kTerminalAccent = Color(0xFF22D3EE);
const kSnippetAccent = Color(0xFFA78BFA);
const kCloudAccent = Color(0xFF60A5FA);
const kHistoryAccent = Color(0xFFF472B6);

// Misc
const kIconBgColor = Color(0xFF2B3845);

// Incognito
const kIncognitoBg = Color(0xFF202124);
const kIncognitoSurface = Color(0xFF2B2C2F);
const kIncognitoInput = Color(0xFF3C4043);
const kIncognitoAccent = Color(0xFFA8C7FA);
const kIncognitoPurple = Color(0xFF7C3AED);

// ─── Typography Scale ────────────────────────────────────────────────────────
// Font Families
const kFontDisplay = 'Outfit';
const kFontBody = '';  // System default

// Font Sizes (4px grid)
const kTextHero = 42.0;
const kTextDisplay = 32.0;
const kTextHeadline = 24.0;
const kTextTitle = 20.0;
const kTextSubtitle = 16.0;
const kTextBody = 14.0;
const kTextCaption = 12.0;
const kTextMicro = 10.0;

// Font Weights
const kWeightLight = FontWeight.w300;
const kWeightRegular = FontWeight.w400;
const kWeightMedium = FontWeight.w500;
const kWeightSemibold = FontWeight.w600;
const kWeightBold = FontWeight.w700;

// ─── Spacing (4px grid) ─────────────────────────────────────────────────────
const kSpaceXXS = 2.0;
const kSpaceXS = 4.0;
const kSpaceSM = 8.0;
const kSpaceMD = 12.0;
const kSpaceBase = 16.0;
const kSpaceLG = 20.0;
const kSpaceXL = 24.0;
const kSpaceXXL = 32.0;
const kSpaceXXXL = 48.0;

// ─── Border Radii ────────────────────────────────────────────────────────────
const kRadiusXS = 4.0;
const kRadiusSM = 8.0;
const kRadiusMD = 12.0;
const kRadiusLG = 16.0;
const kRadiusXL = 24.0;
const kRadiusFull = 999.0;


// ─── Models ───────────────────────────────────────────────────────────────────

enum ViewMode { home, newTab, typeView, browsing }

/// Top-level browser state machine for the Browser ecosystem home layer.
///
/// There is no Browser "Hub": the browser Home target is the New Tab page.
/// - [newTab]: the idle/focused/typing New Tab surface.
/// - [browsing]: the live webview browsing surface (omnibox + page).
enum BrowserSubView { newTab, browsing }

class ConflictPart {
  String ours = '';
  String theirs = '';
  bool inTheirs = false;
}

// ─── App ──────────────────────────────────────────────────────────────────────

/// ACTION_VIEW has its own navigator; never initialize the launcher workspace
/// or claim its media notification callbacks for a borrowed file.
@pragma('vm:entry-point')
void externalFileMain() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const ExternalFileViewerApp());
}

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Catch Flutter framework errors (widget build/layout/paint failures)
  FlutterError.onError = (details) {
    FlutterError.presentError(details);
    print('FLUTTER ERROR: ${details.exception}');
    print('STACK: ${details.stack}');
  };

  // Catch unhandled async errors and platform errors (network failures,
  // file I/O, codec errors, corrupt media — prevents OS kill)
  WidgetsBinding.instance.platformDispatcher.onError = (error, stack) {
    print('PLATFORM ERROR: $error');
    print('STACK: $stack');
    return true; // handled — prevents app process crash
  };

  // Sqflite needs the FFI database factory on desktop platforms before any
  // `openDatabase` call (missing on Windows/Linux/macOS by default).
  if (!kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS)) {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  }

  try { await globalMusicService.init(); } catch (_) {}
  try { await _initMediaNotification(); } catch (_) {}
  String initialThemeMode = 'system';
  try {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString('app_theme_mode');
    if (saved == 'light' || saved == 'dark' || saved == 'system') {
      initialThemeMode = saved!;
    }
  } catch (_) {}
  runApp(ProviderScope(child: MakawApp(initialThemeMode: initialThemeMode)));
}

// TEMPORARY (owner-directed QA, remove before store with
// youtube_invidious_provider.dart): resolve ephemeral YouTube stream
// sentinels (`yt-resolve:<id>`) to fresh proxied audio URLs so Discover
// playback — including queues restored after restart, e.g. from the
// Home music widget — actually plays instead of silently stalling.
final MusicPlayerService globalMusicService = MusicPlayerService()
  ..externalStreamResolver = (videoId) async {
    final client = http.Client();
    try {
      return await const YouTubeInvidiousProvider()
          .resolveAudio(videoId, client);
    } finally {
      client.close();
    }
  };

String audioServiceStatus = 'unknown';

const _systemChannel = MethodChannel('com.hexadigitall.makaw/system');

Future<void> _moveTaskToBack() async {
  try {
    await _systemChannel.invokeMethod('moveTaskToBack');
  } catch (_) {}
}

Future<void> _initMediaNotification() async {
  try {
    final notif = MediaNotificationService.instance;
    await notif.init();
    audioServiceStatus = 'notif: ${notif.channelImportance}';
    globalMusicService.notificationStatus = 'channel: ${notif.channelImportance}';

    notif.onPlay = () {
      final video = VideoPlayerService.shared;
      if (video != null && video.isVideoPlaying && !globalMusicService.isPlaying) {
        video.toggleActiveVideoPlayPause();
      } else {
        globalMusicService.play();
      }
    };
    notif.onPause = () {
      final video = VideoPlayerService.shared;
      if (video != null && video.isVideoPlaying && !globalMusicService.isPlaying) {
        video.toggleActiveVideoPlayPause();
      } else {
        globalMusicService.pause();
      }
    };
    notif.onNext = () => globalMusicService.nextSong();
    notif.onPrevious = () => globalMusicService.previousSong();
    notif.onSeek = (pos) => globalMusicService.seek(pos);

    globalMusicService.onNowPlaying = () {
      final song = globalMusicService.currentSong;
      if (song != null) {
        notif.show(
          title: song.displayTitle,
          artist: song.displayArtist,
          album: song.displayAlbum,
          filePath: song.filePath,
          isPlaying: globalMusicService.isPlaying,
          position: globalMusicService.position,
          duration: globalMusicService.duration,
        );
      }
    };
  } catch (e) {
    audioServiceStatus = 'error';
    globalMusicService.notificationStatus = 'init error: $e';
    print('MediaNotification init failed: $e');
  }
}

Future<void> _requestIosNotificationPermission() async {
  if (kIsWeb || !Platform.isIOS) return;
  try {
    if (await Permission.notification.status.isDenied) {
      await Permission.notification.request();
    }
  } catch (_) {}
}

class MakawApp extends ConsumerStatefulWidget {
  final String initialThemeMode;
  const MakawApp({super.key, this.initialThemeMode = 'system'});
  @override
  ConsumerState<MakawApp> createState() => _MakawAppState();
}

class _MakawAppState extends ConsumerState<MakawApp> with WidgetsBindingObserver {
  static const String _themePrefKey = 'app_theme_mode';
  late String _themeMode;
  late final ValueNotifier<String> _themeModeNotifier;

  @override
  void initState() {
    super.initState();
    _themeMode = widget.initialThemeMode;
    _themeModeNotifier = ValueNotifier<String>(_themeMode);
    WidgetsBinding.instance.addObserver(this);
    _updateSystemUi(_effectiveBrightness());
    _loadSavedThemeMode();
  }

  Future<void> _loadSavedThemeMode() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString(_themePrefKey);
      if (saved != null &&
          (saved == 'system' || saved == 'light' || saved == 'dark') &&
          mounted &&
          saved != _themeMode) {
        setState(() {
          _themeMode = saved;
          _themeModeNotifier.value = saved;
        });
        _updateSystemUi(_effectiveBrightness());
      }
    } catch (_) {}
  }

  Future<void> _persistThemeMode(String mode) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_themePrefKey, mode);
    } catch (_) {}
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _themeModeNotifier.dispose();
    super.dispose();
  }

  @override
  void didChangePlatformBrightness() {
    if (_themeMode == 'system') {
      _updateSystemUi(_effectiveBrightness());
      setState(() {});
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.detached) {
      MediaNotificationService.instance.hide();
    }
  }

  Brightness _effectiveBrightness() {
    if (_themeMode == 'light') return Brightness.light;
    if (_themeMode == 'dark') return Brightness.dark;
    return WidgetsBinding.instance.platformDispatcher.platformBrightness;
  }

  void setThemeMode(String mode) {
    setState(() {
      _themeMode = mode;
      _themeModeNotifier.value = mode;
    });
    _updateSystemUi(_effectiveBrightness());
    unawaited(_persistThemeMode(mode));
  }

  void _updateSystemUi(Brightness brightness) {
    final navColor = brightness == Brightness.light ? MakawTheme.lightBg : kSurfaceBase;
    SystemChrome.setSystemUIOverlayStyle(SystemUiOverlayStyle(
      systemNavigationBarColor: navColor,
      systemNavigationBarIconBrightness: brightness == Brightness.light ? Brightness.dark : Brightness.light,
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: brightness == Brightness.light ? Brightness.dark : Brightness.light,
    ));
    // Also set via platform channel for MIUI compatibility
    try {
      _systemChannel.invokeMethod('setNavigationBarColor', {'color': navColor.value});
    } catch (_) {}
  }

  ThemeMode get _themeModeValue {
    if (_themeMode == 'light') return ThemeMode.light;
    if (_themeMode == 'dark') return ThemeMode.dark;
    return ThemeMode.system;
  }

  @override
  Widget build(BuildContext context) {
    return ShadApp.custom(
      themeMode: _themeModeValue,
      theme: MakawTheme.lightTheme,
      darkTheme: MakawTheme.darkTheme,
      appBuilder: (_) {
        return MaterialApp(
          navigatorKey: globalNavigatorKey,
          title: 'Makaw',
          debugShowCheckedModeBanner: false,
          themeMode: _themeModeValue,
          theme: MakawTheme.materialLightTheme,
          darkTheme: MakawTheme.materialDarkTheme,
          home: MakawHome(
            themeMode: _themeMode,
            themeModeListenable: _themeModeNotifier,
            onThemeChanged: setThemeMode,
          ),
          navigatorObservers: [_appRouteObserver],
          builder: (context, child) {
            return FloatingUpdateHost(
              child: GlobalFloatingPlayerHost(
                child: child ?? const SizedBox.shrink(),
              ),
            );
          },
        );
      },
    );
  }
}

// ─── Global Floating Player Host ──────────────────────────────────────────────

class GlobalFloatingPlayerHost extends StatefulWidget {
  final Widget child;
  const GlobalFloatingPlayerHost({super.key, required this.child});

  @override
  State<GlobalFloatingPlayerHost> createState() => _GlobalFloatingPlayerHostState();
}

class _GlobalFloatingPlayerHostState extends State<GlobalFloatingPlayerHost> {
  bool _floatingPlayerMaximized = false;
  Offset _floatingPlayerOffset = const Offset(16, 220);
  bool _dismissed = false;

  @override
  void initState() {
    super.initState();
    GlobalPlayerState.instance.addListener(_onRebuild);
    globalMusicService.addListener(_onMusicServiceChanged);
    VideoPlayerService.shared?.addListener(_onRebuild);
  }

  @override
  void dispose() {
    GlobalPlayerState.instance.removeListener(_onRebuild);
    globalMusicService.removeListener(_onMusicServiceChanged);
    VideoPlayerService.shared?.removeListener(_onRebuild);
    super.dispose();
  }

  void _onRebuild() {
    if (mounted) setState(() {});
  }

  void _onMusicServiceChanged() {
    if (mounted) {
      setState(() {
        _dismissed = false;
      });
    }
  }

  Offset _clampFloatingOffset(Offset offset, double width, double height) {
    final mq = MediaQuery.of(context);
    final size = mq.size;
    final topMin = mq.padding.top + 8.0;
    final bottomMax = size.height - mq.padding.bottom - height - 8.0;
    const leftMin = 8.0;
    final rightMax = size.width - width - 8.0;

    final dx = offset.dx.clamp(leftMin, math.max(leftMin, rightMax));
    final dy = offset.dy.clamp(topMin, math.max(topMin, bottomMax));
    return Offset(dx.toDouble(), dy.toDouble());
  }

  void _stopAndClosePlayer() {
    globalMusicService.clearQueue();
    VideoPlayerService.shared?.stopActiveVideo();
    _MakawHomeState.instance?._stopAndClosePlayer();
    if (mounted) {
      setState(() {
        _dismissed = true;
        _floatingPlayerMaximized = false;
      });
    }
  }

  void _openMainMusicPlayer() {
    globalMusicService.setShowNowPlaying(true);
    if (mounted) {
      setState(() {
        _floatingPlayerMaximized = false;
      });
    }
    _MakawHomeState.instance?._switchToView('music');
  }

  void _openMainVideoPlayer(String videoPath) {
    if (mounted) {
      setState(() {
        _floatingPlayerMaximized = false;
      });
    }
    if (videoPath.isNotEmpty) {
      _MakawHomeState.instance?._openFile(videoPath, fromHome: true);
    } else {
      _MakawHomeState.instance?._switchToView('media');
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = GlobalPlayerState.instance;

    // The Floating music player should only show on screens where the
    // Mainplayer or miniplayer shouldn't show.
    // Screens with Mainplayer or Miniplayer:
    // - Makaw Home: Miniplayer (inline widget player)
    // - Media Library: Miniplayer (docked bottom bar)
    // - Makaw Music: Miniplayer (docked bottom bar) or Mainplayer (Now Playing)
    // - Playlist detail: Miniplayer (docked bottom bar)
    // - Video Player: Mainplayer (full video player)
    final hasPlayerOnScreen = state.isScreenWithPlayer ||
        state.isHome ||
        state.inFullPlayer ||
        _MakawHomeState.instance?._currentView == 'media' ||
        _MakawHomeState.instance?._currentView == 'music' ||
        _MakawHomeState.instance?._currentView == 'player' ||
        (_MakawHomeState.instance?._hasActiveMediaTool ?? false);

    if (hasPlayerOnScreen || _dismissed) {
      return widget.child;
    }

    final song = globalMusicService.currentSong;
    // The Floating player should only show up if a song is currently on (or video is actively playing).
    final isMusicOn = song != null && (globalMusicService.isPlaying || globalMusicService.position > Duration.zero);
    final videoService = VideoPlayerService.shared;
    final isVideoOn = !isMusicOn && (videoService?.isVideoPlaying == true || (videoService?.activeVideoPath != null && (videoService?.activePositionMs ?? 0) > 0));

    if (!isMusicOn && !isVideoOn) {
      return widget.child;
    }

    final hasVideo = isVideoOn;

    final size = MediaQuery.of(context).size;
    final double playerW = _floatingPlayerMaximized
        ? (hasVideo ? (math.min(size.width - 24, 280.0)).toDouble() : (math.min(size.width - 24, 360.0)).toDouble())
        : 56.0;
    final double playerH = _floatingPlayerMaximized
        ? (hasVideo ? 150.0 : 68.0)
        : 56.0;

    final clampedOffset = _clampFloatingOffset(_floatingPlayerOffset, playerW, playerH);

    return Stack(
      children: [
        widget.child,
        Positioned(
          left: clampedOffset.dx,
          top: clampedOffset.dy,
          child: GestureDetector(
            onPanUpdate: (details) {
              setState(() {
                _floatingPlayerOffset = _clampFloatingOffset(
                  _floatingPlayerOffset + details.delta,
                  playerW,
                  playerH,
                );
              });
            },
            onHorizontalDragEnd: (details) {
              if (details.primaryVelocity != null && details.primaryVelocity!.abs() > 180) {
                _stopAndClosePlayer();
              }
            },
            child: Material(
              color: Colors.transparent,
              child: _floatingPlayerMaximized
                  ? _buildExpandedFloatingPlayer(hasVideo: hasVideo, width: playerW, height: playerH)
                  : _buildSquareFabPlayer(hasVideo: hasVideo),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildSquareFabPlayer({required bool hasVideo}) {
    final videoService = VideoPlayerService.shared;
    final isPlaying = hasVideo
        ? (videoService?.isVideoPlaying ?? false)
        : globalMusicService.isPlaying;

    return Container(
      width: 56,
      height: 56,
      decoration: BoxDecoration(
        color: const Color(0xFF1E293B),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: hasVideo ? const Color(0xFF818CF8) : kAccentTeal,
          width: 1.5,
        ),
        boxShadow: const [
          BoxShadow(
            color: Color(0x66000000),
            blurRadius: 10,
            offset: Offset(0, 4),
          ),
        ],
      ),
      child: Stack(
        alignment: Alignment.center,
        children: [
          // Play / Pause central button + Double tap to open Main player
          InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: () {
              if (hasVideo) {
                videoService?.toggleActiveVideoPlayPause();
              } else {
                globalMusicService.togglePlayPause();
              }
              setState(() {});
            },
            onDoubleTap: () {
              if (hasVideo) {
                final videoPath = videoService?.activeVideoPath ?? '';
                _openMainVideoPlayer(videoPath);
              } else {
                _openMainMusicPlayer();
              }
            },
            child: Center(
              child: Icon(
                isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                color: hasVideo ? const Color(0xFF818CF8) : kAccentTeal,
                size: 28,
              ),
            ),
          ),
          // Maximize icon in top-left
          Positioned(
            top: 2,
            left: 2,
            child: InkWell(
              onTap: () => setState(() => _floatingPlayerMaximized = true),
              borderRadius: BorderRadius.circular(8),
              child: const Padding(
                padding: EdgeInsets.all(2),
                child: Icon(Icons.open_in_full_rounded, size: 12, color: Colors.white70),
              ),
            ),
          ),
          // Close (x) icon in top-right
          Positioned(
            top: 2,
            right: 2,
            child: InkWell(
              onTap: _stopAndClosePlayer,
              borderRadius: BorderRadius.circular(8),
              child: const Padding(
                padding: EdgeInsets.all(2),
                child: Icon(Icons.close_rounded, size: 12, color: Colors.white60),
              ),
            ),
          ),
          // Move drag hint in bottom-center
          const Positioned(
            bottom: 2,
            child: Icon(Icons.drag_handle_rounded, size: 12, color: Colors.white24),
          ),
        ],
      ),
    );
  }

  Widget _buildExpandedFloatingPlayer({required bool hasVideo, required double width, required double height}) {
    final videoService = VideoPlayerService.shared;
    if (hasVideo) {
      final videoPath = videoService?.activeVideoPath ?? videoService?.lastInProgress ?? '';
      final title = videoPath.split('\\').last.split('/').last;
      final isPlaying = videoService?.isVideoPlaying ?? false;
      final progress = videoService?.resumeProgress(videoPath) ?? 0.0;

      return Container(
        width: width,
        height: height,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: const Color(0xFF1E293B),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: const Color(0xFF818CF8), width: 1.5),
          boxShadow: const [
            BoxShadow(color: Color(0x66000000), blurRadius: 14, offset: Offset(0, 6)),
          ],
        ),
        child: Column(
          children: [
            Row(
              children: [
                const Icon(Icons.drag_indicator, size: 16, color: Colors.white38),
                const SizedBox(width: 6),
                Expanded(
                  child: InkWell(
                    onTap: () => _openMainVideoPlayer(videoPath),
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600),
                    ),
                  ),
                ),
                InkWell(
                  onTap: () => setState(() => _floatingPlayerMaximized = false),
                  child: const Padding(
                    padding: EdgeInsets.all(4),
                    child: Icon(Icons.close_fullscreen_rounded, size: 16, color: Colors.white70),
                  ),
                ),
                InkWell(
                  onTap: _stopAndClosePlayer,
                  child: const Padding(
                    padding: EdgeInsets.all(4),
                    child: Icon(Icons.close_rounded, size: 16, color: Colors.white54),
                  ),
                ),
              ],
            ),
            const Spacer(),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                IconButton(
                  icon: Icon(isPlaying ? Icons.pause_circle_filled_rounded : Icons.play_circle_filled_rounded,
                      color: const Color(0xFF818CF8), size: 36),
                  onPressed: () {
                    if (videoService?.activeVideoPath != null) {
                      videoService?.toggleActiveVideoPlayPause();
                    } else if (videoPath.isNotEmpty) {
                      _MakawHomeState.instance?._openFile(videoPath, fromHome: true);
                    }
                    setState(() {});
                  },
                ),
                IconButton(
                  icon: const Icon(Icons.open_in_new_rounded, color: Colors.white70, size: 22),
                  tooltip: 'Open in player',
                  onPressed: () => _openMainVideoPlayer(videoPath),
                ),
              ],
            ),
            const Spacer(),
            if (progress > 0)
              ClipRRect(
                borderRadius: BorderRadius.circular(2),
                child: LinearProgressIndicator(
                  value: progress,
                  backgroundColor: const Color(0xFF334155),
                  valueColor: const AlwaysStoppedAnimation<Color>(Color(0xFF818CF8)),
                  minHeight: 2,
                ),
              ),
          ],
        ),
      );
    }

    final song = globalMusicService.currentSong;
    if (song == null) return const SizedBox.shrink();
    final progress = globalMusicService.duration.inMilliseconds > 0
        ? (globalMusicService.position.inMilliseconds / globalMusicService.duration.inMilliseconds).clamp(0.0, 1.0)
        : 0.0;

    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: const Color(0xFF1E293B),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: kAccentTeal.withOpacity(0.7), width: 1.5),
        boxShadow: const [
          BoxShadow(color: Color(0x66000000), blurRadius: 14, offset: Offset(0, 6)),
        ],
      ),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 8, right: 6, top: 6),
            child: Row(
              children: [
                const Icon(Icons.drag_indicator, size: 16, color: Colors.white38),
                const SizedBox(width: 6),
                Expanded(
                  child: InkWell(
                    onTap: _openMainMusicPlayer,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(song.displayTitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600)),
                        Text(song.displayArtist,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: Colors.white.withOpacity(0.65), fontSize: 11)),
                      ],
                    ),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.skip_previous_rounded, color: Colors.white70, size: 20),
                  constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                  padding: EdgeInsets.zero,
                  onPressed: () {
                    globalMusicService.previousSong();
                    setState(() {});
                  },
                ),
                IconButton(
                  icon: Icon(globalMusicService.isPlaying ? Icons.pause_circle_filled_rounded : Icons.play_circle_filled_rounded,
                      color: kAccentTeal, size: 30),
                  constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                  padding: EdgeInsets.zero,
                  onPressed: () {
                    globalMusicService.togglePlayPause();
                    setState(() {});
                  },
                ),
                IconButton(
                  icon: const Icon(Icons.skip_next_rounded, color: Colors.white70, size: 20),
                  constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                  padding: EdgeInsets.zero,
                  onPressed: () {
                    globalMusicService.nextSong();
                    setState(() {});
                  },
                ),
                IconButton(
                  icon: const Icon(Icons.open_in_new_rounded, color: Colors.white70, size: 18),
                  tooltip: 'Open in Music Player',
                  constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                  padding: EdgeInsets.zero,
                  onPressed: _openMainMusicPlayer,
                ),
                const SizedBox(width: 4),
                InkWell(
                  onTap: () => setState(() => _floatingPlayerMaximized = false),
                  child: const Padding(
                    padding: EdgeInsets.all(4),
                    child: Icon(Icons.close_fullscreen_rounded, size: 15, color: Colors.white70),
                  ),
                ),
                InkWell(
                  onTap: _stopAndClosePlayer,
                  child: const Padding(
                    padding: EdgeInsets.all(4),
                    child: Icon(Icons.close_rounded, size: 15, color: Colors.white54),
                  ),
                ),
              ],
            ),
          ),
          const Spacer(),
          ClipRRect(
            borderRadius: const BorderRadius.vertical(bottom: Radius.circular(16)),
            child: LinearProgressIndicator(
              value: progress,
              backgroundColor: const Color(0xFF334155),
              valueColor: const AlwaysStoppedAnimation<Color>(kAccentTeal),
              minHeight: 2.5,
            ),
          ),
        ],
      ),
    );
  }
}

// ─── Home ─────────────────────────────────────────────────────────────────────

class MakawHome extends ConsumerStatefulWidget {
  @visibleForTesting
  static bool? debugForceDesktopBrowser;

  final String themeMode;
  final ValueListenable<String>? themeModeListenable;
  final void Function(String mode)? onThemeChanged;
  const MakawHome({
    required this.themeMode,
    this.themeModeListenable,
    this.onThemeChanged,
  });
  @override
  ConsumerState<MakawHome> createState() => _MakawHomeState();
}

/// Host page for a platform-created popup window (`window.open`).
///
/// Mounted only for a blank window opened by a genuine button/control tap
/// (OAuth-style flows navigate the blank popup to the provider after open).
/// The page closes itself on the popup's `window.close()` and via its close
/// button / system back, which also releases the child WebView transport.
class _CreateWindowPopupPage extends StatefulWidget {
  const _CreateWindowPopupPage({
    required this.windowId,
    required this.settings,
  });

  final int windowId;
  final InAppWebViewSettings settings;

  @override
  State<_CreateWindowPopupPage> createState() => _CreateWindowPopupPageState();
}

class _CreateWindowPopupPageState extends State<_CreateWindowPopupPage> {
  String _title = 'Sign-in window';

  void _close() {
    if (mounted && Navigator.canPop(context)) {
      Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.close),
          tooltip: 'Close window',
          onPressed: _close,
        ),
        title: Text(
          _title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
      body: InAppWebView(
        windowId: widget.windowId,
        initialSettings: widget.settings,
        onCloseWindow: (_) => _close(),
        // Nested auxiliary windows (SSO chains opening further windows)
        // navigate this popup in place instead of dying on a dead tap.
        onCreateWindow: (ctrl, request) async {
          final url = request.request.url?.toString() ?? '';
          if ((url.startsWith('http://') || url.startsWith('https://')) &&
              !BrowserNavigationPolicy.isBlockedRedirect(url)) {
            unawaited(ctrl.loadUrl(urlRequest: request.request));
          }
          return false;
        },
        shouldOverrideUrlLoading: (ctrl, navAction) async {
          final url = navAction.request.url.toString();
          final decision = BrowserNavigationPolicy.decideMainNavigation(
            targetUrl: url,
            currentUrl: null,
            contentBlocked: false,
            adBlocked: false,
          );
          if (decision.action == MainNavigationAction.cancel) {
            return NavigationActionPolicy.CANCEL;
          }
          return NavigationActionPolicy.ALLOW;
        },
        onUpdateVisitedHistory: (_, url, _) {
          final host = url?.host ?? '';
          if (host.isNotEmpty && mounted) {
            setState(() => _title = host);
          }
        },
      ),
    );
  }
}

class _MakawHomeState extends ConsumerState<MakawHome> with WidgetsBindingObserver {
  static _MakawHomeState? instance;
  final List<String> _activeToolRoutes = [];
  bool get _hasActiveMediaTool =>
      _activeToolRoutes.isNotEmpty &&
      (_activeToolRoutes.last == 'media' ||
       _activeToolRoutes.last == 'music' ||
       _activeToolRoutes.last == 'player' ||
       _activeToolRoutes.last == 'video_player' ||
       _activeToolRoutes.last == 'playlist');
  String _currentView = 'browser';
  final List<VoidCallback> _navQueue = [];
  bool _drainingNav = false;
  ViewMode _viewMode = ViewMode.home;
  BrowserSubView _browserSubView = BrowserSubView.browsing;
  bool get _isRootHomeSurface => _viewMode == ViewMode.home && _currentView == 'browser';
  bool get _isBrowserNewTab => !_isRootHomeSurface && _browserSubView == BrowserSubView.newTab;
  bool get _showHomeScreen => _viewMode == ViewMode.home || _viewMode == ViewMode.newTab;
  bool get _isMakawHome => !_appRouteObserver.hasPushedRoutes && _isRootHomeSurface;
  bool _ready = false;
  bool _miniPlayerDismissed = false;
  int? _lastMusicSongId;
  bool _lastMusicIsPlaying = false;
  int _lastMusicQueueLen = -1;
  bool _sessionLoaded = false;
  StartupBehavior _startupBehavior = StartupBehavior.resumeLastWorkspace;
  String _lastRestorableWorkspace = 'home';
  String? _lastExplorerPath;
  String? _pendingRestoreWorkspace;
  String? _pendingRestoreExplorerPath;
  Database? _db;
  String _projectPath = '';
  List<Map<String, dynamic>> _projects = [];
  String _gitOutput = '';
  List<String> _branches = [];
  String _currentBranch = '';
  List<String> _conflictedFiles = [];
  String _snippetSearch = '';
  List<Map<String, String>> _snippets = [];

  late final FocusNode _urlFocusNode = FocusNode();

  final GoogleSignIn _googleSignIn = GoogleSignIn(scopes: [drive.DriveApi.driveFileScope]);

  // Only populated tabs own platform views. ID 0 is the regular landing page.
  final _tabs = BrowserTabs();
  List<BrowserTab> get _browserTabs => _tabs.tabs;
  int get _activeBrowserTabId => _tabs.activeId;

  late final _tabNavigation = TabNavigation<InAppWebViewController>(
    load: (ctrl, url) => ctrl.loadUrl(urlRequest: URLRequest(url: WebUri(url))),
    retryLater: (retry) => WidgetsBinding.instance.scheduleFrameCallback((_) => retry()),
    onFailure: (id, url) {
      if (!mounted) return;
      setState(() {
        _tabErrorUrls[id] = url;
        _tabErrorMessages[id] = 'Could not open this page. Try again.';
        _tabProgress[id] = 100;
      });
    },
  );
  static bool get _usesDesktopBrowser =>
      MakawHome.debugForceDesktopBrowser ??
      PlatformPaths.isDesktop;
  final _tabTraces = <int, NewTabTrace>{};
  // Pull-to-refresh is only supported on Android/iOS (desktop throws
  // `createPlatformPullToRefreshController UnimplementedError`).
  static bool get _supportsPullToRefresh =>
      !kIsWeb && (Platform.isAndroid || Platform.isIOS);
  final Map<int, int> _tabProgress = {};
  final Map<int, String> _tabErrorUrls = {};
  final Map<int, ({String title, String url})> _tabDownloadContexts = {};
  final Map<int, String> _tabErrorMessages = {};
  // Auto-reload (site-comes-back) per tab: attempt count, pending timer,
  // and the URL being retried. See BrowserAutoReloadPolicy.
  final Map<int, int> _autoReloadAttempts = {};
  final Map<int, Timer> _autoReloadTimers = {};
  final Map<int, String> _autoReloadUrls = {};
  final Map<int, Uint8List?> _tabSnapshots = {};
  List<(String, String)> _shortcuts = [];
  bool _shortcutsLoaded = false;
  bool _homeInitialized = false;
  bool _typeViewFromHome = false;
  DateTime? _lastPopupToast;
  int? _activePopupWindowId;
  late final TextEditingController _urlController;
  late final TextEditingController _searchController;

  // Browser history
  List<Map<String, dynamic>> _browserHistory = [];
  final HomeClearState _homeClearState = HomeClearState();
  Set<String> get _dismissedHomeItems => _homeClearState.dismissedIds;
  List<HomeQuickActionId> _homeQuickActionIds = HomeQuickActionsStore.defaultIds;
  int _lastMusicTrackChangedMs = 0;
  List<FileRecent> _homeRecentFiles = [];
  List<String> _searchSuggestions = [];
  List<SuggestionItem> _suggestions = [];
  String _searchSuggestionsQuery = '';
  int _searchSuggestionsGeneration = 0;
  bool _ignoreUrlChanges = false;
  Timer? _suggestDebounce;
  String? _lastPasswordPromptHost;
  DateTime? _lastPasswordPromptAt;
  bool _passwordPromptOpen = false;
  ({String host, String url, List<PasswordEntry> entries})? _autofillOffer;
  // Chrome-style save/update bar. Typed credentials live only in this
  // in-memory offer (never persisted until the user taps Save) and expire.
  ({String host, String url, String username, String password, SaveLoginOfferKind kind})?
      _saveLoginOffer;
  Timer? _saveLoginOfferTimer;
  String? _lastLoginSubmitHost;
  DateTime? _lastLoginSubmitAt;

  bool _desktopSite = false;
  final TextEditingController _findController = TextEditingController();
  final List<Map<String, String>> _recentTabs = [];
  static const int _maxRecentTabs = 20;

  MusicPlayerService _musicService = globalMusicService;
  ImageViewerService _imageService = ImageViewerService();

  // Navigation
  void _onUrlFocusChanged() {
    if (_urlFocusNode.hasFocus && _viewMode != ViewMode.typeView) {
      final rawUrl = _urlController.text;
      final clean = _cleanDisplayUrl(rawUrl);
      _typeViewFromHome = _showHomeScreen;
      _ignoreUrlChanges = true;
      if (clean.isNotEmpty) _urlController.text = clean;
      _ignoreUrlChanges = false;
      setState(() { _viewMode = ViewMode.typeView; });
      _onUrlChanged();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _urlController.selection = TextSelection(baseOffset: 0, extentOffset: _urlController.text.length);
      });
    }
  }

  void _switchToView(String view) {
    if (view == 'home') {
      _goToMakawHome();
      return;
    }
    if (view == 'browser') {
      _openBrowserTab();
      return;
    }
    // A second tap during the push transition must not stack Terminal again.
    if (view == 'terminal' && _activeToolRoutes.contains(view)) return;
    final page = _buildFeaturePage(view);
    if (page == null) return;
    if (!mounted) return;
    // Preserve the active Browser surface when opening browser sub-tools
    // (Downloads, History, Bookmarks, Passwords, Settings, Sniffer, Snippets)
    // so Back returns straight to the active regular or Incognito tab.
    // Launching top-level tools from Makaw Home still returns to Makaw Home.
    final launchedFromBrowser =
        _currentView == 'browser' && !_isRootHomeSurface;
    final prevViewMode = _viewMode;
    final prevSubView = _browserSubView;
    final prevTabId = _activeBrowserTabId;
    final prevTabUrl = _activeBrowserTab.url;
    _activeToolRoutes.add(view);
    GlobalPlayerState.instance.pushToolRoute(view);
    if (SessionRestoreState.isRestorableWorkspace(view)) {
      _lastRestorableWorkspace = view;
    }
    if (view == 'media' || view == 'player' || view == 'music' || view == 'images') {
      unawaited(MediaStoreObserver.instance.reconcileOnResume());
    }
    _currentView = 'browser';
    if (!launchedFromBrowser) {
      _viewMode = ViewMode.home;
      _browserSubView = BrowserSubView.browsing;
    }
    _updateGlobalPlayerState();
    _scheduleSaveSession();
    _scheduleNavigation(() {
      if (!mounted) return;
      Navigator.of(context).push(PageRouteBuilder(
        opaque: true,
        pageBuilder: (_, __, ___) => _wrapDesktopShell(page),
        transitionDuration: const Duration(milliseconds: 180),
        reverseTransitionDuration: const Duration(milliseconds: 140),
        transitionsBuilder: (_, anim, __, child) => SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(1.0, 0.0),
            end: Offset.zero,
          ).animate(CurvedAnimation(parent: anim, curve: Curves.easeOutCubic)),
          child: child,
        ),
      )).then((_) {
        if (mounted) {
          final navigatedInsideTool =
              _activeBrowserTabId != prevTabId ||
              _activeBrowserTab.url != prevTabUrl;
          setState(() {
            _activeToolRoutes.remove(view);
            GlobalPlayerState.instance.popToolRoute(view);
            _currentView = 'browser';
            if (navigatedInsideTool) {
              // Keep the newly navigated tab/page active.
            } else if (launchedFromBrowser) {
              _viewMode = prevViewMode;
              _browserSubView = prevSubView;
            } else {
              _viewMode = ViewMode.home;
              _browserSubView = BrowserSubView.browsing;
              _urlController.clear();
            }
            final remainingRestorable = _activeToolRoutes
                .where(SessionRestoreState.isRestorableWorkspace)
                .toList();
            if (remainingRestorable.isNotEmpty) {
              _lastRestorableWorkspace = remainingRestorable.last;
            } else if (_viewMode == ViewMode.browsing &&
                !_activeTab.incognito &&
                _activeTab.url.isNotEmpty &&
                _activeTab.url != 'about:blank') {
              _lastRestorableWorkspace = 'browser';
            } else if (!launchedFromBrowser) {
              _lastRestorableWorkspace = 'home';
            }
          });
          if (launchedFromBrowser || navigatedInsideTool) {
            _syncUrlController();
          }
          _updateGlobalPlayerState();
          _scheduleSaveSession();
        }
      });
    });
  }

  Widget? _buildFeaturePage(String view) {
    switch (view) {
      case 'history': return _browserToolPage(MakawHistoryPage(onNavigate: (url) => _navigateInCurrentTab(url)));
      case 'studio': return _buildStudioWorkspace();
      case 'sniffer': return _browserToolPage(_buildFeatureScaffold('Media Sniffer', Icons.wifi_tethering, _buildSnifferTab()));
      case 'snippets': return _browserToolPage(_buildFeatureScaffold('Snippets', Icons.content_paste, _buildSnippetsTab()));
      case 'projects': return _buildFeatureScaffold('Projects', Icons.folder, _buildProjectsTab());
      case 'git': return _buildFeatureScaffold('Git', Icons.account_tree, _buildGitTab());
      case 'cloud': return _buildFeatureScaffold('Cloud Sync', Icons.cloud, _buildCloudTab());
      case 'terminal': return const TerminalSessionsPage();
      case 'downloads':
        final openPrivate = _pendingDownloadsInitialPrivate || _isIncognitoActive;
        _pendingDownloadsInitialPrivate = false;
        return _browserToolPage(DownloadsPage(
          initialPrivate: openPrivate,
          onOpenFile: (path) => _openFile(path),
          onOpenFileWithPrivacy: (path, {bool isPrivate = false}) => _openFile(path, isPrivate: isPrivate),
        ));
      case 'media': return _buildMediaLibraryPage();
      case 'iris': return _buildImagePage();
      case 'player':
        final pendingFolder = _pendingVideoFolderId;
        _pendingVideoFolderId = null;
        return VideoPlayerWidget(
          initialOpenFolderId: pendingFolder,
          onOpenMusic: () => _switchToView('music'),
          onHome: () => Navigator.of(context).pop(),
          onOpenVault: () => unawaited(_openPrivateFolder()),
          onOpenInBrowser: (url) {
            if (Navigator.of(context).canPop()) {
              Navigator.of(context).pop();
            }
            setState(() => _currentView = 'browser');
            _navigateOrOpenNewTab(url, incognito: false);
          },
        );
      case 'music': return _buildMusicPlayerPage();
      case 'images': return _buildImagePage();
      case 'documents': return _buildDocumentPage();
      case 'docspro': return _buildDocsProPage();
      case 'files':
        // "File Explorer" is the full-device explorer: it lists ALL files and
        // folders from the storage root (not just documents). It must never
        // fall through to the documents-only browser regardless of the surface
        // it is opened from.
        return _buildFoldersPage();
      case 'bookmarks': return _browserToolPage(const BookmarksPage());
      case 'passwords': return _browserToolPage(const PasswordsPage());
      case 'trash': return const TrashPage();
      case 'lyrics': return const LyricsPage();
      case 'subtitles': return const SubtitlesPage();
      case 'settings':
        return SettingsPage(
          themeMode: widget.themeMode,
          themeModeListenable: widget.themeModeListenable,
          onThemeChanged: (m) {
            widget.onThemeChanged?.call(m);
            unawaited(_exportAppData());
          },
          onStartupBehaviorChanged: (behavior) {
            _startupBehavior = behavior;
            _scheduleSaveSession();
          },
          onDownloadLocationChanged: (path) {
            if (path.isNotEmpty && mounted) {
              setState(() {
                _downloadLocation = path;
                _cachedDownloadDir = path;
              });
            }
          },
          contentBlocker: _contentBlocker,
          musicService: _musicService,
          onOpenPasswords: () => _switchToView('passwords'),
          onOpenImportData: _showImportDialog,
          onOpenAiSettings: _showAISettings,
          onClearCache: () {
            MediaThumbnailService.instance.clearCache();
            _showToast('Thumbnail cache cleared');
          },
        );
      default: return null;
    }
  }

  /// Wraps a browser-ecosystem tool page so its content does not stretch
  /// edge-to-edge on the wide desktop. List-style tools (history, downloads,
  /// bookmarks, passwords, …) look cramped and "blown up" running the full
  /// window width; this centers them in a comfortable column instead.
  /// Only applied on desktop — mobile keeps full bleed.
  Widget _browserToolPage(Widget child) {
    if (!_usesDesktopBrowser) return child;
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxW = constraints.maxWidth > 1160 ? 1160.0 : constraints.maxWidth;
        return Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: maxW),
            child: child,
          ),
        );
      },
    );
  }

  // Media sniffer — per-tab
  final Map<int, List<MediaItem>> _tabMedia = {};

  // URLs the user chose to clear/remove from the sniffer within the current
  // page session. These should never be re-sniffed until the user navigates
  // to a new page (which retires all old sniffs anyway).
  final Set<String> _tabSuppressedMedia = {};

  List<MediaItem> get _pendingMedia => _tabMedia.putIfAbsent(_activeBrowserTabId, () => []);

  // Content blocker & download manager
  final ContentBlockerService _contentBlocker = ContentBlockerService();
  final AdBlockerService _adBlocker = AdBlockerService();
  final BrowserDialogShield _dialogShield = BrowserDialogShield();
  final Map<int, int> _tabBlockedCount = {};
  DateTime? _lastDialogBlockToast;
  final FfmpegStitchService _ffmpegStitch = FfmpegStitchService();
  DownloadService? _downloadManager;
  VaultService? _vaultService;
  NewsFeedService? _newsService;
  int _landingFocusRequest = 0;
  UpdateService? _updateService;
  VideoPlayerService _videoService = VideoPlayerService();
  DocumentService _documentService = DocumentService();
  bool _isFullscreen = false;
  double _lastScrollY = 0;
  final _pendingScrollRestore = <int, double>{};
  final BrowserDockScrollController _dockScrollController = BrowserDockScrollController();
  bool _browserDockVisible = true;
  bool get _effectiveMobileDockVisible => BrowserViewportMetrics.shouldShowMobileDock(
    isDesktop: _usesDesktopBrowser,
    isFullscreen: _isFullscreen,
    dockVisibleByScroll: _browserDockVisible,
    keyboardInsetBottom: MediaQuery.viewInsetsOf(context).bottom,
  );
  String? _pendingExplorerPath;
  String? _pendingExplorerHighlightPath;
  bool _pendingExplorerAutoOpen = false;
  String? _pendingDocumentInitialTab;
  bool _pendingDownloadsInitialPrivate = false;
  String? _pendingVideoFolderId;
  MediaCategory? _pendingMediaCategory;

  // VPN / Proxy
  bool _vpnEnabled = false;
  String _proxyHost = '';
  int _proxyPort = 1080;

  Future<void> _loadProxySettings() async {
    final prefs = await SharedPreferences.getInstance();
    setState(() {
      _vpnEnabled = prefs.getBool('vpn_enabled') ?? false;
      _proxyHost = prefs.getString('proxy_host') ?? '';
      _proxyPort = prefs.getInt('proxy_port') ?? 1080;
    });
    if (_vpnEnabled && _proxyHost.isNotEmpty) {
      _applyProxy();
    }
  }

  Future<void> _applyProxy() async {
    if (_proxyHost.isEmpty) return;
    try {
      final rules = <ProxyRule>[
        ProxyRule(
          url: 'socks://$_proxyHost:$_proxyPort',
        ),
      ];
      await ProxyController.instance().setProxyOverride(
        settings: ProxySettings(
          proxyRules: rules,
          bypassSimpleHostnames: true,
        ),
      );
    } catch (e) {
      print('Proxy error: $e');
    }
  }

  // AI
  String _aiApiKey = '';
  String _aiModel = 'gemini-3.8-flash';

  void _onMusicChanged() {
    // Only rebuild root MakawHome when structural playback state changes
    // (track switched, play/pause flipped, or queue count changed) — NOT on
    // 200ms position ticks which otherwise force InAppWebView / layout rebuilds
    // and cause video stutter/skipping in the browser!
    if (!mounted) return;
    final songId = _musicService.currentSong?.id;
    final playing = _musicService.isPlaying;
    final qLen = _musicService.queueLength;
    final changed = songId != _lastMusicSongId ||
        playing != _lastMusicIsPlaying ||
        qLen != _lastMusicQueueLen;
    if (!changed) return;

    if (songId != _lastMusicSongId) {
      // A new track started: bring the player back even if it was dismissed.
      _lastMusicSongId = songId;
      _miniPlayerDismissed = false;
      _lastMusicTrackChangedMs = DateTime.now().millisecondsSinceEpoch;
      _homeClearState.markReopened(['music_current']);
    }
    _lastMusicIsPlaying = playing;
    _lastMusicQueueLen = qLen;
    if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.idle) {
      setState(() {});
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() {});
      });
    }
  }

  void _onHistoryVersionChanged() async {
    if (!mounted) return;
    try {
      final items = await HistoryService.getAll(limit: 500);
      if (!mounted) return;
      setState(() {
        _browserHistory = items.map((i) => <String, dynamic>{
          'url': i.url,
          'title': i.title,
          'time': DateTime.fromMillisecondsSinceEpoch(i.timestamp).toIso8601String(),
          'visit_count': i.visitCount,
        }).toList();
      });
    } catch (_) {
      if (mounted) setState(() => _browserHistory.clear());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Do NOT save on `inactive`: Windows fires it during startup, before the
    // saved screen has been restored, which would overwrite it with defaults.
    // Passwords session intentionally survives backgrounding (Chrome keeps
    // autofill available while the browser process lives; entries remain
    // Keystore-encrypted at rest). The PV3 privacy gate still locks on
    // background via its own observer. Explicit lock() applies on detach.
    if (state == AppLifecycleState.paused) {
      _saveSession();
    }
    if (state == AppLifecycleState.resumed) {
      // Do NOT re-initialize shortcuts, feeds, or services — they persist in memory;
      // only reconcile media catalogs flagged dirty by Android MediaStore observers.
      unawaited(MediaStoreObserver.instance.reconcileOnResume());
      unawaited(AppUpdateController.instance.onAppResumed());
    }
    if (state == AppLifecycleState.detached) {
      passwordService.lock();
      _saveSession();
      MediaNotificationService.instance.hide();
    }
  }

  @override
  void initState() {
    super.initState();
    instance = this;
    _appRouteObserver.onRouteChange = () {
      if (mounted) {
        setState(() {});
        _updateGlobalPlayerState();
      }
    };
    WidgetsBinding.instance.addObserver(this);
    privacyGateService.start();
    unawaited(_openPasswordSessionIfNoPin());
    _urlController = TextEditingController();
    _searchController = TextEditingController();
    _urlController.addListener(_onUrlChanged);
    _urlFocusNode.addListener(_onUrlFocusChanged);
    _musicService.addListener(_onMusicChanged);
    HistoryService.historyVersion.addListener(_onHistoryVersionChanged);

    // Defer heavy init to after first frame
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (_homeInitialized) return;
      _homeInitialized = true;
      // Resolve the real WebView UA before any tab is created so restored tabs
      // also get a version-consistent User-Agent (see _resolveMobileUserAgent).
      try {
        await _resolveMobileUserAgent();
      } catch (_) {}
      try {
        await _contentBlocker.loadSettings();
      } catch (_) {}
      try {
        await _loadSavedSession();
      } catch (_) {}
      try {
        await _loadShortcuts();
      } catch (_) {}
      try {
        _newsService = NewsFeedService()..init();
      } catch (_) {}
      if (mounted) setState(() => _ready = true);
      if (!kIsWeb) {
      try {
        _updateService = UpdateService(
          repoOwner: 'hexadigitall',
          repoName: 'makaw',
          dio: Dio(),
        );
        AppUpdateController.instance.configureService(_updateService!);
        _checkUpdatesOnStartup();
      } catch (_) {}
      try {
        _initDownloadDir();
        unawaited(MediaFreshnessTracker.instance.load());
        _musicService.loadPlaylists();
        _musicService.loadFavorites();
        unawaited(_musicService.init().then((_) => _musicService.scanAllSongs(force: false)));
        ref.read(musicPlayerServiceProvider.notifier).state = _musicService;
        _requestIosNotificationPermission();
        _imageService.loadFavorites();
        _imageService.loadTrash();
        ref.read(imageViewerServiceProvider.notifier).state = _imageService;
        // No startup photo scan: Iris scans on demand when opened (and
        // MediaStoreObserver reconciles after external changes).
        _videoService.loadFavorites();
        _videoService.loadPlaylists();
        _videoService.loadResumePositions();
        unawaited(_videoService.loadCachedVideos().then((_) => _videoService.scanAllVideos(force: false)));
        VideoPlayerService.shared = _videoService;
        ref.read(videoPlayerServiceProvider.notifier).state = _videoService;
        MediaStoreObserver.instance.attach(
          onReconcileVideo: () => _videoService.reconcileIfDirty(),
          onReconcileAudio: () => _musicService.reconcileIfDirty(),
          onReconcileImages: () => _imageService.reconcileIfDirty(),
          shouldReconcileImmediately: () => _hasActiveMediaTool,
          onMarkedDirty: (kinds) {
            if (kinds.contains('all') || kinds.contains('video')) {
              _videoService.markCatalogDirty();
            }
            if (kinds.contains('all') || kinds.contains('audio') || kinds.contains('music')) {
              _musicService.markCatalogDirty();
            }
            if (kinds.contains('all') || kinds.contains('images') || kinds.contains('photos')) {
              _imageService.markCatalogDirty();
            }
          },
        );
        _documentService.loadFavorites();
        ref.read(documentServiceProvider.notifier).state = _documentService;
        _documentService.scanAllDocuments();
        _downloadManager = DownloadService(
          dio: Dio(BaseOptions(
            connectTimeout: const Duration(seconds: 15),
            receiveTimeout: const Duration(seconds: 60),
            sendTimeout: const Duration(seconds: 30),
          )),
          getDownloadDir: _defaultDownloadDir,
          showNotification: _showToast,
          enableSegmentedDownloads: true,
          onStarted: (item) {
            if (!mounted) return;
            _showDownloadBanner(item, completed: false);
          },
          onComplete: (item) {
            final filePath = item.savePath ?? item.filePath;
            final isPrivate = item.isPrivate ||
                (filePath != null && FileExclusionFilter.isPrivateManagedPath(filePath));
            if (!isPrivate && filePath != null && filePath.isNotEmpty) {
              final lower = filePath.toLowerCase();
              if (['.mp4', '.mkv', '.webm', '.avi', '.mov', '.flv', '.wmv', '.3gp', '.m4v', '.ts'].any((e) => lower.endsWith(e))) {
                _videoService.registerNewDownload(filePath);
              } else if (['.mp3', '.flac', '.wav', '.ogg', '.aac', '.m4a', '.wma', '.opus'].any((e) => lower.endsWith(e))) {
                _musicService.registerNewDownload(filePath);
              } else {
                _documentService.scanAllDocuments();
              }
              FileRecentsService.record(filePath);
              _homeClearState.markReopened([
                'file_$filePath',
                'recent_file_$filePath',
                'video_$filePath',
                'video_tile_$filePath',
              ]);
              unawaited(_loadHomeRecentFiles());
            }
            if (isPrivate && item.state == DownloadState.completed) {
              unawaited(_vaultService?.reconcile());
            }
            if (mounted) {
              _showDownloadBanner(
                item,
                completed: item.state == DownloadState.completed,
                failed: item.state == DownloadState.failed,
              );
            }
          },
        );
        ref.read(downloadServiceProvider.notifier).state = _downloadManager;
        _vaultService = VaultService(
          publicDownloadsDirectory: () async => Directory(_defaultDownloadDir()),
        );
        ref.read(vaultServiceProvider.notifier).state = _vaultService;
        unawaited(_vaultService!.ensureInitialized());
        _adBlocker.onBlacklistUpdated = () {};
        _adBlocker.updateBlacklist();
        _initDb();
        _initSnippets();
        // Android requests permissions from the tool that needs them, never from Home.
        _requestIosPermissions();
        _loadAiKey();
        _setupIntentChannel();
        _loadProxySettings();
      } catch (_) {}
      } // end !kIsWeb
    });
  }

  void _setupIntentChannel() {
    const channel = MethodChannel('com.hexadigitall.makaw/intent');
    channel.setMethodCallHandler((call) async {
      if (call.method == 'onNewIntent') {
        final data = call.arguments as Map?;
        _handleIncomingIntent(data);
      }
      return null;
    });
    // Handle initial intent that launched the app
    channel.invokeMethod('getInitialIntent').then((result) {
      if (result is Map) _handleIncomingIntent(result);
    }).catchError((_) {});
  }

  void _handleIncomingIntent(Map? data) {
    final action = data?['action']?.toString() ?? '';
    if (action == 'OPEN_PLAYER') {
      globalMusicService.setShowNowPlaying(true);
      return;
    }
    if (action == 'SHARE_URL') {
      final parsed = SharedUrlIntentParser.parse(
        text: data?['text']?.toString(),
        subject: data?['subject']?.toString(),
      );
      if (parsed == null) {
        if (mounted) {
          _showToast('No valid http/https link found in shared text');
        }
        return;
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _showSharedUrlIntakeSheet(parsed);
      });
    }
  }

  Future<void> _showSharedUrlIntakeSheet(SharedUrlIntent parsed) async {
    final uri = Uri.tryParse(parsed.url);
    final host = uri?.host ?? parsed.url;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF141824),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (sheetCtx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(sheetCtx).size.height * 0.88,
          ),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
              Row(
                children: [
                  const Icon(Icons.share_rounded, color: Color(0xFF38BDF8), size: 20),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      'Shared Link to Makaw',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, color: Colors.white54, size: 20),
                    onPressed: () => Navigator.pop(sheetCtx),
                  ),
                ],
              ),
              if (parsed.subject != null && parsed.subject!.isNotEmpty) ...[
                Text(
                  parsed.subject!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Color(0xFFE2E8F0),
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 4),
              ],
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: const Color(0xFF0F131D),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: Colors.white12),
                ),
                child: Text(
                  '$host • ${parsed.url}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
                ),
              ),
              const SizedBox(height: 12),
              ListTile(
                dense: true,
                leading: const Icon(Icons.open_in_browser_rounded, color: Color(0xFF38BDF8)),
                title: const Text('Open in Compass (Regular)',
                    style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
                onTap: () {
                  Navigator.pop(sheetCtx);
                  if (!mounted) return;
                  setState(() => _currentView = 'browser');
                  _navigateOrOpenNewTab(parsed.url, incognito: false);
                },
              ),
              ListTile(
                dense: true,
                leading: const Icon(Icons.visibility_off_rounded, color: Color(0xFFA78BFA)),
                title: const Text('Open in Compass Incognito',
                    style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
                onTap: () {
                  Navigator.pop(sheetCtx);
                  if (!mounted) return;
                  setState(() => _currentView = 'browser');
                  _navigateOrOpenNewTab(parsed.url, incognito: true);
                },
              ),
              ListTile(
                dense: true,
                leading: const Icon(Icons.download_rounded, color: Color(0xFF34D399)),
                title: const Text('Download Directly (Regular)',
                    style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
                onTap: () {
                  Navigator.pop(sheetCtx);
                  final mgr = _downloadManager;
                  if (mgr == null) {
                    _showToast('Download service is starting up...');
                    return;
                  }
                  unawaited(mgr.enqueue(
                    parsed.url,
                    explicitUserName: parsed.subject,
                    isPrivate: false,
                    pageUrl: parsed.url,
                  ));
                  _showToast('Queued download in Regular Downloads');
                },
              ),
            ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _checkUpdatesOnStartup() async {
    await Future.delayed(const Duration(seconds: 3));
    if (!mounted) return;
    await AppUpdateController.instance.checkForUpdate(manual: false);
  }

  Future<void> _requestIosPermissions() async {
    if (kIsWeb || !Platform.isIOS) return;
    await Future.delayed(const Duration(milliseconds: 1000));

    // Retain the existing iOS path; this change qualifies Android only.
    if (!mounted) return;
    try {
      final batch = <Permission>[
        Permission.camera,
        Permission.audio,
        Permission.videos,
        Permission.photos,
      ];
      final toRequest = <Permission>[];
      for (final p in batch) {
        if (await p.status.isDenied || await p.status.isRestricted) {
          toRequest.add(p);
        }
      }
      if (toRequest.isNotEmpty) {
        await toRequest.request();
      }
    } catch (_) {}
  }

  Future<void> _loadShortcuts() async {
    if (_shortcutsLoaded) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('browser_shortcuts');
      if (raw != null && raw.isNotEmpty) {
        final list = jsonDecode(raw) as List;
        _shortcuts = list.map((e) {
          final arr = e as List;
          return (arr[0] as String, arr[1] as String);
        }).toList();
      }
    } catch (_) {}
    if (_shortcuts.isEmpty) {
      _shortcuts = List.of(SuggestionEngine.defaultShortcuts);
    }
    _shortcutsLoaded = true;
  }

  Future<void> _saveShortcuts() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = jsonEncode(_shortcuts.map((e) => [e.$1, e.$2]).toList());
    await prefs.setString('browser_shortcuts', raw);
    _exportAppData();
  }

  /// Merges SQLite bookmarks (including imported HTML) into the shortcut list
  /// that powers the omnibox suggestions, bookmarks dialog and new-tab grid.
  Future<void> _syncBookmarksToShortcuts() async {
    try {
      await _loadShortcuts();
      final bookmarks = await BookmarkService.getAll(limit: 5000);
      if (bookmarks.isEmpty) return;
      final seen = _shortcuts.map((s) => s.$2).toSet();
      var added = 0;
      for (final bookmark in bookmarks) {
        final url = bookmark.url.trim();
        if (url.isEmpty || !seen.add(url)) continue;
        final title = bookmark.title.trim();
        _shortcuts.add((title.isEmpty ? url : title, url));
        added++;
      }
      if (added == 0) return;
      _shortcutsLoaded = true;
      await _saveShortcuts();
      if (!mounted) return;
      setState(() {});
      if (_urlController.text.trim().isNotEmpty) _onUrlChanged();
    } catch (_) {}
  }

  Future<void> _persistBookmarkToDb(String title, String url) async {
    try {
      final now = DateTime.now();
      await BookmarkService.upsert(Bookmark(
        title: title.trim().isEmpty ? url : title.trim(),
        url: url.trim(),
        createdAt: now,
        updatedAt: now,
      ));
    } catch (_) {}
  }

  bool _isCurrentPageBookmarked() {
    final url = _urlController.text.trim();
    return url.isNotEmpty && _shortcuts.any((s) => s.$2 == url);
  }

  void _toggleBookmarkForCurrentPage() {
    final url = _urlController.text.trim();
    if (url.isEmpty) return;
    if (_isCurrentPageBookmarked()) {
      _shortcuts.removeWhere((s) => s.$2 == url);
      _saveShortcuts();
      unawaited(BookmarkService.deleteByUrl(url).catchError((_) {}));
      _showToast('Bookmark removed');
      setState(() {});
    } else {
      _showAddBookmarkDialog(url);
    }
  }

  void _showAddBookmarkDialog(String url) {
    final titleCtl = TextEditingController(text: url.split('/').last.split('?').first.replaceAll(RegExp(r'[-_]'), ' '));
    final urlCtl = TextEditingController(text: url);
    showDialog(
      context: context,
      builder: (ctx) {
        final c = MakawColors.of(ctx);
        return AlertDialog(
          backgroundColor: c.popupBg,
          title: Text('Add Bookmark', style: TextStyle(color: c.textPrimary)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: titleCtl,
                style: TextStyle(color: c.textPrimary, fontSize: 14),
                decoration: InputDecoration(
                  labelText: 'Name',
                  labelStyle: TextStyle(color: c.textMuted),
                  enabledBorder: UnderlineInputBorder(borderSide: BorderSide(color: c.border)),
                  focusedBorder: UnderlineInputBorder(borderSide: BorderSide(color: c.accentTeal)),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: urlCtl,
                style: TextStyle(color: c.textPrimary, fontSize: 14),
                decoration: InputDecoration(
                  labelText: 'URL',
                  labelStyle: TextStyle(color: c.textMuted),
                  enabledBorder: UnderlineInputBorder(borderSide: BorderSide(color: c.border)),
                  focusedBorder: UnderlineInputBorder(borderSide: BorderSide(color: c.accentTeal)),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(), child: Text('Cancel', style: TextStyle(color: c.textMuted))),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: kAccentTeal, foregroundColor: Colors.white),
            onPressed: () {
              final name = titleCtl.text.trim();
              final u = urlCtl.text.trim();
              if (name.isNotEmpty && u.isNotEmpty) {
                _shortcuts.removeWhere((s) => s.$2 == u);
                _shortcuts.insert(0, (name, u));
                _saveShortcuts();
                unawaited(_persistBookmarkToDb(name, u));
                _showToast('Bookmark added');
                setState(() {});
              }
              Navigator.of(ctx).pop();
            },
            child: const Text('Save', style: TextStyle(color: Colors.white)),
          ),
        ],
        );
      },
    );
  }

  void _initSnippets() {
    _snippets = [
      {'name': 'Flutter StatelessWidget', 'code': 'class MyWidget extends StatelessWidget {\n  @override\n  Widget build(BuildContext context) {\n    return Container();\n  }\n}'},
      {'name': 'Flutter StatefulWidget', 'code': 'class MyWidget extends StatefulWidget {\n  @override\n  _MyWidgetState createState() => _MyWidgetState();\n}\n\nclass _MyWidgetState extends State<MyWidget> {\n  @override\n  Widget build(BuildContext context) {\n    return Container();\n  }\n}'},
      {'name': 'JS Fetch GET', 'code': 'fetch("/api/data")\n  .then(r => r.json())\n  .then(data => console.log(data))\n  .catch(err => console.error(err));'},
      {'name': 'JS Arrow Function', 'code': 'const fn = (args) => {\n  return args;\n};'},
      {'name': 'Python Flask Route', 'code': '@app.route("/api", methods=["GET"])\ndef api():\n    return jsonify({"message": "Hello"})'},
      {'name': 'CSS Flex Center', 'code': '.container {\n  display: flex;\n  justify-content: center;\n  align-items: center;\n}'},
      {'name': 'HTML5 Boilerplate', 'code': '<!DOCTYPE html>\n<html lang="en">\n<head>\n  <meta charset="UTF-8">\n  <meta name="viewport" content="width=device-width, initial-scale=1.0">\n  <title>Document</title>\n</head>\n<body>\n\n</body>\n</html>'},
    ];
  }

  // ─── DB ─────────────────────────────────────────────────────────────────────

  Future<void> _initDb() async {
    if (kIsWeb) return;
    final dir = await getApplicationDocumentsDirectory();
    _projectPath = p.join(dir.path, 'makaw_projects');
    await Directory(_projectPath).create(recursive: true);

    _db = await openDatabase(
      p.join(dir.path, 'makaw.db'),
      version: 6,
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE projects (
            id INTEGER PRIMARY KEY,
            name TEXT,
            content TEXT,
            language TEXT,
            path TEXT,
            updated_at TEXT
          )
        ''');
        await db.execute('''
          CREATE TABLE history (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            url TEXT NOT NULL,
            title TEXT,
            time TEXT NOT NULL,
            favicon_url TEXT,
            visit_count INTEGER NOT NULL DEFAULT 1,
            visit_times TEXT,
            UNIQUE(url)
          )
        ''');
        await db.execute('CREATE INDEX idx_history_time ON history(time DESC)');
        await ModelRegistryRepositoryImpl.createSchema(db);
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 6) await ModelRegistryRepositoryImpl.createSchema(db);
        if (oldVersion < 2) {
          await db.execute('''
            CREATE TABLE IF NOT EXISTS history (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              url TEXT NOT NULL,
              title TEXT,
              time TEXT NOT NULL,
              UNIQUE(url)
            )
          ''');
        }
        if (oldVersion < 3) {
          try {
            await db.execute('ALTER TABLE history ADD COLUMN favicon_url TEXT');
          } catch (_) {}
          try {
            await db.execute('CREATE INDEX IF NOT EXISTS idx_history_time ON history(time DESC)');
          } catch (_) {}
        }
        if (oldVersion < 4) {
          try {
            await db.execute('ALTER TABLE history ADD COLUMN visit_count INTEGER NOT NULL DEFAULT 1');
          } catch (_) {}
        }
        if (oldVersion < 5) {
          try {
            await db.execute('ALTER TABLE history ADD COLUMN visit_times TEXT');
          } catch (_) {}
        }
      },
    );
    ModelRegistryRepositoryImpl.bind(_db!);
    HistoryService.init(_db!);
    await _initManagerDb();
    _preseedGoogleConsentCookies();
    _loadProjects();
    _loadHistory();
    HistoryService.pruneOldEntries().catchError((_) {});
  }

  /// Initialize the centralized manager DB and register each manager service.
  Future<void> _initManagerDb() async {
    if (kIsWeb) return;
    try {
      await MakawManagerDb.init();
      final mgr = MakawManagerDb.db;
      BookmarkService.init(mgr);
      SettingsService.init(mgr);
      LyricService.init(mgr);
      SubtitleService.init(mgr);
      FileRecentsService.init(mgr);
      DocumentStateService.init(mgr);
      unawaited(DocumentStateService.warmCache());
    unawaited(_loadHomeRecentFiles());
      await _migrateLegacyShortcuts();
      await _syncBookmarksToShortcuts();
    } catch (_) {}
  }

  /// Migrate the legacy `browser_shortcuts` prefs into the bookmarks table,
  /// running once and only when shortcuts exist that aren't yet bookmarked.
  Future<void> _migrateLegacyShortcuts() async {
    try {
      await _loadShortcuts();
      final anyBookmarks = (await BookmarkService.getAll(limit: 1)).isNotEmpty;
      if (anyBookmarks) return;
      final migrated = await BookmarkService.migrateShortcuts(_shortcuts);
      if (migrated > 0) {
        _showToast('Imported $migrated saved bookmarks');
      }
    } catch (_) {}
  }

  Future<void> _preseedGoogleConsentCookies() async {
    try {
      final cm = CookieManager.instance();
      final existing = await cm.getCookies(url: WebUri('https://www.google.com'));
      final hasSOCS = existing.any((c) => c.name == 'SOCS');
      if (!hasSOCS) {
        await cm.setCookie(
          url: WebUri('https://www.google.com'),
          name: 'SOCS',
          value: 'CAISHAgBEhJnd3NfMjAyNDA0MTYtMF9SQzEgGgJlbiAEGgIgAQ',
          domain: '.google.com',
          path: '/',
          isSecure: true,
        );
      }
    } catch (_) {}
  }

  Future<void> _loadProjects() async {
    final data = await _db!.query('projects', orderBy: 'updated_at DESC');
    setState(() => _projects = data);
  }

  Future<void> _loadHistory() async {
    try {
      final rows = await _db!.query('history', orderBy: 'time DESC', limit: 500);
      setState(() {
        _browserHistory = rows.map<Map<String, dynamic>>((r) => <String, dynamic>{
          'url': r['url'] as String? ?? '',
          'title': r['title'] as String? ?? '',
          'time': r['time'] as String? ?? '',
        }).toList();
      });
    } catch (_) {}
  }

  Future<void> _loadSavedSession() async {
    final prefs = await SharedPreferences.getInstance();
    final tabsJson = prefs.getString('saved_tabs');
    if (tabsJson != null) {
      try {
        // Do NOT revive a saved multi-tab session as live webviews at boot:
        // every tab mounts a platform InAppWebView up front, and the stacked
        // platform views trip a Flutter layout stack-overflow on Windows
        // (LayoutBuilder recursion under the webviews — #191188 crash family).
        // Instead, carry the session's URLs over as Recent Tabs (one tap on
        // the New Tab page reopens them) and always boot with a single empty
        // tab, which is the layout state every stable boot used.
        final tabs = jsonDecode(tabsJson) as List;
        for (final t in tabs) {
          final url = t['url'] as String? ?? '';
          if (url.isEmpty) continue;
          _recentTabs.removeWhere((rt) => rt['url'] == url);
          _recentTabs.insert(0, {'url': url, 'title': t['title'] as String? ?? url});
          if (_recentTabs.length > _maxRecentTabs) _recentTabs.removeLast();
        }
        if (_recentTabs.isNotEmpty && mounted) setState(() {});
      } catch (_) {}
    }
    if (_browserTabs.isEmpty) {
      _tabs.create(focusInput: false);
    } else {
      _tabs.select(_browserTabs.first.id);
    }

    // RS1: Typed 5-workspace session restore honoring user startup preference.
    _startupBehavior = StartupBehavior.fromStorage(
      prefs.getString(SessionRestoreService.startupBehaviorKey),
    );
    final rawRestoreState = SessionRestoreState.fromJsonString(
      prefs.getString(SessionRestoreService.stateKey),
    );
    final sanitizedRestore = rawRestoreState.sanitize(behavior: _startupBehavior);

    final lastMode = prefs.getString('last_view_mode');
    final lastUrl = prefs.getString('last_browser_url') ?? '';
    final lastScroll = prefs.getDouble('last_scroll_y') ?? 0;

    if (_startupBehavior == StartupBehavior.startAtHome) {
      _viewMode = ViewMode.home;
      _browserSubView = BrowserSubView.browsing;
      _lastRestorableWorkspace = 'home';
    } else if (sanitizedRestore.workspace == 'browser' &&
        !_isBlockedRedirect(sanitizedRestore.browserUrl) &&
        _browserTabs.isNotEmpty) {
      final tab = _browserTabs.first;
      _tabNavigation.commit(tab, sanitizedRestore.browserUrl);
      _viewMode = ViewMode.browsing;
      _browserSubView = BrowserSubView.browsing;
      _lastRestorableWorkspace = 'browser';
      final scrollRestore = sanitizedRestore.browserScrollY > 0
          ? sanitizedRestore.browserScrollY
          : lastScroll;
      if (scrollRestore > 0) _pendingScrollRestore[tab.id] = scrollRestore;
      _syncUrlController();
    } else if (SessionRestoreState.isRestorableWorkspace(sanitizedRestore.workspace) &&
        sanitizedRestore.workspace != 'browser') {
      // Seed Makaw Home underneath so Back walks step-by-step back to Home.
      _viewMode = ViewMode.home;
      _browserSubView = BrowserSubView.browsing;
      _lastRestorableWorkspace = sanitizedRestore.workspace;
      _lastExplorerPath = sanitizedRestore.explorerPath;
      _pendingRestoreWorkspace = sanitizedRestore.workspace;
      _pendingRestoreExplorerPath = sanitizedRestore.explorerPath;
    } else if (rawRestoreState.workspace == 'home' &&
        lastMode == ViewMode.browsing.name &&
        lastUrl.isNotEmpty &&
        lastUrl != 'about:blank' &&
        !_isBlockedRedirect(lastUrl) &&
        _browserTabs.isNotEmpty) {
      final tab = _browserTabs.first;
      _tabNavigation.commit(tab, lastUrl);
      _viewMode = ViewMode.browsing;
      _browserSubView = BrowserSubView.browsing;
      _lastRestorableWorkspace = 'browser';
      if (lastScroll > 0) _pendingScrollRestore[tab.id] = lastScroll;
      _syncUrlController();
    } else {
      // Default to Makaw Home when no restorable workspace was recorded.
      _viewMode = ViewMode.home;
      _browserSubView = BrowserSubView.browsing;
      _lastRestorableWorkspace = 'home';
    }
    final savedDismissed = prefs.getStringList('dismissed_home_items');
    if (savedDismissed != null) {
      _dismissedHomeItems.addAll(savedDismissed);
    }
    _homeClearState.continueClearedAtMs = prefs.getInt('home_continue_cleared_at') ?? 0;
    _homeClearState.recentClearedAtMs = prefs.getInt('home_recent_cleared_at') ?? 0;
    _homeQuickActionIds = HomeQuickActionsStore.sanitize(
      prefs.getStringList(HomeQuickActionsStore.prefsKey),
    );
    _sessionLoaded = true;
    if (mounted) {
      setState(() {});
      final pendingWs = _pendingRestoreWorkspace;
      final pendingExplorer = _pendingRestoreExplorerPath;
      if (pendingWs != null) {
        _pendingRestoreWorkspace = null;
        _pendingRestoreExplorerPath = null;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          if (pendingWs == 'files' && pendingExplorer != null && pendingExplorer.isNotEmpty) {
            _openFileExplorerAt(pendingExplorer, fromHome: true);
          } else {
            _switchToView(pendingWs);
          }
        });
      }
    }
  }

  Timer? _saveSessionDebounce;
  Timer? _snapshotCaptureTimer;

  void _scheduleSaveSession() {
    if (!_sessionLoaded) return;
    _saveSessionDebounce?.cancel();
    _saveSessionDebounce = Timer(const Duration(milliseconds: 350), () {
      _saveSessionDebounce = null;
      if (mounted) unawaited(_saveSession());
    });
  }

  Future<void> _saveSession() async {
    _saveSessionDebounce?.cancel();
    _saveSessionDebounce = null;
    // Never persist defaults before the saved session has been read.
    if (!_sessionLoaded) return;
    final prefs = await SharedPreferences.getInstance();
    final savedTabs = _browserTabs.where((t) => !t.incognito).toList();
    final tabsJson = jsonEncode(savedTabs.map((t) => {
      'url': t.url,
      'title': t.title,
      'incognito': t.incognito,
      'historyStack': t.historyStack,
      'historyIndex': t.historyIndex,
    }).toList());
    await prefs.setString('saved_tabs', tabsJson);
    final activeTab = _activeTab;
    await prefs.setInt('active_tab_id', activeTab.incognito ? (savedTabs.isNotEmpty ? savedTabs.first.id : 0) : _activeBrowserTabId);
    await prefs.setString('last_view_mode', _viewMode.name);
    await prefs.setString('last_browser_url', activeTab.incognito ? '' : activeTab.url);
    await prefs.setDouble('last_scroll_y', _lastScrollY);

    final restorableActive = _activeToolRoutes
        .where(SessionRestoreState.isRestorableWorkspace)
        .toList();
    String effectiveWorkspace;
    if (_isIncognitoActive) {
      effectiveWorkspace = 'home';
    } else if (restorableActive.isNotEmpty) {
      effectiveWorkspace = restorableActive.last;
    } else if (_viewMode == ViewMode.browsing &&
        !activeTab.incognito &&
        activeTab.url.isNotEmpty &&
        activeTab.url != 'about:blank') {
      effectiveWorkspace = 'browser';
    } else if (SessionRestoreState.isRestorableWorkspace(_lastRestorableWorkspace) &&
        _appRouteObserver.hasPushedRoutes) {
      effectiveWorkspace = _lastRestorableWorkspace;
    } else {
      effectiveWorkspace = 'home';
    }
    final restoreSnapshot = SessionRestoreState(
      workspace: effectiveWorkspace,
      browserUrl: effectiveWorkspace == 'browser' ? activeTab.url : '',
      browserScrollY: effectiveWorkspace == 'browser' ? _lastScrollY : 0,
      explorerPath: effectiveWorkspace == 'files' ? _lastExplorerPath : null,
      savedAtMs: DateTime.now().millisecondsSinceEpoch,
    ).sanitize(behavior: StartupBehavior.resumeLastWorkspace);
    await prefs.setString(SessionRestoreService.stateKey, restoreSnapshot.toJsonString());

    await prefs.setStringList('dismissed_home_items', _dismissedHomeItems.toList());
    await prefs.setInt('home_continue_cleared_at', _homeClearState.continueClearedAtMs);
    await prefs.setInt('home_recent_cleared_at', _homeClearState.recentClearedAtMs);
  }

  Future<void> _persistDismissedHomeItems() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList('dismissed_home_items', _dismissedHomeItems.toList());
      await prefs.setInt('home_continue_cleared_at', _homeClearState.continueClearedAtMs);
      await prefs.setInt('home_recent_cleared_at', _homeClearState.recentClearedAtMs);
      await _exportAppData();
    } catch (_) {}
  }

  // ─── Browser Tabs ───────────────────────────────────────────────────────────

  BrowserTab get _activeBrowserTab => _tabs.active;

  InAppWebViewController? get _activeWebview => _tabNavigation[_activeBrowserTabId]?.controller;

  BrowserTab get _activeTab => _activeBrowserTab;

  void _warmUpDns(String url) {
    if (kIsWeb) return;
    try {
      final uri = Uri.parse(url);
      if (uri.host.isNotEmpty) {
        InternetAddress.lookup(uri.host).then((_) {}, onError: (_) {});
      }
    } catch (_) {}
  }

  void _incrementBlockedCount(int tabId) {
    _tabBlockedCount[tabId] = (_tabBlockedCount[tabId] ?? 0) + 1;
    if (mounted && tabId == _activeBrowserTabId) {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (mounted && tabId == _activeBrowserTabId) setState(() {});
      });
    }
  }

  void _openLinkInBackgroundTab(String raw, {bool? incognito}) {
    final url = raw.trim();
    if (url.isEmpty) return;
    _tabs.create(
      url: url,
      incognito: incognito ?? _isIncognitoActive,
      focusInput: false,
      activate: false,
    );
    _scheduleSaveSession();
    if (mounted) setState(() {});
    _showToast('Opened in background tab');
  }

  void _createBrowserTab({bool incognito = false, String? url, bool focusInput = true}) {
    final tab = _tabs.create(url: url, incognito: incognito, focusInput: focusInput);
    if (NewTabTrace.enabled && tab.isEmpty && !incognito && focusInput) {
      final trace = _tabTraces[tab.id] = NewTabTrace.start()!;
      if (View.of(context).viewInsets.bottom > 0) trace.mark(NewTabMark.imeAlreadyVisible);
    }
    setState(() {
      _browserSubView = tab.isEmpty ? BrowserSubView.newTab : BrowserSubView.browsing;
      _viewMode = tab.isEmpty ? ViewMode.newTab : ViewMode.browsing;
      _syncUrlController(notify: false);
    });
    _scheduleSaveSession();
  }

  Future<void> _captureCurrentTabSnapshot() async {
    final view = _tabNavigation[_activeBrowserTabId];
    final ctrl = view?.controller;
    if (view == null || ctrl == null || view.tab.incognito || view.tab.isEmpty) return;
    final current = view.checkpoint();
    try {
      final data = await ctrl.takeScreenshot(
        screenshotConfiguration: ScreenshotConfiguration(
          compressFormat: CompressFormat.JPEG,
          quality: 55,
          snapshotWidth: 360,
        ),
      );
      // The tray consumes the in-memory preview. A late capture must not
      // repopulate a closed tab or leave an orphan JPEG on disk.
      if (data != null && mounted && current()) _tabSnapshots[view.tab.id] = data;
    } catch (_) {}
  }

  Future<void> _switchBrowserTab(int id) async {
    final tab = _browserTabs.where((t) => t.id == id).firstOrNull;
    if (tab == null) return;
    // PV3: resuming/switching into Incognito after the privacy session
    // expired (or after backgrounding) requires re-authentication.
    if (tab.incognito &&
        (id != _activeBrowserTabId || _showHomeScreen) &&
        !privacyGateService.isUnlocked) {
      final ok = await showPrivacyGate(context);
      if (!ok || !mounted) return;
    }
    if (id == _activeBrowserTabId) {
      if (!tab.isEmpty && _showHomeScreen) {
        setState(() {
          _browserSubView = BrowserSubView.browsing;
          _viewMode = ViewMode.browsing;
          _syncUrlController(notify: false);
        });
      }
      return;
    }
    _urlFocusNode.unfocus();
    setState(() {
      _tabs.select(id);
      _browserSubView = tab.isEmpty ? BrowserSubView.newTab : BrowserSubView.browsing;
      _viewMode = tab.isEmpty ? ViewMode.newTab : ViewMode.browsing;
      _syncUrlController(notify: false);
    });
  }

  void _closeBrowserTab(int id) {
    _closeBrowserTabs({id});
  }

  TabCloseTransition _closeBrowserTabs(Set<int> ids) {
    final activeClosed = ids.contains(_activeBrowserTabId);
    final change = _tabs.close(ids);
    if (change.closed.isEmpty) return change;
    for (final tab in change.closed) {
      if (!tab.isEmpty && !tab.incognito) {
        _recentTabs.removeWhere((t) => t['url'] == tab.url);
        _recentTabs.insert(0, {'url': tab.url, 'title': tab.title});
        if (_recentTabs.length > _maxRecentTabs) _recentTabs.removeLast();
      }
      final closingCtrl = _tabNavigation[tab.id]?.controller;
      if (closingCtrl != null) {
        unawaited(closingCtrl.stopLoading().catchError((_) {}));
        if (!kIsWeb && Platform.isAndroid) {
          unawaited(closingCtrl.pause().catchError((_) {}));
        }
      }
      _tabNavigation.close(tab.id);
      _dockScrollController.removeTab(tab.id);
      _tabTraces.remove(tab.id);
      _pendingScrollRestore.remove(tab.id);
      _tabSnapshots.remove(tab.id);
      _tabProgress.remove(tab.id);
      _tabMedia.remove(tab.id);
      _tabErrorMessages.remove(tab.id);
      _tabErrorUrls.remove(tab.id);
      _tabDownloadContexts.remove(tab.id);
      _tabBlockedCount.remove(tab.id);
      _dialogShield.removeTab(tab.id);
    }
    setState(() {
      if (activeClosed || _browserTabs.isEmpty) {
        final landing = _activeBrowserTab.isEmpty;
        _browserSubView = landing ? BrowserSubView.newTab : BrowserSubView.browsing;
        _viewMode = landing ? ViewMode.newTab : ViewMode.browsing;
      }
      _syncUrlController(notify: false);
    });
    _scheduleSaveSession();
    return change;
  }

  void _onBrowserNavigation(BrowserTab tab, String url) {
    if (url.isEmpty || url == 'about:blank') return;
    if (tab.url == url) {
      if (tab.id == _activeBrowserTabId &&
          _viewMode == ViewMode.browsing &&
          !_urlFocusNode.hasFocus &&
          _urlController.text != url) {
        _syncUrlController();
      }
      return;
    }
    tab.url = url;
    tab.title = url;
    tab.pushHistory(url);
    _autofillOffer = null;
    _clearSaveLoginOffer();
    if (tab.id == _activeBrowserTabId && _viewMode == ViewMode.browsing) _syncUrlController();
    _scheduleSaveSession();
  }

  void _syncUrlController({bool notify = true}) {
    final tab = _activeBrowserTab;
    _suggestDebounce?.cancel();
    _searchSuggestionsGeneration++;
    _ignoreUrlChanges = true;
    if (tab.isEmpty || !_showHomeScreen) {
      _urlController.text = tab.isEmpty ? '' : tab.url;
    }
    _ignoreUrlChanges = false;
    _searchSuggestions = [];
    _searchSuggestionsQuery = '';
    _suggestions = [];
    _autofillOffer = null;
    _clearSaveLoginOffer();
    if (notify && mounted) {
      setState(() {});
    }
  }

  void _addHistoryEntry(BrowserTab source, String url, String title) {
    if (source.incognito) return;
    final key = HistoryService.normalizeUrl(url);
    if (key == null) return;
    final entryTitle = title.isEmpty ? key : title;
    final existing = _browserHistory.indexWhere((e) => e['url'] == key);
    if (existing >= 0) {
      final entry = _browserHistory.removeAt(existing);
      final count = (entry['visit_count'] as int? ?? 1) + 1;
      entry['time'] = DateTime.now().toIso8601String();
      entry['visit_count'] = count;
      entry['title'] = entryTitle;
      _browserHistory.insert(0, entry);
    } else {
      _browserHistory.insert(0, <String, dynamic>{'url': key, 'title': entryTitle, 'time': DateTime.now().toIso8601String(), 'visit_count': 1});
    }
    if (_browserHistory.length > 500) _browserHistory.removeRange(500, _browserHistory.length);
    _homeClearState.markReopened(['browser_$key', 'recent_browser_$key']);
    HistoryService.addEntry(HistoryItem(
      url: key,
      title: entryTitle,
      timestamp: DateTime.now().millisecondsSinceEpoch,
    )).catchError((_) {});
  }

  void _typeViewNavigate(String raw) {
    if (_typeViewFromHome) {
      _navigateOrOpenNewTab(raw);
    } else {
      _navigateInCurrentTab(raw);
    }
  }

  void _navigateInCurrentTab(String raw) => _openAddress(raw, openNew: false);

  void _navigateOrOpenNewTab(String raw, {bool? incognito}) =>
      _openAddress(raw, openNew: true, incognito: incognito);

  void _openAddress(String raw, {required bool openNew, bool? incognito}) {
    raw = raw.trim();
    if (raw.isEmpty) return;
    final String url;
    if (raw.contains(' ') || (!raw.contains('.') && !raw.contains('://'))) {
      url = 'https://www.google.com/search?q=${Uri.encodeComponent(raw)}';
    } else {
      url = raw.startsWith('http://') || raw.startsWith('https://') ? raw : 'https://$raw';
    }
    final private = incognito ?? _isIncognitoActive;
    final tab = _tabs.targetForAddress(openNew: openNew, incognito: private);
    _suggestDebounce?.cancel();
    _urlFocusNode.unfocus();
    _warmUpDns(url);
    if (tab == null) {
      _createBrowserTab(incognito: private, url: url);
      return;
    }
    _pendingScrollRestore.remove(tab.id);
    _tabNavigation.commit(tab, url);
    setState(() {
      _tabs.clearInputRequest();
      _browserSubView = BrowserSubView.browsing;
      _viewMode = ViewMode.browsing;
      _tabErrorUrls.remove(tab.id);
      _tabErrorMessages.remove(tab.id);
    });
    _syncUrlController();
    _saveSession();
  }

  Future<void> _showTabSwitcher() async {
    // Capture a lightweight thumbnail after the 200ms slide-up transition so
    // GPU readback never drops frames while opening the tab tray.
    _snapshotCaptureTimer?.cancel();
    _snapshotCaptureTimer = Timer(const Duration(milliseconds: 240), () {
      _snapshotCaptureTimer = null;
      if (mounted) unawaited(_captureCurrentTabSnapshot());
    });
    if (!mounted) return;
    final activeTab = _activeBrowserTab;
    Navigator.of(context).push(
      PageRouteBuilder(
        pageBuilder: (_, __, ___) => TabTrayPage(
          tabs: _browserTabs,
          activeTabId: _activeBrowserTabId,
          snapshots: _tabSnapshots,
          initialIsIncognito: activeTab.incognito,
          onSwitchTab: (id) {
            _switchBrowserTab(id);
          },
          onCloseTabs: _closeBrowserTabs,
          onCreateTab: () {
            _createBrowserTab();
          },
          onCreateIncognitoTab: () {
            _createBrowserTab(incognito: true);
          },
        ),
        transitionDuration: Duration(milliseconds: 200),
        reverseTransitionDuration: Duration(milliseconds: 150),
        transitionsBuilder: (_, anim, __, child) => SlideTransition(
          position: Tween<Offset>(begin: Offset(0, 1), end: Offset.zero).animate(CurvedAnimation(parent: anim, curve: Curves.easeOutCubic)),
          child: child,
        ),
      ),
    );
  }

  // ─── Media Sniffer & Downloads ───────────────────────────────────────────────

  static const _incognitoStitchNotice = 'Stream stitching is unavailable in Incognito.';

  /// Checks that [source] is still mounted and alive in the tab strip.
  /// Privacy is always derived from [source.incognito], never from the
  /// currently selected tab after an async dialog or callback.
  bool _isLiveBrowserTab(BrowserTab source) {
    return mounted && _browserTabs.any((tab) => identical(tab, source));
  }

  void _recordTabDownloadContext(int tabId, {String? title, String? url}) {
    final cleaned = MediaFilenameHeuristics.cleanPageTitleForFilename(
      title,
      pageUrl: url,
    );
    if (cleaned != null && cleaned.isNotEmpty) {
      _tabDownloadContexts[tabId] = (title: cleaned, url: url ?? '');
    }
  }

  /// Intercepts file download requests, checks if the file has already been downloaded,
  /// and prompts the user with "Download again?" so they can cancel if triggered by error.
  Future<void> _handleDownloadRequest(
    String url, {
    required BrowserTab source,
    String? filename,
    String? explicitUserName,
    String? variantLabel,
    bool isBatch = false,
    String? contentDisposition,
    String? linkText,
    String? pageTitle,
    String? pageUrl,
    String? originPageTitle,
    String? originPageUrl,
    String? contentType,
    Map<String, String>? requestHeaders,
  }) async {
    if (!_isLiveBrowserTab(source)) return;
    final mgr = _downloadManager;
    if (mgr == null) return;

    final ctx = _tabDownloadContexts[source.id];
    final effectiveOriginTitle = originPageTitle ?? ctx?.title;
    final effectiveOriginUrl = originPageUrl ?? ctx?.url;
    final effectivePageTitle = pageTitle ?? source.title;
    final effectivePageUrl = pageUrl ?? source.url;

    // Capture initiating tab privacy before any async dialog or tab switch.
    final isPrivate = source.incognito;
    final resolvedFilename = mgr.resolveFilename(
      url,
      filename: filename,
      explicitUserName: explicitUserName,
      variantLabel: variantLabel,
      isBatch: isBatch,
      contentDisposition: contentDisposition,
      linkText: linkText,
      pageTitle: effectivePageTitle,
      pageUrl: effectivePageUrl,
      originPageTitle: effectiveOriginTitle,
      originPageUrl: effectiveOriginUrl,
      contentType: contentType,
    );
    final isDup = mgr.isDuplicate(
      url,
      filename: filename,
      explicitUserName: explicitUserName,
      variantLabel: variantLabel,
      isBatch: isBatch,
      isPrivate: isPrivate,
      contentDisposition: contentDisposition,
      linkText: linkText,
      pageTitle: effectivePageTitle,
      pageUrl: effectivePageUrl,
      originPageTitle: effectiveOriginTitle,
      originPageUrl: effectiveOriginUrl,
      contentType: contentType,
    );

    if (isDup && mounted) {
      final shouldDownload = await showDialog<bool>(
        context: context,
        builder: (ctx) {
          final c = MakawColors.of(ctx);
          return AlertDialog(
            backgroundColor: c.popupBg,
            title: Text('Download again?', style: TextStyle(color: c.textPrimary, fontWeight: FontWeight.bold)),
            content: Text(
              'You have already downloaded "$resolvedFilename". Do you want to download it again?',
              style: TextStyle(color: c.textMuted, fontSize: 14),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: Text('Cancel', style: TextStyle(color: c.textMuted)),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF14B8A6), foregroundColor: Colors.white),
                onPressed: () => Navigator.of(ctx).pop(true),
                child: const Text('Download again'),
              ),
            ],
          );
        },
      );

      if (shouldDownload != true || !_isLiveBrowserTab(source)) {
        return;
      }

      await mgr.enqueue(
        url,
        filename: filename,
        explicitUserName: explicitUserName,
        variantLabel: variantLabel,
        isBatch: isBatch,
        forceNew: true,
        isPrivate: isPrivate,
        contentDisposition: contentDisposition,
        linkText: linkText,
        pageTitle: effectivePageTitle,
        pageUrl: effectivePageUrl,
        originPageTitle: effectiveOriginTitle,
        originPageUrl: effectiveOriginUrl,
        contentType: contentType,
        requestHeaders: requestHeaders,
      );
      return;
    }

    await mgr.enqueue(
      url,
      filename: filename,
      explicitUserName: explicitUserName,
      variantLabel: variantLabel,
      isBatch: isBatch,
      isPrivate: isPrivate,
      contentDisposition: contentDisposition,
      linkText: linkText,
      pageTitle: effectivePageTitle,
      pageUrl: effectivePageUrl,
      originPageTitle: effectiveOriginTitle,
      originPageUrl: effectiveOriginUrl,
      contentType: contentType,
      requestHeaders: requestHeaders,
    );
  }

  void _showDownloadBanner(DownloadItem item, {required bool completed, bool failed = false}) {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;

    final filePath = item.savePath ?? item.filePath;
    final isPrivate = item.isPrivate ||
        (filePath != null && FileExclusionFilter.isPrivateManagedPath(filePath));
    final accent = failed
        ? const Color(0xFFEF4444)
        : (completed
            ? const Color(0xFF10B981)
            : (isPrivate ? const Color(0xFFA78BFA) : const Color(0xFFFB923C)));
    final badgeText = failed
        ? (isPrivate ? 'VAULT DOWNLOAD FAILED' : 'DOWNLOAD FAILED')
        : (completed
            ? (isPrivate ? 'VAULT DOWNLOAD COMPLETED' : 'DOWNLOAD COMPLETED')
            : (isPrivate ? 'VAULT DOWNLOAD STARTED' : 'DOWNLOAD STARTED'));
    final subText = failed
        ? (item.error ?? 'Could not complete download')
        : (completed
            ? (isPrivate
                ? '${item.sizeStr != '--' ? '${item.sizeStr}  \u2022  ' : ''}Saved to Vault'
                : '${item.sizeStr != '--' ? '${item.sizeStr}  \u2022  ' : ''}Saved to ${filePath != null ? p.basename(p.dirname(filePath)) : 'Downloads'}')
            : (isPrivate
                ? 'Saving to Vault'
                : 'Saving to ${filePath != null ? p.basename(p.dirname(filePath)) : 'Downloads'}'));

    IconData fileIcon = Icons.insert_drive_file_rounded;
    final lower = item.filename.toLowerCase();
    if (['.mp4', '.mkv', '.webm', '.mov', '.avi'].any(lower.endsWith)) fileIcon = Icons.movie_rounded;
    else if (['.mp3', '.flac', '.wav', '.aac', '.m4a'].any(lower.endsWith)) fileIcon = Icons.music_note_rounded;
    else if (['.zip', '.rar', '.7z', '.tar', '.gz'].any(lower.endsWith)) fileIcon = Icons.folder_zip_rounded;
    else if (lower.endsWith('.pdf')) fileIcon = Icons.picture_as_pdf_rounded;
    else if (['.jpg', '.jpeg', '.png', '.webp'].any(lower.endsWith)) fileIcon = Icons.image_rounded;
    else if (lower.endsWith('.apk')) fileIcon = Icons.android_rounded;

    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        behavior: SnackBarBehavior.floating,
        duration: Duration(seconds: completed ? 5 : 3),
        padding: EdgeInsets.zero,
        margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        content: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFF131C30), Color(0xFF0E1525)],
            ),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: accent.withValues(alpha: 0.65), width: 1.2),
            boxShadow: [
              BoxShadow(
                color: accent.withValues(alpha: 0.22),
                blurRadius: 16,
                offset: const Offset(0, 4),
              ),
              const BoxShadow(
                color: Color(0x88000000),
                blurRadius: 12,
                offset: Offset(0, 4),
              ),
            ],
          ),
          child: Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: accent.withValues(alpha: 0.45)),
                ),
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Icon(
                      failed
                          ? Icons.error_outline_rounded
                          : (completed ? Icons.check_circle_rounded : fileIcon),
                      color: accent,
                      size: 22,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                          decoration: BoxDecoration(
                            color: accent.withValues(alpha: 0.2),
                            borderRadius: BorderRadius.circular(5),
                          ),
                          child: Text(
                            badgeText,
                            style: TextStyle(
                              color: accent,
                              fontSize: 9.5,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0.7,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      item.filename,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subText,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              if (completed && filePath != null && filePath.isNotEmpty) ...[
                InkWell(
                  onTap: () {
                    messenger.hideCurrentSnackBar();
                    _openFile(filePath, isPrivate: isPrivate);
                  },
                  borderRadius: BorderRadius.circular(10),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                    decoration: BoxDecoration(
                      color: accent,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Text('Open', style: TextStyle(color: Colors.black, fontSize: 11.5, fontWeight: FontWeight.bold)),
                  ),
                ),
                const SizedBox(width: 6),
                if (isPrivate)
                  InkWell(
                    onTap: () {
                      messenger.hideCurrentSnackBar();
                      _pendingDownloadsInitialPrivate = true;
                      _switchToView('downloads');
                    },
                    borderRadius: BorderRadius.circular(10),
                    child: Container(
                      padding: const EdgeInsets.all(7),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Icon(Icons.lock_outline_rounded, color: Colors.white, size: 17),
                    ),
                  )
                else
                  InkWell(
                    onTap: () {
                      messenger.hideCurrentSnackBar();
                      _openFileExplorerAt(p.dirname(filePath), highlightFile: filePath);
                    },
                    borderRadius: BorderRadius.circular(10),
                    child: Container(
                      padding: const EdgeInsets.all(7),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Icon(Icons.folder_open_rounded, color: Colors.white, size: 17),
                    ),
                  ),
              ] else if (!failed) ...[
                InkWell(
                  onTap: () {
                    messenger.hideCurrentSnackBar();
                    if (isPrivate) _pendingDownloadsInitialPrivate = true;
                    _switchToView('downloads');
                  },
                  borderRadius: BorderRadius.circular(10),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: accent.withValues(alpha: 0.4)),
                    ),
                    child: Text('View', style: TextStyle(color: accent, fontSize: 11.5, fontWeight: FontWeight.bold)),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  void _showMediaSnifferPage(BrowserTab source) {
    if (!_isLiveBrowserTab(source)) return;
    final sourceMedia = _tabMedia[source.id];
    if (sourceMedia == null || sourceMedia.isEmpty) return;
    final items = List<MediaItem>.from(sourceMedia);

    showModalBottomSheet(
      context: context,
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      isScrollControlled: true,
      isDismissible: true,
      useSafeArea: true,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(0))),
      builder: (ctx) => MediaSnifferPage(
        items: items,
        showToast: _showToast,
        onDownload: (item) {
          _handleDownloadRequest(
            item.url,
            source: source,
            filename: !item.userRenamed && item.title.isNotEmpty ? item.title : null,
            explicitUserName: item.userRenamed && item.title.isNotEmpty ? item.title : null,
            variantLabel: item.variantLabel,
          );
          setState(() {});
        },
        onDownloadAll: (items) async {
          final isBatch = items.length > 1;
          for (final item in items) {
            if (!_isLiveBrowserTab(source)) return;
            await _handleDownloadRequest(
              item.url,
              source: source,
              filename: !item.userRenamed && item.title.isNotEmpty ? item.title : null,
              explicitUserName: item.userRenamed && item.title.isNotEmpty ? item.title : null,
              variantLabel: item.variantLabel,
              isBatch: isBatch,
            );
            sourceMedia.removeWhere((m) => m.url == item.url);
          }
          if (mounted) setState(() {});
        },
        onClear: () {
          sourceMedia.clear();
          setState(() {});
        },
        onDelete: (item) {
          sourceMedia.removeWhere((m) => m.url == item.url);
          _tabSuppressedMedia.add(item.url);
          setState(() {});
        },
        onStitch: (item) async {
          if (!_isLiveBrowserTab(source)) return;
          if (source.incognito) {
            _showToast(_incognitoStitchNotice);
            return;
          }
          final segs = item.segments ?? const [];
          if (segs.isEmpty) {
            _showToast('No stream segments to stitch');
            return;
          }
          _showToast('Stitching ${segs.length} segments…');
          try {
            final out = await _ffmpegStitch.stitch(
              segmentUrls: segs,
              outputFilename: 'stitched_${DateTime.now().millisecondsSinceEpoch}.mp4',
            );
            _showToast(out == null ? 'Stitch failed' : 'Video saved');
          } catch (_) {
            _showToast('Stitch failed');
          }
        },
        onRename: (oldItem, newName) {
          final idx = sourceMedia.indexWhere((m) => m.url == oldItem.url);
          if (idx >= 0) {
            final old = sourceMedia[idx];
            sourceMedia[idx] = MediaItem(url: old.url, type: old.type, title: newName, formats: old.formats);
            setState(() {});
          }
        },
      ),
    );
  }

  // ─── Theme ───────────────────────────────────────────────────────────────────

  void _cycleTheme() {
    final modes = ['dark', 'light', 'system'];
    final idx = modes.indexOf(widget.themeMode);
    final newMode = modes[(idx + 1) % modes.length];
    widget.onThemeChanged?.call(newMode);
    _exportAppData();
  }

  // ─── Updates ─────────────────────────────────────────────────────────────────

  Future<void> _checkForUpdatesManual() async {
    _showToast('Checking for updates...');
    if (_updateService == null) {
      _showToast('Update service not available');
      return;
    }
    AppUpdateController.instance.configureService(_updateService!);
    final result = await AppUpdateController.instance.checkForUpdate(manual: true);
    if (!mounted || result == null) return;
    switch (result.result) {
      case UpdateCheckResult.available:
        final ver = result.info?.versionName ?? '';
        _showToast(
          ver.isNotEmpty
              ? 'Update v$ver ready — tap Update pill to install'
              : 'Update ready — tap Update pill to install',
        );
      case UpdateCheckResult.upToDate:
        _showToast('Already up to date');
      case UpdateCheckResult.error:
        _showToast('Update check failed: ${result.error}');
    }
  }

  // ─── Git Functions ──────────────────────────────────────────────────────────

  Future<void> _gitStatus() async {
    try {
      final git = await GitDir.fromExisting(_projectPath);
      final result = await git.runCommand(['status', '--porcelain']);
      setState(() => _gitOutput = result.stdout.toString());
    } catch (e) {
      setState(() => _gitOutput = 'Error: $e');
    }
  }

  Future<void> _gitLog() async {
    try {
      final git = await GitDir.fromExisting(_projectPath);
      final result = await git.runCommand(['log', '--oneline', '-10']);
      setState(() => _gitOutput = result.stdout.toString());
    } catch (e) {
      setState(() => _gitOutput = 'Error: $e');
    }
  }

  Future<void> _gitDiff() async {
    try {
      final git = await GitDir.fromExisting(_projectPath);
      final result = await git.runCommand(['diff']);
      setState(() => _gitOutput = result.stdout.toString());
    } catch (e) {
      setState(() => _gitOutput = 'Error: $e');
    }
  }

  Future<void> _gitCommit() async {
    try {
      final git = await GitDir.fromExisting(_projectPath);
      await git.runCommand(['add', '.']);
      await git.runCommand(['commit', '-m', 'Update from Makaw Mobile']);
      setState(() => _gitOutput = 'Committed');
    } catch (e) {
      setState(() => _gitOutput = 'Error: $e');
    }
  }

  Future<void> _refreshBranches() async {
    try {
      final git = await GitDir.fromExisting(_projectPath);
      final result = await git.runCommand(['branch']);
      final branches = result.stdout.toString().split('\n').where((b) => b.isNotEmpty).map((b) => b.trim().replaceAll('* ', '')).toList();
      final current = branches.firstWhere((b) => result.stdout.toString().contains('* $b'), orElse: () => '');
      setState(() {
        _branches = branches.cast<String>();
        _currentBranch = current;
      });
    } catch (e) {}
  }

  Future<void> _gitCheckout(String branch) async {
    try {
      final git = await GitDir.fromExisting(_projectPath);
      await git.runCommand(['checkout', branch]);
      _refreshBranches();
    } catch (e) {
      setState(() => _gitOutput = 'Error: $e');
    }
  }

  Future<void> _gitCreateBranch() async {
    final controller = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('New Branch'),
        content: TextField(controller: controller, autofocus: true, decoration: InputDecoration(hintText: 'Branch name')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text('Cancel')),
          ElevatedButton(onPressed: () => Navigator.pop(ctx, controller.text), child: Text('Create')),
        ],
      ),
    );
    if (name == null || name.isEmpty) return;
    try {
      final git = await GitDir.fromExisting(_projectPath);
      await git.runCommand(['branch', name]);
      setState(() => _gitOutput = 'Created branch $name');
      _refreshBranches();
    } catch (e) {
      setState(() => _gitOutput = 'Error: $e');
    }
  }

  Future<void> _gitStash() async {
    try {
      final git = await GitDir.fromExisting(_projectPath);
      await git.runCommand(['stash']);
      setState(() => _gitOutput = 'Stashed');
    } catch (e) {
      setState(() => _gitOutput = 'Error: $e');
    }
  }

  Future<void> _gitStashPop() async {
    try {
      final git = await GitDir.fromExisting(_projectPath);
      await git.runCommand(['stash', 'pop']);
      setState(() => _gitOutput = 'Stash popped');
    } catch (e) {
      setState(() => _gitOutput = 'Error: $e');
    }
  }

  Future<void> _gitPush() async {
    try {
      final git = await GitDir.fromExisting(_projectPath);
      await git.runCommand(['push']);
      setState(() => _gitOutput = 'Pushed');
    } catch (e) {
      setState(() => _gitOutput = 'Error: $e');
    }
  }

  Future<void> _gitPull() async {
    try {
      final git = await GitDir.fromExisting(_projectPath);
      await git.runCommand(['pull']);
      setState(() => _gitOutput = 'Pulled');
    } catch (e) {
      setState(() => _gitOutput = 'Error: $e');
    }
  }

  Future<void> _gitFetch() async {
    try {
      final git = await GitDir.fromExisting(_projectPath);
      await git.runCommand(['fetch']);
      setState(() => _gitOutput = 'Fetched');
    } catch (e) {
      setState(() => _gitOutput = 'Error: $e');
    }
  }

  Future<void> _gitAddRemote() async {
    final urlCtrl = TextEditingController();
    final nameCtrl = TextEditingController(text: 'origin');
    final url = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Add Remote'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: nameCtrl, decoration: InputDecoration(labelText: 'Name', hintText: 'origin')),
          TextField(controller: urlCtrl, decoration: InputDecoration(labelText: 'URL', hintText: 'https://...')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text('Cancel')),
          ElevatedButton(onPressed: () => Navigator.pop(ctx, urlCtrl.text), child: Text('Add')),
        ],
      ),
    );
    if (url == null || url.isEmpty) return;
    try {
      final git = await GitDir.fromExisting(_projectPath);
      await git.runCommand(['remote', 'add', nameCtrl.text, url]);
      setState(() => _gitOutput = 'Added remote ${nameCtrl.text}');
    } catch (e) {
      setState(() => _gitOutput = 'Error: $e');
    }
  }

  Future<void> _gitTag() async {
    final controller = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('New Tag'),
        content: TextField(controller: controller, autofocus: true, decoration: InputDecoration(hintText: 'v1.0.0')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text('Cancel')),
          ElevatedButton(onPressed: () => Navigator.pop(ctx, controller.text), child: Text('Create')),
        ],
      ),
    );
    if (name == null || name.isEmpty) return;
    try {
      final git = await GitDir.fromExisting(_projectPath);
      await git.runCommand(['tag', name]);
      setState(() => _gitOutput = 'Created tag $name');
    } catch (e) {
      setState(() => _gitOutput = 'Error: $e');
    }
  }

  Future<void> _gitReset() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Reset Hard?'),
        content: Text('This will discard all uncommitted changes.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text('Cancel')),
          ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: Text('Reset'), style: ElevatedButton.styleFrom(backgroundColor: Colors.red)),
        ],
      ),
    );
    if (confirm != true) return;
    try {
      final git = await GitDir.fromExisting(_projectPath);
      await git.runCommand(['reset', '--hard']);
      setState(() => _gitOutput = 'Reset hard');
    } catch (e) {
      setState(() => _gitOutput = 'Error: $e');
    }
  }

  Future<void> _gitMerge(String branch) async {
    try {
      final git = await GitDir.fromExisting(_projectPath);
      await git.runCommand(['merge', branch]);
      setState(() => _gitOutput = 'Merged $branch');
      _refreshBranches();
    } catch (e) {
      if (e.toString().contains('CONFLICT')) {
        final git = await GitDir.fromExisting(_projectPath);
        final status = await git.runCommand(['status', '--porcelain']);
        final conflicts = status.stdout.toString().split('\n').where((l) => l.startsWith('UU ')).map((l) => l.substring(3)).toList();
        setState(() {
          _conflictedFiles = conflicts;
          _gitOutput = 'Merge conflicts in: ${conflicts.join(', ')}';
        });
        _showConflictResolver(conflicts.first);
      } else {
        setState(() => _gitOutput = 'Error: $e');
      }
    }
  }

  Future<void> _showConflictResolver(String file) async {
    final filePath = p.join(_projectPath, file);
    final content = await File(filePath).readAsString();
    final parts = _parseConflictMarkers(content);
    if (parts.isEmpty) return;

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => Dialog(
        insetPadding: EdgeInsets.all(10),
        child: Container(
          height: MediaQuery.of(ctx).size.height * 0.9,
          child: Column(
            children: [
              AppBar(title: Text('Resolve: $file'), automaticallyImplyLeading: false, actions: [
                TextButton(onPressed: () => Navigator.pop(ctx), child: Text('Close', style: TextStyle(color: Colors.white)))
              ]),
              Expanded(
                child: Row(
                  children: [
                    Expanded(child: _buildConflictEditor('Ours', parts[0].ours, file, true)),
                    Expanded(child: _buildConflictEditor('Theirs', parts[0].theirs, file, false)),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildConflictEditor(String side, String content, String file, bool isOurs) {
    return Column(
      children: [
        Container(
          padding: EdgeInsets.all(8),
          color: kSurfaceElevated,
          child: Text(side, style: TextStyle(fontWeight: FontWeight.bold)),
        ),
        Expanded(
          child: InAppWebView(
            initialData: InAppWebViewInitialData(data: _monacoConflictHtml(content, isOurs ? 'javascript' : 'typescript')),
            onWebViewCreated: (c) async {
              await Future.delayed(Duration(milliseconds: 500));
            },
          ),
        ),
        ElevatedButton(
          style: ElevatedButton.styleFrom(backgroundColor: isOurs ? Colors.green : Colors.blue),
          onPressed: () async {
            await File(p.join(_projectPath, file)).writeAsString(content);
            final git = await GitDir.fromExisting(_projectPath);
            await git.runCommand(['add', file]);
            Navigator.pop(context);
            _checkRemainingConflicts();
          },
          child: Text('Accept $side'),
        ),
      ],
    );
  }

  List<ConflictPart> _parseConflictMarkers(String content) {
    final lines = content.split('\n');
    final parts = <ConflictPart>[];
    ConflictPart? current;
    for (int i = 0; i < lines.length; i++) {
      if (lines[i].startsWith('<<<<<<<')) {
        current = ConflictPart();
      } else if (lines[i].startsWith('=======')) {
        current?.inTheirs = true;
      } else if (lines[i].startsWith('>>>>>>>')) {
        if (current != null) parts.add(current);
        current = null;
      } else if (current != null) {
        if (current.inTheirs) current.theirs += lines[i] + '\n';
        else current.ours += lines[i] + '\n';
      }
    }
    return parts;
  }

  Future<void> _checkRemainingConflicts() async {
    final git = await GitDir.fromExisting(_projectPath);
    final status = await git.runCommand(['status', '--porcelain']);
    final remaining = status.stdout.toString().split('\n').where((l) => l.startsWith('UU ')).toList();
    if (remaining.isEmpty) {
      setState(() => _gitOutput = 'All conflicts resolved. Commit to complete merge.');
    }
  }

  // ─── Cloud Sync: Google Drive ──────────────────────────────────────────────

  Future<void> _backupToDrive() async {
    try {
      final account = await _googleSignIn.signIn();
      if (account == null) return;
      final authClient = await _googleSignIn.authenticatedClient();
      if (authClient == null) return;
      final driveApi = drive.DriveApi(authClient);

      final dbFile = File(p.join((await getApplicationDocumentsDirectory()).path, 'makaw.db'));
      final media = drive.Media(dbFile.openRead(), dbFile.lengthSync());
      final driveFile = drive.File()..name = 'makaw.db';

      await driveApi.files.create(driveFile, uploadMedia: media);
      _showToast('Backed up to Google Drive');
    } catch (e) {
      setState(() => _gitOutput = 'Drive error: $e');
    }
  }

  Future<void> _restoreFromDrive() async {
    try {
      final account = await _googleSignIn.signIn();
      if (account == null) return;
      final authClient = await _googleSignIn.authenticatedClient();
      if (authClient == null) return;
      final driveApi = drive.DriveApi(authClient);

      final files = await driveApi.files.list(q: "name='makaw.db'");
      if (files.files?.isEmpty ?? true) {
        _showToast('No backup found');
        return;
      }

      final fileId = files.files!.first.id!;
      final media = await driveApi.files.get(fileId, downloadOptions: drive.DownloadOptions.fullMedia) as drive.Media;
      final dbPath = p.join((await getApplicationDocumentsDirectory()).path, 'makaw.db');
      final outFile = File(dbPath);
      final sink = outFile.openWrite();
      await media.stream.pipe(sink);
      await sink.close();

      await _initDb();
      _showToast('Restored from Google Drive');
    } catch (e) {
      setState(() => _gitOutput = 'Restore error: $e');
    }
  }

  // ─── Helpers ────────────────────────────────────────────────────────────────

  String _cachedDownloadDir = '';
  String _downloadLocation = '';
  String _defaultDownloadDir() => _downloadLocation.isNotEmpty ? _downloadLocation : _cachedDownloadDir;

  /// Returns the default public download directory on the device.
  /// Android: /storage/emulated/0/Download (default system download folder)
  /// Desktop: ~/Downloads
  Future<String> _getPublicDownloadPath() async {
    if (Platform.isAndroid) {
      for (final base in ['/storage/emulated/0/Download', '/sdcard/Download', '/storage/emulated/0/Downloads']) {
        final dir = Directory(base);
        try {
          if (await dir.exists()) return dir.path;
          await dir.create(recursive: true);
          if (await dir.exists()) return dir.path;
        } catch (_) {}
      }
      return '/storage/emulated/0/Download';
    }
    if (!kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS)) {
      final base = PlatformPaths.defaultDownloadsHint();
      if (base.isNotEmpty) {
        final d = Directory(base);
        try {
          if (await d.exists()) return d.path;
          await d.create(recursive: true);
          if (await d.exists()) return d.path;
        } catch (_) {}
      }
    }
    final dir = await getApplicationDocumentsDirectory();
    return dir.path;
  }

  /// App data storage directory (for makaw_data.json backups).
  Future<String> _getAppDataStoragePath() async {
    try {
      final ext = await getExternalStorageDirectory();
      if (ext != null) {
        final dir = Directory(p.join(ext.path, 'Data'));
        await dir.create(recursive: true);
        return dir.path;
      }
    } catch (_) {}
    final dir = await getApplicationDocumentsDirectory();
    return dir.path;
  }

  Future<void> _initDownloadDir() async {
    final prefs = await SharedPreferences.getInstance();
    _downloadLocation = prefs.getString('download_location') ?? '';
    // If the saved location was the old scrapped "MakawDownloads" or "Download/Makaw" folder, scrap it!
    if (_downloadLocation.contains('MakawDownloads') ||
        _downloadLocation.endsWith('Download/Makaw') ||
        _downloadLocation.endsWith(r'Download\Makaw')) {
      _downloadLocation = '';
      await prefs.remove('download_location');
    }

    if (_downloadLocation.isNotEmpty && await Directory(_downloadLocation).exists()) {
      _cachedDownloadDir = _downloadLocation;
    } else {
      _cachedDownloadDir = await _getPublicDownloadPath();
      final d = Directory(_cachedDownloadDir);
      if (!await d.exists()) {
        try {
          await d.create(recursive: true);
        } catch (_) {}
      }
    }

    // Auto-migrate any files from old scrapped folders into the default Download folder!
    _migrateScrappedDownloads(_cachedDownloadDir);

    await _importAppData();
  }

  void _migrateScrappedDownloads(String targetDir) {
    if (!Platform.isAndroid) return;
    try {
      final oldDirs = [
        '/storage/emulated/0/Download/Makaw/MakawDownloads',
        '/storage/emulated/0/Download/Makaw',
        '/sdcard/Download/Makaw/MakawDownloads',
        '/sdcard/Download/Makaw',
      ];
      final target = Directory(targetDir);
      if (!target.existsSync()) return;

      for (final oldPath in oldDirs) {
        final oldDir = Directory(oldPath);
        if (oldDir.existsSync()) {
          for (final entity in oldDir.listSync()) {
            if (entity is File) {
              final newPath = p.join(targetDir, p.basename(entity.path));
              if (!File(newPath).existsSync()) {
                entity.renameSync(newPath);
              }
            }
          }
          try {
            oldDir.deleteSync(recursive: true);
          } catch (_) {}
        }
      }
    } catch (_) {}
  }

  /// Export all user data to JSON file.
  Future<void> _exportAppData() async {
    try {
      final dataDir = await _getAppDataStoragePath();
      final file = File(p.join(dataDir, 'makaw_data.json'));
      final data = {
        'shortcuts': _shortcuts.map((s) => [s.$1, s.$2]).toList(),
        'history': _browserHistory,
        'themeMode': widget.themeModeListenable?.value ?? widget.themeMode,
        'downloadLocation': _downloadLocation,
        'exportedAt': DateTime.now().toIso8601String(),
      };
      await file.writeAsString(jsonEncode(data));
    } catch (_) {}
  }

  /// Import all user data from JSON file.
  Future<void> _importAppData() async {
    try {
      final dataDir = await _getAppDataStoragePath();
      final file = File(p.join(dataDir, 'makaw_data.json'));
      if (!await file.exists()) return;
      final raw = await file.readAsString();
      if (raw.isEmpty) return;
      final data = jsonDecode(raw) as Map<String, dynamic>;
      if (data['shortcuts'] is List && (_shortcuts.isEmpty || !_shortcutsLoaded)) {
        _shortcuts = (data['shortcuts'] as List).map((e) {
          final arr = e as List;
          return (arr[0] as String, arr[1] as String);
        }).toList();
        _shortcutsLoaded = true;
      }
      // History is loaded from SQLite DB; do not revive cleared history from JSON
      if (data['themeMode'] is String) {
        final prefs = await SharedPreferences.getInstance();
        final existing = prefs.getString('app_theme_mode');
        if (existing == null || existing.isEmpty) {
          widget.onThemeChanged?.call(data['themeMode'] as String);
        }
      }
    } catch (_) {}
  }

  Future<void> _reloadCurrentPage() async {
    final c = _activeWebview;
    if (c == null) return;
    c.reload();
  }

  void _showFindInPage() {
    showDialog(
      context: context,
      builder: (ctx) {
        final c = MakawColors.of(ctx);
        return AlertDialog(
          backgroundColor: c.popupBg,
          title: Text('Find in Page', style: TextStyle(color: c.textPrimary)),
          content: TextField(
            controller: _findController,
            style: TextStyle(color: c.textPrimary),
            decoration: InputDecoration(
              hintText: 'Search...',
              hintStyle: TextStyle(color: c.textMuted),
              filled: true,
              fillColor: c.surfaceAlt,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide.none),
            ),
            onSubmitted: (q) {
              if (q.isNotEmpty) {
                _activeWebview?.findAllAsync(find: q);
              }
              Navigator.of(ctx).pop();
            },
          ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(), child: Text('Cancel', style: TextStyle(color: Theme.of(ctx).colorScheme.onSurface.withOpacity(0.6)))),
        ],
        );
      },
    );
  }

  void _applyDesktopSite(bool enable) {
    final c = _activeWebview;
    if (c == null) return;
    final tab = _activeBrowserTab;
    c.setSettings(settings: InAppWebViewSettings(
      userAgent: enable ? _desktopUA : _stealthUA,
      javaScriptEnabled: true,
      javaScriptCanOpenWindowsAutomatically: true,
      supportMultipleWindows: true,
      transparentBackground: false,
      mediaPlaybackRequiresUserGesture: false,
      allowsInlineMediaPlayback: true,
      allowsPictureInPictureMediaPlayback: true,
      geolocationEnabled: false,
      supportZoom: true,
      cacheEnabled: !tab.incognito,
      thirdPartyCookiesEnabled: !tab.incognito,
      domStorageEnabled: !tab.incognito,
      databaseEnabled: !tab.incognito,
      allowFileAccess: !tab.incognito,
      preferredContentMode: enable
          ? UserPreferredContentMode.DESKTOP
          : UserPreferredContentMode.MOBILE,
      hardwareAcceleration: true,
      useHybridComposition: true,
      incognito: tab.incognito,
      useOnDownloadStart: true,
    ));
    c.reload();
  }

  void _showRecentTabs() {
    if (_recentTabs.isEmpty) {
      _showToast('No recent tabs');
      return;
    }
    showModalBottomSheet(
      context: context,
      backgroundColor: Theme.of(context).cardColor,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(16))),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              margin: EdgeInsets.only(top: 8),
              width: 32, height: 4,
              decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(2)),
            ),
            Padding(
              padding: EdgeInsets.all(16),
              child: Text('Recent Tabs', style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w600)),
            ),
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.5),
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: _recentTabs.length,
                itemBuilder: (_, i) {
                  final tab = _recentTabs[i];
                  return ListTile(
                    leading: Icon(Icons.history, color: Colors.white54, size: 20),
                    title: Text(tab['title'] ?? tab['url']!, style: TextStyle(color: Colors.white, fontSize: 14), maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: Text(tab['url']!, style: TextStyle(color: Colors.white54, fontSize: 12), maxLines: 1, overflow: TextOverflow.ellipsis),
                    onTap: () {
                      Navigator.pop(ctx);
                      _createBrowserTab(url: tab['url']);
                    },
                    trailing: IconButton(
                      icon: Icon(Icons.close, color: Colors.white38, size: 16),
                      onPressed: () => setState(() => _recentTabs.removeAt(i)),
                    ),
                  );
                },
              ),
            ),
            SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  void _showReadingMode() async {
    final url = _activeTab.url;
    if (url.isEmpty || url == 'about:blank') {
      _showToast('No page to read');
      return;
    }
    final c = _activeWebview;
    if (c == null) return;
    _showToast('Extracting content...');
    try {
      final result = await c.evaluateJavascript(source: r'''
        (function() {
          var content = '';
          var title = document.title || '';
          var article = document.querySelector('article, [role="article"], .post-content, .article-content, .entry-content, main, .content');
          if (article) {
            content = article.innerHTML;
          } else {
            var paragraphs = document.querySelectorAll('p, h1, h2, h3, h4, h5, h6, li, blockquote, pre');
            var texts = [];
            paragraphs.forEach(function(p) {
              var text = p.innerText.trim();
              if (text.length > 20) texts.push('<p>' + text + '</p>');
            });
            content = texts.join('\n');
          }
          if (!content || content.length < 50) {
            content = '<p>' + (document.body ? document.body.innerText : '').substring(0, 10000) + '</p>';
          }
          return JSON.stringify({title: title, content: content});
        })();
      ''');
      if (result != null) {
        final data = jsonDecode(result.toString());
        final title = data['title'] ?? 'Reading Mode';
        final htmlBody = data['content'] ?? '';
        final html = '''<!DOCTYPE html>
<html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<style>
body{background:#0F172A;color:#E2E8F0;font-family:-apple-system,BlinkMacSystemFont,sans-serif;font-size:18px;line-height:1.8;padding:24px;max-width:800px;margin:0 auto}
h1,h2,h3{color:#F8FAFC;margin:1em 0 0.5em}p{margin:0.6em 0}a{color:#38BDF8}img{max-width:100%;border-radius:8px}
blockquote{border-left:3px solid #38BDF8;padding:8px 16px;margin:12px 0;background:rgba(56,189,248,0.05)}
pre{background:#1E293B;padding:12px;border-radius:8px;overflow-x:auto}
</style></head><body><h1 style="font-size:1.5em">$title</h1>$htmlBody</body></html>''';
        final tempDir = await getTemporaryDirectory();
        final tempFile = File('${tempDir.path}/reading_mode.html');
        await tempFile.writeAsString(html);
        if (mounted) {
          Navigator.push(context, MaterialPageRoute(
            builder: (_) => HtmlViewerPage(filePath: tempFile.path, title: 'Reading Mode'),
          ));
        }
      }
    } catch (e) {
      _showToast('Failed to extract content');
    }
  }

  void _addToHomeScreen() async {
    final url = _activeTab.url;
    final title = _activeTab.title.isNotEmpty ? _activeTab.title : url;
    if (url.isEmpty || url == 'about:blank') {
      _showToast('No page to add');
      return;
    }
    Share.share('$title\n$url', subject: title);
  }

  void _showToast(String msg) {
    if (!mounted) return;
    final lower = msg.toLowerCase();
    if (lower.contains('fail') || lower.contains('error') || lower.contains('unable')) {
      MakawToast.error(context, msg);
    } else if (lower.contains('copied') || lower.contains('saved') || lower.contains('added') || lower.contains('success')) {
      MakawToast.success(context, msg);
    } else {
      MakawToast.info(context, msg);
    }
  }

  @override
  void dispose() {
    if (instance == this) instance = null;
    _appRouteObserver.onRouteChange = null;
    _saveSessionDebounce?.cancel();
    _snapshotCaptureTimer?.cancel();
    for (final t in _autoReloadTimers.values) {
      t.cancel();
    }
    _autoReloadTimers.clear();
    _saveSession();
    WidgetsBinding.instance.removeObserver(this);
    _urlFocusNode.removeListener(_onUrlFocusChanged);
    _musicService.removeListener(_onMusicChanged);
    HistoryService.historyVersion.removeListener(_onHistoryVersionChanged);
    _downloadManager?.dispose();
    _updateService?.cleanOldApks(
      keepPath: AppUpdateController.instance.downloadedApkPath,
    );
    _urlController.dispose();
    _searchController.dispose();
    _tabNavigation.clear();
    _tabSnapshots.clear();
    super.dispose();
  }

  String _monacoConflictHtml(String content, String lang) {
    final esc = content.replaceAll('`', '\\`');
    return '''
      <!DOCTYPE html><html><head><meta charset="utf-8">
      <script src="https://cdnjs.cloudflare.com/ajax/libs/monaco-editor/0.45.0/min/vs/loader.min.js"></script>
      <style>html,body,#container{width:100%;height:100%;margin:0;padding:0;overflow:hidden;}</style>
      </head><body><div id="container"></div>
      <script>
        require.config({ paths: { 'vs': 'https://cdnjs.cloudflare.com/ajax/libs/monaco-editor/0.45.0/min/vs' }});
        require(['vs/editor/editor.main'], function () {
          window.editor = monaco.editor.create(document.getElementById('container'), {
            value: `$esc`,
            language: '$lang',
            theme: 'vs-dark',
            readOnly: true,
            minimap: {enabled: false}
          });
        });
      </script></body></html>
    ''';
  }

  // ─── Downloads Tab ──────────────────────────────────────────────────────────

  // ─── Player Tab ─────────────────────────────────────────────────────────────

  // ─── Folder Video Player ────────────────────────────────────────────────────

  // ─── Music Player Tab ──────────────────────────────────────────────────────

  // ─── Build ──────────────────────────────────────────────────────────────────

  void _updateGlobalPlayerState() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      GlobalPlayerState.instance.update(
        isHome: _isMakawHome,
        inFullPlayer: _currentView == 'music' ||
            _currentView == 'player' ||
            _currentView == 'media' ||
            _hasActiveMediaTool,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    _updateGlobalPlayerState();
    if (!_ready) {
      return Scaffold(
        backgroundColor: Theme.of(context).scaffoldBackgroundColor,
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Image.asset('assets/makaw_logo_64.png', width: 64, height: 64, fit: BoxFit.contain),
              SizedBox(height: 20),
              CircularProgressIndicator(color: kAccentTeal),
            ],
          ),
        ),
      );
    }
    // Width adapts panes within a page; it must not select the host shell.
    final scaffold = _usesDesktopBrowser ? _buildDesktopScaffold() : _buildMobileScaffold();
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyT, control: true): () => _createBrowserTab(),
        const SingleActivator(LogicalKeyboardKey.keyT, meta: true): () => _createBrowserTab(),
        const SingleActivator(LogicalKeyboardKey.keyW, control: true): () => _closeBrowserTab(_activeBrowserTabId),
        const SingleActivator(LogicalKeyboardKey.keyW, meta: true): () => _closeBrowserTab(_activeBrowserTabId),
        const SingleActivator(LogicalKeyboardKey.keyP, control: true): () => _focusUrlBar(),
        const SingleActivator(LogicalKeyboardKey.keyP, meta: true): () => _focusUrlBar(),
        const SingleActivator(LogicalKeyboardKey.keyL, control: true): () => _focusUrlBar(),
        const SingleActivator(LogicalKeyboardKey.keyL, meta: true): () => _focusUrlBar(),
        const SingleActivator(LogicalKeyboardKey.keyH, control: true): () => _switchToView('history'),
        const SingleActivator(LogicalKeyboardKey.keyH, meta: true): () => _switchToView('history'),
        const SingleActivator(LogicalKeyboardKey.keyJ, control: true): () => _switchToView('downloads'),
        const SingleActivator(LogicalKeyboardKey.keyJ, meta: true): () => _switchToView('downloads'),
        const SingleActivator(LogicalKeyboardKey.backquote, control: true): () => _switchToView('studio'),
        const SingleActivator(LogicalKeyboardKey.backquote, meta: true): () => _switchToView('studio'),
        const SingleActivator(LogicalKeyboardKey.keyM, control: true, shift: true): () => _switchToView('media'),
        const SingleActivator(LogicalKeyboardKey.keyM, meta: true, shift: true): () => _switchToView('media'),
        const SingleActivator(LogicalKeyboardKey.keyD, control: true, shift: true): () => _switchToView('files'),
        const SingleActivator(LogicalKeyboardKey.keyD, meta: true, shift: true): () => _switchToView('files'),
      },
      child: Focus(
        autofocus: true,
        child: scaffold,
      ),
    );
  }

  Future<void> _handleRootBackPress(bool didPop, Object? _) async {
    if (didPop) return;
    if (Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
      return;
    }
    if (_isMakawHome) {
      _moveTaskToBack();
      return;
    }
    if (_currentView == 'browser') {
      // Live browsing surface (typeView suggestion overlay).
      if (_viewMode == ViewMode.typeView) {
        _urlFocusNode.unfocus();
        _suggestDebounce?.cancel();
        if (_browserTabs.isEmpty) {
          _goToMakawHome();
          return;
        }
        final tab = _activeBrowserTab;
        _ignoreUrlChanges = true;
        if (!_showHomeScreen) {
          _urlController.text = tab.url.isEmpty ? '' : tab.url;
        }
        _ignoreUrlChanges = false;
        setState(() {
          _browserSubView = _typeViewFromHome ? BrowserSubView.newTab : BrowserSubView.browsing;
          _viewMode = _typeViewFromHome ? ViewMode.home : (_isBrowserNewTab ? ViewMode.newTab : ViewMode.browsing);
          _searchSuggestions = [];
        });
        return;
      }
      final c = _activeWebview;
      if (c != null && !_isBrowserNewTab && _activeTab.url.isNotEmpty && _activeTab.url != 'about:blank') {
        final canGoBack = await c.canGoBack();
        if (canGoBack) {
          c.goBack();
          return;
        }
      }
      // No back history: back returns directly to Makaw Home.
      _goToMakawHome();
      return;
    }
    _goToMakawHome();
  }

  Widget _buildMobileScaffold() {
    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      body: Stack(
        children: [
          PopScope(
            canPop: false,
            onPopInvokedWithResult: _handleRootBackPress,
            child: SafeArea(
              bottom: !_isRootHomeSurface,
              child: _currentView == 'browser' ? _buildBrowserContent() : SizedBox.shrink(),
            ),
          ),
        ],
      ),
    );
  }

  // ─── Desktop Scaffold ───────────────────────────────────────────────────────
  Widget _buildDesktopScaffold() {
    // Desktop always uses the Root Portal (collapsible main menu) which routes
    // to ecosystem hubs. The browser/content area is hosted inside it.
    return _buildDesktopRootPortal();
  }

  Widget _buildDesktopRootPortal() {
    final activeChild = _currentView == 'browser'
        ? _buildBrowserContent()
        : (_buildFeaturePage(_currentView) ?? _buildBrowserContent());
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: _handleRootBackPress,
      child: Scaffold(
        backgroundColor: const Color(0xFF0F172A),
        body: Stack(
          children: [
            DesktopPortalShell(
              onOpenEcosystem: _openEcosystem,
              onGoHome: _goToMakawHome,
              child: SafeArea(
                child: activeChild,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Opens a workspace or tool, with fallbacks for the legacy shell.
  void _openEcosystem(String ecosystemId) {
    if (_usesDesktopBrowser) {
      if (ecosystemId == 'browser') {
        setState(() => _currentView = 'browser');
        return;
      }
      if (ecosystemId == 'media') {
        setState(() => _currentView = 'media');
        return;
      }
      if (ecosystemId == 'code_studio' || ecosystemId == 'studio') {
        setState(() => _currentView = 'studio');
        return;
      }
      if (ecosystemId == 'documents') {
        setState(() => _currentView = 'documents');
        return;
      }
      if (ecosystemId == 'files') {
        setState(() => _currentView = 'files');
        return;
      }
      if (ecosystemId == 'terminal') {
        setState(() => _currentView = 'terminal');
        return;
      }
      if (ecosystemId == 'settings') {
        setState(() => _currentView = 'settings');
        return;
      }
      if (ecosystemId == 'cloud') {
        setState(() => _currentView = 'cloud');
        return;
      }
    }
    if (ecosystemId == 'browser') {
      _openBrowserTab();
      return;
    }
    if (ecosystemId == 'media') {
      _switchToView('media');
      return;
    }
    if (ecosystemId == 'code_studio' || ecosystemId == 'studio') {
      _switchToView('studio');
      return;
    }
    if (ecosystemId == 'documents') {
      _switchToView('documents');
      return;
    }
    if (ecosystemId == 'files') {
      _switchToView('files');
      return;
    }
    if (ecosystemId == 'terminal') {
      _switchToView('terminal');
      return;
    }
    if (ecosystemId == 'settings') {
      _switchToView('settings');
      return;
    }
    if (ecosystemId == 'cloud') {
      _switchToView('cloud');
      return;
    }
  }

  /// Debounces navigator mutations to a single safe execution per frame turn
  /// and queues them so a tap landing mid-transition (when the Navigator is
  /// _debugLocked) cannot throw and freeze the app. Only the most recent
  /// pending action runs.
  void _scheduleNavigation(VoidCallback action) {
    if (!mounted) return;
    _navQueue.add(action);
    _drainNavQueue();
  }

  /// Drains queued navigations one per frame. Each callback runs in a
  /// post-frame callback so it can never trip the Navigator's '!_debugLocked'
  /// assertion; queuing (rather than a single pending slot) means rapid taps
  /// are never silently dropped.
  void _drainNavQueue() {
    if (_drainingNav || !mounted) return;
    _drainingNav = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _drainingNav = false;
      if (!mounted) return;
      if (_navQueue.isEmpty) return;
      final next = _navQueue.removeAt(0);
      next();
      if (_navQueue.isNotEmpty) _drainNavQueue();
    });
  }

  /// Hosts pushed tool pages within a [Material] so inked taps render
  /// correctly. The Main Menu rail (DesktopPortalShell) is intentionally NOT
  /// wrapped here: per the model, tool pages have no rail.
  ///
  /// On desktop a floating bottom-right Makaw logo gives one-tap navigation
  /// back to the Makaw Home / Root Portal.
  Widget _wrapDesktopShell(Widget child) {
    final shelled = Material(
      color: const Color(0xFF0F172A),
      child: child,
    );
    if (_usesDesktopBrowser) {
      return Stack(
        children: [
          Positioned.fill(child: shelled),
          Positioned(
            right: 18,
            bottom: 18,
            // InkWell (for the float button's ripple) requires a Material
            // ancestor; the page's Material is a Stack sibling, so provide one.
            child: Material(
              color: Colors.transparent,
              child: _buildMakawHomeFloatButton(),
            ),
          ),
        ],
      );
    }
    return shelled;
  }

  /// Floating Makaw logo that always returns to the Makaw Home / Root Portal.
  Widget _buildMakawHomeFloatButton() {
    return Tooltip(
      message: MakawBrand.homeLabel,
      child: InkWell(
        borderRadius: BorderRadius.circular(28),
        onTap: _goToMakawHome,
        child: Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: const Color(0xFF0B1120),
            border: Border.all(color: Colors.white.withOpacity(0.12)),
            boxShadow: [
              BoxShadow(color: Colors.black.withOpacity(0.4), blurRadius: 12, offset: const Offset(0, 4)),
            ],
          ),
          padding: const EdgeInsets.all(7),
          child: ClipOval(
            child: Image.asset(
              'assets/makaw_logo_28.png',
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) =>
                  const Icon(Icons.home_rounded, color: Colors.white, size: 20),
            ),
          ),
        ),
      ),
    );
  }

  /// Builds the adaptive Code Studio IDE workspace for the current project.
  ///
  /// Opens a new [MakawIdeWorkspace] for the project rooted at [_projectPath].
  Widget _buildStudioWorkspace() {
    final root = Directory(_projectPath);
    return MakawIdeWorkspace(project: StudioProject(root));
  }

  /// Pushes the Code Studio workspace for [root]. On desktop this is the
  /// full VS Code-style [MakawDesktopIdeScreen]; elsewhere it falls back to
  /// the adaptive [MakawIdeWorkspace]. Both return to the Code Studio hub.
  void _openStudioWorkspace(Directory root) {
    final destination = (PlatformPaths.isDesktop && Responsive.isDesktop(context))
        ? MakawDesktopIdeScreen(
            project: StudioProject(root),
            onBackToStudioHub: () {
              final nav = Navigator.of(context);
              if (nav.canPop()) nav.pop();
            },
          )
        : MakawIdeWorkspace(project: StudioProject(root));
    if (!mounted) return;
    _scheduleNavigation(() {
      if (!mounted) return;
      Navigator.of(context).push(PageRouteBuilder(
        pageBuilder: (_, __, ___) => _wrapDesktopShell(destination),
        transitionDuration: const Duration(milliseconds: 200),
        reverseTransitionDuration: const Duration(milliseconds: 150),
        transitionsBuilder: (_, anim, __, child) => FadeTransition(opacity: anim, child: child),
      ));
    });
  }

  /// Deferred one-step pop: taps that land while a route transition is in
  /// flight otherwise throw '!_debugLocked' in the Navigator, freezing the app.
  void _popStep() {
    if (!mounted) return;
    _scheduleNavigation(() {
      if (!mounted) return;
      Navigator.of(context).pop();
    });
  }

  void _stopAndClosePlayer() {
    _musicService.clearQueue();
    _videoService.stopActiveVideo();
    if (mounted) {
      setState(() {
        _miniPlayerDismissed = true;
      });
    }
  }









  /// Home Player Widget: settles cleanly into the Makaw Home page below the
  /// current tiles, never floating and never blocking the footer.
  Widget? _buildHomePlayerWidget() {
    if (_musicService.currentSong != null && !_miniPlayerDismissed) {
      return _buildHomeMusicPlayerCard();
    }
    final activeVideo = _videoService.activeVideoPath;
    final lastVideo = _videoService.lastInProgress;
    final videoPath = activeVideo ?? lastVideo;
    if (videoPath != null &&
        videoPath.isNotEmpty &&
        (_videoService.isVideoPlaying ||
            _homeClearState.isContinueAllowed(
              'video_tile_$videoPath',
              _videoService.resumeUpdatedAt(videoPath),
            )) &&
        File(videoPath).existsSync()) {
      return _buildHomeVideoPlayerCard(videoPath);
    }
    return null;
  }

  Widget _buildHomeMusicPlayerCard() {
    final c = MakawColors.of(context);
    return AnimatedBuilder(
      animation: _musicService,
      builder: (_, __) {
        final song = _musicService.currentSong;
        if (song == null) return const SizedBox.shrink();
        final durMs = _musicService.duration.inMilliseconds;
        final posMs = _musicService.position.inMilliseconds;
        final sliderMax = durMs > 0 ? durMs.toDouble() : 1.0;
        final sliderVal = posMs.toDouble().clamp(0.0, sliderMax);
        final isFav = _musicService.isFavorite(song.id);
        final cardColors = c.isDark
            ? const [Color(0xFF172236), Color(0xFF1E293B)]
            : const [Color(0xFFFFFFFF), Color(0xFFF8FAFC)];

        return Container(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: cardColors,
            ),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: _musicService.isPlaying
                  ? c.accentTeal.withValues(alpha: 0.45)
                  : c.border,
            ),
            boxShadow: [
              BoxShadow(
                color: c.isDark ? const Color(0x3D000000) : const Color(0x140F172A),
                blurRadius: 14,
                offset: const Offset(0, 5),
              ),
            ],
          ),
          padding: const EdgeInsets.fromLTRB(14, 14, 14, 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Material(
                    color: Colors.transparent,
                    child: InkWell(
                      onTap: () {
                        _musicService.setShowNowPlaying(true);
                        _switchToView('music');
                      },
                      borderRadius: BorderRadius.circular(14),
                      child: MediaArtworkWidget(
                        filePath: song.filePath,
                        artworkUrl: song.artworkUrl,
                        isVideo: false,
                        width: 64,
                        height: 64,
                        borderRadius: BorderRadius.circular(14),
                        fit: BoxFit.cover,
                        fallbackColor: c.surfaceHigh,
                        iconColor: c.accentTeal,
                      ),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Material(
                      color: Colors.transparent,
                      child: InkWell(
                        onTap: () {
                          _musicService.setShowNowPlaying(true);
                          _switchToView('music');
                        },
                        borderRadius: BorderRadius.circular(8),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              song.displayTitle,
                              style: TextStyle(
                                color: c.textPrimary,
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                                height: 1.22,
                              ),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            const SizedBox(height: 4),
                            Text(
                              '${song.displayArtist}${song.sourceLabel.isNotEmpty ? ' · ${song.sourceLabel}' : (song.displayAlbum.isNotEmpty && song.displayAlbum != "Unknown Album" ? ' · ${song.displayAlbum}' : '')}',
                              style: TextStyle(
                                color: c.textMuted,
                                fontSize: 12.5,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            if (_musicService.playContext != null) ...[
                              const SizedBox(height: 3),
                              Row(
                                children: [
                                  Icon(
                                    _musicService.playContext!.isDiscover
                                        ? Icons.explore_rounded
                                        : Icons.queue_music_rounded,
                                    size: 12,
                                    color: c.accentTeal,
                                  ),
                                  const SizedBox(width: 4),
                                  Expanded(
                                    child: Text(
                                      'Playing from ${_musicService.playContext!.label}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: c.accentTeal,
                                        fontSize: 11,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                            const SizedBox(height: 6),
                            Row(
                              children: [
                                if (song.formatBadge.isNotEmpty ||
                                    song.sourceBadge.isNotEmpty) ...[
                                  Container(
                                    constraints: const BoxConstraints(maxWidth: 108),
                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: c.accentTeal.withValues(alpha: 0.14),
                                      borderRadius: BorderRadius.circular(5),
                                      border: Border.all(color: c.accentTeal.withValues(alpha: 0.35)),
                                    ),
                                    child: Text(
                                      song.formatBadge.isNotEmpty
                                          ? song.formatBadge
                                          : song.sourceBadge,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: c.accentTeal,
                                        fontSize: 9.5,
                                        fontWeight: FontWeight.w800,
                                        letterSpacing: 0.4,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                ],
                                MusicVisualizerBars(
                                  isPlaying: _musicService.isPlaying,
                                  color: c.accentTeal,
                                  height: 12,
                                  barWidth: 2.5,
                                  spacing: 2,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    '${_homeClock(posMs)} / ${_homeClock(durMs)}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: c.textSubtle,
                                      fontSize: 11,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        icon: Icon(Icons.close_rounded, color: c.textSubtle, size: 18),
                        constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                        padding: EdgeInsets.zero,
                        tooltip: 'Stop & close',
                        onPressed: () {
                          setState(() {
                            _musicService.clearQueue();
                            _miniPlayerDismissed = true;
                          });
                        },
                      ),
                      const SizedBox(height: 4),
                      IconButton(
                        icon: Icon(Icons.open_in_full_rounded, color: c.textMuted, size: 16),
                        constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                        padding: EdgeInsets.zero,
                        tooltip: 'Open Now Playing',
                        onPressed: () {
                          _musicService.setShowNowPlaying(true);
                          _switchToView('music');
                        },
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 4),
              SliderTheme(
                data: SliderThemeData(
                  trackHeight: 3,
                  thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5),
                  overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
                  activeTrackColor: c.accentTeal,
                  inactiveTrackColor: c.surfaceHigh,
                  thumbColor: c.accentTeal,
                ),
                child: Slider(
                  value: sliderVal,
                  max: sliderMax,
                  onChanged: durMs > 0
                      ? (v) => _musicService.seek(Duration(milliseconds: v.round()))
                      : null,
                ),
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  IconButton(
                    icon: Icon(
                      isFav ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                      color: isFav ? const Color(0xFFF472B6) : c.textMuted,
                      size: 20,
                    ),
                    tooltip: 'Favourite',
                    onPressed: () => _musicService.toggleFavorite(song.id),
                  ),
                  IconButton(
                    icon: Icon(Icons.skip_previous_rounded, color: c.textSecondary, size: 26),
                    tooltip: 'Previous',
                    onPressed: () => _musicService.previousSong(),
                  ),
                  IconButton(
                    icon: Icon(
                      _musicService.isPlaying
                          ? Icons.pause_circle_filled_rounded
                          : Icons.play_circle_filled_rounded,
                      color: c.accentTeal,
                      size: 40,
                    ),
                    tooltip: _musicService.isPlaying ? 'Pause' : 'Play',
                    onPressed: () => _musicService.togglePlayPause(),
                  ),
                  IconButton(
                    icon: Icon(Icons.skip_next_rounded, color: c.textSecondary, size: 26),
                    tooltip: 'Next',
                    onPressed: () => _musicService.nextSong(),
                  ),
                  IconButton(
                    icon: Icon(Icons.queue_music_rounded, color: c.textMuted, size: 21),
                    tooltip: 'Queue',
                    onPressed: _showMiniPlayerQueue,
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildHomeVideoPlayerCard(String videoPath) {
    final c = MakawColors.of(context);
    return AnimatedBuilder(
      animation: _videoService,
      builder: (_, __) {
        final title = p.basename(videoPath);
        final pos = _videoService.activeVideoPath == videoPath && _videoService.activePositionMs > 0
            ? _videoService.activePositionMs
            : _videoService.resumePosition(videoPath);
        final dur = _videoService.activeVideoPath == videoPath && _videoService.activeDurationMs > 0
            ? _videoService.activeDurationMs
            : _videoService.videoDuration(videoPath);
        final progress = dur > 0 ? (pos / dur).clamp(0.0, 1.0) : _videoService.resumeProgress(videoPath);
        final isPlaying = _videoService.isVideoPlaying && _videoService.activeVideoPath == videoPath;
        final cardColors = c.isDark
            ? const [Color(0xFF192038), Color(0xFF1E293B)]
            : const [Color(0xFFFFFFFF), Color(0xFFF8FAFC)];

        void openSafe() {
          if (!File(videoPath).existsSync()) {
            setState(() {
              _videoService.clearResume(videoPath);
              if (_videoService.activeVideoPath == videoPath) {
                _videoService.stopActiveVideo();
              }
              _dismissedHomeItems.add('video_tile_$videoPath');
            });
            _persistDismissedHomeItems();
            _showToast('Video file was moved or deleted');
            return;
          }
          _openFile(videoPath, fromHome: true);
        }

        return Container(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: cardColors,
            ),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: isPlaying
                  ? c.accentIndigo.withValues(alpha: 0.45)
                  : c.border,
            ),
            boxShadow: [
              BoxShadow(
                color: c.isDark ? const Color(0x3D000000) : const Color(0x140F172A),
                blurRadius: 14,
                offset: const Offset(0, 5),
              ),
            ],
          ),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Material(
                    color: Colors.transparent,
                    child: InkWell(
                      onTap: openSafe,
                      borderRadius: BorderRadius.circular(12),
                      child: MediaArtworkWidget(
                        filePath: videoPath,
                        isVideo: true,
                        width: 64,
                        height: 64,
                        borderRadius: BorderRadius.circular(12),
                        fit: BoxFit.cover,
                        fallbackColor: c.surfaceHigh,
                        iconColor: c.accentIndigo,
                      ),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Material(
                      color: Colors.transparent,
                      child: InkWell(
                        onTap: openSafe,
                        borderRadius: BorderRadius.circular(8),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              title,
                              style: TextStyle(
                                color: c.textPrimary,
                                fontSize: 14.5,
                                fontWeight: FontWeight.w700,
                              ),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            const SizedBox(height: 4),
                            Text(
                              dur > 0
                                  ? '${isPlaying ? "Playing" : "Continue watching"} · ${_homeClock(pos)} / ${_homeClock(dur)}'
                                  : 'Continue watching · ${_homeClock(pos)}',
                              style: TextStyle(
                                color: c.textMuted,
                                fontSize: 12,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  IconButton(
                    icon: Icon(
                      isPlaying
                          ? Icons.pause_circle_filled_rounded
                          : Icons.play_circle_filled_rounded,
                      color: c.accentIndigo,
                      size: 38,
                    ),
                    constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
                    padding: EdgeInsets.zero,
                    tooltip: isPlaying ? 'Pause' : 'Resume watching',
                    onPressed: () {
                      if (_videoService.activeVideoPath == videoPath && _videoService.onTogglePlayback != null) {
                        _videoService.toggleActiveVideoPlayPause();
                      } else {
                        openSafe();
                      }
                    },
                  ),
                  const SizedBox(width: 4),
                  IconButton(
                    icon: Icon(Icons.close_rounded, color: c.textSubtle, size: 18),
                    constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                    padding: EdgeInsets.zero,
                    tooltip: 'Dismiss',
                    onPressed: () {
                      setState(() {
                        _videoService.clearResume(videoPath);
                        _videoService.stopActiveVideo();
                        _dismissedHomeItems.add('video_tile_$videoPath');
                      });
                      _persistDismissedHomeItems();
                    },
                  ),
                ],
              ),
              if (progress > 0) ...[
                const SizedBox(height: 10),
                ClipRRect(
                  borderRadius: BorderRadius.circular(3),
                  child: LinearProgressIndicator(
                    value: progress,
                    backgroundColor: c.surfaceHigh,
                    valueColor: AlwaysStoppedAnimation<Color>(c.accentIndigo),
                    minHeight: 3,
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  void _showMiniPlayerQueue() {
    GlobalPlayerState.instance.pushToolRoute('queue');
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) => MusicQueueSheet(
        service: _musicService,
        onOpenPlayer: () {
          Navigator.of(ctx).pop();
          _musicService.setShowNowPlaying(true);
          _switchToView('music');
        },
        onOpenSource: () {
          Navigator.of(ctx).pop();
          _musicService.setShowNowPlaying(false);
          _switchToView('music');
        },
      ),
    ).whenComplete(() {
      GlobalPlayerState.instance.popToolRoute('queue');
    });
  }

  Widget _buildMediaLibraryPage() {
    final initCategory = _pendingMediaCategory ?? MediaCategory.all;
    _pendingMediaCategory = null;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.of(context).pop();
      },
      child: MediaLibraryPage(
        musicService: _musicService,
        videoService: _videoService,
        initialCategory: initCategory,
        onOpenMusicPlayer: () => _switchToView('music'),
        onOpenVideoPlayer: () => _switchToView('player'),
        onPlaySong: (song, queue) {
          final idx = queue.indexOf(song);
          if (idx >= 0) {
            _musicService.playSong(idx, fromList: queue);
          } else {
            _musicService.playSongInfo(song);
          }
          _switchToView('music');
        },
        onPlayVideo: (video) => _openFile(video.filePath),
        onHome: () {
          if (mounted && Navigator.of(context).canPop()) {
            Navigator.of(context).pop();
          } else {
            _goToMakawHome();
          }
        },
      ),
    );
  }

  Widget _buildMusicPlayerPage() {
    return MusicPlayerWidget(
      onOpenVideos: () {
        Navigator.of(context).pop();
        _switchToView('player');
      },
    );
  }

  Widget _buildImagePage() {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          Navigator.of(context).pop();
        }
      },
      child: ImageViewerWidget(),
    );
  }

  Widget _buildDocumentPage() {
    final initTab = _pendingDocumentInitialTab ?? 'all';
    _pendingDocumentInitialTab = null;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          Navigator.of(context).pop();
        }
      },
      child: DocumentWidget(
        initialTab: initTab,
        openFile: (path) => _openFile(path),
        onRevealInExplorer: (path) => _openFileExplorerAt(p.dirname(path), highlightFile: path),
      ),
    );
  }

  Widget _buildDocsProPage() {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          Navigator.of(context).pop();
        }
      },
      child: DocsProPage(openFile: (path) => _openFile(path)),
    );
  }

  Widget _buildFoldersPage() {
    final initPath = _pendingExplorerPath;
    final hiPath = _pendingExplorerHighlightPath;
    final autoOpen = _pendingExplorerAutoOpen;
    _pendingExplorerPath = null;
    _pendingExplorerHighlightPath = null;
    _pendingExplorerAutoOpen = false;
    return FoldersPage(
      initialPath: initPath,
      highlightPath: hiPath,
      autoOpenHighlight: autoOpen,
      openFile: (path) => _openFile(path),
    );
  }

  Widget _buildFeatureScaffold(String title, IconData icon, Widget body) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          Navigator.of(context).pop();
        }
      },
      child: Scaffold(
        backgroundColor: Theme.of(context).scaffoldBackgroundColor,
        appBar: AppBar(
          leading: IconButton(
            icon: Icon(Icons.arrow_back, color: Theme.of(context).colorScheme.onSurface),
            onPressed: _popStep,
            tooltip: 'Back',
          ),
          title: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, size: 20, color: kAccentTeal),
            SizedBox(width: 8),
            Flexible(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(title, overflow: TextOverflow.ellipsis),
                ],
              ),
            ),
          ]),
          actions: [
            IconButton(
              icon: Icon(Icons.system_update, color: Theme.of(context).colorScheme.onSurface.withOpacity(0.6)),
              onPressed: () => _checkForUpdatesManual(),
              tooltip: 'Check for updates',
            ),
            IconButton(
              icon: Icon(widget.themeMode == 'system' ? Icons.brightness_auto : widget.themeMode == 'dark' ? Icons.dark_mode : Icons.light_mode, color: Theme.of(context).colorScheme.onSurface.withOpacity(0.6)),
              onPressed: _cycleTheme,
              tooltip: 'Theme: ${widget.themeMode}',
            ),
          ],
        ),
        body: SafeArea(child: body),
      ),
    );
  }

  bool get _isIncognitoActive {
    final tab = _activeTab;
    return tab.incognito;
  }

  int get _currentModeTabCount {
    if (_isIncognitoActive) {
      return _browserTabs.where((t) => t.incognito).length;
    }
    return _browserTabs.where((t) => !t.incognito).length;
  }

  // ─── Browser Header ──────────────────────────────────────────────────────────

  /// Chrome-style omnibox activation (Ctrl+L / Alt+D / tap): enter type view,
  /// select-all the address.
  void _focusUrlBar() {
    if (_currentView != 'browser') {
      setState(() => _currentView = 'browser');
    }
    if (_isBrowserNewTab && !_isIncognitoActive) {
      setState(() => ++_landingFocusRequest);
      return;
    }
    setState(() {
      final clean = _cleanDisplayUrl(_urlController.text);
      _typeViewFromHome = _showHomeScreen;
      _ignoreUrlChanges = true;
      if (clean.isNotEmpty) _urlController.text = clean;
      _ignoreUrlChanges = false;
      _viewMode = ViewMode.typeView;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _urlFocusNode.requestFocus();
      _urlController.selection = TextSelection(baseOffset: 0, extentOffset: _urlController.text.length);
    });
  }

  void _closeActiveTab() {
    final id = _activeBrowserTabId;
    if (_browserTabs.isNotEmpty && _browserTabs.any((t) => t.id == id)) {
      _closeBrowserTab(id);
    }
  }

  void _stepTab(int dir) {
    if (_browserTabs.isEmpty) return;
    final idx = _browserTabs.indexWhere((t) => t.id == _activeBrowserTabId);
    if (idx < 0) return;
    final n = (idx + dir) % _browserTabs.length;
    _switchBrowserTab(_browserTabs[n].id);
  }

  void _reloadActiveTab() {
    _activeWebview?.reload().catchError((_) {});
  }

  void _goBackActiveTab() => _activeWebview?.goBack();
  void _goForwardActiveTab() => _activeWebview?.goForward();

  Widget _buildBrowserHeader() {
    final inc = _isIncognitoActive;

    if (_viewMode == ViewMode.typeView) {
      return _buildTypeViewHeader();
    }

    final headerBg = inc ? kIncognitoBg : Theme.of(context).colorScheme.surface;
    final iconColor = inc ? Colors.white70 : Theme.of(context).colorScheme.onSurface;
    final urlBarBg = inc ? kIncognitoInput : Theme.of(context).cardColor;
    final urlTextColor = inc ? Colors.white70 : Theme.of(context).colorScheme.onSurface;
    final urlHintColor = inc ? Colors.white38 : Theme.of(context).colorScheme.onSurface.withOpacity(0.6);

    Widget _buildUrlPill() {
      return Expanded(
        child: GestureDetector(
          onTap: _focusUrlBar,
          child: Container(
            margin: EdgeInsets.symmetric(horizontal: 8),
            padding: EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: urlBarBg,
              borderRadius: BorderRadius.circular(20),
            ),
            child: Row(
              children: [
                if (inc) ...[
                  Icon(Icons.visibility_off, size: 16, color: kIncognitoAccent),
                  SizedBox(width: 6),
                ],
                if (!_isBrowserNewTab && _activeTab.url.startsWith('http')) ...[
                  Builder(
                    builder: (_) {
                      final shieldOn = _contentBlocker.isShieldEnabledForUrl(_activeTab.url);
                      final blocked = _tabBlockedCount[_activeBrowserTabId] ?? 0;
                      return InkWell(
                        onTap: _showSiteShieldSheet,
                        borderRadius: BorderRadius.circular(12),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                shieldOn ? Icons.shield_rounded : Icons.gpp_maybe_outlined,
                                size: 15,
                                color: shieldOn ? kAccentTeal : Colors.grey,
                              ),
                              if (shieldOn && blocked > 0) ...[
                                const SizedBox(width: 3),
                                Text(
                                  blocked > 99 ? '99+' : '$blocked',
                                  style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w700,
                                    color: kAccentTeal,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                  const SizedBox(width: 4),
                ],
                if (!inc && _urlController.text.isNotEmpty && _urlController.text.startsWith('https')) ...[
                  Icon(Icons.lock_outline, size: 13, color: Colors.green),
                  const SizedBox(width: 5),
                ],
                Expanded(
                  child: Text(
                    _urlController.text.isNotEmpty ? _cleanDisplayUrl(_urlController.text) : (inc ? 'Search Incognito' : 'Search or enter address'),
                    style: TextStyle(
                      color: _urlController.text.isNotEmpty ? urlTextColor : urlHintColor,
                      fontSize: 14,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    // Makaw Home: incognito toggle (left) | spacer | overflow (right). NO tab counter, NO omnibox pill.
    if (_isRootHomeSurface) {
      return Container(
        color: headerBg,
        padding: EdgeInsets.symmetric(horizontal: 4, vertical: 4),
        child: Row(children: [
          if (inc)
            IconButton(icon: Icon(Icons.visibility_off, color: iconColor), onPressed: _goHome),
          Spacer(),
        IconButton(
          icon: Icon(Icons.more_horiz, color: Theme.of(context).colorScheme.onSurface),
          onPressed: _showEllipsisMenu,
        ),
        ]),
      );
    }

    // Browsing: address bar (URL pill) only — controls live in the bottom dock
    // on mobile. On desktop the bottom dock is hidden, so render the
    // back/forward/reload/home buttons here next to the address bar, plus the
    // Chrome-style star (bookmark), apps and overflow menu on the right.
    final headerHeight = _usesDesktopBrowser
        ? kBrowserDesktopHeaderHeight
        : kBrowserMobileHeaderHeight;
    return SizedBox(
      height: headerHeight,
      child: Container(
        decoration: BoxDecoration(
          color: headerBg,
          border: Border(
            bottom: BorderSide(
              color: Theme.of(context).dividerColor.withValues(alpha: 0.2),
              width: 1,
            ),
          ),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
        child: Row(children: [
          if (_usesDesktopBrowser) ...[
            const SizedBox(width: 2),
            _buildDesktopNavButtons(inc: inc, iconColor: iconColor),
          ],
          const SizedBox(width: 2),
          _buildUrlPill(),
          if (_usesDesktopBrowser) ...[
            const SizedBox(width: 2),
            IconButton(
              icon: Icon(_isCurrentPageBookmarked() ? Icons.star : Icons.star_border, size: 20,
                color: _isCurrentPageBookmarked() ? const Color(0xFFFBBF24) : iconColor),
              tooltip: _isCurrentPageBookmarked() ? 'Remove bookmark' : 'Bookmark this page',
              onPressed: _toggleBookmarkForCurrentPage,
            ),
            IconButton(
              icon: Icon(Icons.apps_rounded, size: 20, color: iconColor),
              tooltip: 'All apps',
              onPressed: _showTabSwitcher,
            ),
            IconButton(
              icon: Icon(Icons.more_horiz, size: 20, color: iconColor),
              tooltip: 'Menu',
              onPressed: _showEllipsisMenu,
            ),
          ],
          const SizedBox(width: 4),
        ]),
      ),
    );
  }

  /// Desktop-only navigation cluster (back / forward / stop-reload / home).
  Widget _buildDesktopNavButtons({required bool inc, required Color iconColor}) {
    final tab = _activeBrowserTab;
    final progress = (_tabProgress[_activeBrowserTabId] ?? 0) / 100.0;
    final isLoading = progress > 0 && progress < 1;
    final dim = iconColor.withValues(alpha: 0.35);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          icon: Icon(Icons.arrow_back_rounded, size: 20),
          color: tab.canGoBack ? iconColor : dim,
          tooltip: 'Back',
          onPressed: tab.canGoBack ? () => _activeWebview?.goBack() : null,
        ),
        IconButton(
          icon: Icon(Icons.arrow_forward_rounded, size: 20),
          color: tab.canGoForward ? iconColor : dim,
          tooltip: 'Forward',
          onPressed: tab.canGoForward ? () => _activeWebview?.goForward() : null,
        ),
        IconButton(
          icon: Icon(isLoading ? Icons.close_rounded : Icons.refresh_rounded, size: 20),
          color: iconColor,
          tooltip: isLoading ? 'Stop' : 'Reload',
          onPressed: () {
            if (isLoading) {
              _activeWebview?.stopLoading();
            } else {
              _retryActiveTab();
            }
          },
        ),
        IconButton(
          icon: Icon(Icons.home_outlined, size: 20),
          color: iconColor,
          tooltip: MakawBrand.homeLabel,
          onPressed: _goToMakawHome,
        ),
      ],
    );
  }

  Widget _buildTypeViewHeader() {
    final inc = _isIncognitoActive;
    final headerBg = inc ? kIncognitoBg : Theme.of(context).colorScheme.surface;
    final iconColor = inc ? Colors.white70 : Theme.of(context).colorScheme.onSurface;
    final inputBg = inc ? kIncognitoInput : Theme.of(context).cardColor;
    final textColor = inc ? Colors.white : Theme.of(context).colorScheme.onSurface;
    final hintColor = inc ? Colors.white38 : Theme.of(context).colorScheme.onSurface.withOpacity(0.6);
    final inlineCompletion = !inc && _urlController.text.trim().isNotEmpty
        ? SuggestionEngine.inlineCompletionFor(
            _urlController.text,
            _suggestions,
          )
        : null;

    return Container(
      color: headerBg,
      padding: EdgeInsets.only(left: 4, right: 4, top: 4, bottom: 6),
      child: Row(
        children: [
          PopupMenuButton<String>(
            icon: Icon(Icons.add_circle_outline, color: iconColor, size: 26),
            onSelected: (v) {
              if (v == 'tabs') _showTabSwitcher();
              else if (v == 'camera') _scanQRCode();
              else if (v == 'gallery') _pickFile();
              else if (v == 'files') _pickFile();
            },
            itemBuilder: (_) => [
              PopupMenuItem(value: 'tabs', child: ListTile(leading: Icon(Icons.tab, color: iconColor), title: Text('Tabs', style: TextStyle(color: textColor)), dense: true)),
              PopupMenuItem(value: 'camera', child: ListTile(leading: Icon(Icons.camera_alt, color: iconColor), title: Text('Camera', style: TextStyle(color: textColor)), dense: true)),
              PopupMenuItem(value: 'gallery', child: ListTile(leading: Icon(Icons.photo_library, color: iconColor), title: Text(MakawBrand.galleryLabel, style: TextStyle(color: textColor)), dense: true)),
              PopupMenuItem(value: 'files', child: ListTile(leading: Icon(Icons.folder, color: iconColor), title: Text('Files', style: TextStyle(color: textColor)), dense: true)),
            ],
          ),
          Expanded(
            child: Container(
              margin: EdgeInsets.symmetric(horizontal: 8),
              decoration: BoxDecoration(
                color: inputBg,
                borderRadius: BorderRadius.circular(24),
              ),
              child: TextField(
                controller: _urlController,
                focusNode: _urlFocusNode,
                autofocus: true,
                style: TextStyle(color: textColor, fontSize: 16),
                decoration: InputDecoration(
                  hintText: inc ? 'Search Incognito' : 'Search or enter address',
                  hintStyle: TextStyle(color: hintColor, fontSize: 16),
                  prefixIcon: inc ? Padding(
                    padding: EdgeInsets.only(left: 12, right: 4),
                    child: Icon(Icons.visibility_off, size: 18, color: kIncognitoAccent),
                  ) : null,
                  suffixIcon: inlineCompletion == null
                      ? null
                      : Padding(
                          padding: const EdgeInsets.only(right: 4),
                          child: Tooltip(
                            message: 'Complete to $inlineCompletion',
                            child: InkWell(
                              borderRadius: BorderRadius.circular(14),
                              onTap: () {
                                _urlController.text = inlineCompletion;
                                _urlController.selection = TextSelection.collapsed(
                                  offset: inlineCompletion.length,
                                );
                                _onUrlChanged();
                              },
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    ConstrainedBox(
                                      constraints: const BoxConstraints(maxWidth: 120),
                                      child: Text(
                                        _cleanDisplayUrl(inlineCompletion),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: hintColor,
                                          fontSize: 12,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 2),
                                    Icon(Icons.north_east_rounded, size: 16, color: hintColor),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                  border: InputBorder.none,
                  isDense: true,
                  contentPadding: EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                ),
                keyboardType: TextInputType.url,
                textInputAction: TextInputAction.go,
                onSubmitted: (v) {
                  if (v.trim().isNotEmpty) _submitOmnibox(v);
                },
              ),
            ),
          ),
          SizedBox(width: 6),
          IconButton(
            icon: Icon(Icons.mic, color: iconColor, size: 22),
            onPressed: () => _showToast('Voice search'),
          ),
          IconButton(
            icon: Icon(Icons.qr_code_scanner, color: iconColor, size: 22),
            onPressed: _scanQRCode,
          ),
        ],
      ),
    );
  }

  void _pickFile() {
    FilePicker.platform.pickFiles().then((result) {
      if (result != null && result.files.isNotEmpty) {
        final path = result.files.first.path;
        if (path != null) _navigateInCurrentTab(path);
      }
    });
  }

  void _showEllipsisMenu() {
    showModalBottomSheet(
      context: context,
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      isScrollControlled: true,
      enableDrag: true,
      showDragHandle: true,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(16))),
      builder: (ctx) {
        final bookmarked = _isCurrentPageBookmarked();
        return GestureDetector(
          behavior: HitTestBehavior.translucent,
          onVerticalDragEnd: (details) {
            if (details.primaryVelocity != null && details.primaryVelocity! > 200) {
              Navigator.of(ctx).pop();
            }
          },
          child: SafeArea(
            child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Header action icons
              Container(
                padding: EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surface,
                  border: Border(bottom: BorderSide(color: Theme.of(context).cardColor, width: 1)),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    _ellipsisAction(Icons.arrow_forward, 'Forward', () { _activeWebview?.goForward(); Navigator.of(ctx).pop(); }),
                    _ellipsisAction(bookmarked ? Icons.star : Icons.star_border, 'Bookmark', () { _toggleBookmarkForCurrentPage(); Navigator.of(ctx).pop(); }),
                    _ellipsisAction(Icons.download, 'Download', () {
                      Navigator.of(ctx).pop();
                      if (_pendingMedia.isNotEmpty) {
                        _showMediaSnifferPage(_activeTab);
                      } else if (_activeTab.url.startsWith('http')) {
                        _handleDownloadRequest(_activeTab.url, source: _activeTab);
                      } else {
                        _showToast('Nothing to download on this page');
                      }
                    }),
                    _ellipsisAction(Icons.shield_outlined, 'Site Shield', () {
                      Navigator.of(ctx).pop();
                      _showSiteShieldSheet();
                    }),
                    _ellipsisAction(Icons.refresh, 'Refresh', () { _reloadCurrentPage(); Navigator.of(ctx).pop(); }),
                  ],
                ),
              ),
              // Body menu list
              Container(
                constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.5),
                child: ListView(
                  shrinkWrap: true,
                  padding: EdgeInsets.symmetric(vertical: 4),
                  children: [
                    _ellipsisItem(Icons.tab, 'New Tab', () { Navigator.of(ctx).pop(); Future.microtask(() => _createBrowserTab(incognito: _isIncognitoActive)); }),
                    _ellipsisItem(Icons.visibility_off, 'New Incognito', () { Navigator.of(ctx).pop(); Future.microtask(() => _createBrowserTab(incognito: true)); }),
                    _ellipsisItem(Icons.home_rounded, MakawBrand.homeLabel, () { Navigator.of(ctx).pop(); Future.microtask(_goToMakawHome); }),
                    _ellipsisItem(Icons.auto_awesome, 'Ask AI about this page', () { Navigator.of(ctx).pop(); Future.microtask(_showBrowserAiMode); }),
                    _ellipsisItem(Icons.history, 'History', () { Navigator.of(ctx).pop(); _switchToView('history'); }),
                    _ellipsisItem(Icons.delete_sweep, 'Delete Browsing Data', () {
                      Navigator.of(ctx).pop();
                      _showClearBrowsingDataDialog();
                    }),
                    _ellipsisItem(Icons.download, 'Downloads', () { Navigator.of(ctx).pop(); _switchToView('downloads'); }),
                    _ellipsisItem(Icons.bookmark, 'Bookmarks', () {
                      Navigator.of(ctx).pop();
                      _showBookmarksDialog();
                    }),
                    if (!_isBrowserNewTab)
                      _ellipsisItem(Icons.key_rounded, 'Fill / Save Password', () {
                        Navigator.of(ctx).pop();
                        _showOriginPasswordSheet();
                      }),
                    _ellipsisItem(Icons.recent_actors, 'Recent Tabs', () { Navigator.of(ctx).pop(); _showRecentTabs(); }),
                    _ellipsisItem(Icons.share, 'Share', () {
                      final url = _activeTab.url;
                      if (url.isNotEmpty) Share.share(url);
                      Navigator.of(ctx).pop();
                    }),
                    _ellipsisItem(Icons.search, 'Find in Page', () { _showFindInPage(); Navigator.of(ctx).pop(); }),
                    _ellipsisItem(Icons.translate, 'Translate', () {
                      final url = _activeTab.url;
                      Navigator.of(ctx).pop();
                      if (url.isNotEmpty) _openFile('https://translate.google.com/translate?sl=auto&tl=en&u=${Uri.encodeComponent(url)}');
                    }),
                    _ellipsisItem(Icons.text_snippet, 'Show Reading Mode', () {
                      Navigator.of(ctx).pop();
                      _showReadingMode();
                    }),
                    _ellipsisItem(Icons.add_to_home_screen, 'Add to Home screen', () {
                      Navigator.of(ctx).pop();
                      _addToHomeScreen();
                    }),
                    // Desktop site checkbox
                    StatefulBuilder(
                      builder: (ctx2, setInnerState) {
                        final ds = _desktopSite;
                        return ListTile(
                          dense: true,
                          leading: Icon(Icons.desktop_windows, color: Theme.of(context).colorScheme.onSurface.withOpacity(0.6), size: 20),
                          title: Text('Desktop Site', style: TextStyle(color: Theme.of(context).colorScheme.onSurface, fontSize: 14)),
                          trailing: Switch(
                            value: ds,
                            activeColor: kAccentTeal,
                            onChanged: (v) {
                              setInnerState(() => _desktopSite = v);
                              _applyDesktopSite(v);
                            },
                          ),
                        );
                      },
                    ),
                    _ellipsisItem(Icons.settings, 'Settings', () { Navigator.of(ctx).pop(); _showBrowserSettings(); }),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

  void _notifyDialogSuppressed() {
    final now = DateTime.now();
    if (_lastDialogBlockToast != null &&
        now.difference(_lastDialogBlockToast!) < const Duration(seconds: 3)) {
      return;
    }
    _lastDialogBlockToast = now;
    if (mounted) _showToast('Blocked repeated dialogs');
  }

  void _showSiteShieldSheet() {
    if (!mounted) return;
    final tab = _activeTab;
    final url = tab.url.trim();
    if (url.isEmpty || !url.startsWith('http')) {
      _showToast('Open a website to inspect Shield & Page Info');
      return;
    }
    final host = ContentBlockerService.normalizeHost(url);
    final displayHost = host.isEmpty ? url : host;
    final isHttps = url.startsWith('https://');
    final blocked = _tabBlockedCount[tab.id] ?? 0;

    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      isScrollControlled: true,
      showDragHandle: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final shieldOn = _contentBlocker.isShieldEnabledForUrl(url);
          return SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        isHttps ? Icons.lock_outline : Icons.info_outline,
                        size: 18,
                        color: isHttps ? Colors.green : Colors.orange,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          displayHost,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                        ),
                      ),
                      Text(
                        isHttps ? 'Secure' : 'Not secure',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: isHttps ? Colors.green : Colors.orange,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '$blocked ${blocked == 1 ? "ad/tracker" : "ads, trackers & popups"} blocked on this page',
                    style: TextStyle(
                      fontSize: 12,
                      color: Theme.of(ctx).colorScheme.onSurface.withValues(alpha: 0.7),
                    ),
                  ),
                  const SizedBox(height: 12),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    secondary: Icon(
                      shieldOn ? Icons.shield_rounded : Icons.gpp_maybe_outlined,
                      color: shieldOn ? kAccentTeal : Colors.grey,
                    ),
                    title: Text('Makaw Shield for $displayHost'),
                    subtitle: Text(
                      shieldOn
                          ? 'Ads, screen blockers & popup hijacks blocked'
                          : 'Paused on this site (reload applies)',
                      style: const TextStyle(fontSize: 12),
                    ),
                    value: shieldOn,
                    activeColor: kAccentTeal,
                    onChanged: (_) async {
                      final nowOn = await _contentBlocker.toggleSiteShield(url);
                      setSheetState(() {});
                      if (mounted) setState(() {});
                      _reloadCurrentPage();
                      if (mounted) {
                        _showToast(
                          nowOn
                              ? 'Shield enabled for $displayHost'
                              : 'Shield paused for $displayHost',
                        );
                      }
                    },
                  ),
                  const Divider(height: 16),
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.copy_rounded, size: 20),
                    title: const Text('Copy page link'),
                    onTap: () {
                      Clipboard.setData(ClipboardData(text: url));
                      Navigator.of(ctx).pop();
                      _showToast('Page link copied');
                    },
                  ),
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.share_outlined, size: 20),
                    title: const Text('Share page'),
                    onTap: () {
                      Navigator.of(ctx).pop();
                      Share.share(url);
                    },
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  void _showLinkLongPressSheet({
    required String linkUrl,
    String? imageUrl,
    required BrowserTab source,
  }) {
    if (!mounted || linkUrl.isEmpty) return;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      isScrollControlled: true,
      showDragHandle: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                linkUrl,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  color: Theme.of(ctx).colorScheme.onSurface.withValues(alpha: 0.7),
                ),
              ),
              const SizedBox(height: 8),
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.open_in_new_rounded, size: 20),
                title: const Text('Open in new tab'),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _navigateOrOpenNewTab(linkUrl, incognito: source.incognito);
                },
              ),
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.tab_unselected_rounded, size: 20),
                title: const Text('Open in background tab'),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _openLinkInBackgroundTab(linkUrl, incognito: source.incognito);
                },
              ),
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.copy_rounded, size: 20),
                title: const Text('Copy link address'),
                onTap: () {
                  Clipboard.setData(ClipboardData(text: linkUrl));
                  Navigator.of(ctx).pop();
                  _showToast('Link copied');
                },
              ),
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.download_rounded, size: 20),
                title: const Text('Download link'),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _handleDownloadRequest(linkUrl, source: source);
                },
              ),
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.share_outlined, size: 20),
                title: const Text('Share link'),
                onTap: () {
                  Navigator.of(ctx).pop();
                  Share.share(linkUrl);
                },
              ),
              if (imageUrl != null && imageUrl.isNotEmpty)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.image_outlined, size: 20),
                  title: Text(source.incognito ? 'Save image privately' : 'Save image'),
                  onTap: () {
                    Navigator.of(ctx).pop();
                    promptSaveWebImage(
                      context,
                      imageUrl,
                      onSavePrivate: source.incognito
                          ? (u) => _handleDownloadRequest(u, source: source)
                          : null,
                    );
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _ellipsisAction(IconData icon, String label, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: EdgeInsets.all(10),
            decoration: BoxDecoration(color: Theme.of(context).cardColor, borderRadius: BorderRadius.circular(12)),
            child: Icon(icon, color: Theme.of(context).colorScheme.onSurface, size: 22),
          ),
          SizedBox(height: 4),
          Text(label, style: TextStyle(color: Theme.of(context).colorScheme.onSurface.withOpacity(0.6), fontSize: 10)),
        ],
      ),
    );
  }

  Widget _ellipsisItem(IconData icon, String label, VoidCallback onTap) {
    return ListTile(
      dense: true,
      leading: Icon(icon, color: Theme.of(context).colorScheme.onSurface.withOpacity(0.6), size: 20),
      title: Text(label, style: TextStyle(color: Theme.of(context).colorScheme.onSurface, fontSize: 14)),
      onTap: onTap,
    );
  }

  void _showClearBrowsingDataDialog() {
    bool clearHistory = true;
    bool clearCookies = false;
    bool clearCache = false;
    showDialog(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setDlgState) {
            final c = MakawColors.of(ctx);
            return AlertDialog(
              backgroundColor: c.popupBg,
              title: Text('Clear Browsing Data', style: TextStyle(color: c.textPrimary, fontSize: 18)),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CheckboxListTile(
                    value: clearHistory,
                    onChanged: (v) => setDlgState(() => clearHistory = v ?? false),
                    title: Text('Browsing history', style: TextStyle(color: c.textPrimary, fontSize: 14)),
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    activeColor: kAccentTeal,
                  ),
                  CheckboxListTile(
                    value: clearCookies,
                    onChanged: (v) => setDlgState(() => clearCookies = v ?? false),
                    title: Text('Cookies and site data', style: TextStyle(color: c.textPrimary, fontSize: 14)),
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    activeColor: kAccentTeal,
                  ),
                  CheckboxListTile(
                    value: clearCache,
                    onChanged: (v) => setDlgState(() => clearCache = v ?? false),
                    title: Text('Cached images and files', style: TextStyle(color: c.textPrimary, fontSize: 14)),
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    activeColor: kAccentTeal,
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  child: Text('Cancel', style: TextStyle(color: c.textMuted)),
                ),
                TextButton(
                  onPressed: () async {
                    Navigator.of(ctx).pop();
                    if (clearHistory) {
                      await HistoryService.clearAll();
                      setState(() => _browserHistory.clear());
                    }
                    if (clearCookies) {
                      CookieManager.instance().deleteAllCookies().then((_) {}, onError: (_) {});
                    }
                    if (clearCache) {
                      _activeWebview?.clearCache().then((_) {}, onError: (_) {});
                    }
                    _showToast('Browsing data cleared');
                  },
                  child: const Text('Clear', style: TextStyle(color: kDanger)),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Future<void> _showBookmarksDialog() async {
    await _syncBookmarksToShortcuts();
    if (!mounted) return;
    showDialog(
      context: context,
      builder: (ctx2) {
        final c = MakawColors.of(ctx2);
        return AlertDialog(
          backgroundColor: c.popupBg,
          title: Text('Bookmarks', style: TextStyle(color: c.textPrimary)),
          content: _shortcuts.isEmpty
              ? Text('No bookmarks', style: TextStyle(color: c.textMuted))
              : SizedBox(
                  width: double.minPositive,
                  child: ListView(
                    shrinkWrap: true,
                    children: _shortcuts.map((s) => ListTile(
                      title: Text(s.$1, style: TextStyle(color: c.textPrimary)),
                      subtitle: Text(s.$2, style: TextStyle(color: c.textMuted, fontSize: 11)),
                      onTap: () { Navigator.of(ctx2).pop(); _navigateOrOpenNewTab(s.$2); },
                    )).toList(),
                  ),
                ),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx2).pop(), child: Text('Close', style: TextStyle(color: c.textMuted))),
          ],
        );
      },
    );
  }

  Map<String, dynamic>? _asStringMap(dynamic value) {
    if (value is Map) {
      return value.map((k, v) => MapEntry(k.toString(), v));
    }
    if (value is String && value.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(value);
        if (decoded is Map) {
          return decoded.map((k, v) => MapEntry(k.toString(), v));
        }
      } catch (_) {}
    }
    return null;
  }

  String _passwordEntrySubtitle(PasswordEntry entry, String? pageHost) {
    final savedHost = PasswordFillPolicy.storedHostForEntry(
      entryUrl: entry.url,
      entryDomain: entry.domain,
    );
    if (savedHost == null || savedHost.isEmpty || savedHost == pageHost) {
      return 'Tap to fill on $pageHost';
    }
    return 'Tap to fill • saved for $savedHost';
  }

  String _passwordFillResultMessage(dynamic result, String? host) {
    final map = _asStringMap(result);
    final filledUser = map?['filledUsername'] == true;
    final filledPass = map?['filledPassword'] == true;
    if (filledUser && filledPass) return 'Filled credentials for $host';
    if (filledPass) return 'Filled password for $host';
    if (filledUser) return 'Filled username for $host';
    return 'Could not find a login form on this page';
  }

  Future<void> _showOriginPasswordSheet({String? originUrl}) async {
    final url = (originUrl ?? _activeTab.url).trim();
    final isIncognito = _isIncognitoActive;
    final eligible = PasswordFillPolicy.isEligibleHttpsOrigin(url);
    final host = PasswordFillPolicy.canonicalOriginHost(url);
    var neverSave = eligible ? await passwordService.isNeverSaveOrigin(url) : false;
    var entries = <PasswordEntry>[];
    if (eligible) {
      try {
        entries = await passwordService.getForVerifiedHttpsOrigin(url);
      } catch (_) {
        entries = const [];
      }
    }

    if (!mounted) return;
    final pinCtrl = TextEditingController();
    final userCtrl = TextEditingController();
    final passCtrl = TextEditingController();
    var showSaveForm = false;
    var showPinFallback = false;
    String? errorMsg;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: MakawColors.of(context).surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (sheetCtx, setSheetState) {
          final c = MakawColors.of(sheetCtx);
          final bottomInset = MediaQuery.viewInsetsOf(sheetCtx).bottom;
          return SafeArea(
            child: Padding(
              padding: EdgeInsets.fromLTRB(16, 14, 16, bottomInset + 16),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.key_rounded, color: c.accent, size: 20),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            host != null ? 'Passwords for $host' : 'Passwords',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: c.textPrimary, fontSize: 16, fontWeight: FontWeight.w700),
                          ),
                        ),
                        TextButton(
                          onPressed: () {
                            Navigator.of(ctx).pop();
                            Navigator.of(context).push(
                              MaterialPageRoute<void>(builder: (_) => const PasswordsPage()),
                            );
                          },
                          child: const Text('Manage'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    if (!eligible) ...[
                      Text(
                        'Password autofill is only enabled on verified HTTPS sites.',
                        style: TextStyle(color: c.textMuted, fontSize: 13),
                      ),
                    ] else if (passwordService.isLocked) ...[
                      Text(
                        'Unlock passwords to autofill on $host.',
                        style: TextStyle(color: c.textMuted, fontSize: 13),
                      ),
                      const SizedBox(height: 10),
                      FilledButton.icon(
                        onPressed: () async {
                          if (!await _ensurePasswordSession()) {
                            setSheetState(() => errorMsg = 'Unlock cancelled');
                            return;
                          }
                          final loaded = await passwordService.getForVerifiedHttpsOrigin(url);
                          setSheetState(() {
                            errorMsg = null;
                            entries = loaded;
                          });
                        },
                        icon: const Icon(Icons.fingerprint_rounded),
                        label: const Text('Unlock with fingerprint'),
                      ),
                      TextButton(
                        onPressed: () => setSheetState(() => showPinFallback = !showPinFallback),
                        child: const Text('Use PIN instead'),
                      ),
                      if (showPinFallback) ...[
                        TextField(
                          controller: pinCtrl,
                          obscureText: true,
                          keyboardType: TextInputType.number,
                          style: TextStyle(color: c.textPrimary),
                          decoration: InputDecoration(
                            labelText: 'PIN',
                            errorText: errorMsg,
                            border: const OutlineInputBorder(),
                          ),
                        ),
                        const SizedBox(height: 10),
                        FilledButton(
                          onPressed: () async {
                            final ok = await passwordService.unlockWithPin(pinCtrl.text);
                            if (!ok) {
                              setSheetState(() => errorMsg = 'Incorrect PIN');
                              return;
                            }
                            final loaded = await passwordService.getForVerifiedHttpsOrigin(url);
                            setSheetState(() {
                              errorMsg = null;
                              entries = loaded;
                            });
                          },
                          child: const Text('Unlock'),
                        ),
                      ],
                    ] else ...[
                      if (entries.isEmpty)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: Text(
                            'No saved credentials for $host.',
                            style: TextStyle(color: c.textMuted, fontSize: 13),
                          ),
                        )
                      else
                        for (final e in entries)
                          ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            leading: Icon(Icons.person_outline_rounded, color: c.accent),
                            title: Text(e.username, style: TextStyle(color: c.textPrimary, fontWeight: FontWeight.w600)),
                            subtitle: Text(_passwordEntrySubtitle(e, host), style: TextStyle(color: c.textMuted, fontSize: 11.5)),
                            trailing: const Icon(Icons.input_rounded, size: 18),
                            onTap: () async {
                              final ctrl = _activeWebview;
                              final currentHost = PasswordFillPolicy
                                  .canonicalOriginHost(_activeTab.url);
                              Navigator.of(ctx).pop();
                              if (currentHost == null || currentHost != host) {
                                _showToast('Page changed; open Passwords again');
                                return;
                              }
                              if (ctrl != null) {
                                final result = await ctrl.evaluateJavascript(
                                  source: PasswordFillPolicy.buildUserInitiatedFillScript(
                                    username: e.username,
                                    password: e.password,
                                  ),
                                );
                                _showToast(_passwordFillResultMessage(result, host));
                              }
                            },
                          ),
                      const Divider(height: 16),
                      if (isIncognito)
                        Text(
                          'Saving passwords is disabled in Incognito',
                          style: TextStyle(color: c.textMuted, fontSize: 12.5),
                        )
                      else ...[
                        SwitchListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          title: Text('Never save for $host', style: TextStyle(color: c.textPrimary, fontSize: 13.5)),
                          value: neverSave,
                          onChanged: (v) async {
                            if (v) {
                              await passwordService.addNeverSaveOrigin(url);
                            } else {
                              await passwordService.removeNeverSaveOrigin(url);
                            }
                            setSheetState(() => neverSave = v);
                          },
                        ),
                        if (!neverSave) ...[
                          TextButton.icon(
                            onPressed: () async {
                              if (showSaveForm) {
                                setSheetState(() => showSaveForm = false);
                                return;
                              }
                              final ctrl = _activeWebview;
                              if (ctrl != null && eligible && !isIncognito) {
                                try {
                                  final result = await ctrl.evaluateJavascript(
                                    source: PasswordFillPolicy.buildReadCurrentLoginScript(),
                                  );
                                  final map = _asStringMap(result);
                                  final detectedUser =
                                      map?['username']?.toString() ?? '';
                                  final detectedPass =
                                      map?['password']?.toString() ?? '';
                                  if (detectedUser.isNotEmpty) {
                                    userCtrl.text = detectedUser;
                                  }
                                  if (detectedPass.isNotEmpty) {
                                    passCtrl.text = detectedPass;
                                  }
                                  errorMsg = detectedUser.isNotEmpty ||
                                          detectedPass.isNotEmpty
                                      ? null
                                      : 'No login details found on this page';
                                } catch (_) {
                                  errorMsg =
                                      'No login details found on this page';
                                }
                              }
                              setSheetState(() => showSaveForm = true);
                            },
                            icon: Icon(showSaveForm ? Icons.expand_less : Icons.add_rounded, size: 18),
                            label: Text('Save login for $host'),
                          ),
                          if (showSaveForm) ...[
                            TextField(
                              controller: userCtrl,
                              style: TextStyle(color: c.textPrimary),
                              decoration: const InputDecoration(labelText: 'Username / Email', isDense: true),
                            ),
                            const SizedBox(height: 8),
                            TextField(
                              controller: passCtrl,
                              obscureText: true,
                              style: TextStyle(color: c.textPrimary),
                              decoration: const InputDecoration(labelText: 'Password', isDense: true),
                            ),
                            if (errorMsg != null) ...[
                              const SizedBox(height: 8),
                              Text(
                                errorMsg!,
                                style: const TextStyle(color: Color(0xFFF87171), fontSize: 12),
                              ),
                            ],
                            const SizedBox(height: 10),
                            FilledButton(
                              onPressed: () async {
                                final u = userCtrl.text.trim();
                                final pVal = passCtrl.text;
                                if (u.isEmpty || pVal.isEmpty) {
                                  setSheetState(() => errorMsg = 'Enter both username and password');
                                  return;
                                }
                                await passwordService.save(url, u, pVal);
                                final refreshed = await passwordService.getForVerifiedHttpsOrigin(url);
                                userCtrl.clear();
                                passCtrl.clear();
                                setSheetState(() {
                                  showSaveForm = false;
                                  errorMsg = null;
                                  entries = refreshed;
                                });
                              },
                              child: const Text('Save Login'),
                            ),
                          ],
                        ],
                      ],
                    ],
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
    pinCtrl.dispose();
    userCtrl.dispose();
    passCtrl.dispose();
  }

  /// Opens the passwords session: already open -> true; no app PIN
  /// configured -> silent open (device lock guards the Keystore-encrypted
  /// store); PIN configured -> one system biometric/device-credential
  /// prompt, falling back to vault-PIN entry when device authentication is
  /// unavailable/rejected. Never used for the PV3 gate.
  Future<bool> _ensurePasswordSession() async {
    if (passwordService.isUnlocked) return true;
    try {
      if (!await passwordService.hasPin()) {
        await passwordService.openSession();
        return true;
      }
    } catch (_) {
      return false;
    }
    final ok = await privacyGateService.authenticateWithDevice(
      reason: 'Unlock passwords to autofill',
    );
    if (ok) {
      await passwordService.openSession();
      return true;
    }
    // No usable device authentication on this phone (no fingerprint/screen
    // lock enrolled, or the prompt was dismissed): fall back to the vault
    // PIN. The chip tap / unlock button is an explicit user action, so a
    // modal here is acceptable.
    if (!mounted) return false;
    return _promptVaultPinUnlock();
  }

  /// Vault-PIN entry with retry. Returns true once [PasswordService] is
  /// unlocked; false when the user cancels.
  Future<bool> _promptVaultPinUnlock() async {
    var attemptError = '';
    while (mounted) {
      final ctrl = TextEditingController();
      final pin = await showDialog<String>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDlg) => AlertDialog(
            title: const Text('Enter vault PIN'),
            content: TextField(
              controller: ctrl,
              obscureText: true,
              autofocus: true,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                labelText: 'Vault PIN',
                hintText: 'Enter your app PIN',
                errorText: attemptError.isEmpty ? null : attemptError,
              ),
              onSubmitted: (_) => Navigator.of(ctx).pop(ctrl.text),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(ctx).pop(ctrl.text),
                child: const Text('Unlock'),
              ),
            ],
          ),
        ),
      );
      ctrl.dispose();
      if (pin == null || pin.isEmpty) return false;
      if (await passwordService.unlockWithPin(pin)) return true;
      attemptError = 'Incorrect PIN — try again';
    }
    return false;
  }

  Future<void> _openPasswordSessionIfNoPin() async {
    try {
      if (passwordService.isUnlocked) return;
      if (!await passwordService.hasPin()) {
        await passwordService.openSession();
      }
    } catch (_) {}
  }

  /// Shows the non-modal autofill chip when the user focuses a login field
  /// on a verified HTTPS page. Locked-with-PIN shows an "Unlock" chip whose
  /// tap runs the system fingerprint prompt — a modal sheet is never pushed
  /// over typing. Never runs in Incognito.
  Future<void> _maybePromptPasswordAutofill(
    String url, {
    bool fromPasswordField = true,
  }) async {
    if (!mounted || _passwordPromptOpen || _isIncognitoActive) return;
    if (!PasswordFillPolicy.isEligibleHttpsOrigin(url)) return;
    final host = PasswordFillPolicy.canonicalOriginHost(url);
    if (host == null || host.isEmpty) return;
    final now = DateTime.now();
    if (_lastPasswordPromptHost == host &&
        _lastPasswordPromptAt != null &&
        now.difference(_lastPasswordPromptAt!) < const Duration(seconds: 10)) {
      return;
    }
    _passwordPromptOpen = true;
    try {
      List<PasswordEntry> entries = const [];
      var locked = false;
      if (passwordService.isUnlocked) {
        entries = await passwordService.getForVerifiedHttpsOrigin(url);
      } else if (!await passwordService.hasPin()) {
        await passwordService.openSession();
        entries = await passwordService.getForVerifiedHttpsOrigin(url);
      } else {
        // PIN configured and locked: offer unlock via chip, never a sheet.
        locked = true;
      }
      if (!mounted) return;
      if (!locked && entries.isEmpty) return;
      _lastPasswordPromptHost = host;
      _lastPasswordPromptAt = now;
      setState(() {
        _autofillOffer = (host: host, url: url, entries: entries);
      });
    } catch (_) {
    } finally {
      _passwordPromptOpen = false;
    }
  }

  /// Chip tap for the locked state: system fingerprint/device prompt, then
  /// the same chip re-renders with the tappable saved pairs.
  Future<void> _unlockPasswordsThenOffer() async {
    final offer = _autofillOffer;
    if (offer == null || _passwordPromptOpen) return;
    _passwordPromptOpen = true;
    try {
      if (!await _ensurePasswordSession()) {
        _showToast('Unlock cancelled');
        return;
      }
      final entries =
          await passwordService.getForVerifiedHttpsOrigin(offer.url);
      if (!mounted) return;
      if (entries.isEmpty) {
        setState(() => _autofillOffer = null);
        _showToast('No saved login for ${offer.host}');
        return;
      }
      setState(() {
        _autofillOffer = (host: offer.host, url: offer.url, entries: entries);
      });
    } catch (_) {
    } finally {
      _passwordPromptOpen = false;
    }
  }

  void _clearSaveLoginOffer() {
    _saveLoginOfferTimer?.cancel();
    _saveLoginOfferTimer = null;
    _saveLoginOffer = null;
  }

  /// Chrome-style save/update offer after a login form submit. The typed
  /// pair is read once from the submitted page, kept only in memory, and
  /// persisted solely when the user taps Save/Update on the non-modal bar.
  Future<void> _maybeOfferSaveLogin(
    String url,
    InAppWebViewController ctrl,
  ) async {
    if (!mounted || _isIncognitoActive) return;
    if (!PasswordFillPolicy.isEligibleHttpsOrigin(url)) return;
    final host = PasswordFillPolicy.canonicalOriginHost(url);
    if (host == null || host.isEmpty) return;
    final now = DateTime.now();
    if (_lastLoginSubmitHost == host &&
        _lastLoginSubmitAt != null &&
        now.difference(_lastLoginSubmitAt!) < const Duration(seconds: 5)) {
      return;
    }
    _lastLoginSubmitHost = host;
    _lastLoginSubmitAt = now;
    try {
      if (await passwordService.isNeverSaveOrigin(url)) return;
      final result = await ctrl.evaluateJavascript(
        source: PasswordFillPolicy.buildReadCurrentLoginScript(),
      );
      final map = _asStringMap(result);
      final username = map?['username']?.toString().trim() ?? '';
      final password = map?['password']?.toString() ?? '';
      if (username.isEmpty || password.isEmpty) return;
      String? savedForUser;
      if (passwordService.isUnlocked) {
        final entries = await passwordService.getForVerifiedHttpsOrigin(url);
        for (final e in entries) {
          if (e.username != username) continue;
          if (savedForUser == null ||
              PasswordFillPolicy.matchesExactOrigin(
                entryUrl: e.url,
                entryDomain: e.domain,
                pageUrl: url,
              )) {
            savedForUser = e.password;
          }
        }
      }
      final kind = PasswordFillPolicy.decideSaveOffer(
        neverSave: false,
        username: username,
        password: password,
        savedPasswordForUsername: savedForUser,
      );
      if (kind == SaveLoginOfferKind.none) return;
      if (!mounted) return;
      _clearSaveLoginOffer();
      setState(() {
        _saveLoginOffer = (
          host: host,
          url: url,
          username: username,
          password: password,
          kind: kind,
        );
      });
      _saveLoginOfferTimer = Timer(const Duration(seconds: 60), () {
        if (mounted) setState(() => _saveLoginOffer = null);
      });
    } catch (_) {}
  }

  Future<void> _saveLoginFromOffer() async {
    final offer = _saveLoginOffer;
    if (offer == null) return;
    if (!await _ensurePasswordSession()) {
      _showToast('Unlock cancelled');
      return;
    }
    try {
      await passwordService.save(offer.url, offer.username, offer.password);
      if (!mounted) return;
      setState(_clearSaveLoginOffer);
      _showToast(
        offer.kind == SaveLoginOfferKind.update
            ? 'Password updated for ${offer.host}'
            : 'Login saved for ${offer.host}',
      );
    } catch (_) {
      _showToast('Could not save login');
    }
  }

  Widget _buildSaveLoginBar(
    ({String host, String url, String username, String password, SaveLoginOfferKind kind})
        offer,
  ) {
    final c = MakawColors.of(context);
    final isUpdate = offer.kind == SaveLoginOfferKind.update;
    return Material(
      elevation: 6,
      color: c.surface,
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
        child: Row(
          children: [
            Icon(Icons.key_rounded, color: c.accent, size: 18),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                isUpdate
                    ? 'Update saved password for ${offer.host}?'
                    : 'Save login for ${offer.host}?',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: c.textPrimary,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            TextButton(
              onPressed: _saveLoginFromOffer,
              child: Text(isUpdate ? 'Update' : 'Save'),
            ),
            TextButton(
              onPressed: () async {
                await passwordService.addNeverSaveOrigin(offer.url);
                if (!mounted) return;
                setState(_clearSaveLoginOffer);
                _showToast('Never save for ${offer.host}');
              },
              child: const Text('Never'),
            ),
            IconButton(
              visualDensity: VisualDensity.compact,
              icon: Icon(Icons.close_rounded, size: 18, color: c.textMuted),
              tooltip: 'Dismiss save suggestion',
              onPressed: () => setState(_clearSaveLoginOffer),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _fillSavedLogin(PasswordEntry entry) async {
    final offer = _autofillOffer;
    final ctrl = _activeWebview;
    if (offer == null || ctrl == null) return;
    final currentHost =
        PasswordFillPolicy.canonicalOriginHost(_activeTab.url);
    if (currentHost == null || currentHost != offer.host) {
      if (mounted) setState(() => _autofillOffer = null);
      _showToast('Page changed; tap the login field again');
      return;
    }
    if (mounted) setState(() => _autofillOffer = null);
    final result = await ctrl.evaluateJavascript(
      source: PasswordFillPolicy.buildUserInitiatedFillScript(
        username: entry.username,
        password: entry.password,
      ),
    );
    _showToast(_passwordFillResultMessage(result, offer.host));
  }

  Widget _buildAutofillOfferChip(
    ({String host, String url, List<PasswordEntry> entries}) offer,
  ) {
    final c = MakawColors.of(context);
    return Material(
      elevation: 6,
      color: c.surface,
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
        child: Row(
          children: [
            Icon(Icons.key_rounded, color: c.accent, size: 18),
            const SizedBox(width: 8),
            Expanded(
              child: Wrap(
                spacing: 6,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    'Saved login for ${offer.host}',
                    style: TextStyle(
                      color: c.textPrimary,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (offer.entries.isEmpty)
                    ActionChip(
                      visualDensity: VisualDensity.compact,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      avatar: const Icon(Icons.fingerprint_rounded, size: 16),
                      label: const Text(
                        'Unlock to fill',
                        style: TextStyle(fontSize: 11.5),
                      ),
                      onPressed: _unlockPasswordsThenOffer,
                    ),
                  for (final entry in offer.entries)
                    ActionChip(
                      visualDensity: VisualDensity.compact,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      label: Text(
                        entry.username.isEmpty ? 'Fill' : entry.username,
                        style: TextStyle(color: c.textPrimary, fontSize: 11.5),
                      ),
                      onPressed: () => _fillSavedLogin(entry),
                    ),
                ],
              ),
            ),
            IconButton(
              visualDensity: VisualDensity.compact,
              icon: Icon(Icons.close_rounded, size: 18, color: c.textMuted),
              tooltip: 'Dismiss saved login suggestion',
              onPressed: () => setState(() => _autofillOffer = null),
            ),
          ],
        ),
      ),
    );
  }

  // ─── Browser Content ──────────────────────────────────────────────────────

  Widget _buildBrowserContent() {
    final c = MakawColors.of(context);
    final showDesktopChrome = _usesDesktopBrowser && !_isFullscreen && !_isRootHomeSurface;
    Widget surface = _isBrowserNewTab
        ? ColoredBox(color: _isIncognitoActive ? kIncognitoBg : c.bg, child: _buildBrowserNewTabSurface())
        : _buildBrowsingSurface();
    // Populated tabs stay mounted under every browser sub-surface:
    // switching newTab/browsing never destroys/recreates platform views.
    // Previously each sub-view swap unmounted the InAppWebView stack,
    // churning the inappwebview_windows text-input client and crashing at boot
    // with the "view ID is null" attach storm. Overlays must be opaque.
    //
    // NOTE: the new-tab surface intentionally does NOT get the
    // desktop max-width wrapper here. A LayoutBuilder + Align + ConstrainedBox
    // layered under/over the stacked platform webview feeds it unbounded
    // constraints during size negotiation and recurses forever (Flutter
    // layout stack overflow on Windows).
    final host = Stack(
      children: [
        _buildWebviewArea(),
        surface,
      ],
    );
    if (_usesDesktopBrowser) {
      return CallbackShortcuts(
        bindings: !showDesktopChrome ? const {} : {
          const SingleActivator(LogicalKeyboardKey.keyL, control: true): _focusUrlBar,
          const SingleActivator(LogicalKeyboardKey.keyD, alt: true): _focusUrlBar,
          const SingleActivator(LogicalKeyboardKey.keyT, control: true): () => _createBrowserTab(incognito: _isIncognitoActive),
          const SingleActivator(LogicalKeyboardKey.keyW, control: true): _closeActiveTab,
          const SingleActivator(LogicalKeyboardKey.tab, control: true): () => _stepTab(1),
          const SingleActivator(LogicalKeyboardKey.tab, control: true, shift: true): () => _stepTab(-1),
          const SingleActivator(LogicalKeyboardKey.keyR, control: true): _reloadActiveTab,
          const SingleActivator(LogicalKeyboardKey.f5): _reloadActiveTab,
          const SingleActivator(LogicalKeyboardKey.arrowLeft, alt: true): _goBackActiveTab,
          const SingleActivator(LogicalKeyboardKey.arrowRight, alt: true): _goForwardActiveTab,
        },
        child: Focus(
          child: Column(
            children: [
              if (showDesktopChrome) _buildDesktopTabStrip(),
              if (showDesktopChrome) _chromeProgressBar(),
              Expanded(child: host),
            ],
          ),
        ),
      );
    }
    return host;
  }

  /// Desktop-only horizontal tab strip (Chrome/Edge style). Hidden on mobile.
  Widget _buildDesktopTabStrip() {
    final c = MakawColors.of(context);
    final inc = _isIncognitoActive;
    final bg = inc ? kIncognitoBg : (c.isDark ? const Color(0xFF0B1120) : const Color(0xFFE2E8F0));
    final hairline = inc ? kIncognitoInput : c.border;
    return SizedBox(
      height: 40,
      child: Stack(
        children: [
          Positioned.fill(child: Container(color: bg)),
          // Chrome hairline below the tab strip; the ACTIVE tab breaks it and
          // flows into the page beneath.
          Positioned(
            left: 0,
            right: 0,
            bottom: 1,
            child: Container(height: 1, color: hairline),
          ),
          Positioned.fill(
            child: Row(
              children: [
                Expanded(
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.only(left: 6, right: 2),
                    children: [
                      for (final tab in _browserTabs.where((t) => t.incognito == _isIncognitoActive)) _buildDesktopTabChip(tab),
                    ],
                  ),
                ),
                IconButton(
                  icon: Icon(Icons.add_rounded, color: inc ? kIncognitoAccent : c.textMuted, size: 20),
                  tooltip: 'New tab',
                  onPressed: () => _createBrowserTab(incognito: _isIncognitoActive),
                ),
                const SizedBox(width: 4),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Thin Chrome-style loading bar under the tab strip.
  Widget _chromeProgressBar() {
    final p = (_tabProgress[_activeBrowserTabId] ?? 0) / 100.0;
    final loading = p > 0 && p < 1;
    return SizedBox(
      height: 2,
      width: double.infinity,
      child: loading
          ? LinearProgressIndicator(
              value: p,
              minHeight: 2,
              backgroundColor: Colors.transparent,
              valueColor: const AlwaysStoppedAnimation<Color>(kAccentTeal),
            )
          : null,
    );
  }

Widget _buildDesktopTabChip(BrowserTab tab) {
    final c = MakawColors.of(context);
    final active = tab.id == _activeBrowserTabId;
    final inc = _isIncognitoActive;
    // Active tab flows into the page below (Chrome behavior): full strip height,
    // content-colored, no bottom rounding, breaks the hairline underneath it.
    final topPad = active ? 0.0 : 4.0;
    final fg = inc ? Colors.white : c.textPrimary;
    final tabBg = active
        ? (inc ? kIncognitoBg : c.bg)
        : (inc ? kIncognitoInput : (c.isDark ? const Color(0xFF16263F) : const Color(0xFFCBD5E1)));
    return Padding(
      padding: EdgeInsets.only(top: topPad, right: 4),
      child: InkWell(
        borderRadius: BorderRadius.vertical(top: Radius.circular(10)),
        onTap: () => _switchBrowserTab(tab.id),
        child: Container(
          width: 200,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: tabBg,
            borderRadius: BorderRadius.vertical(top: Radius.circular(10)),
          ),
          child: Row(
            children: [
              Icon(
                inc ? Icons.visibility_off : (tab.url.isEmpty ? Icons.add_rounded : Icons.public_rounded),
                size: 13,
                color: inc ? kIncognitoAccent : c.textMuted,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  tab.title.isEmpty ? (tab.url.isEmpty ? 'New Tab' : _cleanDisplayUrl(tab.url)) : tab.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: fg, fontSize: 12),
                ),
              ),
TappableIcon(
                icon: Icons.close_rounded,
                iconSize: 14,
                color: inc ? Colors.white54 : c.textSubtle,
                onTap: () => _closeBrowserTab(tab.id),
                tooltip: 'Close tab',
                target: 30,
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// In-place New Tab surface (idle / focused / typing).
  Widget _buildBrowserNewTabSurface() {
    if (_isIncognitoActive) return KeyedSubtree(key: ValueKey(_activeBrowserTabId), child: _buildIncognitoLandingPage());
    return BrowserNewTabView(
      key: ValueKey(_activeBrowserTabId),
      onOpenMenu: _showEllipsisMenu,
      onShowTabs: _showTabSwitcher,
      onNewTab: () => _createBrowserTab(incognito: _isIncognitoActive),
      onGoHome: _goToMakawHome,
      onNavigate: _navigateOrOpenNewTab,
      onOpenBookmarks: _showBookmarksDialog,
      onEditShortcuts: _showEditShortcutsDialog,
      autofocus: _tabs.inputRequested,
      focusRequest: _landingFocusRequest,
      trace: _tabTraces[_activeBrowserTabId],
      newsFeedService: _newsService,
      recentPages: _browserHistory
          .take(4)
          .map((e) => RecentPageItem(
                title: (e['title'] as String? ?? e['url'] as String? ?? '').toString(),
                url: (e['url'] as String? ?? '').toString(),
                visitedAt: DateTime.tryParse(e['time'] as String? ?? '') ?? DateTime.now(),
              ))
          .toList(),
      shortcuts: _shortcuts,
      savedLogins: _savedLoginMaps(),
      tabCount: _currentModeTabCount,
      isDesktop: _usesDesktopBrowser,
    );
  }

  /// Schedules the next automatic retry for a failed main-frame load with
  /// exponential backoff (2s → 60s, max 5). The timer only fires while the
  /// tab still shows the error for the same URL; success, manual retry,
  /// navigation away, or pressing Stop cancels it.
  void _scheduleAutoReload(
    int tabId,
    String url,
    InAppWebViewController ctrl,
  ) {
    if (url.isEmpty || url == 'about:blank') return;
    final attempt = (_autoReloadAttempts[tabId] ?? 0) + 1;
    final delay = BrowserAutoReloadPolicy.delayForAttempt(attempt);
    if (delay == null) return;
    _autoReloadAttempts[tabId] = attempt;
    _autoReloadUrls[tabId] = url;
    _autoReloadTimers[tabId]?.cancel();
    _autoReloadTimers[tabId] = Timer(delay, () async {
      _autoReloadTimers.remove(tabId);
      if (!mounted) return;
      if (_tabErrorUrls[tabId] != url) return;
      try {
        await ctrl.loadUrl(urlRequest: URLRequest(url: WebUri(url)));
      } catch (_) {}
    });
    if (mounted && tabId == _activeBrowserTabId) setState(() {});
  }

  void _cancelAutoReload(int tabId) {
    _autoReloadTimers.remove(tabId)?.cancel();
    _autoReloadAttempts.remove(tabId);
    _autoReloadUrls.remove(tabId);
    if (mounted && tabId == _activeBrowserTabId) setState(() {});
  }

  String? _autoRetryLabelFor(int tabId) {
    final attempt = _autoReloadAttempts[tabId] ?? 0;
    if (attempt == 0 || !_autoReloadTimers.containsKey(tabId)) return null;
    final delay = BrowserAutoReloadPolicy.delayForAttempt(attempt);
    if (delay == null) return null;
    return 'Retrying automatically in ${delay.inSeconds}s '
        '(attempt $attempt/${BrowserAutoReloadPolicy.maxAttempts}) '
        '— Makaw will reload when the site comes back';
  }

  /// Retries the failed page load: clears the error state then reloads.
  void _retryActiveTab() {
    _cancelAutoReload(_activeBrowserTabId);
    final id = _activeBrowserTabId;
    final failed = _tabErrorUrls[id];
    setState(() {
      _tabErrorUrls.remove(id);
      _tabErrorMessages.remove(id);
      _tabProgress[id] = 0;
    });
    if (failed != null) {
      _tabNavigation.commit(_activeTab, failed);
    } else {
      _activeWebview?.reload().catchError((_) {});
    }
  }

  /// Live browsing surface: header + webview + suggestions + mini player.
  Widget _buildBrowsingSurface() {
    final showHome = _showHomeScreen;
    final progress = _tabProgress[_activeBrowserTabId] ?? 0;
    final isTypeView = _viewMode == ViewMode.typeView;
    final activeId = _activeBrowserTabId;
    final tab = _activeBrowserTab;
    final isLoading = !showHome && !isTypeView && progress > 0 && progress < 100;

    // The Makaw Root Portal is the parent of the whole Makaw ecosystem and
    // tools. It must render fully standalone — no browser header, dock, or
    // progress chrome around it. Its own footer menu (mobile bottom nav)
    // is the portal's dedicated menu.
    // The tab webviews stay mounted beneath it: home is an OPAQUE overlay, so
    // navigations never destroy/recreate platform views. Unmounting+remounting
    // them on every surface transition churns the inappwebview text-input
    // client and crashes on Windows ("view ID is null" attach storm).
    if (_isRootHomeSurface) {
      return _buildHomeContent();
    }

    return Column(
      children: [
        if (!_isFullscreen && !_isRootHomeSurface) _buildBrowserHeader(),
        Expanded(
          child: BrowserActivePage(
            progress: progress / 100.0,
            isLoading: isLoading,
            hasError: _tabErrorMessages.containsKey(activeId),
            failedUrl: _tabErrorUrls[activeId] ?? tab.url,
            errorMessage: _tabErrorMessages[activeId] ?? '',
            autoRetryLabel: _autoRetryLabelFor(activeId),
            onCancelAutoRetry: () => _cancelAutoReload(activeId),
            mediaCount: _pendingMedia.length,
            tabCount: _currentModeTabCount,
            showDock: _effectiveMobileDockVisible,
            canGoBack: tab.canGoBack,
            canGoForward: tab.canGoForward,
            onBack: () => _activeWebview?.goBack(),
            onForward: () => _activeWebview?.goForward(),
            onHome: _goToMakawHome,
            onTabs: _showTabSwitcher,
            onMenu: _showEllipsisMenu,
            onStop: () => _activeWebview?.stopLoading(),
            onReload: _retryActiveTab,
            onMediaTap: () => _showMediaSnifferPage(tab),
            onAi: _showBrowserAiMode,
            showCaptchaNote: _isGoogleCaptchaUrl(tab.url),
            child: Stack(
              children: [
                if (showHome && !isTypeView) _buildBrowserNewTabSurface(),
                if (isTypeView) _buildTypeView(),
              ],
            ),
          ),
        ),
      ],
    );
  }


  Widget _buildWebviewArea() {
    return Container(
      color: _isIncognitoActive ? const Color(0xFF0F172A) : Colors.white,
      padding: BrowserViewportMetrics.computeWebViewPadding(
        isFullscreen: _isFullscreen,
        isRootHomeSurface: _isRootHomeSurface,
        isBrowsing: _viewMode == ViewMode.browsing,
        isDesktop: _usesDesktopBrowser,
        showDock: _effectiveMobileDockVisible,
      ),
      child: Stack(
        children: [
          TabViewport<InAppWebViewController>(
            tabs: _browserTabs,
            visibleId: _viewMode == ViewMode.browsing ? _activeBrowserTabId : 0,
            navigation: _tabNavigation,
            buildView: _buildTabWebView,
            maxMountedViews: _usesDesktopBrowser ? 8 : 4,
            retireDelay: const Duration(milliseconds: 160),
            onPauseView: (ctrl) {
              if (!kIsWeb && Platform.isAndroid) {
                unawaited(ctrl.pause().catchError((_) {}));
              }
            },
            onResumeView: (ctrl) {
              if (!kIsWeb && Platform.isAndroid) {
                unawaited(ctrl.resume().catchError((_) {}));
              }
            },
          ),
          if (_isFullscreen)
            Positioned(
              top: 12,
              right: 16,
              child: FloatingActionButton(
                mini: true,
                backgroundColor: Colors.black87,
                onPressed: () {
                  _activeWebview?.evaluateJavascript(source: 'document.exitFullscreen();');
                },
                child: Icon(Icons.fullscreen_exit, color: Colors.white, size: 20),
              ),
            ),
          if (_autofillOffer != null &&
              _viewMode == ViewMode.browsing &&
              !_isIncognitoActive &&
              !_isFullscreen &&
              PasswordFillPolicy.canonicalOriginHost(_activeTab.url) ==
                  _autofillOffer!.host)
            Positioned(
              top: 10,
              left: 12,
              right: 12,
              child: _buildAutofillOfferChip(_autofillOffer!),
            ),
          if (_saveLoginOffer != null &&
              _viewMode == ViewMode.browsing &&
              !_isIncognitoActive &&
              !_isFullscreen &&
              PasswordFillPolicy.canonicalOriginHost(_activeTab.url) ==
                  _saveLoginOffer!.host)
            Positioned(
              left: 12,
              right: 12,
              bottom: 12,
              child: _buildSaveLoginBar(_saveLoginOffer!),
            ),
        ],
      ),
    );
  }

  void _goHome() {
    _goToMakawHome();
  }

  /// Home → Private tile: authenticate (PV3), then open the Private Vault
  /// tool. The Vault exists even when empty, so this never depends on private
  /// content already being present.
  Future<void> _openPrivateFolder() async {
    if (!mounted) return;
    final ok = await showPrivacyGate(context);
    if (!ok || !mounted) return;
    final vault = _vaultService;
    if (vault == null) {
      _showToast('Vault is not ready yet');
      return;
    }
    _scheduleNavigation(() {
      if (!mounted) return;
      Navigator.of(context).push(_fastToolRoute(VaultPage(
        service: vault,
        onOpenFile: (path) async {
          _openFile(path, isPrivate: true);
        },
        onEntriesRestored: _handleVaultRestored,
        onEntriesRemoved: _handleVaultRemoved,
      )));
    });
  }

  /// After Vault entries are restored to public storage: refresh libraries,
  /// recents and the OS media index so restored files join the general
  /// population immediately.
  Future<void> _handleVaultRestored(List<String> paths) async {
    if (paths.isEmpty) return;
    await MediaScanner.scan(paths);
    var documentsChanged = false;
    for (final path in paths) {
      final lower = path.toLowerCase();
      if (const ['.mp4', '.mkv', '.webm', '.avi', '.mov', '.flv', '.wmv', '.3gp', '.m4v', '.ts']
          .any(lower.endsWith)) {
        _videoService.registerNewDownload(path);
      } else if (const ['.mp3', '.flac', '.wav', '.ogg', '.aac', '.m4a', '.wma', '.opus']
          .any(lower.endsWith)) {
        _musicService.registerNewDownload(path);
      } else if (const ['.jpg', '.jpeg', '.png', '.gif', '.webp', '.bmp', '.heic', '.heif']
          .any(lower.endsWith)) {
        _imageService.markCatalogDirty();
      } else {
        documentsChanged = true;
      }
      await FileRecentsService.record(path);
    }
    if (documentsChanged) {
      await _documentService.scanAllDocuments();
    }
    unawaited(_imageService.reconcileIfDirty());
    if (mounted) unawaited(_loadHomeRecentFiles());
  }

  /// Keeps DownloadService's private history in sync when the Vault deletes
  /// entries, and drops removed paths from the OS media index.
  Future<void> _handleVaultRemoved(List<String> paths) async {
    if (paths.isEmpty) return;
    await _downloadManager?.forgetPrivateRecordsForPaths(paths);
    await MediaScanner.scan(paths);
  }

  Future<void> _goIncognitoNtp() async {
    if (!mounted) return;
    if (!privacyGateService.isUnlocked) {
      final ok = await showPrivacyGate(context);
      if (!ok || !mounted) return;
    }
    if (Navigator.of(context).canPop()) {
      Navigator.of(context).popUntil((r) => r.isFirst);
    }
    final existing = _browserTabs.where((t) => t.incognito).lastOrNull;
    if (existing != null) {
      setState(() {
        _currentView = 'browser';
        _tabs.select(existing.id);
        final landing = existing.isEmpty;
        _browserSubView = landing ? BrowserSubView.newTab : BrowserSubView.browsing;
        _viewMode = landing ? ViewMode.newTab : ViewMode.browsing;
      });
      _syncUrlController();
      return;
    }
    _currentView = 'browser';
    _createBrowserTab(incognito: true);
  }

  void _goToMakawHome() {
    if (!mounted) return;
    unawaited(_loadHomeRecentFiles());
    _lastRestorableWorkspace = 'home';
    _scheduleSaveSession();
    if (Navigator.of(context).canPop()) {
      Navigator.of(context).popUntil((r) => r.isFirst);
    }
    setState(() {
      _currentView = 'browser';
      _viewMode = ViewMode.home;
      _browserSubView = BrowserSubView.browsing;
      _urlController.clear();
      _searchSuggestions = [];
      _suggestions = [];
    });
  }

  /// Opens the regular Browser directly — last regular session tab or New Tab
  /// page, never hijacked by an open Incognito tab and never a legacy Hub.
  void _openBrowserTab() {
    if (!mounted) return;
    if (Navigator.of(context).canPop()) {
      Navigator.of(context).popUntil((r) => r.isFirst);
    }
    final regularTab = _activeTab.incognito
        ? _browserTabs.where((t) => !t.incognito).lastOrNull
        : _activeBrowserTab;
    if (regularTab == null) {
      _currentView = 'browser';
      _createBrowserTab(incognito: false, focusInput: false);
      return;
    }
    setState(() {
      _currentView = 'browser';
      if (_activeBrowserTabId != regularTab.id) {
        _tabs.select(regularTab.id);
      }
      if (regularTab.url.isEmpty || regularTab.url == 'about:blank') {
        _tabs.clearInputRequest();
        _browserSubView = BrowserSubView.newTab;
        _viewMode = ViewMode.newTab;
        _urlController.clear();
      } else {
        _browserSubView = BrowserSubView.browsing;
        _viewMode = ViewMode.browsing;
      }
      _searchSuggestions = [];
      _suggestions = [];
    });
    if (regularTab.url.isNotEmpty && regularTab.url != 'about:blank') {
      _syncUrlController();
    }
  }
  // ─── Home Screen ───────────────────────────────────────────────────────────

  Widget _buildHomeContent() {
    if (_showHomeScreen) _urlController.clear();
    // ─── Makaw Root Portal: full-bleed master launcher canvas (no footer) ───
    // Never hijacked by _isIncognitoActive: Private Browsing lives strictly on
    // ViewMode.newTab / ViewMode.browsing so Back and Home always reach the
    // real Makaw Home portal cleanly.
    return MakawHomePortalPage(
      onNavigate: (route) => _switchToView(route),
      onOpenEcosystem: (id) => _openEcosystem(id),
      onOpenSearch: _openUniversalSearch,
      onOpenQrScanner: () => _scanQRCode(),
      onToggleIncognito: () => _goIncognitoNtp(),
      onOpenPrivateFolder: () => unawaited(_openPrivateFolder()),
      onOpenAiAssistant: () => _showAIChat(),
      onNewTab: _openBrowserTab,
      continueItems: _buildHomeContinueItems(),
      recentItems: _buildHomeRecentItems(),
      playerWidget: _buildHomePlayerWidget(),
      onClearContinue: _clearHomeContinueGroup,
      onClearRecent: _clearHomeRecentGroup,
      onDismissItem: _dismissHomeActivityItem,
      quickActionIds: _homeQuickActionIds,
      onQuickActionsChanged: (ids) {
        setState(() => _homeQuickActionIds = ids);
        unawaited(HomeQuickActionsStore.save(ids));
      },
    );
  }

  /// Normalizes a URL into a canonical host/site key (`www.example.com` -> `example.com`)
  /// so Home shows at most one newest entry per site across Continue & Recent.
  static String normalizeHomeSiteKey(String url) {
    final uri = Uri.tryParse(url.trim());
    if (uri != null && uri.host.isNotEmpty) {
      final host = uri.host.toLowerCase();
      return host.startsWith('www.') ? host.substring(4) : host;
    }
    return url.trim().toLowerCase();
  }

  /// Home "Continue" rail: only real in-progress state (playing song, last
  /// browsed page, last opened file). Nothing is shown when there is none.
  List<HomeActivityItem> _buildHomeContinueItems() {
    final items = <HomeActivityItem>[];
    final song = _musicService.currentSong;
    final showMusicWidget = song != null && !_miniPlayerDismissed;
    final activeOrLastVideo = _videoService.activeVideoPath ?? _videoService.lastInProgress;
    final showVideoWidget = !showMusicWidget &&
        activeOrLastVideo != null &&
        (_videoService.isVideoPlaying ||
            _homeClearState.isContinueAllowed(
              'video_tile_$activeOrLastVideo',
              _videoService.resumeUpdatedAt(activeOrLastVideo),
            ));

    if (song != null &&
        !showMusicWidget &&
        _homeClearState.isContinueAllowed('music_current', _lastMusicTrackChangedMs)) {
      final item = HomeActivityItem(
        id: 'music_current',
        title: song.displayTitle,
        subtitle:
            '${song.displayArtist} · ${_musicService.isPlaying ? 'Playing' : 'Paused'}',
        icon: Icons.music_note_rounded,
        accent: const Color(0xFFF87171),
        onTap: () => _switchToView('media'),
        onDismiss: () => _dismissHomeActivityItemById('music_current'),
      );
      items.add(item);
    }
    final inProgressVideo = _videoService.lastInProgress;
    if (inProgressVideo != null &&
        !_videoService.isPrivatePath(inProgressVideo) &&
        !showVideoWidget &&
        _homeClearState.isContinueAllowed(
          'video_$inProgressVideo',
          _videoService.resumeUpdatedAt(inProgressVideo),
        ) &&
        File(inProgressVideo).existsSync()) {
      final item = HomeActivityItem(
        id: 'video_$inProgressVideo',
        title: p.basename(inProgressVideo),
        subtitle:
            'Continue watching · ${_homeClock(_videoService.resumePosition(inProgressVideo))}',
        icon: Icons.movie_outlined,
        accent: const Color(0xFF818CF8),
        onTap: () => _openFile(inProgressVideo, fromHome: true),
        onDismiss: () => _dismissHomeActivityItemById('video_$inProgressVideo'),
      );
      items.add(item);
    }
    final hasVideoContinue = items.any((i) => i.id.startsWith('video_'));
    if (!hasVideoContinue && !showVideoWidget && _videoService.publicVideos.isNotEmpty) {
      final upNextSeries = VideoSeriesContinuityEngine.pickMostRecentUpNextSeries(
        _videoService.publicVideos,
        isCompleted: _videoService.isCompleted,
        hasResume: _videoService.hasResume,
        resumePositionMs: _videoService.resumePosition,
        resumeUpdatedAtMs: _videoService.resumeUpdatedAt,
        isPrivatePath: _videoService.isPrivatePath,
      );
      final upNext = upNextSeries?.upNext;
      if (upNext != null && File(upNext.video.filePath).existsSync()) {
        var latestTs = 0;
        for (final season in upNextSeries!.seasons) {
          for (final ep in season.episodes) {
            final ts = _videoService.resumeUpdatedAt(ep.video.filePath);
            if (ts > latestTs) latestTs = ts;
          }
        }
        final id = 'video_upnext_${upNext.video.filePath}';
        if (_homeClearState.isContinueAllowed(id, latestTs)) {
          items.add(
            HomeActivityItem(
              id: id,
              title: '${upNextSeries.displayName} · ${upNext.episodeCode}',
              subtitle: 'Up next · Local series',
              icon: Icons.play_circle_fill_rounded,
              accent: const Color(0xFF818CF8),
              onTap: () => _openFile(upNext.video.filePath, fromHome: true),
              onDismiss: () => _dismissHomeActivityItemById(id),
            ),
          );
        }
      }
    }
    if (_browserHistory.isNotEmpty) {
      for (final entry in _browserHistory) {
        final url = entry['url']?.toString() ?? '';
        final title = entry['title']?.toString() ?? '';
        final ts = DateTime.tryParse(entry['time']?.toString() ?? '')?.millisecondsSinceEpoch;
        final id = 'browser_$url';
        if (url.isNotEmpty && _homeClearState.isContinueAllowed(id, ts)) {
          final item = HomeActivityItem(
            id: id,
            title: title.isEmpty ? url : title,
            subtitle: 'Continue browsing',
            icon: Icons.language_rounded,
            accent: const Color(0xFF38BDF8),
            onTap: () => _navigateInCurrentTab(url),
            onDismiss: () => _dismissHomeActivityItemById(id),
            secondaryActionLabel: 'View Compass (Browser) history',
            secondaryActionIcon: Icons.history_rounded,
            onSecondaryAction: () => _switchToView('history'),
          );
          items.add(item);
          break;
        }
      }
    }
    if (_homeRecentFiles.isNotEmpty) {
      for (final file in _homeRecentFiles) {
        final existsAsFile = File(file.path).existsSync();
        final existsAsDir = !existsAsFile && Directory(file.path).existsSync();
        if (!existsAsFile && !existsAsDir) continue;
        final id = 'file_${file.path}';
        final ts = file.lastOpened.millisecondsSinceEpoch;
        if (_homeClearState.isContinueAllowed(id, ts)) {
          final name = file.name ?? p.basename(file.path);
          final meta = _recentFileMeta(file.path, existsAsDir, file.lastOpened);
          final item = HomeActivityItem(
            id: id,
            title: name,
            subtitle: meta.$3,
            icon: meta.$1,
            accent: meta.$2,
            onTap: () => existsAsDir
                ? _openFileExplorerAt(file.path, fromHome: true)
                : _openFile(file.path, fromHome: true),
            onDismiss: () => _dismissHomeActivityItemById(id),
          );
          items.add(item);
          break;
        }
      }
    }
    return items;
  }

  (IconData, Color, String) _recentFileMeta(String path, bool isDir, DateTime? lastOpened) {
    final ago = lastOpened != null ? _homeAgo(lastOpened.toIso8601String()) : 'recent';
    if (isDir) return (Icons.folder_outlined, const Color(0xFF34D399), 'Folder · $ago');
    final ext = DocumentFormatRegistry.normalizeExtension(path);
    final label = ext.isNotEmpty && ext.length <= 8 ? ext.toUpperCase() : 'FILE';
    if (['mp4', 'mkv', 'webm', 'avi', 'mov', 'flv', 'wmv', '3gp'].contains(ext)) {
      return (Icons.movie_outlined, const Color(0xFF818CF8), '$label · $ago');
    }
    if (['mp3', 'wav', 'aac', 'flac', 'ogg', 'm4a', 'wma', 'opus'].contains(ext)) {
      return (Icons.audio_file_rounded, const Color(0xFFF472B6), '$label · $ago');
    }
    if (['zip', 'rar', 'tar', 'gz', 'tgz', 'bz2', 'xz', '7z'].contains(ext)) {
      return (Icons.folder_zip_outlined, const Color(0xFFFB923C), '$label Archive · $ago');
    }
    if (['jpg', 'jpeg', 'png', 'gif', 'webp', 'bmp'].contains(ext)) {
      return (Icons.image_outlined, const Color(0xFF22D3EE), '$label · $ago');
    }
    if (DocumentFormatRegistry.isSupportedExtension(ext)) {
      final spec = DocumentFormatRegistry.specFor(ext);
      final icon = switch (spec.family) {
        DocumentFamily.booksComics => ext == 'pdf' ? Icons.picture_as_pdf_rounded : Icons.menu_book_rounded,
        DocumentFamily.docsNotes => Icons.article_outlined,
        DocumentFamily.sheetsData => Icons.table_chart_outlined,
        DocumentFamily.slides => Icons.slideshow_rounded,
        DocumentFamily.markupTech => Icons.code_rounded,
        DocumentFamily.mailPim => Icons.mail_outline_rounded,
        DocumentFamily.vectorCad => Icons.architecture_rounded,
      };
      return (icon, Color(spec.accentHex), '$label · $ago');
    }
    return (Icons.description_outlined, const Color(0xFF34D399), '$label · $ago');
  }

  /// Home "Recent" list: recent files plus recently visited pages (excluding
  /// the site/file already surfaced under Continue or active Home player cards).
  List<HomeActivityItem> _buildHomeRecentItems() {
    final items = <HomeActivityItem>[];
    final seenFilePaths = <String>{};

    // Exclude active Home player or Continue file/video items from Recent so
    // the Home projection never shows duplicate cards across rails.
    final activeSong = _musicService.currentSong;
    if (activeSong != null && !_miniPlayerDismissed) {
      seenFilePaths.add(activeSong.filePath.replaceAll('\\', '/').toLowerCase());
    }
    final activeOrLastVideo = _videoService.activeVideoPath ?? _videoService.lastInProgress;
    if (activeOrLastVideo != null) {
      final hasLiveVideo = _videoService.isVideoPlaying ||
          _homeClearState.isContinueAllowed(
            'video_tile_$activeOrLastVideo',
            _videoService.resumeUpdatedAt(activeOrLastVideo),
          ) ||
          _homeClearState.isContinueAllowed(
            'video_$activeOrLastVideo',
            _videoService.resumeUpdatedAt(activeOrLastVideo),
          );
      if (hasLiveVideo) {
        seenFilePaths.add(activeOrLastVideo.replaceAll('\\', '/').toLowerCase());
      }
    }
    for (final file in _homeRecentFiles) {
      final existsAsFile = File(file.path).existsSync();
      final existsAsDir = !existsAsFile && Directory(file.path).existsSync();
      if (!existsAsFile && !existsAsDir) continue;
      if (_homeClearState.isContinueAllowed('file_${file.path}', file.lastOpened.millisecondsSinceEpoch)) {
        seenFilePaths.add(file.path.replaceAll('\\', '/').toLowerCase());
        break;
      }
    }

    for (final file in _homeRecentFiles) {
      final existsAsFile = File(file.path).existsSync();
      final existsAsDir = !existsAsFile && Directory(file.path).existsSync();
      if (!existsAsFile && !existsAsDir) continue;
      if (_videoService.isPrivatePath(file.path)) continue;
      final norm = file.path.replaceAll('\\', '/').toLowerCase();
      if (!seenFilePaths.add(norm)) continue;
      final id = 'recent_file_${file.path}';
      final ts = file.lastOpened.millisecondsSinceEpoch;
      if (!_homeClearState.isRecentAllowed(
        id,
        ts,
        linkedContinueId: 'file_${file.path}',
      )) {
        continue;
      }
      final name = file.name ?? p.basename(file.path);
      final meta = _recentFileMeta(file.path, existsAsDir, file.lastOpened);
      final item = HomeActivityItem(
        id: id,
        title: name,
        subtitle: meta.$3,
        icon: meta.$1,
        accent: meta.$2,
        onTap: () => existsAsDir
            ? _openFileExplorerAt(file.path, fromHome: true)
            : _openFile(file.path, fromHome: true),
        onDismiss: () => _dismissHomeActivityItemById(id),
      );
      items.add(item);
      if (items.length >= 4) break;
    }
    // Skip the site already surfaced under Continue.
    String? continueUrl;
    for (final entry in _browserHistory) {
      final url = entry['url']?.toString() ?? '';
      if (url.isEmpty) continue;
      final ts = DateTime.tryParse(entry['time']?.toString() ?? '')?.millisecondsSinceEpoch;
      if (_homeClearState.isContinueAllowed('browser_$url', ts)) {
        continueUrl = url;
        break;
      }
    }
    final seenSites = <String>{
      if (continueUrl != null) normalizeHomeSiteKey(continueUrl),
    };
    var historyCount = 0;
    for (final entry in _browserHistory) {
      final url = entry['url']?.toString() ?? '';
      if (url.isEmpty || url == continueUrl) continue;

      // Deduplicate by normalized site host across both Continue and Recent;
      // full visit history remains intact in Browser History.
      final siteKey = normalizeHomeSiteKey(url);
      if (!seenSites.add(siteKey)) continue;

      final id = 'recent_browser_$url';
      final ts = DateTime.tryParse(entry['time']?.toString() ?? '')?.millisecondsSinceEpoch;
      if (!_homeClearState.isRecentAllowed(
        id,
        ts,
        linkedContinueId: 'browser_$url',
      )) {
        continue;
      }
      final title = entry['title']?.toString() ?? '';
      final item = HomeActivityItem(
        id: id,
        title: title.isEmpty ? url : title,
        subtitle: 'Compass (Browser) · ${_homeAgo(entry['time']?.toString())}',
        icon: Icons.public_rounded,
        accent: const Color(0xFF38BDF8),
        onTap: () => _navigateInCurrentTab(url),
        onDismiss: () => _dismissHomeActivityItemById(id),
        secondaryActionLabel: 'View browser history',
        secondaryActionIcon: Icons.history_rounded,
        onSecondaryAction: () => _switchToView('history'),
      );
      items.add(item);
      historyCount++;
      if (historyCount >= 4) break;
    }
    return items;
  }

  void _dismissHomeActivityItemById(String id) {
    setState(() {
      _homeClearState.dismissItem(id);
    });
    _persistDismissedHomeItems();
  }

  void _dismissHomeActivityItem(HomeActivityItem item) {
    _dismissHomeActivityItemById(item.id.isNotEmpty ? item.id : item.title);
  }

  void _clearHomeContinueGroup() {
    setState(() {
      _homeClearState.clearContinue(
        nowMs: DateTime.now().millisecondsSinceEpoch,
        activeVideoPaths: _videoService.resumePaths,
        hasMusic: _musicService.currentSong != null,
      );
      _miniPlayerDismissed = true;
    });
    _persistDismissedHomeItems();
  }

  void _clearHomeRecentGroup() {
    setState(() {
      _homeClearState.clearRecent(nowMs: DateTime.now().millisecondsSinceEpoch);
    });
    _persistDismissedHomeItems();
  }

  String _homeClock(int ms) {
    final total = ms ~/ 1000;
    final h = total ~/ 3600;
    final m = (total % 3600) ~/ 60;
    final s = total % 60;
    final mm = m.toString().padLeft(2, '0');
    final ss = s.toString().padLeft(2, '0');
    return h > 0 ? '$h:$mm:$ss' : '$mm:$ss';
  }

  String _homeAgo(String? iso) {
    if (iso == null) return 'recently';
    final t = DateTime.tryParse(iso);
    if (t == null) return 'recently';
    final diff = DateTime.now().difference(t);
    if (diff.inMinutes < 1) return 'just now';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    if (diff.inHours < 24) return '${diff.inHours}h ago';
    return '${diff.inDays}d ago';
  }

  Future<void> _loadHomeRecentFiles() async {
    try {
      final recents = await FileRecentsService.getRecents(limit: 20);
      if (!mounted) return;
      final seen = <String>{};
      final deduped = <FileRecent>[];
      for (final r in recents) {
        final norm = r.path.replaceAll('\\', '/').toLowerCase();
        if (seen.add(norm)) {
          deduped.add(r);
        }
      }
      setState(() => _homeRecentFiles = deduped);
    } catch (e) {
      debugPrint('MAKAW-HOME recents failed: $e');
    }
  }

  /// Opens the Universal Search & Command Palette — a distinct tools/files
  /// explorer surface (not the browser omnibox / NTP). Only an explicit "Search
  /// on the Web" action bridges into the browser.
  void _openUniversalSearch() {
    Navigator.of(context).push(
      PageRouteBuilder(
        opaque: true,
        transitionDuration: const Duration(milliseconds: 220),
        reverseTransitionDuration: const Duration(milliseconds: 160),
        pageBuilder: (_, __, ___) {
          return UniversalSearchPalette(
            songs: _musicService.allSongs,
            videos: _videoService.publicVideos,
            documents: _documentService.allDocuments,
            historyEntries: _browserHistory,
            onOpenTool: (view) {
              Navigator.of(context).pop();
              _switchToView(view);
            },
            onOpenFile: (path) {
              Navigator.of(context).pop();
              _openFileExplorerAt(path, fromHome: true);
            },
            onOpenUrl: (url) {
              Navigator.of(context).pop();
              _navigateInCurrentTab(url);
            },
            onPlaySong: (song) {
              Navigator.of(context).pop();
              _musicService.playSongInfo(song);
              _switchToView('music');
            },
            onPlayVideo: (video) {
              Navigator.of(context).pop();
              _openFile(video.filePath, fromHome: true);
            },
            onSearchWeb: (term) {
              Navigator.of(context).pop();
              _navigateOrOpenNewTab(term);
            },
          );
        },
      ),
    );
  }

  /// Opens a file/folder result. For a file without [highlightFile], opens it
  /// directly in Makaw's viewer/player; for a folder (or when [highlightFile] is
  /// supplied), opens File Explorer inside that folder and scrolls directly to [highlightFile].
  void _openFileExplorerAt(
    String path, {
    String? highlightFile,
    bool autoOpen = false,
    bool fromHome = false,
  }) {
    if (highlightFile == null && File(path).existsSync()) {
      _openFile(path, fromHome: fromHome);
      return;
    }
    _pendingExplorerPath = Directory(path).existsSync() ? path : p.dirname(path);
    if (!SessionRestoreState.isSensitiveOrPrivatePath(_pendingExplorerPath)) {
      _lastExplorerPath = _pendingExplorerPath;
      _lastRestorableWorkspace = 'files';
    }
    _pendingExplorerHighlightPath = highlightFile ?? (File(path).existsSync() ? path : null);
    _pendingExplorerAutoOpen = autoOpen;
    _switchToView('files');
  }

  Widget _buildIncognitoLandingPage() {
    return SizedBox.expand(
      child: ColoredBox(
        color: kIncognitoBg,
        child: SafeArea(
          child: Column(
            children: [
              // Dedicated dark incognito header with navigation controls
              Container(
                height: 54,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                decoration: const BoxDecoration(
                  color: kIncognitoBg,
                  border: Border(bottom: BorderSide(color: Color(0xFF2B2C2F), width: 1)),
                ),
                child: Row(
                  children: [
                    IconButton(
                      icon: const Icon(Icons.arrow_back_rounded, color: Colors.white),
                      tooltip: 'Back',
                      onPressed: _goToMakawHome,
                    ),
                    const SizedBox(width: 4),
                    const Icon(Icons.visibility_off, color: kIncognitoAccent, size: 20),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text(
                        MakawBrand.incognito,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w600),
                      ),
                    ),
                    // Tab counter
                    InkWell(
                      onTap: _showTabSwitcher,
                      borderRadius: BorderRadius.circular(8),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                          color: kIncognitoInput,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.tab_rounded, color: Colors.white70, size: 16),
                            const SizedBox(width: 4),
                            Text(
                              '${_browserTabs.where((t) => t.incognito).length}',
                              style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    IconButton(
                      icon: const Icon(Icons.add_rounded, color: Colors.white),
                      tooltip: 'New Incognito tab',
                      onPressed: () => _createBrowserTab(incognito: true),
                    ),
                    IconButton(
                      icon: const Icon(Icons.more_vert_rounded, color: Colors.white),
                      tooltip: 'Menu',
                      onPressed: _showEllipsisMenu,
                    ),
                  ],
                ),
              ),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 640),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Incognito mask emblem
                        Container(
                          width: 64,
                          height: 64,
                          decoration: BoxDecoration(
                            color: kIncognitoInput,
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(color: kIncognitoAccent.withValues(alpha: 0.3)),
                          ),
                          child: const Icon(Icons.visibility_off, color: kIncognitoAccent, size: 34),
                        ),
                        const SizedBox(height: 20),
                        const Text(
                          "You've gone incognito",
                          style: TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.bold),
                        ),
                        const SizedBox(height: 10),
                        Text(
                          'Files you download in Incognito are saved in app-private storage (Downloads \u2192 Vault) and hidden from Perch (Home), Lounge (Media Library), and Search. Bookmarks you add are still saved on this device.',
                          style: TextStyle(color: Colors.white.withValues(alpha: 0.65), fontSize: 14, height: 1.5),
                        ),
                        const SizedBox(height: 24),
                        _buildIncognitoBullet(
                          Icons.history_rounded,
                          "Makaw won't save your browsing history, cookies, site data, or form entries.",
                        ),
                        const SizedBox(height: 14),
                        _buildIncognitoBullet(
                          Icons.security_rounded,
                          'Ad & tracker blocking is fully active to stop intrusive popups and trackers.',
                        ),
                        const SizedBox(height: 14),
                        _buildIncognitoBullet(
                          Icons.vpn_lock_rounded,
                          'Your activity is completely isolated from your standard browsing session.',
                        ),
                        const SizedBox(height: 28),
                        // Direct Interactive Search Box
                        Container(
                          decoration: BoxDecoration(
                            color: kIncognitoInput,
                            borderRadius: BorderRadius.circular(28),
                            border: Border.all(color: Colors.white.withValues(alpha: 0.15)),
                          ),
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          child: TextField(
                            style: const TextStyle(color: Colors.white, fontSize: 15),
                            cursorColor: kIncognitoAccent,
                            decoration: InputDecoration(
                              icon: const Icon(Icons.search, color: kIncognitoAccent, size: 20),
                              hintText: 'Search or type URL',
                              hintStyle: TextStyle(color: Colors.white.withValues(alpha: 0.4)),
                              border: InputBorder.none,
                            ),
                            textInputAction: TextInputAction.go,
                            onSubmitted: (val) {
                              if (val.trim().isNotEmpty) {
                                _navigateOrOpenNewTab(val.trim());
                              }
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildIncognitoBullet(IconData icon, String text) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, color: Colors.white54, size: 20),
        const SizedBox(width: 14),
        Expanded(
          child: Text(
            text,
            style: TextStyle(color: Colors.white.withValues(alpha: 0.55), fontSize: 14, height: 1.4),
          ),
        ),
      ],
    );
  }

  // ─── Content Discovery ─────────────────────────────────────────────────────

  Future<void> _showEditShortcutsDialog() async {
    List<(String, String)>? result;
    await showDialog<List<(String, String)>>(
      context: context,
      builder: (ctx) {
        final list = List<(String, String)>.from(_shortcuts);
        return StatefulBuilder(
          builder: (_, setDialogState) {
            final c = MakawColors.of(ctx);
            return AlertDialog(
              backgroundColor: c.popupBg,
              title: Text('Edit Shortcuts', style: TextStyle(color: c.textPrimary)),
              content: SizedBox(
                width: double.maxFinite,
                child: list.isEmpty
                    ? Text('No shortcuts. Tap + to add one.', style: TextStyle(color: c.textMuted))
                    : ListView.builder(
                        shrinkWrap: true,
                        itemCount: list.length,
                        itemBuilder: (_, i) {
                          final item = list[i];
                          return ListTile(
                            dense: true,
                            title: Text(item.$1, style: TextStyle(color: c.textPrimary, fontSize: 14)),
                            subtitle: Text(item.$2, style: TextStyle(color: c.textMuted, fontSize: 12)),
                            trailing: IconButton(
                              icon: const Icon(Icons.delete_outline, color: Color(0xFFEF4444), size: 18),
                              onPressed: () {
                                setDialogState(() => list.removeAt(i));
                              },
                            ),
                    );
                  },
                )
              ),
              actions: [
                TextButton.icon(
                  icon: Icon(Icons.add, color: c.accentTeal, size: 18),
                  label: Text('Add', style: TextStyle(color: c.accentTeal)),
                  onPressed: () => _showAddShortcutDialog(ctx, list, setDialogState),
                ),
                TextButton(
                  onPressed: () {
                    result = list;
                    Navigator.of(ctx).pop();
                  },
                  child: Text('Save', style: TextStyle(color: c.accentTeal)),
                ),
                TextButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  child: Text('Cancel', style: TextStyle(color: c.textMuted)),
                ),
              ],
            );
          },
        );
      },
    );

    if (result != null) {
      try {
        _shortcuts = result!;
        await _saveShortcuts();
        setState(() {});
      } catch (e) {
        _showToast('Failed to save shortcuts: $e');
      }
    }
  }

  Future<void> _showAddShortcutDialog(BuildContext parentCtx, List<(String, String)> list, StateSetter setDialogState) async {
    final nameCtrl = TextEditingController();
    final urlCtrl = TextEditingController();
    final added = await showDialog<bool>(
      context: parentCtx,
      builder: (ctx) {
        final c = MakawColors.of(ctx);
        return AlertDialog(
          backgroundColor: c.popupBg,
          title: Text('Add Shortcut', style: TextStyle(color: c.textPrimary)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: nameCtrl,
                style: TextStyle(color: c.textPrimary),
                decoration: InputDecoration(
                  labelText: 'Name',
                  labelStyle: TextStyle(color: c.textMuted),
                  enabledBorder: UnderlineInputBorder(borderSide: BorderSide(color: c.border)),
                  focusedBorder: UnderlineInputBorder(borderSide: BorderSide(color: c.accentTeal)),
                ),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: urlCtrl,
                style: TextStyle(color: c.textPrimary),
                decoration: InputDecoration(
                  labelText: 'URL',
                  labelStyle: TextStyle(color: c.textMuted),
                  enabledBorder: UnderlineInputBorder(borderSide: BorderSide(color: c.border)),
                  focusedBorder: UnderlineInputBorder(borderSide: BorderSide(color: c.accentTeal)),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text('Cancel', style: TextStyle(color: c.textMuted)),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: kAccentTeal, foregroundColor: Colors.white),
              onPressed: () {
                if (nameCtrl.text.isNotEmpty && urlCtrl.text.isNotEmpty) {
                  Navigator.of(ctx).pop(true);
                }
              },
              child: const Text('Add'),
          ),
        ],
        );
      },
    );
    if (added == true) {
      setDialogState(() => list.add((nameCtrl.text, urlCtrl.text)));
    }
  }

  void _showBrowserSettings() {
    final cb = _contentBlocker;
    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx2, setDlgState) {
          final theme = Theme.of(ctx2);
          final cs = theme.colorScheme;
          final isDark = theme.brightness == Brightness.dark;
          final sectionColor = isDark ? kAccentTeal : MakawTheme.brandSkyDark;
          final mutedColor = cs.onSurface.withValues(alpha: 0.65);
          void toggleBlocker(VoidCallback assign) {
            assign();
            setDlgState(() {});
            unawaited(cb.saveSettings());
            unawaited(_reloadCurrentPage());
          }
          return AlertDialog(
            backgroundColor: cs.surface,
            title: Text(
              'Compass (Browser) Settings',
              style: TextStyle(color: cs.onSurface, fontSize: 18, fontWeight: FontWeight.w700),
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('General', style: TextStyle(color: sectionColor, fontSize: 13, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 4),
                  ListTile(
                    dense: true,
                    leading: Icon(Icons.lock, color: mutedColor, size: 20),
                    title: Text('Passwords', style: TextStyle(color: cs.onSurface, fontSize: 14)),
                    trailing: Icon(Icons.chevron_right, color: mutedColor, size: 20),
                    onTap: () {
                      Navigator.of(ctx2).pop();
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const PasswordsPage(),
                        ),
                      );
                    },
                  ),
                  ListTile(
                    dense: true,
                    leading: Icon(Icons.folder, color: mutedColor, size: 20),
                    title: Text('Download Location', style: TextStyle(color: cs.onSurface, fontSize: 14)),
                    subtitle: Text(
                      _downloadLocation.isNotEmpty
                          ? _downloadLocation.split('\\').last.split('/').last
                          : (Platform.isAndroid ? 'Download' : (kIsWeb ? 'Downloads' : PlatformPaths.defaultDownloadsHint())),
                      style: TextStyle(color: mutedColor, fontSize: 11),
                    ),
                    trailing: Icon(Icons.chevron_right, color: mutedColor, size: 20),
                    onTap: () async {
                      Navigator.of(ctx2).pop();
                      final dir = await MakawFolderPicker.pickDirectory(
                        context,
                        title: 'Choose download folder',
                        initialPath: _downloadLocation.isNotEmpty ? _downloadLocation : _defaultDownloadDir(),
                      );
                      if (dir != null && dir.isNotEmpty) {
                        final prefs = await SharedPreferences.getInstance();
                        await prefs.setString('download_location', dir);
                        setState(() => _downloadLocation = dir);
                        _cachedDownloadDir = dir;
                        _showToast('Download location updated');
                      }
                    },
                  ),
                  ListTile(
                    dense: true,
                    leading: Icon(Icons.file_upload, color: mutedColor, size: 20),
                    title: Text('Import Data', style: TextStyle(color: cs.onSurface, fontSize: 14)),
                    trailing: Icon(Icons.chevron_right, color: mutedColor, size: 20),
                    onTap: () { Navigator.of(ctx2).pop(); _showImportDialog(); },
                  ),
                  const SizedBox(height: 12),
                  Text('Content Blocking', style: TextStyle(color: sectionColor, fontSize: 13, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 4),
                  _buildToggleTile(setDlgState, cb, 'Ad Blocking', cb.blockAds, (v) => toggleBlocker(() => cb.blockAds = v)),
                  _buildToggleTile(setDlgState, cb, 'Tracker Blocking', cb.blockTrackers, (v) => toggleBlocker(() => cb.blockTrackers = v)),
                  _buildToggleTile(setDlgState, cb, 'Popup / Pop-under Blocking', cb.blockPopups, (v) => toggleBlocker(() => cb.blockPopups = v)),
                  _buildToggleTile(setDlgState, cb, 'Malware / Crypto-miner Blocking', cb.blockMalware, (v) => toggleBlocker(() => cb.blockMalware = v)),
                  _buildToggleTile(setDlgState, cb, 'Annoyances (cookies, overlays)', cb.blockAnnoyances, (v) => toggleBlocker(() => cb.blockAnnoyances = v)),
                  _buildToggleTile(setDlgState, cb, 'Block Notification Spam', cb.blockNotifications, (v) => toggleBlocker(() => cb.blockNotifications = v)),
                  _buildToggleTile(setDlgState, cb, 'Tabnabbing Protection', cb.blockTabnabbing, (v) => toggleBlocker(() => cb.blockTabnabbing = v)),
                  _buildToggleTile(setDlgState, cb, 'Clickjacking Protection', cb.blockClickjacking, (v) => toggleBlocker(() => cb.blockClickjacking = v)),
                  _buildToggleTile(setDlgState, cb, 'Sticky Video Blocker', cb.blockStickyVideos, (v) => toggleBlocker(() => cb.blockStickyVideos = v)),
                  _buildToggleTile(setDlgState, cb, 'Drive-by Download Protection', cb.blockDriveByDownloads, (v) => toggleBlocker(() => cb.blockDriveByDownloads = v)),
                  _buildToggleTile(setDlgState, cb, 'Typosquatting Protection', cb.protectTyposquatting, (v) => toggleBlocker(() => cb.protectTyposquatting = v)),
                  const SizedBox(height: 8),
                  Text('Changes reload the active page immediately', style: TextStyle(color: mutedColor, fontSize: 11)),
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.of(ctx2).pop(), child: Text('Done', style: TextStyle(color: sectionColor))),
            ],
          );
        },
      ),
    );
  }

  Widget _buildToggleTile(StateSetter setDlgState, ContentBlockerService cb, String label, bool value, ValueChanged<bool> onChanged) {
    return ListTile(
      dense: true,
      contentPadding: EdgeInsets.symmetric(horizontal: 4),
      title: Text(label, style: TextStyle(color: Theme.of(context).colorScheme.onSurface, fontSize: 13)),
      trailing: Switch(
        value: value,
        activeColor: kAccentTeal,
        onChanged: onChanged,
      ),
      onTap: () => onChanged(!value),
    );
  }

  // ─── File Opener ────────────────────────────────────────────────────────────

  Route<dynamic> _fastToolRoute(Widget child, {Duration duration = const Duration(milliseconds: 200)}) {
    return PageRouteBuilder(
      pageBuilder: (_, __, ___) => _wrapDesktopShell(child),
      transitionDuration: duration,
      reverseTransitionDuration: const Duration(milliseconds: 150),
      transitionsBuilder: (_, anim, __, built) =>
          duration == Duration.zero ? built : FadeTransition(opacity: anim, child: built),
    );
  }

  /// Pushes a tracked tool route and mirrors [_switchToView]'s lifecycle cleanup
  /// when it pops. Used when seeding the parent tool stack beneath a direct file open.
  void _pushToolRouteEntry(String view, Route<dynamic> route) {
    _activeToolRoutes.add(view);
    GlobalPlayerState.instance.pushToolRoute(view);
    _updateGlobalPlayerState();
    Navigator.of(context).push(route).then((_) {
      if (!mounted) return;
      setState(() {
        _activeToolRoutes.remove(view);
        GlobalPlayerState.instance.popToolRoute(view);
        if (!_appRouteObserver.hasPushedRoutes) {
          _currentView = 'browser';
          _viewMode = ViewMode.home;
          _browserSubView = BrowserSubView.browsing;
          _urlController.clear();
        }
      });
      _updateGlobalPlayerState();
    });
  }

  /// Seeds the natural parent tool underneath a directly launched file viewer so
  /// Back navigation walks step-by-step through that tool before returning to Makaw Home.
  void _seedParentToolUnderViewer(String parentView) {
    if (!mounted || _appRouteObserver.hasPushedRoutes) return;
    final page = _buildFeaturePage(parentView);
    if (page == null) return;
    _pushToolRouteEntry(parentView, _fastToolRoute(page, duration: Duration.zero));
  }

  void _playAudioFileFromIntent(String path, {bool fromHome = false}) {
    if (_musicService.currentSong?.filePath == path) {
      if (!_musicService.isPlaying) _musicService.togglePlayPause();
    } else {
      final existing = _musicService.allSongs.where((s) => s.filePath == path).firstOrNull;
      if (existing != null) {
        _musicService.playSongInfo(existing);
      } else {
        final song = SongInfo(
          id: path.hashCode,
          title: MediaFilenameHeuristics.stripExtension(
            path.split(Platform.pathSeparator).last,
          ),
          artist: '',
          album: '',
          filePath: path,
          duration: 0,
        );
        _musicService.playSongInfo(song);
      }
    }
    _musicService.setShowNowPlaying(true);
    if (fromHome && !_appRouteObserver.hasPushedRoutes) {
      _pendingMediaCategory = MediaCategory.music;
      _seedParentToolUnderViewer('media');
      final musicPage = _buildFeaturePage('music');
      if (musicPage != null) {
        _pushToolRouteEntry('music', _fastToolRoute(musicPage));
        return;
      }
    }
    _switchToView('music');
  }

  void _openFile(String filePath, {bool fromHome = false, bool isPrivate = false}) {
    final ext = DocumentFormatRegistry.normalizeExtension(filePath);
    final privateFile = isPrivate || FileExclusionFilter.isPrivateManagedPath(filePath);

    // Record the open only for public files so private downloads never surface
    // in Documents recents or Makaw Home recent activity.
    if (!privateFile) {
      _documentService.recordRecentOpen(filePath);
      _homeClearState.markReopened([
        'file_$filePath',
        'recent_file_$filePath',
        'video_$filePath',
        'video_tile_$filePath',
      ]);
      unawaited(_loadHomeRecentFiles());
    }

    final goBack = () {
      if (mounted && Navigator.of(context).canPop()) {
        Navigator.of(context).pop();
      }
    };

    final seedParent = !privateFile && fromHome && !_appRouteObserver.hasPushedRoutes;
    final title = filePath.split('\\').last.split('/').last;

    if (['mp4', 'mkv', 'webm', 'avi', 'mov', 'flv', 'wmv', '3gp'].contains(ext)) {
      final isRemote = filePath.startsWith('http://') || filePath.startsWith('https://');
      if (!isRemote && !File(filePath).existsSync()) {
        _videoService.clearResume(filePath);
        if (_videoService.activeVideoPath == filePath) {
          _videoService.stopActiveVideo();
        }
        _showToast('Video file was moved or deleted');
        return;
      }
      if (seedParent) {
        _pendingMediaCategory = MediaCategory.video;
        _seedParentToolUnderViewer('media');
        final playerTool = _buildFeaturePage('player');
        if (playerTool != null) {
          _pushToolRouteEntry('player', _fastToolRoute(playerTool, duration: Duration.zero));
        }
      }
      _pushToolRouteEntry(
        'video_player',
        _fastToolRoute(DirectVideoPlayer(filePath: filePath, title: title)),
      );
      return;
    }
    if (['mp3', 'wav', 'aac', 'flac', 'ogg', 'm4a', 'wma', 'opus'].contains(ext)) {
      _playAudioFileFromIntent(filePath, fromHome: !privateFile && fromHome);
      return;
    }
    if (['jpg', 'jpeg', 'png', 'gif', 'webp', 'bmp', 'heic', 'heif'].contains(ext)) {
      // All image-related surfaces live in the Iris tool: opening a photo
      // lands in Iris's full-screen viewer (zoom, edit, share, delete).
      if (seedParent) {
        _seedParentToolUnderViewer('iris');
      }
      Navigator.of(context).push(
        _fastToolRoute(ImageViewerWidget(initialImagePath: filePath)),
      );
      return;
    }
    if (['zip', 'rar', 'tar', 'gz', 'tgz', 'bz2', 'xz', '7z'].contains(ext)) {
      if (privateFile) {
        _showToast('Export this archive to device storage to browse or extract it.');
        return;
      }
      _openFileExplorerAt(Directory(filePath).parent.path, highlightFile: filePath, autoOpen: true);
      return;
    }

    if (DocumentFormatRegistry.isSupportedExtension(ext)) {
      final spec = DocumentFormatRegistry.specFor(ext);
      if (seedParent) {
        _pendingDocumentInitialTab = spec.family.id;
        _seedParentToolUnderViewer('documents');
      }
      switch (spec.viewerKind) {
        case DocumentViewerKind.pdf:
          Navigator.of(context).push(_fastToolRoute(MakawPdfViewerPage(
            filePath: filePath,
            title: title,
            onClose: goBack,
            temporary: privateFile,
          )));
          return;
        case DocumentViewerKind.epub:
          Navigator.of(context).push(_fastToolRoute(EpubReaderWidget(
            filePath: filePath,
            title: title,
            onClose: goBack,
          )));
          return;
        case DocumentViewerKind.comic:
          Navigator.of(context).push(_fastToolRoute(ComicViewerPage(
            filePath: filePath,
            title: title,
            onClose: goBack,
          )));
          return;
        case DocumentViewerKind.presentation:
          Navigator.of(context).push(_fastToolRoute(SlideViewerPage(
            filePath: filePath,
            title: title,
            onClose: goBack,
          )));
          return;
        case DocumentViewerKind.pim:
          Navigator.of(context).push(_fastToolRoute(PimViewerPage(
            filePath: filePath,
            title: title,
            onClose: goBack,
          )));
          return;
        case DocumentViewerKind.vectorCad:
          Navigator.of(context).push(_fastToolRoute(VectorCadViewerPage(
            filePath: filePath,
            title: title,
            onClose: goBack,
          )));
          return;
        case DocumentViewerKind.spreadsheet:
          Navigator.of(context).push(_fastToolRoute(SpreadsheetViewerPage(
            filePath: filePath,
            title: title,
            onClose: goBack,
          )));
          return;
        case DocumentViewerKind.html:
          Navigator.of(context).push(_fastToolRoute(HtmlViewerPage(
            filePath: filePath,
            title: title,
            onClose: goBack,
          )));
          return;
        case DocumentViewerKind.richDoc:
          Navigator.of(context).push(_fastToolRoute(DocumentViewerPage(
            filePath: filePath,
            title: title,
            onClose: goBack,
          )));
          return;
        case DocumentViewerKind.textMarkup:
          Navigator.of(context).push(_fastToolRoute(TextViewerPage(
            filePath: filePath,
            title: title,
            onClose: goBack,
          )));
          return;
        case DocumentViewerKind.recoveryCard:
          Navigator.of(context).push(_fastToolRoute(DocumentViewerPage(
            filePath: filePath,
            title: title,
            onClose: goBack,
          )));
          return;
      }
    }

    if ([
      'dart', 'py', 'js', 'jsx', 'ts', 'tsx', 'java', 'kt', 'kts', 'swift',
      'c', 'cpp', 'cc', 'h', 'hpp', 'cs', 'go', 'rs', 'rb', 'php',
      'sh', 'bash', 'ps1', 'bat', 'cmd', 'sql', 'css', 'scss', 'toml', 'env',
      'lrc', 'srt', 'vtt', 'ass', 'ssa', 'sub',
    ].contains(ext)) {
      if (seedParent) {
        _pendingExplorerPath = Directory(filePath).parent.path;
        _pendingExplorerHighlightPath = filePath;
        _seedParentToolUnderViewer('files');
      }
      Navigator.of(context).push(_fastToolRoute(TextViewerPage(filePath: filePath, title: title, onClose: goBack)));
    } else {
      OpenFilex.open(filePath);
    }
  }

  List<Map<String, dynamic>> _openTabsForSuggestions() => [
        for (final tab in _browserTabs)
          if (!tab.isEmpty)
            {
              'url': tab.url,
              'title': tab.title,
            },
      ];

  List<Map<String, dynamic>> _savedLoginMaps() {
    if (_isIncognitoActive) return const [];
    return [
      for (final e in passwordService.unlockedEntries)
        {
          'host':
              PasswordFillPolicy.storedHostForEntry(
                entryUrl: e.url,
                entryDomain: e.domain,
              ) ??
              '',
          'username': e.username,
        },
    ];
  }

  List<SuggestionItem> _rankSuggestions(String text) {
    return SuggestionEngine.rank(
      query: text,
      history: _browserHistory,
      shortcuts: _shortcuts,
      searchSuggestions: _searchSuggestionsQuery == text
          ? _searchSuggestions
          : const [],
      openTabs: _openTabsForSuggestions(),
      savedLogins: _savedLoginMaps(),
      isIncognito: _isIncognitoActive,
    );
  }

  void _onUrlChanged() {
    if (_ignoreUrlChanges) return;
    final text = _urlController.text.trim();
    if (_searchSuggestionsQuery != text) {
      _searchSuggestions = [];
      _searchSuggestionsQuery = '';
      _searchSuggestionsGeneration++;
    }
    if (text.isEmpty) {
      _suggestDebounce?.cancel();
      final results = _viewMode == ViewMode.typeView
          ? _rankSuggestions('')
          : const <SuggestionItem>[];
      setState(() => _suggestions = results);
      return;
    }
    setState(() => _suggestions = _rankSuggestions(text));
    _fetchSearchSuggestions(text);
  }

  void _fetchSearchSuggestions(String query) {
    _suggestDebounce?.cancel();
    final generation = ++_searchSuggestionsGeneration;
    final trimmed = query.trim();
    if (trimmed.length < 2 || SuggestionEngine.looksLikeUrl(trimmed)) {
      _searchSuggestions = [];
      _searchSuggestionsQuery = '';
      return;
    }
    _suggestDebounce = Timer(const Duration(milliseconds: 200), () async {
      try {
        final uri = Uri.parse(
          'https://suggestqueries.google.com/complete/search?client=firefox&q=${Uri.encodeComponent(trimmed)}',
        );
        final http = HttpClient();
        http.connectionTimeout = const Duration(seconds: 3);
        final req = await http.getUrl(uri);
        req.headers.set('User-Agent', 'Mozilla/5.0');
        final res = await req.close();
        if (res.statusCode != 200) {
          http.close();
          return;
        }
        final body = await res.transform(utf8.decoder).join();
        http.close();
        final decoded = jsonDecode(body) as List;
        if (decoded.length < 2 || decoded[1] is! List) return;
        final suggestions = (decoded[1] as List)
            .map((e) => e.toString())
            .where((s) => s.isNotEmpty)
            .take(6)
            .toList();
        if (!mounted ||
            generation != _searchSuggestionsGeneration ||
            _urlController.text.trim() != trimmed) {
          return;
        }
        setState(() {
          _searchSuggestions = suggestions;
          _searchSuggestionsQuery = trimmed;
          _suggestions = _rankSuggestions(trimmed);
        });
      } catch (_) {}
    });
  }

  void _submitOmnibox(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return;
    if (!trimmed.contains(' ')) {
      final results = _searchSuggestionsQuery == trimmed
          ? _suggestions
          : _rankSuggestions(trimmed);
      final top = SuggestionEngine.topNavigationSuggestion(results);
      if (top != null) {
        _typeViewNavigate(top.url);
        return;
      }
    }
    _typeViewNavigate(trimmed);
  }

  // ─── Browsing View ─────────────────────────────────────────────────────────

  Widget _buildTypeView() {
    if (_suggestions.isEmpty) return SizedBox.shrink();
    final inc = _isIncognitoActive;
    final bgColor = inc ? kIncognitoBg : Theme.of(context).colorScheme.surface;
    final textColor = inc ? Colors.white : Theme.of(context).colorScheme.onSurface;
    final subColor = inc ? Colors.white54 : Theme.of(context).colorScheme.onSurface.withOpacity(0.5);
    final dividerColor = inc ? Colors.white12 : Theme.of(context).colorScheme.onSurface.withOpacity(0.15);

    final navigateSuggestions = _suggestions.where((s) => s.source == SuggestionSource.navigate).toList();
    final historySuggestions = _suggestions.where((s) => s.source == SuggestionSource.history).toList();
    final bookmarkSuggestions = _suggestions.where((s) => s.source == SuggestionSource.bookmark).toList();
    final credentialSuggestions = _suggestions.where((s) => s.source == SuggestionSource.credential).toList();
    final searchSuggestions = _suggestions.where((s) => s.source == SuggestionSource.search).toList();
    final tabSuggestions = _suggestions.where((s) => s.source == SuggestionSource.openTab).toList();

    final sections = <({String label, List<SuggestionItem> items})>[
      if (navigateSuggestions.isNotEmpty) (label: 'Open', items: navigateSuggestions),
      if (historySuggestions.isNotEmpty) (label: 'History', items: historySuggestions),
      if (bookmarkSuggestions.isNotEmpty) (label: 'Shortcuts', items: bookmarkSuggestions),
      if (credentialSuggestions.isNotEmpty) (label: 'Saved Logins', items: credentialSuggestions),
      if (tabSuggestions.isNotEmpty) (label: 'Open Tabs', items: tabSuggestions),
      if (searchSuggestions.isNotEmpty) (label: 'Search', items: searchSuggestions),
    ];
    int orderOf(List<SuggestionItem> items) {
      if (items.isEmpty) return _suggestions.length;
      return _suggestions.indexOf(items.first);
    }
    sections.sort((a, b) => orderOf(a.items).compareTo(orderOf(b.items)));

    final children = <Widget>[];
    for (var i = 0; i < sections.length; i++) {
      final section = sections[i];
      if (i > 0) children.add(Divider(color: dividerColor, height: 1));
      children.add(_sectionHeader(section.label, textColor, subColor));
      children.addAll(section.items.map((s) => _suggestionTile(s, textColor, subColor)));
    }

    return Container(
      color: bgColor,
      child: ListView(
        padding: EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        children: children,
      ),
    );
  }

  Widget _sectionHeader(String label, Color textColor, Color subColor) {
    return Padding(
      padding: EdgeInsets.fromLTRB(12, 10, 12, 4),
      child: Text(label.toUpperCase(), style: TextStyle(color: subColor, fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 0.8)),
    );
  }

  Widget _suggestionTile(SuggestionItem item, Color textColor, Color subColor) {
    final icon = item.source == SuggestionSource.search
        ? Icons.search
        : item.source == SuggestionSource.navigate
            ? Icons.north_east_rounded
            : item.source == SuggestionSource.bookmark
                ? Icons.bookmark
                : item.source == SuggestionSource.credential
                    ? Icons.key_rounded
                    : item.source == SuggestionSource.openTab
                        ? Icons.tab
                        : Icons.history;
    final iconColor = item.source == SuggestionSource.bookmark ||
            item.source == SuggestionSource.credential
        ? kAccentTeal
        : item.source == SuggestionSource.search
            ? subColor
            : subColor;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () => _typeViewNavigate(item.url),
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: (textColor == Colors.white ? Colors.white : Colors.black).withOpacity(0.08),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: item.source == SuggestionSource.history && item.googleFaviconUrl.isNotEmpty
                    ? ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: Image.network(
                          item.googleFaviconUrl,
                          width: 32, height: 32, fit: BoxFit.contain,
                          errorBuilder: (_, __, ___) => Icon(icon, color: iconColor, size: 18),
                        ),
                      )
                    : Icon(icon, color: iconColor, size: 18),
              ),
              SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.displayTitle,
                      style: TextStyle(color: textColor, fontSize: 14),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      item.displaySubtitle,
                      style: TextStyle(color: subColor, fontSize: 12),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _cleanDisplayUrl(String rawUrl) {
    if (rawUrl.isEmpty || rawUrl == 'about:blank' || rawUrl == 'makaw://newtab') return '';
    try {
      final uri = Uri.parse(rawUrl);
      if (uri.host.contains('google.') && uri.path.contains('/search')) {
        final query = uri.queryParameters['q'];
        if (query != null && query.isNotEmpty) return query;
      }
      return uri.host.startsWith('www.') ? uri.host.substring(4) : uri.host;
    } catch (_) {
      return rawUrl;
    }
  }

  /// Fallback mobile UA used until the real WebView UA is resolved. Must stay
  /// coherent with the installed WebView's major version: a stale pinned UA
  /// (e.g. Chrome/120 while the system WebView is 156) makes User-Agent Client
  /// Hints disagree and Google serves blank AI Mode / consent pages.
  static String _stealthUA = 'Mozilla/5.0 (Linux; Android 13; SM-G991B) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/156.0.0.0 Mobile Safari/537.36';

  /// Reads the platform WebView UA and strips the `wv`/`Version/4.0` WebView
  /// markers so sites see a plain mobile Chrome with the *correct* version.
  Future<void> _resolveMobileUserAgent() async {
    if (kIsWeb) return;
    if (!(defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS)) {
      return;
    }
    try {
      final ua = await InAppWebViewController.getDefaultUserAgent();
      if (ua.isEmpty) return;
      final cleaned = ua
          .replaceAll(RegExp(r';\s*wv\b'), '')
          .replaceAll('Version/4.0 ', '')
          .trim();
      if (cleaned.isNotEmpty && cleaned != _stealthUA) {
        _stealthUA = cleaned;
        debugPrint('MAKAW-UA resolved=$cleaned');
      }
    } catch (e) {
      debugPrint('MAKAW-UA resolve failed: $e');
    }
  }

  static const _desktopUA = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36';

  static bool _isBlockedRedirect(String url) =>
      BrowserNavigationPolicy.isBlockedRedirect(url);

  /// True for search engines, AI tools and major platforms that must always be
  /// allowed to load (and must never get the injected ad-blocker script).
  static bool _isTrustedSite(String url) =>
      BrowserNavigationPolicy.isTrustedHost(url);

  String _antiTapjackScript() =>
      BrowserNavigationPolicy.buildNavigationGuardScript(
        blockPopups: _contentBlocker.blockPopups,
        blockTabnabbing: _contentBlocker.blockTabnabbing,
        blockClickjacking: _contentBlocker.blockClickjacking,
      );

  Widget _buildTabWebView(TabMount<InAppWebViewController> view) {
    final tab = view.tab;
    final isDesktop = _usesDesktopBrowser;
    final trace = _tabTraces[tab.id];
    trace?.mark(NewTabMark.viewRequested);
    bool inFront() => mounted && view.isCurrent && tab.id == _activeBrowserTabId &&
        _currentView == 'browser' && _viewMode == ViewMode.browsing;
    final settings = InAppWebViewSettings(
      userAgent: isDesktop ? _desktopUA : _stealthUA,
      javaScriptEnabled: true,
      javaScriptCanOpenWindowsAutomatically: true,
      supportMultipleWindows: true,
      transparentBackground: false,
      mediaPlaybackRequiresUserGesture: false,
      allowsInlineMediaPlayback: true,
      allowsPictureInPictureMediaPlayback: true,
      // Android geolocation uses a separate permission callback.
      geolocationEnabled: false,
      supportZoom: true,
      cacheEnabled: !tab.incognito,
      clearCache: tab.incognito,
      clearSessionCache: tab.incognito,
      thirdPartyCookiesEnabled: !tab.incognito,
      cacheMode: tab.incognito ? CacheMode.LOAD_NO_CACHE : CacheMode.LOAD_DEFAULT,
      domStorageEnabled: !tab.incognito,
      databaseEnabled: !tab.incognito,
      allowFileAccess: !tab.incognito,
      preferredContentMode: isDesktop
          ? UserPreferredContentMode.DESKTOP
          : UserPreferredContentMode.MOBILE,
      hardwareAcceleration: true,
      useHybridComposition: true,
      offscreenPreRaster: false,
      incognito: tab.incognito,
      useOnDownloadStart: true,
      useShouldInterceptRequest: true,
    );

    final refresh = _supportsPullToRefresh ? PullToRefreshController(
      settings: PullToRefreshSettings(
        color: kAccentTeal, enabled: true, backgroundColor: Theme.of(context).colorScheme.surface,
      ),
      onRefresh: () { if (inFront()) view.controller?.reload(); },
    ) : null;

    return InAppWebView(
      // No initialUrlRequest: attach sends the latest committed address once.
      initialSettings: settings,
      // No AT_DOCUMENT_START user script for the navigation guard: on
      // Android those run in an isolated world, invisible to page scripts
      // (verified on device with a fixture: window.open stayed unwrapped
      // and __makawLastTap was never set in the page world). The guard is
      // injected into the main world on load start instead — see
      // _injectNavigationGuardScript.
      pullToRefreshController: refresh,
      shouldInterceptRequest: (ctrl, request) async {
        if (!_contentBlocker.isShieldEnabledForUrl(tab.url)) return null;
        final reqUrl = request.url.toString();
        final blocked = BrowserNavigationPolicy.isBlockedSubresource(
          requestUrl: reqUrl,
          currentUrl: tab.url,
          isForMainFrame: request.isForMainFrame ?? false,
          contentBlocked: _contentBlocker.shouldBlock(reqUrl),
          adBlocked: _adBlocker.isBlocked(reqUrl),
        );
        if (!blocked) return null;
        _incrementBlockedCount(tab.id);
        debugPrint('MAKAW-SUBRES blocked $reqUrl');
        return WebResourceResponse(
          contentType: 'application/javascript',
          contentEncoding: 'utf-8',
          statusCode: 200,
          reasonPhrase: 'OK',
          headers: const {'Cache-Control': 'no-store'},
          data: Uint8List(0),
        );
      },
      onConsoleMessage: (ctrl, message) {
        final level = message.messageLevel;
        final text = message.message;
        if (level == ConsoleMessageLevel.ERROR ||
            text.toLowerCase().contains('google') ||
            text.toLowerCase().contains('ai mode')) {
          debugPrint('MAKAW-CONSOLE [$level] $text');
        }
      },
      onReceivedHttpError: (ctrl, request, response) {
        if (request.isForMainFrame ?? false) {
          debugPrint('MAKAW-HTTP ${response.statusCode} ${request.url}');
          if (BrowserAutoReloadPolicy.isRetryableHttpStatus(
            response.statusCode ?? 0,
          )) {
            _scheduleAutoReload(
              tab.id,
              request.url.toString(),
              ctrl,
            );
          }
        }
      },
      onCreateWindow: (ctrl, request) async {
        // Never return true without mounting a child InAppWebView(windowId: ...);
        // returning false avoids leaking a pending Android WebView transport.
        final targetUrl = request.request.url?.toString() ?? '';
        String? currentUrl = tab.url;
        try {
          final curUri = await ctrl.getUrl();
          if (curUri != null && curUri.toString().isNotEmpty) {
            currentUrl = curUri.toString();
          }
        } catch (_) {}
        String? lastTappedHref;
        bool? lastTapWasLink;
        bool? lastTapWasControl;
        try {
          final tapMeta = await ctrl.evaluateJavascript(
            source: '(function(){ var t = window.__makawLastTap; if (!t || (Date.now() - t.ts) > 1500) return null; return t; })()',
          );
          if (tapMeta is Map) {
            final href = tapMeta['href']?.toString().trim() ?? '';
            if (href.isNotEmpty) lastTappedHref = href;
            if (tapMeta['isLink'] is bool) {
              lastTapWasLink = tapMeta['isLink'] as bool;
            }
            if (tapMeta['control'] is bool) {
              lastTapWasControl = tapMeta['control'] as bool;
            }
          }
        } catch (_) {}
        final shieldForPage = _contentBlocker.isShieldEnabledForUrl(currentUrl ?? tab.url);
        final tappedHrefBlocked = lastTappedHref != null &&
            (BrowserNavigationPolicy.isBlockedRedirect(lastTappedHref) ||
                (shieldForPage &&
                    (_contentBlocker.shouldBlockUrl(lastTappedHref) ||
                        _adBlocker.isBlocked(lastTappedHref))));
        final decision = BrowserNavigationPolicy.decideCreateWindow(
          targetUrl: targetUrl,
          currentUrl: currentUrl,
          inFront: inFront(),
          hasGesture: request.hasGesture,
          contentBlocked: shieldForPage && _contentBlocker.shouldBlockUrl(targetUrl),
          adBlocked: shieldForPage && _adBlocker.isBlocked(targetUrl),
          shouldPerformDownload: request.shouldPerformDownload ?? false,
          lastTappedHref: lastTappedHref,
          lastTapWasLink: lastTapWasLink,
          lastTapWasControl: lastTapWasControl,
          lastTappedHrefBlocked: tappedHrefBlocked,
          popupBlockingEnabled: shieldForPage && _contentBlocker.blockPopups,
        );
        switch (decision.action) {
          case CreateWindowActionKind.deny:
            _incrementBlockedCount(tab.id);
            debugPrint('MAKAW-POPUP deny (${decision.reason}) $targetUrl');
            if (inFront() &&
                (decision.reason == 'unmatched-popup-hijack' ||
                    decision.reason == 'cross-site-click-popup' ||
                    decision.reason == 'blocked-popup')) {
              final now = DateTime.now();
              if (_lastPopupToast == null ||
                  now.difference(_lastPopupToast!) >= const Duration(seconds: 3)) {
                _lastPopupToast = now;
                final host = Uri.tryParse(targetUrl)?.host ?? '';
                _showToast(host.isNotEmpty ? 'Popup blocked: $host' : 'Popup blocked');
              }
            }
            // A popunder script may have cancelled the tapped anchor's own
            // navigation before opening its popup. Blocking the popup must
            // not strand the tap: complete the intended link once, only if
            // the page has not already navigated by then.
            if ((decision.reason == 'unmatched-popup-hijack' ||
                    decision.reason == 'blank-window') &&
                lastTappedHref != null &&
                lastTappedHref.isNotEmpty &&
                lastTappedHref != currentUrl) {
              final href = lastTappedHref;
              final from = currentUrl;
              unawaited(Future<void>.delayed(
                const Duration(milliseconds: 450),
                () async {
                  if (!view.isCurrent || !inFront()) return;
                  try {
                    final now = (await ctrl.getUrl())?.toString();
                    if (now == from && now != href) {
                      await ctrl.loadUrl(
                        urlRequest: URLRequest(url: WebUri(href)),
                      );
                    }
                  } catch (_) {}
                },
              ));
            }
            return false;
          case CreateWindowActionKind.launchExternal:
            try {
              final uri = Uri.parse(targetUrl);
              if (await canLaunchUrl(uri) && inFront()) {
                await launchUrl(uri, mode: LaunchMode.externalApplication);
              }
            } catch (_) {}
            debugPrint('MAKAW-POPUP external $targetUrl');
            return false;
          case CreateWindowActionKind.loadInCurrentTab:
            if (inFront()) {
              final resolvedUrl = (decision.resolvedUrl ?? targetUrl).trim();
              final isBlankRecovery = decision.reason == 'blank-window-tap-target';
              if (resolvedUrl.isNotEmpty &&
                  (resolvedUrl.startsWith('http://') ||
                      resolvedUrl.startsWith('https://'))) {
                final expectedCurrent = currentUrl;
                final loadRequest = isBlankRecovery
                    ? URLRequest(url: WebUri(resolvedUrl))
                    : request.request;
                debugPrint(
                    'MAKAW-POPUP loadInPlace (${decision.reason}) $resolvedUrl');
                // Return false first so Android cancels the pending child
                // WebView transport, then load in the active tab. Loading
                // synchronously here is swallowed on some WebView builds and
                // leaves legitimate target=_blank links dead.
                unawaited(Future<void>.delayed(
                  const Duration(milliseconds: 300),
                  () async {
                    if (!view.isCurrent || !inFront()) return;
                    try {
                      final now = (await ctrl.getUrl())?.toString() ?? '';
                      if (expectedCurrent != null &&
                          now.isNotEmpty &&
                          now != expectedCurrent &&
                          now != resolvedUrl) {
                        return;
                      }
                      await ctrl.loadUrl(urlRequest: loadRequest);
                    } catch (_) {}
                  },
                ));
              }
            }
            return false;
          case CreateWindowActionKind.mountPopupWindow:
            final windowId = request.windowId;
            if (!inFront() || _activePopupWindowId != null || !mounted) {
              debugPrint('MAKAW-POPUP deny (popup-busy) $targetUrl');
              return false;
            }
            _activePopupWindowId = windowId;
            debugPrint(
                'MAKAW-POPUP mount (${decision.reason}) windowId=$windowId');
            final popupSettings = InAppWebViewSettings(
              userAgent: isDesktop ? _desktopUA : _stealthUA,
              javaScriptEnabled: true,
              javaScriptCanOpenWindowsAutomatically: true,
              supportMultipleWindows: true,
              transparentBackground: false,
              mediaPlaybackRequiresUserGesture: false,
              allowsInlineMediaPlayback: true,
              cacheEnabled: !tab.incognito,
              clearCache: tab.incognito,
              clearSessionCache: tab.incognito,
              thirdPartyCookiesEnabled: !tab.incognito,
              cacheMode: tab.incognito
                  ? CacheMode.LOAD_NO_CACHE
                  : CacheMode.LOAD_DEFAULT,
              domStorageEnabled: !tab.incognito,
              databaseEnabled: !tab.incognito,
              allowFileAccess: !tab.incognito,
              hardwareAcceleration: true,
              useHybridComposition: true,
              offscreenPreRaster: false,
              incognito: tab.incognito,
            );
            unawaited(
              Navigator.of(context, rootNavigator: true)
                  .push(
                MaterialPageRoute<void>(
                  fullscreenDialog: true,
                  builder: (_) => _CreateWindowPopupPage(
                    windowId: windowId,
                    settings: popupSettings,
                  ),
                ),
              )
                  .then((_) {
                if (_activePopupWindowId == windowId) {
                  _activePopupWindowId = null;
                }
              }),
            );
            return true;
          case CreateWindowActionKind.openNewTab:
            if (inFront()) {
              debugPrint('MAKAW-POPUP openNewTab (${decision.reason}) $targetUrl');
              _navigateOrOpenNewTab(targetUrl, incognito: tab.incognito);
            }
            return false;
        }
      },
      onPageCommitVisible: (ctrl, url) {
        if (view.isCurrent && url != null && url.toString() != 'about:blank') {
          trace?.mark(NewTabMark.pageCommitVisible);
          final urlStr = url.toString();
          if (!tab.incognito &&
              PasswordFillPolicy.isEligibleHttpsOrigin(urlStr)) {
            _injectPasswordFocusObserver(ctrl);
          }
        }
      },
      onUpdateVisitedHistory: (ctrl, url, isReload) {
        if (!view.isCurrent || url == null) return;
        final urlStr = url.toString();
        if (urlStr.isEmpty || urlStr == 'about:blank') return;
        _onBrowserNavigation(tab, urlStr);
        if (!tab.incognito &&
            PasswordFillPolicy.isEligibleHttpsOrigin(urlStr)) {
          _injectPasswordFocusObserver(ctrl);
        }
        if (mounted) setState(() {});
      },
      onWebViewCreated: (ctrl) {
        if (!view.attach(ctrl)) return;
        trace?.mark(NewTabMark.viewAttached);

        ctrl.addJavaScriptHandler(handlerName: 'MakawMediaSnifferChannel', callback: (args) {
          if (!view.isCurrent) return;
          try {
            final data = args.isNotEmpty && args[0] is List ? List<Map<String, dynamic>>.from(args[0]) : [];
            final list = _tabMedia.putIfAbsent(tab.id, () => []);
            for (final item in data) {
              final url = item['url'] as String? ?? '';
              final type = item['type'] as String? ?? '';
              final title = item['title'] as String? ?? '';
              final rawFormats = item['formats'] as List? ?? [];
              final formats = rawFormats.map((f) {
                final fm = f as Map<String, dynamic>;
                return MediaFormat(
                  label: fm['label'] as String? ?? '',
                  url: fm['url'] as String? ?? '',
                  mimeType: fm['mimeType'] as String? ?? '',
                  height: fm['height'] as int?,
                  bitrate: fm['bitrate'] as int?,
                );
              }).toList();
              if (url.isNotEmpty && type.isNotEmpty) {
                final exists = list.any((m) => m.url == url);
                if (!exists) {
                  list.add(MediaItem(url: url, type: type, title: title, formats: formats));
                }
              }
            }
            if (data.isNotEmpty) setState(() {});
          } catch (_) {}
        });
        ctrl.addJavaScriptHandler(handlerName: 'MakawFilePickerChannel', callback: (args) async {
          if (!inFront()) return [];
          final current = view.checkpoint();
          try {
            final data = args.isNotEmpty && args[0] is Map ? Map<String, dynamic>.from(args[0]) : {};
            final accept = (data['accept'] as String? ?? '').split(',').map((s) => s.trim()).where((s) => s.isNotEmpty).toList();
            final multiple = data['multiple'] as bool? ?? false;
            final result = await FilePicker.platform.pickFiles(
              type: accept.isEmpty ? FileType.any : FileType.custom,
              allowedExtensions: accept.isEmpty ? null : accept.map((s) => s.replaceFirst('.', '')).toList(),
              allowMultiple: multiple,
              withData: true,
            );
            if (current() && inFront() && result != null && result.files.isNotEmpty) {
              return result.files.map((f) {
                final bytes = f.bytes ?? File(f.path!).readAsBytesSync();
                return {
                  'bytes': base64Encode(bytes),
                  'filename': f.name,
                  'mimeType': 'application/octet-stream',
                };
              }).toList();
            }
          } catch (e) {
            print('Makaw file picker error: $e');
          }
          return [];
        });
        ctrl.addJavaScriptHandler(handlerName: 'MakawDownloadChannel', callback: (args) {
          if (!view.isCurrent) return;
          try {
            final data = args.isNotEmpty && args[0] is String ? jsonDecode(args[0] as String) as Map<String, dynamic> : {};
            final url = data['url'] as String? ?? '';
            final filename = data['filename'] as String? ?? '';
            if (url.isNotEmpty) {
              final ext = url.split('?')[0].split('#')[0].split('.').last.toLowerCase();
              String type;
              if (['mp4','webm','mkv','avi','mov','flv','wmv','m3u8','mpd','ts'].contains(ext)) {
                type = 'video';
              } else if (['mp3','wav','flac','ogg','aac','m4a','opus'].contains(ext)) {
                type = 'audio';
              } else if (['jpg','jpeg','png','gif','webp','bmp','svg','ico','avif'].contains(ext)) {
                type = 'image';
              } else if (['pdf','epub','doc','docx','odt','rtf','pages','xls','xlsx','ppt','pptx','txt','csv'].contains(ext)) {
                type = 'document';
              } else {
                type = 'other';
              }
              final list = _tabMedia.putIfAbsent(tab.id, () => []);
              final exists = list.any((m) => m.url == url);
              if (!exists) {
                list.add(MediaItem(url: url, type: type, title: filename));
                setState(() {});
              }
            }
          } catch (_) {}
        });
        ctrl.addJavaScriptHandler(handlerName: 'popupBlocked', callback: (args) {
          if (!inFront()) return;
          final now = DateTime.now();
          if (_lastPopupToast != null && now.difference(_lastPopupToast!) < const Duration(seconds: 3)) return;
          _lastPopupToast = now;
          final url = args.isNotEmpty ? args[0] as String : '';
          String label = 'Popup blocked';
          if (url.isNotEmpty) {
            try { label += ': ${Uri.parse(url).host}'; } catch (_) {}
          }
          _showToast(label);
        });
        if (!tab.incognito) {
          ctrl.addJavaScriptHandler(
            handlerName: 'MakawPasswordFieldFocused',
            callback: (args) async {
              if (!inFront()) return;
              final data = args.isNotEmpty && args[0] is Map
                  ? Map<String, dynamic>.from(args[0] as Map)
                  : <String, dynamic>{};
              final kind = data['kind']?.toString() ?? 'password';
              final reportedUrl = data['url']?.toString() ?? '';
              String candidateUrl = tab.url;
              try {
                final topUrl = (await ctrl.getUrl())?.toString() ?? tab.url;
                candidateUrl = topUrl;
                if (reportedUrl.trim().isNotEmpty &&
                    PasswordFillPolicy.isEligibleHttpsOrigin(reportedUrl) &&
                    PasswordFillPolicy.hostsRelated(topUrl, reportedUrl)) {
                  candidateUrl = reportedUrl;
                }
              } catch (_) {
                if (reportedUrl.trim().isNotEmpty &&
                    PasswordFillPolicy.isEligibleHttpsOrigin(reportedUrl) &&
                    PasswordFillPolicy.hostsRelated(tab.url, reportedUrl)) {
                  candidateUrl = reportedUrl;
                }
              }
              unawaited(
                _maybePromptPasswordAutofill(
                  candidateUrl,
                  fromPasswordField: kind != 'username',
                ),
              );
            },
          );
          ctrl.addJavaScriptHandler(
            handlerName: 'MakawLoginSubmitted',
            callback: (args) async {
              if (!inFront()) return;
              final data = args.isNotEmpty && args[0] is Map
                  ? Map<String, dynamic>.from(args[0] as Map)
                  : <String, dynamic>{};
              final reportedUrl = data['url']?.toString() ?? '';
              if (reportedUrl.isEmpty ||
                  !PasswordFillPolicy.isEligibleHttpsOrigin(reportedUrl)) {
                return;
              }
              try {
                final topUrl =
                    (await ctrl.getUrl())?.toString() ?? tab.url;
                if (!PasswordFillPolicy.hostsRelated(topUrl, reportedUrl)) {
                  return;
                }
              } catch (_) {
                return;
              }
              unawaited(_maybeOfferSaveLogin(reportedUrl, ctrl));
            },
          );
        }
        ctrl.addJavaScriptHandler(handlerName: 'popUnderDetected', callback: (args) {
          if (!inFront()) return;
          _showToast('Pop-under attempt detected and blocked');
        });
        ctrl.addJavaScriptHandler(handlerName: 'typosquatWarning', callback: (args) {
          if (!inFront()) return;
          try {
            final data = args.isNotEmpty && args[0] is Map ? Map<String, dynamic>.from(args[0]) : {};
            final host = data['host'] as String? ?? '';
            final reason = data['reason'] as String? ?? '';
            if (host.isNotEmpty) {
              _showToast('Suspicious site: $host ($reason)');
            }
          } catch (_) {}
        });
      },
      onLongPressHitTestResult: (ctrl, hitTestResult) async {
        if (!inFront() || !_isLiveBrowserTab(tab)) return;
        if (hitTestResult.type == InAppWebViewHitTestResultType.IMAGE_TYPE &&
            (hitTestResult.extra?.isNotEmpty ?? false)) {
          handleWebLongPress(
            context,
            hitTestResult,
            onSavePrivate: tab.incognito
                ? (url) => _handleDownloadRequest(url, source: tab)
                : null,
          );
          return;
        }
        if (hitTestResult.type == InAppWebViewHitTestResultType.SRC_ANCHOR_TYPE ||
            hitTestResult.type == InAppWebViewHitTestResultType.SRC_IMAGE_ANCHOR_TYPE) {
          final rawExtra = hitTestResult.extra?.trim() ?? '';
          String linkUrl = rawExtra;
          String? imageUrl;
          if (hitTestResult.type == InAppWebViewHitTestResultType.SRC_IMAGE_ANCHOR_TYPE) {
            if (rawExtra.isNotEmpty) imageUrl = rawExtra;
            try {
              final href = await ctrl.evaluateJavascript(
                source: '(window.__makawLastTap && window.__makawLastTap.href) ? window.__makawLastTap.href : ""',
              );
              final resolvedHref = href?.toString().trim() ?? '';
              if (resolvedHref.startsWith('http://') || resolvedHref.startsWith('https://')) {
                linkUrl = resolvedHref;
              }
            } catch (_) {}
          }
          if (linkUrl.isNotEmpty && mounted) {
            _showLinkLongPressSheet(linkUrl: linkUrl, imageUrl: imageUrl, source: tab);
          }
        }
      },
      shouldOverrideUrlLoading: (ctrl, navAction) async {
        if (!view.isCurrent) return NavigationActionPolicy.CANCEL;
        final url = navAction.request.url.toString();
        String? currentUrl = tab.url;
        try {
          final curUri = await ctrl.getUrl();
          if (!view.isCurrent) return NavigationActionPolicy.CANCEL;
          if (curUri != null && curUri.toString().isNotEmpty) {
            currentUrl = curUri.toString();
          }
        } catch (_) {}
        final shieldForPage = _contentBlocker.isShieldEnabledForUrl(currentUrl ?? tab.url);
        final decision = BrowserNavigationPolicy.decideMainNavigation(
          targetUrl: url,
          currentUrl: currentUrl,
          contentBlocked: shieldForPage && _contentBlocker.shouldBlockUrl(url),
          adBlocked: shieldForPage && _adBlocker.isBlocked(url),
        );
        switch (decision.action) {
          case MainNavigationAction.allow:
            return NavigationActionPolicy.ALLOW;
          case MainNavigationAction.cancel:
            return NavigationActionPolicy.CANCEL;
          case MainNavigationAction.launchExternal:
            try {
              final uri = Uri.parse(url);
              if (await canLaunchUrl(uri) && inFront()) {
                await launchUrl(uri, mode: LaunchMode.externalApplication);
              }
            } catch (_) {}
            return NavigationActionPolicy.CANCEL;
          case MainNavigationAction.loadFallback:
            try {
              final uri = Uri.parse(url);
              if (await canLaunchUrl(uri) && inFront()) {
                await launchUrl(uri, mode: LaunchMode.externalApplication);
              } else if (inFront() && decision.fallbackUrl != null) {
                unawaited(ctrl.loadUrl(urlRequest: URLRequest(url: WebUri(decision.fallbackUrl!))));
              }
            } catch (_) {}
            return NavigationActionPolicy.CANCEL;
        }
      },
      onLoadStart: (ctrl, url) async {
        if (!view.isCurrent || url == null || url.toString() == 'about:blank') return;
        view.pageStarted();
        final urlStr = url.toString();
        final tabId = tab.id;
        final shieldForPage = _contentBlocker.isShieldEnabledForUrl(urlStr);
        if (BrowserNavigationPolicy.shouldAbortLoadStart(
          url: urlStr,
          contentBlocked: shieldForPage && _contentBlocker.shouldBlockUrl(urlStr),
          adBlocked: shieldForPage && _adBlocker.isBlocked(urlStr),
        )) {
          _incrementBlockedCount(tab.id);
          debugPrint('MAKAW-LOADSTART intercepted spam redirect: $urlStr');
          await ctrl.stopLoading();
          if (await ctrl.canGoBack()) {
            await ctrl.goBack();
          }
          return;
        }
        _tabMedia[tabId]?.clear();
        _tabProgress[tabId] = 0;
        _tabBlockedCount[tabId] = 0;
        _dialogShield.resetTab(tabId);
        // Navigating elsewhere abandons any pending auto-retry.
        if (_autoReloadUrls[tabId] != null &&
            _autoReloadUrls[tabId] != urlStr) {
          _cancelAutoReload(tabId);
        }
        _tabErrorUrls.remove(tabId);
        _tabErrorMessages.remove(tabId);
        if (inFront()) {
          _lastScrollY = 0;
          _dockScrollController.resetForNavigation(tabId: tabId);
          _browserDockVisible = _dockScrollController.dockVisible;
        }
        _onBrowserNavigation(tab, urlStr);
        setState(() {});
      },
      onLoadStop: (ctrl, url) async {
        if (!view.isCurrent || url == null || url.toString() == 'about:blank') return;
        final current = view.checkpoint();
        final urlStr = url.toString();
        final tabId = tab.id;
        _tabProgress[tabId] = 100;
        // Genuine success clears the auto-reload ladder for this tab.
        if (!_tabErrorUrls.containsKey(tabId)) _cancelAutoReload(tabId);
        final targetY = _pendingScrollRestore.remove(tabId);
        if (targetY != null) {
          Future.delayed(const Duration(milliseconds: 400), () {
            if (!current()) return;
            ctrl.evaluateJavascript(
              source: 'window.scrollTo(0, ${targetY.toStringAsFixed(0)});',
            ).catchError((_) {});
            debugPrint('MAKAW-SESSION restored scroll y=$targetY');
          });
        }
        refresh?.endRefreshing();
        if (inFront()) {
          setState(() {
            _searchSuggestions = [];
            _suggestions = [];
          });
        } else {
          setState(() {});
        }
        try {
          final title = await ctrl.getTitle();
          if (!current()) return;
          final pageTitle = (title == null || title.isEmpty || title == 'about:blank')
              ? urlStr
              : title;
          // In-memory origin title cache helps resolve movie/series names across
          // redirects onto file hosts (and is cleared when tabs close, even in Incognito).
          _recordTabDownloadContext(tabId, title: pageTitle, url: urlStr);
          if (!tab.incognito) {
            // History is written on load STOP (not start) so redirect hops and
            // tracking variants don't pollute it with duplicate rows.
            _addHistoryEntry(tab, urlStr, pageTitle);
          }
        } catch (_) {
          if (!current()) return;
          if (!tab.incognito) {
            _addHistoryEntry(tab, urlStr, urlStr);
          }
        }
        final cbScript = _contentBlocker.fullUserScript;
        final shieldEnabledForPage = _contentBlocker.isShieldEnabledForUrl(urlStr);
        final urlLower = urlStr.toLowerCase();
        final skipBlocker = !shieldEnabledForPage ||
            _isTrustedSite(urlStr) ||
            urlLower.contains('accounts.google') ||
            urlLower.contains('consent.google') ||
            urlLower.contains('play.google') ||
            urlLower.contains('myaccount.google') ||
            urlLower.contains('youtube.com/embed') ||
            urlLower.contains('github.com') ||
            urlLower.contains('facebook.com') ||
            urlLower.contains('apple.com') ||
            urlLower.contains('login.microsoftonline') ||
            urlLower.contains('discord.com') ||
            urlLower.contains('reddit.com') ||
            urlLower.contains('twitter.com') ||
            urlLower.contains('x.com') ||
            urlLower.contains('linkedin.com');
        if (!skipBlocker && cbScript.isNotEmpty) {
          ctrl
              .evaluateJavascript(source: _checkedScript('blocker', cbScript))
              .catchError((_) {});
        }
        _injectTapObserverScript(ctrl);
        if (!tab.incognito &&
            PasswordFillPolicy.isEligibleHttpsOrigin(urlStr)) {
          _injectPasswordFocusObserver(ctrl);
        }
        if (shieldEnabledForPage) {
          _injectNavigationGuardScript(ctrl);
        }
        _injectFilePickerScript(ctrl);
        if (!skipBlocker) {
          _injectMediaSnifferScript(ctrl);
          _injectDownloadInterceptorScript(ctrl);
        }
        _injectMediaSessionBridge(ctrl);
      },
      onDownloadStartRequest: (ctrl, downloadStartRequest) async {
        if (!inFront()) return;
        final fileUrl = downloadStartRequest.url.toString();
        String filename = downloadStartRequest.suggestedFilename ?? '';
        final downloadName = filename.isNotEmpty ? filename : fileUrl;
        if (_contentBlocker.blockDriveByDownloads &&
            _contentBlocker.isShieldEnabledForUrl(tab.url) &&
            _contentBlocker.isDangerousDownload(downloadName) &&
            !BrowserNavigationPolicy.isSafeDownloadContext(tab.url, fileUrl)) {
          if (!mounted) return;
          final proceed = await showDialog<bool>(
            context: context,
            builder: (ctx) {
              final c = MakawColors.of(ctx);
              return AlertDialog(
                backgroundColor: c.popupBg,
                title: Text('Suspicious download',
                    style: TextStyle(color: c.textPrimary, fontWeight: FontWeight.bold)),
                content: Text(
                  'This page is trying to download an executable file:\n\n$downloadName\n\n'
                  'Only continue if you trust this site.',
                  style: TextStyle(color: c.textMuted, fontSize: 14),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.of(ctx).pop(false),
                    child: Text('Cancel', style: TextStyle(color: c.textMuted)),
                  ),
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF14B8A6),
                      foregroundColor: Colors.white,
                    ),
                    onPressed: () => Navigator.of(ctx).pop(true),
                    child: const Text('Download anyway'),
                  ),
                ],
              );
            },
          );
          if (proceed != true || !inFront()) return;
        }
        String? linkText;
        String? jsTitleHint;
        try {
          final rawHint = await ctrl
              .evaluateJavascript(
                source: 'JSON.stringify(window._makawLastDownloadHint || null)',
              )
              .timeout(const Duration(milliseconds: 200));
          if (rawHint is String && rawHint.isNotEmpty && rawHint != 'null') {
            final decoded = jsonDecode(rawHint);
            if (decoded is Map) {
              linkText = decoded['linkText']?.toString();
              final og = decoded['ogTitle']?.toString() ?? '';
              final h1 = decoded['h1']?.toString() ?? '';
              jsTitleHint = og.isNotEmpty ? og : (h1.isNotEmpty ? h1 : null);
            }
          }
        } catch (_) {}
        final reqHeaders = <String, String>{};
        if (tab.url.startsWith('http://') || tab.url.startsWith('https://')) {
          reqHeaders['Referer'] = tab.url;
        }
        final dlUa = downloadStartRequest.userAgent?.trim() ?? '';
        if (dlUa.isNotEmpty) {
          reqHeaders['User-Agent'] = dlUa;
        }
        if (!tab.incognito) {
          try {
            final cookies = await CookieManager.instance()
                .getCookies(url: downloadStartRequest.url)
                .timeout(const Duration(milliseconds: 250));
            if (cookies.isNotEmpty) {
              final cookieHeader = cookies
                  .map((c) => '${c.name}=${c.value}')
                  .where((pair) => !pair.startsWith('='))
                  .join('; ');
              if (cookieHeader.isNotEmpty) {
                reqHeaders['Cookie'] = cookieHeader;
              }
            }
          } catch (_) {}
        }
        await _handleDownloadRequest(
          fileUrl,
          source: tab,
          filename: filename.isEmpty ? null : filename,
          contentDisposition: downloadStartRequest.contentDisposition,
          linkText: linkText,
          pageTitle: jsTitleHint ?? tab.title,
          pageUrl: tab.url,
          contentType: downloadStartRequest.mimeType,
          requestHeaders: reqHeaders.isEmpty ? null : reqHeaders,
        );
      },
      onProgressChanged: (ctrl, progress) {
        if (!view.isCurrent) return;
        final prev = _tabProgress[tab.id];
        if (prev == progress) return;
        _tabProgress[tab.id] = progress;
        if (tab.id == _activeBrowserTabId && (progress < 100 || prev != 100)) {
          setState(() {});
        }
      },
      onReceivedError: (ctrl, request, error) {
        if (!view.isCurrent) return;
        if (request.isForMainFrame ?? false) {
          debugPrint('MAKAW-WVERROR ${error.type} ${error.description} ${request.url}');
        }
        if (request.isForMainFrame ?? false) {
          _tabErrorUrls[tab.id] = request.url.toString();
          _tabErrorMessages[tab.id] = error.description;
          _tabProgress[tab.id] = 100;
          if (inFront()) _showToast('${error.description} (${error.type})');
          setState(() {});
          if (BrowserAutoReloadPolicy.isRetryableLoadError(
            error.type.toString(),
            error.description,
          )) {
            _scheduleAutoReload(tab.id, request.url.toString(), ctrl);
          }
        }
      },
      // Leave certificate validation and error handling to the WebView.
      // Until there is origin-scoped approval, deny website requests without
      // opening an OS permission prompt on a site's behalf.
      onPermissionRequest: (_, _) async =>
          PermissionResponse(action: PermissionResponseAction.DENY),
      onJsAlert: (ctrl, req) async {
        final originUrl = req.url?.toString() ?? tab.url;
        final decision = _dialogShield.evaluate(tabId: tab.id, url: originUrl);
        if (!inFront() || decision == DialogShieldDecision.suppress || !mounted) {
          _notifyDialogSuppressed();
          return JsAlertResponse(
            handledByClient: true,
            action: JsAlertResponseAction.CONFIRM,
          );
        }
        final host = Uri.tryParse(originUrl)?.host ?? 'This site';
        var suppressMore = false;
        await showDialog<void>(
          context: context,
          barrierDismissible: true,
          builder: (ctx) => StatefulBuilder(
            builder: (ctx, setDlgState) => AlertDialog(
              title: Text(host.isEmpty ? 'Page message' : '$host says'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SelectableText(req.message ?? ''),
                    if (decision == DialogShieldDecision.allowWithSuppressOption) ...[
                      const SizedBox(height: 12),
                      CheckboxListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        value: suppressMore,
                        title: const Text("Don't allow more dialogs from this site", style: TextStyle(fontSize: 13)),
                        onChanged: (v) => setDlgState(() => suppressMore = v ?? false),
                      ),
                    ],
                  ],
                ),
              ),
              actions: [
                FilledButton(
                  onPressed: () {
                    if (suppressMore) {
                      _dialogShield.suppressOrigin(tabId: tab.id, url: originUrl);
                    }
                    Navigator.of(ctx).pop();
                  },
                  child: const Text('OK'),
                ),
              ],
            ),
          ),
        );
        return JsAlertResponse(
          handledByClient: true,
          action: JsAlertResponseAction.CONFIRM,
        );
      },
      onJsConfirm: (ctrl, req) async {
        final originUrl = req.url?.toString() ?? tab.url;
        final decision = _dialogShield.evaluate(tabId: tab.id, url: originUrl);
        if (!inFront() || decision == DialogShieldDecision.suppress || !mounted) {
          _notifyDialogSuppressed();
          return JsConfirmResponse(
            handledByClient: true,
            action: JsConfirmResponseAction.CANCEL,
          );
        }
        final host = Uri.tryParse(originUrl)?.host ?? 'This site';
        var suppressMore = false;
        final ok = await showDialog<bool>(
          context: context,
          barrierDismissible: true,
          builder: (ctx) => StatefulBuilder(
            builder: (ctx, setDlgState) => AlertDialog(
              title: Text(host.isEmpty ? 'Confirm' : '$host says'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SelectableText(req.message ?? ''),
                    if (decision == DialogShieldDecision.allowWithSuppressOption) ...[
                      const SizedBox(height: 12),
                      CheckboxListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        value: suppressMore,
                        title: const Text("Don't allow more dialogs from this site", style: TextStyle(fontSize: 13)),
                        onChanged: (v) => setDlgState(() => suppressMore = v ?? false),
                      ),
                    ],
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () {
                    if (suppressMore) {
                      _dialogShield.suppressOrigin(tabId: tab.id, url: originUrl);
                    }
                    Navigator.of(ctx).pop(false);
                  },
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: () {
                    if (suppressMore) {
                      _dialogShield.suppressOrigin(tabId: tab.id, url: originUrl);
                    }
                    Navigator.of(ctx).pop(true);
                  },
                  child: const Text('OK'),
                ),
              ],
            ),
          ),
        );
        return JsConfirmResponse(
          handledByClient: true,
          action: (ok ?? false) ? JsConfirmResponseAction.CONFIRM : JsConfirmResponseAction.CANCEL,
        );
      },
      onJsPrompt: (ctrl, req) async {
        final originUrl = req.url?.toString() ?? tab.url;
        final decision = _dialogShield.evaluate(tabId: tab.id, url: originUrl);
        if (!inFront() || decision == DialogShieldDecision.suppress || !mounted) {
          _notifyDialogSuppressed();
          return JsPromptResponse(
            handledByClient: true,
            action: JsPromptResponseAction.CANCEL,
          );
        }
        final host = Uri.tryParse(originUrl)?.host ?? 'This site';
        final textCtrl = TextEditingController(text: req.defaultValue ?? '');
        var suppressMore = false;
        final value = await showDialog<String>(
          context: context,
          barrierDismissible: true,
          builder: (ctx) => StatefulBuilder(
            builder: (ctx, setDlgState) => AlertDialog(
              title: Text(host.isEmpty ? 'Prompt' : '$host says'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if ((req.message ?? '').isNotEmpty) ...[
                      SelectableText(req.message!),
                      const SizedBox(height: 10),
                    ],
                    TextField(
                      controller: textCtrl,
                      autofocus: true,
                      decoration: const InputDecoration(border: OutlineInputBorder()),
                    ),
                    if (decision == DialogShieldDecision.allowWithSuppressOption) ...[
                      const SizedBox(height: 12),
                      CheckboxListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        value: suppressMore,
                        title: const Text("Don't allow more dialogs from this site", style: TextStyle(fontSize: 13)),
                        onChanged: (v) => setDlgState(() => suppressMore = v ?? false),
                      ),
                    ],
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () {
                    if (suppressMore) {
                      _dialogShield.suppressOrigin(tabId: tab.id, url: originUrl);
                    }
                    Navigator.of(ctx).pop(null);
                  },
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: () {
                    if (suppressMore) {
                      _dialogShield.suppressOrigin(tabId: tab.id, url: originUrl);
                    }
                    Navigator.of(ctx).pop(textCtrl.text);
                  },
                  child: const Text('OK'),
                ),
              ],
            ),
          ),
        );
        textCtrl.dispose();
        return JsPromptResponse(
          handledByClient: true,
          value: value ?? '',
          action: value != null ? JsPromptResponseAction.CONFIRM : JsPromptResponseAction.CANCEL,
        );
      },
      onJsBeforeUnload: (ctrl, req) async {
        final originUrl = req.url?.toString() ?? tab.url;
        if (!inFront() || !mounted || BrowserDialogShield.shouldAutoAllowBeforeUnload(originUrl)) {
          return JsBeforeUnloadResponse(
            handledByClient: true,
            action: JsBeforeUnloadResponseAction.CONFIRM,
          );
        }
        final leave = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Leave page?'),
            content: const Text('Changes you made on this page may not be saved.'),
            actions: [
              TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Stay')),
              FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Leave')),
            ],
          ),
        );
        return JsBeforeUnloadResponse(
          handledByClient: true,
          action: (leave ?? true) ? JsBeforeUnloadResponseAction.CONFIRM : JsBeforeUnloadResponseAction.CANCEL,
        );
      },
      onEnterFullscreen: (ctrl) {
        if (inFront()) setState(() => _isFullscreen = true);
      },
      onExitFullscreen: (ctrl) {
        if (inFront()) setState(() => _isFullscreen = false);
      },
      onScrollChanged: (ctrl, x, y) {
        if (!inFront()) return;
        final dy = y.toDouble();
        _lastScrollY = dy;
        if (_dockScrollController.onScroll(tabId: tab.id, y: dy)) {
          setState(() => _browserDockVisible = _dockScrollController.dockVisible);
        }
      },
    );
  }

  /// Wraps an injected script so a parse/runtime error is logged with the
  /// script's name instead of an anonymous "Uncaught SyntaxError".
  String _checkedScript(String name, String source) {
    return '(function(){try{eval(${jsonEncode(source)});}catch(e){'
        "console.log('MAKAW-SCRIPT-ERR $name: '+(e&&e.message?e.message:e));}})();";
  }

  /// Records the last trusted tap on every page, including trusted sites
  /// where the full navigation guard intentionally does nothing.
  void _injectTapObserverScript(InAppWebViewController c) {
    c
        .evaluateJavascript(source: _checkedScript(
          'tap-observer',
          BrowserNavigationPolicy.buildTapObserverScript(),
        ))
        .catchError((_) {});
  }

  /// Installs the passive password-field focus observer and the login
  /// submit observer. Neither sends credential values; the host re-checks
  /// the active HTTPS origin before prompting or offering to save.
  void _injectPasswordFocusObserver(InAppWebViewController c) {
    c
        .evaluateJavascript(source: _checkedScript(
          'password-focus',
          PasswordFillPolicy.buildPasswordFocusObserverScript(),
        ))
        .catchError((_) {});
    c
        .evaluateJavascript(source: _checkedScript(
          'login-submit',
          PasswordFillPolicy.buildLoginSubmitObserverScript(),
        ))
        .catchError((_) {});
  }

  /// Injects the navigation guard into the page's *main* world so its
  /// window.open wrapper and tap observer actually govern page scripts.
  /// Document-start user scripts are isolated-world on Android and were
  /// verified invisible to pages on device (fixture: `wrapped=false`).
  void _injectNavigationGuardScript(InAppWebViewController c) {
    c
        .evaluateJavascript(
            source: _checkedScript('anti-tapjack', _antiTapjackScript()))
        .catchError((_) {});
  }

  void _injectFilePickerScript(InAppWebViewController c) {
    c.evaluateJavascript(source: _checkedScript('file-picker', '''
(function() {
  if (window._makawFilePicker) return;
  window._makawFilePicker = true;
  var _inputRef = null;
  document.addEventListener('click', async function(e) {
    var el = e.target;
    if (el.tagName !== 'INPUT' || el.type !== 'file') return;
    e.preventDefault();
    _inputRef = el;
    var accept = el.getAttribute('accept') || '';
    var multiple = el.hasAttribute('multiple');
    try {
      var result = await flutter_inappwebview.callHandler('MakawFilePickerChannel', {
        accept: accept,
        multiple: multiple
      });
      if (result && result.length > 0) {
        var dt = new DataTransfer();
        for (var i = 0; i < result.length; i++) {
          var fd = result[i];
          var bin = atob(fd.bytes);
          var buf = new Uint8Array(bin.length);
          for (var j = 0; j < bin.length; j++) buf[j] = bin.charCodeAt(j);
          var file = new File([buf], fd.filename, {type: fd.mimeType || 'application/octet-stream'});
          dt.items.add(file);
        }
        _inputRef.files = dt.files;
        _inputRef.dispatchEvent(new Event('change', {bubbles: true}));
      }
    } catch(e) {
      console.error('Makaw file picker error:', e);
    }
  });
})();
''')).catchError((_) {});
  }

  void _injectMediaSnifferScript(InAppWebViewController c) {
    c.evaluateJavascript(source: _checkedScript('media-sniffer', '''
(function() {
  if (window._makawMediaSnifferIntervalIds) {
    window._makawMediaSnifferIntervalIds.forEach(clearInterval);
  }
  window._makawMediaSnifferIntervalIds = [];
  if (window._makawMediaSniffer) return;
  window._makawMediaSniffer = true;

  var knownQualities = ['2160p','4k','1440p','2k','1080p','full hd','hd','720p','480p','360p','240p','144p'];
  var videoExts = ['mp4','webm','mkv','avi','mov','flv','wmv','m3u8','mpd','ts'];
  var audioExts = ['mp3','wav','flac','ogg','aac','m4a','opus'];
  var imageExts = ['jpg','jpeg','png','gif','webp','bmp','svg','ico','avif'];
  var docExts = ['pdf','epub','doc','docx','odt','rtf','pages','xls','xlsx','ppt','pptx','txt','csv'];
  var allExts = videoExts.concat(audioExts).concat(imageExts).concat(docExts);

  function classifyExt(ext) {
    if (videoExts.indexOf(ext) >= 0) return 'video';
    if (audioExts.indexOf(ext) >= 0) return 'audio';
    if (imageExts.indexOf(ext) >= 0) return 'image';
    if (docExts.indexOf(ext) >= 0) return 'document';
    return 'other';
  }

  function isDownloadableUrl(url) {
    if (!url || !url.startsWith('http')) return false;
    var ext = url.split('?')[0].split('#')[0].split('.').pop().toLowerCase();
    return allExts.indexOf(ext) >= 0;
  }

  function extractTitle(src, el) {
    var t = (el && (el.getAttribute('title') || el.getAttribute('alt') || el.getAttribute('aria-label') || '')) || '';
    if (!t) {
      var fig = el && el.closest('figure');
      if (fig) t = (fig.querySelector('figcaption') || {}).innerText || '';
    }
    var link = el && el.closest('a');
    if (!t && link) t = link.getAttribute('download') || link.getAttribute('title') || '';
    if (!t) { t = src.split('/').pop().split('?')[0].split('#')[0] || ''; }
    return decodeURIComponent(t);
  }

  function guessQuality(src, videoEl) {
    var formats = [];
    var label = '';
    var meta = src + ' ' + (videoEl ? ((videoEl.className || '') + ' ' + (videoEl.id || '') + ' ' + (videoEl.getAttribute('title') || '')) : '');
    var lower = meta.toLowerCase();
    for (var i = 0; i < knownQualities.length; i++) {
      if (lower.indexOf(knownQualities[i]) >= 0) {
        label = knownQualities[i].charAt(0).toUpperCase() + knownQualities[i].slice(1);
        break;
      }
    }
    var h = videoEl ? videoEl.videoHeight : 0;
    if (!label && h > 0) {
      if (h >= 2160) label = '4K';
      else if (h >= 1440) label = '2K';
      else if (h >= 1080) label = '1080p';
      else if (h >= 720) label = '720p';
      else if (h >= 480) label = '480p';
      else if (h >= 360) label = '360p';
    }
    if (label || h > 0) {
      formats.push({label: label || h + 'p', url: src, mimeType: '', height: h, bitrate: 0});
    }
    return formats;
  }

  function tryParseHlsManifest(url) {
    return fetch(url, {method: 'HEAD', mode: 'cors'}).then(function(r) {
      if (!r.ok) return null;
      return fetch(url).then(function(res) { return res.text(); }).then(function(text) {
        var formats = [];
        var lines = text.split('\\n');
        var currentRes = '';
        for (var i = 0; i < lines.length; i++) {
          var l = lines[i].trim();
          if (l.indexOf('RESOLUTION=') >= 0) {
            var m = l.match(/RESOLUTION=(\\d+)x(\\d+)/);
            if (m) currentRes = m[2] + 'p';
          } else if (l.startsWith('http') && isDownloadableUrl(l)) {
            formats.push({label: currentRes || 'auto', url: l.startsWith('http') ? l : new URL(l, url).href, mimeType: 'application/vnd.apple.mpegurl', height: parseInt(currentRes) || 0, bitrate: 0});
            currentRes = '';
          } else if (l.indexOf('BANDWIDTH=') >= 0 && currentRes === '') {
            var b = l.match(/BANDWIDTH=(\\d+)/);
            if (b) currentRes = Math.round(parseInt(b[1]) / 1000) + 'k';
          }
        }
        return formats.length > 0 ? {url: url, formats: formats} : null;
      }).catch(function() { return null; });
    }).catch(function() { return null; });
  }

  function scanMedia() {
    var results = [];
    var seen = {};

    // 1. Scan <video> elements
    document.querySelectorAll('video').forEach(function(v) {
      var src = v.currentSrc || v.src || '';
      if (isDownloadableUrl(src) && !seen[src]) {
        seen[src] = true;
        results.push({url: src, type: 'video', title: extractTitle(src, v), formats: guessQuality(src, v)});
      }
      v.querySelectorAll('source').forEach(function(s) {
        if (isDownloadableUrl(s.src) && !seen[s.src]) {
          seen[s.src] = true;
          results.push({url: s.src, type: 'video', title: extractTitle(s.src, v), formats: guessQuality(s.src, v)});
        }
      });
    });

    // 2. Scan <audio> elements
    document.querySelectorAll('audio').forEach(function(a) {
      var src = a.currentSrc || a.src || '';
      if (isDownloadableUrl(src) && !seen[src]) {
        seen[src] = true;
        results.push({url: src, type: 'audio', title: extractTitle(src, a), formats: []});
      }
      a.querySelectorAll('source').forEach(function(s) {
        if (isDownloadableUrl(s.src) && !seen[s.src]) {
          seen[s.src] = true;
          results.push({url: s.src, type: 'audio', title: extractTitle(s.src, a), formats: []});
        }
      });
    });

    // 3. Scan <img> elements
    document.querySelectorAll('img').forEach(function(img) {
      var src = img.getAttribute('src') || img.getAttribute('data-src') || img.getAttribute('data-lazy-src') || '';
      if (src && !seen[src]) {
        var ext = src.split('?')[0].split('#')[0].split('.').pop().toLowerCase();
        if (imageExts.indexOf(ext) >= 0 && src.startsWith('http')) {
          seen[src] = true;
          results.push({url: src, type: 'image', title: extractTitle(src, img), formats: []});
        }
      }
    });

    // 4. Scan <a> links for downloadable files
    document.querySelectorAll('a[href]').forEach(function(a) {
      var href = a.href;
      if (!href || !href.startsWith('http') || seen[href]) return;
      var ext = href.split('?')[0].split('#')[0].split('.').pop().toLowerCase();
      var type = classifyExt(ext);
      if (type !== 'other' && !seen[href]) {
        seen[href] = true;
        results.push({url: href, type: type, title: extractTitle(href, a), formats: []});
      }
    });

    // 5. HLS / DASH in attributes
    document.querySelectorAll('[src*=".m3u8"],[src*=".mpd"],[data-url*=".m3u8"],[data-url*=".mpd"],[href*=".m3u8"],[href*=".mpd"]').forEach(function(el) {
      var src = el.getAttribute('src') || el.getAttribute('data-url') || el.getAttribute('href') || '';
      if (isDownloadableUrl(src) && !seen[src]) {
        seen[src] = true;
        results.push({url: src, type: 'video', title: extractTitle(src, null), formats: []});
      }
    });

    // 6. JSON-LD VideoObject
    document.querySelectorAll('script[type="application/ld+json"]').forEach(function(s) {
      try {
        var data = JSON.parse(s.textContent);
        var videos = [];
        if (Array.isArray(data)) { data.forEach(function(d) { if (d['@type'] === 'VideoObject') videos.push(d); }); }
        else if (data['@type'] === 'VideoObject') videos.push(data);
        else if (data['@graph']) data['@graph'].forEach(function(g) { if (g['@type'] === 'VideoObject') videos.push(g); });
        videos.forEach(function(v) {
          var src = v.contentUrl || v.embedUrl || v.url || '';
          if (isDownloadableUrl(src) && !seen[src]) {
            seen[src] = true;
            results.push({url: src, type: 'video', title: v.name || v.description || '', formats: []});
          }
        });
      } catch(e) {}
    });

    // 7. Open Graph / Twitter meta
    var metaSrc = '';
    var meta = document.querySelector('meta[property="og:video:url"], meta[property="og:video"], meta[property="twitter:player:stream"], meta[property="og:image"], meta[property="twitter:image"]');
    if (meta) metaSrc = meta.getAttribute('content') || '';
    if (isDownloadableUrl(metaSrc) && !seen[metaSrc]) {
      seen[metaSrc] = true;
      results.push({url: metaSrc, type: metaSrc.match(/\\.(jpg|jpeg|png|gif|webp)/i) ? 'image' : 'video', title: extractTitle(metaSrc, null), formats: []});
    }

    // 8. Embed/iframe sources
    document.querySelectorAll('iframe[src]').forEach(function(f) {
      var src = f.src || '';
      if ((src.indexOf('youtube.com/embed/') >= 0 || src.indexOf('player.vimeo.com') >= 0 || src.indexOf('dailymotion.com/embed') >= 0) && !seen[src]) {
        seen[src] = true;
        results.push({url: src, type: 'video', title: f.getAttribute('title') || f.getAttribute('aria-label') || '', formats: []});
      }
    });

    // 9. Inline scripts for URLs (run once per page load so video frames never drop)
    if (!window._makawSnifferScriptsDone) {
      window._makawSnifferScriptsDone = true;
      document.querySelectorAll('script:not([src])').forEach(function(s) {
        var text = s.textContent || '';
        if (text.length > 150000) return;
        var urlMatches = text.match(/https?:\\/\\/[^\\"'\\s]+(?:mp4|webm|mkv|m3u8|mpd|jpg|jpeg|png|pdf)(?:[?#][^\\"'\\s]*)?/gi);
        if (urlMatches) {
          urlMatches.forEach(function(u) {
            u = u.replace(/\\u0026/g, '&').replace(/\\\//g, '/');
            if (isDownloadableUrl(u) && !seen[u]) {
              seen[u] = true;
              results.push({url: u, type: classifyExt(u.split('?')[0].split('.').pop().toLowerCase()), title: '', formats: []});
            }
          });
        }
      });
    }

    // 10. Try fetching HLS/DASH manifests
    var manifestUrls = results.filter(function(r) { return r.url.indexOf('.m3u8') >= 0; });
    if (manifestUrls.length > 0) {
      manifestUrls.forEach(function(m) {
        tryParseHlsManifest(m.url).then(function(parsed) {
          if (parsed && parsed.formats && parsed.formats.length > 0) {
            m.formats = parsed.formats;
            flutter_inappwebview.callHandler('MakawMediaSnifferChannel', [m]);
          }
        });
      });
    }

    if (results.length > 0) {
      flutter_inappwebview.callHandler('MakawMediaSnifferChannel', results);
    }
  }

  scanMedia();
  window._makawMediaSnifferIntervalIds.push(setInterval(function() {
    var v = document.querySelector('video');
    if (v && !v.paused && !v.ended) return;
    scanMedia();
  }, 8000));
  var origPushState = history.pushState;
  history.pushState = function() { origPushState.apply(this, arguments); window._makawSnifferScriptsDone = false; setTimeout(scanMedia, 1200); };
  window.addEventListener('popstate', function() { window._makawSnifferScriptsDone = false; setTimeout(scanMedia, 1200); });
})();
''')).catchError((_) {});
  }

  void _injectDownloadInterceptorScript(InAppWebViewController c) {
    c.evaluateJavascript(source: _checkedScript('download', '''
(function() {
  if (window._makawDownloadIntervalIds) {
    window._makawDownloadIntervalIds.forEach(clearInterval);
  }
  window._makawDownloadIntervalIds = [];
  if (!window._makawBlobUrls) window._makawBlobUrls = [];
  if (window._makawDownloadInit) return;
  window._makawDownloadInit = true;

  var binaryExts = ['zip','rar','7z','tar','gz','apk','exe','msi','iso','img','dmg','deb','rpm'];

  function sendDownload(url, filename) {
    if (!url || url.startsWith('javascript:') || url.startsWith('about:')) return;
    flutter_inappwebview.callHandler('MakawDownloadChannel', JSON.stringify({url: url, filename: filename || ''}));
  }

  document.addEventListener('click', function(ev) {
    try {
      var target = ev.target;
      while (target && target.tagName !== 'A') target = target.parentElement;
      var og = document.querySelector('meta[property="og:title"]');
      var h1 = document.querySelector('h1');
      window._makawLastDownloadHint = {
        linkText: target ? (target.getAttribute('download') || target.innerText || target.getAttribute('title') || '').trim().slice(0, 140) : '',
        ogTitle: og && og.content ? String(og.content).trim().slice(0, 140) : '',
        h1: h1 && h1.innerText ? String(h1.innerText).trim().slice(0, 140) : ''
      };
    } catch (e) {}
  }, true);

  // Intercept blob URL downloads (the WebView handles <a download>/binary
  // links natively via onDownloadStartRequest — do NOT preventDefault them).
  var origCreateObjectURL = window.URL.createObjectURL;
  window.URL.createObjectURL = function(obj) {
    var url = origCreateObjectURL.apply(this, arguments);
    _makawBlobUrls = _makawBlobUrls || [];
    _makawBlobUrls.push(url);
    return url;
  };

  // Intercept window.open only for binary files
  var origOpen = window.open;
  window.open = function(url, name, features) {
    var ext = (url || '').split('?')[0].split('.').pop().toLowerCase();
    if (binaryExts.indexOf(ext) >= 0 && url && url.startsWith('http')) {
      sendDownload(url, url.split('/').pop().split('?')[0]);
      return null;
    }
    return origOpen ? origOpen.apply(this, arguments) : null;
  };

  // Intercept fetch() for binary attachment downloads.
  // NOTE: must stay fully transparent — never consume the body, never retry on
  // error (a retry here caused streaming pages such as Google AI Mode to hang
  // and show "This response timed out").
  var origFetch = window.fetch;
  if (origFetch) {
    window.fetch = function(input, init) {
      var req = input;
      var args = arguments;
      return origFetch.apply(this, args).then(function(response) {
        try {
          if (!response || !response.headers || typeof response.headers.get !== 'function') return response;
          var url = typeof req === 'string' ? req : ((req && req.url) || '');
          var ctype = response.headers.get('content-type') || '';
          var cd = response.headers.get('content-disposition') || '';
          var isBinary = cd.indexOf('attachment') >= 0 || ctype.indexOf('octet-stream') >= 0;
          if (isBinary && url.indexOf('http') === 0) {
            var fn = '';
            var match = cd.match(/filename="?([^"]+)"?/);
            if (match) fn = match[1];
            if (!fn) fn = url.split('/').pop().split('?')[0];
            sendDownload(url, fn);
          }
        } catch (e) {}
        return response;
      }, function(err) { throw err; });
    };
  }

  // Intercept XHR for binary downloads
  var origSend = XMLHttpRequest.prototype.send;
  XMLHttpRequest.prototype.send = function(body) {
    var xhr = this;
    xhr.addEventListener('load', function() {
      var url = xhr.responseURL || '';
      var ctype = xhr.getResponseHeader('content-type') || '';
      var cd = xhr.getResponseHeader('content-disposition') || '';
      var isBinary = cd.indexOf('attachment') >= 0 || ctype.indexOf('octet-stream') >= 0;
      if (isBinary && url.startsWith('http')) {
        var fn = '';
        var match = cd.match(/filename="?([^"]+)"?/);
        if (match) fn = match[1];
        if (!fn) fn = url.split('/').pop().split('?')[0];
        sendDownload(url, fn);
      }
    });
    return origSend.apply(this, arguments);
  };

  // Monitor for blob downloads (lightweight: only on a paced interval)
  window._makawDownloadIntervalIds.push(setInterval(function() {
    if (!_makawBlobUrls || !_makawBlobUrls.length) return;
    var anchors = document.querySelectorAll('a');
    for (var i = 0; i < anchors.length; i++) {
      var a = anchors[i];
      if (a.href && a.href.startsWith('blob:') && a.getAttribute('download')) {
        sendDownload(a.href, a.download || 'download');
        a.removeAttribute('download');
      }
    }
  }, 2000));
})();
''')).catchError((_) {});
  }

  void _injectMediaSessionBridge(InAppWebViewController c) {
    c.evaluateJavascript(source: _checkedScript('media-session', '''
(function() {
  if (window._makawMediaSessionInit) return;
  window._makawMediaSessionInit = true;

  var lastUrl = '';

  function tryBridge() {
    try {
      var media = document.querySelector('video, audio');
      if (!media || media.paused) return;

      var now = location.href;
      var changed = (now !== lastUrl);
      lastUrl = now;

      if (!navigator.mediaSession) return;

      if (changed || !navigator.mediaSession.metadata) {
        var title = document.title || 'Makaw Web Player';
        var artist = location.hostname;
        var artworkUrl = 'https://www.google.com/s2/favicons?domain=' + location.hostname + '&sz=128';

        try {
          navigator.mediaSession.metadata = new MediaMetadata({
            title: title,
            artist: artist,
            artwork: [{ src: artworkUrl, sizes: '128x128', type: 'image/png' }]
          });
        } catch(e) {}

        try {
          navigator.mediaSession.setActionHandler('play', function() { media.play(); });
          navigator.mediaSession.setActionHandler('pause', function() { media.pause(); });
          navigator.mediaSession.setActionHandler('seekbackward', function() { media.currentTime = Math.max(0, media.currentTime - 10); });
          navigator.mediaSession.setActionHandler('seekforward', function() { media.currentTime = Math.min(media.duration, media.currentTime + 10); });
        } catch(e) {}

        try {
          navigator.mediaSession.setActionHandler('previoustrack', null);
          navigator.mediaSession.setActionHandler('nexttrack', null);
        } catch(e) {}

        try {
          navigator.mediaSession.setActionHandler('seekto', function(details) {
            if (details.seekTime != null) media.currentTime = details.seekTime;
          });
        } catch(e) {}
      }

      navigator.mediaSession.playbackState = media.paused ? 'paused' : 'playing';
    } catch(e) {}
  }

  function bindMedia(m) {
    if (!m || m._makawBound) return;
    m._makawBound = true;
    ['play','pause','loadedmetadata','ended','seeked'].forEach(function(evt) {
      m.addEventListener(evt, tryBridge, {passive: true});
    });
  }

  var initialMedia = document.querySelector('video, audio');
  if (initialMedia) {
    bindMedia(initialMedia);
  }

  var obsTimer = null;
  var obs = new MutationObserver(function() {
    if (obsTimer) return;
    obsTimer = setTimeout(function() {
      obsTimer = null;
      var m = document.querySelector('video, audio');
      if (m && !m._makawBound) {
        bindMedia(m);
        tryBridge();
      }
    }, 1500);
  });
  if (document.body) obs.observe(document.body, {childList: true, subtree: true});
})();
''')).catchError((_) {});
  }

  Future<void> _showImportDialog() async {
    showDialog(
      context: context,
      builder: (ctx) {
        final cs = Theme.of(ctx).colorScheme;
        return AlertDialog(
          backgroundColor: cs.surface,
          title: Text('Import Data', style: TextStyle(color: cs.onSurface)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _importButton(ctx, 'Import Bookmarks (HTML)', Icons.bookmark, () async {
                final result = await importService.pickAndImportBookmarks();
                if (result.bookmarksImported > 0) {
                  await _syncBookmarksToShortcuts();
                }
                if (ctx.mounted) Navigator.of(ctx).pop();
                _showToast(result.summary);
              }),
              const SizedBox(height: 12),
              _importButton(ctx, 'Import Passwords (CSV)', Icons.lock, () async {
                if (passwordService.isLocked) {
                  if (ctx.mounted) Navigator.of(ctx).pop();
                  _showToast('Unlock Passwords to import CSV from another browser');
                  if (mounted) {
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(builder: (_) => const PasswordsPage()),
                    );
                  }
                  return;
                }
                final result = await importService.pickAndImportPasswords();
                if (ctx.mounted) Navigator.of(ctx).pop();
                _showToast(result.summary);
              }),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text('Cancel', style: TextStyle(color: cs.onSurface.withValues(alpha: 0.7))),
            ),
          ],
        );
      },
    );
  }

  Widget _importButton(BuildContext ctx, String label, IconData icon, VoidCallback onTap) {
    final cs = Theme.of(ctx).colorScheme;
    return SizedBox(
      width: double.infinity,
      child: OutlinedButton.icon(
        style: OutlinedButton.styleFrom(
          foregroundColor: cs.onSurface,
          side: BorderSide(color: cs.onSurface.withValues(alpha: 0.2)),
          padding: const EdgeInsets.symmetric(vertical: 14),
        ),
        icon: Icon(icon, size: 20),
        label: Text(label),
        onPressed: onTap,
      ),
    );
  }

  // ─── AI Chat ─────────────────────────────────────────────────────────────────

  Future<void> _loadAiKey() async {
    final prefs = await SharedPreferences.getInstance();
    _aiApiKey = AiChatPage.cleanApiKey(prefs.getString('gemini_api_key') ?? '');
    final rawModel = (prefs.getString('gemini_model') ?? '').trim();
    _aiModel = (rawModel.isEmpty || rawModel == 'gemini-2.5-flash-lite' || rawModel.startsWith('gemini-1.'))
        ? 'gemini-3.8-flash'
        : rawModel;
    // Unified provider registry overlay (secure storage; legacy Gemini
    // prefs imported on first load) — keeps chat/lyrics/transforms in sync.
    try {
      final cfg = await AiProviderRegistry(FlutterSecureAiProviderStore()).load(
        legacyGeminiLoader: () async => (apiKey: _aiApiKey, model: rawModel),
      );
      final gemini = cfg.activeGemini;
      if (gemini != null && gemini.apiKey.trim().isNotEmpty) {
        _aiApiKey = AiChatPage.cleanApiKey(gemini.apiKey);
        if (gemini.model.trim().isNotEmpty) _aiModel = gemini.model.trim();
      }
    } catch (_) {}
  }

  Future<String?> _showAISettings() async {
    final keyCtrl = TextEditingController(text: _aiApiKey);
    final modelCtrl = TextEditingController(text: _aiModel);
    bool obscure = true;
    final presetModels = [
      'gemini-3.8-flash',
      'gemini-3.5-flash',
      'gemini-3.5-flash-lite',
      'gemini-3.0-flash',
      'gemini-2.5-flash',
    ];
    String selectedModel = presetModels.contains(_aiModel) ? _aiModel : 'custom';

    // Unified provider registry (secure storage): seeded defaults with the
    // legacy Gemini prefs key/model auto-imported on first load.
    AiProviderConfig? providerCfg;
    try {
      providerCfg =
          await AiProviderRegistry(FlutterSecureAiProviderStore()).load(
        legacyGeminiLoader: () async => (apiKey: _aiApiKey, model: _aiModel),
      );
    } catch (_) {}
    final providers = providerCfg?.providers ?? <AiProviderEntry>[];
    AiProviderEntry? activeEntry = providerCfg?.active;
    if (activeEntry == null) {
      for (final p in providers) {
        if (p.kind == AiProviderKinds.gemini) {
          activeEntry = p;
          break;
        }
      }
    }
    String selectedProviderId = activeEntry?.id ?? '';
    var autoSwitchEnabled = providerCfg?.autoSwitch ?? true;
    final baseUrlCtrl = TextEditingController(text: activeEntry?.baseUrl ?? '');
    AiProviderEntry? entryById(String id) {
      for (final p in providers) {
        if (p.id == id) return p;
      }
      return null;
    }

    return showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final cs = Theme.of(ctx).colorScheme;
          final onSurface = cs.onSurface;
          final muted = onSurface.withValues(alpha: 0.68);
          final borderSide = BorderSide(color: onSurface.withValues(alpha: 0.22));
          final trimmed = keyCtrl.text.trim();
          final isStandard = trimmed.startsWith('AIzaSy');
          return AlertDialog(
            backgroundColor: cs.surface,
            title: Text('Makaw AI providers', style: TextStyle(color: onSurface)),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'AI Provider',
                    style: TextStyle(color: onSurface, fontSize: 14, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<String>(
                    value: selectedProviderId.isEmpty ? null : selectedProviderId,
                    dropdownColor: cs.surface,
                    style: TextStyle(color: onSurface, fontSize: 14),
                    decoration: InputDecoration(
                      labelText: 'Provider',
                      labelStyle: TextStyle(color: muted),
                      border: OutlineInputBorder(borderSide: borderSide),
                      enabledBorder: OutlineInputBorder(borderSide: borderSide),
                      isDense: true,
                    ),
                    items: providers
                        .map((p) => DropdownMenuItem(
                              value: p.id,
                              child: Text(p.name, style: TextStyle(color: onSurface)),
                            ))
                        .toList(),
                    onChanged: (val) {
                      if (val == null) return;
                      final entry = entryById(val);
                      setDialogState(() {
                        selectedProviderId = val;
                        if (entry != null) {
                          baseUrlCtrl.text = entry.baseUrl;
                          keyCtrl.text = entry.apiKey;
                          final m = entry.model.trim();
                          if (presetModels.contains(m)) {
                            selectedModel = m;
                          } else {
                            selectedModel = 'custom';
                            modelCtrl.text = m;
                          }
                        }
                      });
                    },
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: baseUrlCtrl,
                    style: TextStyle(color: onSurface),
                    decoration: InputDecoration(
                      labelText: 'Base URL',
                      labelStyle: TextStyle(color: muted),
                      border: OutlineInputBorder(borderSide: borderSide),
                      enabledBorder: OutlineInputBorder(borderSide: borderSide),
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Makaw AI chats through the active provider and automatically switches to the next available free model when one fails (Groq, Gemini, Ollama Cloud, OpenRouter, AgentRouter, then local Ollama/LM Studio). Local providers need no key — for a PC-hosted Ollama use your PC LAN address, e.g. http://192.168.1.20:11434.',
                    style: TextStyle(color: muted, fontSize: 12),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text('Auto-switch providers', style: TextStyle(color: onSurface)),
                    subtitle: Text(
                      'On failure, try the next provider/model automatically',
                      style: TextStyle(color: muted, fontSize: 12),
                    ),
                    value: autoSwitchEnabled,
                    onChanged: (v) => setDialogState(() => autoSwitchEnabled = v),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'API key for the selected provider (stored only on this device, encrypted).',
                    style: TextStyle(color: muted, fontSize: 13),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: keyCtrl,
                    style: TextStyle(color: onSurface),
                    obscureText: obscure,
                    onChanged: (_) => setDialogState(() {}),
                    decoration: InputDecoration(
                      labelText: 'API Key',
                      labelStyle: TextStyle(color: muted),
                      border: OutlineInputBorder(borderSide: borderSide),
                      enabledBorder: OutlineInputBorder(borderSide: borderSide),
                      isDense: true,
                      suffixIcon: IconButton(
                        icon: Icon(
                          obscure ? Icons.visibility : Icons.visibility_off,
                          color: muted,
                        ),
                        onPressed: () => setDialogState(() => obscure = !obscure),
                      ),
                    ),
                  ),
                  if (trimmed.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text(
                      'Length: ${trimmed.length} characters${isStandard ? " • Standard Gemini key format" : ""}',
                      style: TextStyle(
                        color: isStandard ? const Color(0xFF14B8A6) : muted,
                        fontSize: 11,
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  Text(
                    'Gemini Model',
                    style: TextStyle(color: onSurface, fontSize: 14, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<String>(
                    value: selectedModel,
                    dropdownColor: cs.surface,
                    style: TextStyle(color: onSurface, fontSize: 14),
                    decoration: InputDecoration(
                      border: OutlineInputBorder(borderSide: borderSide),
                      enabledBorder: OutlineInputBorder(borderSide: borderSide),
                      isDense: true,
                    ),
                    items: [
                      ...presetModels.map((m) => DropdownMenuItem(
                            value: m,
                            child: Text(
                              m == 'gemini-3.8-flash' ? '$m (Default)' : m,
                              style: TextStyle(color: onSurface),
                            ),
                          )),
                      DropdownMenuItem(
                        value: 'custom',
                        child: Text('Custom Model...', style: TextStyle(color: onSurface)),
                      ),
                    ],
                    onChanged: (val) {
                      if (val == null) return;
                      setDialogState(() {
                        selectedModel = val;
                        if (val != 'custom') {
                          modelCtrl.text = val;
                        }
                      });
                    },
                  ),
                  if (selectedModel == 'custom') ...[
                    const SizedBox(height: 10),
                    TextField(
                      controller: modelCtrl,
                      style: TextStyle(color: onSurface),
                      decoration: InputDecoration(
                        labelText: 'Custom Model ID',
                        labelStyle: TextStyle(color: muted),
                        hintText: 'e.g. gemini-3.8-flash',
                        hintStyle: TextStyle(color: muted),
                        border: OutlineInputBorder(borderSide: borderSide),
                        enabledBorder: OutlineInputBorder(borderSide: borderSide),
                        isDense: true,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: Text('Cancel', style: TextStyle(color: muted)),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF14B8A6), foregroundColor: Colors.white),
                onPressed: () async {
                  final key = AiChatPage.cleanApiKey(keyCtrl.text);
                  final chosenModel = (selectedModel == 'custom'
                          ? modelCtrl.text.trim()
                          : selectedModel)
                      .trim();
                  final effectiveModel =
                      chosenModel.isNotEmpty ? chosenModel : 'gemini-3.8-flash';
                  final prefs = await SharedPreferences.getInstance();
                  final selectedEntryForPrefs = entryById(selectedProviderId);
                  final isGeminiSelection =
                      selectedEntryForPrefs?.kind == AiProviderKinds.gemini ||
                          selectedEntryForPrefs == null;
                  // Legacy Gemini prefs only track the Gemini provider;
                  // writing another provider's key there would corrupt
                  // the Gemini chat path.
                  if (isGeminiSelection) {
                    if (key.isNotEmpty) {
                      await prefs.setString('gemini_api_key', key);
                      _aiApiKey = key;
                    }
                    await prefs.setString('gemini_model', effectiveModel);
                    _aiModel = effectiveModel;
                  }
                  // Persist the full provider selection (all kinds, incl.
                  // keyless local providers) and make it active.
                  try {
                    final cfg = providerCfg ??
                        await AiProviderRegistry(FlutterSecureAiProviderStore())
                            .load();
                    final entry = entryById(selectedProviderId);
                    if (entry != null) {
                      final idx =
                          cfg.providers.indexWhere((p) => p.id == entry.id);
                      if (idx >= 0) {
                        cfg.providers[idx] = cfg.providers[idx].copyWith(
                          baseUrl: baseUrlCtrl.text.trim(),
                          apiKey: key,
                          model: effectiveModel,
                        );
                        cfg.autoSwitch = autoSwitchEnabled;
                        cfg.activeId = entry.id;
                        await AiProviderRegistry(FlutterSecureAiProviderStore())
                            .save(cfg);
                      }
                    }
                  } catch (_) {}
                  if (ctx.mounted) Navigator.of(ctx).pop(key);
                  _showToast('AI configured ($effectiveModel)');
                },
                child: const Text('Save'),
              ),
            ],
          );
        },
      ),
    );
  }

  void _showAIChat({String? pageTitle, String? pageUrl, String? pageContext}) {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => AiChatPage(
        apiKey: _aiApiKey,
        initialModel: _aiModel,
        onOpenSettings: _showAISettings,
        onOpenFile: _openFile,
        pageTitle: pageTitle,
        pageUrl: pageUrl,
        pageContext: pageContext,
      ),
    ));
  }

  /// Browser AI entry point: a native full-screen page that receives the
  /// current tab as context. It never injects UI into, or reloads, the WebView
  /// (a reload on AI timeout used to trigger Google's bot CAPTCHA).
  /// Google's bot challenge lives at google.com/sorry/... . Detect it so the
  /// browser can label the challenge as coming from Google, not Makaw.
  bool _isGoogleCaptchaUrl(String url) {
    if (url.isEmpty) return false;
    final uri = Uri.tryParse(url);
    if (uri == null) return false;
    final host = uri.host.toLowerCase();
    return (host == 'google.com' || host.endsWith('.google.com')) &&
        uri.path.startsWith('/sorry');
  }

  Future<String> _extractActivePageContext() async {
    final ctrl = _activeWebview;
    if (ctrl == null) return '';
    try {
      final raw = await ctrl.evaluateJavascript(source: r'''
(function () {
  try {
    var body = document.body;
    if (!body) return '';
    var clone = body.cloneNode(true);
    var junk = clone.querySelectorAll('script,style,noscript,svg,canvas,nav,footer,header,form,button,aside,iframe');
    for (var i = 0; i < junk.length; i++) junk[i].remove();
    var text = (clone.innerText || clone.textContent || '').replace(/\s+/g, ' ').trim();
    return text.slice(0, 12000);
  } catch (e) { return ''; }
})();
''');
      var text = raw?.toString().trim() ?? '';
      if (text.length >= 2 &&
          text.startsWith('"') &&
          text.endsWith('"')) {
        try {
          final decoded = jsonDecode(text);
          if (decoded is String) text = decoded.trim();
        } catch (_) {}
      }
      return text;
    } catch (_) {
      return '';
    }
  }

  Future<void> _showBrowserAiMode() async {
    final tab = _activeTab;
    final url = tab.url;
    final pageContext = url.startsWith('http')
        ? await _extractActivePageContext()
        : '';
    if (!mounted) return;
    _showAIChat(
      pageTitle: tab.title.isEmpty ? null : tab.title,
      pageUrl: url.isEmpty || url == 'about:blank' ? null : url,
      pageContext: pageContext.isEmpty ? null : pageContext,
    );
  }


  // ─── QR Scanner ──────────────────────────────────────────────────────────────

  void _scanQRCode() async {
    final status = await Permission.camera.request();
    if (!status.isGranted) {
      _showToast('Camera permission denied');
      return;
    }
    if (!context.mounted) return;
    Navigator.of(context).push(MaterialPageRoute(
      builder: (ctx) => QrScannerPage(
        onScan: (value) {
          Navigator.of(ctx).pop();
          if (value.startsWith('http://') || value.startsWith('https://')) {
            _navigateInCurrentTab(value);
          } else {
            _navigateInCurrentTab('https://www.google.com/search?q=${Uri.encodeComponent(value)}');
          }
        },
      ),
    ));
  }


  // ─── Sniffer Tab ────────────────────────────────────────────────────────────

  Widget _buildSnifferTab() {
    final c = MakawColors.of(context);
    final source = _activeBrowserTab;
    final items = _tabMedia[source.id] ?? <MediaItem>[];
    return Column(
      children: [
        Container(
          padding: const EdgeInsets.all(12),
          color: c.surface,
          child: Row(
            children: [
              Icon(
                source.incognito ? Icons.lock_outline_rounded : Icons.wifi_tethering,
                color: source.incognito ? const Color(0xFFA78BFA) : kPrimaryBlue,
              ),
              const SizedBox(width: 8),
              Text(
                source.incognito ? 'Incognito Media Detector' : 'Media Detector',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: c.textPrimary),
              ),
              Spacer(),
              if (items.isNotEmpty) ...[
                TextButton(
                  onPressed: () => _showMediaSnifferPage(source),
                  child: Text('Download All (${items.length})', style: TextStyle(fontSize: 12)),
                  style: TextButton.styleFrom(padding: EdgeInsets.symmetric(horizontal: 8), minimumSize: Size(0, 28)),
                ),
                TextButton(
                  onPressed: () => setState(() => items.clear()),
                  child: Text('Clear', style: TextStyle(fontSize: 12, color: Colors.red)),
                  style: TextButton.styleFrom(padding: EdgeInsets.symmetric(horizontal: 8), minimumSize: Size(0, 28)),
                ),
              ],
            ],
          ),
        ),
        Expanded(
          child: items.isEmpty
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.cloud_off, size: 48, color: Colors.grey),
                      SizedBox(height: 12),
                      Text('No media detected', style: TextStyle(color: Colors.grey)),
                      SizedBox(height: 8),
                      Text('Browse sites with video/audio in the Compass (Browser) tab', style: TextStyle(color: Colors.grey, fontSize: 12)),
                    ],
                  ),
                )
              : ListView.builder(
                  itemCount: items.length,
                  itemBuilder: (ctx, i) {
                    final item = items[i];
                    return Card(
                      color: kSurfaceElevated,
                      margin: EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      child: Padding(
                        padding: EdgeInsets.all(8),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Icon(item.type == 'video' ? Icons.movie : item.type == 'audio' ? Icons.music_note : Icons.image, color: kPrimaryBlue, size: 18),
                                SizedBox(width: 6),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      if (item.title.isNotEmpty)
                                        Text(item.title, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500), maxLines: 1, overflow: TextOverflow.ellipsis),
                                      Text(item.type.toUpperCase(), style: TextStyle(fontSize: 11, color: Colors.grey.shade400)),
                                    ],
                                  ),
                                ),
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    IconButton(
                                      icon: Icon(Icons.play_arrow, size: 18, color: Colors.green),
                                      onPressed: () {
                                        _switchToView('player');
                                      },
                                      tooltip: 'Play',
                                    ),
                                    IconButton(
                                      icon: Icon(Icons.download, size: 18, color: Colors.cyan),
                                      onPressed: () {
                                        _handleDownloadRequest(
                                          item.url,
                                          source: source,
                                          filename: item.title.isNotEmpty ? item.title : null,
                                        );
                                      },
                                      tooltip: 'Download original',
                                    ),
                                  ],
                                ),
                              ],
                            ),
                            if (item.url.length > 60)
                              Padding(
                                padding: EdgeInsets.only(top: 2),
                                child: Text(item.url, style: TextStyle(fontSize: 9, color: Colors.grey), maxLines: 1, overflow: TextOverflow.ellipsis),
                              ),
                            if (item.formats.isNotEmpty) ...[
                              SizedBox(height: 4),
                              Wrap(
                                spacing: 4,
                                runSpacing: 2,
                                children: item.formats.map((f) {
                                  return InkWell(
                                    onTap: () {
                                      _handleDownloadRequest(
                                        f.url,
                                        source: source,
                                        filename: item.title.isNotEmpty ? item.title : null,
                                      );
                                    },
                                    child: Builder(builder: (chipCtx) {
                                      final c = MakawColors.of(chipCtx);
                                      return Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                        decoration: BoxDecoration(
                                          color: c.surfaceHigh,
                                          borderRadius: BorderRadius.circular(4),
                                          border: Border.all(color: c.borderStrong, width: 0.5),
                                        ),
                                        child: Text(f.label, style: TextStyle(fontSize: 10, color: c.accent)),
                                      );
                                    }),
                                  );
                                }).toList(),
                              ),
                            ],
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  // ─── Snippets Tab ───────────────────────────────────────────────────────────

  Widget _buildSnippetsTab() {
    final c = MakawColors.of(context);
    final filtered = _snippetSearch.isEmpty
        ? _snippets
        : _snippets.where((s) => s['name']!.toLowerCase().contains(_snippetSearch.toLowerCase())).toList();
    return Column(
      children: [
        Container(
          padding: const EdgeInsets.all(8),
          color: c.surface,
          child: TextField(
            decoration: InputDecoration(
              hintText: 'Search snippets...',
              isDense: true,
              prefixIcon: Icon(Icons.search, size: 18),
              contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            ),
            onChanged: (v) => setState(() => _snippetSearch = v),
          ),
        ),
        Expanded(
          child: filtered.isEmpty
              ? Center(child: Text('No snippets found', style: TextStyle(color: Colors.grey)))
              : ListView.builder(
                  itemCount: filtered.length,
                  itemBuilder: (ctx, i) {
                    final s = filtered[i];
                    return ListTile(
                      dense: true,
                      title: Text(s['name']!, style: TextStyle(fontSize: 13)),
                      trailing: Icon(Icons.content_paste, size: 16, color: kPrimaryBlue),
                      onTap: () async {
                        final dir = Directory(p.join(_projectPath, 'snippets'))..createSync(recursive: true);
                        await File(p.join(dir.path, 'snippet.dart')).writeAsString(s['code'] ?? '');
                        if (!mounted) return;
                        _openStudioWorkspace(Directory(_projectPath));
                        _showToast('Snippet added to project');
                      },
                    );
                  },
                ),
        ),
      ],
    );
  }

  // ─── Projects Tab ───────────────────────────────────────────────────────────

  Widget _buildProjectsTab() {
    return _projects.isEmpty
        ? Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.folder_open, size: 48, color: Colors.grey),
                SizedBox(height: 12),
                Text('No saved projects', style: TextStyle(color: Colors.grey)),
                SizedBox(height: 8),
                  Text('Write code in Anvil (Studio) and tap Save', style: TextStyle(color: Colors.grey, fontSize: 12)),
              ],
            ),
          )
        : ListView.builder(
            itemCount: _projects.length,
            itemBuilder: (ctx, i) {
              final p = _projects[i];
              final name = p['name'] ?? 'untitled';
              final lang = p['language'] ?? 'javascript';
              final updated = p['updated_at'] ?? '';
              return Card(
                color: MakawColors.of(ctx).surface,
                margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                child: ListTile(
                  leading: Icon(Icons.insert_drive_file, color: kPrimaryBlue),
                  title: Text(name, style: TextStyle(fontSize: 14)),
                  subtitle: Text('$lang  •  ${updated.toString().substring(0, 10)}', style: TextStyle(fontSize: 11, color: Colors.grey)),
                  trailing: Icon(Icons.open_in_new, size: 16, color: kPrimaryBlue),
                  onTap: () => _openStudioWorkspace(Directory(_projectPath)),
                ),
              );
            },
          );
  }

  // ─── Git Tab ────────────────────────────────────────────────────────────────

  Widget _buildGitTab() {
    return Padding(
      padding: EdgeInsets.all(10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            decoration: InputDecoration(labelText: 'Project Path', hintText: _projectPath, isDense: true),
            controller: TextEditingController(text: _projectPath),
            onChanged: (v) => _projectPath = v,
          ),
          SizedBox(height: 6),
          // Row 1: Basic ops
          Wrap(spacing: 4, runSpacing: 4, children: [
            _smallBtn('Init', () async { await GitDir.init(_projectPath); _refreshBranches(); }),
            _smallBtn('Status', _gitStatus),
            _smallBtn('Log', _gitLog),
            _smallBtn('Diff', _gitDiff),
            _smallBtn('Commit', _gitCommit),
            _smallBtn('Push', _gitPush),
            _smallBtn('Pull', _gitPull),
            _smallBtn('Fetch', _gitFetch),
          ]),
          SizedBox(height: 6),
          // Row 2: Advanced ops
          Wrap(spacing: 4, runSpacing: 4, children: [
            _smallBtn('Stash', _gitStash),
            _smallBtn('Stash Pop', _gitStashPop),
            _smallBtn('New Branch', _gitCreateBranch),
            _smallBtn('Tag', _gitTag),
            _smallBtn('Add Remote', _gitAddRemote),
            _smallBtn('Reset Hard', _gitReset),
          ]),
          SizedBox(height: 6),
          // Branch selector
          Row(children: [
            Expanded(child: DropdownButton<String>(
              value: _currentBranch.isEmpty ? null : _currentBranch,
              hint: const Text('Branch', style: TextStyle(fontSize: 13)),
              isExpanded: true,
              style: TextStyle(fontSize: 13, color: MakawColors.of(context).textPrimary),
              dropdownColor: MakawColors.of(context).surface,
              items: _branches.map((b) => DropdownMenuItem(value: b, child: Text(b, style: const TextStyle(fontSize: 13)))).toList(),
              onChanged: (b) => _gitCheckout(b!),
            )),
            IconButton(icon: const Icon(Icons.refresh, size: 18), onPressed: _refreshBranches),
          ]),
          _smallBtn('Merge Current Branch', () => _gitMerge(_currentBranch)),
          const SizedBox(height: 6),
          // Conflicts
          if (_conflictedFiles.isNotEmpty)
            Container(
              padding: const EdgeInsets.all(6),
              color: Colors.red[900],
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('CONFLICTS:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: Colors.white)),
                  ..._conflictedFiles.map((f) => TextButton(
                    onPressed: () => _showConflictResolver(f),
                    child: Text(f, style: const TextStyle(color: Colors.white, fontSize: 12)),
                  )),
                ],
              ),
            ),
          const SizedBox(height: 6),
          // Output
          Text('Output:', style: TextStyle(color: MakawColors.of(context).textMuted, fontSize: 11)),
          Expanded(
            child: Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                color: MakawColors.of(context).surfaceAlt,
                border: Border.all(color: MakawColors.of(context).borderStrong),
              ),
              child: SingleChildScrollView(
                child: SelectableText(
                  _gitOutput,
                  style: TextStyle(fontFamily: 'monospace', fontSize: 10, color: MakawColors.of(context).textPrimary),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _smallBtn(String label, VoidCallback onPressed) {
    return ElevatedButton(
      onPressed: onPressed,
      style: ElevatedButton.styleFrom(padding: EdgeInsets.symmetric(horizontal: 8, vertical: 4), minimumSize: Size(0, 28)),
      child: Text(label, style: TextStyle(fontSize: 11)),
    );
  }

  // ─── Cloud Tab ──────────────────────────────────────────────────────────────

  Widget _buildCloudTab() {
    return Padding(
      padding: EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Icon(Icons.cloud, size: 48, color: kPrimaryBlue),
          SizedBox(height: 12),
          Text('iCloud / Google Drive Sync', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold), textAlign: TextAlign.center),
          SizedBox(height: 24),
          _cloudBtn(Icons.cloud_upload, 'Backup to Google Drive', _backupToDrive, kPrimaryBlue),
          SizedBox(height: 12),
          _cloudBtn(Icons.cloud_download, 'Restore from Google Drive', _restoreFromDrive, Color(0xFF6366F1)),
          SizedBox(height: 24),
          Text(
            'Note: On iOS, the makaw.db file can be stored in iCloud Drive for automatic sync between devices.',
            style: TextStyle(color: Colors.grey, fontSize: 12),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }

  Widget _cloudBtn(IconData icon, String label, VoidCallback onPressed, Color color) {
    return ElevatedButton.icon(
      icon: Icon(icon),
      label: Text(label),
      onPressed: onPressed,
      style: ElevatedButton.styleFrom(
        backgroundColor: color,
        padding: EdgeInsets.symmetric(vertical: 12),
      ),
    );
  }
}

// ─── QR Scanner Page Widget ───────────────────────────────────────────────

// QrScannerPage moved to features/browser/presentation/pages/qr_scanner_page.dart

// ─── Tab Tray Page ────────────────────────────────────────────────────────

// TabTrayPage moved to features/browser/presentation/pages/tab_tray_page.dart
