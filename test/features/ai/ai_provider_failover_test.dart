import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/features/ai/data/services/ai_provider_registry.dart';

class _MemoryStore implements AiProviderSecureStore {
  String? value;
  _MemoryStore(this.value);
  @override
  Future<String?> read() async => value;
  @override
  Future<void> write(String v) async => value = v;
}

AiProviderEntry entry(
  String id, {
  String kind = AiProviderKinds.openAiCompatible,
  String baseUrl = 'https://api.groq.com/openai/v1',
  String model = '',
  String apiKey = 'key',
  bool enabled = true,
}) =>
    AiProviderEntry(
      id: id,
      name: id,
      kind: kind,
      baseUrl: baseUrl,
      model: model,
      apiKey: apiKey,
      enabled: enabled,
    );

void main() {
  group('AiProviderRegistry Windows parity', () {
    test('defaults seed Ollama Cloud and AgentRouter', () {
      final cfg = AiProviderRegistry.defaults();
      final ids = cfg.providers.map((p) => p.id).toList();
      expect(ids, containsAll(['ollama-cloud', 'agentrouter', 'groq', 'gemini']));
      expect(cfg.autoSwitch, isTrue);
      final cloud = cfg.providers.firstWhere((p) => p.id == 'ollama-cloud');
      expect(cloud.baseUrl, 'https://ollama.com');
      expect(cloud.model, 'deepseek-v4.1-flash');
      final groq = cfg.providers.firstWhere((p) => p.id == 'groq');
      expect(groq.model, 'qwen/qwen3.8-27b');
      final gemini = cfg.providers.firstWhere((p) => p.id == 'gemini');
      expect(gemini.model, 'gemini-3.5-flash-lite');
    });

    test('autoSwitch survives JSON round-trip (default on)', () {
      final cfg = AiProviderConfig(providers: [], activeId: 'x');
      final back = AiProviderConfig.fromJson(cfg.toJson());
      expect(back.autoSwitch, isTrue);
      final off = AiProviderConfig.fromJson({
        'providers': [],
        'activeId': '',
        'autoSwitch': false,
      });
      expect(off.autoSwitch, isFalse);
    });

    test('failover order: primary, cloud primaries, fallbacks, custom, local',
        () {
      final primary = entry('groq', model: 'qwen/qwen3.8-27b');
      final gemini = entry(
        'gemini',
        kind: AiProviderKinds.gemini,
        baseUrl: 'https://generativelanguage.googleapis.com/v1beta',
        model: 'gemini-3.5-flash-lite',
      );
      final custom = entry(
        'agentrouter',
        baseUrl: 'https://agentrouter.org/v1',
        model: 'gpt-4o-mini',
      );
      final local = entry(
        'ollama-local',
        kind: AiProviderKinds.ollama,
        baseUrl: 'http://localhost:11434',
        model: 'llama3.2',
        apiKey: '',
      );
      final cfg = AiProviderConfig(
        activeId: 'groq',
        providers: [primary, gemini, custom, local],
      );
      final candidates =
          AiProviderRegistry.buildFailoverCandidates(cfg, primary);
      final labels = candidates.map((c) => '${c.$1.id}::${c.$2}').toList();
      // Round 1: primary itself.
      expect(labels.first, 'groq::qwen/qwen3.8-27b');
      // Round 2: other fast cloud primaries before fallback models.
      expect(labels[1], 'gemini::gemini-3.5-flash-lite');
      // Round 3: primary fallbacks.
      expect(labels, contains('groq::openai/gpt-oss-120b'));
      expect(labels.indexOf('groq::openai/gpt-oss-120b'),
          lessThan(labels.indexOf('agentrouter::gpt-4o-mini')));
      // Round 4: custom proxy; Round 5: local last.
      expect(labels.last, 'ollama-local::llama3.2');
    });

    test('autoSwitch off yields only the primary', () {
      final primary = entry('groq', model: 'm1');
      final other = entry('gemini', model: 'm2');
      final cfg = AiProviderConfig(
        activeId: 'groq',
        autoSwitch: false,
        providers: [primary, other],
      );
      final candidates =
          AiProviderRegistry.buildFailoverCandidates(cfg, primary);
      expect(candidates.length, 1);
      expect(candidates.single.$2, 'm1');
    });

    test('load merges new defaults into existing installs, keeps keys',
        () async {
      final oldCfg = AiProviderConfig(
        activeId: 'groq',
        providers: [
          entry('groq', model: 'llama-3.3-70b-versatile', apiKey: 'gsk_keep'),
          entry('gemini',
              kind: AiProviderKinds.gemini,
              baseUrl: 'https://generativelanguage.googleapis.com/v1beta',
              model: 'gemini-2.5-flash',
              apiKey: 'gemini_keep'),
        ],
      );
      final store = _MemoryStore(jsonEncode(oldCfg.toJson()));
      final loaded = await AiProviderRegistry(store).load();
      final ids = loaded.providers.map((p) => p.id).toList();
      expect(ids, containsAll(['ollama-cloud', 'agentrouter']));
      expect(
        loaded.providers.firstWhere((p) => p.id == 'groq').apiKey,
        'gsk_keep',
      );
      expect(
        loaded.providers.firstWhere((p) => p.id == 'gemini').apiKey,
        'gemini_keep',
      );
      expect(loaded.activeId, 'groq');
      expect(loaded.autoSwitch, isTrue);
      // Merged config was persisted.
      final again =
          AiProviderConfig.fromJson(jsonDecode(store.value!) as Map<String, dynamic>);
      expect(
        again.providers.map((p) => p.id),
        containsAll(['ollama-cloud', 'agentrouter']),
      );
    });

    test('keyless cloud providers are skipped as failover targets', () {
      final primary = entry('ollama-local',
          kind: AiProviderKinds.ollama,
          baseUrl: 'http://localhost:11434',
          model: 'llama3.2',
          apiKey: '');
      final keylessGroq = entry('groq', apiKey: '', model: 'qwen/qwen3.8-27b');
      final keyedGemini = entry(
        'gemini',
        kind: AiProviderKinds.gemini,
        baseUrl: 'https://generativelanguage.googleapis.com/v1beta',
        model: 'gemini-3.5-flash-lite',
      );
      final cfg = AiProviderConfig(
        activeId: 'ollama-local',
        providers: [primary, keylessGroq, keyedGemini],
      );
      final candidates =
          AiProviderRegistry.buildFailoverCandidates(cfg, primary);
      final ids = candidates.map((c) => c.$1.id).toList();
      expect(ids, isNot(contains('groq')));
      expect(ids, contains('gemini'));
    });
  });
}
