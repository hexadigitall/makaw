import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'update_service.dart';

/// Lifecycle phases for in-app self-update surfaced via [FloatingUpdateHost].
enum AppUpdatePhase {
  idle,
  available,
  downloading,
  verifying,
  readyToInstall,
  needsInstallPermission,
  error,
}

/// Manages background/manual release checks, ABI-matched APK download progress,
/// SHA-256 verification, install permission recovery, and persistent dismissal.
class AppUpdateController extends ChangeNotifier {
  AppUpdateController({UpdateService? service}) : _service = service;

  static final AppUpdateController instance = AppUpdateController();

  static const String _dismissedVersionKey = 'makaw_dismissed_update_version';
  static const String _lastCheckMsKey = 'makaw_last_update_check_ms';
  static const String _pendingApkPathKey = 'makaw_pending_apk_path';
  static const String _pendingApkVersionKey = 'makaw_pending_apk_version';
  static const String _pendingApkUrlKey = 'makaw_pending_apk_url';
  static const String _pendingApkPromptedKey = 'makaw_pending_apk_prompted';

  UpdateService? _service;
  UpdateService get service => _service ??= UpdateService(
        repoOwner: 'hexadigitall',
        repoName: 'makaw',
        dio: Dio(),
      );

  void configureService(UpdateService customService) {
    _service = customService;
  }

  AppUpdatePhase _phase = AppUpdatePhase.idle;
  UpdateInfo? _availableUpdate;
  double _progress = 0.0;
  int _receivedBytes = 0;
  int _totalBytes = 0;
  String? _downloadedApkPath;
  String? _errorMessage;
  String? _dismissedVersion;
  CancelToken? _activeCancelToken;
  bool _checkInFlight = false;

  AppUpdatePhase get phase => _phase;
  UpdateInfo? get availableUpdate => _availableUpdate;
  double get progress => _progress;
  int get receivedBytes => _receivedBytes;
  int get totalBytes => _totalBytes;
  String? get downloadedApkPath => _downloadedApkPath;
  String? get errorMessage => _errorMessage;
  String? get dismissedVersion => _dismissedVersion;

  bool get isVisible => _phase != AppUpdatePhase.idle && _availableUpdate != null;

  /// Checks GitHub Releases for a newer version.
  ///
  /// When [manual] is false, enforces [minInterval] and suppresses releases
  /// already dismissed by the user unless flagged [UpdateInfo.mandatory].
  Future<UpdateCheckResponse?> checkForUpdate({
    bool manual = false,
    Duration minInterval = const Duration(hours: 6),
  }) async {
    if (_checkInFlight) return null;
    if (_phase == AppUpdatePhase.downloading ||
        _phase == AppUpdatePhase.verifying) {
      return null;
    }

    _checkInFlight = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      _dismissedVersion = prefs.getString(_dismissedVersionKey);

      final recovered = await _recoverPendingVerifiedApk(prefs, triggerIfFresh: true);
      if (recovered && !manual) {
        return UpdateCheckResponse(
          result: UpdateCheckResult.available,
          info: _availableUpdate,
        );
      }

      if (!manual) {
        final lastMs = prefs.getInt(_lastCheckMsKey) ?? 0;
        if (lastMs > 0) {
          final elapsed =
              DateTime.now().millisecondsSinceEpoch - lastMs;
          if (elapsed >= 0 && elapsed < minInterval.inMilliseconds) {
            return null;
          }
        }
      }

      final resp = await service.checkForUpdate();
      if (resp.result != UpdateCheckResult.error) {
        await prefs.setInt(
          _lastCheckMsKey,
          DateTime.now().millisecondsSinceEpoch,
        );
      }

      if (resp.result == UpdateCheckResult.available && resp.info != null) {
        final info = resp.info!;
        if (manual) {
          _dismissedVersion = null;
          await prefs.remove(_dismissedVersionKey);
        } else if (!info.mandatory &&
            _dismissedVersion != null &&
            _dismissedVersion == info.versionName) {
          return resp;
        }

        // Preserve downloaded file reference if this exact version is already ready.
        if (_phase == AppUpdatePhase.readyToInstall &&
            _availableUpdate?.versionName == info.versionName &&
            _downloadedApkPath != null) {
          return resp;
        }

        _availableUpdate = info;
        _errorMessage = null;
        _progress = 0.0;
        _receivedBytes = 0;
        _totalBytes = info.apkSizeBytes ?? 0;
        _downloadedApkPath = null;
        _phase = AppUpdatePhase.available;
        notifyListeners();
      } else if (resp.result == UpdateCheckResult.upToDate &&
          _phase == AppUpdatePhase.available) {
        _availableUpdate = null;
        _phase = AppUpdatePhase.idle;
        notifyListeners();
      }

      return resp;
    } finally {
      _checkInFlight = false;
    }
  }

  /// Downloads the ABI-matched APK with live progress, verifies SHA-256, and
  /// launches Android PackageInstaller immediately upon completion.
  Future<void> startDownloadAndInstall() async {
    final info = _availableUpdate;
    if (info == null) return;
    if (_phase == AppUpdatePhase.downloading ||
        _phase == AppUpdatePhase.verifying) {
      return;
    }

    _activeCancelToken?.cancel();
    final cancelToken = CancelToken();
    _activeCancelToken = cancelToken;

    _phase = AppUpdatePhase.downloading;
    _progress = 0.0;
    _receivedBytes = 0;
    _totalBytes = info.apkSizeBytes ?? 0;
    _errorMessage = null;
    notifyListeners();

    final path = await service.downloadApk(
      info,
      cancelToken: cancelToken,
      onProgress: (received, total) {
        if (cancelToken.isCancelled) return;
        _receivedBytes = received;
        if (total > 0) {
          _totalBytes = total;
          _progress = (received / total).clamp(0.0, 1.0);
          if (received >= total) {
            _phase = AppUpdatePhase.verifying;
          }
        }
        notifyListeners();
      },
    );

    if (identical(_activeCancelToken, cancelToken)) {
      _activeCancelToken = null;
    }

    if (cancelToken.isCancelled || _phase == AppUpdatePhase.idle) {
      return;
    }

    if (path == null) {
      _errorMessage = service.lastDownloadError ?? 'Download failed';
      _phase = AppUpdatePhase.error;
      notifyListeners();
      return;
    }

    _downloadedApkPath = path;
    _progress = 1.0;
    _phase = AppUpdatePhase.readyToInstall;
    notifyListeners();
    await _savePendingVerifiedApk(path, info);

    await triggerInstall();
  }

  Future<void> _savePendingVerifiedApk(String path, UpdateInfo info) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_pendingApkPathKey, path);
      await prefs.setString(_pendingApkVersionKey, info.versionName);
      await prefs.setString(_pendingApkUrlKey, info.apkUrl);
      await prefs.setBool(_pendingApkPromptedKey, false);
    } catch (_) {}
  }

  Future<void> _clearPendingVerifiedApk() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_pendingApkPathKey);
      await prefs.remove(_pendingApkVersionKey);
      await prefs.remove(_pendingApkUrlKey);
      await prefs.remove(_pendingApkPromptedKey);
    } catch (_) {}
  }

  Future<bool> _recoverPendingVerifiedApk(
    SharedPreferences prefs, {
    bool triggerIfFresh = false,
  }) async {
    try {
      final pendingPath = prefs.getString(_pendingApkPathKey) ?? '';
      final pendingVer = prefs.getString(_pendingApkVersionKey) ?? '';
      final pendingUrl = prefs.getString(_pendingApkUrlKey) ?? '';
      if (pendingPath.isEmpty || pendingVer.isEmpty) return false;

      final file = File(pendingPath);
      if (!file.existsSync() || file.lengthSync() <= 0) {
        await _clearPendingVerifiedApk();
        return false;
      }

      String currentVersion = '';
      try {
        final pkg = await service.packageInfo;
        currentVersion = pkg.version;
      } catch (_) {}

      if (currentVersion.isNotEmpty &&
          !UpdateService.isNewerVersion(pendingVer, currentVersion)) {
        await _clearPendingVerifiedApk();
        return false;
      }

      final alreadyPrompted = prefs.getBool(_pendingApkPromptedKey) ?? false;
      final canInstall = await service.canInstallPackages();
      _availableUpdate = UpdateInfo(
        versionCode: 0,
        versionName: pendingVer,
        apkUrl: pendingUrl,
        releaseNotes: 'Makaw v$pendingVer ready to install',
      );
      _downloadedApkPath = pendingPath;
      _errorMessage = null;
      _phase = canInstall
          ? AppUpdatePhase.readyToInstall
          : AppUpdatePhase.needsInstallPermission;
      notifyListeners();

      if (triggerIfFresh && canInstall && !alreadyPrompted) {
        await prefs.setBool(_pendingApkPromptedKey, true);
        await triggerInstall();
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Launches the native Android installer for an already downloaded/verified APK.
  Future<ApkInstallStatus> triggerInstall() async {
    final path = _downloadedApkPath;
    if (path == null || path.isEmpty) {
      await startDownloadAndInstall();
      return _phase == AppUpdatePhase.needsInstallPermission
          ? ApkInstallStatus.needsPermission
          : ApkInstallStatus.started;
    }

    final status = await service.installApkWithStatus(path);
    switch (status) {
      case ApkInstallStatus.started:
        _errorMessage = null;
        _phase = AppUpdatePhase.readyToInstall;
        notifyListeners();
        break;
      case ApkInstallStatus.needsPermission:
        _errorMessage = 'Enable "Install unknown apps" for Makaw to continue';
        _phase = AppUpdatePhase.needsInstallPermission;
        notifyListeners();
        break;
      case ApkInstallStatus.failed:
        _errorMessage = service.lastDownloadError ?? 'Unable to launch installer';
        _phase = AppUpdatePhase.error;
        notifyListeners();
        break;
    }
    if (status == ApkInstallStatus.started && _downloadedApkPath != null) {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setBool(_pendingApkPromptedKey, true);
      } catch (_) {}
    }
    return status;
  }

  /// Handles foreground resume: auto-completes installation after the user grants
  /// `REQUEST_INSTALL_PACKAGES` in Android Settings, or runs a throttled check.
  Future<void> onAppResumed() async {
    if (_phase == AppUpdatePhase.idle) {
      try {
        final prefs = await SharedPreferences.getInstance();
        await _recoverPendingVerifiedApk(prefs, triggerIfFresh: true);
      } catch (_) {}
    }
    if (_phase == AppUpdatePhase.needsInstallPermission &&
        _downloadedApkPath != null) {
      final allowed = await service.canInstallPackages();
      if (allowed) {
        _phase = AppUpdatePhase.readyToInstall;
        notifyListeners();
        await triggerInstall();
        return;
      }
    }
    if (_phase == AppUpdatePhase.idle) {
      await checkForUpdate(manual: false);
    }
  }

  /// Cancels any active download and hides the FAB, remembering this version so
  /// it does not re-appear unprompted until a newer release is published.
  Future<void> dismiss({bool suppressVersion = true}) async {
    final info = _availableUpdate;
    _activeCancelToken?.cancel('Dismissed by user');
    _activeCancelToken = null;

    if (suppressVersion && info != null && !info.mandatory) {
      _dismissedVersion = info.versionName;
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_dismissedVersionKey, info.versionName);
      } catch (_) {}
    }

    _phase = AppUpdatePhase.idle;
    _progress = 0.0;
    _errorMessage = null;
    unawaited(_clearPendingVerifiedApk());
    notifyListeners();
  }

  /// Injects an available update directly for deterministic testing or preview.
  @visibleForTesting
  void debugSetUpdateForTest(
    UpdateInfo info, {
    AppUpdatePhase phase = AppUpdatePhase.available,
    String? downloadedApkPath,
  }) {
    _availableUpdate = info;
    _phase = phase;
    _downloadedApkPath = downloadedApkPath;
    _errorMessage = null;
    notifyListeners();
  }

  @visibleForTesting
  void debugResetForTest() {
    _activeCancelToken?.cancel();
    _activeCancelToken = null;
    _phase = AppUpdatePhase.idle;
    _availableUpdate = null;
    _progress = 0.0;
    _receivedBytes = 0;
    _totalBytes = 0;
    _downloadedApkPath = null;
    _errorMessage = null;
    _dismissedVersion = null;
    _checkInFlight = false;
    notifyListeners();
  }
}
