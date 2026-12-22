import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';

enum MediaAccessKind { music, video, photos }

/// Resolve only the permissions appropriate to the explicit library action.
abstract final class AndroidMediaAccess {
  static const _system = MethodChannel('com.hexadigitall.makaw/system');

  static List<Permission> permissionsFor(int sdk, Set<MediaAccessKind> kinds) {
    if (kinds.isEmpty) return const [];
    if (sdk < 33) return const [Permission.storage];
    return [
      if (kinds.contains(MediaAccessKind.music)) Permission.audio,
      if (kinds.contains(MediaAccessKind.video)) Permission.videos,
      if (kinds.contains(MediaAccessKind.photos)) Permission.photos,
    ];
  }

  /// Returns the kinds available after a deliberate user request. The OS may
  /// return a limited visual-media grant, which allows a scan of those items only.
  static Future<Set<MediaAccessKind>> request(
    Set<MediaAccessKind> kinds,
  ) async {
    final sdk = await _system.invokeMethod<int>('getAndroidSdkInt');
    if (sdk == null) return {};
    final permissions = permissionsFor(sdk, kinds);
    final existing = <Permission, PermissionStatus>{};
    final missing = <Permission>[];
    for (final permission in permissions) {
      final status = await permission.status;
      existing[permission] = status;
      if (status.isDenied) missing.add(permission);
    }
    if (missing.isNotEmpty) existing.addAll(await missing.request());
    return kinds.where((kind) {
      final status = existing[permissionsFor(sdk, {kind}).single];
      return status?.isGranted == true || status?.isLimited == true;
    }).toSet();
  }

  /// Status-only availability (never shows a permission dialog): kinds
  /// whose permission is already granted or limited. Used by silent
  /// background scans when a library page opens; explicit user actions
  /// (refresh buttons) use [request] instead.
  static Future<Set<MediaAccessKind>> grantedOnly(
    Set<MediaAccessKind> kinds,
  ) async {
    final int? sdk;
    try {
      sdk = await _system.invokeMethod<int>('getAndroidSdkInt');
    } catch (_) {
      return {};
    }
    if (sdk == null) return {};
    final result = <MediaAccessKind>{};
    for (final kind in kinds) {
      final permission = permissionsFor(sdk, {kind}).single;
      final status = await permission.status;
      if (status.isGranted || status.isLimited) result.add(kind);
    }
    return result;
  }
}
