import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:makaw/features/ai/data/services/ai_provider_registry.dart';
import 'package:makaw/features/documents/data/services/document_ai_transform_service.dart';

void main() {
  group('DocumentAiTransformService.buildPrompt', () {
    test('each kind carries its instruction and the source text', () {
      for (final kind in AiTransformKind.values) {
        final prompt =
            DocumentAiTransformService.buildPrompt(kind, 'Hello world text');
        expect(prompt, contains('Hello world text'), reason: '$kind');
        expect(prompt, contains('Return only'), reason: '$kind');
      }
      expect(
        DocumentAiTransformService.buildPrompt(
            AiTransformKind.summarize, 'x'),
        contains('Summarize'),
      );
      expect(
        DocumentAiTransformService.buildPrompt(AiTransformKind.proofread, 'x'),
        contains('Proofread'),
      );
    });
  });

  group('DocumentAiTransformService.transform', () {
    test('trims and strips an outer code fence from the result', () async {
      final svc = DocumentAiTransformService(
        runner: (prompt) async => '```\nSHORT RESULT\n```',
      );
      expect(await svc.transform(AiTransformKind.shorten, 'a long passage'),
          'SHORT RESULT');
    });

    test('rejects empty input without calling the runner', () async {
      var called = false;
      final svc = DocumentAiTransformService(
        runner: (prompt) async {
          called = true;
          return 'x';
        },
      );
      await expectLater(
        svc.transform(AiTransformKind.summarize, '   '),
        throwsStateError,
      );
      expect(called, isFalse);
    });

    test('rejects over-long input without calling the runner', () async {
      var called = false;
      final svc = DocumentAiTransformService(
        runner: (prompt) async {
          called = true;
          return 'x';
        },
      );
      await expectLater(
        svc.transform(
            AiTransformKind.humanize, 'a' * (DocumentAiTransformService.maxChars + 1)),
        throwsStateError,
      );
      expect(called, isFalse);
    });

    test('empty model output is an error, not an empty document', () async {
      final svc = DocumentAiTransformService(runner: (prompt) async => '  ');
      await expectLater(
        svc.transform(AiTransformKind.proofread, 'some text'),
        throwsStateError,
      );
    });
  });

  group('DocumentAiTransformService.extractCandidateText', () {
    test('joins part texts and tolerates misshaped payloads', () {
      expect(
        DocumentAiTransformService.extractCandidateText({
          'candidates': [
            {
              'content': {
                'parts': [
                  {'text': 'Hel'},
                  {'text': 'lo'},
                  {'other': 1},
                ],
              },
            },
          ],
        }),
        'Hello',
      );
      expect(DocumentAiTransformService.extractCandidateText(null), '');
      expect(DocumentAiTransformService.extractCandidateText({}), '');
      expect(
        DocumentAiTransformService.extractCandidateText({'candidates': []}),
        '',
      );
    });
  });

  group('DocumentAiTransformService multi-provider routing', () {
    test('extractChatText parses OpenAI and Ollama shapes', () {
      expect(
        DocumentAiTransformService.extractChatText({
          'choices': [
            {
              'message': {'content': 'openai result'},
            },
          ],
        }),
        'openai result',
      );
      expect(
        DocumentAiTransformService.extractChatText({
          'message': {'content': 'ollama result'},
        }),
        'ollama result',
      );
      expect(DocumentAiTransformService.extractChatText(null), '');
      expect(DocumentAiTransformService.extractChatText({}), '');
    });

    test('Groq-style provider receives Bearer auth and chat-completions body', () async {
      Uri? seenUri;
      Map<String, String>? seenHeaders;
      Map<String, dynamic>? seenBody;
      final svc = DocumentAiTransformService(
        client: MockClient((req) async {
          seenUri = req.url;
          seenHeaders = req.headers;
          seenBody = jsonDecode(req.body) as Map<String, dynamic>;
          return http.Response(
            jsonEncode({
              'choices': [
                {
                  'message': {'content': 'SHORT RESULT'},
                },
              ],
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }),
        providerLoader: () async => AiProviderEntry(
          id: 'groq',
          name: 'Groq',
          kind: AiProviderKinds.openAiCompatible,
          baseUrl: 'https://api.groq.com/openai/v1',
          apiKey: 'gsk-test',
          model: 'llama-3.3-70b-versatile',
        ),
      );
      final out = await svc.transform(AiTransformKind.shorten, 'a long passage');
      expect(out, 'SHORT RESULT');
      expect(seenUri.toString(), 'https://api.groq.com/openai/v1/chat/completions');
      expect(seenHeaders?['authorization'], 'Bearer gsk-test');
      expect(seenBody?['model'], 'llama-3.3-70b-versatile');
    });

    test('Ollama provider posts to /api/chat without auth header', () async {
      Uri? seenUri;
      Map<String, String>? seenHeaders;
      final svc = DocumentAiTransformService(
        client: MockClient((req) async {
          seenUri = req.url;
          seenHeaders = req.headers;
          return http.Response(
            jsonEncode({
              'message': {'content': 'OLLAMA RESULT'},
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }),
        providerLoader: () async => AiProviderEntry(
          id: 'ollama-local',
          name: 'Ollama (local, free)',
          kind: AiProviderKinds.ollama,
          baseUrl: 'http://192.168.1.20:11434',
          model: 'llama3.2',
        ),
      );
      final out = await svc.transform(AiTransformKind.proofread, 'some text');
      expect(out, 'OLLAMA RESULT');
      expect(seenUri.toString(), 'http://192.168.1.20:11434/api/chat');
      expect(seenHeaders?.containsKey('authorization'), isFalse);
    });

    test('401 from provider surfaces a named auth error', () async {
      final svc = DocumentAiTransformService(
        client: MockClient((req) async => http.Response('nope', 401)),
        providerLoader: () async => AiProviderEntry(
          id: 'groq',
          name: 'Groq',
          kind: AiProviderKinds.openAiCompatible,
          baseUrl: 'https://api.groq.com/openai/v1',
          apiKey: 'bad-key',
          model: 'llama-3.3-70b-versatile',
        ),
      );
      await expectLater(
        svc.transform(AiTransformKind.summarize, 'some text'),
        throwsA(predicate((e) =>
            e is StateError && e.message.contains('Groq') && e.message.contains('401'))),
      );
    });
  });
}
