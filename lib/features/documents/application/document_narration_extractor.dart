import 'package:universal_html/html.dart' as html;
import 'package:universal_html/parsing.dart' as html_parser;
import 'package:xml/xml.dart';

/// Reading mode for structured document Listen narration (`L0`/`L1`).
enum NarrationMode {
  mainText,
  verbatim,
}

/// Structural role of a narrated block anchored to the source document.
enum NarrationBlockKind {
  heading,
  paragraph,
  listItem,
  table,
  aside,
  navigation,
  footer,
}

/// A single structured block ready for speech synthesis or omission disclosure.
class NarrationBlock {
  final String sourceId;
  final NarrationBlockKind kind;
  final String text;
  final bool includedInMainText;

  const NarrationBlock({
    required this.sourceId,
    required this.kind,
    required this.text,
    required this.includedInMainText,
  });
}

/// Normalizes document text into natural spoken prosody without stripping
/// meaningful technical acronyms or breaking abbreviations/version numbers.
class SpeechProsodyNormalizer {
  SpeechProsodyNormalizer._();

  static const Set<String> _keepAcronyms = {
    'PDF', 'API', 'AI', 'URL', 'HTTP', 'HTTPS', 'HTML', 'CSS', 'JSON', 'XML',
    'SQL', 'CLI', 'SDK', 'APK', 'UI', 'UX', 'OS', 'CPU', 'GPU', 'RAM', 'SSD',
    'USB', 'WIFI', 'GPS', 'PIN', 'CSV', 'EPUB', 'DOCX', 'RTF', 'ODT', 'TTS',
    'UK', 'US', 'USA', 'EU', 'UN', 'GDP', 'KPI', 'ROI', 'FAQ', 'OK', 'ID',
    'DNS', 'VPN', 'SSL', 'TLS', 'QA', 'CI', 'CD', 'PR', 'PRD',
  };

  static final RegExp _urlRe = RegExp(
    r'https?://([A-Za-z0-9.-]+)(?:/[^\s)>\]]*)?',
    caseSensitive: false,
  );
  static final RegExp _inlineCiteRe = RegExp(
    r'\s*\[\d+(?:[\s,\-–]+\d+)*\]',
  );
  static final RegExp _egRe = RegExp(r'\be\.g\.', caseSensitive: false);
  static final RegExp _ieRe = RegExp(r'\bi\.e\.', caseSensitive: false);
  static final RegExp _allCapsWordRe = RegExp(r'\b[A-Z]{4,}\b');
  static final RegExp _protectedAbbrRe = RegExp(
    r'\b(?:Dr|Mr|Mrs|Ms|Prof|St|Jr|Sr|vs|No|Fig|Eq|Ch|Sec|Vol|etc|e\.g|i\.e)\.',
    caseSensitive: false,
  );
  static final RegExp _decimalDotRe = RegExp(r'(?<=\d)\.(?=\d)');

  static String normalizeForSpeech(
    String raw, {
    bool isHeading = false,
    NarrationMode mode = NarrationMode.mainText,
  }) {
    var out = raw.replaceAll('\r\n', '\n').replaceAll(RegExp(r'\s+'), ' ').trim();
    if (out.isEmpty) return '';

    if (mode == NarrationMode.mainText) {
      out = out.replaceAll(_inlineCiteRe, '');
      out = out.replaceAllMapped(_urlRe, (m) => 'link to ${m.group(1)}');
      out = out.replaceAll(_egRe, 'for example');
      out = out.replaceAll(_ieRe, 'that is');
      out = _expandForSpeech(out);
    }

    // Prevent TTS from spelling out ALL-CAPS headings/labels letter-by-letter,
    // while keeping known acronyms like PDF, API, SQL, USA intact.
    final lettersOnly = out.replaceAll(RegExp(r'[^A-Za-z]'), '');
    final isMostlyAllCaps = lettersOnly.length >= 5 &&
        lettersOnly == lettersOnly.toUpperCase();
    if (isMostlyAllCaps || isHeading) {
      final wordRe = isMostlyAllCaps ? RegExp(r'\b[A-Z]{2,}\b') : _allCapsWordRe;
      out = out.replaceAllMapped(wordRe, (m) {
        final w = m.group(0)!;
        if (_keepAcronyms.contains(w)) return w;
        return w[0].toUpperCase() + w.substring(1).toLowerCase();
      });
    }

    return out.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  /// Deterministic speech expansions TTS engines handle poorly: currency
  /// and percent symbols, standalone &, number ranges, title
  /// abbreviations, ordinal suffixes and ellipsis pauses. Digits are left
  /// as digits (en voices read numbers naturally); only the symbols and
  /// abbreviations that get spelled out or skipped are rewritten.
  static String _expandForSpeech(String input) {
    var out = input;
    // Currency: $1,234.50 -> 1,234.50 dollars ; €/£ likewise.
    out = out.replaceAllMapped(
      RegExp(r'\$\s*(\d[\d,]*(?:\.\d+)?)'),
      (m) => '${m.group(1)} dollars',
    );
    out = out.replaceAllMapped(
      RegExp(r'€\s*(\d[\d,]*(?:\.\d+)?)'),
      (m) => '${m.group(1)} euros',
    );
    out = out.replaceAllMapped(
      RegExp(r'£\s*(\d[\d,]*(?:\.\d+)?)'),
      (m) => '${m.group(1)} pounds',
    );
    // Percent: 45% -> 45 percent.
    out = out.replaceAllMapped(
      RegExp(r'(\d+(?:\.\d+)?)\s*%'),
      (m) => '${m.group(1)} percent',
    );
    // Standalone ampersand between words -> "and".
    out = out.replaceAllMapped(
      RegExp(r'\s&\s'),
      (_) => ' and ',
    );
    // Plus between numbers: 2+2 -> 2 plus 2.
    out = out.replaceAllMapped(
      RegExp(r'(\d)\s*\+\s*(\d)'),
      (m) => '${m.group(1)} plus ${m.group(2)}',
    );
    // Title abbreviations before a capitalized name.
    out = out.replaceAllMapped(
      RegExp(r'\bDr\.(?=\s+[A-Z])'),
      (_) => 'Doctor',
    );
    out = out.replaceAllMapped(
      RegExp(r'\bProf\.(?=\s+[A-Z])'),
      (_) => 'Professor',
    );
    out = out.replaceAllMapped(
      RegExp(r'\bMr\.(?=\s+[A-Z])'),
      (_) => 'Mister',
    );
    out = out.replaceAllMapped(
      RegExp(r'\bMrs\.(?=\s+[A-Z])'),
      (_) => 'Missus',
    );
    out = out.replaceAllMapped(
      RegExp(r'\bMs\.(?=\s+[A-Z])'),
      (_) => 'Ms',
    );
    // Ordinals 1st..31st -> words (3rd, 21st etc. read unreliably).
    const ordinals = {
      1: 'first', 2: 'second', 3: 'third', 4: 'fourth', 5: 'fifth',
      6: 'sixth', 7: 'seventh', 8: 'eighth', 9: 'ninth', 10: 'tenth',
      11: 'eleventh', 12: 'twelfth', 13: 'thirteenth', 14: 'fourteenth',
      15: 'fifteenth', 16: 'sixteenth', 17: 'seventeenth',
      18: 'eighteenth', 19: 'nineteenth', 20: 'twentieth',
      21: 'twenty-first', 22: 'twenty-second', 23: 'twenty-third',
      24: 'twenty-fourth', 25: 'twenty-fifth', 26: 'twenty-sixth',
      27: 'twenty-seventh', 28: 'twenty-eighth', 29: 'twenty-ninth',
      30: 'thirtieth', 31: 'thirty-first',
    };
    out = out.replaceAllMapped(
      RegExp(r'\b(\d{1,2})(?:st|nd|rd|th)\b', caseSensitive: false),
      (m) {
        final n = int.tryParse(m.group(1) ?? '');
        final word = n == null ? null : ordinals[n];
        return word ?? m.group(0)!;
      },
    );
    // Ellipsis reads as a flat "..." — a comma gives TTS a natural pause.
    out = out.replaceAll(RegExp(r'\.\.\.+|…'), ',');
    return out;
  }

  /// Splits sentences without falsely breaking on titles (`Dr.`), abbreviations
  /// (`e.g.`), or version/decimal numbers (`1.0.25`, `3.14`).
  static List<String> splitSentencesSmart(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return const [];
    const sentinel = '\uE000';
    var masked = trimmed.replaceAllMapped(
      _protectedAbbrRe,
      (m) => m.group(0)!.replaceAll('.', sentinel),
    );
    masked = masked.replaceAll(_decimalDotRe, sentinel);

    return masked
        .split(RegExp(r'(?<=[.!?]["”)]?)\s+|\n+'))
        .map((s) => s.replaceAll(sentinel, '.').trim())
        .where((s) => s.isNotEmpty)
        .toList(growable: false);
  }

  static int defaultPauseForBlock(
    NarrationBlockKind kind, {
    bool isEndOfBlock = true,
  }) {
    if (!isEndOfBlock) return 140;
    return switch (kind) {
      NarrationBlockKind.heading => 520,
      NarrationBlockKind.listItem => 340,
      NarrationBlockKind.table => 450,
      NarrationBlockKind.paragraph => 420,
      NarrationBlockKind.aside ||
      NarrationBlockKind.navigation ||
      NarrationBlockKind.footer =>
        380,
    };
  }
}

/// A single bounded TTS utterance anchored to its originating [NarrationBlock].
class NarrationSpeechChunk {
  final String sourceId;
  final NarrationBlockKind kind;
  final String text;
  final int pauseAfterMs;

  const NarrationSpeechChunk({
    required this.sourceId,
    required this.kind,
    required this.text,
    this.pauseAfterMs = 0,
  });

  bool get isHeading => kind == NarrationBlockKind.heading;
}

/// Deterministic ordered narration plan distinguishing spoken content from
/// disclosed non-main-text chrome (navigation, auxiliary asides, footers).
class NarrationPlan {
  final NarrationMode mode;
  final String language;
  final List<NarrationBlock> spokenBlocks;
  final List<NarrationBlock> omittedBlocks;
  final List<String> unsupportedNotes;

  const NarrationPlan({
    required this.mode,
    required this.language,
    required this.spokenBlocks,
    this.omittedBlocks = const [],
    this.unsupportedNotes = const [],
  });

  List<String> get orderedSourceIds =>
      [for (final b in spokenBlocks) b.sourceId];

  List<String> get omittedSourceIds =>
      [for (final b in omittedBlocks) b.sourceId];

  String get fullTranscript =>
      spokenBlocks.map((b) => b.text).where((t) => t.isNotEmpty).join('\n\n');

  String get omittedSummary {
    if (omittedBlocks.isEmpty) return '';
    final labels = <String>{
      for (final b in omittedBlocks)
        switch (b.kind) {
          NarrationBlockKind.navigation => 'nav',
          NarrationBlockKind.aside => 'aside',
          NarrationBlockKind.footer => 'footer',
          _ => 'note',
        },
    };
    return 'Skipped ${omittedBlocks.length} ${labels.join('/')}';
  }
}

class _DocNode {
  final String? tag;
  final Map<String, String> attrs;
  final List<_DocNode> children;
  final String? text;

  const _DocNode.element({
    required this.tag,
    required this.attrs,
    required this.children,
  }) : text = null;

  const _DocNode.text(this.text)
      : tag = null,
        attrs = const {},
        children = const [];

  bool get isText => tag == null;

  String get innerText {
    if (isText) return text ?? '';
    final buf = StringBuffer();
    void append(_DocNode n) {
      if (n.isText) {
        buf.write(n.text ?? '');
      } else {
        if (n.tag == 'br') {
          buf.write(' ');
          return;
        }
        final before = buf.length;
        for (final c in n.children) {
          append(c);
        }
        if (buf.length > before && _isBlockBoundaryTag(n.tag)) {
          buf.write(' ');
        }
      }
    }

    append(this);
    return _normalizeWhitespace(buf.toString());
  }

  List<_DocNode> elementsByTag(String localTag) {
    final out = <_DocNode>[];
    void walk(_DocNode n) {
      if (n.tag == localTag) {
        out.add(n);
      }
      for (final c in n.children) {
        if (!c.isText) walk(c);
      }
    }

    for (final c in children) {
      if (!c.isText) walk(c);
    }
    return out;
  }

  _DocNode? firstElementByTag(String localTag) {
    for (final c in children) {
      if (c.isText) continue;
      if (c.tag == localTag) return c;
      final nested = c.firstElementByTag(localTag);
      if (nested != null) return nested;
    }
    return null;
  }

  static bool _isBlockBoundaryTag(String? t) => const {
        'p',
        'div',
        'li',
        'tr',
        'th',
        'td',
        'caption',
        'h1',
        'h2',
        'h3',
        'h4',
        'h5',
        'h6',
        'blockquote',
      }.contains(t);
}

String _normalizeWhitespace(String input) =>
    input.replaceAll('\u00A0', ' ').replaceAll(RegExp(r'\s+'), ' ').trim();

/// Extracts structured, intelligible speech blocks from XHTML/EPUB chapters
/// and plain/Markdown documents without flattening headings, tables, or nav.
class DocumentNarrationExtractor {
  static const Set<String> _ignoredTags = {
    'head',
    'script',
    'style',
    'noscript',
    'template',
    'title',
    'svg',
    'math',
  };

  static const Set<String> _headingTags = {'h1', 'h2', 'h3', 'h4', 'h5', 'h6'};

  static const Set<String> _leafBlockTags = {
    'p',
    'blockquote',
    'pre',
    'li',
    'dt',
    'dd',
    'figcaption',
  };

  /// Parses [xhtml] (strict XHTML first, tolerant HTML5 fallback) and builds
  /// a structured [NarrationPlan] for [mode].
  static NarrationPlan extractFromXhtml(
    String xhtml, {
    NarrationMode mode = NarrationMode.mainText,
  }) {
    if (xhtml.trim().isEmpty) {
      return NarrationPlan(
        mode: mode,
        language: 'en',
        spokenBlocks: const [],
      );
    }

    _DocNode? root;
    try {
      final xmlDoc = XmlDocument.parse(xhtml);
      root = _fromXmlElement(xmlDoc.rootElement);
    } catch (_) {
      final htmlDoc = html_parser.parseHtmlDocument(xhtml);
      if (htmlDoc.documentElement != null) {
        root = _fromHtmlElement(htmlDoc.documentElement!);
      }
    }

    if (root == null) {
      return extractFromPlainText(xhtml, mode: mode);
    }

    final language = _extractLanguage(root);
    final startNode = root.tag == 'html'
        ? (root.firstElementByTag('body') ?? root)
        : root;

    final allBlocks = <NarrationBlock>[];
    var autoId = 0;

    String nextId(_DocNode node) {
      final id = node.attrs['id']?.trim();
      if (id != null && id.isNotEmpty) return id;
      return 'block-${autoId++}';
    }

    void walk(_DocNode node) {
      if (node.isText) return;
      final tag = node.tag ?? '';
      if (_ignoredTags.contains(tag)) return;
      if (node.attrs.containsKey('hidden') ||
          node.attrs['aria-hidden']?.toLowerCase() == 'true') {
        return;
      }

      if (tag == 'nav' ||
          node.attrs['role']?.toLowerCase() == 'navigation') {
        final text = node.innerText;
        if (text.isNotEmpty) {
          allBlocks.add(NarrationBlock(
            sourceId: nextId(node),
            kind: NarrationBlockKind.navigation,
            text: text,
            includedInMainText: false,
          ));
        }
        return;
      }

      if (tag == 'footer' ||
          node.attrs['role']?.toLowerCase() == 'contentinfo') {
        final text = node.innerText;
        if (text.isNotEmpty) {
          allBlocks.add(NarrationBlock(
            sourceId: nextId(node),
            kind: NarrationBlockKind.footer,
            text: text,
            includedInMainText: false,
          ));
        }
        return;
      }

      if (tag == 'aside' ||
          node.attrs['role']?.toLowerCase() == 'complementary') {
        final text = node.innerText;
        if (text.isNotEmpty) {
          final isAuxiliary = _isAuxiliaryAside(node, text);
          allBlocks.add(NarrationBlock(
            sourceId: nextId(node),
            kind: NarrationBlockKind.aside,
            text: text,
            includedInMainText: !isAuxiliary,
          ));
        }
        return;
      }

      if (_headingTags.contains(tag)) {
        final text = node.innerText;
        if (text.isNotEmpty) {
          allBlocks.add(NarrationBlock(
            sourceId: nextId(node),
            kind: NarrationBlockKind.heading,
            text: text,
            includedInMainText: true,
          ));
        }
        return;
      }

      if (tag == 'table') {
        final text = _narrateTable(node);
        if (text.isNotEmpty) {
          allBlocks.add(NarrationBlock(
            sourceId: nextId(node),
            kind: NarrationBlockKind.table,
            text: text,
            includedInMainText: true,
          ));
        }
        return;
      }

      if (_leafBlockTags.contains(tag) && !_containsStructuralBlock(node)) {
        final text = node.innerText;
        if (text.isNotEmpty) {
          allBlocks.add(NarrationBlock(
            sourceId: nextId(node),
            kind: tag == 'li'
                ? NarrationBlockKind.listItem
                : NarrationBlockKind.paragraph,
            text: text,
            includedInMainText: true,
          ));
        }
        return;
      }

      final looseText = StringBuffer();
      void flushLooseText() {
        final clean = _normalizeWhitespace(looseText.toString());
        looseText.clear();
        if (clean.isNotEmpty) {
          allBlocks.add(NarrationBlock(
            sourceId: 'block-${autoId++}',
            kind: NarrationBlockKind.paragraph,
            text: clean,
            includedInMainText: true,
          ));
        }
      }

      for (final child in node.children) {
        if (child.isText) {
          looseText.write(child.text ?? '');
        } else if (_isStructuralBlockTag(child.tag) ||
            _hasBlockAttrRole(child)) {
          flushLooseText();
          walk(child);
        } else {
          // Inline child inside a generic container (e.g. <span>, <a>)
          final childText = child.innerText;
          if (childText.isNotEmpty) {
            if (looseText.isNotEmpty) looseText.write(' ');
            looseText.write(childText);
          }
        }
      }
      flushLooseText();
    }

    walk(startNode);
    return _finalizePlan(allBlocks, mode: mode, language: language);
  }

  /// Extracts structured paragraph/heading blocks from plain text or Markdown
  /// without merging headings into the following paragraph.
  static NarrationPlan extractFromPlainText(
    String raw, {
    NarrationMode mode = NarrationMode.mainText,
    String language = 'en',
  }) {
    final normalized = raw.replaceAll('\r\n', '\n').replaceAll('\r', '\n').trim();
    if (normalized.isEmpty) {
      return NarrationPlan(
        mode: mode,
        language: language,
        spokenBlocks: const [],
      );
    }

    final chunks = normalized.split(RegExp(r'\n[ \t]*\n+'));
    final blocks = <NarrationBlock>[];
    var idx = 0;

    for (final rawChunk in chunks) {
      final lines = rawChunk
          .split('\n')
          .map((l) => l.trim())
          .where((l) => l.isNotEmpty)
          .toList();
      if (lines.isEmpty) continue;

      final first = lines.first;
      final headingMatch = RegExp(r'^#{1,6}\s+(.+)$').firstMatch(first);
      if (lines.length == 1 && headingMatch != null) {
        final clean = mode == NarrationMode.verbatim
            ? first
            : _stripInlineMarkdown(headingMatch.group(1)!);
        blocks.add(NarrationBlock(
          sourceId: 'block-${idx++}',
          kind: NarrationBlockKind.heading,
          text: clean,
          includedInMainText: true,
        ));
        continue;
      }

      // Check whether the paragraph contains mixed ATX headings + body lines or
      // bullet lists; emit each logical block cleanly.
      final paraBuf = <String>[];
      void flushPara() {
        if (paraBuf.isEmpty) return;
        final joined = paraBuf.join(' ');
        final clean = mode == NarrationMode.verbatim
            ? joined
            : _stripInlineMarkdown(joined);
        if (clean.isNotEmpty) {
          blocks.add(NarrationBlock(
            sourceId: 'block-${idx++}',
            kind: NarrationBlockKind.paragraph,
            text: clean,
            includedInMainText: true,
          ));
        }
        paraBuf.clear();
      }

      for (final line in lines) {
        final h = RegExp(r'^#{1,6}\s+(.+)$').firstMatch(line);
        if (h != null) {
          flushPara();
          final clean = mode == NarrationMode.verbatim
              ? line
              : _stripInlineMarkdown(h.group(1)!);
          if (clean.isNotEmpty) {
            blocks.add(NarrationBlock(
              sourceId: 'block-${idx++}',
              kind: NarrationBlockKind.heading,
              text: clean,
              includedInMainText: true,
            ));
          }
          continue;
        }
        final bullet =
            RegExp(r'^(?:[-*+]|\d+[.)])\s+(.+)$').firstMatch(line);
        if (bullet != null) {
          flushPara();
          final clean = mode == NarrationMode.verbatim
              ? line
              : _stripInlineMarkdown(bullet.group(1)!);
          if (clean.isNotEmpty) {
            blocks.add(NarrationBlock(
              sourceId: 'block-${idx++}',
              kind: NarrationBlockKind.listItem,
              text: clean,
              includedInMainText: true,
            ));
          }
          continue;
        }
        paraBuf.add(line);
      }
      flushPara();
    }

    return NarrationPlan(
      mode: mode,
      language: language,
      spokenBlocks: List.unmodifiable(blocks),
    );
  }

  /// Splits long [NarrationBlock] entries into TTS-safe utterances without ever
  /// collapsing two separate blocks into a single chunk.
  static List<NarrationSpeechChunk> toSpeechChunks(
    NarrationPlan plan, {
    int maxChunkLen = 440,
  }) {
    final out = <NarrationSpeechChunk>[];
    for (final block in plan.spokenBlocks) {
      final rawText = _normalizeWhitespace(block.text);
      final text = SpeechProsodyNormalizer.normalizeForSpeech(
        rawText,
        isHeading: block.kind == NarrationBlockKind.heading,
        mode: plan.mode,
      );
      if (text.isEmpty) continue;
      if (text.length <= maxChunkLen) {
        out.add(NarrationSpeechChunk(
          sourceId: block.sourceId,
          kind: block.kind,
          text: text,
          pauseAfterMs: SpeechProsodyNormalizer.defaultPauseForBlock(block.kind),
        ));
        continue;
      }
      // Split oversize single block on sentence/word boundaries, keeping it
      // anchored to its block sourceId.
      final blockChunks = <String>[];
      final sentences = SpeechProsodyNormalizer.splitSentencesSmart(text);
      final buf = StringBuffer();
      void flush() {
        final s = buf.toString().trim();
        if (s.isNotEmpty) {
          blockChunks.add(s);
        }
        buf.clear();
      }

      for (final sentence in sentences) {
        if (sentence.length > maxChunkLen) {
          flush();
          var start = 0;
          while (start < sentence.length) {
            var end = (start + maxChunkLen).clamp(0, sentence.length);
            if (end < sentence.length) {
              final space = sentence.lastIndexOf(' ', end);
              if (space > start + 40) end = space;
            }
            final piece = sentence.substring(start, end).trim();
            if (piece.isNotEmpty) {
              blockChunks.add(piece);
            }
            start = end;
          }
          continue;
        }
        if (buf.isEmpty) {
          buf.write(sentence);
        } else if (buf.length + 1 + sentence.length <= maxChunkLen) {
          buf.write(' $sentence');
        } else {
          flush();
          buf.write(sentence);
        }
      }
      flush();

      for (var i = 0; i < blockChunks.length; i++) {
        final isLast = i == blockChunks.length - 1;
        out.add(NarrationSpeechChunk(
          sourceId: block.sourceId,
          kind: block.kind,
          text: blockChunks[i],
          pauseAfterMs: SpeechProsodyNormalizer.defaultPauseForBlock(
            block.kind,
            isEndOfBlock: isLast,
          ),
        ));
      }
    }
    return List.unmodifiable(out);
  }

  static NarrationPlan _finalizePlan(
    List<NarrationBlock> blocks, {
    required NarrationMode mode,
    required String language,
  }) {
    if (mode == NarrationMode.verbatim) {
      return NarrationPlan(
        mode: mode,
        language: language,
        spokenBlocks: List.unmodifiable(blocks),
      );
    }
    final spoken = <NarrationBlock>[];
    final omitted = <NarrationBlock>[];
    for (final b in blocks) {
      if (b.includedInMainText) {
        spoken.add(b);
      } else {
        omitted.add(b);
      }
    }
    return NarrationPlan(
      mode: mode,
      language: language,
      spokenBlocks: List.unmodifiable(spoken),
      omittedBlocks: List.unmodifiable(omitted),
    );
  }

  static String _narrateTable(_DocNode table) {
    final parts = <String>[];
    final caption = table.firstElementByTag('caption')?.innerText ?? '';
    if (caption.isNotEmpty) {
      parts.add(_ensureSentenceEnd(caption));
    }

    final headers = <String>[];
    final headerRows = <_DocNode>{};
    final thead = table.firstElementByTag('thead');
    if (thead != null) {
      for (final row in thead.elementsByTag('tr')) {
        headerRows.add(row);
        if (headers.isEmpty) {
          for (final cell in _rowCells(row)) {
            headers.add(cell.innerText);
          }
        }
      }
    }

    final allRows = table.elementsByTag('tr');
    if (headers.isEmpty && allRows.isNotEmpty) {
      final firstCells = _rowCells(allRows.first);
      if (firstCells.isNotEmpty &&
          firstCells.every((c) => c.tag == 'th')) {
        headerRows.add(allRows.first);
        for (final c in firstCells) {
          headers.add(c.innerText);
        }
      }
    }

    for (final row in allRows) {
      if (headerRows.contains(row)) continue;
      final cells = _rowCells(row);
      if (cells.isEmpty) continue;
      for (var i = 0; i < cells.length; i++) {
        final value = cells[i].innerText;
        if (value.isEmpty) continue;
        final header = i < headers.length ? headers[i].trim() : '';
        final clause = header.isNotEmpty ? '$header: $value' : value;
        parts.add(_ensureSentenceEnd(clause));
      }
    }

    return parts.join(' ');
  }

  static List<_DocNode> _rowCells(_DocNode tr) => [
        for (final c in tr.children)
          if (!c.isText && (c.tag == 'th' || c.tag == 'td')) c,
      ];

  static String _ensureSentenceEnd(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return '';
    if (RegExp(r'[.!?…]$').hasMatch(trimmed)) return trimmed;
    return '$trimmed.';
  }

  static bool _isAuxiliaryAside(_DocNode node, String text) {
    final aria = (node.attrs['aria-label'] ?? '').toLowerCase();
    final epubType = (node.attrs['epub:type'] ?? '').toLowerCase();
    final lowerText = text.toLowerCase();
    if (epubType.contains('footnote') ||
        epubType.contains('endnote') ||
        epubType.contains('rearnote') ||
        epubType.contains('sidebar')) {
      return true;
    }
    if (aria.contains('related') ||
        aria.contains('navigation') ||
        aria.contains('see also') ||
        aria.contains('footnote') ||
        aria.contains('sidebar')) {
      return true;
    }
    return lowerText.startsWith('see also:') ||
        lowerText.startsWith('related reading:');
  }

  static bool _containsStructuralBlock(_DocNode node) {
    for (final c in node.children) {
      if (c.isText) continue;
      if (_isStructuralBlockTag(c.tag) || _containsStructuralBlock(c)) {
        return true;
      }
    }
    return false;
  }

  static bool _isStructuralBlockTag(String? tag) =>
      _headingTags.contains(tag) ||
      _leafBlockTags.contains(tag) ||
      const {
        'nav',
        'footer',
        'aside',
        'table',
        'main',
        'article',
        'section',
        'header',
        'div',
        'ul',
        'ol',
        'dl',
        'figure',
        'body',
      }.contains(tag);

  static bool _hasBlockAttrRole(_DocNode node) {
    final role = node.attrs['role']?.toLowerCase();
    return role == 'navigation' ||
        role == 'contentinfo' ||
        role == 'complementary';
  }

  static String _extractLanguage(_DocNode root) {
    final raw =
        (root.attrs['lang'] ?? root.attrs['xml:lang'] ?? '').trim();
    if (raw.isEmpty) return 'en';
    return raw;
  }

  static String _stripInlineMarkdown(String input) => input
      .replaceAllMapped(RegExp(r'!\[([^\]]*)\]\([^)]+\)'), (m) => m.group(1)!)
      .replaceAllMapped(RegExp(r'\[([^\]]+)\]\([^)]+\)'), (m) => m.group(1)!)
      .replaceAllMapped(RegExp(r'`([^`]+)`'), (m) => m.group(1)!)
      .replaceAllMapped(RegExp(r'(\*\*|__)(.*?)\1'), (m) => m.group(2)!)
      .replaceAllMapped(RegExp(r'(\*|_)(.*?)\1'), (m) => m.group(2)!)
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  static _DocNode _fromXmlElement(XmlElement el) {
    final attrs = <String, String>{};
    for (final a in el.attributes) {
      final q = a.name.qualified.toLowerCase();
      attrs[q] = a.value;
      final local = a.name.local.toLowerCase();
      attrs.putIfAbsent(local, () => a.value);
    }
    final children = <_DocNode>[];
    for (final node in el.children) {
      if (node is XmlElement) {
        children.add(_fromXmlElement(node));
      } else if (node is XmlText || node is XmlCDATA) {
        children.add(_DocNode.text(node.value));
      }
    }
    return _DocNode.element(
      tag: el.name.local.toLowerCase(),
      attrs: attrs,
      children: children,
    );
  }

  static _DocNode _fromHtmlElement(html.Element el) {
    final attrs = <String, String>{
      for (final e in el.attributes.entries) e.key.toLowerCase(): e.value,
    };
    final children = <_DocNode>[];
    for (final node in el.nodes) {
      if (node is html.Element) {
        children.add(_fromHtmlElement(node));
      } else if (node is html.Text) {
        children.add(_DocNode.text(node.text));
      }
    }
    return _DocNode.element(
      tag: (el.localName.isNotEmpty ? el.localName : el.tagName).toLowerCase(),
      attrs: attrs,
      children: children,
    );
  }
}
