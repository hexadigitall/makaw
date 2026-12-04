import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A configured remote/SSH host the IDE can connect to.
class RemoteHost {
  final String name;
  final String host;
  final String user;
  final String port;

  const RemoteHost({
    required this.name,
    required this.host,
    required this.user,
    this.port = '22',
  });

  String get target => '$user@$host';

  Map<String, dynamic> toJson() => {
    'name': name,
    'host': host,
    'user': user,
    'port': port,
  };

  factory RemoteHost.fromJson(Map<String, dynamic> json) => RemoteHost(
    name: json['name'] as String? ?? '',
    host: json['host'] as String? ?? '',
    user: json['user'] as String? ?? '',
    port: json['port'] as String? ?? '22',
  );
}

/// Persisted IDE configuration (Git identity, remote hosts, recent folders,
/// panel layout). Non-secret settings live in [SharedPreferences];
/// [githubToken] is stored separately in [FlutterSecureStorage].
class IdeSettings {
  String gitName;
  String gitEmail;
  String githubToken;

  /// The most recently opened folders, most recent first.
  List<String> recentFolders;

  /// Remote/SSH hosts configured in the Integrations dialog.
  List<RemoteHost> remoteHosts;

  /// Default WSL distro to use for the integrated terminal.
  String wslDistro;

  bool dockerEnabled;

  // Panel layout state persisted between sessions.
  double leftPanelWidth;
  double terminalHeightFraction;
  double previewWidth;
  bool showLeftPanel;
  bool showTerminal;
  bool showPreview;

  // Movable-panel placement + sizes (VS Code style).
  bool terminalOnBottom;
  bool previewOnBottom;
  double terminalSideWidth;
  double bottomAreaFraction;
  double bottomShareTerminal;

  IdeSettings({
    this.gitName = '',
    this.gitEmail = '',
    this.githubToken = '',
    List<String>? recentFolders,
    List<RemoteHost>? remoteHosts,
    this.wslDistro = '',
    this.dockerEnabled = true,
    this.leftPanelWidth = 260,
    this.terminalHeightFraction = 0.3,
    this.previewWidth = 360,
    this.showLeftPanel = true,
    this.showTerminal = true,
    this.showPreview = true,
    this.terminalOnBottom = true,
    this.previewOnBottom = false,
    this.terminalSideWidth = 300,
    this.bottomAreaFraction = 0.3,
    this.bottomShareTerminal = 0.5,
  }) : recentFolders = recentFolders ?? [],
       remoteHosts = remoteHosts ?? [];

  bool get hasGitIdentity => gitName.isNotEmpty && gitEmail.isNotEmpty;

  /// Records [path] as a recent folder (deduped, capped at 10).
  void rememberFolder(String path) {
    recentFolders.removeWhere((p) => p == path);
    recentFolders.insert(0, path);
    if (recentFolders.length > 10) {
      recentFolders.removeRange(10, recentFolders.length);
    }
  }

  /// Serializes non-secret preferences only. [githubToken] is intentionally
  /// excluded so it is never written to plain [SharedPreferences].
  Map<String, dynamic> toJson() => {
    'gitName': gitName,
    'gitEmail': gitEmail,
    'recentFolders': recentFolders,
    'remoteHosts': remoteHosts.map((h) => h.toJson()).toList(),
    'wslDistro': wslDistro,
    'dockerEnabled': dockerEnabled,
    'leftPanelWidth': leftPanelWidth,
    'terminalHeightFraction': terminalHeightFraction,
    'previewWidth': previewWidth,
    'showLeftPanel': showLeftPanel,
    'showTerminal': showTerminal,
    'showPreview': showPreview,
    'terminalOnBottom': terminalOnBottom,
    'previewOnBottom': previewOnBottom,
    'terminalSideWidth': terminalSideWidth,
    'bottomAreaFraction': bottomAreaFraction,
    'bottomShareTerminal': bottomShareTerminal,
  };

  factory IdeSettings.fromJson(Map<String, dynamic> json) => IdeSettings(
    gitName: json['gitName'] as String? ?? '',
    gitEmail: json['gitEmail'] as String? ?? '',
    githubToken: json['githubToken'] as String? ?? '',
    recentFolders: (json['recentFolders'] as List?)?.cast<String>() ?? [],
    remoteHosts:
        (json['remoteHosts'] as List?)
            ?.map((e) => RemoteHost.fromJson(e as Map<String, dynamic>))
            .toList() ??
        [],
    wslDistro: json['wslDistro'] as String? ?? '',
    dockerEnabled: json['dockerEnabled'] as bool? ?? true,
    leftPanelWidth: (json['leftPanelWidth'] as num?)?.toDouble() ?? 260,
    terminalHeightFraction:
        (json['terminalHeightFraction'] as num?)?.toDouble() ?? 0.3,
    previewWidth: (json['previewWidth'] as num?)?.toDouble() ?? 360,
    showLeftPanel: json['showLeftPanel'] as bool? ?? true,
    showTerminal: json['showTerminal'] as bool? ?? true,
    showPreview: json['showPreview'] as bool? ?? true,
    terminalOnBottom: json['terminalOnBottom'] as bool? ?? true,
    previewOnBottom: json['previewOnBottom'] as bool? ?? false,
    terminalSideWidth: (json['terminalSideWidth'] as num?)?.toDouble() ?? 300,
    bottomAreaFraction:
        (json['bottomAreaFraction'] as num?)?.toDouble() ?? 0.3,
    bottomShareTerminal:
        (json['bottomShareTerminal'] as num?)?.toDouble() ?? 0.5,
  );
}

/// Loads/saves [IdeSettings] with non-secret settings in [SharedPreferences]
/// and the GitHub integration token in [FlutterSecureStorage].
class IdeSettingsStore {
  static const prefsKey = 'makaw_ide_settings_v1';
  static const tokenStorageKey = 'makaw_studio_github_token';

  static const _defaultSecureStorage = FlutterSecureStorage();
  static IdeSettings _cache = IdeSettings();

  static Future<IdeSettings> load({
    FlutterSecureStorage? secureStorage,
  }) async {
    final storage = secureStorage ?? _defaultSecureStorage;
    SharedPreferences? prefs;
    var hadLegacyTokenKey = false;
    var legacyToken = '';
    try {
      prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(prefsKey);
      if (raw != null) {
        final decoded = jsonDecode(raw) as Map<String, dynamic>;
        hadLegacyTokenKey = decoded.containsKey('githubToken');
        legacyToken = decoded['githubToken'] as String? ?? '';
        _cache = IdeSettings.fromJson(decoded);
      } else {
        _cache = IdeSettings();
      }
    } catch (_) {
      _cache = IdeSettings();
    }

    try {
      final secureToken = await storage.read(key: tokenStorageKey);
      if (secureToken != null && secureToken.isNotEmpty) {
        _cache.githubToken = secureToken;
        if (hadLegacyTokenKey && prefs != null) {
          await prefs.setString(prefsKey, jsonEncode(_cache.toJson()));
        }
      } else if (legacyToken.isNotEmpty) {
        // Verified migration: copy -> read back -> scrub legacy prefs only on match.
        await storage.write(key: tokenStorageKey, value: legacyToken);
        final verified = await storage.read(key: tokenStorageKey);
        if (verified == legacyToken) {
          _cache.githubToken = verified!;
          if (prefs != null) {
            await prefs.setString(prefsKey, jsonEncode(_cache.toJson()));
          }
        }
      } else if (hadLegacyTokenKey && prefs != null) {
        // Empty legacy key can be scrubbed cleanly.
        await prefs.setString(prefsKey, jsonEncode(_cache.toJson()));
      }
    } catch (_) {
      // Fail closed on migration: never erase legacy prefs if secure storage failed.
    }

    return _cache;
  }

  static Future<void> save(
    IdeSettings settings, {
    FlutterSecureStorage? secureStorage,
  }) async {
    _cache = settings;
    final storage = secureStorage ?? _defaultSecureStorage;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(prefsKey, jsonEncode(settings.toJson()));
    } catch (_) {}

    // Never fall back to plain SharedPreferences if secure storage fails.
    try {
      final token = settings.githubToken.trim();
      if (token.isEmpty) {
        await storage.delete(key: tokenStorageKey);
      } else {
        await storage.write(key: tokenStorageKey, value: token);
      }
    } catch (_) {}
  }
}
