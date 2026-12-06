import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../../../../core/platform/file_exclusion_filter.dart';

/// Serializable playback continuity state for a single track or video (`CN0`).
class MediaProgressRecord {
  final String mediaKey;
  final String kind;
  final int positionMs;
  final int durationMs;
  final bool completed;
  final int updatedAtMs;

  const MediaProgressRecord({
    required this.mediaKey,
    required this.kind,
    required this.positionMs,
    required this.durationMs,
    required this.completed,
    required this.updatedAtMs,
  });

  Map<String, dynamic> toJson() => {
        'mediaKey': mediaKey,
        'kind': kind,
        'positionMs': positionMs,
        'durationMs': durationMs,
        'completed': completed,
        'updatedAtMs': updatedAtMs,
      };

  factory MediaProgressRecord.fromJson(Map<String, dynamic> j) =>
      MediaProgressRecord(
        mediaKey: (j['mediaKey'] as String?) ?? '',
        kind: (j['kind'] as String?) ?? 'video',
        positionMs: (j['positionMs'] as num?)?.toInt() ?? 0,
        durationMs: (j['durationMs'] as num?)?.toInt() ?? 0,
        completed: (j['completed'] as bool?) ?? false,
        updatedAtMs: (j['updatedAtMs'] as num?)?.toInt() ?? 0,
      );
}

/// Synchronizable snapshot of non-private media playback progress (`CN0`).
class MediaProgressSyncPayload {
  final String deviceName;
  final int updatedAtMs;
  final Map<String, MediaProgressRecord> entries;

  const MediaProgressSyncPayload({
    required this.deviceName,
    required this.updatedAtMs,
    required this.entries,
  });

  Map<String, dynamic> toJson() => {
        'deviceName': deviceName,
        'updatedAtMs': updatedAtMs,
        'entries': {
          for (final e in entries.entries) e.key: e.value.toJson(),
        },
      };

  factory MediaProgressSyncPayload.fromJson(Map<String, dynamic> j) {
    final rawMap = j['entries'];
    final parsed = <String, MediaProgressRecord>{};
    if (rawMap is Map) {
      for (final e in rawMap.entries) {
        if (e.key is String && e.value is Map) {
          final rec = MediaProgressRecord.fromJson(
            Map<String, dynamic>.from(e.value as Map),
          );
          if (rec.mediaKey.isNotEmpty) {
            parsed[e.key as String] = rec;
          }
        }
      }
    }
    return MediaProgressSyncPayload(
      deviceName: (j['deviceName'] as String?) ?? 'Makaw Device',
      updatedAtMs: (j['updatedAtMs'] as num?)?.toInt() ?? 0,
      entries: Map.unmodifiable(parsed),
    );
  }
}

/// Conflict-free last-write-wins merger with hard privacy/credential filtering.
class MediaProgressMerger {
  MediaProgressMerger._();

  static final RegExp _privateMediaNamePrefix = RegExp(
    r'^(?:xnx|xnxx|xvideos|pornhub)(?:\b|[_\-.]|$)',
    caseSensitive: false,
  );

  static bool isPrivateOrExcludedKey(String key) {
    final clean = key.trim();
    if (clean.isEmpty) return true;
    if (FileExclusionFilter.shouldExclude(clean) ||
        FileExclusionFilter.isPrivateManagedPath(clean) ||
        FileExclusionFilter.isTrashManagedPath(clean)) {
      return true;
    }
    final normalized = clean.replaceAll('\\', '/').toLowerCase();
    for (final segment in normalized.split('/')) {
      if (segment == 'private') return true;
    }
    final base = p.basename(clean);
    if (_privateMediaNamePrefix.hasMatch(base)) {
      return true;
    }
    return false;
  }

  static MediaProgressSyncPayload merge(
    MediaProgressSyncPayload local,
    MediaProgressSyncPayload remote,
  ) {
    final merged = <String, MediaProgressRecord>{};

    void absorb(MediaProgressSyncPayload source) {
      for (final entry in source.entries.entries) {
        final key = entry.key;
        final rec = entry.value;
        if (isPrivateOrExcludedKey(key) || isPrivateOrExcludedKey(rec.mediaKey)) {
          continue;
        }
        final existing = merged[key];
        if (existing == null) {
          merged[key] = rec;
          continue;
        }
        if (rec.updatedAtMs > existing.updatedAtMs) {
          merged[key] = rec;
        } else if (rec.updatedAtMs == existing.updatedAtMs) {
          if (rec.completed && !existing.completed) {
            merged[key] = rec;
          } else if (rec.completed == existing.completed &&
              rec.positionMs > existing.positionMs) {
            merged[key] = rec;
          }
        }
      }
    }

    absorb(local);
    absorb(remote);

    final latestTs = merged.values.fold<int>(
      local.updatedAtMs > remote.updatedAtMs
          ? local.updatedAtMs
          : remote.updatedAtMs,
      (best, r) => r.updatedAtMs > best ? r.updatedAtMs : best,
    );

    return MediaProgressSyncPayload(
      deviceName: remote.updatedAtMs > local.updatedAtMs
          ? remote.deviceName
          : local.deviceName,
      updatedAtMs: latestTs,
      entries: Map.unmodifiable(merged),
    );
  }
}

/// Strict HTTP `Range` header parser for LAN streaming (`CN0`).
class RangeHeaderParser {
  RangeHeaderParser._();

  static ({int start, int end})? parse(String? header, int fileLength) {
    if (header == null || fileLength <= 0) return null;
    final clean = header.trim();
    if (!clean.toLowerCase().startsWith('bytes=') || clean.contains(',')) {
      return null;
    }
    final spec = clean.substring(6).trim();
    final dashIdx = spec.indexOf('-');
    if (dashIdx < 0) return null;
    final left = spec.substring(0, dashIdx).trim();
    final right = spec.substring(dashIdx + 1).trim();

    if (left.isEmpty && right.isEmpty) return null;

    if (left.isEmpty) {
      final suffixLen = int.tryParse(right);
      if (suffixLen == null || suffixLen <= 0) return null;
      final start = (fileLength - suffixLen).clamp(0, fileLength - 1);
      return (start: start, end: fileLength - 1);
    }

    final start = int.tryParse(left);
    if (start == null || start < 0 || start >= fileLength) return null;

    if (right.isEmpty) {
      return (start: start, end: fileLength - 1);
    }

    final rawEnd = int.tryParse(right);
    if (rawEnd == null || rawEnd < start) return null;
    final clampedEnd = rawEnd >= fileLength ? fileLength - 1 : rawEnd;
    return (start: start, end: clampedEnd);
  }
}

/// Computes lowercase hex SHA-256 of [file] using streaming I/O.
Future<String> sha256File(File file) async {
  final digest = await sha256.bind(file.openRead()).first;
  return digest.toString();
}

/// Encodes pretty or compact JSON string cleanly (helper used by LAN endpoints).
String encodeContinuityJson(MediaProgressSyncPayload payload) =>
    jsonEncode(payload.toJson());
