import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:archive/archive.dart';

/// A single timed subtitle cue parsed from SRT, VTT, ASS/SSA, or SUB files.
class SubtitleLine {
  final Duration start;
  final Duration end;
  final String text;

  const SubtitleLine(this.start, this.end, this.text);
}

/// Discovered local sidecar subtitle file and its parsed cues.
class SubtitleSidecarMatch {
  final String path;
  final List<SubtitleLine> lines;

  const SubtitleSidecarMatch({
    required this.path,
    required this.lines,
  });
}

/// Decodes raw subtitle bytes, automatically gunzipping gzipped payloads and
/// handling UTF-16 LE/BE BOMs before falling back to tolerant UTF-8.
String decodeSubtitleBytes(List<int> bytes) {
  var payload = bytes;
  // Auto-decompress gzip-encoded subtitle downloads (common on OpenSubtitles).
  if (bytes.length >= 2 && bytes[0] == 0x1F && bytes[1] == 0x8B) {
    try {
      payload = GZipDecoder().decodeBytes(bytes);
    } catch (_) {}
  } else if (bytes.length >= 2 && bytes[0] == 0x50 && bytes[1] == 0x4B) {
    // Auto-extract .zip archives containing .srt / .vtt / .ass / .ssa / .sub.
    try {
      final archive = ZipDecoder().decodeBytes(bytes);
      const exts = ['.srt', '.vtt', '.ass', '.ssa', '.sub'];
      ArchiveFile? picked;
      for (final file in archive.files) {
        if (!file.isFile) continue;
        final lower = file.name.toLowerCase();
        if (exts.any((ext) => lower.endsWith(ext))) {
          picked = file;
          break;
        }
        picked ??= (file.size > 0 ? file : null);
      }
      if (picked != null && picked.size > 0) {
        payload = picked.content;
      }
    } catch (_) {}
  }
  if (payload.length >= 2 && payload[0] == 0xFF && payload[1] == 0xFE) {
    final u = <int>[];
    for (var i = 2; i + 1 < payload.length; i += 2) {
      u.add(payload[i] | (payload[i + 1] << 8));
    }
    return String.fromCharCodes(u);
  }
  if (payload.length >= 2 && payload[0] == 0xFE && payload[1] == 0xFF) {
    final u = <int>[];
    for (var i = 2; i + 1 < payload.length; i += 2) {
      u.add((payload[i] << 8) | payload[i + 1]);
    }
    return String.fromCharCodes(u);
  }
  return utf8.decode(payload, allowMalformed: true);
}

Duration _parseSubTimestamp(String raw) {
  final clean = raw.trim().split(RegExp(r'\s+')).first.replaceAll(',', '.');
  final parts = clean.split(':');
  if (parts.length == 3) {
    final h = int.tryParse(parts[0]) ?? 0;
    final m = int.tryParse(parts[1]) ?? 0;
    final secDouble = double.tryParse(parts[2]) ?? 0.0;
    final msTotal = (secDouble * 1000).round();
    return Duration(hours: h, minutes: m, milliseconds: msTotal);
  }
  if (parts.length == 2) {
    final m = int.tryParse(parts[0]) ?? 0;
    final secDouble = double.tryParse(parts[1]) ?? 0.0;
    return Duration(minutes: m, milliseconds: (secDouble * 1000).round());
  }
  return Duration.zero;
}

String _cleanSubtitleText(String s) => s
    .replaceAll(r'\N', '\n')
    .replaceAll(r'\n', '\n')
    .replaceAll(RegExp(r'\{[^}]*\}'), '')
    .replaceAll(RegExp(r'<[^>]+>'), '')
    .replaceAll('&nbsp;', ' ')
    .replaceAll('&amp;', '&')
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .trim();

/// Parses SRT, WebVTT, ASS/SSA, and MicroDVD (.sub) subtitle payloads cleanly.
List<SubtitleLine> parseSubtitleContent(String raw, {String? filePath}) {
  var data = raw.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  if (data.startsWith('\uFEFF')) data = data.substring(1);
  final lowerPath = (filePath ?? '').toLowerCase();
  final entries = <SubtitleLine>[];

  // 1. ASS / SSA format
  if (lowerPath.endsWith('.ass') ||
      lowerPath.endsWith('.ssa') ||
      data.contains('[Events]') ||
      data.contains('Dialogue:')) {
    var startIdx = 1;
    var endIdx = 2;
    var textIdx = 9;
    for (final line in data.split('\n')) {
      final t = line.trim();
      if (t.startsWith('Format:')) {
        final cols =
            t.substring(7).split(',').map((c) => c.trim().toLowerCase()).toList();
        final sI = cols.indexOf('start');
        final eI = cols.indexOf('end');
        final tI = cols.indexOf('text');
        if (sI >= 0) startIdx = sI;
        if (eI >= 0) endIdx = eI;
        if (tI >= 0) textIdx = tI;
      } else if (t.startsWith('Dialogue:')) {
        final rest = t.substring(9).trimLeft();
        final parts = <String>[];
        var pos = 0;
        for (var k = 0; k < textIdx; k++) {
          final comma = rest.indexOf(',', pos);
          if (comma == -1) break;
          parts.add(rest.substring(pos, comma).trim());
          pos = comma + 1;
        }
        parts.add(pos <= rest.length ? rest.substring(pos) : '');
        if (parts.length > textIdx) {
          final start = _parseSubTimestamp(parts[startIdx]);
          final end = _parseSubTimestamp(parts[endIdx]);
          final txt = _cleanSubtitleText(parts[textIdx]);
          if (txt.isNotEmpty && end > start) {
            entries.add(SubtitleLine(start, end, txt));
          }
        }
      }
    }
    if (entries.isNotEmpty) {
      entries.sort((a, b) => a.start.compareTo(b.start));
      return entries;
    }
  }

  // 2. MicroDVD .sub ({startFrame}{endFrame}Text)
  if (lowerPath.endsWith('.sub') ||
      RegExp(r'^\{\d+\}\{\d+\}', multiLine: true).hasMatch(data)) {
    const fps = 23.976;
    for (final line in data.split('\n')) {
      final m = RegExp(r'^\{(\d+)\}\{(\d+)\}(.+)$').firstMatch(line.trim());
      if (m != null) {
        final f1 = int.tryParse(m.group(1)!) ?? 0;
        final f2 = int.tryParse(m.group(2)!) ?? 0;
        final start = Duration(milliseconds: ((f1 / fps) * 1000).round());
        final end = Duration(milliseconds: ((f2 / fps) * 1000).round());
        final txt = _cleanSubtitleText(m.group(3)!.replaceAll('|', '\n'));
        if (txt.isNotEmpty && end > start) {
          entries.add(SubtitleLine(start, end, txt));
        }
      }
    }
    if (entries.isNotEmpty) {
      entries.sort((a, b) => a.start.compareTo(b.start));
      return entries;
    }
  }

  // 3. SRT & WebVTT blocks (tolerates optional cue IDs, MM:SS.mmm, and settings)
  final blocks = data.trim().split(RegExp(r'\n\s*\n'));
  for (final block in blocks) {
    final lines = block.trim().split('\n');
    if (lines.isEmpty) continue;
    final firstUpper = lines.first.trim().toUpperCase();
    if (firstUpper.startsWith('WEBVTT') ||
        firstUpper.startsWith('NOTE') ||
        firstUpper.startsWith('STYLE')) {
      continue;
    }
    final timeIdx = lines.indexWhere((l) => l.contains('-->'));
    if (timeIdx == -1 || timeIdx + 1 >= lines.length) continue;
    final times = lines[timeIdx].trim().split(RegExp(r'\s*-->\s*'));
    if (times.length != 2) continue;
    final start = _parseSubTimestamp(times[0]);
    final end = _parseSubTimestamp(times[1]);
    final text = _cleanSubtitleText(lines.sublist(timeIdx + 1).join('\n'));
    if (text.isNotEmpty && end >= start) {
      entries.add(SubtitleLine(start, end, text));
    }
  }
  entries.sort((a, b) => a.start.compareTo(b.start));
  return entries;
}

/// Start-sorted subtitle index with prefix-max-end bounds so cue lookups stay
/// O(log n) for normal tracks while still returning overlapping cues accurately.
class SubtitleCueIndex {
  static const List<String> extensions = ['.srt', '.vtt', '.ass', '.ssa', '.sub'];

  final List<SubtitleLine> _lines;
  final List<int> _prefixMaxEndMs;

  const SubtitleCueIndex._(this._lines, this._prefixMaxEndMs);

  const SubtitleCueIndex.empty()
      : _lines = const [],
        _prefixMaxEndMs = const [];

  factory SubtitleCueIndex.fromLines(List<SubtitleLine> rawLines) {
    if (rawLines.isEmpty) return const SubtitleCueIndex.empty();
    final sorted = List<SubtitleLine>.from(rawLines)
      ..sort((a, b) {
        final byStart = a.start.compareTo(b.start);
        return byStart != 0 ? byStart : a.end.compareTo(b.end);
      });
    final prefixMax = List<int>.filled(sorted.length, 0);
    var maxEnd = -1;
    for (var i = 0; i < sorted.length; i++) {
      maxEnd = math.max(maxEnd, sorted[i].end.inMilliseconds);
      prefixMax[i] = maxEnd;
    }
    return SubtitleCueIndex._(List.unmodifiable(sorted), prefixMax);
  }

  bool get isEmpty => _lines.isEmpty;
  int get length => _lines.length;
  List<SubtitleLine> get lines => _lines;

  /// Returns active subtitle text at playback [position] adjusted by [offset].
  ///
  /// Binary-searches the rightmost cue whose `start <= position - offset` and
  /// scans backward only while earlier cues could still overlap `adjustedMs`.
  String activeTextAt(
    Duration position, {
    Duration offset = Duration.zero,
  }) {
    if (_lines.isEmpty) return '';
    final adjustedMs = (position - offset).inMilliseconds;
    if (adjustedMs < _lines.first.start.inMilliseconds) return '';

    // Upper bound: rightmost index where _lines[i].start.inMilliseconds <= adjustedMs.
    var lo = 0;
    var hi = _lines.length - 1;
    var right = -1;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      if (_lines[mid].start.inMilliseconds <= adjustedMs) {
        right = mid;
        lo = mid + 1;
      } else {
        hi = mid - 1;
      }
    }
    if (right < 0) return '';

    final activeIndices = <int>[];
    for (var i = right; i >= 0; i--) {
      if (_prefixMaxEndMs[i] < adjustedMs) {
        // No cue in [0..i] can extend to adjustedMs.
        break;
      }
      final cue = _lines[i];
      if (adjustedMs >= cue.start.inMilliseconds &&
          adjustedMs <= cue.end.inMilliseconds) {
        activeIndices.add(i);
      }
    }
    if (activeIndices.isEmpty) return '';
    if (activeIndices.length == 1) return _lines[activeIndices.first].text;

    // Collect in chronological order (oldest start first).
    final buf = StringBuffer();
    for (var k = activeIndices.length - 1; k >= 0; k--) {
      final text = _lines[activeIndices[k]].text;
      if (text.isEmpty) continue;
      if (buf.isNotEmpty) buf.write('\n');
      buf.write(text);
    }
    return buf.toString();
  }

  /// Discovers and parses matching local subtitle sidecar files completely off
  /// synchronous UI file APIs. Returns `null` if no valid sidecar exists.
  static Future<SubtitleSidecarMatch?> loadSidecarAsync(String videoPath) async {
    if (videoPath.isEmpty ||
        videoPath.startsWith('http://') ||
        videoPath.startsWith('https://') ||
        videoPath.startsWith('content://')) {
      return null;
    }

    final base = videoPath.replaceAll(RegExp(r'\.[^.]+$'), '');
    final baseName = base.split('\\').last.split('/').last.toLowerCase();
    final cleanStem = baseName.replaceAll(RegExp(r'[\.\-_]+'), ' ').trim();

    final candidates = <File>[
      for (final ext in extensions) File('$base$ext'),
    ];
    final seenPaths = <String>{for (final f in candidates) f.path};

    try {
      final parentDir = File(videoPath).parent;
      final scanDirs = <Directory>[
        parentDir,
        Directory('${parentDir.path}${Platform.pathSeparator}Subs'),
        Directory('${parentDir.path}${Platform.pathSeparator}Subtitles'),
        Directory('${parentDir.path}${Platform.pathSeparator}subs'),
      ];
      for (final dir in scanDirs) {
        if (!await dir.exists()) continue;
        await for (final entity in dir.list(followLinks: false)) {
          if (entity is! File) continue;
          final fLower = entity.path.toLowerCase();
          if (!extensions.any((e) => fLower.endsWith(e))) continue;
          final fStem = fLower
              .split('\\')
              .last
              .split('/')
              .last
              .replaceAll(RegExp(r'\.[^.]+$'), '');
          final fClean = fStem.replaceAll(RegExp(r'[\.\-_]+'), ' ').trim();
          if (fStem.startsWith(baseName) ||
              fClean.startsWith(cleanStem) ||
              dir.path != parentDir.path) {
            if (seenPaths.add(entity.path)) {
              candidates.add(entity);
            }
          }
        }
      }
    } catch (_) {}

    for (final f in candidates) {
      try {
        if (!await f.exists()) continue;
        final bytes = await f.readAsBytes();
        final raw = decodeSubtitleBytes(bytes);
        final parsed = parseSubtitleContent(raw, filePath: f.path);
        if (parsed.isNotEmpty) {
          return SubtitleSidecarMatch(path: f.path, lines: parsed);
        }
      } catch (_) {}
    }
    return null;
  }
}
