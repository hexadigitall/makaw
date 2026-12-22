import 'package:flutter_test/flutter_test.dart';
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
}
