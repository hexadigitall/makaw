import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:makaw/features/pdf/data/pdf_searchable_service.dart';
import 'package:path/path.dart' as p;

void main() {
  group('PdfSearchableService.pdfRectFor', () {
    test('maps image pixels to PDF points (bottom-left origin)', () {
      final rect = PdfSearchableService.pdfRectFor(
        line: const PdfOcrLine(
            text: 'HELLO', left: 100, top: 50, width: 400, height: 31),
        imageWidth: 2000,
        imageHeight: 1000,
        pageWidthPt: 612,
        pageHeightPt: 792,
      );
      expect(rect.x, closeTo(30.6, 0.001));
      expect(rect.w, closeTo(122.4, 0.001));
      // bottom = 792 - (50+31) * 0.792 = 727.848
      expect(rect.y, closeTo(727.848, 0.001));
      expect(rect.fontSize, closeTo(22.58, 0.1));
    });

    test('renderWidthForPage targets 300 DPI with a 3000px cap', () {
      // A4 (595pt) at 300 DPI ≈ 2479px — the old 2× (≈144 DPI) render was
      // what made searchable copies look blurry when zoomed.
      expect(PdfSearchableService.renderWidthForPage(595),
          closeTo(595 * 300 / 72, 0.01));
      expect(PdfSearchableService.renderWidthForPage(2000), 3000);
      expect(PdfSearchableService.renderWidthForPage(100),
          closeTo(100 * 300 / 72, 0.01));
    });
  });

  group('PdfSearchableService.makeSearchable pipeline', () {
    late Directory root;

    setUp(() {
      root = Directory.systemTemp.createTempSync('makaw_pdfocr_');
    });

    tearDown(() {
      for (var attempt = 0; attempt < 8; attempt++) {
        try {
          if (root.existsSync()) root.deleteSync(recursive: true);
          break;
        } catch (_) {
          sleep(const Duration(milliseconds: 120));
        }
      }
    });

    PdfRenderedPage fakePage() {
      final rgba = Uint8List(4 * 2 * 4);
      for (var i = 0; i < rgba.length; i += 4) {
        rgba[i] = 220;
        rgba[i + 3] = 255;
      }
      return PdfRenderedPage(
        rgba: rgba,
        width: 4,
        height: 2,
        widthPt: 200,
        heightPt: 100,
      );
    }

    test('renders, OCRs, builds and writes -searchable.pdf', () async {
      List<PdfPageImage>? captured;
      final service = PdfSearchableService(
        renderer: (path) async => [fakePage()],
        ocrRunner: (rgba, w, h) async => const [
          PdfOcrLine(text: 'HELLO', left: 0, top: 0, width: 4, height: 2),
        ],
        builder: (pages) async {
          captured = pages;
          return Uint8List.fromList('%PDF-fake'.codeUnits);
        },
      );

      final out = await service.makeSearchable(
        '/scans/report.pdf',
        outputDir: root,
      );

      expect(out.path, p.join(root.path, 'report-searchable.pdf'));
      expect(await out.readAsString(), '%PDF-fake');
      expect(captured, isNotNull);
      expect(captured!.single.lines.single.text, 'HELLO');
      expect(captured!.single.pngBytes, isNotEmpty);
    });

    test('real builder emits a valid PDF envelope', () async {
      final png = img.encodePng(img.Image(width: 4, height: 2, numChannels: 4));
      final service = PdfSearchableService(
        renderer: (path) async => [fakePage()],
        ocrRunner: (rgba, w, h) async => const [
          PdfOcrLine(text: 'HELLO', left: 0, top: 0, width: 4, height: 2),
        ],
      );
      final out = await service.makeSearchable(
        '/scans/report.pdf',
        outputDir: root,
      );
      final bytes = await out.readAsBytes();
      final text = String.fromCharCodes(bytes);
      expect(text.startsWith('%PDF'), isTrue);
      expect(text.contains('%%EOF'), isTrue);
      expect(png.length, greaterThan(0));
    });

    test('OCR failure on a page still yields an image-only page', () async {
      final service = PdfSearchableService(
        renderer: (path) async => [fakePage()],
        ocrRunner: (rgba, w, h) async => throw StateError('ml unavailable'),
        builder: (pages) async =>
            Uint8List.fromList('%PDF-0'.codeUnits),
      );
      final out = await service.makeSearchable('/s/x.pdf', outputDir: root);
      expect(await out.readAsString(), '%PDF-0');
    });
  });
}
