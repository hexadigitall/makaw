import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../../../ai/data/services/ai_provider_registry.dart';

/// Text-transform operations offered by the Jot editor's AI menu.
enum AiTransformKind { summarize, shorten, humanize, proofread }

extension AiTransformKindX on AiTransformKind {
  String get label => switch (this) {
        AiTransformKind.summarize => 'Summarize',
        AiTransformKind.shorten => 'Shorten',
        AiTransformKind.humanize => 'Humanize',
        AiTransformKind.proofread => 'Proofread',
      };
}

typedef AiTextRunner = Future<String> Function(String prompt);

/// Summarize / shorten / humanize / proofread for Jot documents
/// (`AN-PARITY-AITRANSFORM`, Android counterpart of Windows
/// `DocumentAiTransformService`). Transport mirrors the Gemini lyrics
/// provider: shared prefs key/model, REST generateContent, model fallback
/// queue, auth errors surfaced distinctly. The runner is injectable so
/// host tests exercise prompts/routing without network or keys. Results
/// are only ever applied in the editor after explicit user confirmation.
class DocumentAiTransformService {
  DocumentAiTransformService({
    AiTextRunner? runner,
    http.Client? client,
    Future<({String apiKey, String model})> Function()? configLoader,
    Future<AiProviderEntry?> Function()? providerLoader,
  })  : _runner = runner,
        _client = client,
        _configLoader = configLoader,
        _providerLoader = providerLoader;

  /// Hard cap on transformed text; longer selections should be chunked by
  /// the user (the error says so instead of silently truncating).
  static const int maxChars = 20000;

  static const List<String> defaultFallbackModels = [
    'gemini-2.5-flash',
    'gemini-3.8-flash',
    'gemini-3.5-flash',
    'gemini-2.0-flash',
  ];

  final AiTextRunner? _runner;
  final http.Client? _client;
  final Future<({String apiKey, String model})> Function()? _configLoader;
  final Future<AiProviderEntry?> Function()? _providerLoader;

  static String buildPrompt(AiTransformKind kind, String text) {
    final instruction = switch (kind) {
      AiTransformKind.summarize =>
        'Summarize the following text faithfully and concisely. Preserve key facts, names, dates and numbers. Use short paragraphs or bullets when helpful.',
      AiTransformKind.shorten =>
        'Rewrite the following text to be noticeably shorter (roughly half its length) while preserving its meaning, facts and tone.',
      AiTransformKind.humanize =>
        'Rewrite the following text so it reads naturally, as a person would write it, preserving its meaning and facts. Avoid exaggerated adjectives, marketing phrases and repetitive sentence patterns.',
      AiTransformKind.proofread =>
        'Proofread the following text for grammar, spelling and punctuation. Preserve the author\'s voice, meaning and formatting.',
    };
    return '$instruction\n'
        'Return only the rewritten text — no preamble, no explanations, no code fences.\n\n'
        'TEXT:\n$text';
  }

  Future<String> transform(AiTransformKind kind, String text) async {
    final clean = text.trim();
    if (clean.isEmpty) {
      throw StateError('Write or select some text first.');
    }
    if (clean.length > maxChars) {
      throw StateError(
          'That passage is too long for one AI pass (max $maxChars characters). Select a smaller part.');
    }
    final runner = _runner;
    final String raw;
    if (runner != null) {
      raw = await runner(buildPrompt(kind, clean));
    } else {
      // Unified registry: a non-Gemini active provider (Ollama/LM Studio/
      // Groq/OpenRouter/custom) serves transforms over its chat endpoint;
      // Gemini (or no registry) keeps the generateContent path.
      final active = await _loadActiveProvider();
      if (active != null && active.enabled && active.kind != AiProviderKinds.gemini) {
        raw = await _openAiRun(buildPrompt(kind, clean), active);
      } else {
        raw = await _geminiRun(buildPrompt(kind, clean));
      }
    }
    final out = _stripOuterFence(raw.trim());
    if (out.isEmpty) {
      throw StateError('The AI returned no text. Try again.');
    }
    return out;
  }

  static String _stripOuterFence(String text) {
    final lines = text.split('\n');
    if (lines.length >= 2 &&
        lines.first.trim().startsWith('```') &&
        lines.last.trim() == '```') {
      return lines.sublist(1, lines.length - 1).join('\n').trim();
    }
    return text;
  }

  /// Extracts concatenated candidate text from a generateContent payload.
  /// Tolerates missing/misshaped fields (returns empty string).
  static String extractCandidateText(dynamic decoded) {
    if (decoded is! Map<String, dynamic>) return '';
    final candidates = decoded['candidates'];
    if (candidates is! List || candidates.isEmpty) return '';
    final first = candidates.first;
    if (first is! Map<String, dynamic>) return '';
    final content = first['content'];
    if (content is! Map<String, dynamic>) return '';
    final parts = content['parts'];
    if (parts is! List) return '';
    final buf = StringBuffer();
    for (final part in parts) {
      if (part is Map<String, dynamic> && part['text'] is String) {
        buf.write(part['text']);
      }
    }
    return buf.toString();
  }

  Future<String> _geminiRun(String prompt) async {
    final config = await _loadConfig();
    if (config.apiKey.trim().isEmpty) {
      throw StateError(
          'Add a Gemini API key in Settings → AI Assistant first.');
    }
    final models = <String>[
      if (config.model.trim().isNotEmpty) config.model.trim(),
      for (final m in defaultFallbackModels)
        if (m != config.model.trim()) m,
    ];
    final ownsClient = _client == null;
    final client = _client ?? http.Client();
    String? lastErr;
    try {
      for (final model in models) {
        final uri = Uri.parse(
          'https://generativelanguage.googleapis.com/v1beta/models/$model:generateContent?key=${Uri.encodeQueryComponent(config.apiKey)}',
        );
        final body = jsonEncode({
          'contents': [
            {
              'role': 'user',
              'parts': [
                {'text': prompt},
              ],
            },
          ],
          'generationConfig': {'temperature': 0.2},
        });
        final res = await client
            .post(uri, headers: {'Content-Type': 'application/json'}, body: body)
            .timeout(const Duration(seconds: 60));
        if (res.statusCode == 200) {
          final decoded = jsonDecode(res.body);
          return extractCandidateText(decoded);
        }
        if (res.statusCode == 401 || res.statusCode == 403) {
          throw StateError(
              'Gemini API key rejected (HTTP ${res.statusCode}). Check Settings → AI Assistant.');
        }
        lastErr = 'HTTP ${res.statusCode}';
        if (res.statusCode != 404 &&
            res.statusCode != 429 &&
            res.statusCode != 500 &&
            res.statusCode != 503) {
          break;
        }
      }
      throw StateError(lastErr ?? 'AI transform failed. Try again.');
    } finally {
      if (ownsClient) client.close();
    }
  }

  /// Extracts assistant text from OpenAI-compatible chat-completions and
  /// Ollama `/api/chat` payloads. Tolerates misshaped fields (empty string).
  static String extractChatText(dynamic decoded) {
    if (decoded is! Map<String, dynamic>) return '';
    final message = decoded['message'];
    if (message is Map<String, dynamic> && message['content'] is String) {
      return message['content'] as String;
    }
    final choices = decoded['choices'];
    if (choices is List && choices.isNotEmpty) {
      final first = choices.first;
      if (first is Map<String, dynamic>) {
        final m = first['message'];
        if (m is Map<String, dynamic> && m['content'] is String) {
          return m['content'] as String;
        }
        if (first['text'] is String) return first['text'] as String;
      }
    }
    return '';
  }

  Future<AiProviderEntry?> _loadActiveProvider() async {
    final loader = _providerLoader;
    if (loader != null) return loader();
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
      return cfg.active;
    } catch (_) {
      return null;
    }
  }

  Future<String> _openAiRun(String prompt, AiProviderEntry entry) async {
    final model = entry.model.trim();
    if (model.isEmpty) {
      throw StateError(
          'Set a model for ${entry.name} in Settings → AI Assistant first.');
    }
    final uri = AiProviderRegistry.resolveChatUri(entry);
    final headers = <String, String>{
      'Content-Type': 'application/json',
      if (entry.apiKey.trim().isNotEmpty)
        'Authorization': 'Bearer ${entry.apiKey.trim()}',
    };
    final body = entry.kind == AiProviderKinds.ollama
        ? jsonEncode({
            'model': model,
            'messages': [
              {'role': 'user', 'content': prompt},
            ],
            'stream': false,
            'options': {'temperature': 0.2},
          })
        : jsonEncode({
            'model': model,
            'messages': [
              {
                'role': 'system',
                'content':
                    'You rewrite text exactly as instructed. Return only the rewritten text.',
              },
              {'role': 'user', 'content': prompt},
            ],
            'temperature': 0.2,
          });
    final ownsClient = _client == null;
    final client = _client ?? http.Client();
    try {
      final res = await client
          .post(uri, headers: headers, body: body)
          .timeout(const Duration(seconds: 60));
      if (res.statusCode == 200) {
        final out = extractChatText(jsonDecode(res.body)).trim();
        if (out.isEmpty) {
          throw StateError('The AI returned no text. Try again.');
        }
        return out;
      }
      if (res.statusCode == 401 || res.statusCode == 403) {
        throw StateError(
            '${entry.name} rejected the API key (HTTP ${res.statusCode}). Check Settings → AI Assistant.');
      }
      throw StateError('HTTP ${res.statusCode} from ${entry.name}.');
    } finally {
      if (ownsClient) client.close();
    }
  }

  Future<({String apiKey, String model})> _loadConfig() async {
    final loader = _configLoader;
    if (loader != null) return loader();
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
    return (
      apiKey: prefs.getString('gemini_api_key') ?? '',
      model: (prefs.getString('gemini_model') ?? '').trim(),
    );
  }
}
