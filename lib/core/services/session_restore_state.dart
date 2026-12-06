import 'dart:convert';
import 'dart:io';

import 'package:shared_preferences/shared_preferences.dart';

import '../platform/file_exclusion_filter.dart';

/// User-selectable startup mode for Makaw across cold launches.
enum StartupBehavior {
  resumeLastWorkspace(
    'resume_last',
    'Resume last workspace',
    'Reopen your last active workspace (Browser, Media, Documents, Studio, or Terminal). Incognito & Vault are never restored.',
  ),
  startAtHome(
    'start_at_home',
    'Start at Makaw Home',
    'Always open on the Makaw Home dashboard.',
  );

  final String storageValue;
  final String label;
  final String description;

  const StartupBehavior(this.storageValue, this.label, this.description);

  static StartupBehavior fromStorage(String? raw) {
    for (final value in values) {
      if (value.storageValue == raw) return value;
    }
    return StartupBehavior.resumeLastWorkspace;
  }
}

/// Typed snapshot of the last active non-sensitive Makaw workspace for RS1.
class SessionRestoreState {
  static const Set<String> restorableWorkspaces = {
    'browser',
    'media',
    'player',
    'music',
    'documents',
    'files',
    'studio',
    'terminal',
  };

  static const Set<String> blockedWorkspaces = {
    'passwords',
    'incognito',
    'settings',
    'downloads',
  };

  final String workspace;
  final String browserUrl;
  final double browserScrollY;
  final String? explorerPath;
  final int savedAtMs;

  const SessionRestoreState({
    required this.workspace,
    this.browserUrl = '',
    this.browserScrollY = 0,
    this.explorerPath,
    this.savedAtMs = 0,
  });

  factory SessionRestoreState.home() => const SessionRestoreState(workspace: 'home');

  static bool isRestorableWorkspace(String? view) {
    return view != null && restorableWorkspaces.contains(view);
  }

  /// Never restore private Incognito download vaults, scoped Android system dirs,
  /// or files/directories flagged by [FileExclusionFilter].
  static bool isSensitiveOrPrivatePath(String? path) {
    if (path == null || path.trim().isEmpty) return false;
    final normalized = path.replaceAll('\\', '/').toLowerCase();
    if (normalized.contains('.makaw_private_downloads')) return true;
    if (normalized.contains('/android/obb')) return true;
    if (normalized.contains('/android/data') &&
        !normalized.startsWith('/storage/emulated/0/android/data/com.hexadigitall.makaw')) {
      return true;
    }
    return FileExclusionFilter.shouldExclude(path);
  }

  SessionRestoreState sanitize({
    required StartupBehavior behavior,
    bool Function(String path)? directoryExists,
  }) {
    if (behavior == StartupBehavior.startAtHome) {
      return SessionRestoreState.home();
    }
    if (!isRestorableWorkspace(workspace)) {
      return SessionRestoreState.home();
    }
    if (workspace == 'browser') {
      final cleanUrl = browserUrl.trim();
      if (cleanUrl.isEmpty || cleanUrl == 'about:blank') {
        return SessionRestoreState.home();
      }
      return SessionRestoreState(
        workspace: 'browser',
        browserUrl: cleanUrl,
        browserScrollY: browserScrollY > 0 ? browserScrollY : 0,
        savedAtMs: savedAtMs,
      );
    }

    String? safeExplorerPath;
    if (workspace == 'files') {
      final rawPath = explorerPath?.trim();
      if (rawPath != null &&
          rawPath.isNotEmpty &&
          !isSensitiveOrPrivatePath(rawPath) &&
          (directoryExists ?? ((p) => Directory(p).existsSync()))(rawPath)) {
        safeExplorerPath = rawPath;
      }
    }

    return SessionRestoreState(
      workspace: workspace,
      explorerPath: safeExplorerPath,
      savedAtMs: savedAtMs,
    );
  }

  Map<String, dynamic> toJson() => {
        'workspace': workspace,
        'browserUrl': browserUrl,
        'browserScrollY': browserScrollY,
        'explorerPath': explorerPath,
        'savedAtMs': savedAtMs,
      };

  String toJsonString() => jsonEncode(toJson());

  factory SessionRestoreState.fromJsonString(String? raw) {
    if (raw == null || raw.trim().isEmpty) {
      return SessionRestoreState.home();
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) {
        return SessionRestoreState.home();
      }
      final workspace = decoded['workspace']?.toString() ?? 'home';
      final browserUrl = decoded['browserUrl']?.toString() ?? '';
      final scroll = (decoded['browserScrollY'] as num?)?.toDouble() ?? 0;
      final explorerPath = decoded['explorerPath']?.toString();
      final savedAt = (decoded['savedAtMs'] as num?)?.toInt() ?? 0;
      return SessionRestoreState(
        workspace: workspace,
        browserUrl: browserUrl,
        browserScrollY: scroll,
        explorerPath: explorerPath,
        savedAtMs: savedAt,
      );
    } catch (_) {
      return SessionRestoreState.home();
    }
  }
}

/// Persistence adapter for [StartupBehavior] and [SessionRestoreState].
class SessionRestoreService {
  static const String startupBehaviorKey = 'startup_behavior';
  static const String stateKey = 'session_restore_state_v1';

  static Future<StartupBehavior> loadStartupBehavior() async {
    final prefs = await SharedPreferences.getInstance();
    return StartupBehavior.fromStorage(prefs.getString(startupBehaviorKey));
  }

  static Future<void> saveStartupBehavior(StartupBehavior behavior) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(startupBehaviorKey, behavior.storageValue);
  }

  static Future<SessionRestoreState> loadState() async {
    final prefs = await SharedPreferences.getInstance();
    return SessionRestoreState.fromJsonString(prefs.getString(stateKey));
  }

  static Future<void> saveState(SessionRestoreState state) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(stateKey, state.toJsonString());
  }
}
