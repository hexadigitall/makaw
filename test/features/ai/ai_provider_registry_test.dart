import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/features/ai/data/services/ai_provider_registry.dart';

class _FakeStore implements AiProviderSecureStore {
  String? value;
  int writes = 0;

  @override
  Future<String?> read() async => value;

  @override
  Future<void> write(String v) async {
    value = v;
    writes++;
  }
}

void main() {
  group('AiProviderRegistry defaults', () {
    test('seeds ollama active plus gemini/groq/openrouter/lmstudio', () {
      final cfg = AiProviderRegistry.defaults();
      final ids = cfg.providers.map((p) => p.id).toList();
      expect(ids, containsAll(<String>['ollama-local', 'lmstudio-local', 'gemini', 'groq', 'openrouter']));
      expect(cfg.active?.id, 'ollama-local');
      expect(cfg.activeGemini, isNull, reason: 'no key configured yet');
    });
  });

  group('legacy import', () {
    test('imports prefs gemini key/model and activates gemini', () {
      final cfg = AiProviderRegistry.defaults();
      AiProviderRegistry.importLegacyGemini(cfg, 'AIza-test-key', 'gemini-3.8-flash');
      final gemini = cfg.providers.firstWhere((p) => p.kind == AiProviderKinds.gemini);
      expect(gemini.apiKey, 'AIza-test-key');
      expect(gemini.model, 'gemini-3.8-flash');
      expect(cfg.active?.id, gemini.id);
      expect(cfg.activeGemini?.apiKey, 'AIza-test-key');
    });

    test('empty legacy key is a no-op', () {
      final cfg = AiProviderRegistry.defaults();
      AiProviderRegistry.importLegacyGemini(cfg, '  ', 'gemini-2.5-flash');
      expect(cfg.active?.id, 'ollama-local');
      expect(cfg.activeGemini, isNull);
    });
  });

  group('load/save round-trip', () {
    test('seeds, imports legacy, persists; second load reads stored blob', () async {
      final store = _FakeStore();
      final registry = AiProviderRegistry(store);
      final cfg = await registry.load(
        legacyGeminiLoader: () async => (apiKey: 'AIza-legacy', model: 'gemini-3.5-flash'),
      );
      expect(store.writes, 1);
      expect(cfg.activeGemini?.apiKey, 'AIza-legacy');
      expect(store.value, contains('AIza-legacy'));

      final reloaded = await AiProviderRegistry(store).load();
      expect(reloaded.activeGemini?.apiKey, 'AIza-legacy');
      expect(reloaded.activeGemini?.model, 'gemini-3.5-flash');
    });

    test('updateGeminiKey sets key/model and activates gemini', () async {
      final store = _FakeStore();
      final registry = AiProviderRegistry(store);
      await registry.load();
      final cfg = await registry.updateGeminiKey('AIza-new', 'gemini-3.8-flash');
      expect(cfg.active?.kind, AiProviderKinds.gemini);
      expect(cfg.activeGemini?.apiKey, 'AIza-new');
      expect(cfg.activeGemini?.model, 'gemini-3.8-flash');
    });
  });

  group('endpoint resolution', () {
    AiProviderEntry entry(String kind, String base) =>
        AiProviderEntry(id: 'x', name: 'X', kind: kind, baseUrl: base);

    test('ollama chat/models', () {
      final e = entry(AiProviderKinds.ollama, 'http://localhost:11434/');
      expect(AiProviderRegistry.resolveChatUri(e).toString(), 'http://localhost:11434/api/chat');
      expect(AiProviderRegistry.resolveModelsUri(e).toString(), 'http://localhost:11434/api/tags');
    });

    test('gemini openai-compatible chat/models', () {
      final e = entry(AiProviderKinds.gemini, 'https://generativelanguage.googleapis.com/v1beta');
      expect(
        AiProviderRegistry.resolveChatUri(e).toString(),
        'https://generativelanguage.googleapis.com/v1beta/openai/chat/completions',
      );
      expect(
        AiProviderRegistry.resolveModelsUri(e).toString(),
        'https://generativelanguage.googleapis.com/v1beta/openai/models',
      );
    });

    test('openai-compatible appends without duplicating suffixes', () {
      final e = entry(AiProviderKinds.openAiCompatible, 'https://api.groq.com/openai/v1/chat/completions');
      expect(AiProviderRegistry.resolveChatUri(e).toString(), 'https://api.groq.com/openai/v1/chat/completions');
      expect(AiProviderRegistry.resolveModelsUri(e).toString(), 'https://api.groq.com/openai/v1/models');
    });
  });
}
