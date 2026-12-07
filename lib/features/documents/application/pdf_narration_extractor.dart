import 'dart:math' as math;

import 'document_narration_extractor.dart';

/// Positioned text fragment in PDF bottom-up page coordinates (`top > bottom`).
class PdfTextBox {
  final String text;
  final double left;
  final double top;
  final double right;
  final double bottom;

  const PdfTextBox({
    required this.text,
    required this.left,
    required this.top,
    required this.right,
    required this.bottom,
  });

  double get height => (top - bottom).abs();
  double get width => (right - left).abs();
  double get centerY => (top + bottom) / 2.0;
  double get centerX => (left + right) / 2.0;
}

class _VisualLine {
  final String text;
  final double left;
  final double top;
  final double right;
  final double bottom;
  final double height;

  const _VisualLine({
    required this.text,
    required this.left,
    required this.top,
    required this.right,
    required this.bottom,
    required this.height,
  });

  double get centerY => (top + bottom) / 2.0;
}

/// Converts PDF geometric text fragments into a structured [NarrationPlan]
/// preserving headings, columns, paragraphs, lists, and omitted chrome.
class PdfNarrationExtractor {
  PdfNarrationExtractor._();

  static final RegExp _pageNumberOnlyRe = RegExp(
    r'^(?:page\s*)?(?:\d{1,4}|[ivxlcdm]{1,6})(?:\s*(?:/|of)\s*\d{1,4})?$',
    caseSensitive: false,
  );
  static final RegExp _footnoteStarterRe = RegExp(
    r'^(?:\[\d+\]|\d{1,2}[.)]\s+|[*†‡§]\s*|note:|footnote:|source:)',
    caseSensitive: false,
  );
  static final RegExp _bulletMarkerRe = RegExp(r'^[•◦▪▫‣●○]\s+');
  static final RegExp _listPrefixRe = RegExp(
    r'^(?:[•◦▪▫‣●○\-–—\*]\s+|\d{1,3}[.)]\s+|[a-zA-Z][.)]\s+)',
  );
  static final RegExp _inlineCitationRe = RegExp(
    r'\s*\[\d+(?:[\s,\-–]+\d+)*\]',
  );
  static final RegExp _hyphenEndRe = RegExp(r'([A-Za-z])-$');
  static final RegExp _lowerStartRe = RegExp(r'^[a-z]');

  /// Extracts a [NarrationPlan] for one PDF page using geometric fragments when
  /// available, or [fallbackPlainText] when fragment geometry is absent.
  static NarrationPlan extractPage({
    required int pageNumber,
    required List<PdfTextBox> boxes,
    required double pageWidth,
    required double pageHeight,
    NarrationMode mode = NarrationMode.mainText,
    String fallbackPlainText = '',
    String language = 'en',
  }) {
    final cleanBoxes = boxes
        .where((b) => b.text.trim().isNotEmpty)
        .toList(growable: false);

    if (cleanBoxes.isEmpty) {
      if (fallbackPlainText.trim().isNotEmpty) {
        return extractPlainText(
          pageNumber: pageNumber,
          plainText: fallbackPlainText,
          mode: mode,
          language: language,
        );
      }
      return NarrationPlan(
        mode: mode,
        language: language,
        spokenBlocks: const [],
        omittedBlocks: const [],
      );
    }

    final medianHeight = _medianBodyHeight(cleanBoxes);
    final rawLines = _groupIntoVisualLines(cleanBoxes, medianHeight);
    if (rawLines.isEmpty) {
      return extractPlainText(
        pageNumber: pageNumber,
        plainText: fallbackPlainText,
        mode: mode,
        language: language,
      );
    }

    final headerLines = <_VisualLine>[];
    final footerLines = <_VisualLine>[];
    final footnoteLines = <_VisualLine>[];
    final bodyLines = <_VisualLine>[];

    for (final line in rawLines) {
      final trimmed = line.text.trim();
      if (trimmed.isEmpty) continue;

      final inTopBand =
          pageHeight > 0 && line.bottom >= pageHeight * 0.925;
      final inBottomBand =
          pageHeight > 0 && line.top <= pageHeight * 0.075;
      final inLowerFootnoteBand =
          pageHeight > 0 && line.top <= pageHeight * 0.24;

      if (inTopBand &&
          (line.height <= medianHeight * 1.15 ||
              _pageNumberOnlyRe.hasMatch(trimmed))) {
        headerLines.add(line);
        continue;
      }

      if (inBottomBand &&
          (line.height <= medianHeight * 1.15 ||
              _pageNumberOnlyRe.hasMatch(trimmed))) {
        footerLines.add(line);
        continue;
      }

      if (_pageNumberOnlyRe.hasMatch(trimmed) &&
          pageHeight > 0 &&
          (line.top >= pageHeight * 0.88 || line.bottom <= pageHeight * 0.12)) {
        footerLines.add(line);
        continue;
      }

      if (inLowerFootnoteBand &&
          (line.height < medianHeight * 0.85 ||
              (line.top <= pageHeight * 0.19 &&
                  _footnoteStarterRe.hasMatch(trimmed) &&
                  line.height <= medianHeight * 0.98))) {
        footnoteLines.add(line);
        continue;
      }

      bodyLines.add(line);
    }

    final blocks = <NarrationBlock>[];
    var seq = 0;

    NarrationBlock makeBlock(
      NarrationBlockKind kind,
      String text, {
      required bool includedInMainText,
    }) {
      final cleaned = mode == NarrationMode.mainText
          ? text.replaceAll(_inlineCitationRe, '').trim()
          : text.trim();
      return NarrationBlock(
        sourceId: 'p${pageNumber}_b${seq++}',
        kind: kind,
        text: cleaned,
        includedInMainText: includedInMainText,
      );
    }

    if (headerLines.isNotEmpty) {
      final joined = headerLines.map((l) => l.text.trim()).join(' ').trim();
      if (joined.isNotEmpty) {
        blocks.add(makeBlock(
          NarrationBlockKind.navigation,
          joined,
          includedInMainText: false,
        ));
      }
    }

    // Order body regions column-aware so 2-column layouts read left column
    // completely before right column instead of jumping across rows.
    final orderedRegions = _splitColumnRegions(bodyLines, pageWidth);
    for (final region in orderedRegions) {
      final regionBlocks = _linesToParagraphBlocks(
        region,
        medianHeight: medianHeight,
        mode: mode,
      );
      for (final rb in regionBlocks) {
        blocks.add(makeBlock(
          rb.kind,
          rb.text,
          includedInMainText: true,
        ));
      }
    }

    if (footnoteLines.isNotEmpty) {
      final noteBlocks = _linesToParagraphBlocks(
        footnoteLines,
        medianHeight: medianHeight * 0.8,
        mode: mode,
        forceKind: NarrationBlockKind.aside,
      );
      for (final nb in noteBlocks) {
        blocks.add(makeBlock(
          NarrationBlockKind.aside,
          nb.text,
          includedInMainText: false,
        ));
      }
    }

    if (footerLines.isNotEmpty) {
      final joined = footerLines.map((l) => l.text.trim()).join(' ').trim();
      if (joined.isNotEmpty) {
        blocks.add(makeBlock(
          NarrationBlockKind.footer,
          joined,
          includedInMainText: false,
        ));
      }
    }

    return _finalize(blocks, mode: mode, language: language);
  }

  /// Structured plain-text fallback when PDF geometry is unavailable.
  static NarrationPlan extractPlainText({
    required int pageNumber,
    required String plainText,
    NarrationMode mode = NarrationMode.mainText,
    String language = 'en',
  }) {
    final normalized = plainText.replaceAll('\r\n', '\n').trim();
    if (normalized.isEmpty) {
      return NarrationPlan(mode: mode, language: language, spokenBlocks: const []);
    }

    final rawParagraphs = normalized.split(RegExp(r'\n{2,}'));
    final blocks = <NarrationBlock>[];
    var seq = 0;

    for (final rawPara in rawParagraphs) {
      final lines = rawPara
          .split('\n')
          .map((l) => l.trim())
          .where((l) => l.isNotEmpty)
          .toList(growable: false);
      if (lines.isEmpty) continue;

      final merged = _mergeWrappedLines(lines);
      if (merged.isEmpty) continue;

      final isPageChrome =
          _pageNumberOnlyRe.hasMatch(merged) || _footnoteStarterRe.hasMatch(merged);
      final isFootnote = _footnoteStarterRe.hasMatch(merged);
      final kind = isFootnote
          ? NarrationBlockKind.aside
          : isPageChrome
              ? NarrationBlockKind.footer
              : _listPrefixRe.hasMatch(merged)
                  ? NarrationBlockKind.listItem
                  : _looksLikeTitleLine(merged)
                      ? NarrationBlockKind.heading
                      : NarrationBlockKind.paragraph;

      final cleanedText = kind == NarrationBlockKind.listItem
          ? merged.replaceFirst(_bulletMarkerRe, '').trim()
          : merged;
      final spokenText = mode == NarrationMode.mainText
          ? cleanedText.replaceAll(_inlineCitationRe, '').trim()
          : cleanedText;

      if (spokenText.isEmpty) continue;
      blocks.add(NarrationBlock(
        sourceId: 'p${pageNumber}_b${seq++}',
        kind: kind,
        text: spokenText,
        includedInMainText: !isFootnote && !isPageChrome,
      ));
    }

    return _finalize(blocks, mode: mode, language: language);
  }

  static NarrationPlan _finalize(
    List<NarrationBlock> blocks, {
    required NarrationMode mode,
    required String language,
  }) {
    final nonEmpty =
        blocks.where((b) => b.text.trim().isNotEmpty).toList(growable: false);
    if (mode == NarrationMode.verbatim) {
      return NarrationPlan(
        mode: mode,
        language: language,
        spokenBlocks: List.unmodifiable(nonEmpty),
      );
    }
    return NarrationPlan(
      mode: mode,
      language: language,
      spokenBlocks: List.unmodifiable(
        nonEmpty.where((b) => b.includedInMainText),
      ),
      omittedBlocks: List.unmodifiable(
        nonEmpty.where((b) => !b.includedInMainText),
      ),
    );
  }

  static double _medianBodyHeight(List<PdfTextBox> boxes) {
    final heights = <double>[
      for (final b in boxes)
        if (b.height > 1.0 && b.text.trim().length >= 3) b.height,
    ];
    if (heights.isEmpty) {
      for (final b in boxes) {
        if (b.height > 1.0) heights.add(b.height);
      }
    }
    if (heights.isEmpty) return 11.0;
    heights.sort();
    return heights[heights.length ~/ 2];
  }

  static List<_VisualLine> _groupIntoVisualLines(
    List<PdfTextBox> boxes,
    double medianHeight,
  ) {
    final sorted = List<PdfTextBox>.from(boxes)
      ..sort((a, b) {
        final yCmp = b.centerY.compareTo(a.centerY);
        if (yCmp != 0) return yCmp;
        return a.left.compareTo(b.left);
      });

    final rows = <List<PdfTextBox>>[];
    for (final box in sorted) {
      List<PdfTextBox>? targetRow;
      var bestDist = double.infinity;
      for (final row in rows) {
        final anchorY = row.first.centerY;
        final anchorH = row.first.height > 1.0 ? row.first.height : medianHeight;
        final tol = math.max(anchorH * 0.55, 4.0);
        final dist = (anchorY - box.centerY).abs();
        if (dist <= tol && dist < bestDist) {
          targetRow = row;
          bestDist = dist;
        }
      }
      if (targetRow != null) {
        targetRow.add(box);
      } else {
        rows.add([box]);
      }
    }

    final lines = <_VisualLine>[];
    for (final row in rows) {
      row.sort((a, b) => a.left.compareTo(b.left));
      // Split distinct column runs on the same baseline when separated by a
      // clear horizontal column gutter so left-column text never merges with
      // right-column text.
      final segments = <List<PdfTextBox>>[
        [row.first],
      ];
      for (var i = 1; i < row.length; i++) {
        final prev = row[i - 1];
        final cur = row[i];
        final gap = cur.left - prev.right;
        if (gap > math.max(medianHeight * 3.0, 24.0)) {
          segments.add([cur]);
        } else {
          segments.last.add(cur);
        }
      }

      for (final seg in segments) {
        final sb = StringBuffer();
        double minLeft = seg.first.left;
        double maxRight = seg.first.right;
        double maxTop = seg.first.top;
        double minBottom = seg.first.bottom;
        final heights = <double>[];

        for (var i = 0; i < seg.length; i++) {
          final box = seg[i];
          final raw = box.text;
          if (raw.trim().isEmpty) continue;
          minLeft = math.min(minLeft, box.left);
          maxRight = math.max(maxRight, box.right);
          maxTop = math.max(maxTop, box.top);
          minBottom = math.min(minBottom, box.bottom);
          if (box.height > 0.5) heights.add(box.height);

          if (sb.isEmpty) {
            sb.write(raw.trimLeft());
            continue;
          }
          final prev = seg[i - 1];
          final gap = box.left - prev.right;
          final refH = math.min(
            prev.height > 0.5 ? prev.height : medianHeight,
            box.height > 0.5 ? box.height : medianHeight,
          );
          final prevStr = sb.toString();
          final needsSpace = !prevStr.endsWith(' ') &&
              !raw.startsWith(' ') &&
              gap > refH * 0.14;
          if (needsSpace) sb.write(' ');
          sb.write(raw.trimLeft());
        }

        final text = sb.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
        if (text.isEmpty) continue;
        heights.sort();
        final lineH = heights.isEmpty ? medianHeight : heights[heights.length ~/ 2];
        lines.add(_VisualLine(
          text: text,
          left: minLeft,
          top: maxTop,
          right: maxRight,
          bottom: minBottom,
          height: lineH,
        ));
      }
    }

    lines.sort((a, b) => b.centerY.compareTo(a.centerY));
    return lines;
  }

  static List<List<_VisualLine>> _splitColumnRegions(
    List<_VisualLine> bodyLines,
    double pageWidth,
  ) {
    if (bodyLines.length < 4 || pageWidth <= 0) {
      return [bodyLines];
    }
    final midX = pageWidth * 0.5;
    final leftLines = <_VisualLine>[];
    final rightLines = <_VisualLine>[];
    final spanning = <_VisualLine>[];

    for (final line in bodyLines) {
      if (line.right <= midX + pageWidth * 0.03) {
        leftLines.add(line);
      } else if (line.left >= midX - pageWidth * 0.03) {
        rightLines.add(line);
      } else {
        spanning.add(line);
      }
    }

    if (leftLines.length < 2 || rightLines.isEmpty) {
      return [bodyLines];
    }

    final leftMaxRight = leftLines.map((l) => l.right).reduce(math.max);
    final rightMinLeft = rightLines.map((l) => l.left).reduce(math.min);
    final clearGutter = rightMinLeft - leftMaxRight > pageWidth * 0.04;

    final leftTop = leftLines.map((l) => l.top).reduce(math.max);
    final leftBot = leftLines.map((l) => l.bottom).reduce(math.min);
    final rightTop = rightLines.map((l) => l.top).reduce(math.max);
    final rightBot = rightLines.map((l) => l.bottom).reduce(math.min);
    final overlapTop = math.min(leftTop, rightTop);
    final overlapBot = math.max(leftBot, rightBot);
    final maxSpan = math.max(leftTop - leftBot, rightTop - rightBot);
    final overlapRatio =
        maxSpan > 0 ? ((overlapTop - overlapBot) / maxSpan) : 0.0;

    if (overlapRatio < 0.15 && !clearGutter) {
      return [bodyLines];
    }

    final colTopBoundary = math.max(leftTop, rightTop);
    final colBotBoundary = math.min(leftBot, rightBot);
    final topSpanning = spanning
        .where((l) => l.bottom >= colTopBoundary - 4.0)
        .toList()
      ..sort((a, b) => b.centerY.compareTo(a.centerY));
    final bottomSpanning = spanning
        .where((l) => l.top <= colBotBoundary + 4.0)
        .toList()
      ..sort((a, b) => b.centerY.compareTo(a.centerY));
    final midSpanning = spanning
        .where((l) =>
            l.bottom < colTopBoundary - 4.0 && l.top > colBotBoundary + 4.0)
        .toList();

    // If wide lines cut repeatedly through the middle of the page, treat as
    // single flowing layout rather than columns.
    if (midSpanning.length > math.min(leftLines.length, rightLines.length) ~/ 2) {
      return [bodyLines];
    }

    leftLines.sort((a, b) => b.centerY.compareTo(a.centerY));
    rightLines.sort((a, b) => b.centerY.compareTo(a.centerY));

    return [
      if (topSpanning.isNotEmpty) topSpanning,
      if (midSpanning.isNotEmpty) ...[
        leftLines,
        midSpanning,
        rightLines,
      ] else ...[
        leftLines,
        rightLines,
      ],
      if (bottomSpanning.isNotEmpty) bottomSpanning,
    ];
  }

  static List<NarrationBlock> _linesToParagraphBlocks(
    List<_VisualLine> lines, {
    required double medianHeight,
    required NarrationMode mode,
    NarrationBlockKind? forceKind,
  }) {
    if (lines.isEmpty) return const [];

    final baselineSteps = <double>[];
    for (var i = 1; i < lines.length; i++) {
      final step = lines[i - 1].centerY - lines[i].centerY;
      if (step > 2.0 && step < medianHeight * 2.5) {
        baselineSteps.add(step);
      }
    }
    baselineSteps.sort();
    final typicalStep = baselineSteps.isEmpty
        ? medianHeight * 1.25
        : baselineSteps[baselineSteps.length ~/ 2];

    final regionLeft = lines.map((l) => l.left).reduce(math.min);
    final regionRight = lines.map((l) => l.right).reduce(math.max);

    final out = <NarrationBlock>[];
    var currentLines = <_VisualLine>[lines.first];

    void flushCurrent() {
      if (currentLines.isEmpty) return;
      final first = currentLines.first;
      final texts = [for (final l in currentLines) l.text];
      final merged = _mergeWrappedLines(texts);
      if (merged.isEmpty) {
        currentLines = <_VisualLine>[];
        return;
      }

      NarrationBlockKind kind;
      if (forceKind != null) {
        kind = forceKind;
      } else if (_listPrefixRe.hasMatch(merged)) {
        kind = NarrationBlockKind.listItem;
      } else if (first.height >= medianHeight * 1.18 ||
          (currentLines.length <= 2 && _looksLikeTitleLine(merged))) {
        kind = NarrationBlockKind.heading;
      } else {
        kind = NarrationBlockKind.paragraph;
      }

      final cleanText = kind == NarrationBlockKind.listItem
          ? merged.replaceFirst(_bulletMarkerRe, '').trim()
          : merged;

      out.add(NarrationBlock(
        sourceId: '',
        kind: kind,
        text: cleanText,
        includedInMainText: forceKind == null,
      ));
      currentLines = <_VisualLine>[];
    }

    for (var i = 1; i < lines.length; i++) {
      final prev = lines[i - 1];
      final cur = lines[i];
      final curIsHeading = cur.height >= medianHeight * 1.18 ||
          _looksLikeTitleLine(cur.text);
      final prevWasHeading = currentLines.first.height >= medianHeight * 1.18;
      final curIsList = _listPrefixRe.hasMatch(cur.text);
      final gap = prev.centerY - cur.centerY;
      final largeVerticalGap = gap > math.max(typicalStep * 1.45, medianHeight * 1.55);
      final firstLineIndent = (cur.left - regionLeft) > medianHeight * 1.2 &&
          prev.right < (regionRight - medianHeight * 1.2);
      final sentenceEndSplit =
          RegExp(r'[.!?:]["”)]?$').hasMatch(prev.text) &&
              gap > typicalStep * 1.18;

      if (curIsHeading ||
          prevWasHeading ||
          curIsList ||
          largeVerticalGap ||
          firstLineIndent ||
          sentenceEndSplit) {
        flushCurrent();
      }
      currentLines.add(cur);
    }
    flushCurrent();
    return out;
  }

  static String _mergeWrappedLines(List<String> lines) {
    final sb = StringBuffer();
    for (final raw in lines) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      if (sb.isEmpty) {
        sb.write(line);
        continue;
      }
      final current = sb.toString();
      final hyp = _hyphenEndRe.firstMatch(current);
      if (hyp != null && _lowerStartRe.hasMatch(line)) {
        // De-hyphenate wrapped English words (`docu-` + `ment` -> `document`).
        final prefix = current.substring(0, current.length - 1);
        sb
          ..clear()
          ..write(prefix)
          ..write(line);
      } else {
        sb.write(' $line');
      }
    }
    return sb.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  static bool _looksLikeTitleLine(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty || trimmed.length > 90) return false;
    if (trimmed.endsWith('.') || trimmed.endsWith(',') || trimmed.endsWith(';')) {
      return false;
    }
    final letters = trimmed.replaceAll(RegExp(r'[^A-Za-z]'), '');
    if (letters.length < 3) return false;
    final words = trimmed.split(RegExp(r'\s+'));
    if (words.length > 12) return false;
    return letters == letters.toUpperCase() ||
        RegExp(r'^(?:chapter|section|appendix|part)\s+\d+', caseSensitive: false)
            .hasMatch(trimmed);
  }
}
