import 'dart:io';

import 'package:path/path.dart' as p;

import '../../application/video_library_organizer.dart';

/// Resolves poster artwork for series/movie virtual folders.
///
/// Search order: cover episode directory → series root (its parent) →
/// season subfolders under the series root. File names prefer
/// poster/folder/cover/backdrop (via [VideoLibraryOrganizer]), then
/// fanart, then a file named after the series itself. All probing is
/// bounded, synchronous, and failure-tolerant (returns null).
class SeriesArtResolver {
  SeriesArtResolver._();

  static const _imageExts = ['.jpg', '.jpeg', '.png', '.webp'];

  static String? findSidecarPoster({
    required String coverFilePath,
    required String seriesTitle,
  }) {
    try {
      final coverDir = p.dirname(coverFilePath);
      final parentDir = p.dirname(coverDir);
      final dirs = <String>{coverDir};
      if (parentDir.isNotEmpty && parentDir != coverDir) {
        dirs.add(parentDir);
        final parent = Directory(parentDir);
        if (parent.existsSync()) {
          for (final entity in parent.listSync(followLinks: false)) {
            if (entity is Directory &&
                _looksLikeSeasonDir(p.basename(entity.path))) {
              dirs.add(entity.path);
            }
          }
        }
      }
      for (final dir in dirs) {
        final hit = _pickInDir(dir, seriesTitle);
        if (hit != null) return hit;
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  static bool _looksLikeSeasonDir(String name) {
    final n = name.trim().toLowerCase();
    if (n.startsWith('season')) return true;
    if (n.length >= 2 && n.length <= 4 && n.startsWith('s')) {
      return int.tryParse(n.substring(1)) != null;
    }
    return false;
  }

  static String? _pickInDir(String dirPath, String seriesTitle) {
    final dir = Directory(dirPath);
    if (!dir.existsSync()) return null;
    final names = dir
        .listSync(followLinks: false)
        .whereType<File>()
        .map((e) => p.basename(e.path))
        .toList();
    final picked = VideoLibraryOrganizer.pickFolderPosterFile(names);
    if (picked != null) return p.join(dirPath, picked);
    final byLower = {for (final n in names) n.toLowerCase(): n};
    final stems = <String>[
      'fanart',
      seriesTitle.trim().toLowerCase(),
    ];
    for (final stem in stems) {
      if (stem.isEmpty) continue;
      for (final ext in _imageExts) {
        final hit = byLower['$stem$ext'];
        if (hit != null) return p.join(dirPath, hit);
      }
    }
    return null;
  }

  /// One/two-letter monogram for generated series art, e.g. "The Daily
  /// Show" → "TD", "Cupertino" → "C".
  static String initialsFor(String title) {
    final words = title
        .trim()
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty && _startsAlphanumeric(w))
        .toList();
    if (words.isEmpty) return '?';
    if (words.length == 1) return words.first[0].toUpperCase();
    return (words[0][0] + words[1][0]).toUpperCase();
  }

  static bool _startsAlphanumeric(String w) {
    final c = w.codeUnitAt(0);
    return (c >= 48 && c <= 57) || (c >= 65 && c <= 90) || (c >= 97 && c <= 122);
  }

  /// Stable palette slot (0–7) for generated series art gradients.
  static int paletteIndexFor(String title) {
    var h = 0;
    for (final c in title.trim().toLowerCase().codeUnits) {
      h = (h * 31 + c) & 0x7fffffff;
    }
    return h % 8;
  }
}
