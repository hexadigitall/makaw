import 'dart:convert';

import 'package:http/http.dart' as http;

import 'ai_provider_registry.dart';

/// One chat message for [AiChatService] (role: system/user/assistant).
class AiTransportMessage {
  final String role;
  final String text;
  const AiTransportMessage(this.role, this.text);
}

class AiChatException implements Exception {
  final int? statusCode;
  final String message;
  const AiChatException(this.message, {this.statusCode});
  @override
  String toString() => message;
}

/// Non-Gemini chat transport for the unified provider registry (mirrors
/// the OpenAI-compatible + native-Ollama arms of Windows `AiChatService`).
/// Gemini keeps its native SDK path in the chat page; every other kind
/// completes through here so registry failover can switch freely between
/// Groq, Ollama Cloud/local, OpenRouter, AgentRouter and custom proxies.
class AiChatService {
  AiChatService({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  Future<String> complete({
    required AiProviderEntry entry,
    required String model,
    required List<AiTransportMessage> messages,
    Duration timeout = const Duration(seconds: 60),
  }) async {
    final uri = AiProviderRegistry.resolveChatUri(entry);
    final headers = <String, String>{
      'Content-Type': 'application/json',
    };
    if (entry.apiKey.trim().isNotEmpty && !AiProviderRegistry.isLocalEndpoint(entry.baseUrl)) {
      headers['Authorization'] = 'Bearer ${entry.apiKey.trim()}';
    }
    final isOllamaNative = entry.kind == AiProviderKinds.ollama &&
        uri.path.endsWith('/api/chat');
    final body = <String, Object?>{
      'model': model,
      'messages': [
        for (final m in messages) {'role': m.role, 'content': m.text},
      ],
      if (!isOllamaNative) 'stream': false,
      if (isOllamaNative) 'stream': false,
    };
    http.Response resp;
    try {
      resp = await _client
          .post(uri, headers: headers, body: jsonEncode(body))
          .timeout(timeout);
    } catch (e) {
      throw AiChatException('Could not reach ${entry.name}: $e');
    }
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw AiChatException(
        '${entry.name} returned HTTP ${resp.statusCode}: ${_shorten(resp.body)}',
        statusCode: resp.statusCode,
      );
    }
    final decoded = jsonDecode(resp.body);
    final text = _extractText(decoded, isOllamaNative);
    if (text == null || text.trim().isEmpty) {
      throw AiChatException('${entry.name} returned an empty response');
    }
    return text.trim();
  }

  String? _extractText(Object? decoded, bool isOllamaNative) {
    if (decoded is! Map<String, dynamic>) return null;
    if (isOllamaNative) {
      final message = decoded['message'];
      if (message is Map<String, dynamic>) {
        return message['content']?.toString();
      }
      return decoded['response']?.toString();
    }
    final choices = decoded['choices'];
    if (choices is List && choices.isNotEmpty) {
      final first = choices.first;
      if (first is Map<String, dynamic>) {
        final message = first['message'];
        if (message is Map<String, dynamic>) {
          return message['content']?.toString();
        }
        return first['text']?.toString();
      }
    }
    return null;
  }

  String _shorten(String body) {
    final flat = body.replaceAll(RegExp(r'\s+'), ' ').trim();
    return flat.length > 220 ? '${flat.substring(0, 220)}…' : flat;
  }
}
