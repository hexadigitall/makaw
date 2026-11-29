import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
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
import 'core/platform/platform_paths.dart';
import 'core/platform/system_launcher.dart';
import 'dart:convert';
import 'dart:collection';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:share_plus/share_plus.dart';
import 'package:open_filex/open_filex.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:file_picker/file_picker.dart';
import 'features/browser/data/services/content_blocker_service.dart';
import 'features/browser/presentation/providers/download_service.dart';
import 'core/services/update_service.dart';
import 'core/services/media_notification_service.dart';
import 'core/ui/makaw_toast.dart';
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
import 'features/music/presentation/widgets/music_visualizer_bars.dart';
import 'features/media/presentation/pages/image_viewer_page.dart';
import 'features/media/data/services/media_thumbnail_service.dart';
import 'features/music/data/services/music_player_service.dart';
import 'features/media/data/services/image_viewer_service.dart';
import 'features/media/data/services/video_player_service.dart';
import 'features/documents/data/services/document_service.dart';
import 'features/documents/presentation/pages/document_page.dart';
import 'features/documents/presentation/pages/folders_page.dart';
import 'features/documents/presentation/widgets/recent_activity_section.dart';
import 'features/terminal/data/model_registry_repository.dart';
import 'features/terminal/presentation/terminal_sessions_page.dart';
import 'features/terminal/presentation/recent_terminal_sections.dart';
import 'features/studio/presentation/pages/makaw_ide_workspace.dart';
import 'features/studio/presentation/pages/makaw_desktop_ide_screen.dart';
import 'features/studio/data/studio_project.dart';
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
import 'features/portal/presentation/pages/makaw_home_portal_page.dart';
import 'features/portal/presentation/pages/universal_search_palette.dart';
import 'features/portal/presentation/pages/desktop_portal_shell.dart';
import 'features/portal/presentation/pages/ecosystem_hub_page.dart';
import 'features/portal/domain/ecosystem.dart';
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

/// Tracks ecosystem hub routes currently in the navigator stack. Used to
/// decide whether a pushed tool page should offer a "back to hub" affordance
/// (the hub is the tool's ecosystem home) and to name that hub.
class _HubRouteObserver extends NavigatorObserver {
  final List<String> _hubIds = [];

  bool get hasHub => _hubIds.isNotEmpty;

  /// The most recently pushed (topmost) ecosystem hub id still on the stack.
  String? get topHubId => _hubIds.isEmpty ? null : _hubIds.last;

  static const _hubPrefix = '/ecosystem_hub/';

  String? _hubId(Route<dynamic> route) {
    final name = route.settings.name ?? '';
    return name.startsWith(_hubPrefix) ? name.substring(_hubPrefix.length) : null;
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    final id = _hubId(route);
    if (id != null) _hubIds.add(id);
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    final id = _hubId(route);
    if (id != null && _hubIds.isNotEmpty) _hubIds.removeLast();
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    final id = _hubId(route);
    if (id != null) _hubIds.remove(id);
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    final oldId = _hubId(oldRoute!);
    final newId = _hubId(newRoute!);
    if (oldId == null && newId != null) {
      _hubIds.add(newId);
    } else if (oldId != null && newId == null) {
      _hubIds.remove(oldId);
    } else if (oldId != null && newId != null) {
      final i = _hubIds.lastIndexOf(oldId);
      if (i >= 0) {
        _hubIds[i] = newId;
      } else {
        _hubIds.add(newId);
      }
    }
  }
}

final _hubRouteObserver = _HubRouteObserver();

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
  runApp(ProviderScope(child: MakawApp()));
}

final MusicPlayerService globalMusicService = MusicPlayerService();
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
      globalMusicService.player.play();
      globalMusicService.notifyNowPlaying();
    };
    notif.onPause = () {
      globalMusicService.player.pause();
      globalMusicService.notifyNowPlaying();
    };
    notif.onNext = () => globalMusicService.nextSong();
    notif.onPrevious = () => globalMusicService.previousSong();
    notif.onSeek = (pos) => globalMusicService.player.seek(pos);

    globalMusicService.onNowPlaying = () {
      final song = globalMusicService.currentSong;
      if (song != null) {
        notif.show(
          title: song.displayTitle,
          artist: song.displayArtist,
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

Future<void> _requestNotificationPermission() async {
  if (await Permission.notification.status.isDenied) {
    await Permission.notification.request();
  }
}

class MakawApp extends ConsumerStatefulWidget {
  const MakawApp({super.key});
  @override
  ConsumerState<MakawApp> createState() => _MakawAppState();
}

class _MakawAppState extends ConsumerState<MakawApp> with WidgetsBindingObserver {
  String _themeMode = 'system';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _updateSystemUi(_effectiveBrightness());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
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
    setState(() => _themeMode = mode);
    _updateSystemUi(_effectiveBrightness());
  }

  void _updateSystemUi(Brightness brightness) {
    final navColor = brightness == Brightness.light ? const Color(0xFFF1F5F9) : kSurfaceBase;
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
      darkTheme: MakawTheme.darkTheme,
      appBuilder: (_) {
        return MaterialApp(
          navigatorKey: globalNavigatorKey,
          title: 'Makaw',
          debugShowCheckedModeBanner: false,
          themeMode: _themeModeValue,
          theme: ThemeData.light().copyWith(
            scaffoldBackgroundColor: Color(0xFFF1F5F9),
            primaryColor: Color(0xFFE2E8F0),
            colorScheme: ColorScheme.light(
              primary: Color(0xFF6366F1),
              secondary: kPrimaryBlue,
              surface: Color(0xFFFFFFFF),
            ),
            cardColor: Color(0xFFF8FAFC),
            appBarTheme: AppBarTheme(backgroundColor: Color(0xFFE2E8F0), foregroundColor: kSurfaceBase),
            textTheme: TextTheme(bodyMedium: TextStyle(color: kSurfaceElevated)),
            snackBarTheme: SnackBarThemeData(
              behavior: SnackBarBehavior.floating,
              backgroundColor: const Color(0xF0141928),
              contentTextStyle: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w500),
              actionTextColor: const Color(0xFF818CF8),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
                side: BorderSide(color: const Color(0xFF818CF8).withValues(alpha: 0.35)),
              ),
              elevation: 8,
            ),
          ),
          darkTheme: ThemeData.dark().copyWith(
            scaffoldBackgroundColor: kSurfaceBase,
            primaryColor: kSurfaceElevated,
            colorScheme: ColorScheme.dark(
              primary: kPrimaryBlue,
              secondary: Color(0xFF6366F1),
              surface: kSurfaceElevated,
            ),
            cardColor: kSurfaceBorder,
            appBarTheme: AppBarTheme(backgroundColor: kSurfaceElevated),
            snackBarTheme: SnackBarThemeData(
              behavior: SnackBarBehavior.floating,
              backgroundColor: const Color(0xF0141928),
              contentTextStyle: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w500),
              actionTextColor: const Color(0xFF818CF8),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
                side: BorderSide(color: const Color(0xFF818CF8).withValues(alpha: 0.35)),
              ),
              elevation: 8,
            ),
          ),
          home: MakawHome(themeMode: _themeMode, onThemeChanged: setThemeMode),
          navigatorObservers: [_hubRouteObserver, _appRouteObserver],
          builder: (context, child) {
            return GlobalFloatingPlayerHost(
              child: child ?? const SizedBox.shrink(),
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
  final String themeMode;
  final void Function(String mode)? onThemeChanged;
  const MakawHome({required this.themeMode, this.onThemeChanged});
  @override
  ConsumerState<MakawHome> createState() => _MakawHomeState();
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
  bool get _isBrowserNewTab => !_isMakawHome && _browserSubView == BrowserSubView.newTab;
  bool get _showHomeScreen => _viewMode == ViewMode.home || _viewMode == ViewMode.newTab;
  bool get _isMakawHome => !_appRouteObserver.hasPushedRoutes && _viewMode == ViewMode.home && _currentView == 'browser';
  bool _ready = false;
  bool _miniPlayerDismissed = false;
  int? _lastMusicSongId;
  bool _lastMusicIsPlaying = false;
  int _lastMusicQueueLen = -1;
  bool _sessionLoaded = false;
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

  // Browser tabs — single WebView recycling
  List<BrowserTab> _browserTabs = [];
  int _activeBrowserTabId = 0;
  int _browserTabIdCounter = 0;

  final Map<int, InAppWebViewController> _tabControllers = {};
  // Pull-to-refresh is only supported on Android/iOS (desktop throws
  // `createPlatformPullToRefreshController UnimplementedError`).
  static bool get _supportsPullToRefresh =>
      !kIsWeb && (Platform.isAndroid || Platform.isIOS);
  PullToRefreshController? _pullToRefreshController;
  final Map<int, int> _tabProgress = {};
  final Map<int, String> _tabErrorUrls = {};
  final Map<int, String> _tabErrorMessages = {};
  final Map<int, Uint8List?> _tabSnapshots = {};
  List<(String, String)> _shortcuts = [];
  bool _shortcutsLoaded = false;
  bool _homeInitialized = false;
  bool _typeViewFromHome = false;
  DateTime? _lastPopupToast;
  String _pendingPasswordUrl = '';
  String _pendingPasswordUsername = '';
  String _pendingPasswordPassword = '';
  late final TextEditingController _urlController;
  late final TextEditingController _searchController;

  // Browser history
  List<Map<String, dynamic>> _browserHistory = [];
  final Set<String> _dismissedHomeItems = {};
  List<FileRecent> _homeRecentFiles = [];
  List<String> _searchSuggestions = [];
  List<SuggestionItem> _suggestions = [];
  bool _ignoreUrlChanges = false;
  Timer? _suggestDebounce;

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
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _urlController.selection = TextSelection(baseOffset: 0, extentOffset: _urlController.text.length);
      });
    }
  }

  void _switchToView(String view) {
    if (view == 'browser') {
      _openBrowserTab();
      return;
    }
    final page = _buildFeaturePage(view);
    if (page == null) return;
    if (!mounted) return;
    // Base view underneath any tool route is always Makaw Home so exiting
    // always returns level-by-level directly to Makaw Home.
    _activeToolRoutes.add(view);
    GlobalPlayerState.instance.pushToolRoute(view);
    _currentView = 'browser';
    _viewMode = ViewMode.home;
    _browserSubView = BrowserSubView.browsing;
    _updateGlobalPlayerState();
    _scheduleNavigation(() {
      if (!mounted) return;
      Navigator.of(context).push(PageRouteBuilder(
        pageBuilder: (_, __, ___) => _wrapDesktopShell(page),
        transitionDuration: const Duration(milliseconds: 200),
        reverseTransitionDuration: const Duration(milliseconds: 150),
        transitionsBuilder: (_, anim, __, child) => FadeTransition(opacity: anim, child: child),
      )).then((_) {
        if (mounted) {
          _urlController.clear();
          setState(() {
            _activeToolRoutes.remove(view);
            GlobalPlayerState.instance.popToolRoute(view);
            _currentView = 'browser';
            _viewMode = ViewMode.home;
            _browserSubView = BrowserSubView.browsing;
          });
          _updateGlobalPlayerState();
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
      case 'terminal': return _buildTerminalPage();
      case 'downloads': return _browserToolPage(DownloadsPage(onOpenFile: _openFile));
      case 'media': return _buildMediaLibraryPage();
      case 'player': return VideoPlayerWidget(onOpenMusic: () => _switchToView('music'), onHome: () => Navigator.of(context).pop());
      case 'music': return _buildMusicPlayerPage();
      case 'images': return _buildImagePage();
      case 'documents': return _buildDocumentPage();
      case 'files':
        // "File Explorer" is the full-device explorer: it lists ALL files and
        // folders from the storage root (not just documents). It must never
        // fall through to the documents-only browser regardless of the hub it
        // is opened from.
        return _buildFoldersPage();
      case 'bookmarks': return _browserToolPage(const BookmarksPage());
      case 'passwords': return _browserToolPage(const PasswordsPage());
      case 'lyrics': return const LyricsPage();
      case 'subtitles': return const SubtitlesPage();
      case 'settings':
        return SettingsPage(
          themeMode: widget.themeMode,
          onThemeChanged: (m) => widget.onThemeChanged?.call(m),
          onDownloadLocationChanged: (path) {
            if (path.isNotEmpty && mounted) setState(() => _downloadLocation = path);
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
    if (kIsWeb || !Responsive.isDesktop(context)) return child;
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
  final FfmpegStitchService _ffmpegStitch = FfmpegStitchService();
  DownloadService? _downloadManager;
  NewsFeedService? _newsService;
  bool _ntpAutofocus = false;
  UpdateService? _updateService;
  String? _pendingNavigationUrl;
  VideoPlayerService _videoService = VideoPlayerService();
  DocumentService _documentService = DocumentService();
  bool _isFullscreen = false;
  double _lastScrollY = 0;
  double _pendingScrollRestore = 0;
  bool _browserDockVisible = true;
  String? _pendingOpenFilePath;
  String? _pendingOpenMimeType = '';
  String? _pendingExplorerPath;
  String? _pendingExplorerHighlightPath;
  bool _pendingExplorerAutoOpen = false;
  String? _pendingDocumentInitialTab;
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
    if (state == AppLifecycleState.paused) {
      _saveSession();
    }
    if (state == AppLifecycleState.resumed) {
      // Do NOT re-initialize shortcuts, feeds, or services — they persist in memory
    }
    if (state == AppLifecycleState.detached) {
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
        _checkUpdatesOnStartup();
      } catch (_) {}
      try {
        _initDownloadDir();
        _musicService.loadPlaylists();
        _musicService.loadFavorites();
        ref.read(musicPlayerServiceProvider.notifier).state = _musicService;
        _requestNotificationPermission();
        _imageService.loadFavorites();
        _imageService.loadTrash();
        ref.read(imageViewerServiceProvider.notifier).state = _imageService;
        // _imageService.scanAllImages(); // disabled — hangs on this device
        _videoService.loadFavorites();
        _videoService.loadPlaylists();
        _videoService.loadResumePositions();
        _videoService.scanAllVideos();
        VideoPlayerService.shared = _videoService;
        ref.read(videoPlayerServiceProvider.notifier).state = _videoService;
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
          onStarted: (item) {
            if (!mounted) return;
            _showDownloadBanner(item, completed: false);
          },
          onComplete: (item) {
            final filePath = item.savePath ?? item.filePath;
            if (filePath != null && filePath.isNotEmpty) {
              final lower = filePath.toLowerCase();
              if (['.mp4', '.mkv', '.webm', '.avi', '.mov', '.flv', '.wmv', '.3gp', '.m4v', '.ts'].any((e) => lower.endsWith(e))) {
                _videoService.registerNewDownload(filePath);
              } else if (['.mp3', '.flac', '.wav', '.ogg', '.aac', '.m4a', '.wma', '.opus'].any((e) => lower.endsWith(e))) {
                _musicService.registerNewDownload(filePath);
              } else {
                _documentService.scanAllDocuments();
              }
              FileRecentsService.record(filePath);
              unawaited(_loadHomeRecentFiles());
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
        _adBlocker.onBlacklistUpdated = () {};
        _adBlocker.updateBlacklist();
        _initDb();
        _initSnippets();
        _requestPermissions();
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
    if (data == null) return;
    final action = data['action'] as String? ?? '';
    final filePath = data['filePath'] as String? ?? '';
    final uri = data['uri'] as String? ?? '';
    final mimeType = data['mimeType'] as String? ?? '';

    if (action == 'OPEN_PLAYER') {
      globalMusicService.setShowNowPlaying(true);
      return;
    }

    if (action != 'android.intent.action.VIEW' || (filePath.isEmpty && uri.isEmpty)) return;

    setState(() {
      _pendingOpenFilePath = filePath.isNotEmpty ? filePath : uri;
      _pendingOpenMimeType = mimeType;
    });
    _openPendingFile();
  }

  void _openPendingFile() {
    final path = _pendingOpenFilePath;
    final mimeType = _pendingOpenMimeType ?? '';
    if (path == null || path.isEmpty) return;
    setState(() => _pendingOpenFilePath = null);

    if (mimeType.contains('pdf') || path.endsWith('.pdf')) {
      _openFile(path, fromHome: true);
    } else if (mimeType.contains('epub') || path.endsWith('.epub')) {
      _openFile(path, fromHome: true);
    } else if (mimeType.contains('audio') || ['mp3','wav','aac','flac','ogg','m4a','wma','opus'].any((e) => path.endsWith('.$e'))) {
      _playAudioFileFromIntent(path, fromHome: true);
    } else if (mimeType.contains('video') || ['mp4','mkv','webm','avi','mov','flv','wmv','3gp'].any((e) => path.endsWith('.$e'))) {
      _openFile(path, fromHome: true);
    } else if (mimeType.contains('image') || ['jpg','jpeg','png','gif','webp','bmp','svg'].any((e) => path.endsWith('.$e'))) {
      _openFile(path, fromHome: true);
    } else if (mimeType.contains('html') || ['html','htm','xhtml'].any((e) => path.endsWith('.$e'))) {
      _openFile(path, fromHome: true);
    } else if (mimeType.contains('text') || ['txt','md','json','xml','yaml','yml','ini','log','csv'].any((e) => path.endsWith('.$e'))) {
      _openFile(path, fromHome: true);
    } else if (mimeType.contains('msword') || mimeType.contains('openxmlformats') || path.endsWith('.doc') || path.endsWith('.docx') || path.endsWith('.odt') || path.endsWith('.rtf') || path.endsWith('.pages')) {
      _openFile(path, fromHome: true);
    } else {
      OpenFilex.open(path);
    }
  }

  Future<void> _checkUpdatesOnStartup() async {
    await Future.delayed(const Duration(seconds: 3));
    if (!mounted) return;
    final result = await _updateService?.checkForUpdate();
    if (!mounted || result == null) return;
    if (result.result == UpdateCheckResult.available && result.info != null) {
      _showUpdateDialog(result.info!);
    }
  }

  Future<void> _requestPermissions() async {
    await Future.delayed(const Duration(milliseconds: 1000));
    if (!mounted) return;

    // Request manage external storage first (All files access / root storage access)
    if (Platform.isAndroid) {
      try {
        final status = await Permission.manageExternalStorage.status;
        if (!status.isGranted) {
          await Permission.manageExternalStorage.request();
        }
      } catch (_) {}
    }

    // Batch request remaining permissions (shows a single system dialog on Android 13+)
    if (!mounted) return;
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
  }

  void _initBrowserTab() {
    if (_browserTabs.isNotEmpty) return;
    final id = ++_browserTabIdCounter;
      _browserTabs.add(BrowserTab(id: id, url: ''));
    _activeBrowserTabId = id;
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
      _shortcuts = [
        ('jw.org', 'https://jw.org'),
        ('YouTube', 'https://youtube.com'),
        ('Facebook', 'https://facebook.com'),
        ('Instagram', 'https://instagram.com'),
        ('X', 'https://x.com'),
        ('Amazon', 'https://amazon.com'),
        ('ChatGPT', 'https://chatgpt.com'),
        ('Wikipedia', 'https://wikipedia.org'),
        ('WhatsApp', 'https://whatsapp.com'),
        ('Gmail', 'https://mail.google.com'),
        ('Google', 'https://google.com'),
        ('Booking', 'https://booking.com'),
        ('Weather', 'https://accuweather.com'),
        ('o2tvseries', 'https://o2tvseries.com'),
        ('Nkiri', 'https://thenkiri.com'),
        ('Hexadigitall', 'https://hexadigitall.com'),
      ];
    }
    _shortcutsLoaded = true;
  }

  Future<void> _saveShortcuts() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = jsonEncode(_shortcuts.map((e) => [e.$1, e.$2]).toList());
    await prefs.setString('browser_shortcuts', raw);
    _exportAppData();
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
      _showToast('Bookmark removed');
      setState(() {});
    } else {
      _showAddBookmarkDialog(url);
    }
  }

  void _showAddBookmarkDialog(String url) {
    final titleCtl = TextEditingController(text: url.split('/').last.split('?').first.replaceAll(RegExp(r'[-_]'), ' ') );
    final urlCtl = TextEditingController(text: url);
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: kSurfaceElevated,
        title: Text('Add Bookmark', style: TextStyle(color: Colors.white)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: titleCtl,
              style: TextStyle(color: Colors.white, fontSize: 14),
              decoration: InputDecoration(
                labelText: 'Name', labelStyle: TextStyle(color: kTextSecondary),
                enabledBorder: UnderlineInputBorder(borderSide: BorderSide(color: kSurfaceBorder)),
                focusedBorder: UnderlineInputBorder(borderSide: BorderSide(color: kAccentTeal)),
              ),
            ),
            SizedBox(height: 12),
            TextField(
              controller: urlCtl,
              style: TextStyle(color: Colors.white, fontSize: 14),
              decoration: InputDecoration(
                labelText: 'URL', labelStyle: TextStyle(color: kTextSecondary),
                enabledBorder: UnderlineInputBorder(borderSide: BorderSide(color: kSurfaceBorder)),
                focusedBorder: UnderlineInputBorder(borderSide: BorderSide(color: kAccentTeal)),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(), child: Text('Cancel', style: TextStyle(color: kTextSecondary))),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: kAccentTeal),
            onPressed: () {
              final name = titleCtl.text.trim();
              final u = urlCtl.text.trim();
              if (name.isNotEmpty && u.isNotEmpty) {
                _shortcuts.removeWhere((s) => s.$2 == u);
                _shortcuts.insert(0, (name, u));
                _saveShortcuts();
                _showToast('Bookmark added');
                setState(() {});
              }
              Navigator.of(ctx).pop();
            },
            child: Text('Save', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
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
      _initBrowserTab();
    }
    _activeBrowserTabId = _browserTabs.isEmpty ? 0 : _browserTabs.first.id;

    // Restore the last screen the user was on (home / new tab / a web page)
    // plus the page scroll position, so relaunching feels like resuming.
    final lastMode = prefs.getString('last_view_mode');
    final lastUrl = prefs.getString('last_browser_url') ?? '';
    final lastScroll = prefs.getDouble('last_scroll_y') ?? 0;
    if (lastMode == ViewMode.browsing.name &&
        lastUrl.isNotEmpty &&
        !_isBlockedRedirect(lastUrl) &&
        _browserTabs.isNotEmpty) {
      final tab = _browserTabs.first;
      tab.url = lastUrl;
      tab.pushHistory(lastUrl);
      _viewMode = ViewMode.browsing;
      _browserSubView = BrowserSubView.browsing;
      _pendingScrollRestore = lastScroll;
      _loadInActiveTab(lastUrl);
      debugPrint('MAKAW-SESSION restore browsing url=$lastUrl scroll=$lastScroll');
    } else {
      // Makaw always defaults to Makaw Home on cold launch. You should only be
      // able to reach the browser explicitly from Makaw Home.
      _viewMode = ViewMode.home;
      _browserSubView = BrowserSubView.browsing;
    }
    final savedDismissed = prefs.getStringList('dismissed_home_items');
    if (savedDismissed != null) {
      _dismissedHomeItems.addAll(savedDismissed);
    }
    _sessionLoaded = true;
    if (mounted) setState(() {});
  }

  Future<void> _saveSession() async {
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
    await prefs.setStringList('dismissed_home_items', _dismissedHomeItems.toList());
  }

  Future<void> _persistDismissedHomeItems() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList('dismissed_home_items', _dismissedHomeItems.toList());
      await _exportAppData();
    } catch (_) {}
  }

  // ─── Browser Tabs ───────────────────────────────────────────────────────────

  BrowserTab get _activeBrowserTab =>
      _browserTabs.isNotEmpty ? _browserTabs.firstWhere((t) => t.id == _activeBrowserTabId, orElse: () => _browserTabs.first) : BrowserTab(id: 0, url: '');

  InAppWebViewController? get _activeWebview => _tabControllers[_activeBrowserTabId];

  BrowserTab get _activeTab =>
      _browserTabs.isNotEmpty
          ? _browserTabs.firstWhere((t) => t.id == _activeBrowserTabId, orElse: () => _browserTabs.first)
          : BrowserTab(id: 0, url: '');

  void _warmUpDns(String url) {
    if (kIsWeb) return;
    try {
      final uri = Uri.parse(url);
      if (uri.host.isNotEmpty) {
        InternetAddress.lookup(uri.host).then((_) {}, onError: (_) {});
      }
    } catch (_) {}
  }

  void _createBrowserTab({bool incognito = false, String? url}) {
    final id = ++_browserTabIdCounter;
    final tab = BrowserTab(id: id, url: url ?? '', incognito: incognito, title: incognito ? 'Incognito' : 'New Tab');
    setState(() {
      _browserTabs.add(tab);
      _activeBrowserTabId = id;
      _tabProgress[id] = 0;
      final enteringBrowsing = url != null && url.isNotEmpty;
      _browserSubView = enteringBrowsing ? BrowserSubView.browsing : BrowserSubView.newTab;
      _viewMode = enteringBrowsing ? ViewMode.browsing : ViewMode.newTab;
    });
    _urlController.clear();
    _syncUrlController();
    _saveSession();
  }


  Future<void> _captureCurrentTabSnapshot() async {
    final c = _activeWebview;
    if (c == null) return;
    final tab = _activeTab;
    if (tab.incognito || tab.url.isEmpty) return;
    try {
      final data = await c.takeScreenshot(
        screenshotConfiguration: ScreenshotConfiguration(
          compressFormat: CompressFormat.JPEG,
          quality: 80,
        ),
      );
      if (data != null && mounted) {
        _tabSnapshots[tab.id] = data;
        getApplicationDocumentsDirectory().then((dir) {
          final file = File('${dir.path}/tab_snapshots/${tab.id}.jpg');
          file.create(recursive: true).then((f) => f.writeAsBytes(data));
        }).catchError((_) {});
      }
    } catch (_) {}
  }

  Future<void> _switchBrowserTab(int id) async {
    if (id == _activeBrowserTabId) {
      final tab = _browserTabs.firstWhere((t) => t.id == id, orElse: () => _browserTabs.first);
      if (!tab.isEmpty && _showHomeScreen) {
        setState(() {
          _browserSubView = BrowserSubView.browsing;
          _viewMode = ViewMode.browsing;
        });
        _syncUrlController();
      }
      return;
    }
    _urlFocusNode.unfocus();
    _captureCurrentTabSnapshot();
    final tab = _browserTabs.firstWhere((t) => t.id == id, orElse: () => _browserTabs.first);
    setState(() {
      _activeBrowserTabId = id;
      _browserSubView = tab.isEmpty ? BrowserSubView.newTab : BrowserSubView.browsing;
      _viewMode = tab.isEmpty ? ViewMode.newTab : ViewMode.browsing;
    });
    _syncUrlController();
  }

  void _closeBrowserTab(int id) {
    final idx = _browserTabs.indexWhere((t) => t.id == id);
    BrowserTab? closedTab;
    if (idx >= 0) {
      closedTab = _browserTabs[idx];
      if (closedTab.url.isNotEmpty && !closedTab.incognito) {
        _recentTabs.removeWhere((t) => t['url'] == closedTab!.url);
        _recentTabs.insert(0, {'url': closedTab.url, 'title': closedTab.title});
        if (_recentTabs.length > _maxRecentTabs) _recentTabs.removeLast();
      }
    }
    _tabSnapshots.remove(id);
    _tabProgress.remove(id);
    _tabControllers.remove(id);
    setState(() {
      _browserTabs.removeWhere((t) => t.id == id);
      if (_browserTabs.isEmpty) {
        // Closing the last tab lands on the New Tab page — never a dead end.
        _activeBrowserTabId = 0;
        _browserSubView = BrowserSubView.newTab;
        _viewMode = ViewMode.newTab;
      } else if (_activeBrowserTabId == id) {
        final wasIncognito = closedTab?.incognito ?? false;
        final matchingTabs = _browserTabs.where((t) => t.incognito == wasIncognito).toList();
        if (matchingTabs.isNotEmpty) {
          _activeBrowserTabId = matchingTabs.last.id;
        } else {
          final safeIdx = (idx >= _browserTabs.length) ? _browserTabs.length - 1 : (idx > 0 ? idx - 1 : 0);
          _activeBrowserTabId = _browserTabs[safeIdx].id;
        }
        final activeTab = _browserTabs.firstWhere((t) => t.id == _activeBrowserTabId, orElse: () => _browserTabs.first);
        _browserSubView = activeTab.isEmpty ? BrowserSubView.newTab : BrowserSubView.browsing;
        _viewMode = !activeTab.isEmpty ? ViewMode.browsing : ViewMode.newTab;
      }
    });
    _syncUrlController();
    _saveSession();
  }

  void _onBrowserNavigation(String url) {
    if (url.isEmpty || url == 'about:blank') return;
    final tab = _activeTab;
    if (tab.url == url && tab.url.isNotEmpty) return;
    tab.url = url;
    tab.title = url;
    tab.pushHistory(url);
    _suggestDebounce?.cancel();
    _ignoreUrlChanges = true;
    if (!_showHomeScreen) _urlController.text = url;
    _ignoreUrlChanges = false;
    _saveSession();
    setState(() {
      _browserSubView = BrowserSubView.browsing;
      _viewMode = ViewMode.browsing;
      _searchSuggestions = [];
      _suggestions = [];
    });
  }

  void _syncUrlController() {
    if (_browserTabs.isEmpty) { _urlController.text = ''; return; }
    final tab = _browserTabs.firstWhere((t) => t.id == _activeBrowserTabId, orElse: () => _browserTabs.first);
    _suggestDebounce?.cancel();
    _ignoreUrlChanges = true;
    if (!_showHomeScreen) {
      _urlController.text = tab.url.isEmpty ? '' : tab.url;
    }
    _ignoreUrlChanges = false;
    setState(() {
      _searchSuggestions = [];
      _suggestions = [];
    });
  }

  void _addHistoryEntry(String url, String title, {bool incognito = false}) {
    if (incognito || _isIncognitoActive) return;
    final tab = _browserTabs.isEmpty ? null : _activeBrowserTab;
    if (tab != null && tab.incognito) return;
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

  void _navigateInCurrentTab(String raw) {
    String url;
    if (raw.contains(' ') || (!raw.contains('.') && !raw.contains('://'))) {
      url = 'https://www.google.com/search?q=${Uri.encodeComponent(raw)}';
    } else {
      url = raw.startsWith('http://') || raw.startsWith('https://') ? raw : 'https://$raw';
    }
    _suggestDebounce?.cancel();
    _urlFocusNode.unfocus();
    _ignoreUrlChanges = true;
    _urlController.text = url;
    _ignoreUrlChanges = false;
    if (_browserTabs.isEmpty) {
      _navigateOrOpenNewTab(raw);
      return;
    }
    final tab = _activeTab;
    tab.url = url;
    tab.title = url;
    tab.pushHistory(url);
    _warmUpDns(url);
    setState(() {
      _browserSubView = BrowserSubView.browsing;
      _viewMode = ViewMode.browsing;
      _searchSuggestions = [];
      _suggestions = [];
    });
    _saveSession();
    final c = _activeWebview;
    if (c != null) {
      _loadInActiveTab(url);
    } else {
      _pendingNavigationUrl = url;
    }
  }

  /// Loads [url] into the active tab's webview. Failures are logged instead of
  /// swallowed and retried once next frame — the webview of a fresh NTP tab is
  /// often still attaching its platform view when the user hits search/Enter.
  Future<void> _loadInActiveTab(String url) async {
    final c = _activeWebview;
    if (c == null) {
      _pendingNavigationUrl = url;
      return;
    }
    try {
      await c.loadUrl(urlRequest: URLRequest(url: WebUri(url)));
      debugPrint('MAKAW-NAV LOADED ok url=$url');
    } catch (e, st) {
      debugPrint('MAKAW-NAV LOAD FAIL url=$url err=$e\n$st');
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        final c2 = _activeWebview;
        if (c2 == null) return;
        try {
          await c2.loadUrl(urlRequest: URLRequest(url: WebUri(url)));
          debugPrint('MAKAW-NAV LOADED (retry) url=$url');
        } catch (e2) {
          debugPrint('MAKAW-NAV LOAD FAIL(2) url=$url err=$e2');
          _pendingNavigationUrl = url;
          if (mounted) setState(() {});
        }
      });
    }
  }

  void _navigateOrOpenNewTab(String raw, {bool? incognito}) {
    final useIncognito = incognito ?? _isIncognitoActive;
    String url;
    if (raw.contains(' ') || (!raw.contains('.') && !raw.contains('://'))) {
      url = 'https://www.google.com/search?q=${Uri.encodeComponent(raw)}';
    } else {
      url = raw.startsWith('http://') || raw.startsWith('https://') ? raw : 'https://$raw';
    }

    if (_browserTabs.isEmpty) {
      debugPrint('MAKAW-NAV emptyTabs -> create url=$url c_is_null=${_activeWebview == null}');
      _createBrowserTab(incognito: useIncognito, url: url);
      final tab = _activeTab;
      tab.pushHistory(url);
      _suggestDebounce?.cancel();
      _urlFocusNode.unfocus();
      _ignoreUrlChanges = true;
      _urlController.text = url;
      _ignoreUrlChanges = false;
      _warmUpDns(url);
      setState(() {
        _browserSubView = BrowserSubView.browsing;
        _viewMode = ViewMode.browsing;
        _searchSuggestions = [];
      });
      if (!tab.incognito && !useIncognito) {
        _addHistoryEntry(url, url);
      }
      _saveSession();
      _pendingNavigationUrl = url;
      debugPrint('MAKAW-NAV emptyTabs setPending=$_pendingNavigationUrl');
      return;
    }

    final tab = _activeTab;
    final isNtp = tab.url.isEmpty || tab.url == 'about:blank';

    if (isNtp) {
      debugPrint('MAKAW-NAV isNtp url=$url c_is_null=${_activeWebview == null}');
      tab.url = url;
      tab.title = url;
      tab.pushHistory(url);
      _suggestDebounce?.cancel();
      _urlFocusNode.unfocus();
      _ignoreUrlChanges = true;
      _urlController.text = url;
      _ignoreUrlChanges = false;
      _warmUpDns(url);
      setState(() {
        _browserSubView = BrowserSubView.browsing;
        _viewMode = ViewMode.browsing;
        _searchSuggestions = [];
      });
      if (!tab.incognito && !useIncognito) {
        _addHistoryEntry(url, url);
      }
      _saveSession();
      final c = _activeWebview;
      if (c != null) {
        debugPrint('MAKAW-NAV isNtp directLoad url=$url');
        _loadInActiveTab(url);
      } else {
        _pendingNavigationUrl = url;
        debugPrint('MAKAW-NAV isNtp setPending=$_pendingNavigationUrl');
      }
    } else {
      debugPrint('MAKAW-NAV newTab(from existing) create url=$url incognito=$useIncognito');
      _createBrowserTab(incognito: useIncognito, url: url);
      final newTab = _activeTab;
      newTab.pushHistory(url);
      _suggestDebounce?.cancel();
      _urlFocusNode.unfocus();
      _ignoreUrlChanges = true;
      _urlController.text = url;
      _ignoreUrlChanges = false;
      _warmUpDns(url);
      setState(() {
        _browserSubView = BrowserSubView.browsing;
        _viewMode = ViewMode.browsing;
        _searchSuggestions = [];
      });
      if (!newTab.incognito && !useIncognito) {
        _addHistoryEntry(url, url);
      }
      _saveSession();
      _pendingNavigationUrl = url;
    }
  }

  Future<void> _showTabSwitcher() async {
    // Fire snapshot asynchronously so opening the tab tray is instantaneous
    _captureCurrentTabSnapshot();
    if (!mounted) return;
    final activeTab = _browserTabs.isEmpty
        ? null
        : _browserTabs.firstWhere(
            (t) => t.id == _activeBrowserTabId,
            orElse: () => _browserTabs.first,
          );
    Navigator.of(context).push(
      PageRouteBuilder(
        pageBuilder: (_, __, ___) => TabTrayPage(
          tabs: _browserTabs,
          activeTabId: _activeBrowserTabId,
          snapshots: _tabSnapshots,
          initialIsIncognito: activeTab?.incognito ?? false,
          onSwitchTab: (id) {
            _switchBrowserTab(id);
          },
          onCloseTab: (id) {
            _closeBrowserTab(id);
          },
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

  /// Intercepts file download requests, checks if the file has already been downloaded,
  /// and prompts the user with "Download again?" so they can cancel if triggered by error.
  Future<void> _handleDownloadRequest(String url, {String? filename}) async {
    final mgr = _downloadManager;
    if (mgr == null) return;

    final resolvedFilename = mgr.resolveFilename(url, filename: filename);
    final isDup = mgr.isDuplicate(url, filename: filename);

    if (isDup && mounted) {
      final shouldDownload = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: kSurfaceElevated,
          title: const Text('Download again?', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
          content: Text(
            'You have already downloaded "$resolvedFilename". Do you want to download it again?',
            style: const TextStyle(color: kTextSecondary, fontSize: 14),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel', style: TextStyle(color: kTextSecondary)),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF14B8A6)),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Download again'),
            ),
          ],
        ),
      );

      if (shouldDownload != true) {
        return;
      }

      await mgr.enqueue(url, filename: resolvedFilename, forceNew: true);
      return;
    }

    await mgr.enqueue(url, filename: resolvedFilename);
  }

  void _showDownloadBanner(DownloadItem item, {required bool completed, bool failed = false}) {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;

    final filePath = item.savePath ?? item.filePath;
    final accent = failed
        ? const Color(0xFFEF4444)
        : (completed ? const Color(0xFF10B981) : const Color(0xFFFB923C));
    final badgeText = failed
        ? 'DOWNLOAD FAILED'
        : (completed ? 'DOWNLOAD COMPLETED' : 'DOWNLOAD STARTED');
    final subText = failed
        ? (item.error ?? 'Could not complete download')
        : (completed
            ? '${item.sizeStr != '--' ? '${item.sizeStr}  \u2022  ' : ''}Saved to ${filePath != null ? p.basename(p.dirname(filePath)) : 'Downloads'}'
            : 'Saving to ${filePath != null ? p.basename(p.dirname(filePath)) : 'Downloads'}');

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
                    _openFile(filePath);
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

  void _showMediaSnifferPage() {
    if (_pendingMedia.isEmpty) return;
    final items = List<MediaItem>.from(_pendingMedia);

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
          _handleDownloadRequest(item.url, filename: item.url.split('/').last.split('?').first);
          setState(() {});
        },
        onDownloadAll: (items) async {
          for (final item in items) {
            await _handleDownloadRequest(item.url, filename: item.url.split('/').last.split('?').first);
            _pendingMedia.removeWhere((m) => m.url == item.url);
          }
          setState(() {});
        },
        onClear: () {
          _pendingMedia.clear();
          setState(() {});
        },
        onDelete: (item) {
          _pendingMedia.removeWhere((m) => m.url == item.url);
          _tabSuppressedMedia.add(item.url);
          setState(() {});
        },
        onStitch: (item) async {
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
          final idx = _pendingMedia.indexWhere((m) => m.url == oldItem.url);
          if (idx >= 0) {
            final old = _pendingMedia[idx];
            _pendingMedia[idx] = MediaItem(url: old.url, type: old.type, title: newName, formats: old.formats);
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
    final result = await _updateService!.checkForUpdate();
    if (!mounted) return;
    switch (result.result) {
      case UpdateCheckResult.available:
        _showUpdateDialog(result.info!);
      case UpdateCheckResult.upToDate:
        _showToast('Already up to date');
      case UpdateCheckResult.error:
        _showToast('Update check failed: ${result.error}');
    }
  }

  void _showUpdateDialog(UpdateInfo info) {
    showDialog(
      context: context,
      barrierDismissible: !info.mandatory,
      builder: (ctx) => AlertDialog(
        backgroundColor: kSurfaceElevated,
        title: Row(
          children: [
            Icon(Icons.system_update, color: kPrimaryBlue),
            SizedBox(width: 8),
            Expanded(child: Text('Update Available', style: TextStyle(fontSize: 16))),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Version ${info.versionName} (build ${info.versionCode})',
                style: TextStyle(fontWeight: FontWeight.bold)),
            if (info.releaseNotes.isNotEmpty) ...[
              SizedBox(height: 8),
              Text(info.releaseNotes, style: TextStyle(fontSize: 13, color: Colors.grey)),
            ],
            SizedBox(height: 12),
            if (info.mandatory)
              Container(
                padding: EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: Colors.red.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Row(
                  children: [
                    Icon(Icons.warning, color: Colors.red, size: 16),
                    SizedBox(width: 6),
                    Expanded(child: Text('This update is required to continue using the app.',
                        style: TextStyle(color: Colors.red[200], fontSize: 12))),
                  ],
                ),
              ),
          ],
        ),
        actions: [
          if (!info.mandatory)
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text('Later', style: TextStyle(color: Colors.grey)),
            ),
          ElevatedButton.icon(
            icon: Icon(Icons.download, size: 16),
            label: Text('Update'),
            onPressed: () {
              Navigator.pop(ctx);
              _downloadAndInstallUpdate(info);
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: kPrimaryBlue,
              padding: EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _downloadAndInstallUpdate(UpdateInfo info) async {
    final scaffold = ScaffoldMessenger.of(context);
    double progress = 0;
    final progressController = StreamController<double>.broadcast();

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          progressController.stream.listen((p) {
            if (ctx.mounted) {
              setDialogState(() => progress = p);
            }
          });
          return AlertDialog(
            backgroundColor: kSurfaceElevated,
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    SizedBox(
                      width: 24, height: 24,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: kPrimaryBlue,
                        value: progress > 0 ? progress : null,
                      ),
                    ),
                    SizedBox(width: 16),
                    Expanded(
                      child: Text(
                        progress > 0
                            ? 'Downloading ${(progress * 100).toInt()}%...'
                            : 'Downloading update...',
                        style: TextStyle(fontSize: 14),
                      ),
                    ),
                  ],
                ),
                if (progress > 0) ...[
                  SizedBox(height: 12),
                  LinearProgressIndicator(
                    value: progress,
                    backgroundColor: Colors.grey[800],
                    color: kPrimaryBlue,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ],
              ],
            ),
          );
        },
      ),
    );

    final path = await _updateService?.downloadApk(
      info,
      onProgress: (received, total) {
        if (total > 0) {
          final p = (received / total).clamp(0.0, 1.0);
          progressController.add(p);
        }
      },
    );

    await progressController.close();
    if (mounted) Navigator.of(context).pop();

    if (!mounted) return;
    if (path == null) {
      scaffold.showSnackBar(SnackBar(content: Text('Download failed')));
      return;
    }

    scaffold.showSnackBar(SnackBar(content: Text('Installing...')));
    final installed = await _updateService?.installApk(path) ?? false;
    if (!installed) {
      scaffold.showSnackBar(SnackBar(
        content: Text('Tap the notification or open the APK from downloads to install.'),
        duration: Duration(seconds: 5),
      ));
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
        'themeMode': widget.themeMode,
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
        widget.onThemeChanged?.call(data['themeMode'] as String);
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
      builder: (ctx) => AlertDialog(
        backgroundColor: kSurfaceElevated,
        title: Text('Find in Page', style: TextStyle(color: Colors.white)),
        content: TextField(
          controller: _findController,
          style: TextStyle(color: Theme.of(ctx).colorScheme.onSurface),
          decoration: InputDecoration(
            hintText: 'Search...',
            hintStyle: TextStyle(color: Theme.of(ctx).colorScheme.onSurface.withOpacity(0.6)),
            filled: true,
            fillColor: Theme.of(ctx).cardColor,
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
      ),
    );
  }

  void _applyDesktopSite(bool enable) {
    final c = _activeWebview;
    if (c == null) return;
    if (enable) {
      c.setSettings(settings: InAppWebViewSettings(
        javaScriptEnabled: true,
        userAgent: _desktopUA,
      ));
    } else {
      c.setSettings(settings: InAppWebViewSettings(
        javaScriptEnabled: true,
        userAgent: _stealthUA,
      ));
    }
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
    _saveSession();
    WidgetsBinding.instance.removeObserver(this);
    _urlFocusNode.removeListener(_onUrlFocusChanged);
    _musicService.removeListener(_onMusicChanged);
    HistoryService.historyVersion.removeListener(_onHistoryVersionChanged);
    _downloadManager?.dispose();
    _updateService?.cleanOldApks();
    _urlController.dispose();
    _searchController.dispose();
    _tabControllers.clear();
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
    final isDesktop = !kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS || Responsive.isDesktop(context));
    final scaffold = isDesktop ? _buildDesktopScaffold() : _buildMobileScaffold();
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

  Widget _buildMobileScaffold() {
    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      body: Stack(
        children: [
          PopScope(
            canPop: false,
            onPopInvokedWithResult: (didPop, _) async {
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
                  final tab = _browserTabs.firstWhere((t) => t.id == _activeBrowserTabId, orElse: () => _browserTabs.first);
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
            },
            child: SafeArea(
              bottom: !_isMakawHome,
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
    return Scaffold(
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
    );
  }

  /// Opens an ecosystem hub page (desktop + mobile).
  void _openEcosystem(String ecosystemId) {
    if (Responsive.isDesktop(context) && !kIsWeb) {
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
      _openTerminalSession(-1);
      return;
    }
    Ecosystem? ecosystem;
    for (final e in Ecosystems.all) {
      if (e.id == ecosystemId) {
        ecosystem = e;
        break;
      }
    }
    if (ecosystem == null) return;
    if (ecosystem.id == 'browser') {
      // The browser renders in-place as the app's main surface: pop any pushed
      // hub/tool routes, then open the last tab (or the New Tab page) — never
      // the Makaw Root Portal grid.
      _openBrowserTab();
      return;
    }
    final hub = ecosystem;
    if (!mounted) return;
    _scheduleNavigation(() => _pushEcosystemHub(hub));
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

  void _pushEcosystemHub(Ecosystem hub) {
    if (!mounted) return;
    _currentView = 'browser';
    _viewMode = ViewMode.home;
    _browserSubView = BrowserSubView.browsing;
    final route = PageRouteBuilder(
      settings: RouteSettings(name: '/ecosystem_hub/${hub.id}'),
      pageBuilder: (_, __, ___) {
        final content = EcosystemHubPage(
          ecosystem: hub,
          onOpenTool: (tool) => _openEcosystemTool(hub, tool),
          onGoHome: _goToMakawHome,
          isDesktopShell: Responsive.isDesktop(context) && !kIsWeb,
          onSearch: _openUniversalSearch,
          recentActivity: hub.id == 'documents'
              ? RecentActivitySection(onOpen: (doc) => _openFile(doc.filePath, fromHome: true))
              : hub.id == 'terminal'
                  ? RecentTerminalSessionsSection(
                      onOpenSession: _openTerminalSession,
                      onNewSession: () => _openTerminalSession(-1),
                    )
                  : null,
          auxSections: hub.id == 'code_studio' ? [_buildRecentProjectsSection()] : const [],
        );
        if (!kIsWeb && Responsive.isDesktop(context)) {
          return DesktopPortalShell(
            onOpenEcosystem: _openEcosystem,
            onGoHome: _goToMakawHome,
            excludeEcosystemId: hub.id,
            child: content,
          );
        }
        return Material(color: const Color(0xFF0F172A), child: content);
      },
      transitionDuration: const Duration(milliseconds: 220),
      reverseTransitionDuration: const Duration(milliseconds: 160),
      transitionsBuilder: (_, anim, __, child) => FadeTransition(opacity: anim, child: child),
    );
    // Navigating hub→hub replaces the current hub instead of stacking another
    // (the Main Menu rail on a hub lists the other ecosystems).
    if (_hubRouteObserver.hasHub) {
      Navigator.of(context).pushReplacement(route);
    } else {
      Navigator.of(context).push(route).then((_) {
        if (mounted) {
          setState(() {
            _currentView = 'browser';
            _viewMode = ViewMode.home;
            _browserSubView = BrowserSubView.browsing;
          });
        }
      });
    }
  }

  /// Hosts pushed tool pages within a [Material] so inked taps render
  /// correctly. The Main Menu rail (DesktopPortalShell) is intentionally NOT
  /// wrapped here: per the model, tool pages have no rail.
  ///
  /// On desktop a floating bottom-right cluster gives one-tap navigation back:
  /// when an ecosystem hub route is alive underneath, a "hub" home button
  /// (back to the tool's own ecosystem hub) is shown alongside the Makaw logo
  /// (directly to the Makaw Home / Root Portal).
  Widget _wrapDesktopShell(Widget child) {
    final shelled = Material(
      color: const Color(0xFF0F172A),
      child: child,
    );
    if (!kIsWeb && Responsive.isDesktop(context)) {
      final isTool = _hasEcosystemHubRoute();
      return Stack(
        children: [
          Positioned.fill(child: shelled),
          Positioned(
            right: 18,
            bottom: 18,
            // InkWell (for the float buttons' ripples) requires a Material
            // ancestor; the page's Material is a Stack sibling, so provide one.
            child: Material(
              color: Colors.transparent,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (isTool) ...[
                    _buildEcosystemHubFloatButton(),
                    const SizedBox(width: 10),
                  ],
                  _buildMakawHomeFloatButton(),
                ],
              ),
            ),
          ),
        ],
      );
    }
    return shelled;
  }

  /// True when an ecosystem hub route is still alive in the navigator stack
  /// (so a pushed tool page can offer a "back to its ecosystem hub" button).
  bool _hasEcosystemHubRoute() => _hubRouteObserver.hasHub;

  String? _ecosystemNameForHub() {
    final id = _hubRouteObserver.topHubId;
    if (id == null) return null;
    for (final e in Ecosystems.all) {
      if (e.id == id) return e.name;
    }
    return null;
  }

  /// Floating "hub" home button shown on ecosystem tool pages: returns to the
  /// tool's own ecosystem hub (not to the Makaw Home / Root Portal).
  Widget _buildEcosystemHubFloatButton() {
    final ecosystemName = _ecosystemNameForHub() ?? 'Ecosystem';
    return Tooltip(
      message: '$ecosystemName hub',
      child: InkWell(
        borderRadius: BorderRadius.circular(28),
        onTap: _goToActiveEcosystemHub,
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
          child: const Icon(Icons.grid_view_rounded, color: Colors.white, size: 20),
        ),
      ),
    );
  }

  /// Pops back through any tool screens until the current ecosystem's hub.
  void _goToActiveEcosystemHub() {
    if (!mounted) return;
    _scheduleNavigation(() {
      if (!mounted) return;
      Navigator.of(context)
          .popUntil((route) => (route.settings.name ?? '').startsWith(_HubRouteObserver._hubPrefix));
    });
  }

  /// Floating Makaw logo that always returns to the Makaw Home / Root Portal.
  Widget _buildMakawHomeFloatButton() {
    return Tooltip(
      message: 'Makaw Home',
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
    final destination = (Responsive.isDesktop(context))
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

  /// Recent / saved projects shown on the Code Studio hub.
  Widget _buildRecentProjectsSection() {
    final projects = List<Map<String, dynamic>>.from(_projects);
    projects.sort((a, b) => (b['updated_at']?.toString() ?? '').compareTo(a['updated_at']?.toString() ?? ''));
    final recents = projects.take(5).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Icon(Icons.folder_rounded, color: Color(0xFFFBBF24), size: 18),
            const SizedBox(width: 6),
            const Text('Recent Projects',
                style: TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w600)),
          ],
        ),
        const SizedBox(height: 10),
        if (recents.isEmpty)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(color: const Color(0xFF1E293B), borderRadius: BorderRadius.circular(12)),
            child: const Text('No saved projects yet — write code in Studio and tap Save',
                style: TextStyle(color: Color(0xFF64748B), fontSize: 13)),
          )
        else
          for (final p in recents)
            Container(
              margin: const EdgeInsets.only(bottom: 6),
              decoration: BoxDecoration(color: const Color(0xFF1E293B), borderRadius: BorderRadius.circular(10)),
              child: ListTile(
                dense: true,
                leading: Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: const Color(0xFF818CF8).withOpacity(0.15),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Icon(Icons.insert_drive_file, color: Color(0xFF818CF8), size: 20),
                ),
                title: Text(p['name']?.toString() ?? 'untitled',
                    style: const TextStyle(color: Colors.white, fontSize: 13),
                    overflow: TextOverflow.ellipsis),
                subtitle: Text('${p['language'] ?? 'javascript'}',
                    style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11)),
                trailing: const Icon(Icons.open_in_new, color: Color(0xFF94A3B8), size: 18),
                onTap: () => _openStudioWorkspace(Directory(_projectPath)),
              ),
            ),
      ],
    );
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

  /// Opens a tool page within an ecosystem, loading the tool behind the hub.
  void _openEcosystemTool(Ecosystem ecosystem, EcosystemTool tool) {
    if (ecosystem.id == 'utilities') {
      _launchUtility(tool.view);
      return;
    }
    if (tool.view == 'browser') {
      _openBrowserTab();
      return;
    }
    final page = _buildFeaturePage(tool.view);
    if (page != null) {
      if (!mounted) return;
      _scheduleNavigation(() {
        if (!mounted) return;
        Navigator.of(context).push(PageRouteBuilder(
          pageBuilder: (_, __, ___) => _wrapDesktopShell(page),
          transitionDuration: const Duration(milliseconds: 200),
          reverseTransitionDuration: const Duration(milliseconds: 150),
          transitionsBuilder: (_, anim, __, child) => FadeTransition(opacity: anim, child: child),
        ));
      });
    }
  }

  /// Launches a real Windows OS utility from the Utilities ecosystem.
  void _launchUtility(String view) {
    final home = PlatformPaths.home();
    switch (view) {
      case 'util_this_pc':
        SystemLauncher.openThisPc();
      case 'util_profile':
        if (home.isNotEmpty) SystemLauncher.openExplorer(home);
      case 'util_downloads':
        SystemLauncher.openDownloads();
      case 'util_cmd':
        if (home.isNotEmpty) SystemLauncher.openTerminalAt(home);
      case 'util_powershell':
        if (home.isNotEmpty) SystemLauncher.openPowerShellAt(home);
      case 'util_run':
        SystemLauncher.openRunDialog();
      case 'util_taskmgr':
        SystemLauncher.openTaskManager();
      case 'util_settings':
        SystemLauncher.openSettings();
      case 'util_display':
        SystemLauncher.openDisplaySettings();
      case 'util_device':
        SystemLauncher.openDeviceManager();
      case 'util_disk':
        SystemLauncher.openDiskManagement();
      case 'util_control':
        SystemLauncher.openControlPanel();
      case 'util_sysinfo':
        SystemLauncher.openSystemInfo();
      case 'util_notepad':
        SystemLauncher.openNotepad();
      case 'util_calc':
        SystemLauncher.openCalculator();
    }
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
        !_dismissedHomeItems.contains('video_tile_$videoPath')) {
      return _buildHomeVideoPlayerCard(videoPath);
    }
    return null;
  }

  Widget _buildHomeMusicPlayerCard() {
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

        return Container(
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFF172236), Color(0xFF1E293B)],
            ),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: _musicService.isPlaying
                  ? kAccentTeal.withValues(alpha: 0.45)
                  : const Color(0xFF334155),
            ),
            boxShadow: const [
              BoxShadow(
                color: Color(0x3D000000),
                blurRadius: 14,
                offset: Offset(0, 5),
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
                  InkWell(
                    onTap: () => _switchToView('music'),
                    borderRadius: BorderRadius.circular(14),
                    child: MediaArtworkWidget(
                      filePath: song.filePath,
                      isVideo: false,
                      width: 64,
                      height: 64,
                      borderRadius: BorderRadius.circular(14),
                      fit: BoxFit.cover,
                      fallbackColor: const Color(0xFF0F172A),
                      iconColor: kAccentTeal,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: InkWell(
                      onTap: () => _switchToView('music'),
                      borderRadius: BorderRadius.circular(8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            song.displayTitle,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              height: 1.22,
                            ),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '${song.displayArtist}${song.displayAlbum.isNotEmpty && song.displayAlbum != "Unknown Album" ? " · ${song.displayAlbum}" : ""}',
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.72),
                              fontSize: 12.5,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 6),
                          Row(
                            children: [
                              if (song.formatBadge.isNotEmpty) ...[
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: kAccentTeal.withValues(alpha: 0.16),
                                    borderRadius: BorderRadius.circular(5),
                                    border: Border.all(color: kAccentTeal.withValues(alpha: 0.35)),
                                  ),
                                  child: Text(
                                    song.formatBadge,
                                    style: const TextStyle(
                                      color: kAccentTeal,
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
                                color: kAccentTeal,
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
                                    color: Colors.white.withValues(alpha: 0.55),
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
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        icon: const Icon(Icons.close_rounded, color: Colors.white38, size: 18),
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
                        icon: const Icon(Icons.open_in_full_rounded, color: Colors.white54, size: 16),
                        constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                        padding: EdgeInsets.zero,
                        tooltip: 'Open Music Player',
                        onPressed: () => _switchToView('music'),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 4),
              SliderTheme(
                data: const SliderThemeData(
                  trackHeight: 3,
                  thumbShape: RoundSliderThumbShape(enabledThumbRadius: 5),
                  overlayShape: RoundSliderOverlayShape(overlayRadius: 12),
                  activeTrackColor: kAccentTeal,
                  inactiveTrackColor: Color(0xFF334155),
                  thumbColor: kAccentTeal,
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
                      color: isFav ? const Color(0xFFF472B6) : Colors.white60,
                      size: 20,
                    ),
                    tooltip: 'Favourite',
                    onPressed: () => _musicService.toggleFavorite(song.id),
                  ),
                  IconButton(
                    icon: const Icon(Icons.skip_previous_rounded, color: Colors.white70, size: 26),
                    tooltip: 'Previous',
                    onPressed: () => _musicService.previousSong(),
                  ),
                  IconButton(
                    icon: Icon(
                      _musicService.isPlaying
                          ? Icons.pause_circle_filled_rounded
                          : Icons.play_circle_filled_rounded,
                      color: kAccentTeal,
                      size: 40,
                    ),
                    tooltip: _musicService.isPlaying ? 'Pause' : 'Play',
                    onPressed: () => _musicService.togglePlayPause(),
                  ),
                  IconButton(
                    icon: const Icon(Icons.skip_next_rounded, color: Colors.white70, size: 26),
                    tooltip: 'Next',
                    onPressed: () => _musicService.nextSong(),
                  ),
                  IconButton(
                    icon: const Icon(Icons.queue_music_rounded, color: Colors.white60, size: 21),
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

        return Container(
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFF192038), Color(0xFF1E293B)],
            ),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: isPlaying
                  ? const Color(0xFF818CF8).withValues(alpha: 0.45)
                  : const Color(0xFF334155),
            ),
            boxShadow: const [
              BoxShadow(
                color: Color(0x3D000000),
                blurRadius: 14,
                offset: Offset(0, 5),
              ),
            ],
          ),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  InkWell(
                    onTap: () => _openFile(videoPath, fromHome: true),
                    borderRadius: BorderRadius.circular(12),
                    child: MediaArtworkWidget(
                      filePath: videoPath,
                      isVideo: true,
                      width: 64,
                      height: 64,
                      borderRadius: BorderRadius.circular(12),
                      fit: BoxFit.cover,
                      fallbackColor: const Color(0xFF0F172A),
                      iconColor: const Color(0xFF818CF8),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: InkWell(
                      onTap: () => _openFile(videoPath, fromHome: true),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            title,
                            style: const TextStyle(
                              color: Colors.white,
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
                              color: Colors.white.withValues(alpha: 0.68),
                              fontSize: 12,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                  ),
                  IconButton(
                    icon: Icon(
                      isPlaying
                          ? Icons.pause_circle_filled_rounded
                          : Icons.play_circle_filled_rounded,
                      color: const Color(0xFF818CF8),
                      size: 38,
                    ),
                    constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
                    padding: EdgeInsets.zero,
                    tooltip: isPlaying ? 'Pause' : 'Resume watching',
                    onPressed: () {
                      if (_videoService.activeVideoPath == videoPath && _videoService.onTogglePlayback != null) {
                        _videoService.toggleActiveVideoPlayPause();
                      } else {
                        _openFile(videoPath, fromHome: true);
                      }
                    },
                  ),
                  const SizedBox(width: 4),
                  IconButton(
                    icon: const Icon(Icons.close_rounded, color: Colors.white38, size: 18),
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
                    backgroundColor: const Color(0xFF334155),
                    valueColor: const AlwaysStoppedAnimation<Color>(Color(0xFF818CF8)),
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
        imageService: _imageService,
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
        onOpenImage: (image) => _openFile(image.filePath),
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

  Widget _buildTerminalPage() {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          Navigator.of(context).pop();
        }
      },
      child: const TerminalSessionsPage(),
    );
  }

  /// Opens the Terminal tool focused on a specific session (from the hub's
  /// Recent Sessions section).
  void _openTerminalSession(int sessionId) {
    if (!mounted) return;
    _scheduleNavigation(() {
      if (!mounted) return;
      Navigator.of(context).push(PageRouteBuilder(
        pageBuilder: (_, __, ___) => _wrapDesktopShell(TerminalSessionsPage(initialSessionId: sessionId)),
        transitionDuration: const Duration(milliseconds: 200),
        reverseTransitionDuration: const Duration(milliseconds: 150),
        transitionsBuilder: (_, anim, __, child) => FadeTransition(opacity: anim, child: child),
      ));
    });
  }

  Widget _buildFeatureScaffold(String title, IconData icon, Widget body) {
    final hubName = _ecosystemNameForHub();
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
            tooltip: hubName != null ? 'Back to $hubName Hub' : 'Back',
          ),
          leadingWidth: hubName != null ? 300 : kToolbarHeight,
          titleSpacing: hubName != null ? 0 : null,
          title: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, size: 20, color: kAccentTeal),
            SizedBox(width: 8),
            Flexible(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(title, overflow: TextOverflow.ellipsis),
                  if (hubName != null)
                    Text(
                      'From $hubName Hub',
                      style: TextStyle(fontSize: 11, color: Theme.of(context).colorScheme.onSurface.withOpacity(0.5)),
                    ),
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
                  SizedBox(width: 8),
                ],
                if (!inc && _urlController.text.isNotEmpty && _urlController.text.startsWith('https'))
                  Icon(Icons.lock_outline, size: 14, color: Colors.green),
                Expanded(
                  child: Text(
                    _urlController.text.isNotEmpty ? _cleanDisplayUrl(_urlController.text) : (inc ? 'Search privately' : 'Search or enter address'),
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
    if (_isMakawHome) {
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
    return Container(
      color: headerBg,
      padding: EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      child: Row(children: [
        if (Responsive.isDesktop(context) && !kIsWeb) ...[
          const SizedBox(width: 2),
          _buildDesktopNavButtons(inc: inc, iconColor: iconColor),
        ],
        const SizedBox(width: 2),
        _buildUrlPill(),
        if (Responsive.isDesktop(context) && !kIsWeb) ...[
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
        SizedBox(width: 4),
      ]),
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
          tooltip: 'Makaw Home',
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
              PopupMenuItem(value: 'gallery', child: ListTile(leading: Icon(Icons.photo_library, color: iconColor), title: Text('Gallery', style: TextStyle(color: textColor)), dense: true)),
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
                  hintText: inc ? 'Search privately' : 'Search or enter address',
                  hintStyle: TextStyle(color: hintColor, fontSize: 16),
                  prefixIcon: inc ? Padding(
                    padding: EdgeInsets.only(left: 12, right: 4),
                    child: Icon(Icons.visibility_off, size: 18, color: kIncognitoAccent),
                  ) : null,
                  border: InputBorder.none,
                  isDense: true,
                  contentPadding: EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                ),
                keyboardType: TextInputType.url,
                textInputAction: TextInputAction.go,
                onSubmitted: (v) {
                  if (v.trim().isNotEmpty) _typeViewNavigate(v.trim());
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
                    _ellipsisAction(Icons.download, 'Download', () { _showToast('Download page'); Navigator.of(ctx).pop(); }),
                    _ellipsisAction(Icons.info_outline, 'Info', () { _showToast('Page info'); Navigator.of(ctx).pop(); }),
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
                    _ellipsisItem(Icons.home_rounded, 'Makaw Home', () { Navigator.of(ctx).pop(); Future.microtask(_goToMakawHome); }),
                    _ellipsisItem(Icons.auto_awesome, 'Ask AI about this page', () { Navigator.of(ctx).pop(); Future.microtask(_showBrowserAiMode); }),
                    _ellipsisItem(Icons.folder, 'Add to Group', () { _showToast('Tab groups coming soon'); Navigator.of(ctx).pop(); }),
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
            return AlertDialog(
              backgroundColor: kSurfaceElevated,
              title: Text('Clear Browsing Data', style: TextStyle(color: Colors.white, fontSize: 18)),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CheckboxListTile(
                    value: clearHistory,
                    onChanged: (v) => setDlgState(() => clearHistory = v ?? false),
                    title: Text('Browsing history', style: TextStyle(color: Colors.white, fontSize: 14)),
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    activeColor: kAccentTeal,
                  ),
                  CheckboxListTile(
                    value: clearCookies,
                    onChanged: (v) => setDlgState(() => clearCookies = v ?? false),
                    title: Text('Cookies and site data', style: TextStyle(color: Colors.white, fontSize: 14)),
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    activeColor: kAccentTeal,
                  ),
                  CheckboxListTile(
                    value: clearCache,
                    onChanged: (v) => setDlgState(() => clearCache = v ?? false),
                    title: Text('Cached images and files', style: TextStyle(color: Colors.white, fontSize: 14)),
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    activeColor: kAccentTeal,
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  child: Text('Cancel', style: TextStyle(color: kTextSecondary)),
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
                  child: Text('Clear', style: TextStyle(color: kDanger)),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _showBookmarksDialog() {
    showDialog(
      context: context,
      builder: (ctx2) => AlertDialog(
        backgroundColor: kSurfaceElevated,
        title: Text('Bookmarks', style: TextStyle(color: Colors.white)),
        content: _shortcuts.isEmpty
            ? Text('No bookmarks', style: TextStyle(color: kTextSecondary))
            : SizedBox(
                width: double.minPositive,
                child: ListView(
                  shrinkWrap: true,
                  children: _shortcuts.map((s) => ListTile(
                    title: Text(s.$1, style: TextStyle(color: Colors.white)),
                    subtitle: Text(s.$2, style: TextStyle(color: kTextSecondary, fontSize: 11)),
                    onTap: () { Navigator.of(ctx2).pop(); _navigateOrOpenNewTab(s.$2); },
                  )).toList(),
                ),
              ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx2).pop(), child: Text('Close', style: TextStyle(color: kTextSecondary))),
        ],
      ),
    );
  }

  // ─── Browser Content ──────────────────────────────────────────────────────

  Widget _buildBrowserContent() {
    final isDesktopBrowser = Responsive.isDesktop(context) && !kIsWeb;
    Widget surface = _isBrowserNewTab
        ? ColoredBox(color: kSurfaceBase, child: _buildBrowserNewTabSurface())
        : _buildBrowsingSurface();
    // Tab webviews are mounted ONCE and stay alive under every sub-surface:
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
        if (_browserTabs.isNotEmpty) _buildWebviewArea(),
        surface,
      ],
    );
    if (isDesktopBrowser && !_isFullscreen && !_isMakawHome) {
      return CallbackShortcuts(
        bindings: {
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
              _buildDesktopTabStrip(),
              _chromeProgressBar(),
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
    final inc = _isIncognitoActive;
    final bg = inc ? kIncognitoBg : const Color(0xFF0B1120);
    final hairline = inc ? kIncognitoInput : const Color(0xFF1C2940);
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
                  icon: Icon(Icons.add_rounded, color: inc ? kIncognitoAccent : Colors.white70, size: 20),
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
    final active = tab.id == _activeBrowserTabId;
    final inc = _isIncognitoActive;
    // Active tab flows into the page below (Chrome behavior): full strip height,
    // content-colored, no bottom rounding, breaks the hairline underneath it.
    final topPad = active ? 0.0 : 4.0;
    final fg = inc ? Colors.white : Colors.white.withValues(alpha: 0.85);
    final tabBg = active
        ? (inc ? kIncognitoBg : kSurfaceBase)
        : (inc ? kIncognitoInput : const Color(0xFF16263F));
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
                color: inc ? kIncognitoAccent : Colors.white54,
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
                color: Colors.white38,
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
    if (_isIncognitoActive) return _buildIncognitoLandingPage();
    return BrowserNewTabView(
      onOpenMenu: _showEllipsisMenu,
      onShowTabs: _showTabSwitcher,
      onNewTab: () => _createBrowserTab(incognito: _isIncognitoActive),
      onGoHome: _goToMakawHome,
      onNavigate: _navigateOrOpenNewTab,
      onOpenBookmarks: _showBookmarksDialog,
      onEditShortcuts: _showEditShortcutsDialog,
      autofocus: _ntpAutofocus,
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
      tabCount: _browserTabs.length,
      isDesktop: Responsive.isDesktop(context) && !kIsWeb,
    );
  }

  /// Retries the failed page load: clears the error state then reloads.
  void _retryActiveTab() {
    final id = _activeBrowserTabId;
    setState(() {
      _tabErrorUrls.remove(id);
      _tabErrorMessages.remove(id);
      _tabProgress[id] = 0;
    });
    _activeWebview?.reload().catchError((_) {});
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
    if (_isMakawHome) {
      return _buildHomeContent();
    }

    return Column(
      children: [
        if (!_isFullscreen && !_isMakawHome) _buildBrowserHeader(),
        Expanded(
          child: BrowserActivePage(
            progress: progress / 100.0,
            isLoading: isLoading,
            hasError: _tabErrorMessages.containsKey(activeId),
            failedUrl: _tabErrorUrls[activeId] ?? tab.url,
            errorMessage: _tabErrorMessages[activeId] ?? '',
            mediaCount: _pendingMedia.length,
            tabCount: _currentModeTabCount,
            showDock: (Responsive.isDesktop(context) && !kIsWeb) ? false : _browserDockVisible,
            canGoBack: tab.canGoBack,
            canGoForward: tab.canGoForward,
            onBack: () => _activeWebview?.goBack(),
            onForward: () => _activeWebview?.goForward(),
            onHome: _goToMakawHome,
            onTabs: _showTabSwitcher,
            onMenu: _showEllipsisMenu,
            onStop: () => _activeWebview?.stopLoading(),
            onReload: _retryActiveTab,
            onMediaTap: _showMediaSnifferPage,
            onAi: _showBrowserAiMode,
            showCaptchaNote: _isGoogleCaptchaUrl(tab.url),
            child: Stack(
              children: [
                if (showHome && !isTypeView) _buildHomeContent(),
                if (isTypeView) _buildTypeView(),
              ],
            ),
          ),
        ),
      ],
    );
  }


  Widget _buildWebviewArea() {
    final activeIndex = _browserTabs.indexWhere((t) => t.id == _activeBrowserTabId);
    return Container(
      color: _isIncognitoActive ? const Color(0xFF0F172A) : Colors.white,
      padding: EdgeInsets.only(top: _isFullscreen ? 0 : MediaQuery.of(context).padding.top),
      child: Stack(
        children: [
          if (_browserTabs.isNotEmpty && activeIndex >= 0)
            IndexedStack(
              index: activeIndex,
              children: _browserTabs.map((tab) => _buildTabWebView(tab)).toList(),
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
        ],
      ),
    );
  }

  /// Central state-machine transition for the Browser home layer.
  void _enterBrowserSubView(BrowserSubView view) {
    _searchSuggestions = [];
    _suggestions = [];
    setState(() {
      _browserSubView = view;
      switch (view) {
        case BrowserSubView.newTab:
          _viewMode = ViewMode.newTab;
        case BrowserSubView.browsing:
          _viewMode = ViewMode.browsing;
      }
      _urlController.clear();
    });
  }

  void _goHome() {
    _goToMakawHome();
  }

  void _goToNtp({bool focusOmnibox = false}) {
    // Desktop never autofocuses the NTP search: an autofocused TextField racing
    // webview platform-view mount/destroy on Windows triggers the plugin's
    // text-input attach storm ("view ID is null") that kills the app.
    _ntpAutofocus = focusOmnibox && (kIsWeb || Responsive.isMobile(context));
    _enterBrowserSubView(BrowserSubView.newTab);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _ntpAutofocus = false;
    });
  }

  void _goIncognitoNtp() {
    _enterBrowserSubView(BrowserSubView.newTab);
  }

  void _goToMakawHome() {
    if (!mounted) return;
    unawaited(_loadHomeRecentFiles());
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

  /// Opens the Browser directly — last session tab or New Tab page, never a Hub.
  void _openBrowserTab() {
    if (!mounted) return;
    if (Navigator.of(context).canPop()) {
      Navigator.of(context).popUntil((r) => r.isFirst);
    }
    setState(() {
      _currentView = 'browser';
      if (_browserTabs.isEmpty) {
        _createBrowserTab();
      } else {
        final tab = _activeBrowserTab;
        if (tab.url.isEmpty || tab.url == 'about:blank') {
          _goToNtp();
        } else {
          _enterBrowserSubView(BrowserSubView.browsing);
          _syncUrlController();
        }
      }
    });
  }
  // ─── Home Screen ───────────────────────────────────────────────────────────

  Widget _buildHomeContent() {
    if (_isIncognitoActive) return _buildIncognitoLandingPage();
    if (_showHomeScreen) _urlController.clear();
    // ─── Makaw Root Portal: full-bleed master launcher canvas (no footer) ───
    return MakawHomePortalPage(
      onNavigate: (route) => _switchToView(route),
      onOpenEcosystem: (id) => _openEcosystem(id),
      onOpenSearch: _openUniversalSearch,
      onOpenQrScanner: () => _scanQRCode(),
      onToggleIncognito: () => _goIncognitoNtp(),
      onOpenAiAssistant: () => _showAIChat(),
      onNewTab: _openBrowserTab,
      continueItems: _buildHomeContinueItems(),
      recentItems: _buildHomeRecentItems(),
      playerWidget: _buildHomePlayerWidget(),
      onClearContinue: _clearHomeContinueGroup,
      onClearRecent: _clearHomeRecentGroup,
      onDismissItem: _dismissHomeActivityItem,
    );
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
        !_dismissedHomeItems.contains('video_tile_$activeOrLastVideo');

    if (song != null && !showMusicWidget && !_dismissedHomeItems.contains('music_current')) {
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
    if (inProgressVideo != null && !showVideoWidget && !_dismissedHomeItems.contains('video_$inProgressVideo')) {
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
    if (_browserHistory.isNotEmpty) {
      for (final entry in _browserHistory) {
        final url = entry['url']?.toString() ?? '';
        final title = entry['title']?.toString() ?? '';
        final id = 'browser_$url';
        if (url.isNotEmpty && !_dismissedHomeItems.contains(id)) {
          final item = HomeActivityItem(
            id: id,
            title: title.isEmpty ? url : title,
            subtitle: 'Continue browsing',
            icon: Icons.language_rounded,
            accent: const Color(0xFF38BDF8),
            onTap: () => _navigateInCurrentTab(url),
            onDismiss: () => _dismissHomeActivityItemById(id),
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
        if (!_dismissedHomeItems.contains(id)) {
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
  /// the page already surfaced under Continue).
  List<HomeActivityItem> _buildHomeRecentItems() {
    final items = <HomeActivityItem>[];
    final seenFilePaths = <String>{};
    for (final file in _homeRecentFiles) {
      final existsAsFile = File(file.path).existsSync();
      final existsAsDir = !existsAsFile && Directory(file.path).existsSync();
      if (!existsAsFile && !existsAsDir) continue;
      final norm = file.path.replaceAll('\\', '/').toLowerCase();
      if (!seenFilePaths.add(norm)) continue;
      final id = 'recent_file_${file.path}';
      if (_dismissedHomeItems.contains(id) || _dismissedHomeItems.contains('file_${file.path}')) continue;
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
    // Skip the URL already surfaced under continue
    final continueUrl = items.any((it) => it.id.startsWith('browser_'))
        ? (_browserHistory.isNotEmpty ? _browserHistory.first['url']?.toString() : null)
        : null;
    final seenSites = <String>{};
    var historyCount = 0;
    for (final entry in _browserHistory) {
      final url = entry['url']?.toString() ?? '';
      if (url.isEmpty || url == continueUrl) continue;

      // Deduplicate by site/host and URL: if a tool has several instances on the same file, page, site etc.
      // only the last instance is recorded and seen on Recent.
      // All previous instances get updated to current instance, while all instances are preserved in Browser History.
      final uri = Uri.tryParse(url);
      final siteKey = (uri != null && uri.host.isNotEmpty) ? uri.host.toLowerCase() : url.toLowerCase();
      if (!seenSites.add(siteKey)) continue;

      final id = 'recent_browser_$url';
      if (_dismissedHomeItems.contains(id) || _dismissedHomeItems.contains('browser_$url')) continue;
      final title = entry['title']?.toString() ?? '';
      final item = HomeActivityItem(
        id: id,
        title: title.isEmpty ? url : title,
        subtitle: 'Browser · ${_homeAgo(entry['time']?.toString())}',
        icon: Icons.public_rounded,
        accent: const Color(0xFF38BDF8),
        onTap: () => _navigateInCurrentTab(url),
        onDismiss: () => _dismissHomeActivityItemById(id),
      );
      items.add(item);
      historyCount++;
      if (historyCount >= 4) break;
    }
    return items;
  }

  void _dismissHomeActivityItemById(String id) {
    setState(() {
      _dismissedHomeItems.add(id);
      if (id.startsWith('browser_') || id.startsWith('recent_browser_')) {
        final url = id.replaceFirst(RegExp(r'^(recent_)?browser_'), '');
        _browserHistory.removeWhere((e) => e['url'] == url);
        HistoryService.deleteByUrl(url);
      } else if (id.startsWith('file_') || id.startsWith('recent_file_')) {
        final path = id.replaceFirst(RegExp(r'^(recent_)?file_'), '');
        _homeRecentFiles.removeWhere((f) => f.path == path);
        FileRecentsService.remove(path);
      } else if (id == 'music_current') {
        _musicService.clearQueue();
      } else if (id.startsWith('video_')) {
        final path = id.replaceFirst('video_', '');
        _videoService.clearResume(path);
      }
    });
    _persistDismissedHomeItems();
  }

  void _dismissHomeActivityItem(HomeActivityItem item) {
    _dismissHomeActivityItemById(item.id.isNotEmpty ? item.id : item.title);
  }

  void _clearHomeContinueGroup() {
    setState(() {
      for (final it in _buildHomeContinueItems()) {
        _dismissedHomeItems.add(it.id);
        if (it.id == 'music_current') {
          _musicService.clearQueue();
        } else if (it.id.startsWith('video_')) {
          _videoService.clearResume(it.id.replaceFirst('video_', ''));
        } else if (it.id.startsWith('browser_')) {
          final url = it.id.replaceFirst('browser_', '');
          _browserHistory.removeWhere((e) => e['url'] == url);
          HistoryService.deleteByUrl(url);
        } else if (it.id.startsWith('file_')) {
          final path = it.id.replaceFirst('file_', '');
          _homeRecentFiles.removeWhere((f) => f.path == path);
          FileRecentsService.remove(path);
        }
      }
    });
    _persistDismissedHomeItems();
  }

  void _clearHomeRecentGroup() {
    setState(() {
      for (final it in _buildHomeRecentItems()) {
        _dismissedHomeItems.add(it.id);
      }
      for (final f in _homeRecentFiles) {
        FileRecentsService.remove(f.path);
      }
      _homeRecentFiles.clear();
      _browserHistory.clear();
      HistoryService.clearAll();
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
            onOpenTool: (view) {
              Navigator.of(context).pop();
              _switchToView(view);
            },
            onOpenFile: (path) {
              Navigator.of(context).pop();
              _openFileExplorerAt(path, fromHome: true);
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
                    const Text(
                      'Private Browsing',
                      style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w600),
                    ),
                    const Spacer(),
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
                      tooltip: 'New private tab',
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
                          'Now you can browse privately. Other people who use this device won\'t see your activity. Downloads and bookmarks will still be saved on your device.',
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
            return AlertDialog(
              backgroundColor: kSurfaceElevated,
              title: Text('Edit Shortcuts', style: TextStyle(color: Colors.white)),
              content: SizedBox(
                width: double.maxFinite,
                child: list.isEmpty
                    ? Text('No shortcuts. Tap + to add one.', style: TextStyle(color: kTextSecondary))
                    : ListView.builder(
                        shrinkWrap: true,
                        itemCount: list.length,
                        itemBuilder: (_, i) {
                          final item = list[i];
                          return ListTile(
                            dense: true,
                            title: Text(item.$1, style: TextStyle(color: Colors.white, fontSize: 14)),
                            subtitle: Text(item.$2, style: TextStyle(color: kTextSecondary, fontSize: 12)),
                            trailing: IconButton(
                              icon: Icon(Icons.delete_outline, color: Color(0xFFEF4444), size: 18),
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
                  icon: Icon(Icons.add, color: kAccentTeal, size: 18),
                  label: Text('Add', style: TextStyle(color: kAccentTeal)),
                  onPressed: () => _showAddShortcutDialog(ctx, list, setDialogState),
                ),
                TextButton(
                  onPressed: () {
                    result = list;
                    Navigator.of(ctx).pop();
                  },
                  child: Text('Save', style: TextStyle(color: kAccentTeal)),
                ),
                TextButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  child: Text('Cancel', style: TextStyle(color: kTextSecondary)),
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
      builder: (ctx) => AlertDialog(
        backgroundColor: kSurfaceElevated,
        title: Text('Add Shortcut', style: TextStyle(color: Colors.white)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: nameCtrl,
              style: TextStyle(color: Colors.white),
              decoration: InputDecoration(
                labelText: 'Name',
                labelStyle: TextStyle(color: kTextSecondary),
                enabledBorder: UnderlineInputBorder(borderSide: BorderSide(color: kSurfaceBorder)),
                focusedBorder: UnderlineInputBorder(borderSide: BorderSide(color: kAccentTeal)),
              ),
            ),
            SizedBox(height: 16),
            TextField(
              controller: urlCtrl,
              style: TextStyle(color: Colors.white),
              decoration: InputDecoration(
                labelText: 'URL',
                labelStyle: TextStyle(color: kTextSecondary),
                enabledBorder: UnderlineInputBorder(borderSide: BorderSide(color: kSurfaceBorder)),
                focusedBorder: UnderlineInputBorder(borderSide: BorderSide(color: kAccentTeal)),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text('Cancel', style: TextStyle(color: kTextSecondary)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: kAccentTeal),
            onPressed: () {
              if (nameCtrl.text.isNotEmpty && urlCtrl.text.isNotEmpty) {
                Navigator.of(ctx).pop(true);
              }
            },
            child: Text('Add', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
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
          return AlertDialog(
            backgroundColor: kSurfaceElevated,
            title: Text('Browser Settings', style: TextStyle(color: Colors.white, fontSize: 18)),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('General', style: TextStyle(color: kAccentTeal, fontSize: 13, fontWeight: FontWeight.w600)),
                  SizedBox(height: 4),
                  ListTile(
                    dense: true,
                    leading: Icon(Icons.lock, color: Theme.of(context).colorScheme.onSurface.withOpacity(0.6), size: 20),
                    title: Text('Passwords', style: TextStyle(color: Theme.of(context).colorScheme.onSurface, fontSize: 14)),
                    trailing: Icon(Icons.chevron_right, color: Theme.of(context).colorScheme.onSurface.withOpacity(0.6), size: 20),
                    onTap: () { Navigator.of(ctx2).pop(); _showPasswordSettings(); },
                  ),
                  ListTile(
                    dense: true,
                    leading: Icon(Icons.folder, color: Theme.of(context).colorScheme.onSurface.withOpacity(0.6), size: 20),
                    title: Text('Download Location', style: TextStyle(color: Theme.of(context).colorScheme.onSurface, fontSize: 14)),
                    subtitle: Text(_downloadLocation.isNotEmpty ? _downloadLocation.split('\\').last.split('/').last : (Platform.isAndroid ? 'Download' : (kIsWeb ? 'Downloads' : PlatformPaths.defaultDownloadsHint())), style: TextStyle(color: Theme.of(context).colorScheme.onSurface.withOpacity(0.6), fontSize: 11)),
                    trailing: Icon(Icons.chevron_right, color: Theme.of(context).colorScheme.onSurface.withOpacity(0.6), size: 20),
                    onTap: () async {
                      Navigator.of(ctx2).pop();
                      final dir = await FilePicker.platform.getDirectoryPath(dialogTitle: 'Choose download folder');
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
                    leading: Icon(Icons.file_upload, color: Theme.of(context).colorScheme.onSurface.withOpacity(0.6), size: 20),
                    title: Text('Import Data', style: TextStyle(color: Theme.of(context).colorScheme.onSurface, fontSize: 14)),
                    trailing: Icon(Icons.chevron_right, color: Theme.of(context).colorScheme.onSurface.withOpacity(0.6), size: 20),
                    onTap: () { Navigator.of(ctx2).pop(); _showImportDialog(); },
                  ),
                  SizedBox(height: 12),
                  Text('Content Blocking', style: TextStyle(color: kAccentTeal, fontSize: 13, fontWeight: FontWeight.w600)),
                  SizedBox(height: 4),
                  _buildToggleTile(setDlgState, cb, 'Ad Blocking', cb.blockAds, (v) { cb.blockAds = v; setDlgState(() {}); }),
                  _buildToggleTile(setDlgState, cb, 'Tracker Blocking', cb.blockTrackers, (v) { cb.blockTrackers = v; setDlgState(() {}); }),
                  _buildToggleTile(setDlgState, cb, 'Popup / Pop-under Blocking', cb.blockPopups, (v) { cb.blockPopups = v; setDlgState(() {}); }),
                  _buildToggleTile(setDlgState, cb, 'Malware / Crypto-miner Blocking', cb.blockMalware, (v) { cb.blockMalware = v; setDlgState(() {}); }),
                  _buildToggleTile(setDlgState, cb, 'Annoyances (cookies, overlays)', cb.blockAnnoyances, (v) { cb.blockAnnoyances = v; setDlgState(() {}); }),
                  _buildToggleTile(setDlgState, cb, 'Block Notification Spam', cb.blockNotifications, (v) { cb.blockNotifications = v; setDlgState(() {}); }),
                  _buildToggleTile(setDlgState, cb, 'Tabnabbing Protection', cb.blockTabnabbing, (v) { cb.blockTabnabbing = v; setDlgState(() {}); }),
                  _buildToggleTile(setDlgState, cb, 'Clickjacking Protection', cb.blockClickjacking, (v) { cb.blockClickjacking = v; setDlgState(() {}); }),
                  _buildToggleTile(setDlgState, cb, 'History Hijack Protection', cb.blockHistoryHijack, (v) { cb.blockHistoryHijack = v; setDlgState(() {}); }),
                  _buildToggleTile(setDlgState, cb, 'Sticky Video Blocker', cb.blockStickyVideos, (v) { cb.blockStickyVideos = v; setDlgState(() {}); }),
                  _buildToggleTile(setDlgState, cb, 'Drive-by Download Protection', cb.blockDriveByDownloads, (v) { cb.blockDriveByDownloads = v; setDlgState(() {}); }),
                  _buildToggleTile(setDlgState, cb, 'CLS Prevention', cb.preventCls, (v) { cb.preventCls = v; setDlgState(() {}); }),
                  _buildToggleTile(setDlgState, cb, 'Typosquatting Protection', cb.protectTyposquatting, (v) { cb.protectTyposquatting = v; setDlgState(() {}); }),
                  SizedBox(height: 8),
                  Text('Changes take effect on next page load', style: TextStyle(color: Theme.of(context).colorScheme.onSurface.withOpacity(0.6), fontSize: 11)),
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.of(ctx2).pop(), child: Text('Done', style: TextStyle(color: kAccentTeal))),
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
          title: path.split(Platform.pathSeparator).last.split('.').first,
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

  void _openFile(String filePath, {bool fromHome = false}) {
    final ext = DocumentFormatRegistry.normalizeExtension(filePath);

    // Record the open so it surfaces in the Documents ecosystem's recent
    // activity (best-effort, non-throwing).
    _documentService.recordRecentOpen(filePath);
    unawaited(_loadHomeRecentFiles());

    final goBack = () {
      if (mounted && Navigator.of(context).canPop()) {
        Navigator.of(context).pop();
      }
    };

    final seedParent = fromHome && !_appRouteObserver.hasPushedRoutes;
    final title = filePath.split('\\').last.split('/').last;

    if (['mp4', 'mkv', 'webm', 'avi', 'mov', 'flv', 'wmv', '3gp'].contains(ext)) {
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
      _playAudioFileFromIntent(filePath, fromHome: fromHome);
      return;
    }
    if (['jpg', 'jpeg', 'png', 'gif', 'webp', 'bmp'].contains(ext)) {
      if (seedParent) {
        _pendingMediaCategory = MediaCategory.photos;
        _seedParentToolUnderViewer('media');
      }
      Navigator.of(context).push(_fastToolRoute(_buildImageViewer(filePath, goBack)));
      return;
    }
    if (['zip', 'rar', 'tar', 'gz', 'tgz', 'bz2', 'xz', '7z'].contains(ext)) {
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

  Widget _buildImageViewer(String filePath, VoidCallback onBack) {
    final name = filePath.split('\\').last.split('/').last;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        title: Text(name, style: TextStyle(fontSize: 14)),
        backgroundColor: Colors.black87,
        leading: IconButton(icon: Icon(Icons.arrow_back, color: Colors.white), onPressed: onBack),
      ),
      body: InteractiveViewer(
        minScale: 0.5,
        maxScale: 5.0,
        child: Center(
          child: Image.file(File(filePath), fit: BoxFit.contain),
        ),
      ),
    );
  }

  void _onUrlChanged() {
    if (_ignoreUrlChanges) return;
    final text = _urlController.text.trim();
    if (text.isEmpty) {
      setState(() { _suggestions = []; _searchSuggestions = []; });
      return;
    }
    final results = SuggestionEngine.rank(
      query: text,
      history: _browserHistory,
      shortcuts: _shortcuts,
      searchSuggestions: _searchSuggestions,
      isIncognito: _isIncognitoActive,
    );
    setState(() => _suggestions = results);
    _fetchSearchSuggestions(text);
  }

  void _fetchSearchSuggestions(String query) {
    _suggestDebounce?.cancel();
    if (query.length < 2) { setState(() { _searchSuggestions = []; _suggestions = []; }); return; }
    _suggestDebounce = Timer(const Duration(milliseconds: 200), () async {
      try {
        final uri = Uri.parse('https://suggestqueries.google.com/complete/search?client=firefox&q=${Uri.encodeComponent(query)}');
        final http = HttpClient();
        http.connectionTimeout = const Duration(seconds: 3);
        final req = await http.getUrl(uri);
        req.headers.set('User-Agent', 'Mozilla/5.0');
        final res = await req.close();
        if (res.statusCode != 200) { http.close(); return; }
        final body = await res.transform(utf8.decoder).join();
        http.close();
        final decoded = jsonDecode(body) as List;
        if (decoded.length < 2 || decoded[1] is! List) return;
        final suggestions = (decoded[1] as List).map((e) => e.toString()).where((s) => s.isNotEmpty).take(6).toList();
        if (mounted) {
          setState(() => _searchSuggestions = suggestions);
          final text = _urlController.text.trim();
          if (text.isNotEmpty) {
            final ranked = SuggestionEngine.rank(
              query: text,
              history: _browserHistory,
              shortcuts: _shortcuts,
              searchSuggestions: suggestions,
              isIncognito: _isIncognitoActive,
            );
            setState(() => _suggestions = ranked);
          }
        }
      } catch (_) {}
    });
  }

  // ─── Browsing View ─────────────────────────────────────────────────────────

  Widget _buildTypeView() {
    if (_suggestions.isEmpty) return SizedBox.shrink();
    final inc = _isIncognitoActive;
    final bgColor = inc ? kIncognitoBg : Theme.of(context).colorScheme.surface;
    final textColor = inc ? Colors.white : Theme.of(context).colorScheme.onSurface;
    final subColor = inc ? Colors.white54 : Theme.of(context).colorScheme.onSurface.withOpacity(0.5);
    final dividerColor = inc ? Colors.white12 : Theme.of(context).colorScheme.onSurface.withOpacity(0.15);

    final historySuggestions = _suggestions.where((s) => s.source == SuggestionSource.history).toList();
    final bookmarkSuggestions = _suggestions.where((s) => s.source == SuggestionSource.bookmark).toList();
    final searchSuggestions = _suggestions.where((s) => s.source == SuggestionSource.search).toList();
    final tabSuggestions = _suggestions.where((s) => s.source == SuggestionSource.openTab).toList();

    return Container(
      color: bgColor,
      child: ListView(
        padding: EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        children: [
          if (searchSuggestions.isNotEmpty) ...[
            _sectionHeader('Search', textColor, subColor),
            ...searchSuggestions.map((s) => _suggestionTile(s, textColor, subColor)),
          ],
          if (historySuggestions.isNotEmpty) ...[
            if (searchSuggestions.isNotEmpty) Divider(color: dividerColor, height: 1),
            _sectionHeader('History', textColor, subColor),
            ...historySuggestions.map((s) => _suggestionTile(s, textColor, subColor)),
          ],
          if (bookmarkSuggestions.isNotEmpty) ...[
            if (searchSuggestions.isNotEmpty || historySuggestions.isNotEmpty) Divider(color: dividerColor, height: 1),
            _sectionHeader('Shortcuts', textColor, subColor),
            ...bookmarkSuggestions.map((s) => _suggestionTile(s, textColor, subColor)),
          ],
          if (tabSuggestions.isNotEmpty) ...[
            if (searchSuggestions.isNotEmpty || historySuggestions.isNotEmpty || bookmarkSuggestions.isNotEmpty) Divider(color: dividerColor, height: 1),
            _sectionHeader('Open Tabs', textColor, subColor),
            ...tabSuggestions.map((s) => _suggestionTile(s, textColor, subColor)),
          ],
        ],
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
        : item.source == SuggestionSource.bookmark
            ? Icons.bookmark
            : item.source == SuggestionSource.openTab
                ? Icons.tab
                : Icons.history;
    final iconColor = item.source == SuggestionSource.bookmark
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
                    if (item.source != SuggestionSource.search)
                      Text(
                        item.domain,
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

  static final _blockedRedirectDomains = [
    'popads.net','popcash.net','exoclick.com','propellerads.com','adsterra.com',
    'hilltopads.com','clickadu.com','trafficjunky.com','juicyads.com','trafficfactory.com',
    'galaksion.com','monuanceli.com','surmounttemperbooklet.com','lievestcrasser.com',
    'responservbzh.icu','aclib.js','acscdn.com','d33f51dyacx7bd.cloudfront.net',
    'dpjf9a2rbjbvp.cloudfront.net','1xbet','bet9ja','betway','bet365',
    'casino.com',
    'isatissalaam.cyou','isatissalaam','.cyou','alwingulla.com','monetag.com',
    'onclickmega.com','popunder','clickunder','adnxs.com','criteo.com','pubmatic.com',
    'outbrain.com','taboola.com','revcontent.com','mgid.com','spotx.tv',
    'smartadserver.com','rubiconproject.com','indexww.com','openx.net',
    'casalemedia.com','bidswitch.net','sharethrough.com','teads.tv',
    'connatix.com','moatads.com','doubleverify.com','iasds01.com',
  ];

  static final _blockedRedirectKeywords = [
    'casino','betting','gambling','slots','poker','blackjack',
    'popunder','clickunder','popads','popcash',
    'malware','phishing','keylogger','ransomware',
    'apkpure','apk-dl','download-app','install-app',
    'isatissalaam','alwingulla','monetag',
  ];

  static bool _isBlockedRedirect(String url) {
    if (url.isEmpty || url == 'about:blank') return false;
    final lower = url.toLowerCase();
    for (final d in _blockedRedirectDomains) {
      if (lower.contains(d)) return true;
    }
    for (final k in _blockedRedirectKeywords) {
      if (lower.contains(k)) return true;
    }
    final uri = Uri.tryParse(lower);
    final host = uri?.host ?? lower;
    if (host.endsWith('.cyou') || host.contains('.cyou/')) return true;
    const spamTlds = ['.cyou', '.hair', '.beauty', '.skin', '.rest', '.quest', '.monster', '.buzz', '.click'];
    for (final tld in spamTlds) {
      if (host.endsWith(tld) && !_trustedHosts.any((th) => host.endsWith(th))) {
        return true;
      }
    }
    return false;
  }

  static const _trustedHosts = <String>{
    'google.com', 'gstatic.com', 'googleapis.com', 'googleusercontent.com',
    'googlevideo.com', 'youtube.com', 'youtu.be', 'ytimg.com', 'ggpht.com',
    'bing.com', 'live.com', 'microsoft.com', 'microsoftonline.com',
    'office.com', 'msn.com', 'duckduckgo.com', 'yahoo.com', 'yandex.com',
    'openai.com', 'chatgpt.com', 'anthropic.com', 'claude.ai',
    'perplexity.ai', 'gemini.google.com', 'labs.google', 'copilot.microsoft.com',
    'facebook.com', 'fbcdn.net', 'instagram.com', 'cdninstagram.com',
    'twitter.com', 'x.com', 'twimg.com', 'linkedin.com', 'licdn.com',
    'reddit.com', 'redd.it', 'redditstatic.com',
    'amazon.com', 'media-amazon.com', 'apple.com', 'icloud.com',
    'github.com', 'githubusercontent.com', 'github.io',
    'stackoverflow.com', 'cloudflare.com', 'wikipedia.org', 'wikimedia.org',
    'netflix.com', 'spotify.com', 'discord.com', 'telegram.org',
  };

  /// True for search engines, AI tools and major platforms that must always be
  /// allowed to load (and must never get the injected ad-blocker script).
  static bool _isTrustedSite(String url) {
    try {
      final host = Uri.parse(url).host.toLowerCase();
      if (host.isEmpty) return false;
      var h = host;
      while (h.isNotEmpty) {
        if (_trustedHosts.contains(h)) return true;
        final dot = h.indexOf('.');
        if (dot < 0) break;
        h = h.substring(dot + 1);
      }
    } catch (_) {}
    return false;
  }

  String _antiTapjackScript() => '''
(function(){
  try {
    var loc = window.location.href.toLowerCase();
    var whitelist = ['consent.google','accounts.google','play.google','myaccount.google',
      'facebook.com/login','github.com','apple.com/signin','google.com'];
    for (var i = 0; i < whitelist.length; i++) {
      if (loc.indexOf(whitelist[i]) >= 0) return;
    }
  } catch(e) {}

  // 1. Block location.replace / location.assign redirects to known bad domains only
  try {
    var _blockedKw = [
      'casino','betting','gambling','slots','poker',
      'popunder','clickunder','popads','malware','phishing','adsterra',
      'popcash','monetag','propellerads','exoclick','adcash','onclickmega','trafficjunky',
      'adxcore','adnxs','zeroredirect','smartadserver','doubleclick',
      'isatissalaam','.cyou','alwingulla'
    ];
    function _isBadRedirect(url) {
      if (!url || typeof url !== 'string') return false;
      var l = url.toLowerCase();
      for (var k = 0; k < _blockedKw.length; k++) {
        if (l.indexOf(_blockedKw[k]) >= 0) return true;
      }
      return false;
    }
    var origReplace = window.location.replace.bind(window.location);
    var origAssign = window.location.assign.bind(window.location);
    window.location.replace = function(url) {
      if (_isBadRedirect(url)) return;
      origReplace(url);
    };
    window.location.assign = function(url) {
      if (_isBadRedirect(url)) return;
      origAssign(url);
    };

    // 2. Protect window.open from automated ad popups
    var origOpen = window.open.bind(window);
    window.open = function(url, target, features) {
      if (_isBadRedirect(url)) return null;
      if (url && (url.indexOf('.cyou') >= 0 || url.indexOf('isatissalaam') >= 0)) return null;
      if (loc.indexOf('o2tvseries') >= 0 && url && url.indexOf('o2tvseries') < 0) return null;
      var evt = window.event;
      if (!evt || evt.isTrusted === false) {
        if (!url || url === 'about:blank' || _isBadRedirect(url)) return null;
      }
      return origOpen(url, target, features);
    };

    // 3. Block clickjacking rogue links targeting spam or ad networks
    document.addEventListener('click', function(e) {
      var t = e.target;
      while (t && t.tagName !== 'A') {
        t = t.parentElement;
      }
      if (t && t.tagName === 'A') {
        var h = t.getAttribute('href') || '';
        if (_isBadRedirect(h) || h.indexOf('.cyou') >= 0 || h.indexOf('isatissalaam') >= 0) {
          e.preventDefault();
          e.stopPropagation();
          return false;
        }
      }
    }, true);

    // 4. Neutralize transparent full-screen clickjacking overlays without
    // triggering layout reflows while video playback is active.
    function removeClickjackOverlays() {
      try {
        var vids = document.getElementsByTagName('video');
        for (var v = 0; v < vids.length; v++) {
          if (!vids[v].paused && !vids[v].ended) return;
        }
        var root = document.body;
        if (!root) return;
        var w = window.innerWidth || document.documentElement.clientWidth;
        var h = window.innerHeight || document.documentElement.clientHeight;
        var children = root.children;
        for (var i = 0; i < children.length; i++) {
          var el = children[i];
          var tag = el.tagName;
          if (tag !== 'DIV' && tag !== 'IFRAME' && tag !== 'A') continue;
          var style = window.getComputedStyle(el);
          if (style.position === 'fixed' || style.position === 'absolute') {
            var z = parseInt(style.zIndex, 10);
            if (z > 999) {
              var rect = el.getBoundingClientRect();
              if (rect.width >= w * 0.8 && rect.height >= h * 0.8) {
                var op = parseFloat(style.opacity);
                var bg = style.backgroundColor;
                if (op < 0.15 || bg === 'transparent' || bg === 'rgba(0, 0, 0, 0)') {
                  el.style.setProperty('display', 'none', 'important');
                }
              }
            }
          }
        }
      } catch(e) {}
    }

    if (document.readyState === 'loading') {
      document.addEventListener('DOMContentLoaded', removeClickjackOverlays);
    } else {
      setTimeout(removeClickjackOverlays, 600);
    }
    if (window._makawTapjackTimer) clearInterval(window._makawTapjackTimer);
    window._makawTapjackTimer = setInterval(removeClickjackOverlays, 6000);
  } catch(e) {}
})();
''';

  Widget _buildTabWebView(BrowserTab tab) {
    final isDesktop = !kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS || Responsive.isDesktop(context));
    final settings = InAppWebViewSettings(
      userAgent: isDesktop ? _desktopUA : _stealthUA,
      javaScriptEnabled: true,
      javaScriptCanOpenWindowsAutomatically: false,
      supportMultipleWindows: true,
      transparentBackground: false,
      mediaPlaybackRequiresUserGesture: false,
      allowsInlineMediaPlayback: true,
      allowsPictureInPictureMediaPlayback: true,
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
    );

    if (_supportsPullToRefresh) {
      _pullToRefreshController ??= PullToRefreshController(
        settings: PullToRefreshSettings(
          color: kAccentTeal,
          enabled: true,
          backgroundColor: Theme.of(context).colorScheme.surface,
        ),
        onRefresh: () {
          _activeWebview?.reload();
        },
      );
    }

    final initialUrl = tab.url.isNotEmpty ? tab.url : 'about:blank';

    return InAppWebView(
      key: tab.webViewKey,
      initialSettings: settings,
      initialUrlRequest: URLRequest(url: WebUri(initialUrl)),
      initialUserScripts: UnmodifiableListView([
        UserScript(source: _checkedScript('anti-tapjack', _antiTapjackScript()), injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START),
      ]),
      pullToRefreshController: _supportsPullToRefresh ? _pullToRefreshController : null,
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
        }
      },
      onCreateWindow: (ctrl, request) async {
        final targetUrl = request.request.url?.toString() ?? '';
        if (targetUrl.isEmpty || targetUrl == 'about:blank') {
          debugPrint('MAKAW-POPUP swallow blank');
          return true;
        }
        if (!targetUrl.startsWith('http://') && !targetUrl.startsWith('https://')) {
          try {
            final uri = Uri.parse(targetUrl);
            if (await canLaunchUrl(uri)) {
              await launchUrl(uri, mode: LaunchMode.externalApplication);
            }
          } catch (_) {}
          debugPrint('MAKAW-POPUP handled scheme $targetUrl');
          return true;
        }
        if (_isBlockedRedirect(targetUrl) ||
            _contentBlocker.shouldBlockUrl(targetUrl) ||
            _adBlocker.isBlocked(targetUrl)) {
          debugPrint('MAKAW-POPUP blocked $targetUrl');
          return true;
        }

        // If current site is a movie/streaming/download site (e.g. o2tvseries),
        // block any cross-origin popup window!
        try {
          final curUri = await ctrl.getUrl();
          final curHost = curUri?.host.toLowerCase() ?? '';
          final targetUri = Uri.parse(targetUrl);
          final targetHost = targetUri.host.toLowerCase();
          if (curHost.contains('o2tvseries') ||
              curHost.contains('fzmovies') ||
              curHost.contains('netnaija') ||
              curHost.contains('series') ||
              curHost.contains('tvshows')) {
            final curBase = curHost.replaceAll(RegExp(r'^www\.'), '');
            final targetBase = targetHost.replaceAll(RegExp(r'^www\.'), '');
            if (curBase != targetBase && !targetBase.endsWith(curBase)) {
              debugPrint('MAKAW-POPUP blocked streaming ad popup from $curHost to $targetUrl');
              return true;
            }
          }
        } catch (_) {}

        // Same-origin navigation: keep in the current tab!
        try {
          final curUri = await ctrl.getUrl();
          final targetUri = Uri.parse(targetUrl);
          if (curUri != null && curUri.host.isNotEmpty && targetUri.host.isNotEmpty) {
            final curBase = curUri.host.replaceAll(RegExp(r'^www\.'), '').toLowerCase();
            final targetBase = targetUri.host.replaceAll(RegExp(r'^www\.'), '').toLowerCase();
            if (curBase == targetBase || curBase.endsWith(targetBase) || targetBase.endsWith(curBase)) {
              debugPrint('MAKAW-POPUP same-site loadInPlace $targetUrl');
              ctrl.loadUrl(urlRequest: request.request);
              return true;
            }
          }
        } catch (_) {}

        debugPrint('MAKAW-POPUP open-new-tab $targetUrl incognito=${tab.incognito}');
        _navigateOrOpenNewTab(targetUrl, incognito: tab.incognito);
        return true;
      },
      onWebViewCreated: (ctrl) {
        _tabControllers[tab.id] = ctrl;
        debugPrint('MAKAW-WV CREATED tab=${tab.id} active=$_activeBrowserTabId pending=$_pendingNavigationUrl url=${tab.url}');

        if (_pendingNavigationUrl != null && tab.id == _activeBrowserTabId) {
          final pending = _pendingNavigationUrl!;
          _pendingNavigationUrl = null;
WidgetsBinding.instance.addPostFrameCallback((_) {
            debugPrint('MAKAW-WV LOAD pending=$pending');
            ctrl.loadUrl(urlRequest: URLRequest(url: WebUri(pending))).catchError((e) {
              debugPrint('MAKAW-WV pending FAIL url=$pending err=$e');
            });
          });
        }

        ctrl.addJavaScriptHandler(handlerName: 'PasswordSaveChannel', callback: (args) {
          try {
            final data = args.isNotEmpty ? jsonDecode(args[0] as String) as Map : {};
            _pendingPasswordUrl = data['url'] ?? '';
            _pendingPasswordUsername = data['username'] ?? '';
            _pendingPasswordPassword = data['password'] ?? '';
            if (_pendingPasswordUrl.isNotEmpty && _pendingPasswordPassword.isNotEmpty) {
              _showSavePasswordDialog();
            }
          } catch (_) {}
        });

        ctrl.addJavaScriptHandler(handlerName: 'PasswordAutofillChannel', callback: (args) {
          try {
            final data = args.isNotEmpty ? jsonDecode(args[0] as String) as Map : {};
            final url = data['url'] as String? ?? '';
            final domain = data['domain'] as String? ?? '';
            if (domain.isNotEmpty) {
              _autofillPassword(ctrl, url, domain);
            }
          } catch (_) {}
        });

        ctrl.addJavaScriptHandler(handlerName: 'MakawMediaSnifferChannel', callback: (args) {
          try {
            final data = args.isNotEmpty && args[0] is List ? List<Map<String, dynamic>>.from(args[0]) : [];
            final list = _pendingMedia;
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
            if (result != null && result.files.isNotEmpty) {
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
              final list = _pendingMedia;
              final exists = list.any((m) => m.url == url);
              if (!exists) {
                list.add(MediaItem(url: url, type: type, title: filename));
                setState(() {});
              }
            }
          } catch (_) {}
        });
        ctrl.addJavaScriptHandler(handlerName: 'popupBlocked', callback: (args) {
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
        ctrl.addJavaScriptHandler(handlerName: 'popUnderDetected', callback: (args) {
          _showToast('Pop-under attempt detected and blocked');
        });
        ctrl.addJavaScriptHandler(handlerName: 'typosquatWarning', callback: (args) {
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
      onLongPressHitTestResult: (ctrl, hitTestResult) {
        handleWebLongPress(context, hitTestResult);
      },
      shouldOverrideUrlLoading: (ctrl, navAction) async {
        final url = navAction.request.url.toString();
        // 1. Handle non-http protocols (mailto:, tel:, sms:, whatsapp:, market:, intent://, etc.)
        if (!url.startsWith('http://') && !url.startsWith('https://') && !url.startsWith('about:')) {
          try {
            final uri = Uri.parse(url);
            if (await canLaunchUrl(uri)) {
              await launchUrl(uri, mode: LaunchMode.externalApplication);
            } else if (url.startsWith('intent://')) {
              final fallbackMatch = RegExp(r'browser_fallback_url=([^;]+)').firstMatch(url);
              if (fallbackMatch != null) {
                final fallback = Uri.decodeComponent(fallbackMatch.group(1)!);
                ctrl.loadUrl(urlRequest: URLRequest(url: WebUri(fallback)));
              }
            }
          } catch (_) {}
          return NavigationActionPolicy.CANCEL;
        }
        // Trusted search engines, AI tools and major platforms are always allowed.
        if (_isTrustedSite(url)) {
          return NavigationActionPolicy.ALLOW;
        }
        // Same-origin navigation: always allow!
        try {
          final curUri = await ctrl.getUrl();
          final targetUri = Uri.parse(url);
          if (curUri != null && curUri.host.isNotEmpty && targetUri.host.isNotEmpty) {
            final curBase = curUri.host.replaceAll(RegExp(r'^www\.'), '').toLowerCase();
            final targetBase = targetUri.host.replaceAll(RegExp(r'^www\.'), '').toLowerCase();
            if (curBase == targetBase || curBase.endsWith(targetBase) || targetBase.endsWith(curBase)) {
              return NavigationActionPolicy.ALLOW;
            }
          }
        } catch (_) {}
        // 2. Block known ad/tracker/malware domains
        if (_contentBlocker.shouldBlockUrl(url)) {
          return NavigationActionPolicy.CANCEL;
        }
        // 3. Block via dynamic blacklist (EasyList + AdGuard + hardcoded)
        if (_adBlocker.isBlocked(url)) {
          return NavigationActionPolicy.CANCEL;
        }
        // 4. Block redirect to ad/porn/betting domains
        if (_isBlockedRedirect(url)) {
          return NavigationActionPolicy.CANCEL;
        }
        // 5. Block ad redirect patterns (but allow legitimate tracking params like gclid/fbclid)
        final lowerUrl = url.toLowerCase();
        if (lowerUrl.contains('adurl=') || lowerUrl.contains('clickid=')) {
          return NavigationActionPolicy.CANCEL;
        }
        // 6. Block suspicious redirect params (but allow common OAuth and site flows)
        final _authWhitelist = ['accounts.google.com','facebook.com','github.com','apple.com','login.microsoftonline.com','auth0.com','okta.com','login.salesforce.com'];
        bool isWhitelisted = false;
        for (final w in _authWhitelist) {
          if (lowerUrl.contains(w)) { isWhitelisted = true; break; }
        }
        if (!isWhitelisted) {
          final redirectParams = ['?url=', '&url=', '?redirect=', '&redirect=', '?go=', '&go=', '?dest=', '&dest='];
          for (final p in redirectParams) {
            if (lowerUrl.contains(p)) {
              final idx = lowerUrl.indexOf(p);
              final afterParam = lowerUrl.substring(idx + p.length);
              if (_isBlockedRedirect(afterParam)) {
                return NavigationActionPolicy.CANCEL;
              }
            }
          }
        }
        return NavigationActionPolicy.ALLOW;
      },
      onLoadStart: (ctrl, url) async {
        final urlStr = url.toString();
        final tabId = tab.id;
        if (_isBlockedRedirect(urlStr) || _adBlocker.isBlocked(urlStr)) {
          debugPrint('MAKAW-LOADSTART intercepted spam redirect: $urlStr');
          await ctrl.stopLoading();
          if (await ctrl.canGoBack()) {
            await ctrl.goBack();
          }
          return;
        }
        debugPrint('MAKAW-LOADSTART tab=$tabId active=$_activeBrowserTabId url=$urlStr');
        _tabProgress[tabId] = 0;
        _tabErrorUrls.remove(tabId);
        _tabErrorMessages.remove(tabId);
        if (tabId == _activeBrowserTabId) {
          _pendingMedia.clear();
          _lastScrollY = 0;
          _browserDockVisible = true;
          if (urlStr == 'about:blank') return;
          _onBrowserNavigation(urlStr);
        }
        setState(() {});
      },
      onLoadStop: (ctrl, url) async {
        final urlStr = url.toString();
        final tabId = tab.id;
        _tabProgress[tabId] = 100;
        if (urlStr == 'about:blank') return;
        if (_pendingScrollRestore > 0 && tabId == _activeBrowserTabId) {
          final targetY = _pendingScrollRestore;
          _pendingScrollRestore = 0;
          Future.delayed(const Duration(milliseconds: 400), () {
            if (!mounted) return;
            ctrl.evaluateJavascript(
              source: 'window.scrollTo(0, ${targetY.toStringAsFixed(0)});',
            ).catchError((_) {});
            debugPrint('MAKAW-SESSION restored scroll y=$targetY');
          });
        }
        if (tabId == _activeBrowserTabId) {
          _pullToRefreshController?.endRefreshing();
          setState(() {
            _searchSuggestions = [];
            _suggestions = [];
          });
        } else {
          setState(() {});
        }
        if (!tab.incognito) {
          try {
            final title = await ctrl.getTitle();
            final pageTitle = (title == null || title.isEmpty || title == 'about:blank')
                ? urlStr
                : title;
            // History is written on load STOP (not start) so redirect hops and
            // tracking variants don't pollute it with duplicate rows.
            _addHistoryEntry(urlStr, pageTitle);
          } catch (_) {
            _addHistoryEntry(urlStr, urlStr);
          }
        }
        final cbScript = _contentBlocker.fullUserScript;
        final urlLower = urlStr.toLowerCase();
        final skipBlocker = _isTrustedSite(urlStr) ||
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
        _injectPasswordScripts(ctrl, url.toString());
        _injectFilePickerScript(ctrl);
        if (!skipBlocker) {
          _injectMediaSnifferScript(ctrl);
          _injectDownloadInterceptorScript(ctrl);
        }
        _injectMediaSessionBridge(ctrl);
      },
      onDownloadStartRequest: (ctrl, downloadStartRequest) async {
        final fileUrl = downloadStartRequest.url.toString();
        String filename = downloadStartRequest.suggestedFilename ?? '';
        if (filename.isEmpty) {
          final uriPath = downloadStartRequest.url.uriValue.path;
          filename = uriPath.split('/').lastWhere((s) => s.isNotEmpty, orElse: () => 'download');
        }
        await _handleDownloadRequest(fileUrl, filename: filename);
      },
      onProgressChanged: (ctrl, progress) {
        final prev = _tabProgress[tab.id];
        if (prev == progress) return;
        _tabProgress[tab.id] = progress;
        if (tab.id == _activeBrowserTabId && (progress < 100 || prev != 100)) {
          setState(() {});
        }
      },
      onReceivedError: (ctrl, request, error) {
        if (request.isForMainFrame ?? false) {
          debugPrint('MAKAW-WVERROR ${error.type} ${error.description} ${request.url}');
        }
        if ((request.isForMainFrame ?? false) && tab.id == _activeBrowserTabId) {
          _tabErrorUrls[tab.id] = request.url.toString();
          _tabErrorMessages[tab.id] = error.description;
          _tabProgress[tab.id] = 100;
          _showToast('${error.description} (${error.type})');
          setState(() {});
        }
      },
      onReceivedServerTrustAuthRequest: (ctrl, challenge) async {
        return ServerTrustAuthResponse(action: ServerTrustAuthResponseAction.PROCEED);
      },
      onPermissionRequest: (ctrl, request) async {
        for (final resource in request.resources) {
          if (resource == PermissionResourceType.MICROPHONE) {
            await Permission.microphone.request();
          } else if (resource == PermissionResourceType.CAMERA) {
            await Permission.camera.request();
          }
        }
        return PermissionResponse(action: PermissionResponseAction.GRANT);
      },
      onEnterFullscreen: (ctrl) {
        setState(() => _isFullscreen = true);
      },
      onExitFullscreen: (ctrl) {
        setState(() => _isFullscreen = false);
      },
      onScrollChanged: (ctrl, x, y) {
        if (tab.id != _activeBrowserTabId) return;
        final dy = y.toDouble();
        final delta = dy - _lastScrollY;
        _lastScrollY = dy;
        final shouldShow = delta <= 0;
        if (shouldShow != _browserDockVisible) {
          setState(() => _browserDockVisible = shouldShow);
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

  void _injectPasswordScripts(InAppWebViewController c, String url) {
    final escapedUrl = url.replaceAll("'", "\\'");
    c.evaluateJavascript(source: _checkedScript('password-save', '''
(function() {
  if (window._makawPwdSave) return;
  window._makawPwdSave = true;
  document.addEventListener('submit', function(e) {
    var f = e.target;
    var pwd = f.querySelector('input[type="password"]');
    if (!pwd || !pwd.value) return;
    var user = f.querySelector('input[type="email"], input[name*="user"], input[name*="email"], input[name*="login"], input[type="text"]:not([type="hidden"])');
    PasswordSaveChannel.postMessage(JSON.stringify({
      username: user ? user.value : '',
      password: pwd.value,
      url: '$escapedUrl'
    }));
  });
})();
''')).catchError((_) {});

    final domain = Uri.tryParse(url)?.host.replaceFirst('www.', '') ?? '';
    if (domain.isNotEmpty) {
      c.evaluateJavascript(source: _checkedScript('password-autofill', '''
try {
  PasswordAutofillChannel.postMessage(JSON.stringify({
    url: '$escapedUrl',
    domain: '$domain'
  }));
} catch(e) {}
''')).catchError((_) {});
    }
  }

  void _autofillPassword(InAppWebViewController c, String url, String domain) async {
    final entries = await passwordService.getForUrl(url);
    if (entries.isEmpty) return;
    final entry = entries.first;
    final escUser = entry.username.replaceAll("'", "\\'").replaceAll('\n', '\\n');
    final escPass = entry.password.replaceAll("'", "\\'").replaceAll('\n', '\\n');
    c.evaluateJavascript(source: '''
(function(u, p) {
  var pwd = document.querySelector('input[type="password"]');
  if (!pwd) return;
  var f = pwd.closest('form');
  if (!f) return;
  var user = f.querySelector('input[type="email"], input[name*="user"], input[name*="email"], input[name*="login"], input[type="text"]:not([type="hidden"])');
  if (user) { user.value = u; }
  pwd.value = p;
  })('$escUser', '$escPass');''').catchError((_) {});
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

  void _showSavePasswordDialog() {
    final domain = Uri.tryParse(_pendingPasswordUrl)?.host ?? _pendingPasswordUrl;
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: kSurfaceElevated,
        title: Text('Save Password?', style: TextStyle(color: Colors.white)),
        content: Text('Save login for $domain?', style: TextStyle(color: kTextSecondary)),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.of(ctx).pop();
              _pendingPasswordUrl = '';
              _pendingPasswordUsername = '';
              _pendingPasswordPassword = '';
            },
            child: Text('Never', style: TextStyle(color: kTextSecondary)),
          ),
          TextButton(
            onPressed: () {
              Navigator.of(ctx).pop();
              _pendingPasswordUrl = '';
              _pendingPasswordUsername = '';
              _pendingPasswordPassword = '';
            },
            child: Text('Not now', style: TextStyle(color: kTextSecondary)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF14B8A6)),
            onPressed: () {
              passwordService.save(
                _pendingPasswordUrl,
                _pendingPasswordUsername,
                _pendingPasswordPassword,
              );
              Navigator.of(ctx).pop();
              _pendingPasswordUrl = '';
              _pendingPasswordUsername = '';
              _pendingPasswordPassword = '';
              _showToast('Password saved');
            },
            child: Text('Save', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
  }

  Future<void> _showPasswordSettings() async {
    final entries = await passwordService.getAll();
    final fixedEntries = List<PasswordEntry>.from(entries);
    if (!context.mounted) return;
    showModalBottomSheet(
      context: context,
      backgroundColor: kSurfaceElevated,
      isScrollControlled: true,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            return DraggableScrollableSheet(
              initialChildSize: 0.8,
              minChildSize: 0.4,
              maxChildSize: 0.95,
              expand: false,
              builder: (ctx, scrollController) {
                return Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: Row(
                        children: [
                          Text('Saved Passwords', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.white)),
                          Spacer(),
                          if (fixedEntries.isNotEmpty)
                            TextButton(
                              onPressed: () async {
                                for (final e in fixedEntries) { await passwordService.delete(e.id); }
                                setSheetState(() { fixedEntries.clear(); });
                                _showToast('All passwords cleared');
                              },
                              child: Text('Clear All', style: TextStyle(color: Color(0xFFEF4444))),
                            ),
                          IconButton(
                            icon: Icon(Icons.close, color: Colors.white),
                            onPressed: () => Navigator.of(ctx).pop(),
                          ),
                        ],
                      ),
                    ),
                    if (fixedEntries.isEmpty)
                      Expanded(
                        child: Center(
                          child: Text('No saved passwords', style: TextStyle(color: kTextSecondary)),
                        ),
                      )
                    else
                      Expanded(
                        child: ListView.builder(
                          controller: scrollController,
                          itemCount: fixedEntries.length,
                          itemBuilder: (ctx, i) {
                            final entry = fixedEntries[i];
                            return ListTile(
                              title: Text(entry.domain, style: TextStyle(color: Colors.white, fontWeight: FontWeight.w500)),
                              subtitle: Text(entry.username, style: TextStyle(color: kTextSecondary)),
                              trailing: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  IconButton(
                                    icon: Icon(Icons.copy, color: kTextSecondary, size: 18),
                                    onPressed: () {
                                      Navigator.of(ctx).pop();
                                      _showToast('Password copied');
                                    },
                                  ),
                                  IconButton(
                                    icon: Icon(Icons.delete_outline, color: Color(0xFFEF4444), size: 18),
                                    onPressed: () async {
                                      await passwordService.delete(entry.id);
                                      setSheetState(() {
                                        fixedEntries.removeAt(i);
                                      });
                                    },
                                  ),
                                ],
                              ),
                              onTap: () {
                                _showToast('Username: ${entry.username}');
                              },
                            );
                          },
                        ),
                      ),
                  ],
                );
              },
            );
          },
        );
      },
    );
  }

  Future<void> _showImportDialog() async {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: kSurfaceElevated,
        title: Text('Import Data', style: TextStyle(color: Colors.white)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _importButton(ctx, 'Import Bookmarks (HTML)', Icons.bookmark, () async {
              final result = await importService.pickAndImportBookmarks();
              if (ctx.mounted) Navigator.of(ctx).pop();
              _showToast(result.summary);
            }),
            SizedBox(height: 12),
            _importButton(ctx, 'Import Passwords (CSV)', Icons.lock, () async {
              final result = await importService.pickAndImportPasswords();
              if (ctx.mounted) Navigator.of(ctx).pop();
              _showToast(result.summary);
            }),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text('Cancel', style: TextStyle(color: kTextSecondary)),
          ),
        ],
      ),
    );
  }

  Widget _importButton(BuildContext ctx, String label, IconData icon, VoidCallback onTap) {
    return SizedBox(
      width: double.infinity,
      child: OutlinedButton.icon(
        style: OutlinedButton.styleFrom(
          foregroundColor: Colors.white,
          side: BorderSide(color: kSurfaceBorder),
          padding: EdgeInsets.symmetric(vertical: 14),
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
  }

  Future<String?> _showAISettings() {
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

    return showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final trimmed = keyCtrl.text.trim();
          final isStandard = trimmed.startsWith('AIzaSy');
          return AlertDialog(
            backgroundColor: kSurfaceElevated,
            title: const Text('AI Settings', style: TextStyle(color: Colors.white)),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Enter your Gemini API key from Google AI Studio (aistudio.google.com).',
                    style: TextStyle(color: kTextSecondary, fontSize: 13),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: keyCtrl,
                    style: const TextStyle(color: Colors.white),
                    obscureText: obscure,
                    onChanged: (_) => setDialogState(() {}),
                    decoration: InputDecoration(
                      labelText: 'Gemini API Key',
                      labelStyle: const TextStyle(color: kTextSecondary),
                      border: const OutlineInputBorder(borderSide: BorderSide(color: kSurfaceBorder)),
                      enabledBorder: const OutlineInputBorder(borderSide: BorderSide(color: kSurfaceBorder)),
                      isDense: true,
                      suffixIcon: IconButton(
                        icon: Icon(
                          obscure ? Icons.visibility : Icons.visibility_off,
                          color: kTextSecondary,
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
                        color: isStandard ? const Color(0xFF14B8A6) : kTextSecondary,
                        fontSize: 11,
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  const Text(
                    'Gemini Model',
                    style: TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<String>(
                    value: selectedModel,
                    dropdownColor: kSurfaceElevated,
                    style: const TextStyle(color: Colors.white, fontSize: 14),
                    decoration: const InputDecoration(
                      border: OutlineInputBorder(borderSide: BorderSide(color: kSurfaceBorder)),
                      enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: kSurfaceBorder)),
                      isDense: true,
                    ),
                    items: [
                      ...presetModels.map((m) => DropdownMenuItem(
                            value: m,
                            child: Text(
                              m == 'gemini-3.8-flash' ? '$m (Default)' : m,
                              style: const TextStyle(color: Colors.white),
                            ),
                          )),
                      const DropdownMenuItem(
                        value: 'custom',
                        child: Text('Custom Model...', style: TextStyle(color: Colors.white)),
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
                      style: const TextStyle(color: Colors.white),
                      decoration: const InputDecoration(
                        labelText: 'Custom Model ID',
                        labelStyle: TextStyle(color: kTextSecondary),
                        hintText: 'e.g. gemini-3.8-flash',
                        hintStyle: TextStyle(color: kTextSecondary),
                        border: OutlineInputBorder(borderSide: BorderSide(color: kSurfaceBorder)),
                        enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: kSurfaceBorder)),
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
                child: const Text('Cancel', style: TextStyle(color: kTextSecondary)),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF14B8A6)),
                onPressed: () async {
                  final key = AiChatPage.cleanApiKey(keyCtrl.text);
                  final chosenModel = (selectedModel == 'custom'
                          ? modelCtrl.text.trim()
                          : selectedModel)
                      .trim();
                  final effectiveModel =
                      chosenModel.isNotEmpty ? chosenModel : 'gemini-3.8-flash';
                  final prefs = await SharedPreferences.getInstance();
                  if (key.isNotEmpty) {
                    await prefs.setString('gemini_api_key', key);
                    _aiApiKey = key;
                  }
                  await prefs.setString('gemini_model', effectiveModel);
                  _aiModel = effectiveModel;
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

  void _showAIChat({String? pageTitle, String? pageUrl}) {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => AiChatPage(
        apiKey: _aiApiKey,
        initialModel: _aiModel,
        onOpenSettings: _showAISettings,
        onOpenFile: _openFile,
        pageTitle: pageTitle,
        pageUrl: pageUrl,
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

  void _showBrowserAiMode() {
    final tab = _activeTab;
    final url = tab.url;
    _showAIChat(
      pageTitle: tab.title.isEmpty ? null : tab.title,
      pageUrl: url.isEmpty || url == 'about:blank' ? null : url,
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
    return Column(
      children: [
        Container(
          padding: EdgeInsets.all(12),
          color: kSurfaceElevated,
          child: Row(
            children: [
              Icon(Icons.wifi_tethering, color: kPrimaryBlue),
              SizedBox(width: 8),
              Text('Media Detector', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
              Spacer(),
              if (_pendingMedia.isNotEmpty) ...[
                TextButton(
                  onPressed: _showMediaSnifferPage,
                  child: Text('Download All (${_pendingMedia.length})', style: TextStyle(fontSize: 12)),
                  style: TextButton.styleFrom(padding: EdgeInsets.symmetric(horizontal: 8), minimumSize: Size(0, 28)),
                ),
                TextButton(
                  onPressed: () => setState(() => _pendingMedia.clear()),
                  child: Text('Clear', style: TextStyle(fontSize: 12, color: Colors.red)),
                  style: TextButton.styleFrom(padding: EdgeInsets.symmetric(horizontal: 8), minimumSize: Size(0, 28)),
                ),
              ],
            ],
          ),
        ),
        Expanded(
          child: _pendingMedia.isEmpty
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.cloud_off, size: 48, color: Colors.grey),
                      SizedBox(height: 12),
                      Text('No media detected', style: TextStyle(color: Colors.grey)),
                      SizedBox(height: 8),
                      Text('Browse sites with video/audio in the Browser tab', style: TextStyle(color: Colors.grey, fontSize: 12)),
                    ],
                  ),
                )
              : ListView.builder(
                  itemCount: _pendingMedia.length,
                  itemBuilder: (ctx, i) {
                    final item = _pendingMedia[i];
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
                                        _handleDownloadRequest(item.url, filename: item.url.split('/').last.split('?').first);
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
                                      _handleDownloadRequest(f.url, filename: f.url.split('/').last.split('?').first);
                                    },
                                    child: Container(
                                      padding: EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: Color(0xFF374151),
                                        borderRadius: BorderRadius.circular(4),
                                        border: Border.all(color: Color(0xFF4B5563), width: 0.5),
                                      ),
                                      child: Text(f.label, style: TextStyle(fontSize: 10, color: Color(0xFF93C5FD))),
                                    ),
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
    final filtered = _snippetSearch.isEmpty
        ? _snippets
        : _snippets.where((s) => s['name']!.toLowerCase().contains(_snippetSearch.toLowerCase())).toList();
    return Column(
      children: [
        Container(
          padding: EdgeInsets.all(8),
          color: kSurfaceElevated,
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
                Text('Write code in Studio and tap Save', style: TextStyle(color: Colors.grey, fontSize: 12)),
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
                color: kSurfaceElevated,
                margin: EdgeInsets.symmetric(horizontal: 8, vertical: 4),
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
              hint: Text('Branch', style: TextStyle(fontSize: 13)),
              isExpanded: true,
              style: TextStyle(fontSize: 13, color: Colors.white),
              dropdownColor: kSurfaceElevated,
              items: _branches.map((b) => DropdownMenuItem(value: b, child: Text(b, style: TextStyle(fontSize: 13)))).toList(),
              onChanged: (b) => _gitCheckout(b!),
            )),
            IconButton(icon: Icon(Icons.refresh, size: 18), onPressed: _refreshBranches),
          ]),
          _smallBtn('Merge Current Branch', () => _gitMerge(_currentBranch)),
          SizedBox(height: 6),
          // Conflicts
          if (_conflictedFiles.isNotEmpty)
            Container(
              padding: EdgeInsets.all(6),
              color: Colors.red[900],
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('CONFLICTS:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                  ..._conflictedFiles.map((f) => TextButton(
                    onPressed: () => _showConflictResolver(f),
                    child: Text(f, style: TextStyle(color: Colors.white, fontSize: 12)),
                  )),
                ],
              ),
            ),
          SizedBox(height: 6),
          // Output
          Text('Output:', style: TextStyle(color: Colors.grey, fontSize: 11)),
          Expanded(
            child: Container(
              padding: EdgeInsets.all(6),
              decoration: BoxDecoration(color: kSurfaceBase, border: Border.all(color: kSurfaceBorder)),
              child: SingleChildScrollView(
                child: SelectableText(_gitOutput, style: TextStyle(fontFamily: 'monospace', fontSize: 10, color: Color(0xFFE2E8F0))),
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
