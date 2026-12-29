import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/core/services/text_action_service.dart';
import 'package:makaw/features/documents/application/document_narration_extractor.dart';
import 'package:makaw/features/documents/application/pdf_narration_extractor.dart';
import 'package:makaw/features/pdf/presentation/pages/pdf_viewer_page.dart';

void main() {
  group('Portrait PDF Fit-Width math', () {
    test('computes portrait Fit-Width scale dynamically and safely clamps bounds', () {
      // Portrait 390dp phone displaying an 8.5in US Letter page (612pt wide)
      final scale = computePdfFitWidthZoom(
        viewportWidth: 390.0,
        pageWidth: 612.0,
        margin: 8.0,
      );
      expect(scale, closeTo((390.0 - 16.0) / 612.0, 0.0001));

      // Guard invalid or non-finite inputs cleanly
      expect(
        computePdfFitWidthZoom(viewportWidth: 0, pageWidth: 612),
        1.0,
      );
      expect(
        computePdfFitWidthZoom(viewportWidth: double.nan, pageWidth: 612),
        1.0,
      );

      // Clamp extremes cleanly to 0.25..4.0
      expect(
        computePdfFitWidthZoom(viewportWidth: 100, pageWidth: 4000),
        0.25,
      );
      expect(
        computePdfFitWidthZoom(viewportWidth: 2000, pageWidth: 100),
        4.0,
      );
    });
  });

  group('PdfNarrationExtractor geometric reading order & structure', () {
    test('orders 2 columns cleanly, de-hyphenates wraps, and filters headers/footnotes/page numbers in mainText', () {
      const pageW = 600.0;
      const pageH = 800.0;

      // PDF coordinates are bottom-up (`top > bottom`, top of page = 800).
      final boxes = <PdfTextBox>[
        // Running header inside top 7.5% band (bottom >= 740)
        const PdfTextBox(
          text: 'Makaw Architecture Specification',
          left: 40,
          top: 775,
          right: 280,
          bottom: 762,
        ),
        // Page-spanning document heading
        const PdfTextBox(
          text: 'EXECUTIVE SUMMARY',
          left: 40,
          top: 710,
          right: 360,
          bottom: 688,
        ),
        // Left column paragraph with hyphenated word wrap & inline citation [12]
        const PdfTextBox(
          text: 'First left-column intro-',
          left: 40,
          top: 650,
          right: 260,
          bottom: 638,
        ),
        // Intentionally placed out-of-order right column box to verify column sorting!
        const PdfTextBox(
          text: 'Right column comes after the left column finishes.',
          left: 320,
          top: 650,
          right: 560,
          bottom: 638,
        ),
        const PdfTextBox(
          text: 'duction explains smart prosody [12].',
          left: 40,
          top: 635,
          right: 260,
          bottom: 623,
        ),
        // Large vertical gap before second left paragraph
        const PdfTextBox(
          text: 'Second left paragraph continues smoothly.',
          left: 40,
          top: 590,
          right: 260,
          bottom: 578,
        ),
        // Small-font footnote inside lower band (height 8 < 0.85 * 12)
        const PdfTextBox(
          text: '1. Measured across Android 11 and Android 16 devices.',
          left: 40,
          top: 125,
          right: 450,
          bottom: 117,
        ),
        // Bottom page number in bottom 7.5% band
        const PdfTextBox(
          text: 'Page 4',
          left: 280,
          top: 38,
          right: 325,
          bottom: 26,
        ),
      ];

      final mainPlan = PdfNarrationExtractor.extractPage(
        pageNumber: 4,
        boxes: boxes,
        pageWidth: pageW,
        pageHeight: pageH,
        mode: NarrationMode.mainText,
      );

      expect(mainPlan.spokenBlocks.length, 4);
      expect(mainPlan.spokenBlocks[0].kind, NarrationBlockKind.heading);
      expect(mainPlan.spokenBlocks[0].text, 'EXECUTIVE SUMMARY');
      expect(
        mainPlan.spokenBlocks[1].text,
        'First left-column introduction explains smart prosody.',
      );
      expect(
        mainPlan.spokenBlocks[2].text,
        'Second left paragraph continues smoothly.',
      );
      expect(
        mainPlan.spokenBlocks[3].text,
        'Right column comes after the left column finishes.',
      );

      // Running header, footnote, and footer are cleanly omitted in mainText.
      expect(mainPlan.omittedBlocks.length, 3);
      expect(
        mainPlan.omittedBlocks.map((b) => b.kind).toSet(),
        containsAll([
          NarrationBlockKind.navigation,
          NarrationBlockKind.aside,
          NarrationBlockKind.footer,
        ]),
      );

      // Verbatim retains every block and raw inline citations.
      final verbatimPlan = PdfNarrationExtractor.extractPage(
        pageNumber: 4,
        boxes: boxes,
        pageWidth: pageW,
        pageHeight: pageH,
        mode: NarrationMode.verbatim,
      );
      expect(verbatimPlan.omittedBlocks, isEmpty);
      expect(
        verbatimPlan.spokenBlocks.any((b) => b.text.contains('[12]')),
        isTrue,
      );
      expect(
        verbatimPlan.spokenBlocks.any((b) => b.text == 'Page 4'),
        isTrue,
      );
    });
  });

  group('SpeechProsodyNormalizer & TextActionService prosody chunking', () {
    test('normalizes URLs & ALL-CAPS headings while keeping technical acronyms and non-split abbreviations', () {
      final spokenHeading = SpeechProsodyNormalizer.normalizeForSpeech(
        'PDF & API ARCHITECTURE',
        isHeading: true,
      );
      expect(spokenHeading, 'PDF and API Architecture');

      final spokenUrl = SpeechProsodyNormalizer.normalizeForSpeech(
        'Visit https://github.com/feyisetan/makaw/releases for updates.',
      );
      expect(spokenUrl, 'Visit link to github.com for updates.');

      final sentences = SpeechProsodyNormalizer.splitSentencesSmart(
        'Dr. Smith tested Makaw v1.0.25 with e.g. PDF tools. Next sentence starts here!',
      );
      expect(sentences.length, 2);
      expect(sentences.first, contains('Dr. Smith tested Makaw v1.0.25'));
      expect(sentences.last, 'Next sentence starts here!');
    });

    test('expands currency, percent, titles, ordinals and ellipsis for speech', () {
      final spoken = SpeechProsodyNormalizer.normalizeForSpeech(
        'Dr. Smith paid \$1,234.50 — that is 45% of the \$9 budget & saved 2+3 hours on the 21st attempt... finally.',
      );
      expect(spoken, contains('Doctor Smith paid 1,234.50 dollars'));
      expect(spoken, contains('45 percent'));
      expect(spoken, contains('9 dollars'));
      expect(spoken, contains('and saved'));
      expect(spoken, contains('2 plus 3'));
      expect(spoken, contains('twenty-first attempt'));
      expect(spoken, isNot(contains('...')));
      expect(spoken, isNot(contains('\$')));
    });

    test('verbatim mode leaves symbols untouched', () {
      final spoken = SpeechProsodyNormalizer.normalizeForSpeech(
        'Paid \$5 & 10% off',
        mode: NarrationMode.verbatim,
      );
      expect(spoken, contains('\$5'));
      expect(spoken, contains('&'));
    });

    test('toSpeechChunks assigns longer pauses after headings and paragraphs than mid-block splits', () {
      const plan = NarrationPlan(
        mode: NarrationMode.mainText,
        language: 'en',
        spokenBlocks: [
          NarrationBlock(
            sourceId: 'h1',
            kind: NarrationBlockKind.heading,
            text: 'SECTION ONE',
            includedInMainText: true,
          ),
          NarrationBlock(
            sourceId: 'p1',
            kind: NarrationBlockKind.paragraph,
            text: 'First sentence finishes here. Second sentence follows cleanly.',
            includedInMainText: true,
          ),
        ],
      );

      final chunks = DocumentNarrationExtractor.toSpeechChunks(
        plan,
        maxChunkLen: 38,
      );
      expect(chunks.first.isHeading, isTrue);
      expect(chunks.first.text, 'Section One');
      expect(chunks.first.pauseAfterMs, 520);
      expect(chunks[1].pauseAfterMs, 140);
      expect(chunks[2].pauseAfterMs, 420);

      // Plain-text chunking keeps paragraphs and avoids breaking decimals/titles.
      final plainChunks = TextActionService.chunkSpeechText(
        'Dr. Ada released 1.0.25.\n\nSecond paragraph starts cleanly.',
      );
      expect(plainChunks, [
        'Dr. Ada released 1.0.25.',
        'Second paragraph starts cleanly.',
      ]);
    });
  });
}
