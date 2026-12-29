import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

import '../../../viewer/data/services/xlsx_worksheet_rows.dart';
import 'document_export_service.dart';

/// One slide in a Makaw-authored deck (title + body lines + images).
class PptxSlideContent {
  final String title;
  final List<String> lines;

  /// Embedded raster images to place on the slide's right column.
  final List<Uint8List> images;

  const PptxSlideContent({
    this.title = '',
    this.lines = const [],
    this.images = const [],
  });
}

/// Pure-Dart writers/readers for the binary Office formats Android Folio can
/// now create and edit (Docs `.docx`, Sheets `.xlsx`, Slides `.pptx`).
///
/// Files are produced from scratch as real OOXML packages — no templates are
/// copied — and are validated in tests by round-tripping through the app's
/// own readers ([DocumentToHtml] native DOCX path, [XlsxWorksheetRows],
/// `PptxParser`) so what Makaw creates is what Makaw (and Office) can open.
///
/// Scope is honest: the writers cover the document model the Android
/// editors expose (headings/paragraphs/lists/quotes/code/equations/links for
/// Docs; a string grid for Sheets; title + body bullets per slide for
/// Slides). Advanced Word/Excel/PowerPoint features are not authored.
class OfficeDocumentWriters {
  OfficeDocumentWriters._();

  static const String _xmlHeader =
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n';

  static String _esc(String value) => value
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      .replaceAll("'", '&apos;');

  static String _columnName(int index) {
    var n = index + 1;
    final b = StringBuffer();
    while (n > 0) {
      n--;
      b.write(String.fromCharCode(65 + (n % 26)));
      n ~/= 26;
    }
    return b.toString();
  }

  static Uint8List _zip(Map<String, List<int>> parts) {
    final archive = Archive();
    parts.forEach((name, bytes) {
      archive.addFile(ArchiveFile(name, bytes.length, bytes));
    });
    return Uint8List.fromList(ZipEncoder().encode(archive));
  }

  static List<int> _utf8(String s) => utf8.encode(s);

  static const String _corePropsXml = '$_xmlHeader'
      '<cp:coreProperties '
      'xmlns:cp="http://schemas.openxmlformats.org/package/2006/metadata/core-properties" '
      'xmlns:dc="http://purl.org/dc/elements/1.1/" '
      'xmlns:dcterms="http://purl.org/dc/terms/" '
      'xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">'
      '<dc:creator>Makaw</dc:creator>'
      '<cp:lastModifiedBy>Makaw</cp:lastModifiedBy>'
      '</cp:coreProperties>';

  static const String _appPropsXml = '$_xmlHeader'
      '<Properties '
      'xmlns="http://schemas.openxmlformats.org/officeDocument/2006/extended-properties" '
      'xmlns:vt="http://schemas.openxmlformats.org/officeDocument/2006/docPropsVTypes">'
      '<Application>Makaw Folio</Application>'
      '</Properties>';

  // ── DOCX (Docs) ────────────────────────────────────────────────────────────

  /// Builds a real `.docx` for a new Document from the markdown-lite body.
  static Uint8List buildDocxBytes({
    required String title,
    String body = '',
  }) {
    final markdown = body.trim().isEmpty
        ? '# $title\n\nStart writing here.\n'
        : body;
    return DocumentExportService.buildDocxBytes(
      markdown: markdown,
      title: title,
    );
  }

  /// Parses a `.docx` back into markdown-lite for the Jot editor.
  ///
  /// Handles the model Makaw authors: Title/Heading1-3, paragraphs, bullet
  /// (`numId` 1) and numbered (`numId` 2) lists, quotes, code and equation
  /// blocks, horizontal rules, bold/italic/code runs, hyperlinks, and basic
  /// tables (first row = header). Embedded images become `[Image: alt]`
  /// placeholders because their source path is not recoverable from the
  /// package; the bytes stay in the document until the next save.
  static String docxToMarkdown(Uint8List bytes) {
    final archive = ZipDecoder().decodeBytes(bytes);
    final byName = <String, ArchiveFile>{
      for (final f in archive.files)
        if (f.isFile) f.name.toLowerCase(): f,
    };
    final docFile = byName['word/document.xml'];
    if (docFile == null) return '';
    final rels = <String, String>{};
    final relFile = byName['word/_rels/document.xml.rels'];
    if (relFile != null) {
      try {
        final relDoc = XmlDocument.parse(
          utf8.decode(relFile.content as List<int>, allowMalformed: true),
        );
        for (final rel in relDoc.findAllElements('Relationship', namespace: '*')) {
          final id = rel.getAttribute('Id');
          final target = rel.getAttribute('Target');
          if (id != null && target != null) rels[id] = target;
        }
      } catch (_) {}
    }
    final doc = XmlDocument.parse(
      utf8.decode(docFile.content as List<int>, allowMalformed: true),
    );
    final body = doc.findAllElements('body', namespace: '*').firstOrNull;
    if (body == null) return '';
    final out = <String>[];
    for (final child in body.childElements) {
      final local = child.name.local;
      if (local == 'p') {
        final md = _docxParagraphToMarkdown(child, rels);
        if (md != null) out.add(md);
      } else if (local == 'tbl') {
        out.add(_docxTableToMarkdown(child, rels));
      }
    }
    return '${out.join('\n\n').trimRight()}\n';
  }

  static String? _wAttr(XmlElement? el, String local) {
    if (el == null) return null;
    return el.getAttribute('w:$local') ??
        el.getAttribute(
            '{http://schemas.openxmlformats.org/wordprocessingml/2006/main}$local');
  }

  static String? _childAttr(XmlElement parent, String child, String attr) {
    final el = parent.findElements(child, namespace: '*').firstOrNull;
    return el == null ? null : _wAttr(el, attr);
  }

  static String? _docxParagraphToMarkdown(
    XmlElement p,
    Map<String, String> rels,
  ) {
    final pPr = p.findElements('pPr', namespace: '*').firstOrNull;
    final style = (_childAttr(pPr ?? p, 'pStyle', 'val') ?? '').toLowerCase();
    final numId = _docxNumId(pPr);
    // Page-break-only paragraph: skip (blank line separator already added).
    final hasPageBreak = p.findAllElements('br', namespace: '*').any(
        (br) => _wAttr(br, 'type') == 'page');
    final text = _docxInlineToMarkdown(p, rels).trimRight();
    if (hasPageBreak && text.trim().isEmpty) return null;
    if (text.trim().isEmpty && style != 'code' && style != 'equation') {
      // Empty horizontal-rule paragraph carries a bottom border.
      final hasRule = pPr?.findElements('pBdr', namespace: '*').isNotEmpty ?? false;
      return hasRule ? '---' : null;
    }
    if (style == 'title' || style == 'heading1') return '# $text';
    if (style == 'heading2') return '## $text';
    if (style == 'heading3') return '### $text';
    if (style == 'quote') return '> $text';
    if (style == 'code') return '```\n${_docxCodeText(p)}\n```';
    if (style == 'equation') return '\$\$\n${_docxCodeText(p)}\n\$\$';
    if (numId == '1') return '- $text';
    if (numId == '2') return '1. $text';
    if (numId != null && numId != '0') return '- $text';
    if (style == 'listparagraph') return '- $text';
    return text;
  }

  static String? _docxNumId(XmlElement? pPr) {
    if (pPr == null) return null;
    final numPr = pPr.findElements('numPr', namespace: '*').firstOrNull;
    if (numPr == null) return null;
    return _childAttr(numPr, 'numId', 'val');
  }

  static String _docxCodeText(XmlElement p) {
    final b = StringBuffer();
    for (final el in p.descendants) {
      if (el is XmlElement) {
        if (el.name.local == 't') b.write(el.innerText);
        if (el.name.local == 'br') b.write('\n');
      }
    }
    return b.toString();
  }

  static String _docxInlineToMarkdown(
    XmlElement scope,
    Map<String, String> rels,
  ) {
    final b = StringBuffer();
    void walk(XmlElement el) {
      for (final ch in el.childElements) {
        switch (ch.name.local) {
          case 'r':
            b.write(_docxRunToMarkdown(ch));
          case 'hyperlink':
            final rid = ch.getAttribute('r:id') ??
                ch.getAttribute(
                    '{http://schemas.openxmlformats.org/officeDocument/2006/relationships}id');
            final href = rid != null ? rels[rid] : null;
            final inner = StringBuffer();
            for (final run in ch.childElements) {
              if (run.name.local == 'r') inner.write(_docxRunToMarkdown(run));
            }
            if (href != null && href.isNotEmpty) {
              b.write('[${inner.toString()}]($href)');
            } else {
              b.write(inner.toString());
            }
          case 'ins':
          case 'smartTag':
          case 'sdt':
            walk(ch);
          default:
            break;
        }
      }
    }

    walk(scope);
    return b.toString();
  }

  static String _docxRunToMarkdown(XmlElement r) {
    final rPr = r.findElements('rPr', namespace: '*').firstOrNull;
    final bold = rPr?.findElements('b', namespace: '*').isNotEmpty ?? false;
    final italic = rPr?.findElements('i', namespace: '*').isNotEmpty ?? false;
    final code = rPr?.findElements('rFonts', namespace: '*').any((f) =>
            (_wAttr(f, 'ascii') ?? '').toLowerCase() == 'consolas') ??
        false;
    final alt = r
        .findAllElements('docPr', namespace: '*')
        .firstOrNull
        ?.getAttribute('name');
    final sb = StringBuffer();
    for (final ch in r.childElements) {
      final local = ch.name.local;
      if (local == 't') {
        sb.write(ch.innerText);
      } else if (local == 'br') {
        if (_wAttr(ch, 'type') == 'page') continue;
        sb.write('\n');
      } else if (local == 'drawing' || local == 'pict') {
        final name = alt?.trim() ?? '';
        sb.write(name.isEmpty ? '[Image]' : '[Image: $name]');
      }
    }
    var text = sb.toString();
    if (text.isEmpty) return '';
    // Don't wrap whitespace-only runs.
    if (text.trim().isEmpty) return text;
    final lead = text.startsWith(' ') ? ' ' : '';
    final trail = text.endsWith(' ') ? ' ' : '';
    var core = text.trim();
    if (code && !core.contains('`')) core = '`$core`';
    if (italic && !core.startsWith('*')) core = '*$core*';
    if (bold && !core.startsWith('**')) core = '**$core**';
    return '$lead$core$trail';
  }

  static String _docxTableToMarkdown(
    XmlElement tbl,
    Map<String, String> rels,
  ) {
    final rows = <List<String>>[];
    for (final tr in tbl.childElements.where((c) => c.name.local == 'tr')) {
      final cells = <String>[];
      for (final tc in tr.childElements.where((c) => c.name.local == 'tc')) {
        final parts = <String>[];
        for (final p in tc.childElements.where((c) => c.name.local == 'p')) {
          final md = _docxInlineToMarkdown(p, rels).trim();
          if (md.isNotEmpty) parts.add(md);
        }
        cells.add(parts.join(' ').replaceAll('|', r'\|'));
      }
      if (cells.isNotEmpty) rows.add(cells);
    }
    if (rows.isEmpty) return '';
    final width = rows.fold<int>(0, (m, r) => r.length > m ? r.length : m);
    String line(List<String> cells) {
      final padded = [...cells, ...List<String>.filled(width - cells.length, '')];
      return '| ${padded.join(' | ')} |';
    }

    final b = StringBuffer();
    b.writeln(line(rows.first));
    b.writeln('| ${List<String>.filled(width, '---').join(' | ')} |');
    for (final row in rows.skip(1)) {
      b.writeln(line(row));
    }
    return b.toString().trimRight();
  }

  // ── XLSX (Sheets) ──────────────────────────────────────────────────────────

  /// Builds a real `.xlsx` with one worksheet. Cells are written as inline
  /// strings so text like `007` or `=SUM(A1)` stays literal and round-trips
  /// through [readXlsxFirstSheet] unchanged.
  static Uint8List buildXlsxBytes({
    required List<List<String>> rows,
    String sheetName = 'Sheet1',
  }) {
    final safeSheet = _xlsxSheetName(sheetName);
    final width = rows.fold<int>(0, (m, r) => r.length > m ? r.length : m);
    final rowXml = StringBuffer();
    for (var r = 0; r < rows.length; r++) {
      final row = rows[r];
      rowXml.write('<row r="${r + 1}">');
      for (var c = 0; c < row.length; c++) {
        final v = row[c];
        final ref = '${_columnName(c)}${r + 1}';
        if (v.isEmpty) {
          // Keep the cell address so trailing blanks survive a round-trip.
          rowXml.write('<c r="$ref"/>');
          continue;
        }
        rowXml.write(
            '<c r="$ref" t="inlineStr"><is><t xml:space="preserve">${_esc(v)}</t></is></c>');
      }
      rowXml.write('</row>');
    }
    if (rows.isEmpty || width == 0) {
      rowXml.write('<row r="1"><c r="A1" t="inlineStr"><is><t xml:space="preserve"></t></is></c></row>');
    }

    final parts = <String, List<int>>{
      '[Content_Types].xml': _utf8('$_xmlHeader'
          '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
          '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
          '<Default Extension="xml" ContentType="application/xml"/>'
          '<Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>'
          '<Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>'
          '<Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>'
          '<Override PartName="/docProps/core.xml" ContentType="application/vnd.openxmlformats-package.core-properties+xml"/>'
          '<Override PartName="/docProps/app.xml" ContentType="application/vnd.openxmlformats-officedocument.extended-properties+xml"/>'
          '</Types>'),
      '_rels/.rels': _utf8('$_xmlHeader'
          '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
          '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>'
          '<Relationship Id="rId2" Type="http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties" Target="docProps/core.xml"/>'
          '<Relationship Id="rId3" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/extended-properties" Target="docProps/app.xml"/>'
          '</Relationships>'),
      'docProps/core.xml': _utf8(_corePropsXml),
      'docProps/app.xml': _utf8(_appPropsXml),
      'xl/workbook.xml': _utf8('$_xmlHeader'
          '<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" '
          'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">'
          '<sheets><sheet name="${_esc(safeSheet)}" sheetId="1" r:id="rId1"/></sheets>'
          '</workbook>'),
      'xl/_rels/workbook.xml.rels': _utf8('$_xmlHeader'
          '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
          '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/>'
          '<Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>'
          '</Relationships>'),
      'xl/styles.xml': _utf8('$_xmlHeader'
          '<styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
          '<fonts count="1"><font><sz val="11"/><name val="Calibri"/></font></fonts>'
          '<fills count="2"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill></fills>'
          '<borders count="1"><border><left/><right/><top/><bottom/><diagonal/></border></borders>'
          '<cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>'
          '<cellXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/></cellXfs>'
          '</styleSheet>'),
      'xl/worksheets/sheet1.xml': _utf8('$_xmlHeader'
          '<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
          '<sheetData>$rowXml</sheetData>'
          '</worksheet>'),
    };
    return _zip(parts);
  }

  static String _xlsxSheetName(String raw) {
    var s = raw.trim().replaceAll(RegExp(r'[\[\]:*?/\\]'), ' ');
    if (s.isEmpty) s = 'Sheet1';
    if (s.length > 31) s = s.substring(0, 31).trim();
    return s.isEmpty ? 'Sheet1' : s;
  }

  /// Reads the first worksheet of a `.xlsx` back into a row grid. Returns
  /// `null` when the package has no readable worksheet (caller shows an
  /// error rather than an empty grid).
  static ({String name, List<List<String>> rows})? readXlsxFirstSheet(
      Uint8List bytes) {
    try {
      final archive = ZipDecoder().decodeBytes(bytes);
      final byLower = <String, ArchiveFile>{};
      for (final f in archive.files) {
        if (f.isFile) {
          byLower[f.name
              .replaceAll('\\', '/')
              .replaceFirst(RegExp(r'^/'), '')
              .toLowerCase()] = f;
        }
      }
      final shared = <String>[];
      final sharedFile = byLower['xl/sharedstrings.xml'];
      if (sharedFile != null) {
        try {
          final doc = XmlDocument.parse(utf8.decode(
              sharedFile.content as List<int>,
              allowMalformed: true));
          for (final si in doc.findAllElements('si', namespace: '*')) {
            shared.add(si
                .findAllElements('t', namespace: '*')
                .map((t) => t.innerText)
                .join());
          }
        } catch (_) {}
      }
      final relTargets = <String, String>{};
      final relsFile = byLower['xl/_rels/workbook.xml.rels'];
      if (relsFile != null) {
        try {
          final relDoc = XmlDocument.parse(utf8.decode(
              relsFile.content as List<int>,
              allowMalformed: true));
          for (final rel
              in relDoc.findAllElements('Relationship', namespace: '*')) {
            final id = rel.getAttribute('Id') ?? '';
            var target = (rel.getAttribute('Target') ?? '')
                .replaceAll('\\', '/')
                .replaceFirst(RegExp(r'^/'), '');
            if (id.isNotEmpty && target.isNotEmpty) {
              if (!target.toLowerCase().startsWith('xl/')) {
                target = 'xl/$target';
              }
              relTargets[id] = target.toLowerCase();
            }
          }
        } catch (_) {}
      }
      String sheetName = 'Sheet1';
      String? sheetPath;
      final wbFile = byLower['xl/workbook.xml'];
      if (wbFile != null) {
        try {
          final wbDoc = XmlDocument.parse(
              utf8.decode(wbFile.content as List<int>, allowMalformed: true));
          final sheet = wbDoc.findAllElements('sheet', namespace: '*').firstOrNull;
          if (sheet != null) {
            sheetName = sheet.getAttribute('name') ?? sheetName;
            final rId = sheet.getAttribute('r:id') ??
                sheet.getAttribute('id', namespace: '*');
            if (rId != null) sheetPath = relTargets[rId];
          }
        } catch (_) {}
      }
      ArchiveFile? sheetFile =
          sheetPath != null ? byLower[sheetPath] : null;
      if (sheetFile == null) {
        final candidates = byLower.entries
            .where((e) =>
                e.key.contains('xl/worksheets/') && e.key.endsWith('.xml'))
            .toList()
          ..sort((a, b) {
            final na = int.tryParse(
                    RegExp(r'(\d+)').firstMatch(a.key)?.group(1) ?? '0') ??
                0;
            final nb = int.tryParse(
                    RegExp(r'(\d+)').firstMatch(b.key)?.group(1) ?? '0') ??
                0;
            return na.compareTo(nb);
          });
        if (candidates.isEmpty) return null;
        sheetFile = candidates.first.value;
      }
      final rows = XlsxWorksheetRows().read(
        utf8.decode(sheetFile.content as List<int>, allowMalformed: true),
        shared,
      );
      return (name: sheetName, rows: rows);
    } catch (_) {
      return null;
    }
  }

  // ── PPTX (Slides) ──────────────────────────────────────────────────────────

  static const String _aNs =
      'http://schemas.openxmlformats.org/drawingml/2006/main';
  static const String _pNs =
      'http://schemas.openxmlformats.org/presentationml/2006/main';
  static const String _rNs =
      'http://schemas.openxmlformats.org/officeDocument/2006/relationships';

  /// Builds a real `.pptx` deck. Every slide carries a title placeholder and
  /// a body placeholder with one paragraph per line, which is exactly the
  /// model `PptxParser` reads back into the Slides editor/viewer.
  static Uint8List buildPptxBytes({required List<PptxSlideContent> slides}) {
    final deck = slides.isEmpty
        ? const [PptxSlideContent(title: 'Untitled Slides')]
        : slides;

    // Assign media parts for embedded images up front so content types
    // and per-slide rels can reference them.
    final mediaParts = <String, List<int>>{};
    final slideImageRels = <List<({String relId, String partName})>>[];
    var mediaCounter = 0;
    final mediaDefaults = <String, String>{};
    for (final slide in deck) {
      final relsForSlide = <({String relId, String partName})>[];
      for (var j = 0; j < slide.images.length; j++) {
        final bytes = slide.images[j];
        if (bytes.isEmpty) continue;
        mediaCounter++;
        final ext = _imageExtForBytes(bytes);
        final partName = 'ppt/media/image$mediaCounter.$ext';
        mediaParts[partName] = bytes;
        mediaDefaults[ext] = switch (ext) {
          'png' => 'image/png',
          'gif' => 'image/gif',
          'webp' => 'image/webp',
          'bmp' => 'image/bmp',
          _ => 'image/jpeg',
        };
        relsForSlide.add((relId: 'rId${j + 2}', partName: partName));
      }
      slideImageRels.add(relsForSlide);
    }

    final contentTypes = StringBuffer('$_xmlHeader'
        '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
        '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
        '<Default Extension="xml" ContentType="application/xml"/>');
    for (final e in mediaDefaults.entries) {
      contentTypes
          .write('<Default Extension="${e.key}" ContentType="${e.value}"/>');
    }
    contentTypes.write(
        '<Override PartName="/ppt/presentation.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.presentation.main+xml"/>'
        '<Override PartName="/ppt/slideMasters/slideMaster1.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.slideMaster+xml"/>'
        '<Override PartName="/ppt/slideLayouts/slideLayout1.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.slideLayout+xml"/>'
        '<Override PartName="/ppt/theme/theme1.xml" ContentType="application/vnd.openxmlformats-officedocument.theme+xml"/>');
    for (var i = 1; i <= deck.length; i++) {
      contentTypes.write(
          '<Override PartName="/ppt/slides/slide$i.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.slide+xml"/>');
    }
    contentTypes.write(
        '<Override PartName="/docProps/core.xml" ContentType="application/vnd.openxmlformats-package.core-properties+xml"/>'
        '<Override PartName="/docProps/app.xml" ContentType="application/vnd.openxmlformats-officedocument.extended-properties+xml"/>'
        '</Types>');

    final parts = <String, List<int>>{
      '[Content_Types].xml': _utf8(contentTypes.toString()),
      '_rels/.rels': _utf8('$_xmlHeader'
          '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
          '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="ppt/presentation.xml"/>'
          '<Relationship Id="rId2" Type="http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties" Target="docProps/core.xml"/>'
          '<Relationship Id="rId3" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/extended-properties" Target="docProps/app.xml"/>'
          '</Relationships>'),
      'docProps/core.xml': _utf8(_corePropsXml),
      'docProps/app.xml': _utf8(_appPropsXml),
      'ppt/slideMasters/slideMaster1.xml': _utf8(_slideMasterXml),
      'ppt/slideMasters/_rels/slideMaster1.xml.rels': _utf8('$_xmlHeader'
          '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
          '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideLayout" Target="../slideLayouts/slideLayout1.xml"/>'
          '<Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/theme" Target="../theme/theme1.xml"/>'
          '</Relationships>'),
      'ppt/slideLayouts/slideLayout1.xml': _utf8(_slideLayoutXml),
      'ppt/slideLayouts/_rels/slideLayout1.xml.rels': _utf8('$_xmlHeader'
          '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
          '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideMaster" Target="../slideMasters/slideMaster1.xml"/>'
          '</Relationships>'),
      'ppt/theme/theme1.xml': _utf8(_themeXml),
    };

    final sldIds = StringBuffer();
    final presRels = StringBuffer('$_xmlHeader'
        '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
        '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideMaster" Target="slideMasters/slideMaster1.xml"/>'
        '<Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/theme" Target="theme/theme1.xml"/>');
    parts.addAll(mediaParts);
    for (var i = 0; i < deck.length; i++) {
      final n = i + 1;
      final relId = 'rId${i + 3}';
      sldIds.write('<p:sldId id="${255 + n}" r:id="$relId"/>');
      presRels.write(
          '<Relationship Id="$relId" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide" Target="slides/slide$n.xml"/>');
      final imgRels = slideImageRels[i];
      parts['ppt/slides/slide$n.xml'] =
          _utf8(_slideXml(deck[i], [for (final r in imgRels) r.relId]));
      final relsBuf = StringBuffer('$_xmlHeader'
          '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
          '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideLayout" Target="../slideLayouts/slideLayout1.xml"/>');
      for (final r in imgRels) {
        final target = '../${r.partName.substring(4)}';
        relsBuf.write(
            '<Relationship Id="${r.relId}" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/image" Target="$target"/>');
      }
      relsBuf.write('</Relationships>');
      parts['ppt/slides/_rels/slide$n.xml.rels'] = _utf8(relsBuf.toString());
    }
    presRels.write('</Relationships>');

    parts['ppt/presentation.xml'] = _utf8('$_xmlHeader'
        '<p:presentation xmlns:a="$_aNs" xmlns:r="$_rNs" xmlns:p="$_pNs">'
        '<p:sldMasterIdLst><p:sldMasterId id="2147483648" r:id="rId1"/></p:sldMasterIdLst>'
        '<p:sldIdLst>$sldIds</p:sldIdLst>'
        '<p:sldSz cx="9144000" cy="6858000"/>'
        '<p:notesSz cx="6858000" cy="9144000"/>'
        '</p:presentation>');
    parts['ppt/_rels/presentation.xml.rels'] = _utf8(presRels.toString());
    return _zip(parts);
  }

  static String _runText(String text) {
    if (text.isEmpty) return '';
    return '<a:r><a:rPr lang="en-US" dirty="0"/><a:t>${_esc(text)}</a:t></a:r>';
  }

  static String _imageExtForBytes(List<int> bytes) {
    if (bytes.length >= 8 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47) {
      return 'png';
    }
    if (bytes.length >= 6 &&
        bytes[0] == 0x47 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46) {
      return 'gif';
    }
    if (bytes.length >= 12 &&
        bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45) {
      return 'webp';
    }
    if (bytes.length >= 2 && bytes[0] == 0x42 && bytes[1] == 0x4D) {
      return 'bmp';
    }
    return 'jpg';
  }

  static String _slideXml(PptxSlideContent slide, List<String> imageRelIds) {
    final title = slide.title.trim();
    final allLines = slide.lines.isEmpty ? const [''] : slide.lines;

    // Split pipe-table groups (header + |---| separator + rows) out of the
    // body lines so they become real table frames instead of text.
    final textLines = <String>[];
    final tables = <List<List<String>>>[];
    var li = 0;
    while (li < allLines.length) {
      final line = allLines[li].trim();
      final isSep = (String s) =>
          s.startsWith('|') && s.contains('-') && RegExp(r'^[\s|:\-]+$').hasMatch(s);
      if (line.startsWith('|') &&
          li + 1 < allLines.length &&
          isSep(allLines[li + 1].trim())) {
        final rows = <List<String>>[];
        List<String> parseRow(String l) {
          final parts = l.trim().split('|').map((c) => c.trim()).toList();
          if (parts.isNotEmpty && parts.first.isEmpty) parts.removeAt(0);
          if (parts.isNotEmpty && parts.last.isEmpty) parts.removeLast();
          return parts.isEmpty ? [''] : parts;
        }

        rows.add(parseRow(line));
        li += 2; // header + separator
        while (li < allLines.length && allLines[li].trim().startsWith('|')) {
          rows.add(parseRow(allLines[li].trim()));
          li++;
        }
        if (rows.isNotEmpty) tables.add(rows);
        continue;
      }
      textLines.add(allLines[li]);
      li++;
    }

    final bodyParas = StringBuffer();
    for (final line in textLines) {
      bodyParas.write('<a:p>${_runText(line)}</a:p>');
    }
    if (bodyParas.isEmpty) bodyParas.write('<a:p/>');

    final hasImages = imageRelIds.isNotEmpty;
    final bodyWidth = hasImages ? 4600000 : 7772400;

    final extraShapes = StringBuffer();
    var shapeId = 10;
    // Table frames below the body text.
    for (var t = 0; t < tables.length; t++) {
      final rows = tables[t];
      final cols = rows.fold<int>(0, (m, r) => r.length > m ? r.length : m);
      if (cols == 0) continue;
      final frameY = 4300000 + t * 900000;
      final frameH = 1800000;
      final colW = bodyWidth ~/ cols;
      final buf = StringBuffer()
        ..write(
            '<p:graphicFrame><p:nvGraphicFramePr><p:cNvPr id="${shapeId++}" name="Table ${t + 1}"/><p:cNvGraphicFramePr><a:graphicFrameLocks noGrp="1"/></p:cNvGraphicFramePr><p:nvPr/></p:nvGraphicFramePr>')
        ..write(
            '<p:xfrm><a:off x="685800" y="$frameY"/><a:ext cx="$bodyWidth" cy="$frameH"/></p:xfrm>')
        ..write(
            '<a:graphic><a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/table"><a:tbl>')
        ..write(
            '<a:tblPr firstRow="1" bandRow="1"><a:tableStyleId>{5940675A-B579-460E-94D1-54222C63F5DA}</a:tableStyleId></a:tblPr><a:tblGrid>');
      for (var c = 0; c < cols; c++) {
        buf.write('<a:gridCol w="$colW"/>');
      }
      buf.write('</a:tblGrid>');
      for (final row in rows) {
        buf.write('<a:tr h="360000">');
        for (var c = 0; c < cols; c++) {
          final cell = c < row.length ? row[c] : '';
          buf.write(
              '<a:tc><a:txBody><a:bodyPr/><a:p>${_runText(cell)}</a:p></a:txBody><a:tcPr/></a:tc>');
        }
        buf.write('</a:tr>');
      }
      buf.write('</a:tbl></a:graphicData></a:graphic></p:graphicFrame>');
      extraShapes.write(buf);
    }
    // Embedded images in a right-hand column.
    for (var j = 0; j < imageRelIds.length; j++) {
      final imgY = 2057400 + j * 1400000;
      extraShapes.write('<p:pic>'
          '<p:nvPicPr><p:cNvPr id="${shapeId++}" name="Picture ${j + 1}"/><p:cNvPicPr/><p:nvPr/></p:nvPicPr>'
          '<p:blipFill><a:blip r:embed="${imageRelIds[j]}"/><a:stretch><a:fillRect/></a:stretch></p:blipFill>'
          '<p:spPr><a:xfrm><a:off x="5550000" y="$imgY"/><a:ext cx="2950000" cy="1300000"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom></p:spPr>'
          '</p:pic>');
    }

    return '$_xmlHeader'
        '<p:sld xmlns:a="$_aNs" xmlns:r="$_rNs" xmlns:p="$_pNs">'
        '<p:cSld><p:spTree>'
        '<p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr>'
        '<p:grpSpPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="0" cy="0"/><a:chOff x="0" y="0"/><a:chExt cx="0" cy="0"/></a:xfrm></p:grpSpPr>'
        '<p:sp>'
        '<p:nvSpPr><p:cNvPr id="2" name="Title 1"/><p:cNvSpPr><a:spLocks noGrp="1"/></p:cNvSpPr><p:nvPr><p:ph type="title"/></p:nvPr></p:nvSpPr>'
        '<p:spPr><a:xfrm><a:off x="685800" y="685800"/><a:ext cx="7772400" cy="1143000"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom></p:spPr>'
        '<p:txBody><a:bodyPr/><a:lstStyle/><a:p>${_runText(title)}</a:p></p:txBody>'
        '</p:sp>'
        '<p:sp>'
        '<p:nvSpPr><p:cNvPr id="3" name="Content 1"/><p:cNvSpPr><a:spLocks noGrp="1"/></p:cNvSpPr><p:nvPr><p:ph type="body" idx="1"/></p:nvPr></p:nvSpPr>'
        '<p:spPr><a:xfrm><a:off x="685800" y="2057400"/><a:ext cx="$bodyWidth" cy="4114800"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom></p:spPr>'
        '<p:txBody><a:bodyPr/><a:lstStyle/>$bodyParas</p:txBody>'
        '</p:sp>'
        '$extraShapes'
        '</p:spTree></p:cSld>'
        '<p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr>'
        '</p:sld>';
  }

  static const String _grpTreeXml =
      '<p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr>'
      '<p:grpSpPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="0" cy="0"/><a:chOff x="0" y="0"/><a:chExt cx="0" cy="0"/></a:xfrm></p:grpSpPr>';

  static const String _slideMasterXml = '$_xmlHeader'
      '<p:sldMaster xmlns:a="$_aNs" xmlns:r="$_rNs" xmlns:p="$_pNs">'
      '<p:cSld><p:bg><p:bgRef idx="1001"><a:schemeClr val="bg1"/></p:bgRef></p:bg>'
      '<p:spTree>$_grpTreeXml</p:spTree></p:cSld>'
      '<p:clrMap bg1="lt1" tx1="dk1" bg2="lt2" tx2="dk2" accent1="accent1" accent2="accent2" accent3="accent3" accent4="accent4" accent5="accent5" accent6="accent6" hlink="hlink" folHlink="folHlink"/>'
      '<p:sldLayoutIdLst><p:sldLayoutId id="2147483649" r:id="rId1"/></p:sldLayoutIdLst>'
      '<p:txStyles>'
      '<p:titleStyle><a:lvl1pPr algn="ctr"><a:defRPr sz="4400"/></a:lvl1pPr></p:titleStyle>'
      '<p:bodyStyle><a:lvl1pPr><a:defRPr sz="2400"/></a:lvl1pPr></p:bodyStyle>'
      '<p:otherStyle><a:defRPr sz="1800"/></p:otherStyle>'
      '</p:txStyles>'
      '</p:sldMaster>';

  static const String _slideLayoutXml = '$_xmlHeader'
      '<p:sldLayout xmlns:a="$_aNs" xmlns:r="$_rNs" xmlns:p="$_pNs" type="obj" preserve="1">'
      '<p:cSld name="Title and Content"><p:spTree>$_grpTreeXml</p:spTree></p:cSld>'
      '<p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr>'
      '</p:sldLayout>';

  static const String _themeXml = '$_xmlHeader'
      '<a:theme xmlns:a="$_aNs" name="Makaw">'
      '<a:themeElements>'
      '<a:clrScheme name="Makaw">'
      '<a:dk1><a:srgbClr val="000000"/></a:dk1><a:lt1><a:srgbClr val="FFFFFF"/></a:lt1>'
      '<a:dk2><a:srgbClr val="1F2937"/></a:dk2><a:lt2><a:srgbClr val="F3F4F6"/></a:lt2>'
      '<a:accent1><a:srgbClr val="818CF8"/></a:accent1><a:accent2><a:srgbClr val="F472B6"/></a:accent2>'
      '<a:accent3><a:srgbClr val="34D399"/></a:accent3><a:accent4><a:srgbClr val="FBBF24"/></a:accent4>'
      '<a:accent5><a:srgbClr val="60A5FA"/></a:accent5><a:accent6><a:srgbClr val="F87171"/></a:accent6>'
      '<a:hlink><a:srgbClr val="2563EB"/></a:hlink><a:folHlink><a:srgbClr val="7C3AED"/></a:folHlink>'
      '</a:clrScheme>'
      '<a:fontScheme name="Makaw">'
      '<a:majorFont><a:latin typeface="Calibri"/><a:ea typeface=""/><a:cs typeface=""/></a:majorFont>'
      '<a:minorFont><a:latin typeface="Calibri"/><a:ea typeface=""/><a:cs typeface=""/></a:minorFont>'
      '</a:fontScheme>'
      '<a:fmtScheme name="Makaw">'
      '<a:fillStyleLst><a:solidFill><a:schemeClr val="phClr"/></a:solidFill><a:solidFill><a:schemeClr val="phClr"/></a:solidFill><a:solidFill><a:schemeClr val="phClr"/></a:solidFill></a:fillStyleLst>'
      '<a:lnStyleLst><a:ln w="9525"><a:solidFill><a:schemeClr val="phClr"/></a:solidFill></a:ln><a:ln w="9525"><a:solidFill><a:schemeClr val="phClr"/></a:solidFill></a:ln><a:ln w="9525"><a:solidFill><a:schemeClr val="phClr"/></a:solidFill></a:ln></a:lnStyleLst>'
      '<a:effectStyleLst><a:effectStyle><a:effectLst/></a:effectStyle><a:effectStyle><a:effectLst/></a:effectStyle><a:effectStyle><a:effectLst/></a:effectStyle></a:effectStyleLst>'
      '<a:bgFillStyleLst><a:solidFill><a:schemeClr val="phClr"/></a:solidFill><a:solidFill><a:schemeClr val="phClr"/></a:solidFill><a:solidFill><a:schemeClr val="phClr"/></a:solidFill></a:bgFillStyleLst>'
      '</a:fmtScheme>'
      '</a:themeElements>'
      '</a:theme>';
}
