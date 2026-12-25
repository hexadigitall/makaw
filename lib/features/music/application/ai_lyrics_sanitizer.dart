import '../../../core/storage/lrc_storage_service.dart';

/// Sanitizes raw AI-generated LRC output into deterministic, monotonic,
/// duration-bounded [LrcLine] entries ready for the Lyrics Creator Studio.
class AiLyricsSanitizer {
  AiLyricsSanitizer._();

  static final RegExp _lrcTagRegex = RegExp(r'^\[(\d{1,3}):(\d{2})(?:[\.:](\d{1,3}))?\](.*)$');
  static final RegExp _metaTagRegex = RegExp(
    r'^\[(ti|ar|al|by|length|offset|re|ve):.*\]$',
    caseSensitive: false,
  );
  static const Duration _monotonicNudge = Duration(milliseconds: 100);
  static const int maxConsecutiveRepeats = 6;

  /// Parses raw model output, strips markdown fences/preambles/metadata,
  /// enforces monotonic timestamps, clamps to [trackDuration], and caps
  /// hallucinated repetitive loops.
  static ({List<LrcLine> lines, List<String> warnings}) sanitize(
    String rawOutput, {
    Duration? trackDuration,
  }) {
    final warnings = <String>[];
    final maxMs = (trackDuration != null && trackDuration.inMilliseconds > 0)
        ? trackDuration.inMilliseconds
        : null;

    final cleaned = rawOutput
        .replaceAll(RegExp(r'```[a-zA-Z0-9_-]*'), '')
        .replaceAll('```', '');

    final parsed = <LrcLine>[];
    var skippedUntagged = 0;

    for (final rawLine in cleaned.split(RegExp(r'\r?\n'))) {
      final line = rawLine.trim();
      if (line.isEmpty || _metaTagRegex.hasMatch(line)) continue;

      final match = _lrcTagRegex.firstMatch(line);
      if (match == null) {
        skippedUntagged++;
        continue;
      }

      final min = int.tryParse(match.group(1) ?? '0') ?? 0;
      final sec = int.tryParse(match.group(2) ?? '0') ?? 0;
      final fracRaw = match.group(3) ?? '0';
      final ms = int.tryParse(fracRaw.padRight(3, '0').substring(0, 3)) ?? 0;
      // Strip URL tokens from the lyric text (Windows parity): hallucinated
      // source links must not become sung lines, but the rest of the line
      // stays. Lines that were pure URLs drop out via the empty check below.
      final lyricText = (match.group(4) ?? '')
          .replaceAll(RegExp(r'\b(?:https?://|www\.)\S+', caseSensitive: false), '')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      if (lyricText.isEmpty) continue;

      var totalMs = min * 60000 + sec * 1000 + ms;
      if (totalMs < 0) totalMs = 0;
      if (maxMs != null && totalMs > maxMs) {
        totalMs = maxMs;
      }
      parsed.add(LrcLine(Duration(milliseconds: totalMs), lyricText));
    }

    if (skippedUntagged > 0 && parsed.isNotEmpty) {
      warnings.add('Ignored $skippedUntagged non-timestamped helper lines.');
    }

    // Deduplicate runaway hallucinated consecutive repeats and enforce monotonic timing.
    final result = <LrcLine>[];
    var repeatCount = 0;
    var lastTextNorm = '';
    var nudgedOrder = false;

    for (final item in parsed) {
      final norm = item.text.toLowerCase();
      if (norm == lastTextNorm) {
        repeatCount++;
        if (repeatCount >= maxConsecutiveRepeats) {
          continue;
        }
      } else {
        lastTextNorm = norm;
        repeatCount = 1;
      }

      var ms = item.time.inMilliseconds;
      if (result.isNotEmpty && ms < result.last.time.inMilliseconds) {
        ms = result.last.time.inMilliseconds + _monotonicNudge.inMilliseconds;
        if (maxMs != null && ms > maxMs) {
          ms = maxMs;
        }
        nudgedOrder = true;
      }
      result.add(LrcLine(Duration(milliseconds: ms), item.text));
    }

    if (nudgedOrder) {
      warnings.add('Adjusted out-of-order timestamps to stay monotonic.');
    }
    if (result.length < parsed.length) {
      warnings.add('Collapsed excessive consecutive repeated lines.');
    }

    return (lines: result, warnings: warnings);
  }

  /// Applies a global timing offset [delta] across all [lines], clamping each
  /// timestamp between `0` and [maxDuration] (when positive).
  static List<LrcLine> shiftTimestamps(
    List<LrcLine> lines,
    Duration delta, {
    Duration? maxDuration,
  }) {
    final capMs = (maxDuration != null && maxDuration.inMilliseconds > 0)
        ? maxDuration.inMilliseconds
        : 99999999;
    final shiftMs = delta.inMilliseconds;
    return lines
        .map(
          (line) => LrcLine(
            Duration(milliseconds: (line.time.inMilliseconds + shiftMs).clamp(0, capMs)),
            line.text,
          ),
        )
        .toList();
  }
}
