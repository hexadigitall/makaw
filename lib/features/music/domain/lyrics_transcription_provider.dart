import '../../../core/storage/lrc_storage_service.dart';

/// Supported AI-assisted lyric drafting modes inside Lyrics Creator Studio.
enum AiLyricsMode {
  /// Listen to the track and transcribe lines + timestamps from scratch.
  transcribeAndSync,

  /// Align user-supplied lyric lines against the actual audio track timing.
  alignExistingText,
}

/// Request payload passed to a [LyricsTranscriptionProvider].
class AiLyricsRequest {
  final String songPath;
  final String title;
  final String artist;
  final Duration? duration;
  final AiLyricsMode mode;
  final String? existingLyricsText;

  const AiLyricsRequest({
    required this.songPath,
    required this.title,
    required this.artist,
    this.duration,
    this.mode = AiLyricsMode.transcribeAndSync,
    this.existingLyricsText,
  });
}

/// Structured, sanitized result returned by a [LyricsTranscriptionProvider].
class AiLyricsResult {
  final List<LrcLine> lines;
  final String modelUsed;
  final List<String> warnings;

  const AiLyricsResult({
    required this.lines,
    required this.modelUsed,
    this.warnings = const [],
  });
}

/// Domain exception for AI lyrics generation failures.
class AiLyricsException implements Exception {
  final String message;
  final bool isAuthError;
  final bool isPrivateBlocked;

  const AiLyricsException(
    this.message, {
    this.isAuthError = false,
    this.isPrivateBlocked = false,
  });

  @override
  String toString() => message;
}

/// Contract for audio-grounded lyrics transcription & timestamp alignment
/// (implemented by cloud Gemini now and swappable local engines later).
abstract class LyricsTranscriptionProvider {
  String get id;

  Future<AiLyricsResult> generateLyrics(
    AiLyricsRequest request, {
    void Function(String status)? onStatus,
  });
}
