import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show debugPrint;

import 'package:google_mlkit_commons/google_mlkit_commons.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:pdf/pdf.dart' show PdfColor, PdfPageFormat;
import 'package:pdf/widgets.dart' as pw;
import 'package:pdfrx/pdfrx.dart';

import '../../documents/data/services/file_action_service.dart';

/// One OCR line in rendered-image pixels (top-left origin).
class PdfOcrLine {
  final String text;
  final double left;
  final double top;
  final double width;
  final double height;

  const PdfOcrLine({
    required this.text,
    required this.left,
    required this.top,
    required this.width,
    required this.height,
  });
}

/// A rendered PDF page (RGBA pixels + page size in points).
class PdfRenderedPage {
  final Uint8List rgba;
  final int width;
  final int height;
  final double widthPt;
  final double heightPt;

  const PdfRenderedPage({
    required this.rgba,
    required this.width,
    required this.height,
    required this.widthPt,
    required this.heightPt,
  });
}

/// A page ready for the searchable builder: encoded PNG + page geometry +
/// OCR lines in image pixels.
class PdfPageImage {
  final Uint8List pngBytes;
  final double widthPt;
  final double heightPt;
  final int imageWidth;
  final int imageHeight;
  final List<PdfOcrLine> lines;

  const PdfPageImage({
    required this.pngBytes,
    required this.widthPt,
    required this.heightPt,
    required this.imageWidth,
    required this.imageHeight,
    required this.lines,
  });
}

typedef PdfPagesRenderer = Future<List<PdfRenderedPage>> Function(
    String path);
typedef PdfOcrRunner = Future<List<PdfOcrLine>> Function(
    Uint8List rgba, int width, int height);
typedef PdfSearchableBuilder = Future<Uint8List> Function(
    List<PdfPageImage> pages);

/// Converts scanned/image PDFs into searchable PDFs: renders every page
/// (pdfrx), OCRs it (ML Kit Latin), and rebuilds the document with the
/// page image plus an invisible (alpha-0) text layer positioned over the
/// recognized lines — text stays selectable/searchable in any reader
/// while looking identical to the original. Originals are never modified;
/// output lands beside the source as `<name>-searchable.pdf`
/// (collision-safe). `AN-PARITY-OCR` Android counterpart of Windows
/// `WindowsOcrService` searchable export.
class PdfSearchableService {
  PdfSearchableService({
    PdfPagesRenderer? renderer,
    PdfOcrRunner? ocrRunner,
    PdfSearchableBuilder? builder,
    this.maxPages = 100,
  })  : _renderer = renderer,
        _ocrRunner = ocrRunner,
        _builder = builder;

  final int maxPages;
  final PdfPagesRenderer? _renderer;
  final PdfOcrRunner? _ocrRunner;
  final PdfSearchableBuilder? _builder;

  /// Maps an OCR line (image pixels) to PDF points (origin bottom-left).
  static ({double x, double y, double w, double h, double fontSize})
      pdfRectFor({
    required PdfOcrLine line,
    required double imageWidth,
    required double imageHeight,
    required double pageWidthPt,
    required double pageHeightPt,
  }) {
    final sx = pageWidthPt / imageWidth;
    final sy = pageHeightPt / imageHeight;
    return (
      x: line.left * sx,
      y: pageHeightPt - (line.top + line.height) * sy,
      w: line.width * sx,
      h: line.height * sy,
      fontSize: (line.height * sy * 0.92).clamp(6.0, 72.0),
    );
  }

  Future<File> makeSearchable(
    String sourcePath, {
    Directory? outputDir,
    void Function(int done, int total)? onProgress,
  }) async {
    final renderer = _renderer ?? _defaultRenderer;
    final rendered = await renderer(sourcePath);
    final pages = rendered.take(maxPages).toList();
    final ocr = _ocrRunner ?? _mlKitOcr;
    final images = <PdfPageImage>[];
    for (var i = 0; i < pages.length; i++) {
      final page = pages[i];
      List<PdfOcrLine> lines = const [];
      try {
        lines = await ocr(page.rgba, page.width, page.height);
      } catch (e) {
        debugPrint('[PdfSearchable] OCR failed on page ${i + 1}: $e');
        lines = const [];
      }
      final pngBytes = img.encodePng(
        img.Image.fromBytes(
          width: page.width,
          height: page.height,
          numChannels: 4,
          bytes: page.rgba.buffer,
        ),
      );
      images.add(PdfPageImage(
        pngBytes: Uint8List.fromList(pngBytes),
        widthPt: page.widthPt,
        heightPt: page.heightPt,
        imageWidth: page.width,
        imageHeight: page.height,
        lines: lines,
      ));
      onProgress?.call(i + 1, pages.length);
    }
    final builder = _builder ?? _buildPdf;
    final bytes = await builder(images);
    final dir = outputDir ?? File(sourcePath).parent;
    final stem = p.basenameWithoutExtension(sourcePath);
    final dest = FileActionService.resolveNonCollidingPath(
        dir.path, '$stem-searchable.pdf');
    final out = File(dest)..writeAsBytesSync(bytes, flush: true);
    return out;
  }

  /// Render width (px) for a page: 300 DPI (96% of print quality —
  /// text stays crisp when the searchable copy is zoomed/read), at
  /// least 2x, capped at 3000px to bound memory on huge pages. The old
  /// 2x (≈144 DPI) render is what made searchable copies look blurry.
  static double renderWidthForPage(double pageWidthPt) {
    final at300 = pageWidthPt * 300 / 72;
    return math.min(at300, 3000.0);
  }

  Future<List<PdfRenderedPage>> _defaultRenderer(String path) async {
    final doc = await PdfDocument.openFile(path);
    try {
      final total = math.min(doc.pages.length, maxPages);
      final out = <PdfRenderedPage>[];
      for (var i = 0; i < total; i++) {
        final page = doc.pages[i];
        final fullW = renderWidthForPage(page.width);
        final fullH = fullW * page.height / page.width;
        final image = await page.render(
          fullWidth: fullW,
          fullHeight: fullH,
        );
        if (image == null) {
          throw StateError('Could not render PDF page ${i + 1}.');
        }
        try {
          out.add(PdfRenderedPage(
            rgba: Uint8List.fromList(image.pixels),
            width: image.width,
            height: image.height,
            widthPt: page.width,
            heightPt: page.height,
          ));
        } finally {
          image.dispose();
        }
      }
      return out;
    } finally {
      doc.dispose();
    }
  }

  Future<List<PdfOcrLine>> _mlKitOcr(
      Uint8List rgba, int width, int height) async {
    final recognizer = TextRecognizer(script: TextRecognitionScript.latin);
    File? tmp;
    try {
      // Proven path (same as Iris OCR): encode a temp PNG and feed ML Kit
      // a file path. Raw-bytes BGRA mode silently returned no lines on
      // device, so it is no longer used here.
      final pngBytes = img.encodePng(
        img.Image.fromBytes(
          width: width,
          height: height,
          numChannels: 4,
          bytes: rgba.buffer,
        ),
      );
      tmp = File(
          '${Directory.systemTemp.path}/makaw_pdf_ocr_${DateTime.now().microsecondsSinceEpoch}.png')
        ..writeAsBytesSync(pngBytes, flush: true);
      final result = await recognizer
          .processImage(InputImage.fromFilePath(tmp.path));
      final lines = <PdfOcrLine>[];
      for (final block in result.blocks) {
        for (final line in block.lines) {
          final box = line.boundingBox;
          lines.add(PdfOcrLine(
            text: line.text,
            left: box.left,
            top: box.top,
            width: box.width,
            height: box.height,
          ));
        }
      }
      return lines;
    } finally {
      await recognizer.close();
      try {
        tmp?.deleteSync();
      } catch (_) {}
    }
  }

  static pw.Widget _lineWidget(PdfPageImage page, PdfOcrLine line) {
    final rect = pdfRectFor(
      line: line,
      imageWidth: page.imageWidth.toDouble(),
      imageHeight: page.imageHeight.toDouble(),
      pageWidthPt: page.widthPt,
      pageHeightPt: page.heightPt,
    );
    return pw.Positioned(
      left: rect.x,
      right: (page.widthPt - rect.x - rect.w).clamp(0, page.widthPt),
      bottom: rect.y,
      child: pw.Text(
        line.text,
        softWrap: false,
        style: pw.TextStyle(
          color: const PdfColor(0, 0, 0, 0),
          fontSize: rect.fontSize,
        ),
      ),
    );
  }

  static Future<Uint8List> _buildPdf(List<PdfPageImage> pages) async {
    final doc = pw.Document();
    for (final page in pages) {
      doc.addPage(
        pw.Page(
          pageFormat: PdfPageFormat(page.widthPt, page.heightPt),
          margin: pw.EdgeInsets.zero,
          build: (ctx) => pw.Stack(
            fit: pw.StackFit.expand,
            children: [
              pw.Image(pw.MemoryImage(page.pngBytes)),
              for (final line in page.lines) _lineWidget(page, line),
            ],
          ),
        ),
      );
    }
    return doc.save();
  }
}
