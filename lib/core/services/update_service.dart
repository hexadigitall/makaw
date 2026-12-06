import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as p;

class UpdateInfo {
  final int versionCode;
  final String versionName;
  final String apkUrl;
  final String releaseNotes;
  final bool mandatory;

  UpdateInfo({
    required this.versionCode,
    required this.versionName,
    required this.apkUrl,
    this.releaseNotes = '',
    this.mandatory = false,
  });
}

enum UpdateCheckResult { upToDate, available, error }

class UpdateCheckResponse {
  final UpdateCheckResult result;
  final UpdateInfo? info;
  final String? error;

  UpdateCheckResponse({required this.result, this.info, this.error});
}

class UpdateService {
  final String repoOwner;
  final String repoName;
  final Dio _dio;
  PackageInfo? _packageInfo;

  UpdateService({
    required this.repoOwner,
    required this.repoName,
    Dio? dio,
  }) : _dio = dio ?? Dio();

  /// Strips channel prefixes (`android-v`, `v`, `V`) and build metadata (`+115`)
  /// so comparisons compare clean numeric semver (`1.0.15`, `1.0.2.0`).
  static String normalizeVersionTag(String tag) {
    var clean = tag.trim();
    clean = clean.replaceFirst(RegExp(r'^android[-_]?v?', caseSensitive: false), '');
    clean = clean.replaceFirst(RegExp(r'^v', caseSensitive: false), '');
    final plusIdx = clean.indexOf('+');
    if (plusIdx >= 0) {
      clean = clean.substring(0, plusIdx);
    }
    return clean;
  }

  /// Compares two dot-separated numeric version strings segment by segment.
  /// Returns `> 0` when [remote] is newer than [current].
  static int compareSemver(String remote, String current) {
    final a = normalizeVersionTag(remote)
        .split('.')
        .map((s) => int.tryParse(RegExp(r'^\d+').stringMatch(s) ?? '') ?? 0)
        .toList();
    final b = normalizeVersionTag(current)
        .split('.')
        .map((s) => int.tryParse(RegExp(r'^\d+').stringMatch(s) ?? '') ?? 0)
        .toList();
    final maxLen = a.length > b.length ? a.length : b.length;
    for (var i = 0; i < maxLen; i++) {
      final av = i < a.length ? a[i] : 0;
      final bv = i < b.length ? b[i] : 0;
      if (av != bv) return av.compareTo(bv);
    }
    return 0;
  }

  /// Returns `true` when [remoteTag] represents a strictly newer version than [currentVersion].
  static bool isNewerVersion(String remoteTag, String currentVersion) {
    if (normalizeVersionTag(remoteTag).isEmpty) return false;
    return compareSemver(remoteTag, currentVersion) > 0;
  }

  String get _apiUrl =>
      'https://api.github.com/repos/$repoOwner/$repoName/releases/latest';

  /// GitHub's unauthenticated API is rate-limited (60 req/hr/IP). These
  /// endpoints are NOT part of that API quota, so we fall back to them when
  /// the API is unavailable/rate-limited so update delivery is never silently
  /// blocked.
  String get _atomUrl =>
      'https://github.com/$repoOwner/$repoName/releases.atom';

  Future<PackageInfo> get packageInfo async {
    _packageInfo ??= await PackageInfo.fromPlatform();
    return _packageInfo!;
  }

  Future<UpdateCheckResponse> checkForUpdate() async {
    final info = await packageInfo;
    final currentVersion = info.version;
    final currentBuild = int.tryParse(info.buildNumber) ?? 0;

    // 1. Primary: GitHub API (gives full asset list + release notes).
    final apiResult = await _checkViaApi(currentVersion, currentBuild);
    if (apiResult.result != UpdateCheckResult.error) {
      return apiResult;
    }

    // 2. Fallback: parse the Atom feed (no API quota) for the latest tag,
    //    then build the APK download URL deterministically.
    final fallback = await _checkViaAtom(currentVersion, currentBuild);
    return fallback;
  }

  Future<UpdateCheckResponse> _checkViaApi(
    String currentVersion,
    int currentBuild,
  ) async {
    try {
      final response = await _dio.get(
        _apiUrl,
        options: Options(
          receiveTimeout: const Duration(seconds: 15),
          sendTimeout: const Duration(seconds: 10),
          headers: {
            'Cache-Control': 'no-cache',
            'Accept': 'application/vnd.github+json',
          },
        ),
      );

      if (response.statusCode != 200) {
        return UpdateCheckResponse(
          result: UpdateCheckResult.error,
          error: 'HTTP ${response.statusCode}',
        );
      }

      final data = response.data as Map<String, dynamic>;
      return _parseGitHubRelease(data, currentVersion, currentBuild);
    } on DioException catch (e) {
      return UpdateCheckResponse(
        result: UpdateCheckResult.error,
        error: e.message ?? 'Network error',
      );
    } catch (e) {
      return UpdateCheckResponse(
        result: UpdateCheckResult.error,
        error: e.toString(),
      );
    }
  }

  Future<UpdateCheckResponse> _checkViaAtom(
    String currentVersion,
    int currentBuild,
  ) async {
    try {
      final response = await _dio.get(
        _atomUrl,
        options: Options(
          receiveTimeout: const Duration(seconds: 20),
          sendTimeout: const Duration(seconds: 15),
          followRedirects: true,
        ),
      );
      if (response.statusCode != 200) {
        return UpdateCheckResponse(
          result: UpdateCheckResult.error,
          error: 'Atom HTTP ${response.statusCode}',
        );
      }

      final html = response.data;
      final xml = html is String ? html : html.toString();
      final tag = _latestTagFromAtom(xml);
      if (tag == null) {
        return UpdateCheckResponse(
          result: UpdateCheckResult.error,
          error: 'No tag in atom feed',
        );
      }

      final remoteVersion = normalizeVersionTag(tag);
      final remoteParts = remoteVersion.split('.');
      final remoteBuild = remoteParts.length >= 3
          ? (int.tryParse(remoteParts[2]) ?? 0)
          : 0;

      if (!isNewerVersion(tag, currentVersion)) {
        return UpdateCheckResponse(result: UpdateCheckResult.upToDate);
      }

      // Deterministic branded versioned APK fallback URL matching build-android.yml.
      final apkUrl =
          'https://github.com/$repoOwner/$repoName/releases/download/$tag/makaw-v$remoteVersion-arm64-v8a.apk';

      return UpdateCheckResponse(
        result: UpdateCheckResult.available,
        info: UpdateInfo(
          versionCode: remoteBuild > 0 ? remoteBuild : currentBuild + 1,
          versionName: remoteVersion,
          apkUrl: apkUrl,
          releaseNotes: 'Makaw v$remoteVersion is available.',
        ),
      );
    } on DioException catch (e) {
      return UpdateCheckResponse(
        result: UpdateCheckResult.error,
        error: e.message ?? 'Network error',
      );
    } catch (e) {
      return UpdateCheckResponse(
        result: UpdateCheckResult.error,
        error: e.toString(),
      );
    }
  }

  /// Extracts the most recent release tag from a GitHub Atom feed.
  @visibleForTesting
  String? latestTagFromAtomForTest(String xml) => _latestTagFromAtom(xml);

  String? _latestTagFromAtom(String xml) {
    // Example entry title: "Release Makaw v1.0.15" or link /releases/tag/android-v1.0.15.
    final linkMatch =
        RegExp(r'<entry>[\s\S]*?<link[^>]*href="[^"]*/releases/tag/([^"]+)"')
            .firstMatch(xml);
    if (linkMatch != null) {
      return linkMatch.group(1)?.split('?').first;
    }
    final titleMatch = RegExp(r'Makaw\s+(android-)?v?(\d+\.\d+(?:\.\d+)?)').firstMatch(xml);
    if (titleMatch != null) {
      final prefix = titleMatch.group(1) ?? '';
      return '${prefix}v${titleMatch.group(2)}';
    }
    return null;
  }

  @visibleForTesting
  UpdateCheckResponse parseGitHubReleaseForTest(
    Map<String, dynamic> data,
    String currentVersion,
    int currentBuild,
  ) =>
      _parseGitHubRelease(data, currentVersion, currentBuild);

  UpdateCheckResponse _parseGitHubRelease(
    Map<String, dynamic> data,
    String currentVersion,
    int currentBuild,
  ) {
    final tagName = data['tag_name'] as String? ?? '';
    final body = data['body'] as String? ?? '';
    final assets = data['assets'] as List<dynamic>? ?? [];

    final remoteVersion = normalizeVersionTag(tagName);
    final remoteParts = remoteVersion.split('.');
    final remoteBuild = remoteParts.length >= 3
        ? (int.tryParse(remoteParts[2]) ?? 0)
        : 0;

    if (!isNewerVersion(tagName, currentVersion)) {
      return UpdateCheckResponse(result: UpdateCheckResult.upToDate);
    }

    String? apkUrl;
    String? fallbackUniversalUrl;
    String? fallbackAnyApkUrl;
    for (final asset in assets) {
      if (asset is! Map) continue;
      final name = asset['name'] as String? ?? '';
      if (!name.toLowerCase().endsWith('.apk')) continue;
      final url = asset['browser_download_url'] as String?;
      if (url == null || url.isEmpty) continue;

      final lower = name.toLowerCase();
      if (lower.startsWith('makaw-') && lower.contains('arm64')) {
        apkUrl = url;
        break;
      }
      if (lower.contains('arm64')) {
        apkUrl ??= url;
      } else if (lower.contains('universal')) {
        fallbackUniversalUrl ??= url;
      } else {
        fallbackAnyApkUrl ??= url;
      }
    }
    apkUrl ??= fallbackUniversalUrl ?? fallbackAnyApkUrl;

    if (apkUrl == null) {
      return UpdateCheckResponse(
        result: UpdateCheckResult.error,
        error: 'No APK found in release',
      );
    }

    return UpdateCheckResponse(
      result: UpdateCheckResult.available,
      info: UpdateInfo(
        versionCode: remoteBuild > 0 ? remoteBuild : currentBuild + 1,
        versionName: remoteVersion.isNotEmpty ? remoteVersion : currentVersion,
        apkUrl: apkUrl,
        releaseNotes: body,
      ),
    );
  }

  Future<String?> downloadApk(
    UpdateInfo info, {
    void Function(int received, int total)? onProgress,
    CancelToken? cancelToken,
  }) async {
    try {
      final dir = await getApplicationDocumentsDirectory();
      final downloadDir = Directory(p.join(dir.path, 'makaw_updates'));
      await downloadDir.create(recursive: true);

      await cleanOldApks();

      final safeVersion = normalizeVersionTag(info.versionName);
      final filename = 'makaw-v$safeVersion-arm64-v8a.apk';
      final savePath = p.join(downloadDir.path, filename);

      final existing = File(savePath);
      if (await existing.exists()) {
        await existing.delete();
      }

      await _dio.download(
        info.apkUrl,
        savePath,
        cancelToken: cancelToken,
        onReceiveProgress: onProgress,
        options: Options(
          followRedirects: true,
          receiveTimeout: const Duration(seconds: 300),
        ),
      );

      return savePath;
    } catch (e) {
      debugPrint('Download APK error: $e');
      return null;
    }
  }

  Future<bool> installApk(String path) async {
    try {
      final result = await OpenFilex.open(path);
      return result.type == ResultType.done;
    } catch (e) {
      debugPrint('Install APK error: $e');
      return false;
    }
  }

  Future<void> cleanOldApks() async {
    try {
      final dir = await getApplicationDocumentsDirectory();
      final downloadDir = Directory(p.join(dir.path, 'makaw_updates'));
      if (await downloadDir.exists()) {
        final files = await downloadDir.list().toList();
        for (final f in files) {
          if (f is File && f.path.endsWith('.apk')) {
            await f.delete();
          }
        }
      }
    } catch (_) {}
  }
}
