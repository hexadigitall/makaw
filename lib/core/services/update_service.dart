import 'dart:async';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as p;

enum ApkInstallStatus { started, needsPermission, failed }

class _DigestSink implements Sink<Digest> {
  Digest? value;
  @override
  void add(Digest data) => value = data;
  @override
  void close() {}
}

class UpdateInfo {
  final int versionCode;
  final String versionName;
  final String apkUrl;
  final String releaseNotes;
  final bool mandatory;
  final String? sha256Url;
  final String? apkFilename;
  final int? apkSizeBytes;

  UpdateInfo({
    required this.versionCode,
    required this.versionName,
    required this.apkUrl,
    this.releaseNotes = '',
    this.mandatory = false,
    this.sha256Url,
    this.apkFilename,
    this.apkSizeBytes,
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
  String? lastDownloadError;
  @visibleForTesting
  Directory? debugDownloadRootOverride;
  static const MethodChannel _appUpdateChannel =
      MethodChannel('com.hexadigitall.makaw/app_update');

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

  Future<String> getPrimaryAbi() async {
    if (kIsWeb || !Platform.isAndroid) return 'arm64-v8a';
    try {
      final abi = await _appUpdateChannel.invokeMethod<String>('getPrimaryAbi');
      if (abi == 'armeabi-v7a' || abi == 'x86_64' || abi == 'arm64-v8a') {
        return abi!;
      }
    } catch (_) {}
    return 'arm64-v8a';
  }

  Future<bool> canInstallPackages() async {
    if (kIsWeb || !Platform.isAndroid) return true;
    try {
      final allowed =
          await _appUpdateChannel.invokeMethod<bool>('canInstallPackages');
      return allowed ?? true;
    } catch (_) {
      return true;
    }
  }

  Future<UpdateCheckResponse> checkForUpdate() async {
    final info = await packageInfo;
    final currentVersion = info.version;
    final currentBuild = int.tryParse(info.buildNumber) ?? 0;
    final abi = await getPrimaryAbi();

    // 1. Primary: GitHub API (gives full asset list + SHA256.txt + release notes).
    final apiResult =
        await _checkViaApi(currentVersion, currentBuild, preferredAbi: abi);
    if (apiResult.result != UpdateCheckResult.error) {
      return apiResult;
    }

    // 2. Fallback: parse the Atom feed (no API quota) for the latest tag,
    //    then build the ABI-matched APK download URL deterministically.
    final fallback =
        await _checkViaAtom(currentVersion, currentBuild, preferredAbi: abi);
    return fallback;
  }

  Future<UpdateCheckResponse> _checkViaApi(
    String currentVersion,
    int currentBuild, {
    String preferredAbi = 'arm64-v8a',
  }) async {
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
      return _parseGitHubRelease(
        data,
        currentVersion,
        currentBuild,
        preferredAbi: preferredAbi,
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

  Future<UpdateCheckResponse> _checkViaAtom(
    String currentVersion,
    int currentBuild, {
    String preferredAbi = 'arm64-v8a',
  }) async {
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
      final apkFilename = 'makaw-v$remoteVersion-$preferredAbi.apk';
      final apkUrl =
          'https://github.com/$repoOwner/$repoName/releases/download/$tag/$apkFilename';
      final shaUrl =
          'https://github.com/$repoOwner/$repoName/releases/download/$tag/SHA256.txt';

      return UpdateCheckResponse(
        result: UpdateCheckResult.available,
        info: UpdateInfo(
          versionCode: remoteBuild > 0 ? remoteBuild : currentBuild + 1,
          versionName: remoteVersion,
          apkUrl: apkUrl,
          apkFilename: apkFilename,
          sha256Url: shaUrl,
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
    int currentBuild, {
    String preferredAbi = 'arm64-v8a',
  }) =>
      _parseGitHubRelease(
        data,
        currentVersion,
        currentBuild,
        preferredAbi: preferredAbi,
      );

  UpdateCheckResponse _parseGitHubRelease(
    Map<String, dynamic> data,
    String currentVersion,
    int currentBuild, {
    String preferredAbi = 'arm64-v8a',
  }) {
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

    String? brandedAbiUrl;
    String? brandedAbiName;
    int? brandedAbiSize;
    String? abiUrl;
    String? abiName;
    int? abiSize;
    String? universalUrl;
    String? universalName;
    int? universalSize;
    String? anyApkUrl;
    String? anyApkName;
    int? anyApkSize;
    String? sha256Url;

    final targetAbiLower = preferredAbi.toLowerCase();
    for (final asset in assets) {
      if (asset is! Map) continue;
      final name = asset['name'] as String? ?? '';
      final url = asset['browser_download_url'] as String?;
      if (url == null || url.isEmpty) continue;
      final lower = name.toLowerCase();
      if (lower == 'sha256.txt') {
        sha256Url = url;
        continue;
      }
      if (!lower.endsWith('.apk')) continue;
      final size = asset['size'] is int
          ? asset['size'] as int
          : int.tryParse(asset['size']?.toString() ?? '');

      if (lower.startsWith('makaw-') && lower.contains(targetAbiLower)) {
        brandedAbiUrl = url;
        brandedAbiName = name;
        brandedAbiSize = size;
      } else if (lower.contains(targetAbiLower) && abiUrl == null) {
        abiUrl = url;
        abiName = name;
        abiSize = size;
      } else if (lower.contains('universal') && universalUrl == null) {
        universalUrl = url;
        universalName = name;
        universalSize = size;
      } else if (anyApkUrl == null) {
        anyApkUrl = url;
        anyApkName = name;
        anyApkSize = size;
      }
    }

    final apkUrl = brandedAbiUrl ?? abiUrl ?? universalUrl ?? anyApkUrl;
    final apkFilename =
        brandedAbiName ?? abiName ?? universalName ?? anyApkName;
    final apkSizeBytes =
        brandedAbiSize ?? abiSize ?? universalSize ?? anyApkSize;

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
        apkFilename: apkFilename,
        apkSizeBytes: apkSizeBytes,
        sha256Url: sha256Url,
        releaseNotes: body,
      ),
    );
  }

  /// Extracts a lowercase 64-char SHA-256 hex digest for [filename] from `SHA256.txt`.
  static String? parseSha256ForAsset(String sha256Txt, String filename) {
    final target = p.basename(filename).toLowerCase();
    for (final rawLine in sha256Txt.split(RegExp(r'\r?\n'))) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;
      final m = RegExp(r'^([a-fA-F0-9]{64})\s+\*?(.+)$').firstMatch(line);
      if (m == null) continue;
      final hash = m.group(1)!.toLowerCase();
      final assetName = p.basename(m.group(2)!.trim()).toLowerCase();
      if (assetName == target) return hash;
    }
    return null;
  }

  static Future<String> computeFileSha256(File file) async {
    final sink = _DigestSink();
    final input = sha256.startChunkedConversion(sink);
    await for (final chunk in file.openRead()) {
      input.add(chunk);
    }
    input.close();
    return sink.value.toString().toLowerCase();
  }

  Future<String?> downloadApk(
    UpdateInfo info, {
    void Function(int received, int total)? onProgress,
    CancelToken? cancelToken,
  }) async {
    lastDownloadError = null;
    try {
      // Cache dir aligns directly with `<cache-path name="cache" path="." />`
      // in Android FileProvider so PackageInstaller receives a grantable URI.
      final cacheDir = debugDownloadRootOverride ?? await getTemporaryDirectory();
      final downloadDir = Directory(p.join(cacheDir.path, 'makaw_updates'));
      await downloadDir.create(recursive: true);

      final safeVersion = normalizeVersionTag(info.versionName);
      final parsedUri = Uri.tryParse(info.apkUrl);
      final urlBasename =
          (parsedUri != null && parsedUri.pathSegments.isNotEmpty)
              ? parsedUri.pathSegments.last
              : '';
      final filename = info.apkFilename ??
          (urlBasename.toLowerCase().endsWith('.apk')
              ? urlBasename
              : 'makaw-v$safeVersion-arm64-v8a.apk');
      final savePath = p.join(downloadDir.path, filename);
      final partPath = '$savePath.part';

      await cleanOldApks(keepPath: savePath);

      final cachedFile = File(savePath);
      if (await cachedFile.exists() && await cachedFile.length() > 0) {
        final ok = await _verifyApkSha256IfAvailable(cachedFile, info, filename);
        if (ok) return savePath;
        await cachedFile.delete();
      }

      final partFile = File(partPath);
      if (await partFile.exists()) {
        await partFile.delete();
      }

      await _dio.download(
        info.apkUrl,
        partPath,
        cancelToken: cancelToken,
        onReceiveProgress: onProgress,
        options: Options(
          followRedirects: true,
          receiveTimeout: const Duration(seconds: 300),
        ),
      );

      if (!await partFile.exists() || await partFile.length() <= 0) {
        lastDownloadError = 'Downloaded APK was empty';
        if (await partFile.exists()) await partFile.delete();
        return null;
      }

      final checksumOk = await _verifyApkSha256IfAvailable(partFile, info, filename);
      if (!checksumOk) {
        if (await partFile.exists()) await partFile.delete();
        lastDownloadError ??= 'APK checksum verification failed';
        return null;
      }

      if (await cachedFile.exists()) {
        await cachedFile.delete();
      }
      await partFile.rename(savePath);
      return savePath;
    } on DioException catch (e) {
      if (CancelToken.isCancel(e)) {
        lastDownloadError = 'Download cancelled';
      } else {
        lastDownloadError = e.message ?? 'Download error';
      }
      debugPrint('Download APK error: $e');
      return null;
    } catch (e) {
      lastDownloadError = e.toString();
      debugPrint('Download APK error: $e');
      return null;
    }
  }

  Future<bool> _verifyApkSha256IfAvailable(
    File file,
    UpdateInfo info,
    String filename,
  ) async {
    final shaUrl = info.sha256Url;
    if (shaUrl == null || shaUrl.isEmpty) return true;
    try {
      final resp = await _dio.get<String>(
        shaUrl,
        options: Options(
          responseType: ResponseType.plain,
          receiveTimeout: const Duration(seconds: 15),
          followRedirects: true,
        ),
      );
      if (resp.statusCode != 200 || resp.data == null) return true;
      final expected = parseSha256ForAsset(resp.data!, filename);
      if (expected == null) return true;
      final actual = await computeFileSha256(file);
      if (actual != expected) {
        lastDownloadError = 'SHA-256 mismatch (expected $expected, got $actual)';
        return false;
      }
      return true;
    } catch (_) {
      // Soft-skip if SHA256.txt isn't attached on legacy releases.
      return true;
    }
  }

  Future<ApkInstallStatus> installApkWithStatus(String path) async {
    if (!kIsWeb && Platform.isAndroid) {
      try {
        final raw = await _appUpdateChannel.invokeMapMethod<String, dynamic>(
          'installApk',
          {'path': path},
        );
        final status = raw?['status']?.toString();
        if (status == 'started') return ApkInstallStatus.started;
        if (status == 'needs_permission') {
          return ApkInstallStatus.needsPermission;
        }
        lastDownloadError = raw?['message']?.toString() ?? 'Install failed';
        return ApkInstallStatus.failed;
      } catch (e) {
        lastDownloadError = e.toString();
        return ApkInstallStatus.failed;
      }
    }
    try {
      final result = await OpenFilex.open(path);
      return result.type == ResultType.done
          ? ApkInstallStatus.started
          : ApkInstallStatus.failed;
    } catch (e) {
      debugPrint('Install APK error: $e');
      return ApkInstallStatus.failed;
    }
  }

  Future<bool> installApk(String path) async =>
      await installApkWithStatus(path) == ApkInstallStatus.started;

  Future<void> cleanOldApks({String? keepPath}) async {
    try {
      final roots = <Directory>[];
      if (debugDownloadRootOverride != null) {
        roots.add(Directory(p.join(debugDownloadRootOverride!.path, 'makaw_updates')));
      } else {
        try {
          roots.add(Directory(p.join((await getTemporaryDirectory()).path, 'makaw_updates')));
        } catch (_) {}
        try {
          roots.add(Directory(p.join((await getApplicationDocumentsDirectory()).path, 'makaw_updates')));
        } catch (_) {}
      }

      for (final downloadDir in roots) {
        if (!await downloadDir.exists()) continue;
        final files = await downloadDir.list().toList();
        for (final f in files) {
          if (f is File &&
              (f.path.endsWith('.apk') || f.path.endsWith('.part')) &&
              f.path != keepPath) {
            await f.delete();
          }
        }
      }
    } catch (_) {}
  }
}
