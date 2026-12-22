import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;

/// Exports Jot markdown-lite notes to Word (.docx) and HTML.
///
/// DOCX output uses APA manuscript defaults: Letter page, 1-inch margins,
/// Times New Roman 12pt, double-spaced justified body with 0.5-inch
/// first-line indent, centered Level-1 / left Level-2 / italic Level-3
/// headings, and a running-head header. Inline images (PNG/JPEG/GIF files
/// resolved relative to [baseDir]) embed into `word/media`; links become
/// real hyperlinks. `$$…$$` equation blocks are preserved as centered
/// italic source paragraphs until the OMML equation slice lands
/// (AN-PARITY-OMML) — the LaTeX source is never discarded.
///
/// Supported markdown subset: `#`/`##`/`###` headings (first `#` is the
/// title), paragraphs, `-`/`*` bullets, `1.` numbered lists, `>` quotes,
/// fenced code, `$$` equations, horizontal rules, `**bold**`, `*italic*`,
/// `` `code` ``, links, and images. Backslash escapes the next character.
/// Export target formats for [DocumentExportService].
enum DocumentExportFormat { docx, html }

class DocumentExportService {
  DocumentExportService._();

  static const String _lf = '\n';
  static const String _bs = '\\';
  static const String _dollars = r'$$';

  /// Builds a .docx byte payload from [markdown]. [title] seeds the
  /// running head when the document has no `#` title line.
  static Uint8List buildDocxBytes({
    required String markdown,
    String baseDir = '.',
    String title = '',
  }) {
    final parsed = _parseDocument(markdown);
    final blocks = parsed.blocks;
    final builder = _DocxBuilder(baseDir);
    final body = StringBuffer();
    if (parsed.meta.hasTitlePage) {
      for (final line in parsed.meta.titlePageLines) {
        body.writeln(builder.paragraph('TitlePage', line));
      }
      body.writeln(builder.pageBreak());
    }
    String? docTitle;
    var inRefs = false;
    for (final block in blocks) {
      if (block.kind == _BlockKind.title) {
        docTitle ??= _plainText(block.text);
        inRefs = false;
        body.writeln(builder.paragraph('Title', block.text));
      } else if (block.kind == _BlockKind.heading1) {
        inRefs = _isReferencesHeading(block.text);
        body.writeln(builder.paragraph('Heading1', block.text));
      } else if (block.kind == _BlockKind.heading2) {
        inRefs = _isReferencesHeading(block.text);
        body.writeln(builder.paragraph('Heading2', block.text));
      } else if (block.kind == _BlockKind.heading3) {
        inRefs = _isReferencesHeading(block.text);
        body.writeln(builder.paragraph('Heading3', block.text));
      } else if (block.kind == _BlockKind.bullet) {
        body.writeln(builder.listParagraph(block.text, numbered: false));
      } else if (block.kind == _BlockKind.numbered) {
        body.writeln(builder.listParagraph(block.text, numbered: true));
      } else if (block.kind == _BlockKind.quote) {
        body.writeln(builder.paragraph('Quote', block.text));
      } else if (block.kind == _BlockKind.code) {
        body.writeln(builder.codeParagraph(block.text));
      } else if (block.kind == _BlockKind.equation) {
        body.writeln(builder.equationParagraph(block.text));
      } else if (block.kind == _BlockKind.hr) {
        body.writeln(builder.horizontalRule());
      } else if (block.kind == _BlockKind.image) {
        body.writeln(builder.imageParagraph(block.text));
      } else {
        body.writeln(
            builder.paragraph(inRefs ? 'Reference' : 'Normal', block.text));
      }
    }
    final runningHead =
        _runningHead(docTitle ?? parsed.meta.title ?? title);
    return builder.finish(body.toString(), runningHead,
        titlePage: parsed.meta.hasTitlePage);
  }

  /// Builds a standalone HTML document from [markdown].
  static String buildHtml({
    required String markdown,
    String baseDir = '.',
    String title = '',
  }) {
    final parsed = _parseDocument(markdown);
    final blocks = parsed.blocks;
    final body = StringBuffer();
    if (parsed.meta.hasTitlePage) {
      body.writeln('<div class="title-page">');
      for (final line in parsed.meta.titlePageLines) {
        body.writeln('<p>${_inlineHtml(line, baseDir)}</p>');
      }
      body.writeln('</div>');
    }
    String docTitle = title;
    if (docTitle.isEmpty && parsed.meta.title != null) {
      docTitle = parsed.meta.title!;
    }
    var inRefs = false;
    for (final block in blocks) {
      if (block.kind == _BlockKind.title) {
        final text = _plainText(block.text);
        if (docTitle.isEmpty) docTitle = text;
        inRefs = false;
        body.writeln('<h1 class="title">${_inlineHtml(block.text, baseDir)}</h1>');
      } else if (block.kind == _BlockKind.heading1) {
        inRefs = _isReferencesHeading(block.text);
        body.writeln('<h2>${_inlineHtml(block.text, baseDir)}</h2>');
      } else if (block.kind == _BlockKind.heading2) {
        inRefs = _isReferencesHeading(block.text);
        body.writeln('<h3>${_inlineHtml(block.text, baseDir)}</h3>');
      } else if (block.kind == _BlockKind.heading3) {
        inRefs = _isReferencesHeading(block.text);
        body.writeln('<h4>${_inlineHtml(block.text, baseDir)}</h4>');
      } else if (block.kind == _BlockKind.bullet) {
        body.writeln('<ul><li>${_inlineHtml(block.text, baseDir)}</li></ul>');
      } else if (block.kind == _BlockKind.numbered) {
        body.writeln('<ol><li>${_inlineHtml(block.text, baseDir)}</li></ol>');
      } else if (block.kind == _BlockKind.quote) {
        body.writeln('<blockquote>${_inlineHtml(block.text, baseDir)}</blockquote>');
      } else if (block.kind == _BlockKind.code) {
        body.writeln('<pre>${_htmlEscape(block.text)}</pre>');
      } else if (block.kind == _BlockKind.equation) {
        body.writeln('<div class="equation">${_htmlEscape(block.text)}</div>');
      } else if (block.kind == _BlockKind.hr) {
        body.writeln('<hr>');
      } else if (block.kind == _BlockKind.image) {
        body.writeln(_imageHtml(block.text, baseDir, block: true));
      } else if (inRefs) {
        body.writeln(
            '<p class="reference">${_inlineHtml(block.text, baseDir)}</p>');
      } else {
        body.writeln('<p>${_inlineHtml(block.text, baseDir)}</p>');
      }
    }
    final head = StringBuffer()
      ..writeln('<!DOCTYPE html>')
      ..writeln('<html lang="en">')
      ..writeln('<head>')
      ..writeln('<meta charset="utf-8">')
      ..writeln('<title>${_htmlEscape(docTitle)}</title>')
      ..writeln('<style>')
      ..writeln(
          'body{font-family:Georgia,"Times New Roman",serif;max-width:760px;margin:40px auto;padding:0 20px;line-height:1.7;color:#1a1a1a}')
      ..writeln('h1.title{text-align:center} .equation{text-align:center;font-style:italic;margin:1em 0}')
      ..writeln('pre{background:#f4f4f4;padding:12px;overflow-x:auto;font-family:Consolas,monospace}')
      ..writeln('blockquote{border-left:3px solid #999;margin-left:0;padding-left:1em;font-style:italic}')
      ..writeln('img{max-width:100%} figure{text-align:center}')
      ..writeln('.title-page{text-align:center} .title-page p{margin:0}')
      ..writeln('.reference{padding-left:2em;text-indent:-2em}')
      ..writeln('</style>')
      ..writeln('</head>')
      ..writeln('<body>')
      ..write(body.toString())
      ..writeln('</body>')
      ..writeln('</html>');
    return head.toString();
  }

  // ── Block parsing ─────────────────────────────────────────────────────────

  static _ParsedDoc _parseDocument(String markdown) {
    final allLines = markdown
        .split(_lf)
        .map((l) => l.endsWith(String.fromCharCode(13))
            ? l.substring(0, l.length - 1)
            : l)
        .toList();
    final meta = _ApaMeta();
    final directive = RegExp(
      r'^%\s*(title|author|institution|course|instructor|date)\s*:\s*(.+)$',
      caseSensitive: false,
    );
    var start = 0;
    while (start < allLines.length) {
      final trimmed = allLines[start].trim();
      if (trimmed.isEmpty) {
        start++;
        continue;
      }
      final m = directive.firstMatch(trimmed);
      if (m == null) break;
      meta.set(m.group(1)!.toLowerCase(), m.group(2)!.trim());
      start++;
    }
    return _ParsedDoc(_parseBlocks(allLines.sublist(start)), meta);
  }

  static List<_Block> _parseBlocks(List<String> lines) {
    final blocks = <_Block>[];
    var i = 0;
    var seenTitle = false;

    bool startsBlock(String line) =>
        line.startsWith('#') ||
        line.startsWith('```') ||
        line.startsWith(_dollars) ||
        line.startsWith('>') ||
        line.startsWith('- ') ||
        line.startsWith('* ') ||
        _numberedItemText(line) != null ||
        line == '---' ||
        line == '***' ||
        line == '___';

    while (i < lines.length) {
      final line = lines[i].trim();
      if (line.isEmpty) {
        i++;
        continue;
      }
      if (line.startsWith('```')) {
        final buf = StringBuffer();
        i++;
        while (i < lines.length && !lines[i].trim().startsWith('```')) {
          if (buf.isNotEmpty) buf.writeln();
          buf.write(lines[i]);
          i++;
        }
        if (i < lines.length) i++;
        blocks.add(_Block(_BlockKind.code, buf.toString()));
        continue;
      }
      if (line.startsWith(_dollars)) {
        var body = line.substring(2).trim();
        if (body.endsWith(_dollars) && body.length > 2) {
          body = body.substring(0, body.length - 2).trim();
          i++;
        } else {
          final buf = StringBuffer(body);
          i++;
          while (i < lines.length && !lines[i].trim().endsWith(_dollars)) {
            if (buf.isNotEmpty) buf.writeln();
            buf.write(lines[i].trim());
            i++;
          }
          if (i < lines.length) {
            final last = lines[i].trim();
            final cut = last.lastIndexOf(_dollars);
            if (cut > 0) {
              if (buf.isNotEmpty) buf.writeln();
              buf.write(last.substring(0, cut).trim());
            }
            i++;
          }
          body = buf.toString();
        }
        blocks.add(_Block(_BlockKind.equation, body));
        continue;
      }
      if (line == '---' || line == '***' || line == '___') {
        blocks.add(const _Block(_BlockKind.hr, ''));
        i++;
        continue;
      }
      if (line.startsWith('### ')) {
        blocks.add(_Block(_BlockKind.heading3, line.substring(4).trim()));
        i++;
        continue;
      }
      if (line.startsWith('## ')) {
        blocks.add(_Block(_BlockKind.heading2, line.substring(3).trim()));
        i++;
        continue;
      }
      if (line.startsWith('# ')) {
        final text = line.substring(2).trim();
        blocks.add(_Block(
            seenTitle ? _BlockKind.heading1 : _BlockKind.title, text));
        seenTitle = true;
        i++;
        continue;
      }
      if (line.startsWith('>')) {
        final parts = <String>[];
        while (i < lines.length && lines[i].trim().startsWith('>')) {
          parts.add(lines[i].trim().replaceFirst('>', '').trim());
          i++;
        }
        blocks.add(_Block(_BlockKind.quote, parts.join(' ')));
        continue;
      }
      if (line.startsWith('- ') || line.startsWith('* ')) {
        blocks.add(_Block(_BlockKind.bullet, line.substring(2).trim()));
        i++;
        continue;
      }
      final numbered = _numberedItemText(line);
      if (numbered != null) {
        blocks.add(_Block(_BlockKind.numbered, numbered));
        i++;
        continue;
      }
      if (line.startsWith('![')) {
        blocks.add(_Block(_BlockKind.image, line));
        i++;
        continue;
      }
      // Paragraph: accumulate until a blank line or another block starts.
      final parts = <String>[line];
      i++;
      while (i < lines.length) {
        final next = lines[i].trim();
        if (next.isEmpty || startsBlock(next)) break;
        parts.add(next);
        i++;
      }
      blocks.add(_Block(_BlockKind.paragraph, parts.join(' ')));
    }
    return blocks;
  }

  static String? _numberedItemText(String line) {
    var idx = 0;
    while (idx < line.length &&
        line.codeUnitAt(idx) >= 48 &&
        line.codeUnitAt(idx) <= 57 &&
        idx < 9) {
      idx++;
    }
    if (idx == 0 || idx >= line.length) return null;
    final marker = line[idx];
    if (marker != '.' && marker != ')') return null;
    if (idx + 1 >= line.length || line[idx + 1] != ' ') return null;
    return line.substring(idx + 2).trim();
  }

  // ── Inline parsing ────────────────────────────────────────────────────────

  static List<_Inline> _parseInline(String s) {
    final out = <_Inline>[];
    final buf = StringBuffer();
    var i = 0;

    void flush() {
      if (buf.isEmpty) return;
      out.add(_Inline(buf.toString()));
      buf.clear();
    }

    _Inline restyle(_Inline src, {bool? bold, bool? italic}) => _Inline(
          src.text,
          bold: bold ?? src.bold,
          italic: italic ?? src.italic,
          code: src.code,
          linkUrl: src.linkUrl,
          imagePath: src.imagePath,
          imageAlt: src.imageAlt,
        );

    while (i < s.length) {
      final ch = s[i];
      if (ch == _bs && i + 1 < s.length) {
        buf.write(s[i + 1]);
        i += 2;
        continue;
      }
      if (s.startsWith('![', i)) {
        final close = s.indexOf('](', i + 2);
        final end = close < 0 ? -1 : s.indexOf(')', close + 2);
        if (close > 0 && end > close) {
          flush();
          out.add(_Inline(
            '',
            imagePath: s.substring(close + 2, end).trim(),
            imageAlt: s.substring(i + 2, close),
          ));
          i = end + 1;
          continue;
        }
      }
      if (ch == '[') {
        final close = s.indexOf('](', i + 1);
        final end = close < 0 ? -1 : s.indexOf(')', close + 2);
        if (close > i + 1 && end > close) {
          flush();
          final url = s.substring(close + 2, end).trim();
          for (final sub in _parseInline(s.substring(i + 1, close))) {
            if (sub.isImage) {
              out.add(sub);
            } else {
              out.add(_Inline(sub.text,
                  bold: sub.bold,
                  italic: sub.italic,
                  code: sub.code,
                  linkUrl: url));
            }
          }
          i = end + 1;
          continue;
        }
      }
      if (s.startsWith('**', i)) {
        final end = s.indexOf('**', i + 2);
        if (end > i + 2) {
          flush();
          for (final sub in _parseInline(s.substring(i + 2, end))) {
            out.add(sub.isImage ? sub : restyle(sub, bold: true));
          }
          i = end + 2;
          continue;
        }
      }
      if (ch == '*') {
        final end = s.indexOf('*', i + 1);
        if (end > i + 1) {
          flush();
          for (final sub in _parseInline(s.substring(i + 1, end))) {
            out.add(sub.isImage ? sub : restyle(sub, italic: true));
          }
          i = end + 1;
          continue;
        }
      }
      if (ch == '`') {
        final end = s.indexOf('`', i + 1);
        if (end > i + 1) {
          flush();
          out.add(_Inline(s.substring(i + 1, end), code: true));
          i = end + 1;
          continue;
        }
      }
      buf.write(ch);
      i++;
    }
    flush();
    return out;
  }

  static String _plainText(String inlineSource) =>
      _parseInline(inlineSource)
          .where((t) => !t.isImage)
          .map((t) => t.text)
          .join()
          .trim();

  static String _runningHead(String title) {
    var head = title.trim().toUpperCase();
    if (head.length > 50) head = head.substring(0, 50).trim();
    return head;
  }

  // ── HTML rendering ────────────────────────────────────────────────────────

  static String _inlineHtml(String source, String baseDir) {
    final b = StringBuffer();
    for (final token in _parseInline(source)) {
      if (token.isImage) {
        b.write(_imageHtml(
          '![${token.imageAlt ?? ''}](${token.imagePath ?? ''})',
          baseDir,
        ));
        continue;
      }
      var html = _htmlEscape(token.text);
      if (token.code) html = '<code>$html</code>';
      if (token.italic) html = '<em>$html</em>';
      if (token.bold) html = '<strong>$html</strong>';
      final url = token.linkUrl;
      if (url != null && url.isNotEmpty) {
        html = '<a href="${_htmlEscape(url)}">$html</a>';
      }
      b.write(html);
    }
    return b.toString();
  }

  static String _imageHtml(String raw, String baseDir, {bool block = false}) {
    final parts = _parseInline(raw).where((t) => t.isImage).toList();
    if (parts.isEmpty) return _htmlEscape(raw);
    final token = parts.first;
    final alt = token.imageAlt ?? '';
    final resolved = _resolveImage(token.imagePath ?? '', baseDir);
    final bytes = resolved == null ? null : _readBytesSync(resolved);
    final String img;
    if (bytes != null && bytes.isNotEmpty && resolved != null) {
      final mime = _mimeForExt(p.extension(resolved).toLowerCase(), bytes);
      img =
          '<img src="data:$mime;base64,${base64Encode(bytes)}" alt="${_htmlEscape(alt)}">';
    } else {
      img = '<span class="missing-image">[Image: ${_htmlEscape(alt)}]</span>';
    }
    return block ? '<figure>$img</figure>' : img;
  }

  // ── Shared helpers ────────────────────────────────────────────────────────

  static String? _resolveImage(String imagePath, String baseDir) {
    if (imagePath.isEmpty) return null;
    if (p.isAbsolute(imagePath)) return imagePath;
    if (imagePath.startsWith('http://') || imagePath.startsWith('https://')) {
      return null;
    }
    return p.join(baseDir, imagePath);
  }

  static Uint8List? _readBytesSync(String path) {
    try {
      final f = File(path);
      if (!f.existsSync()) return null;
      return f.readAsBytesSync();
    } catch (_) {
      return null;
    }
  }

  static String _mimeForExt(String ext, List<int> bytes) {
    switch (ext) {
      case '.png':
        return 'image/png';
      case '.gif':
        return 'image/gif';
      case '.jpg':
      case '.jpeg':
        return 'image/jpeg';
      case '.webp':
        return 'image/webp';
      case '.svg':
        return 'image/svg+xml';
      default:
        if (bytes.length >= 4 &&
            bytes[0] == 0x89 &&
            bytes[1] == 0x50 &&
            bytes[2] == 0x4E &&
            bytes[3] == 0x47) {
          return 'image/png';
        }
        if (bytes.length >= 3 &&
            bytes[0] == 0xFF &&
            bytes[1] == 0xD8 &&
            bytes[2] == 0xFF) {
          return 'image/jpeg';
        }
        if (bytes.length >= 3 &&
            bytes[0] == 0x47 &&
            bytes[1] == 0x49 &&
            bytes[2] == 0x46) {
          return 'image/gif';
        }
        return 'application/octet-stream';
    }
  }

  static String _xmlEscape(String value) => value
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;');

  static String _htmlEscape(String value) => _xmlEscape(value);
}

enum _BlockKind {
  title,
  heading1,
  heading2,
  heading3,
  paragraph,
  bullet,
  numbered,
  quote,
  code,
  equation,
  hr,
  image,
}

class _Block {
  final _BlockKind kind;
  final String text;
  const _Block(this.kind, this.text);
}

/// APA front-matter directives (`%title:`, `%author:`, `%institution:`,
/// `%course:`, `%instructor:`, `%date:`) parsed from leading lines.
class _ApaMeta {
  String? title;
  String? author;
  String? institution;
  String? course;
  String? instructor;
  String? date;

  bool get hasTitlePage =>
      title != null ||
      author != null ||
      institution != null ||
      course != null ||
      instructor != null ||
      date != null;

  List<String> get titlePageLines => [
        if (title != null) title!,
        if (author != null) author!,
        if (institution != null) institution!,
        if (course != null) course!,
        if (instructor != null) instructor!,
        if (date != null) date!,
      ];

  void set(String key, String value) {
    switch (key) {
      case 'title':
        title = value;
      case 'author':
        author = value;
      case 'institution':
        institution = value;
      case 'course':
        course = value;
      case 'instructor':
        instructor = value;
      case 'date':
        date = value;
    }
  }
}

class _ParsedDoc {
  final List<_Block> blocks;
  final _ApaMeta meta;
  const _ParsedDoc(this.blocks, this.meta);
}

bool _isReferencesHeading(String text) {
  final plain =
      DocumentExportService._plainText(text).trim().toLowerCase();
  return plain == 'references' || plain == 'reference';
}

class _Inline {
  final String text;
  final bool bold;
  final bool italic;
  final bool code;
  final String? linkUrl;
  final String? imagePath;
  final String? imageAlt;

  const _Inline(
    this.text, {
    this.bold = false,
    this.italic = false,
    this.code = false,
    this.linkUrl,
    this.imagePath,
    this.imageAlt,
  });

  bool get isImage => imagePath != null;
}

class _Rel {
  final String id;
  final String type;
  final String target;
  final String mode;
  const _Rel(this.id, this.type, this.target, [this.mode = '']);
}

class _DocxBuilder {
  _DocxBuilder(this.baseDir);

  final String baseDir;
  final List<_Rel> _rels = [
    const _Rel('rId1',
        'http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles',
        'styles.xml'),
    const _Rel('rId2',
        'http://schemas.openxmlformats.org/officeDocument/2006/relationships/numbering',
        'numbering.xml'),
    const _Rel('rId3',
        'http://schemas.openxmlformats.org/officeDocument/2006/relationships/header',
        'header1.xml'),
  ];
  int _relSeq = 3;
  int _imageSeq = 0;
  int _drawingId = 0;
  final Map<String, ({String relId, String fileName})> _images = {};
  final Map<String, Uint8List> _imageBytes = {};
  final Set<String> _imageExts = {};

  String _nextRelId() => 'rId${++_relSeq}';

  String paragraph(String style, String source) => _paragraph(style, source);

  String listParagraph(String source, {required bool numbered}) {
    final numId = numbered ? 2 : 1;
    final runs = _runsXml(_parseInlineStatic(source));
    return '<w:p><w:pPr><w:pStyle w:val="ListParagraph"/>'
        '<w:numPr><w:ilvl w:val="0"/><w:numId w:val="$numId"/></w:numPr>'
        '</w:pPr>$runs</w:p>';
  }

  String codeParagraph(String source) {
    final lines = source.split(DocumentExportService._lf);
    final b = StringBuffer('<w:p><w:pPr><w:pStyle w:val="Code"/></w:pPr>');
    for (var i = 0; i < lines.length; i++) {
      if (i > 0) b.write('<w:r><w:br/></w:r>');
      if (lines[i].isNotEmpty) {
        b.write(_textRun(lines[i], code: true));
      }
    }
    b.write('</w:p>');
    return b.toString();
  }

  String equationParagraph(String source) {
    final lines = source.split(DocumentExportService._lf);
    final b = StringBuffer('<w:p><w:pPr><w:pStyle w:val="Equation"/></w:pPr>');
    for (var i = 0; i < lines.length; i++) {
      if (i > 0) b.write('<w:r><w:br/></w:r>');
      if (lines[i].isNotEmpty) {
        b.write(_textRun(lines[i], italic: true));
      }
    }
    b.write('</w:p>');
    return b.toString();
  }

  String pageBreak() => '<w:p><w:r><w:br w:type="page"/></w:r></w:p>';

  String horizontalRule() {
    return '<w:p><w:pPr><w:pStyle w:val="Normal"/>'
        '<w:pBdr><w:bottom w:val="single" w:sz="6" w:space="1" w:color="999999"/></w:pBdr>'
        '<w:ind w:firstLine="0"/></w:pPr></w:p>';
  }

  String imageParagraph(String source) {
    return '<w:p><w:pPr><w:pStyle w:val="ImagePara"/></w:pPr>'
        '${_runsXml(_parseInlineStatic(source))}</w:p>';
  }

  String _paragraph(String style, String source) {
    final runs = _runsXml(_parseInlineStatic(source));
    return '<w:p><w:pPr><w:pStyle w:val="$style"/></w:pPr>$runs</w:p>';
  }

  List<_Inline> _parseInlineStatic(String source) =>
      DocumentExportService._parseInline(source);

  String _runsXml(List<_Inline> tokens) {
    final b = StringBuffer();
    for (final token in tokens) {
      if (token.isImage) {
        b.write(_drawingXml(token));
        continue;
      }
      final run = _textRun(token.text,
          bold: token.bold, italic: token.italic, code: token.code);
      final url = token.linkUrl;
      if (url != null && url.isNotEmpty) {
        final relId = _linkRelId(url);
        b.write('<w:hyperlink r:id="$relId">$run</w:hyperlink>');
      } else {
        b.write(run);
      }
    }
    return b.toString();
  }

  String _textRun(String text, {bool bold = false, bool italic = false, bool code = false}) {
    final pr = StringBuffer();
    if (bold) pr.write('<w:b/>');
    if (italic) pr.write('<w:i/>');
    if (code) {
      pr.write('<w:rFonts w:ascii="Consolas" w:hAnsi="Consolas"/>');
    }
    return '<w:r>${pr.isEmpty ? '' : '<w:rPr>$pr</w:rPr>'}'
        '<w:t xml:space="preserve">${DocumentExportService._xmlEscape(text)}</w:t></w:r>';
  }

  String _linkRelId(String url) {
    for (final rel in _rels) {
      if (rel.type.endsWith('/hyperlink') && rel.target == url) return rel.id;
    }
    final id = _nextRelId();
    _rels.add(_Rel(
      id,
      'http://schemas.openxmlformats.org/officeDocument/2006/relationships/hyperlink',
      url,
      'External',
    ));
    return id;
  }

  String _drawingXml(_Inline token) {
    final alt = token.imageAlt ?? '';
    final resolved =
        DocumentExportService._resolveImage(token.imagePath ?? '', baseDir);
    final bytes =
        resolved == null ? null : DocumentExportService._readBytesSync(resolved);
    if (bytes == null || bytes.isEmpty) {
      return _textRun(alt.isEmpty ? '[Image]' : '[Image: $alt]', italic: true);
    }
    final key = resolved!;
    final existing = _images[key];
    final String relId;
    final String fileName;
    if (existing != null) {
      relId = existing.relId;
      fileName = existing.fileName;
    } else {
      _imageSeq++;
      var ext = p.extension(key).toLowerCase();
      if (ext != '.png' && ext != '.jpg' && ext != '.jpeg' && ext != '.gif') {
        ext = '.png';
      }
      if (ext == '.jpeg') ext = '.jpg';
      fileName = 'image$_imageSeq$ext';
      relId = _nextRelId();
      _rels.add(_Rel(
        relId,
        'http://schemas.openxmlformats.org/officeDocument/2006/relationships/image',
        'media/$fileName',
      ));
      _images[key] = (relId: relId, fileName: fileName);
      _imageBytes[fileName] = bytes;
      _imageExts.add(ext.substring(1));
    }
    _drawingId++;
    final size = _imageEmuSize(bytes, p.extension(key).toLowerCase());
    final cx = size.w;
    final cy = size.h;
    final safeAlt = DocumentExportService._xmlEscape(alt);
    return '<w:r><w:drawing><wp:inline distT="0" distB="0" distL="0" distR="0">'
        '<wp:extent cx="$cx" cy="$cy"/>'
        '<wp:docPr id="$_drawingId" name="$safeAlt"/>'
        '<a:graphic><a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/picture">'
        '<pic:pic><pic:nvPicPr><pic:cNvPr id="$_drawingId" name="$safeAlt"/><pic:cNvPicPr/></pic:nvPicPr>'
        '<pic:blipFill><a:blip r:embed="$relId"/><a:stretch><a:fillRect/></a:stretch></pic:blipFill>'
        '<pic:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="$cx" cy="$cy"/></a:xfrm>'
        '<a:prstGeom prst="rect"><a:avLst/></a:prstGeom></pic:spPr></pic:pic>'
        '</a:graphicData></a:graphic></wp:inline></w:drawing></w:r>';
  }

  ({int w, int h}) _imageEmuSize(Uint8List bytes, String ext) {
    const maxCx = 5486400; // 6 inches
    const fallbackCy = 3657600; // 4 inches
    int? pw;
    int? ph;
    if (ext == '.png' && bytes.length >= 24) {
      pw = _be32(bytes, 16);
      ph = _be32(bytes, 20);
    } else if (ext == '.gif' && bytes.length >= 10) {
      pw = bytes[6] | (bytes[7] << 8);
      ph = bytes[8] | (bytes[9] << 8);
    } else if (ext == '.jpg' || ext == '.jpeg') {
      final dims = _jpegDims(bytes);
      pw = dims?.w;
      ph = dims?.h;
    }
    if (pw == null || ph == null || pw <= 0 || ph <= 0) {
      return (w: maxCx, h: fallbackCy);
    }
    var emuW = pw * 9525; // 96 dpi
    if (emuW > maxCx) emuW = maxCx;
    var emuH = emuW * ph ~/ pw;
    if (emuH <= 0) emuH = fallbackCy;
    return (w: emuW, h: emuH);
  }

  int _be32(Uint8List b, int offset) =>
      (b[offset] << 24) | (b[offset + 1] << 16) | (b[offset + 2] << 8) | b[offset + 3];

  ({int w, int h})? _jpegDims(Uint8List bytes) {
    var i = 2;
    while (i + 9 < bytes.length) {
      if (bytes[i] != 0xFF) {
        i++;
        continue;
      }
      final marker = bytes[i + 1];
      if (marker == 0xC0 || marker == 0xC1 || marker == 0xC2) {
        final h = (bytes[i + 5] << 8) | bytes[i + 6];
        final w = (bytes[i + 7] << 8) | bytes[i + 8];
        return (w: w, h: h);
      }
      if (marker == 0xD8 || marker == 0x01 || (marker >= 0xD0 && marker <= 0xD9)) {
        i += 2;
        continue;
      }
      final len = (bytes[i + 2] << 8) | bytes[i + 3];
      if (len < 2) return null;
      i += 2 + len;
    }
    return null;
  }

  Uint8List finish(String bodyXml, String runningHead,
      {bool titlePage = false}) {
    final archive = Archive();
    void add(String name, List<int> bytes) =>
        archive.addFile(ArchiveFile(name, bytes.length, bytes));

    add('[Content_Types].xml', utf8.encode(_contentTypesXml()));
    add('_rels/.rels', utf8.encode(_rootRelsXml));
    add('word/document.xml',
        utf8.encode(_documentXml(bodyXml, titlePage: titlePage)));
    add('word/styles.xml', utf8.encode(_stylesXml));
    add('word/numbering.xml', utf8.encode(_numberingXml));
    add('word/header1.xml', utf8.encode(_headerXml(runningHead)));
    add('word/_rels/document.xml.rels', utf8.encode(_documentRelsXml()));
    for (final entry in _imageBytes.entries) {
      add('word/media/${entry.key}', entry.value);
    }
    final encoded = ZipEncoder().encode(archive);
    return Uint8List.fromList(encoded);
  }

  String _documentXml(String bodyXml, {bool titlePage = false}) {
    final b = StringBuffer()
      ..writeln('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>')
      ..writeln(
          '<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" xmlns:wp="http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:pic="http://schemas.openxmlformats.org/drawingml/2006/picture">')
      ..writeln('<w:body>')
      ..write(bodyXml)
      ..writeln(
          '<w:sectPr><w:headerReference w:type="default" r:id="rId3"/>'
          '${titlePage ? '<w:titlePg/>' : ''}'
          '<w:pgSz w:w="12240" w:h="15840"/>'
          '<w:pgMar w:top="1440" w:right="1440" w:bottom="1440" w:left="1440" w:header="720" w:footer="720" w:gutter="0"/>'
          '<w:cols w:space="720"/><w:docGrid w:linePitch="360"/></w:sectPr>')
      ..writeln('</w:body>')
      ..writeln('</w:document>');
    return b.toString();
  }

  String _headerXml(String runningHead) {
    final text = DocumentExportService._xmlEscape(runningHead);
    return '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<w:hdr xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">'
        '<w:p><w:pPr><w:pStyle w:val="Normal"/><w:jc w:val="right"/>'
        '<w:ind w:firstLine="0"/></w:pPr>'
        '<w:r><w:t xml:space="preserve">$text</w:t></w:r></w:p></w:hdr>';
  }

  String _documentRelsXml() {
    final b = StringBuffer()
      ..writeln('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>')
      ..writeln(
          '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">');
    for (final rel in _rels) {
      final mode = rel.mode.isEmpty ? '' : ' TargetMode="${rel.mode}"';
      b.writeln(
          '<Relationship Id="${rel.id}" Type="${rel.type}" Target="${DocumentExportService._xmlEscape(rel.target)}"$mode/>');
    }
    b.writeln('</Relationships>');
    return b.toString();
  }

  String _contentTypesXml() {
    final b = StringBuffer()
      ..writeln('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>')
      ..writeln(
          '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">')
      ..writeln(
          '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>')
      ..writeln(
          '<Default Extension="xml" ContentType="application/xml"/>');
    const mime = {
      'png': 'image/png',
      'jpg': 'image/jpeg',
      'gif': 'image/gif',
    };
    for (final ext in _imageExts) {
      b.writeln(
          '<Default Extension="$ext" ContentType="${mime[ext] ?? 'image/png'}"/>');
    }
    b
      ..writeln(
          '<Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>')
      ..writeln(
          '<Override PartName="/word/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml"/>')
      ..writeln(
          '<Override PartName="/word/numbering.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.numbering+xml"/>')
      ..writeln(
          '<Override PartName="/word/header1.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.header+xml"/>')
      ..writeln('</Types>');
    return b.toString();
  }

  static const String _rootRelsXml =
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
      '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>'
      '</Relationships>';

  static const String _stylesXml =
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<w:styles xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">'
      '<w:docDefaults><w:rPrDefault><w:rPr>'
      '<w:rFonts w:ascii="Times New Roman" w:eastAsia="Times New Roman" w:hAnsi="Times New Roman" w:cs="Times New Roman"/>'
      '<w:sz w:val="24"/><w:szCs w:val="24"/></w:rPr></w:rPrDefault>'
      '<w:pPrDefault><w:pPr><w:spacing w:line="480" w:lineRule="auto"/></w:pPr></w:pPrDefault></w:docDefaults>'
      '<w:style w:type="paragraph" w:default="1" w:styleId="Normal"><w:name w:val="Normal"/><w:qFormat/>'
      '<w:pPr><w:jc w:val="both"/><w:spacing w:after="0" w:line="480" w:lineRule="auto"/><w:ind w:firstLine="720"/></w:pPr></w:style>'
      '<w:style w:type="paragraph" w:styleId="Title"><w:name w:val="Title"/><w:basedOn w:val="Normal"/><w:next w:val="Normal"/><w:qFormat/>'
      '<w:pPr><w:keepNext/><w:jc w:val="center"/><w:spacing w:before="0" w:after="240" w:line="480" w:lineRule="auto"/><w:ind w:firstLine="0"/></w:pPr>'
      '<w:rPr><w:b/></w:rPr></w:style>'
      '<w:style w:type="paragraph" w:styleId="Heading1"><w:name w:val="heading 1"/><w:basedOn w:val="Normal"/><w:next w:val="Normal"/><w:qFormat/>'
      '<w:pPr><w:keepNext/><w:jc w:val="center"/><w:spacing w:before="240" w:after="0" w:line="480" w:lineRule="auto"/><w:ind w:firstLine="0"/></w:pPr>'
      '<w:rPr><w:b/></w:rPr></w:style>'
      '<w:style w:type="paragraph" w:styleId="Heading2"><w:name w:val="heading 2"/><w:basedOn w:val="Normal"/><w:next w:val="Normal"/><w:qFormat/>'
      '<w:pPr><w:keepNext/><w:jc w:val="left"/><w:spacing w:before="240" w:after="0" w:line="480" w:lineRule="auto"/><w:ind w:firstLine="0"/></w:pPr>'
      '<w:rPr><w:b/></w:rPr></w:style>'
      '<w:style w:type="paragraph" w:styleId="Heading3"><w:name w:val="heading 3"/><w:basedOn w:val="Normal"/><w:next w:val="Normal"/><w:qFormat/>'
      '<w:pPr><w:keepNext/><w:jc w:val="left"/><w:spacing w:before="240" w:after="0" w:line="480" w:lineRule="auto"/><w:ind w:firstLine="0"/></w:pPr>'
      '<w:rPr><w:b/><w:i/></w:rPr></w:style>'
      '<w:style w:type="paragraph" w:styleId="Quote"><w:name w:val="Quote"/><w:basedOn w:val="Normal"/><w:qFormat/>'
      '<w:pPr><w:jc w:val="left"/><w:spacing w:after="0" w:line="480" w:lineRule="auto"/><w:ind w:left="720" w:right="720" w:firstLine="0"/></w:pPr>'
      '<w:rPr><w:i/></w:rPr></w:style>'
      '<w:style w:type="paragraph" w:styleId="ListParagraph"><w:name w:val="List Paragraph"/><w:basedOn w:val="Normal"/>'
      '<w:pPr><w:jc w:val="left"/><w:spacing w:after="0" w:line="480" w:lineRule="auto"/><w:ind w:left="720" w:hanging="360" w:firstLine="0"/></w:pPr></w:style>'
      '<w:style w:type="paragraph" w:styleId="Code"><w:name w:val="Code"/><w:basedOn w:val="Normal"/>'
      '<w:pPr><w:jc w:val="left"/><w:spacing w:after="0" w:line="240" w:lineRule="auto"/><w:ind w:firstLine="0"/>'
      '<w:shd w:val="clear" w:fill="F2F2F2"/></w:pPr>'
      '<w:rPr><w:rFonts w:ascii="Consolas" w:hAnsi="Consolas"/><w:sz w:val="20"/><w:szCs w:val="20"/></w:rPr></w:style>'
      '<w:style w:type="paragraph" w:styleId="Equation"><w:name w:val="Equation"/><w:basedOn w:val="Normal"/>'
      '<w:pPr><w:jc w:val="center"/><w:spacing w:before="120" w:after="120" w:line="480" w:lineRule="auto"/><w:ind w:firstLine="0"/></w:pPr>'
      '<w:rPr><w:i/></w:rPr></w:style>'
      '<w:style w:type="paragraph" w:styleId="ImagePara"><w:name w:val="Image Caption Para"/><w:basedOn w:val="Normal"/>'
      '<w:pPr><w:jc w:val="center"/><w:spacing w:before="120" w:after="120" w:line="240" w:lineRule="auto"/><w:ind w:firstLine="0"/></w:pPr></w:style>'
      '<w:style w:type="paragraph" w:styleId="Reference"><w:name w:val="Reference"/><w:basedOn w:val="Normal"/>'
      '<w:pPr><w:jc w:val="left"/><w:spacing w:after="0" w:line="480" w:lineRule="auto"/><w:ind w:left="720" w:hanging="360" w:firstLine="0"/></w:pPr></w:style>'
      '<w:style w:type="paragraph" w:styleId="TitlePage"><w:name w:val="APA Title Page"/><w:basedOn w:val="Normal"/>'
      '<w:pPr><w:jc w:val="center"/><w:spacing w:after="0" w:line="480" w:lineRule="auto"/><w:ind w:firstLine="0"/></w:pPr></w:style>'
      '</w:styles>';

  static const String _numberingXml =
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<w:numbering xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">'
      '<w:abstractNum w:abstractNumId="1"><w:multiLevelType w:val="singleLevel"/>'
      '<w:lvl w:ilvl="0"><w:start w:val="1"/><w:numFmt w:val="bullet"/>'
      '<w:lvlText w:val="o"/>'
      '<w:lvlJc w:val="left"/><w:pPr><w:ind w:left="720" w:hanging="360"/></w:pPr></w:lvl></w:abstractNum>'
      '<w:abstractNum w:abstractNumId="2"><w:multiLevelType w:val="singleLevel"/>'
      '<w:lvl w:ilvl="0"><w:start w:val="1"/><w:numFmt w:val="decimal"/>'
      '<w:lvlText w:val="%1."/>'
      '<w:lvlJc w:val="left"/><w:pPr><w:ind w:left="720" w:hanging="360"/></w:pPr></w:lvl></w:abstractNum>'
      '<w:num w:numId="1"><w:abstractNumId w:val="1"/></w:num>'
      '<w:num w:numId="2"><w:abstractNumId w:val="2"/></w:num>'
      '</w:numbering>';
}
