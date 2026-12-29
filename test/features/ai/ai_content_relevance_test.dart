import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/features/ai/data/services/ai_content_relevance.dart';

void main() {
  group('AiContentRelevanceService parity', () {
    test('classifies fenced code and ranks Anvil first', () {
      final a = AiContentRelevanceService.analyze(
        lastReply: 'Here you go:\n```dart\nvoid main() {}\n```',
      );
      expect(a.primaryKind, AiContentKind.code);
      expect(a.badgeText, 'Code · DART');
      expect(a.relevantTargets.first, AiWorkspaceTarget.anvil);
      expect(a.smartTools.map((t) => t.id),
          containsAll(['code_tests', 'code_bugs', 'code_refactor']));
    });

    test('classifies pipe tables as data with Sheets first', () {
      final a = AiContentRelevanceService.analyze(
        lastReply: '| A | B |\n| --- | --- |\n| 1 | 2 |\n| 3 | 4 |',
      );
      expect(a.primaryKind, AiContentKind.tableData);
      expect(a.relevantTargets.first, AiWorkspaceTarget.sheets);
      expect(a.smartTools.map((t) => t.id), contains('tbl_formulas'));
    });

    test('classifies slide decks by headings', () {
      final a = AiContentRelevanceService.analyze(
        lastReply: '## Slide 1: Intro\n- a\n## Slide 2: Body\n- b\n'
            '## Slide 3: End\n- c',
      );
      expect(a.primaryKind, AiContentKind.slideDeck);
      expect(a.relevantTargets.first, AiWorkspaceTarget.slides);
    });

    test('classifies math blocks', () {
      final a = AiContentRelevanceService.analyze(
        lastReply: r'Solution: $$\int_0^1 x^2 dx = \frac{1}{3}$$ done.',
      );
      expect(a.primaryKind, AiContentKind.mathLatex);
      expect(a.relevantTargets.first, AiWorkspaceTarget.latex);
    });

    test('empty state offers vision tools when an image is attached', () {
      final a = AiContentRelevanceService.analyze(
        lastReply: '',
        hasImageAttach: true,
      );
      expect(a.primaryKind, AiContentKind.empty);
      expect(a.smartTools.map((t) => t.id), contains('vision_critique'));
      expect(a.smartTools.every((t) => t.immediateSend), isTrue);
    });

    test('empty state offers mode starters with mode switches', () {
      final a = AiContentRelevanceService.analyze(lastReply: null);
      expect(a.badgeText, 'Ready · Smart Assistant');
      final apa = a.smartTools.firstWhere((t) => t.id == 'start_doc');
      expect(apa.immediateSend, isFalse);
      expect(apa.switchMode, AiAssistantMode.academic);
      expect(apa.prompt, contains('APA 7th'));
    });

    test('mode instructions mention the specialization', () {
      expect(
        AiContentRelevanceService.buildModeInstruction(
            AiAssistantMode.academic),
        contains('[Citation needed]'),
      );
      expect(
        AiContentRelevanceService.buildModeInstruction(AiAssistantMode.data),
        contains('=SUM'),
      );
      expect(
        AiContentRelevanceService.buildModeInstruction(AiAssistantMode.auto),
        '',
      );
    });

    test('mode tags round-trip', () {
      for (final m in AiAssistantMode.values) {
        expect(AiAssistantModeX.fromTag(m.tag), m);
      }
      expect(AiAssistantModeX.fromTag('bogus'), AiAssistantMode.auto);
    });
  });
}
