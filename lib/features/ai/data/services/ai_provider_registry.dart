import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Provider kinds understood by the unified AI registry
/// (mirrors Windows `AiProviderKinds`).
abstract final class AiProviderKinds {
  static const String gemini = 'gemini';
  static const String openAiCompatible = 'openai-compatible';
  static const String ollama = 'ollama';

  static const List<String> all = [gemini, openAiCompatible, ollama];
}

/// One configurable AI provider/agent endpoint. Secrets live only inside
/// the secure-storage blob managed by [AiProviderRegistry].
class AiProviderEntry {
  AiProviderEntry({
    required this.id,
    required this.name,
    required this.kind,
    required this.baseUrl,
    this.apiKey = '',
    this.model = '',
    this.enabled = true,
  });

  String id;
  String name;
  String kind;
  String baseUrl;
  String apiKey;
  String model;
  bool enabled;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'kind': kind,
        'baseUrl': baseUrl,
        'apiKey': apiKey,
        'model': model,
        'enabled': enabled,
      };

  factory AiProviderEntry.fromJson(Map<String, dynamic> json) => AiProviderEntry(
        id: json['id']?.toString() ?? '',
        name: json['name']?.toString() ?? '',
        kind: json['kind']?.toString() ?? AiProviderKinds.openAiCompatible,
        baseUrl: json['baseUrl']?.toString() ?? '',
        apiKey: json['apiKey']?.toString() ?? '',
        model: json['model']?.toString() ?? '',
        enabled: json['enabled'] != false,
      );

  AiProviderEntry copyWith({
    String? name,
    String? kind,
    String? baseUrl,
    String? apiKey,
    String? model,
    bool? enabled,
  }) =>
      AiProviderEntry(
        id: id,
        name: name ?? this.name,
        kind: kind ?? this.kind,
        baseUrl: baseUrl ?? this.baseUrl,
        apiKey: apiKey ?? this.apiKey,
        model: model ?? this.model,
        enabled: enabled ?? this.enabled,
      );
}

class AiProviderConfig {
  AiProviderConfig({
    required this.providers,
    this.activeId = '',
    this.autoSwitch = true,
  });

  List<AiProviderEntry> providers;
  String activeId;

  /// When true, chat sends fail over across providers/models (mirrors
  /// Windows `AiProviderConfig.AutoSwitch`).
  bool autoSwitch;

  AiProviderEntry? get active {
    for (final p in providers) {
      if (p.id == activeId) return p;
    }
    for (final p in providers) {
      if (p.enabled) return p;
    }
    return providers.isEmpty ? null : providers.first;
  }

  AiProviderEntry? get activeGemini {
    final a = active;
    if (a != null && a.kind == AiProviderKinds.gemini && a.enabled) return a;
    for (final p in providers) {
      if (p.enabled && p.kind == AiProviderKinds.gemini && p.apiKey.trim().isNotEmpty) return p;
    }
    return null;
  }

  Map<String, dynamic> toJson() => {
        'providers': providers.map((p) => p.toJson()).toList(),
        'activeId': activeId,
        'autoSwitch': autoSwitch,
      };

  factory AiProviderConfig.fromJson(Map<String, dynamic> json) {
    final raw = json['providers'];
    final providers = <AiProviderEntry>[];
    if (raw is List) {
      for (final item in raw.whereType<Map<String, dynamic>>()) {
        providers.add(AiProviderEntry.fromJson(item));
      }
    }
    return AiProviderConfig(
      providers: providers,
      activeId: json['activeId']?.toString() ?? '',
      autoSwitch: json['autoSwitch'] != false,
    );
  }
}

/// Storage abstraction so the registry logic is unit-testable without a
/// platform secure-storage plugin.
abstract class AiProviderSecureStore {
  Future<String?> read();
  Future<void> write(String value);
}

class FlutterSecureAiProviderStore implements AiProviderSecureStore {
  const FlutterSecureAiProviderStore([FlutterSecureStorage? storage])
      : _storage = storage ?? const FlutterSecureStorage();

  static const String _key = 'ai_provider_registry_v1';
  final FlutterSecureStorage _storage;

  @override
  Future<String?> read() async {
    try {
      return await _storage.read(key: _key);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> write(String value) async {
    try {
      await _storage.write(key: _key, value: value);
    } catch (_) {}
  }
}

/// Unified AI provider registry (Android parity with Windows
/// `AiProviderConfigStore`): seeded free local/cloud-tier defaults,
/// legacy Gemini prefs import, DPAPI-equivalent secure storage, and
/// shared endpoint-resolution rules for chat/models URIs.
class AiProviderRegistry {
  AiProviderRegistry(this._store);

  final AiProviderSecureStore _store;

  static AiProviderConfig defaults() => AiProviderConfig(
        activeId: 'ollama-local',
        autoSwitch: true,
        providers: [
          AiProviderEntry(id: 'ollama-local', name: 'Ollama (local, free)', kind: AiProviderKinds.ollama, baseUrl: 'http://localhost:11434', model: 'llama3.2'),
          AiProviderEntry(id: 'lmstudio-local', name: 'LM Studio (local, free)', kind: AiProviderKinds.openAiCompatible, baseUrl: 'http://localhost:1234/v1'),
          AiProviderEntry(id: 'gemini', name: 'Google Gemini (free tier key)', kind: AiProviderKinds.gemini, baseUrl: 'https://generativelanguage.googleapis.com/v1beta', model: 'gemini-3.5-flash-lite'),
          AiProviderEntry(id: 'groq', name: 'Groq (free tier key)', kind: AiProviderKinds.openAiCompatible, baseUrl: 'https://api.groq.com/openai/v1', model: 'qwen/qwen3.8-27b'),
          AiProviderEntry(id: 'ollama-cloud', name: 'Ollama Cloud (API key)', kind: AiProviderKinds.ollama, baseUrl: 'https://ollama.com', model: 'deepseek-v4.1-flash'),
          AiProviderEntry(id: 'openrouter', name: 'OpenRouter (free models key)', kind: AiProviderKinds.openAiCompatible, baseUrl: 'https://openrouter.ai/api/v1', model: 'openrouter/free'),
          AiProviderEntry(id: 'agentrouter', name: 'AgentRouter (custom proxy key)', kind: AiProviderKinds.openAiCompatible, baseUrl: 'https://agentrouter.org/v1', model: 'gpt-4o-mini'),
        ],
      );

  /// Free-model fallback ladder per provider family (mirrors Windows
  /// `AiChatService.FallbackModelsFor`).
  static List<String> fallbackModelsFor(AiProviderEntry entry) {
    final url = entry.baseUrl;
    if (entry.kind == AiProviderKinds.gemini ||
        url.contains('generativelanguage.googleapis.com')) {
      return const [
        'gemini-3.5-flash-lite',
        'gemini-3.5-flash',
        'gemini-flash-lite-latest',
        'gemini-3.6-flash',
        'gemini-3.7-flash',
      ];
    }
    if (url.contains('api.groq.com')) {
      return const ['qwen/qwen3.8-27b', 'openai/gpt-oss-120b', 'openai/gpt-oss-20b'];
    }
    if (url.contains('ollama.com')) {
      return const ['deepseek-v4.1-flash', 'gpt-oss:20b', 'gemma4:31b', 'glm-5.3-flash'];
    }
    if (url.contains('openrouter.ai')) {
      return const ['openrouter/free'];
    }
    return const [];
  }

  static bool isLocalEndpoint(String baseUrl) {
    final uri = Uri.tryParse(baseUrl.trim());
    if (uri == null || !uri.hasScheme) return false;
    return uri.isScheme('http') &&
        (uri.host == 'localhost' ||
            uri.host == '127.0.0.1' ||
            uri.host == '::1' ||
            uri.host.isEmpty);
  }

  /// Ordered failover candidates (mirrors Windows
  /// `AiChatService.BuildFailoverCandidates` rounds 1–5): primary →
  /// primary models of fast keyed cloud providers → fallback models →
  /// custom proxies (e.g. AgentRouter) → local offline providers.
  static List<(AiProviderEntry provider, String model)>
      buildFailoverCandidates(AiProviderConfig config, AiProviderEntry primary) {
    final result = <(AiProviderEntry, String)>[];
    final seen = <String>{};
    void tryAdd(AiProviderEntry p, String? model) {
      final m = (model == null || model.trim().isEmpty)
          ? 'llama3.2'
          : model.trim();
      if (seen.add('${p.id}::$m')) result.add((p, m));
    }

    tryAdd(primary, primary.model);
    if (!config.autoSwitch) return result;

    bool usable(AiProviderEntry p) =>
        p.enabled &&
        !isLocalEndpoint(p.baseUrl) &&
        p.apiKey.trim().isNotEmpty;
    final remoteOthers = config.providers
        .where((p) => p.id != primary.id && usable(p))
        .toList();
    final knownFast = remoteOthers
        .where((p) => fallbackModelsFor(p).isNotEmpty)
        .toList();
    final custom = remoteOthers
        .where((p) => fallbackModelsFor(p).isEmpty)
        .toList();

    String resolveModel(AiProviderEntry p) => p.model.trim().isNotEmpty
        ? p.model.trim()
        : (fallbackModelsFor(p).isNotEmpty
            ? fallbackModelsFor(p).first
            : 'llama3.2');

    for (final other in knownFast) {
      tryAdd(other, resolveModel(other));
    }
    for (final fb in fallbackModelsFor(primary)) {
      tryAdd(primary, fb);
    }
    for (final other in knownFast) {
      for (final fb in fallbackModelsFor(other)) {
        tryAdd(other, fb);
      }
    }
    for (final other in custom) {
      tryAdd(other, resolveModel(other));
    }
    if (!isLocalEndpoint(primary.baseUrl)) {
      for (final local in config.providers.where((p) =>
          p.enabled &&
          p.id != primary.id &&
          isLocalEndpoint(p.baseUrl))) {
        tryAdd(local, local.model);
      }
    }
    return result;
  }

  /// Imports legacy plaintext Gemini prefs into the seeded Gemini entry.
  /// Activates Gemini when a legacy key exists (previous behaviour was
  /// Gemini-only, so this preserves the user's working AI setup).
  static void importLegacyGemini(AiProviderConfig config, String? apiKey, String? model) {
    final key = (apiKey ?? '').trim();
    if (key.isEmpty) return;
    final idx = config.providers.indexWhere((p) => p.kind == AiProviderKinds.gemini);
    if (idx >= 0) {
      config.providers[idx] = config.providers[idx].copyWith(
        apiKey: key,
        model: (model != null && model.trim().isNotEmpty) ? model.trim() : null,
      );
      config.activeId = config.providers[idx].id;
    } else {
      final entry = AiProviderEntry(
        id: 'gemini',
        name: 'Google Gemini (free tier key)',
        kind: AiProviderKinds.gemini,
        baseUrl: 'https://generativelanguage.googleapis.com/v1beta',
        apiKey: key,
        model: (model != null && model.trim().isNotEmpty) ? model.trim() : 'gemini-2.5-flash',
      );
      config.providers.add(entry);
      config.activeId = entry.id;
    }
  }

  Future<AiProviderConfig> load({
    Future<({String apiKey, String model})> Function()? legacyGeminiLoader,
  }) async {
    try {
      final raw = await _store.read();
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) {
          final parsed = AiProviderConfig.fromJson(decoded);
          if (parsed.providers.isNotEmpty) {
            // Upgrade path: seed any newer default providers (e.g.
            // Ollama Cloud, AgentRouter) into existing installs without
            // touching user keys/models already stored.
            var merged = false;
            for (final d in defaults().providers) {
              if (!parsed.providers.any((p) => p.id == d.id)) {
                parsed.providers.add(d);
                merged = true;
              }
            }
            if (merged) await save(parsed);
            return parsed;
          }
        }
      }
    } catch (_) {}

    final seeded = defaults();
    if (legacyGeminiLoader != null) {
      try {
        final legacy = await legacyGeminiLoader();
        importLegacyGemini(seeded, legacy.apiKey, legacy.model);
      } catch (_) {}
    }
    await save(seeded);
    return seeded;
  }

  Future<void> save(AiProviderConfig config) async {
    await _store.write(jsonEncode(config.toJson()));
  }

  /// Updates the seeded Gemini entry's key (and model when provided) and
  /// activates it. Used by the lyrics/settings key flows.
  Future<AiProviderConfig> updateGeminiKey(String apiKey, String? model) async {
    final cfg = await load();
    final key = apiKey.trim();
    if (key.isEmpty) return cfg;
    importLegacyGemini(cfg, key, model);
    await save(cfg);
    return cfg;
  }

  static String _normalizeBaseUrl(String baseUrl) => baseUrl.trim().replaceAll(RegExp(r'/+$'), '');

  static Uri resolveChatUri(AiProviderEntry entry) {
    final base = _normalizeBaseUrl(entry.baseUrl);
    if (entry.kind == AiProviderKinds.ollama) {
      if (base.endsWith('/chat/completions') || base.endsWith('/v1/chat/completions') || base.endsWith('/api/chat')) {
        return Uri.parse(base);
      }
      return Uri.parse('$base/api/chat');
    }
    if (entry.kind == AiProviderKinds.gemini) {
      if (base.endsWith('/chat/completions')) return Uri.parse(base);
      final root = base.endsWith('/openai') ? base : '$base/openai';
      return Uri.parse('$root/chat/completions');
    }
    if (base.endsWith('/chat/completions')) return Uri.parse(base);
    return Uri.parse('$base/chat/completions');
  }

  static Uri resolveModelsUri(AiProviderEntry entry) {
    final base = _normalizeBaseUrl(entry.baseUrl);
    if (entry.kind == AiProviderKinds.ollama && !base.contains('/v1')) {
      return Uri.parse('$base/api/tags');
    }
    if (entry.kind == AiProviderKinds.gemini) {
      final root = base.endsWith('/openai') ? base : '$base/openai';
      return Uri.parse('$root/models');
    }
    if (base.endsWith('/models')) return Uri.parse(base);
    if (base.endsWith('/chat/completions')) {
      return Uri.parse('${base.substring(0, base.length - '/chat/completions'.length)}/models');
    }
    return Uri.parse('$base/models');
  }
}
