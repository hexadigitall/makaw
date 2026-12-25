import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../core/platform/file_exclusion_filter.dart';
import '../../../ai/data/services/ai_provider_registry.dart';
import '../../../ai/presentation/pages/ai_chat_page.dart';
import '../../application/ai_lyrics_sanitizer.dart';
import '../../domain/lyrics_transcription_provider.dart';

typedef GeminiConfigLoader = Future<({String apiKey, String model})> Function();

/// Audio-grounded Gemini transcription & timestamp alignment provider (`ML3-AI`).
///
/// Supports both inline base64 uploads (`<= inlineThresholdBytes`) and Gemini
/// Files API resumable uploads for larger tracks, always deleting temporary
/// uploaded remote files on completion or error, and enforcing `HM0` private
/// storage isolation before any file I/O or network request.
class GeminiAudioLyricsProvider implements LyricsTranscriptionProvider {
  static const int defaultInlineThresholdBytes = 8 * 1024 * 1024;
  static const int defaultMaxFileSizeBytes = 50 * 1024 * 1024;

  static const List<String> defaultFallbackModels = [
    'gemini-2.5-flash',
    'gemini-3.8-flash',
    'gemini-3.5-flash',
    'gemini-2.0-flash',
  ];

  final http.Client? client;
  final int inlineThresholdBytes;
  final int maxFileSizeBytes;
  final GeminiConfigLoader? configLoader;

  const GeminiAudioLyricsProvider({
    this.client,
    this.inlineThresholdBytes = defaultInlineThresholdBytes,
    this.maxFileSizeBytes = defaultMaxFileSizeBytes,
    this.configLoader,
  });

  @override
  String get id => 'gemini_audio';

  @override
  Future<AiLyricsResult> generateLyrics(
    AiLyricsRequest request, {
    void Function(String status)? onStatus,
  }) async {
    // HM0 fail-closed containment: never upload files inside private storage.
    if (FileExclusionFilter.isPrivateManagedPath(request.songPath)) {
      throw const AiLyricsException(
        'Private or Incognito audio tracks are blocked from cloud upload for privacy.',
        isPrivateBlocked: true,
      );
    }

    final file = File(request.songPath);
    if (!await file.exists()) {
      throw const AiLyricsException('Audio file not found on device.');
    }

    final sizeBytes = await file.length();
    if (sizeBytes <= 0) {
      throw const AiLyricsException('Audio file appears empty.');
    }
    if (sizeBytes > maxFileSizeBytes) {
      final maxMb = (maxFileSizeBytes / (1024 * 1024)).toStringAsFixed(0);
      throw AiLyricsException('Audio file exceeds ${maxMb} MB cloud upload limit.');
    }

    final cfg = await _loadConfig();
    final apiKey = AiChatPage.cleanApiKey(cfg.apiKey);
    if (apiKey.isEmpty) {
      throw const AiLyricsException(
        'No Gemini API key configured. Add one in Settings -> Media & AI -> AI Assistant.',
        isAuthError: true,
      );
    }

    final mimeType = mimeTypeForPath(request.songPath);
    final models = _buildModelQueue(cfg.model);
    final prompt = _buildPrompt(request);

    final ownsClient = client == null;
    final httpClient = client ?? http.Client();
    String? uploadedFileName;

    try {
      Map<String, dynamic> audioPart;
      if (sizeBytes <= inlineThresholdBytes) {
        onStatus?.call('Encoding audio (${_formatMb(sizeBytes)})…');
        final bytes = await file.readAsBytes();
        audioPart = {
          'inline_data': {
            'mime_type': mimeType,
            'data': base64Encode(bytes),
          },
        };
      } else {
        onStatus?.call('Uploading audio via Gemini Files API (${_formatMb(sizeBytes)})…');
        final uploaded = await _resumableUpload(
          httpClient: httpClient,
          apiKey: apiKey,
          file: file,
          sizeBytes: sizeBytes,
          mimeType: mimeType,
          displayName: p.basename(request.songPath),
        );
        uploadedFileName = uploaded.fileName;
        audioPart = {
          'file_data': {
            'mime_type': mimeType,
            'file_uri': uploaded.fileUri,
          },
        };
      }

      String? lastErr;
      for (final model in models) {
        onStatus?.call('Listening & generating synced lyrics ($model)…');
        final uri = Uri.parse(
          'https://generativelanguage.googleapis.com/v1beta/models/$model:generateContent?key=${Uri.encodeQueryComponent(apiKey)}',
        );
        final body = jsonEncode({
          'contents': [
            {
              'role': 'user',
              'parts': [
                {'text': prompt},
                audioPart,
              ],
            },
          ],
          'generationConfig': {
            'temperature': 0.2,
          },
        });

        final res = await httpClient
            .post(uri, headers: {'Content-Type': 'application/json'}, body: body)
            .timeout(const Duration(seconds: 120));

        if (res.statusCode == 200) {
          final decoded = jsonDecode(res.body) as Map<String, dynamic>;
          final text = _extractCandidateText(decoded);
          final sanitized = AiLyricsSanitizer.sanitize(
            text,
            trackDuration: request.duration,
          );
          if (sanitized.lines.isEmpty) {
            throw const AiLyricsException(
              'AI could not detect timestamped vocals in this track. Try aligning existing lyrics or using Live Tap-to-Sync.',
            );
          }
          return AiLyricsResult(
            lines: sanitized.lines,
            modelUsed: model,
            warnings: sanitized.warnings,
          );
        }

        if (res.statusCode == 401 || res.statusCode == 403) {
          throw const AiLyricsException(
            'Gemini API key rejected (HTTP auth error). Check Settings -> Media & AI -> AI Assistant.',
            isAuthError: true,
          );
        }

        lastErr = 'HTTP ${res.statusCode}: ${_extractErrorMessage(res.body)}';
        if (res.statusCode != 404 && res.statusCode != 429 && res.statusCode != 500 && res.statusCode != 503) {
          break;
        }
      }

      throw AiLyricsException(lastErr ?? 'Gemini lyrics generation failed.');
    } finally {
      if (uploadedFileName != null && uploadedFileName.isNotEmpty) {
        await _deleteRemoteFile(httpClient: httpClient, apiKey: apiKey, fileName: uploadedFileName);
      }
      if (ownsClient) {
        httpClient.close();
      }
    }
  }

  Future<({String fileName, String fileUri})> _resumableUpload({
    required http.Client httpClient,
    required String apiKey,
    required File file,
    required int sizeBytes,
    required String mimeType,
    required String displayName,
  }) async {
    final initUri = Uri.parse(
      'https://generativelanguage.googleapis.com/upload/v1beta/files?key=${Uri.encodeQueryComponent(apiKey)}',
    );
    final initRes = await httpClient
        .post(
          initUri,
          headers: {
            'Content-Type': 'application/json',
            'X-Goog-Upload-Protocol': 'resumable',
            'X-Goog-Upload-Command': 'start',
            'X-Goog-Upload-Header-Content-Length': '$sizeBytes',
            'X-Goog-Upload-Header-Content-Type': mimeType,
          },
          body: jsonEncode({
            'file': {'display_name': displayName},
          }),
        )
        .timeout(const Duration(seconds: 30));

    if (initRes.statusCode < 200 || initRes.statusCode >= 300) {
      if (initRes.statusCode == 401 || initRes.statusCode == 403) {
        throw const AiLyricsException(
          'Gemini API key rejected during file upload.',
          isAuthError: true,
        );
      }
      throw AiLyricsException('Upload init failed (HTTP ${initRes.statusCode}).');
    }

    final uploadUrl = initRes.headers['x-goog-upload-url'] ?? initRes.headers['X-Goog-Upload-Url'];
    if (uploadUrl == null || uploadUrl.isEmpty) {
      throw const AiLyricsException('Gemini Files API did not return an upload URL.');
    }

    final bytes = await file.readAsBytes();
    final uploadRes = await httpClient
        .post(
          Uri.parse(uploadUrl),
          headers: {
            'Content-Length': '$sizeBytes',
            'X-Goog-Upload-Offset': '0',
            'X-Goog-Upload-Command': 'upload, finalize',
          },
          body: bytes,
        )
        .timeout(const Duration(seconds: 120));

    if (uploadRes.statusCode < 200 || uploadRes.statusCode >= 300) {
      throw AiLyricsException('Audio upload failed (HTTP ${uploadRes.statusCode}).');
    }

    final payload = jsonDecode(uploadRes.body) as Map<String, dynamic>;
    final fileMap = payload['file'] is Map<String, dynamic>
        ? payload['file'] as Map<String, dynamic>
        : payload;
    final fileName = fileMap['name'] as String? ?? '';
    final fileUri = fileMap['uri'] as String? ?? '';
    if (fileUri.isEmpty) {
      throw const AiLyricsException('Uploaded file metadata missing URI.');
    }

    var state = (fileMap['state'] as String? ?? '').toUpperCase();
    if (state == 'PROCESSING' && fileName.isNotEmpty) {
      final cleanName = fileName.startsWith('files/') ? fileName : 'files/$fileName';
      final pollUri = Uri.parse(
        'https://generativelanguage.googleapis.com/v1beta/$cleanName?key=${Uri.encodeQueryComponent(apiKey)}',
      );
      for (var attempt = 0; attempt < 5 && state == 'PROCESSING'; attempt++) {
        await Future<void>.delayed(const Duration(milliseconds: 1500));
        final pollRes = await httpClient.get(pollUri).timeout(const Duration(seconds: 15));
        if (pollRes.statusCode == 200) {
          final pollPayload = jsonDecode(pollRes.body) as Map<String, dynamic>;
          final pollMap = pollPayload['file'] is Map<String, dynamic>
              ? pollPayload['file'] as Map<String, dynamic>
              : pollPayload;
          state = (pollMap['state'] as String? ?? '').toUpperCase();
          if (state == 'FAILED') {
            throw const AiLyricsException('Uploaded audio could not be processed by Gemini.');
          }
        }
      }
    }

    return (fileName: fileName, fileUri: fileUri);
  }

  Future<void> _deleteRemoteFile({
    required http.Client httpClient,
    required String apiKey,
    required String fileName,
  }) async {
    try {
      final cleanName = fileName.startsWith('files/') ? fileName : 'files/$fileName';
      final deleteUri = Uri.parse(
        'https://generativelanguage.googleapis.com/v1beta/$cleanName?key=${Uri.encodeQueryComponent(apiKey)}',
      );
      await httpClient.delete(deleteUri).timeout(const Duration(seconds: 15));
    } catch (_) {
      // Best-effort remote cleanup must never mask the primary result/error.
    }
  }

  Future<({String apiKey, String model})> _loadConfig() async {
    if (configLoader != null) {
      return configLoader!();
    }
    // Unified AI provider registry first (secure storage; legacy Gemini
    // prefs auto-imported on first load), SharedPreferences as fallback.
    try {
      final registry = AiProviderRegistry(FlutterSecureAiProviderStore());
      final cfg = await registry.load(
        legacyGeminiLoader: () async {
          final prefs = await SharedPreferences.getInstance();
          return (
            apiKey: prefs.getString('gemini_api_key') ?? '',
            model: (prefs.getString('gemini_model') ?? '').trim(),
          );
        },
      );
      final gemini = cfg.activeGemini;
      if (gemini != null && gemini.apiKey.trim().isNotEmpty) {
        return (apiKey: gemini.apiKey, model: gemini.model);
      }
    } catch (_) {}
    final prefs = await SharedPreferences.getInstance();
    final key = prefs.getString('gemini_api_key') ?? '';
    final model = (prefs.getString('gemini_model') ?? '').trim();
    return (apiKey: key, model: model);
  }

  List<String> _buildModelQueue(String configured) {
    final queue = <String>[];
    if (configured.isNotEmpty) {
      queue.add(configured);
    }
    for (final m in defaultFallbackModels) {
      if (!queue.contains(m)) queue.add(m);
    }
    return queue;
  }

  static String mimeTypeForPath(String filePath) {
    switch (p.extension(filePath).toLowerCase()) {
      case '.m4a':
        return 'audio/mp4';
      case '.aac':
        return 'audio/aac';
      case '.wav':
        return 'audio/wav';
      case '.ogg':
        return 'audio/ogg';
      case '.opus':
        return 'audio/opus';
      case '.flac':
        return 'audio/flac';
      case '.webm':
        return 'audio/webm';
      case '.mp3':
      default:
        return 'audio/mpeg';
    }
  }

  String _buildPrompt(AiLyricsRequest request) {
    final trackInfo = 'Track: "${request.title}" by "${request.artist}".';
    final durHint = (request.duration != null && request.duration!.inSeconds > 0)
        ? ' Duration: ${request.duration!.inMinutes}:${(request.duration!.inSeconds % 60).toString().padLeft(2, '0')}.'
        : '';

    if (request.mode == AiLyricsMode.alignExistingText &&
        (request.existingLyricsText?.trim().isNotEmpty ?? false)) {
      return '''
You are a precise audio-to-lyric LRC aligner.
$trackInfo$durHint
Listen carefully to the attached audio and assign accurate [mm:ss.xx] timestamps to the exact lyric lines supplied below.
Rules:
1. Keep the supplied wording intact; do not invent extra verses or commentary.
2. Output ONLY valid LRC lines formatted as [mm:ss.xx]Lyric text — no markdown code fences, headers, or explanations.
3. Keep timestamps strictly increasing and within the song duration.

Supplied lyrics:
${request.existingLyricsText!.trim()}
''';
    }

    return '''
You are a precise audio-to-lyric LRC transcriber.
$trackInfo$durHint
Listen carefully to the vocals in the attached audio and transcribe all sung/spoken lyric lines with accurate [mm:ss.xx] timestamps matching when each line begins.
Rules:
1. Output ONLY valid LRC lines formatted as [mm:ss.xx]Lyric text — no markdown code fences, metadata tags, or explanations.
2. Break naturally at vocal phrasing boundaries (one line per phrase).
3. Keep timestamps strictly increasing and within the song duration. Do not loop a repeated phrase artificially.
''';
  }

  static String _extractCandidateText(Map<String, dynamic> decoded) {
    final candidates = decoded['candidates'];
    if (candidates is! List || candidates.isEmpty) return '';
    final first = candidates.first;
    if (first is! Map<String, dynamic>) return '';
    final content = first['content'];
    if (content is! Map<String, dynamic>) return '';
    final parts = content['parts'];
    if (parts is! List) return '';
    return parts
        .whereType<Map<String, dynamic>>()
        .map((p) => p['text'] as String? ?? '')
        .join('\n');
  }

  static String _extractErrorMessage(String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map<String, dynamic> && decoded['error'] is Map<String, dynamic>) {
        final msg = decoded['error']['message'];
        if (msg is String && msg.isNotEmpty) return msg;
      }
    } catch (_) {}
    return body.length > 140 ? '${body.substring(0, 140)}…' : body;
  }

  static String _formatMb(int bytes) => '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}
