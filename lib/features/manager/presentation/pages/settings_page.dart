import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../../../core/platform/platform_paths.dart';
import '../../../../core/services/app_update_controller.dart';
import '../../../../core/services/root_service.dart';
import '../../../../core/services/session_restore_state.dart';
import '../../../../core/services/update_service.dart';
import '../../../../core/storage/settings_service.dart';
import '../../../../core/theme/makaw_theme.dart';
import '../../../../core/ui/makaw_folder_picker.dart';
import '../../../../core/ui/makaw_toast.dart';
import '../../../browser/data/services/content_blocker_service.dart';
import '../../../media/data/services/media_thumbnail_service.dart';
import '../../../music/data/services/music_player_service.dart';

/// App-wide Settings hub.
///
/// Reachable from the home launcher and the browser ecosystem. Covers the
/// entire Makaw workspace: Appearance (persisted Live Theme), Browser & Privacy
/// (Passwords, Content Blocker & Shield, Import Data, Download location),
/// Media & AI preferences, Storage & File Access, and Raw settings.
class SettingsPage extends StatefulWidget {
  final String themeMode;
  final ValueListenable<String>? themeModeListenable;
  final ValueChanged<String> onThemeChanged;
  final ValueChanged<StartupBehavior>? onStartupBehaviorChanged;
  final void Function(String path)? onDownloadLocationChanged;
  final ContentBlockerService? contentBlocker;
  final MusicPlayerService? musicService;
  final VoidCallback? onOpenPasswords;
  final VoidCallback? onOpenImportData;
  final VoidCallback? onOpenAiSettings;
  final VoidCallback? onClearCache;

  const SettingsPage({
    super.key,
    required this.themeMode,
    this.themeModeListenable,
    required this.onThemeChanged,
    this.onStartupBehaviorChanged,
    this.onDownloadLocationChanged,
    this.contentBlocker,
    this.musicService,
    this.onOpenPasswords,
    this.onOpenImportData,
    this.onOpenAiSettings,
    this.onClearCache,
  });

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> with WidgetsBindingObserver {
  static const String _hidePrivateVideoKey = 'video_hide_private_folder';

  late String _activeThemeMode;
  StartupBehavior _startupBehavior = StartupBehavior.resumeLastWorkspace;
  String _downloadLocation = '';
  bool _permissionGranted = false;
  bool _rootAvailable = false;
  bool _rootGranted = false;
  bool _autoFetchLyrics = true;
  bool _saveLrcToFolder = true;
  bool _hidePrivateVideoFolder = false;
  bool _checkingUpdates = false;
  String _versionLabel = 'Makaw';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _activeThemeMode = widget.themeModeListenable?.value ?? widget.themeMode;
    widget.themeModeListenable?.addListener(_onExternalThemeChanged);
    _loadPreferences();
    _loadPermission();
    _loadRootStatus();
    _loadVersion();
  }

  @override
  void didUpdateWidget(covariant SettingsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.themeModeListenable != widget.themeModeListenable) {
      oldWidget.themeModeListenable?.removeListener(_onExternalThemeChanged);
      widget.themeModeListenable?.addListener(_onExternalThemeChanged);
      _activeThemeMode = widget.themeModeListenable?.value ?? widget.themeMode;
    } else if (oldWidget.themeMode != widget.themeMode && widget.themeModeListenable == null) {
      _activeThemeMode = widget.themeMode;
    }
  }

  @override
  void dispose() {
    widget.themeModeListenable?.removeListener(_onExternalThemeChanged);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _loadPermission();
      _loadRootStatus();
    }
  }

  void _onExternalThemeChanged() {
    final next = widget.themeModeListenable?.value;
    if (next != null && next != _activeThemeMode && mounted) {
      setState(() => _activeThemeMode = next);
    }
  }

  Future<void> _loadPreferences() async {
    final prefs = await SharedPreferences.getInstance();
    final startupBehavior = await SessionRestoreService.loadStartupBehavior();
    final loc = prefs.getString('download_location') ?? '';
    final hidePrivate = prefs.getBool(_hidePrivateVideoKey) ?? false;
    final music = widget.musicService;
    if (!mounted) return;
    setState(() {
      _startupBehavior = startupBehavior;
      _downloadLocation = loc;
      _hidePrivateVideoFolder = hidePrivate;
      if (music != null) {
        _autoFetchLyrics = music.autoFetchLyrics;
        _saveLrcToFolder = music.saveLrcToFolder;
      } else {
        _autoFetchLyrics = prefs.getBool('music_auto_lyrics') ?? true;
        _saveLrcToFolder = prefs.getBool('music_save_lrc_folder') ?? true;
      }
    });
  }

  Future<void> _loadVersion() async {
    try {
      final info = await PackageInfo.fromPlatform();
      if (!mounted) return;
      final label = info.buildNumber.isNotEmpty
          ? 'Makaw ${info.version} (${info.buildNumber})'
          : 'Makaw ${info.version}';
      setState(() => _versionLabel = label);
    } catch (_) {
      // Headless widget tests without MethodChannelPackageInfo keep default label.
    }
  }

  Future<void> _loadRootStatus() async {
    try {
      final available = await RootService.instance.isRootAvailable();
      final granted = available ? await RootService.instance.isRootGranted() : false;
      if (mounted) {
        setState(() {
          _rootAvailable = available;
          _rootGranted = granted;
        });
      }
    } catch (_) {}
  }

  Future<void> _requestRoot() async {
    if (!_rootAvailable) return;
    final granted = await RootService.instance.requestRootAccess();
    if (mounted) {
      setState(() => _rootGranted = granted);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(granted ? 'Root access granted!' : 'Root request was not approved'),
          backgroundColor: granted ? const Color(0xFF14B8A6) : Colors.redAccent,
        ),
      );
    }
  }

  Future<void> _loadPermission() async {
    bool ok = true;
    if (Platform.isAndroid) {
      try {
        ok = await Permission.manageExternalStorage.isGranted;
      } catch (_) {
        ok = false;
      }
    }
    if (mounted) setState(() => _permissionGranted = ok);
  }

  Future<bool> _isDirectoryWritable(String path) async {
    try {
      final dir = Directory(path);
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      final probe = File(
        '${dir.path}${Platform.pathSeparator}.makaw_write_test_${DateTime.now().microsecondsSinceEpoch}',
      );
      await probe.writeAsString('ok', flush: true);
      await probe.delete();
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _saveDownloadLocation(String path) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('download_location', path);
    if (mounted) setState(() => _downloadLocation = path);
    widget.onDownloadLocationChanged?.call(path);
  }

  void _selectTheme(String mode) {
    if (_activeThemeMode != mode) {
      setState(() => _activeThemeMode = mode);
    }
    widget.onThemeChanged(mode);
  }

  @override
  Widget build(BuildContext context) {
    final colors = _SettingsColors.of(context);
    final blocker = widget.contentBlocker;

    return Scaffold(
      backgroundColor: colors.bg,
      appBar: AppBar(
        backgroundColor: colors.surface,
        foregroundColor: colors.textPrimary,
        elevation: 0,
        leading: IconButton(
          icon: Icon(Icons.arrow_back, color: colors.textPrimary),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Text(
          'Settings',
          style: TextStyle(
            color: colors.textPrimary,
            fontSize: 18,
            fontWeight: FontWeight.bold,
          ),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _sectionTitle(colors, 'Appearance'),
          _buildCard(colors, [
            _tile(
              colors,
              icon: Icons.palette_outlined,
              title: 'Theme mode',
              subtitle: _themeLabel(_activeThemeMode),
              onTap: _showThemeDialog,
            ),
            Divider(height: 1, color: colors.border),
            _tile(
              colors,
              icon: Icons.restart_alt_rounded,
              title: 'Startup behavior',
              subtitle: _startupBehavior.label,
              onTap: _showStartupBehaviorDialog,
            ),
          ]),
          const SizedBox(height: 20),

          _sectionTitle(colors, 'Compass (Browser) & Privacy'),
          _buildCard(colors, [
            if (widget.onOpenPasswords != null) ...[
              _tile(
                colors,
                icon: Icons.lock_outline,
                title: 'Passwords',
                subtitle: 'Saved credentials & autofill entries',
                onTap: widget.onOpenPasswords,
              ),
              Divider(height: 1, color: colors.border),
            ],
            if (blocker != null) ...[
              _tile(
                colors,
                icon: Icons.shield_outlined,
                title: 'Content Blocker & Shield',
                subtitle: blocker.enabled
                    ? '${_enabledShieldCount(blocker)} protections active'
                    : 'Disabled',
                onTap: () => _showContentBlockerSheet(blocker),
              ),
              Divider(height: 1, color: colors.border),
            ],
            if (widget.onOpenImportData != null) ...[
              _tile(
                colors,
                icon: Icons.file_upload_outlined,
                title: 'Import Data',
                subtitle: 'Bookmarks (HTML) & Passwords (CSV)',
                onTap: widget.onOpenImportData,
              ),
              Divider(height: 1, color: colors.border),
            ],
            _tile(
              colors,
              icon: Icons.folder_outlined,
              title: 'Download location',
              subtitle: _downloadLocation.isNotEmpty
                  ? _downloadLocation
                  : (Platform.isAndroid
                      ? '/storage/emulated/0/Download'
                      : (PlatformPaths.defaultDownloadsHint().isEmpty
                          ? 'Downloads (default)'
                          : PlatformPaths.defaultDownloadsHint())),
              onTap: _showDownloadLocationDialog,
            ),
          ]),
          const SizedBox(height: 20),

          _sectionTitle(colors, 'Lounge (Media) & AI'),
          _buildCard(colors, [
            _tile(
              colors,
              icon: Icons.lyrics_outlined,
              title: 'Auto-fetch online lyrics',
              subtitle: 'Look up synced & plain lyrics automatically',
              trailing: Switch(
                value: _autoFetchLyrics,
                activeColor: colors.accent,
                onChanged: _setAutoFetchLyrics,
              ),
              onTap: () => _setAutoFetchLyrics(!_autoFetchLyrics),
            ),
            Divider(height: 1, color: colors.border),
            _tile(
              colors,
              icon: Icons.save_alt_outlined,
              title: 'Save .lrc to MakawLyrics',
              subtitle: 'Keep reusable LRC files on device storage',
              trailing: Switch(
                value: _saveLrcToFolder,
                activeColor: colors.accent,
                onChanged: _setSaveLrcToFolder,
              ),
              onTap: () => _setSaveLrcToFolder(!_saveLrcToFolder),
            ),
            Divider(height: 1, color: colors.border),
            _tile(
              colors,
              icon: Icons.visibility_off_outlined,
              title: 'Hide Private video folder',
              subtitle: 'Conceal the Private folder in Cinema (Video Library)',
              trailing: Switch(
                value: _hidePrivateVideoFolder,
                activeColor: colors.accent,
                onChanged: _setHidePrivateFolder,
              ),
              onTap: () => _setHidePrivateFolder(!_hidePrivateVideoFolder),
            ),
            if (widget.onOpenAiSettings != null) ...[
              Divider(height: 1, color: colors.border),
              _tile(
                colors,
                icon: Icons.auto_awesome_outlined,
                title: 'AI Assistant',
                subtitle: 'Gemini API key & default model',
                onTap: widget.onOpenAiSettings,
              ),
            ],
          ]),
          const SizedBox(height: 20),

          _sectionTitle(colors, 'Storage & Permissions'),
          _buildCard(colors, [
            _tile(
              colors,
              icon: Icons.admin_panel_settings_outlined,
              title: 'All files access',
              subtitle: _permissionGranted
                  ? 'Granted · Tap to manage in Android settings'
                  : 'Required to browse the whole device',
              trailing: Switch(
                value: _permissionGranted,
                activeColor: colors.accent,
                onChanged: (_) => _togglePermission(),
              ),
              onTap: _togglePermission,
            ),
            if (Platform.isAndroid) ...[
              Divider(height: 1, color: colors.border),
              _tile(
                colors,
                icon: Icons.notifications_outlined,
                title: 'Notifications',
                subtitle: 'Allow Makaw notifications when you want them',
                onTap: _requestAndroidNotifications,
              ),
            ],
            Divider(height: 1, color: colors.border),
            _tile(
              colors,
              icon: Icons.cleaning_services_outlined,
              title: 'Clear thumbnail cache',
              subtitle: 'Free temporary decoded album & video thumbnails',
              onTap: () {
                if (widget.onClearCache != null) {
                  widget.onClearCache!();
                } else {
                  MediaThumbnailService.instance.clearCache();
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Thumbnail cache cleared')),
                  );
                }
              },
            ),
          ]),
          const SizedBox(height: 20),

          _sectionTitle(colors, 'Advanced & Data'),
          _buildCard(colors, [
            _tile(
              colors,
              icon: Icons.terminal_outlined,
              title: 'Root access (Superuser)',
              subtitle: _rootGranted
                  ? 'Granted (Full device root privileges)'
                  : (_rootAvailable
                      ? 'Available — tap to grant root'
                      : 'Unavailable on this device (standard mode)'),
              trailing: _rootGranted
                  ? const Icon(Icons.check_circle, color: Color(0xFF14B8A6), size: 20)
                  : (_rootAvailable
                      ? TextButton(
                          onPressed: _requestRoot,
                          child: Text('Grant', style: TextStyle(color: colors.accent)),
                        )
                      : null),
              onTap: _rootAvailable ? _requestRoot : null,
              enabled: _rootAvailable || _rootGranted,
            ),
            Divider(height: 1, color: colors.border),
            _tile(
              colors,
              icon: Icons.system_update_rounded,
              title: 'Check for updates',
              subtitle: _checkingUpdates
                  ? 'Checking latest Makaw release…'
                  : 'Download & install updates in-app ($_versionLabel)',
              onTap: _checkingUpdates ? null : _checkForUpdatesFromSettings,
            ),
            Divider(height: 1, color: colors.border),
            _tile(
              colors,
              icon: Icons.tune,
              title: 'Raw settings',
              subtitle: 'Inspect or edit stored key/value preferences',
              onTap: _showRawSettings,
            ),
          ]),
          const SizedBox(height: 28),
          Center(
            child: Text(
              '$_versionLabel · App preferences',
              style: TextStyle(color: colors.textMuted, fontSize: 12),
            ),
          ),
          const SizedBox(height: 12),
        ],
      ),
    );
  }

  int _enabledShieldCount(ContentBlockerService cb) {
    final flags = [
      cb.blockAds,
      cb.blockTrackers,
      cb.blockPopups,
      cb.blockMalware,
      cb.blockAnnoyances,
      cb.blockNotifications,
      cb.blockTabnabbing,
      cb.blockClickjacking,
      cb.blockHistoryHijack,
      cb.blockStickyVideos,
      cb.blockDriveByDownloads,
      cb.preventCls,
      cb.protectTyposquatting,
    ];
    return flags.where((f) => f).length;
  }

  Future<void> _checkForUpdatesFromSettings() async {
    setState(() => _checkingUpdates = true);
    try {
      final resp = await AppUpdateController.instance.checkForUpdate(manual: true);
      if (!mounted) return;
      if (resp == null) {
        MakawToast.info(context, 'Update check already in progress');
        return;
      }
      switch (resp.result) {
        case UpdateCheckResult.available:
          final ver = resp.info?.versionName ?? '';
          MakawToast.success(
            context,
            ver.isNotEmpty
                ? 'Update v$ver ready — tap the Update pill'
                : 'Update ready — tap the Update pill',
          );
          break;
        case UpdateCheckResult.upToDate:
          MakawToast.info(context, 'Makaw is already up to date ($_versionLabel)');
          break;
        case UpdateCheckResult.error:
          MakawToast.warning(
            context,
            'Update check failed: ${resp.error ?? "network error"}',
          );
          break;
      }
    } finally {
      if (mounted) setState(() => _checkingUpdates = false);
    }
  }

  Future<void> _setAutoFetchLyrics(bool val) async {
    setState(() => _autoFetchLyrics = val);
    final music = widget.musicService;
    if (music != null) {
      music.setAutoFetchLyrics(val);
    } else {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('music_auto_lyrics', val);
    }
  }

  Future<void> _setSaveLrcToFolder(bool val) async {
    setState(() => _saveLrcToFolder = val);
    final music = widget.musicService;
    if (music != null) {
      music.setSaveLrcToFolder(val);
    } else {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('music_save_lrc_folder', val);
    }
  }

  Future<void> _setHidePrivateFolder(bool val) async {
    setState(() => _hidePrivateVideoFolder = val);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_hidePrivateVideoKey, val);
  }

  Widget _sectionTitle(_SettingsColors colors, String s) => Padding(
        padding: const EdgeInsets.only(left: 4, bottom: 8),
        child: Text(
          s,
          style: TextStyle(
            color: colors.accent,
            fontSize: 13,
            fontWeight: FontWeight.w600,
          ),
        ),
      );

  Widget _buildCard(_SettingsColors colors, List<Widget> children) {
    return Material(
      color: colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: colors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(children: children),
    );
  }

  Widget _tile(
    _SettingsColors colors, {
    required IconData icon,
    required String title,
    String? subtitle,
    Widget? trailing,
    VoidCallback? onTap,
    bool enabled = true,
  }) {
    final opacity = enabled ? 1.0 : 0.68;
    return Opacity(
      opacity: opacity,
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        leading: Icon(icon, color: colors.textMuted, size: 22),
        title: Text(
          title,
          style: TextStyle(
            color: colors.textPrimary,
            fontSize: 14,
            fontWeight: FontWeight.w500,
          ),
        ),
        subtitle: subtitle == null
            ? null
            : Text(
                subtitle,
                style: TextStyle(color: colors.textMuted, fontSize: 12),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
        trailing: trailing ??
            (onTap != null
                ? Icon(Icons.chevron_right, color: colors.textMuted)
                : null),
        onTap: onTap,
      ),
    );
  }

  String _themeLabel(String mode) {
    switch (mode) {
      case 'light':
        return 'Light';
      case 'system':
        return 'System default';
      default:
        return 'Dark';
    }
  }

  void _showThemeDialog() {
    final options = [
      ('dark', 'Dark', Icons.dark_mode),
      ('light', 'Light', Icons.light_mode),
      ('system', 'System', Icons.brightness_auto),
    ];
    final colors = _SettingsColors.of(context);
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: colors.dialogBg,
        title: Text(
          'Appearance',
          style: TextStyle(
            color: colors.textPrimary,
            fontSize: 18,
            fontWeight: FontWeight.w700,
          ),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: options.map((o) {
            return RadioListTile<String>(
              value: o.$1,
              groupValue: _activeThemeMode,
              activeColor: colors.accent,
              onChanged: (v) {
                Navigator.of(ctx).pop();
                if (v != null) _selectTheme(v);
              },
              title: Row(
                children: [
                  Icon(o.$3, color: colors.textMuted, size: 20),
                  const SizedBox(width: 10),
                  Text(o.$2, style: TextStyle(color: colors.textPrimary)),
                ],
              ),
            );
          }).toList(),
        ),
      ),
    );
  }

  Future<void> _selectStartupBehavior(StartupBehavior behavior) async {
    if (_startupBehavior != behavior && mounted) {
      setState(() => _startupBehavior = behavior);
    }
    await SessionRestoreService.saveStartupBehavior(behavior);
    widget.onStartupBehaviorChanged?.call(behavior);
  }

  void _showStartupBehaviorDialog() {
    final colors = _SettingsColors.of(context);
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: colors.dialogBg,
        title: Text(
          'Startup behavior',
          style: TextStyle(
            color: colors.textPrimary,
            fontSize: 18,
            fontWeight: FontWeight.w700,
          ),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: StartupBehavior.values.map((behavior) {
            return RadioListTile<StartupBehavior>(
              value: behavior,
              groupValue: _startupBehavior,
              activeColor: colors.accent,
              onChanged: (v) {
                Navigator.of(ctx).pop();
                if (v != null) unawaited(_selectStartupBehavior(v));
              },
              title: Text(behavior.label, style: TextStyle(color: colors.textPrimary, fontSize: 14, fontWeight: FontWeight.w600)),
              subtitle: Text(behavior.description, style: TextStyle(color: colors.textMuted, fontSize: 12)),
            );
          }).toList(),
        ),
      ),
    );
  }

  void _showContentBlockerSheet(ContentBlockerService cb) {
    final colors = _SettingsColors.of(context);
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: colors.dialogBg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx2, setSheetState) {
          void toggle(VoidCallback assign) {
            setSheetState(assign);
            setState(() {});
            unawaited(cb.saveSettings());
          }

          Widget shieldSwitch(String label, bool val, ValueChanged<bool> onChanged) {
            return SwitchListTile(
              dense: true,
              title: Text(
                label,
                style: TextStyle(color: colors.textPrimary, fontSize: 14),
              ),
              value: val,
              activeColor: colors.accent,
              onChanged: onChanged,
            );
          }

          return SafeArea(
            child: DraggableScrollableSheet(
              expand: false,
              initialChildSize: 0.72,
              minChildSize: 0.45,
              maxChildSize: 0.92,
              builder: (_, controller) => Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 14, 12, 8),
                    child: Row(
                      children: [
                        Icon(Icons.shield, color: colors.accent),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            'Content Blocker & Shield',
                            style: TextStyle(
                              color: colors.textPrimary,
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        TextButton(
                          onPressed: () async {
                            await cb.resetDefaults();
                            setSheetState(() {});
                            if (mounted) setState(() {});
                          },
                          child: Text('Reset', style: TextStyle(color: colors.accent)),
                        ),
                      ],
                    ),
                  ),
                  Divider(height: 1, color: colors.border),
                  Expanded(
                    child: ListView(
                      controller: controller,
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      children: [
                        shieldSwitch('Enable Content Blocker', cb.enabled, (v) => toggle(() => cb.enabled = v)),
                        shieldSwitch('Ad Blocking', cb.blockAds, (v) => toggle(() => cb.blockAds = v)),
                        shieldSwitch('Tracker Blocking', cb.blockTrackers, (v) => toggle(() => cb.blockTrackers = v)),
                        shieldSwitch('Popup / Pop-under Blocking', cb.blockPopups, (v) => toggle(() => cb.blockPopups = v)),
                        shieldSwitch('Malware / Crypto-miner Blocking', cb.blockMalware, (v) => toggle(() => cb.blockMalware = v)),
                        shieldSwitch('Annoyances (cookies, overlays)', cb.blockAnnoyances, (v) => toggle(() => cb.blockAnnoyances = v)),
                        shieldSwitch('Block Notification Spam', cb.blockNotifications, (v) => toggle(() => cb.blockNotifications = v)),
                        shieldSwitch('Tabnabbing Protection', cb.blockTabnabbing, (v) => toggle(() => cb.blockTabnabbing = v)),
                        shieldSwitch('Clickjacking Protection', cb.blockClickjacking, (v) => toggle(() => cb.blockClickjacking = v)),
                        shieldSwitch('History Hijack Protection', cb.blockHistoryHijack, (v) => toggle(() => cb.blockHistoryHijack = v)),
                        shieldSwitch('Sticky Video Blocker', cb.blockStickyVideos, (v) => toggle(() => cb.blockStickyVideos = v)),
                        shieldSwitch('Drive-by Download Protection', cb.blockDriveByDownloads, (v) => toggle(() => cb.blockDriveByDownloads = v)),
                        shieldSwitch('CLS Prevention', cb.preventCls, (v) => toggle(() => cb.preventCls = v)),
                        shieldSwitch('Typosquatting Protection', cb.protectTyposquatting, (v) => toggle(() => cb.protectTyposquatting = v)),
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
  }

  Future<void> _showDownloadLocationDialog() async {
    final ctl = TextEditingController(text: _downloadLocation);
    final colors = _SettingsColors.of(context);
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: colors.dialogBg,
        title: Text(
          'Download location',
          style: TextStyle(color: colors.textPrimary, fontSize: 18, fontWeight: FontWeight.w700),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: ctl,
              style: TextStyle(color: colors.textPrimary),
              decoration: InputDecoration(
                labelText: 'Folder path',
                labelStyle: TextStyle(color: colors.textMuted),
                hintText: PlatformPaths.defaultDownloadsHint().isEmpty
                    ? '/storage/emulated/0/Download'
                    : PlatformPaths.defaultDownloadsHint(),
                hintStyle: TextStyle(color: colors.textMuted.withValues(alpha: 0.65)),
                border: const OutlineInputBorder(),
                enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: colors.border)),
              ),
            ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                'Pick a writable folder for browser and media downloads.',
                style: TextStyle(color: colors.textMuted, fontSize: 11),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () async {
              final dir = await MakawFolderPicker.pickDirectory(
                ctx,
                title: 'Choose download folder',
                initialPath: ctl.text.trim(),
              );
              if (dir != null && dir.isNotEmpty && ctx.mounted) {
                ctl.text = dir;
              }
            },
            child: Text('Browse…', style: TextStyle(color: colors.accent)),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text('Cancel', style: TextStyle(color: colors.textMuted)),
          ),
          TextButton(
            onPressed: () async {
              final path = ctl.text.trim();
              if (path.isNotEmpty) {
                final ok = await _isDirectoryWritable(path);
                if (!ok) {
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Selected folder is not writable'),
                        backgroundColor: Colors.redAccent,
                      ),
                    );
                  }
                  return;
                }
                await _saveDownloadLocation(path);
              }
              if (ctx.mounted) Navigator.of(ctx).pop();
            },
            child: Text('Save', style: TextStyle(color: colors.accent)),
          ),
        ],
      ),
    );
    ctl.dispose();
  }

  Future<void> _requestAndroidNotifications() async {
    final status = await Permission.notification.status;
    final result = status.isDenied ? await Permission.notification.request() : status;
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(result.isGranted
          ? 'Notifications are allowed.'
          : 'Notifications are off. You can change this in Android app settings.'),
    ));
  }

  Future<void> _togglePermission() async {
    if (!Platform.isAndroid) return;
    if (_permissionGranted) {
      await openAppSettings();
      await _loadPermission();
      return;
    }
    final status = await Permission.manageExternalStorage.request();
    if (!status.isGranted && (status.isPermanentlyDenied || status.isRestricted)) {
      await openAppSettings();
    }
    await _loadPermission();
  }

  void _showRawSettings() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const _RawSettingsView()),
    );
  }
}

class _SettingsColors {
  final Color bg;
  final Color surface;
  final Color dialogBg;
  final Color border;
  final Color textPrimary;
  final Color textMuted;
  final Color accent;

  const _SettingsColors({
    required this.bg,
    required this.surface,
    required this.dialogBg,
    required this.border,
    required this.textPrimary,
    required this.textMuted,
    required this.accent,
  });

  factory _SettingsColors.of(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    if (isDark) {
      return _SettingsColors(
        bg: MakawTheme.darkBg,
        surface: MakawTheme.darkSurface,
        dialogBg: MakawTheme.darkPopupBg,
        border: Colors.white.withValues(alpha: 0.08),
        textPrimary: Colors.white,
        textMuted: MakawTheme.darkMutedText,
        accent: MakawTheme.brandSky,
      );
    }
    return const _SettingsColors(
      bg: MakawTheme.lightBg,
      surface: MakawTheme.lightSurface,
      dialogBg: MakawTheme.lightSurface,
      border: MakawTheme.lightBorder,
      textPrimary: Color(0xFF0F172A),
      textMuted: MakawTheme.lightMutedText,
      accent: MakawTheme.brandSkyDark,
    );
  }
}

// ─── Raw key/value settings (power users) ──────────────────────────────────

class _RawSettingsView extends StatefulWidget {
  const _RawSettingsView();
  @override
  State<_RawSettingsView> createState() => _RawSettingsViewState();
}

class _RawSettingsViewState extends State<_RawSettingsView> {
  Map<String, String> _settings = {};
  bool _isLoading = true;
  String _query = '';
  final _searchController = TextEditingController();
  StreamSubscription<void>? _changesSub;

  @override
  void initState() {
    super.initState();
    _load();
    _changesSub = SettingsService.changes.listen((_) => _load());
  }

  @override
  void dispose() {
    _changesSub?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final all = await SettingsService.all();
    if (mounted) {
      setState(() {
        _settings = all;
        _isLoading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = _SettingsColors.of(context);
    final q = _query.trim().toLowerCase();
    final entries = _settings.entries
        .where((e) =>
            q.isEmpty ||
            e.key.toLowerCase().contains(q) ||
            e.value.toLowerCase().contains(q))
        .toList()
      ..sort((a, b) => a.key.compareTo(b.key));

    return Scaffold(
      backgroundColor: colors.bg,
      appBar: AppBar(
        backgroundColor: colors.surface,
        foregroundColor: colors.textPrimary,
        elevation: 0,
        leading: IconButton(
          icon: Icon(Icons.arrow_back, color: colors.textPrimary),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: TextField(
          controller: _searchController,
          style: TextStyle(color: colors.textPrimary, fontSize: 16),
          decoration: InputDecoration(
            hintText: 'Search settings',
            hintStyle: TextStyle(color: colors.textMuted, fontSize: 16),
            border: InputBorder.none,
            prefixIcon: Icon(Icons.search, color: colors.textMuted, size: 22),
            prefixIconConstraints: const BoxConstraints(minWidth: 40),
          ),
          onChanged: (v) => setState(() => _query = v.trim()),
        ),
        actions: [
          if (_query.isNotEmpty)
            IconButton(
              icon: Icon(Icons.close, color: colors.textMuted),
              onPressed: () {
                _searchController.clear();
                setState(() => _query = '');
              },
            ),
          IconButton(
            icon: Icon(Icons.add, color: colors.accent),
            tooltip: 'Add setting',
            onPressed: _showAddDialog,
          ),
        ],
      ),
      body: _isLoading
          ? Center(child: CircularProgressIndicator(color: colors.accent))
          : entries.isEmpty
              ? _buildEmptyState(colors)
              : ListView.builder(
                  padding: const EdgeInsets.only(bottom: 24),
                  itemCount: entries.length,
                  itemBuilder: (_, i) {
                    final e = entries[i];
                    return ListTile(
                      leading: Icon(Icons.settings_outlined, color: colors.textMuted),
                      title: Text(
                        e.key,
                        style: TextStyle(color: colors.textPrimary, fontSize: 14),
                      ),
                      subtitle: Text(
                        _truncate(e.value),
                        style: TextStyle(color: colors.textMuted, fontSize: 13),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: IconButton(
                        icon: const Icon(Icons.delete_outline, color: Color(0xFFEF4444)),
                        onPressed: () => _confirmDelete(e.key),
                      ),
                      onTap: () => _showEditDialog(e.key, e.value),
                    );
                  },
                ),
    );
  }

  String _truncate(String s) => s.length > 120 ? '${s.substring(0, 120)}…' : s;

  Future<void> _confirmDelete(String key) async {
    final colors = _SettingsColors.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: colors.dialogBg,
        title: Text(
          'Delete setting?',
          style: TextStyle(color: colors.textPrimary, fontSize: 17, fontWeight: FontWeight.w700),
        ),
        content: Text(
          'Remove "$key" from stored app settings?',
          style: TextStyle(color: colors.textMuted, fontSize: 14),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text('Cancel', style: TextStyle(color: colors.textMuted)),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete', style: TextStyle(color: Color(0xFFEF4444))),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await SettingsService.remove(key);
      await _load();
    }
  }

  Widget _buildEmptyState(_SettingsColors colors) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.settings_outlined,
            size: 64,
            color: colors.textMuted.withValues(alpha: 0.45),
          ),
          const SizedBox(height: 16),
          Text(
            _query.isNotEmpty ? 'No results' : 'No settings yet',
            style: TextStyle(color: colors.textPrimary, fontSize: 16, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 8),
          Text(
            'Settings are stored locally so apps can share them',
            style: TextStyle(color: colors.textMuted, fontSize: 13),
          ),
        ],
      ),
    );
  }

  Future<void> _showAddDialog() async {
    final keyCtl = TextEditingController();
    final valCtl = TextEditingController();
    var type = 'string';
    final colors = _SettingsColors.of(context);
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          backgroundColor: colors.dialogBg,
          title: Text('Add setting', style: TextStyle(color: colors.textPrimary, fontSize: 18)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: keyCtl,
                style: TextStyle(color: colors.textPrimary),
                decoration: InputDecoration(
                  labelText: 'Key',
                  labelStyle: TextStyle(color: colors.textMuted),
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: valCtl,
                style: TextStyle(color: colors.textPrimary),
                decoration: InputDecoration(
                  labelText: 'Value',
                  labelStyle: TextStyle(color: colors.textMuted),
                ),
              ),
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                value: type,
                dropdownColor: colors.dialogBg,
                style: TextStyle(color: colors.textPrimary),
                decoration: InputDecoration(
                  labelText: 'Type',
                  labelStyle: TextStyle(color: colors.textMuted),
                ),
                items: const ['string', 'bool', 'int', 'double', 'list']
                    .map((t) => DropdownMenuItem(value: t, child: Text(t)))
                    .toList(),
                onChanged: (v) => setDlg(() => type = v ?? 'string'),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text('Cancel', style: TextStyle(color: colors.textMuted)),
            ),
            TextButton(
              onPressed: () async {
                final key = keyCtl.text.trim();
                final val = valCtl.text.trim();
                if (key.isNotEmpty) {
                  await _writeTyped(type, key, val);
                }
                if (ctx.mounted) Navigator.of(ctx).pop();
                await _load();
              },
              child: Text('Save', style: TextStyle(color: colors.accent)),
            ),
          ],
        ),
      ),
    );
    keyCtl.dispose();
    valCtl.dispose();
  }

  Future<void> _showEditDialog(String key, String value) async {
    final valCtl = TextEditingController(text: value);
    var type = _inferType(key, value);
    final colors = _SettingsColors.of(context);
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          backgroundColor: colors.dialogBg,
          title: Text(key, style: TextStyle(color: colors.textPrimary, fontSize: 18)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: valCtl,
                style: TextStyle(color: colors.textPrimary),
                decoration: InputDecoration(
                  labelText: 'Value',
                  labelStyle: TextStyle(color: colors.textMuted),
                ),
              ),
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                value: type,
                dropdownColor: colors.dialogBg,
                style: TextStyle(color: colors.textPrimary),
                decoration: InputDecoration(
                  labelText: 'Type',
                  labelStyle: TextStyle(color: colors.textMuted),
                ),
                items: const ['string', 'bool', 'int', 'double', 'list']
                    .map((t) => DropdownMenuItem(value: t, child: Text(t)))
                    .toList(),
                onChanged: (v) => setDlg(() => type = v ?? 'string'),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text('Cancel', style: TextStyle(color: colors.textMuted)),
            ),
            TextButton(
              onPressed: () async {
                await _writeTyped(type, key, valCtl.text.trim());
                if (ctx.mounted) Navigator.of(ctx).pop();
                await _load();
              },
              child: Text('Save', style: TextStyle(color: colors.accent)),
            ),
          ],
        ),
      ),
    );
    valCtl.dispose();
  }

  String _inferType(String key, String value) {
    if (value == 'true' || value == 'false') return 'bool';
    if (int.tryParse(value) != null) return 'int';
    if (double.tryParse(value) != null) return 'double';
    if (value.startsWith('[') && value.endsWith(']')) return 'list';
    return 'string';
  }

  Future<void> _writeTyped(String type, String key, String val) async {
    switch (type) {
      case 'bool':
        await SettingsService.setBool(key, val == 'true' || val == '1');
      case 'int':
        await SettingsService.setInt(key, int.tryParse(val) ?? 0);
      case 'double':
        await SettingsService.setDouble(key, double.tryParse(val) ?? 0);
      case 'list':
        await SettingsService.setList(
          key,
          val.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList(),
        );
      default:
        await SettingsService.setString(key, val);
    }
  }
}
