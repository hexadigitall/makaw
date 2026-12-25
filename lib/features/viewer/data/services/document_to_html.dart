import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:xml/xml.dart';

class DocumentToHtml {
  static Future<String> convert(File file) async {
    final bytes = await file.readAsBytes();
    final ext = file.path.split('.').last.toLowerCase();
    final body = await _body(bytes, ext);
    if (ext == 'docx') return body;
    return _wrap(body);
  }

  static Future<String> _body(List<int> bytes, String ext) async {
    switch (ext) {
      case 'docx':
      case 'docm':
      case 'dotx':
      case 'dotm':
        return _docx(bytes);
      case 'odt':
      case 'ott':
      case 'sxw':
      case 'stw':
        return _odt(bytes);
      case 'fodt':
        return _odtContentXml(utf8.decode(bytes, allowMalformed: true));
      case 'rtf':
        return _rtf(utf8.decode(bytes, allowMalformed: true));
      case 'doc':
      case 'dot':
      case 'wps':
      case 'wpd':
      case 'wri':
      case 'pub':
      case 'hwp':
        return _doc(bytes);
      case 'hwpx':
        return _genericZipXmlText(bytes, label: 'HWPX Document');
      case 'fb2':
        return _fb2(utf8.decode(bytes, allowMalformed: true));
      case 'enex':
        return _enex(utf8.decode(bytes, allowMalformed: true));
      case 'abw':
      case 'zabw':
        return _abw(bytes, isZipped: ext == 'zabw');
      case 'idml':
      case 'scriv':
      case 'celtx':
        return _genericZipXmlText(bytes, label: '${ext.toUpperCase()} Manuscript');
      case 'pages':
        return _pages(bytes);
      default:
        return '<pre>${_e(utf8.decode(bytes, allowMalformed: true))}</pre>';
    }
  }

  // ── Helpers ─────────────────────────────────────────────────────

  static String _e(String s) => s.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;').replaceAll('"', '&quot;');

  static List<XmlElement> _fs(XmlElement p, String n) {
    final r = <XmlElement>[];
    for (final c in p.childElements) {
      if (c.name.local == n) r.add(c);
      r.addAll(_fs(c, n));
    }
    return r;
  }

  static String _imgMime(String path) {
    if (path.endsWith('.png')) return 'image/png';
    if (path.endsWith('.jpg') || path.endsWith('.jpeg')) return 'image/jpeg';
    if (path.endsWith('.gif')) return 'image/gif';
    if (path.endsWith('.bmp')) return 'image/bmp';
    return 'image/png';
  }

  // ── DOCX via Mammoth.js ───────────────────────────────────────

  static Future<String> _docx(List<int> bytes) async {
    try {
      final mammothJs = await rootBundle.loadString('assets/js/mammoth.min.js');
      final docxBase64 = base64Encode(bytes);

      // Build HTML with Mammoth.js embedded + auto-conversion
      final buf = StringBuffer();
      buf.write('<!DOCTYPE html><html><head><meta charset="utf-8">');
      buf.write('<meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=5,viewport-fit=cover">');
      buf.write('<style>');
      buf.write('*{box-sizing:border-box;margin:0;padding:0}');
      buf.write('html,body{width:100%;height:100%}');
      buf.write('body{background:#0F172A;color:#E2E8F0;font-family:-apple-system,BlinkMacSystemFont,Roboto,sans-serif;font-size:16px;line-height:1.65;padding:16px;word-wrap:break-word;overflow-wrap:break-word}');
      buf.write('@media(orientation:landscape){body{padding:8px 20px}}');
      buf.write('h1{font-size:1.8em;font-weight:700;margin:0.6em 0 0.3em;color:#F8FAFC}');
      buf.write('h2{font-size:1.5em;font-weight:700;margin:0.5em 0 0.3em;color:#F8FAFC}');
      buf.write('h3{font-size:1.25em;font-weight:600;margin:0.5em 0 0.3em;color:#F1F5F9}');
      buf.write('h4{font-size:1.1em;font-weight:600;margin:0.5em 0 0.3em;color:#F1F5F9}');
      buf.write('h5{font-size:1em;font-weight:600;margin:0.5em 0 0.3em;color:#E2E8F0}');
      buf.write('h6{font-size:0.9em;font-weight:600;margin:0.5em 0 0.3em;color:#CBD5E1}');
      buf.write('p{margin:0.5em 0}');
      buf.write('table{display:block;max-width:100%;overflow-x:auto;-webkit-overflow-scrolling:touch;border-collapse:collapse;margin:12px 0;font-size:14px}');
      buf.write('th,td{border:1px solid #475569;padding:6px 8px;vertical-align:top}');
      buf.write('th{background:#1E293B;font-weight:600;color:#F1F5F9}');
      buf.write('tr:nth-child(even) td{background:rgba(255,255,255,0.02)}');
      buf.write('img,svg{max-width:100%;height:auto;display:block;margin:8px 0;border-radius:4px}');
      buf.write('a{color:#38BDF8;text-decoration:underline}');
      buf.write('ul,ol{margin:0.5em 0;padding-left:1.5em}');
      buf.write('li{margin:0.25em 0}');
      buf.write('blockquote{border-left:3px solid #38BDF8;margin:0.5em 0;padding:0.5em 1em;background:rgba(56,189,248,0.05)}');
      buf.write('pre{white-space:pre-wrap;font-family:monospace;font-size:14px;background:#1E293B;padding:12px;border-radius:6px;overflow-x:auto}');
      buf.write('#loader{display:flex;align-items:center;justify-content:center;min-height:50vh;flex-direction:column;gap:12px}');
      buf.write('#loader .spinner{width:32px;height:32px;border:3px solid #334155;border-top-color:#00897B;border-radius:50%;animation:spin 0.8s linear infinite}');
      buf.write('@keyframes spin{to{transform:rotate(360deg)}}');
      buf.write('</style></head><body>');
      buf.write('<div id="loader"><div class="spinner"></div><span style="color:#94A3B8">Converting document...</span></div>');
      buf.write('<div id="content" style="display:none"></div>');
      buf.write('<script>');
      buf.write(mammothJs);
      buf.write(r'''
(function() {
  try {
    var b64 = "''' + docxBase64 + r'''";
    var raw = atob(b64);
    var bytes = new Uint8Array(raw.length);
    for (var i = 0; i < raw.length; i++) bytes[i] = raw.charCodeAt(i);
    mammoth.convertToHtml({arrayBuffer: bytes.buffer}, {
      styleMap: [
        "p[style-name='Heading 1'] => h1:fresh",
        "p[style-name='Heading 2'] => h2:fresh",
        "p[style-name='Heading 3'] => h3:fresh",
        "p[style-name='Heading 4'] => h4:fresh",
        "p[style-name='Heading 5'] => h5:fresh",
        "p[style-name='Heading 6'] => h6:fresh",
        "p[style-name='Title'] => h1:fresh",
        "p[style-name='Subtitle'] => h2:fresh",
        "p[style-name='Quote'] => blockquote:fresh",
        "p[style-name='Intense Quote'] => blockquote:fresh",
        "p[style-name='Code'] => pre:fresh",
        "b => strong",
        "i => em"
      ],
      convertImage: mammoth.images.imgElement(function(image) {
        return image.read("base64").then(function(imageBuffer) {
          return {src: "data:" + image.contentType + ";base64," + imageBuffer};
        });
      })
    }).then(function(result) {
      var loader = document.getElementById("loader");
      var content = document.getElementById("content");
      loader.style.display = "none";
      content.style.display = "block";
      content.innerHTML = result.value || "<p style='color:#94A3B8'>No content found in document</p>";
      if (result.messages.length > 0) {
        var msgs = result.messages.map(function(m) { return m.message; }).join("; ");
        console.log("Mammoth warnings: " + msgs);
      }
    }).catch(function(err) {
      document.getElementById("loader").innerHTML = "<p style='color:#F87171'>Error converting: " + err.message + "</p>";
    });
  } catch(e) {
    document.getElementById("loader").innerHTML = "<p style='color:#F87171'>Error: " + e.message + "</p>";
  }
})();
''');
      buf.write('</script></body></html>');
      return buf.toString();
    } catch (e) {
      // Mammoth asset/JS unavailable: fall back to the native Dart reader
      // instead of failing the document outright.
      try {
        final native = docxToHtmlNative(bytes);
        if (native.trim().isNotEmpty) return _wrap(native);
      } catch (_) {}
      return '<p style="color:#F87171;padding:20px">Error loading document converter: $e</p>';
    }
  }

  /// Native DOCX reader used when the Mammoth/WebView path cannot run.
  /// Handles paragraphs/headings, bold/italic runs, hyperlinks, tables,
  /// and embedded images from `word/document.xml`.
  @visibleForTesting
  static String docxToHtmlNative(List<int> bytes) {
    final arc = ZipDecoder().decodeBytes(bytes);
    final byName = <String, ArchiveFile>{
      for (final f in arc.files)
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
    final images = <String, String>{};
    for (final f in arc.files) {
      if (!f.isFile || !f.name.toLowerCase().startsWith('word/media/')) continue;
      final data = f.content as List<int>;
      if (data.length > 8 * 1024 * 1024) continue;
      images[f.name.substring('word/'.length).toLowerCase()] =
          'data:${_imgMime(f.name.toLowerCase())};base64,${base64Encode(data)}';
    }

    final doc = XmlDocument.parse(
      utf8.decode(docFile.content as List<int>, allowMalformed: true),
    );
    final body = doc.findAllElements('body', namespace: '*').firstOrNull;
    if (body == null) return '';
    final formats = _docxNumberingFormats(byName);
    final buf = StringBuffer();
    String? openList;
    void closeList() {
      if (openList != null) {
        buf.write('</$openList>\n');
        openList = null;
      }
    }

    for (final child in body.childElements) {
      if (child.name.local == 'p') {
        final ordered = _docxListOrdered(child, formats);
        if (ordered != null) {
          final inner = _docxInline(child, rels, images);
          if (inner.trim().isEmpty) continue;
          final tag = ordered ? 'ol' : 'ul';
          if (openList != tag) {
            closeList();
            buf.write('<$tag>\n');
            openList = tag;
          }
          buf.write('<li>$inner</li>\n');
        } else {
          closeList();
          buf.write(_docxPara(child, rels, images));
        }
      } else if (child.name.local == 'tbl') {
        closeList();
        buf.write(_docxTable(child, rels, images));
      } else {
        closeList();
      }
    }
    closeList();
    return buf.toString();
  }

  static String _docxPara(
    XmlElement p,
    Map<String, String> rels,
    Map<String, String> images,
  ) {
    final style = p
            .findElements('pPr', namespace: '*')
            .firstOrNull
            ?.findElements('pStyle', namespace: '*')
            .firstOrNull
            ?.getAttribute('w:val') ??
        p
            .findElements('pPr', namespace: '*')
            .firstOrNull
            ?.getAttribute('{http://schemas.openxmlformats.org/wordprocessingml/2006/main}val') ??
        '';
    final inner = _docxInline(p, rels, images);
    if (inner.trim().isEmpty) return '';
    final lower = style.toLowerCase();
    if (lower.startsWith('heading')) {
      final lvl = (int.tryParse(lower.replaceAll(RegExp(r'\D'), '')) ?? 1)
          .clamp(1, 6);
      return '<h$lvl>$inner</h$lvl>\n';
    }
    if (lower == 'title') return '<h1>$inner</h1>\n';
    if (lower.contains('quote')) return '<blockquote>$inner</blockquote>\n';
    return '<p>$inner</p>\n';
  }

  static String? _docxWVal(XmlElement? el, String local) {
    if (el == null) return null;
    return el.getAttribute('w:$local') ??
        el.getAttribute(
            '{http://schemas.openxmlformats.org/wordprocessingml/2006/main}$local');
  }

  /// Parses `word/numbering.xml` into numId -> numFmt (e.g. `bullet`,
  /// `decimal`) so ordered lists keep their numbering instead of being
  /// flattened into plain paragraphs (Windows reader parity).
  static Map<String, String> _docxNumberingFormats(
      Map<String, ArchiveFile> byName) {
    final result = <String, String>{};
    final file = byName['word/numbering.xml'];
    if (file == null) return result;
    try {
      final doc = XmlDocument.parse(
        utf8.decode(file.content as List<int>, allowMalformed: true),
      );
      final abstractFmts = <String, Map<String, String>>{};
      for (final abs in doc.findAllElements('abstractNum', namespace: '*')) {
        final absId = _docxWVal(abs, 'abstractNumId');
        if (absId == null) continue;
        final levels = <String, String>{};
        for (final lvl in abs.findElements('lvl', namespace: '*')) {
          final ilvl = _docxWVal(lvl, 'ilvl') ?? '0';
          final fmt = _childWVal(lvl, 'numFmt') ?? 'bullet';
          levels[ilvl] = fmt;
        }
        abstractFmts[absId] = levels;
      }
      for (final num in doc.findAllElements('num', namespace: '*')) {
        final numId = _docxWVal(num, 'numId');
        final absId = _childWVal(num, 'abstractNumId');
        if (numId == null || absId == null) continue;
        final levels = abstractFmts[absId];
        if (levels != null && levels.isNotEmpty) {
          result[numId] = levels.values.first;
        }
      }
    } catch (_) {}
    return result;
  }

  static String? _childWVal(XmlElement parent, String local) {
    final el = parent.findElements(local, namespace: '*').firstOrNull;
    return el == null ? null : _docxWVal(el, 'val');
  }

  /// Returns true for numbered lists, false for bullets, null when the
  /// paragraph is not a list item. Level-0 format decides the list type.
  static bool? _docxListOrdered(XmlElement p, Map<String, String> formats) {
    final numPr = p
        .findElements('pPr', namespace: '*')
        .firstOrNull
        ?.findElements('numPr', namespace: '*')
        .firstOrNull;
    if (numPr == null) return null;
    final numId = _childWVal(numPr, 'numId') ?? '0';
    if (numId == '0') return null;
    final fmt = formats[numId];
    return fmt != 'bullet';
  }

  static String _docxInline(
    XmlElement scope,
    Map<String, String> rels,
    Map<String, String> images,
  ) {
    final buf = StringBuffer();
    void walk(XmlElement el, StringBuffer sink) {
      for (final ch in el.childElements) {
        switch (ch.name.local) {
          case 'hyperlink':
            final rid = ch.getAttribute('r:id') ??
                ch.getAttribute(
                    '{http://schemas.openxmlformats.org/officeDocument/2006/relationships}id');
            final href = rid != null ? rels[rid] : null;
            final inner = StringBuffer();
            walk(ch, inner);
            if (href != null && href.isNotEmpty) {
              sink.write('<a href="${_e(href)}" style="color:#38BDF8">');
              sink.write(inner.toString());
              sink.write('</a>');
            } else {
              sink.write(inner.toString());
            }
            break;
          case 'r':
            sink.write(_docxRun(ch, rels, images));
            break;
          case 'smartTag':
          case 'ins':
          case 'sdt':
            walk(ch, sink);
            break;
          default:
            break;
        }
      }
    }

    walk(scope, buf);
    return buf.toString();
  }

  static String _docxRun(
    XmlElement r,
    Map<String, String> rels,
    Map<String, String> images,
  ) {
    final rPr = r.findElements('rPr', namespace: '*').firstOrNull;
    bool flag(String name) {
      final el = rPr?.findElements(name, namespace: '*').firstOrNull;
      if (el == null) return false;
      final v = el.getAttribute('w:val') ??
          el.getAttribute(
              '{http://schemas.openxmlformats.org/wordprocessingml/2006/main}val');
      return v == null || (v != 'false' && v != '0' && v != 'off');
    }

    final bold = flag('b');
    final italic = flag('i');
    final buf = StringBuffer();
    for (final ch in r.childElements) {
      switch (ch.name.local) {
        case 't':
          buf.write(_e(ch.innerText));
          break;
        case 'tab':
          buf.write(' ');
          break;
        case 'br':
        case 'cr':
          buf.write('<br>');
          break;
        case 'drawing':
        case 'pict':
          for (final blip in ch.findAllElements('blip', namespace: '*')) {
            final rid = blip.getAttribute('r:embed') ??
                blip.getAttribute(
                    '{http://schemas.openxmlformats.org/officeDocument/2006/relationships}embed');
            final target = rid != null ? rels[rid] : null;
            if (target == null) continue;
            final key = target
                .replaceFirst(RegExp(r'^\.\./'), '')
                .toLowerCase();
            final uri = images[key] ??
                images[key.split('/').last] ??
                images['media/${key.split('/').last}'];
            if (uri != null) buf.write('<img src="$uri" style="max-width:100%">');
          }
          break;
        default:
          break;
      }
    }
    var out = buf.toString();
    if (out.isEmpty) return '';
    if (italic) out = '<em>$out</em>';
    if (bold) out = '<strong>$out</strong>';
    return out;
  }

  static String _docxTable(
    XmlElement tbl,
    Map<String, String> rels,
    Map<String, String> images,
  ) {
    final buf = StringBuffer('<table>\n');
    for (final tr in tbl.childElements.where((c) => c.name.local == 'tr')) {
      buf.write('<tr>');
      for (final tc in tr.childElements.where((c) => c.name.local == 'tc')) {
        final span = tc
                .findElements('tcPr', namespace: '*')
                .firstOrNull
                ?.findElements('gridSpan', namespace: '*')
                .firstOrNull
                ?.getAttribute('w:val') ??
            tc
                .findElements('tcPr', namespace: '*')
                .firstOrNull
                ?.getAttribute(
                    '{http://schemas.openxmlformats.org/wordprocessingml/2006/main}val');
        final cs = int.tryParse(span ?? '') ?? 1;
        buf.write(cs > 1 ? '<td colspan="$cs">' : '<td>');
        for (final p in tc.childElements.where((c) => c.name.local == 'p')) {
          buf.write(_docxPara(p, rels, images));
        }
        buf.write('</td>');
      }
      buf.write('</tr>\n');
    }
    buf.write('</table>\n');
    return buf.toString();
  }

  // ── ODT (Dart parser) ─────────────────────────────────────────

  static Future<String> _odt(List<int> bytes) async {
    final arc = ZipDecoder().decodeBytes(bytes);
    final images = <String, Uint8List>{};
    for (final f in arc) {
      if (f.name.startsWith('Pictures/')) {
        images[f.name] = Uint8List.fromList(f.content);
      }
    }
    final cf = arc.files.where((f) => f.name == 'content.xml').firstOrNull;
    if (cf == null) return '<p>[Could not parse ODT]</p>';
    final xml = XmlDocument.parse(utf8.decode(cf.content as List<int>));
    final body = _fs(xml.rootElement, 'body').firstOrNull;
    if (body == null) return '<p>[No body found]</p>';
    final buf = StringBuffer();
    _odtWalk(body, buf, images);
    return buf.toString();
  }

  static void _odtWalk(XmlElement node, StringBuffer buf, Map<String, Uint8List> images) {
    for (final ch in node.childElements) {
      switch (ch.name.local) {
        case 'p': buf.write(_odtP(ch, images)); break;
        case 'h': buf.write(_odtH(ch, images)); break;
        case 'table': buf.write(_odtTbl(ch, images)); break;
        case 'list': _odtWalk(ch, buf, images); break;
        case 'list-item':
          buf.write('<li>');
          _odtWalk(ch, buf, images);
          buf.write('</li>\n');
          break;
        default: _odtWalk(ch, buf, images);
      }
    }
  }

  static String _odtP(XmlElement p, Map<String, Uint8List> images) {
    final st = <String>[];
    final sn = p.getAttribute('text:style-name') ?? '';
    if (sn.contains('Right')) st.add('text-align:right');
    else if (sn.contains('Center')) st.add('text-align:center');
    else if (sn.contains('Justify')) st.add('text-align:justify');

    final content = StringBuffer();
    for (final ch in p.childElements) { content.write(_odtInline(ch, images)); }
    final html = content.toString();
    if (html.trim().isEmpty) return '<p style="min-height:1em"><br></p>\n';
    final sa = st.isNotEmpty ? ' style="${st.join(';')}"' : '';
    return '<p$sa>$html</p>\n';
  }

  static String _odtH(XmlElement h, Map<String, Uint8List> images) {
    final lvl = (int.tryParse(h.getAttribute('text:outline-level') ?? '') ?? 1).clamp(1, 6);
    final content = StringBuffer();
    for (final ch in h.childElements) { content.write(_odtInline(ch, images)); }
    return '<h$lvl>${content}</h$lvl>\n';
  }

  static String _odtInline(XmlElement node, Map<String, Uint8List> images) {
    switch (node.name.local) {
      case 'span': return _odtSpan(node, images);
      case 'a':
        final href = node.getAttribute('xlink:href') ?? node.getAttribute('{http://www.w3.org/1999/xlink}href') ?? '#';
        final buf = StringBuffer();
        for (final ch in node.childElements) { buf.write(_odtInline(ch, images)); }
        return '<a href="${_e(href)}" style="color:#38BDF8" target="_blank">${buf}</a>';
      case 'tab': return '&nbsp;&nbsp;&nbsp;&nbsp;';
      case 'line-break': return '<br>';
      case 's': return ' ' * (int.tryParse(node.getAttribute('text:c') ?? '') ?? 1);
      case 'image': return _odtImg(node, images);
      case 'bookmark': case 'reference-mark': return '';
      default:
        final t = node.innerText;
        return t.isNotEmpty ? _e(t) : '';
    }
  }

  static String _odtSpan(XmlElement span, Map<String, Uint8List> images) {
    final sn = span.getAttribute('text:style-name') ?? '';
    final buf = StringBuffer();
    for (final ch in span.childElements) { buf.write(_odtInline(ch, images)); }
    if (buf.isEmpty) { final t = span.innerText; if (t.isEmpty) return ''; buf.write(_e(t)); }

    final st = <String>[];
    final snl = sn.toLowerCase();
    if (snl.contains('bold') || sn.startsWith('T')) st.add('font-weight:700');
    if (snl.contains('italic')) st.add('font-style:italic');
    if (snl.contains('underline')) st.add('text-decoration:underline');
    if (snl.contains('strike')) st.add('text-decoration:line-through');
    if (snl.contains('superscript') || sn == 'T3') st.add('vertical-align:super;font-size:0.8em');
    if (snl.contains('subscript') || sn == 'T4') st.add('vertical-align:sub;font-size:0.8em');
    if (st.isEmpty) return buf.toString();
    return '<span style="${st.join(';')}">${buf}</span>';
  }

  static String _odtImg(XmlElement img, Map<String, Uint8List> images) {
    final href = img.getAttribute('xlink:href') ?? img.getAttribute('{http://www.w3.org/1999/xlink}href') ?? '';
    if (href.isEmpty) return '';
    final data = images[href];
    if (data == null) return '';
    final mime = _imgMime(href);
    return '<img src="data:$mime;base64,${base64Encode(data)}" style="max-width:100%;height:auto;display:block;margin:8px 0">';
  }

  static String _odtTbl(XmlElement tbl, Map<String, Uint8List> images) {
    final buf = StringBuffer();
    buf.write('<table style="width:100%;border-collapse:collapse;margin:12px 0">\n');
    for (final row in _fs(tbl, 'table-row')) {
      buf.write('<tr>\n');
      for (final cell in _fs(row, 'table-cell')) {
        final cs = int.tryParse(cell.getAttribute('number-columns-spanned') ?? '') ?? 1;
        buf.write('<td style="border:1px solid #475569;padding:6px 8px;vertical-align:top"');
        if (cs > 1) buf.write(' colspan="$cs"');
        buf.write('>\n');
        for (final ch in cell.childElements) {
          if (ch.name.local == 'p') buf.write(_odtP(ch, images));
        }
        buf.write('</td>\n');
      }
      buf.write('</tr>\n');
    }
    buf.write('</table>\n');
    return buf.toString();
  }

  // ── RTF (Dart parser) ─────────────────────────────────────────

  static String _rtf(String rtf) {
    final paras = rtf.split(RegExp(r'\\par[d\s]'));
    final buf = StringBuffer();
    bool bold = false, italic = false, underline = false;
    int fs = 24;

    for (final para in paras) {
      final spans = StringBuffer();
      final tokens = RegExp(r'\\[a-z]+\d*\s?|\\["\x27\\\\{}]|[^\\{}]+|\{|\}').allMatches(para);
      bool hasContent = false;

      for (final m in tokens) {
        final tok = m.group(0)!;
        if (tok == '{' || tok == '}') continue;
        if (tok == '\\b ' || tok == '\\b1') { bold = true; continue; }
        if (tok == '\\b0') { bold = false; continue; }
        if (tok == '\\i ' || tok == '\\i1') { italic = true; continue; }
        if (tok == '\\i0') { italic = false; continue; }
        if (tok.startsWith('\\ul') && !tok.startsWith('\\ulnone')) { underline = true; continue; }
        if (tok == '\\ulnone') { underline = false; continue; }
        if (tok.startsWith('\\fs')) { fs = int.tryParse(tok.substring(3).trim()) ?? fs; continue; }
        if (tok.startsWith('\\')) continue;

        final text = _e(tok);
        if (text.isEmpty) continue;
        hasContent = true;
        final st = <String>[];
        if (bold) st.add('font-weight:700');
        if (italic) st.add('font-style:italic');
        if (underline) st.add('text-decoration:underline');
        if (fs != 24) st.add('font-size:${(fs / 2).round()}pt');
        if (st.isNotEmpty) spans.write('<span style="${st.join(';')}">$text</span>');
        else spans.write(text);
      }

      if (hasContent && spans.isNotEmpty) buf.write('<p>$spans</p>\n');
    }
    return buf.toString();
  }

  // ── DOC / Pages (OLE2 + Word-HTML fallback) ───────────────────

  static Future<String> _doc(List<int> bytes) async {
    final text = utf8.decode(bytes, allowMalformed: true);
    final trimmed = text.trimLeft().toLowerCase();
    // Handle Word-HTML .doc documents (including Makaw AI .doc exports)
    if (trimmed.startsWith('<!doctype') ||
        trimmed.startsWith('<html') ||
        (trimmed.contains('<html') && trimmed.contains('<body'))) {
      final bodyMatch = RegExp(r'<body[^>]*>([\s\S]*?)</body>', caseSensitive: false).firstMatch(text);
      if (bodyMatch != null) {
        return _wrap(bodyMatch.group(1)!);
      }
      return text;
    }

    final paragraphs = <String>[];
    // OLE2 Compound Document (binary Word 97-2003 .doc / .wps) stores modern Unicode text as UTF-16LE runs.
    final isOle2 = bytes.length >= 8 &&
        bytes[0] == 0xD0 &&
        bytes[1] == 0xCF &&
        bytes[2] == 0x11 &&
        bytes[3] == 0xE0;
    if (isOle2) {
      final cur = StringBuffer();
      for (var i = 0; i + 1 < bytes.length; i += 2) {
        final code = bytes[i] | (bytes[i + 1] << 8);
        final isAllowed = (code >= 0x20 && code <= 0x7E) ||
            (code >= 0xA0 && code <= 0x024F) ||
            code == 0x0D ||
            code == 0x0A ||
            code == 0x09 ||
            code == 0x0C;
        if (isAllowed) {
          cur.writeCharCode(
              (code == 0x0D || code == 0x0C) ? 0x0A : code);
        } else {
          if (cur.length >= 18) {
            final run = cur.toString().trim();
            if (!_isOleNoise(run) && !paragraphs.contains(run)) {
              paragraphs.add(run);
            }
          }
          cur.clear();
        }
      }
      if (cur.length >= 18) {
        final run = cur.toString().trim();
        if (!_isOleNoise(run) && !paragraphs.contains(run)) {
          paragraphs.add(run);
        }
      }
    }

    // Extract contiguous printable ASCII blocks (legacy ANSI Word / RTF chunks)
    for (final m in RegExp(r'[A-Za-z0-9][A-Za-z0-9 ,.;:!?@#\$%&*()\-_+=\[\]/\\"\x27\n\r]{24,}').allMatches(text)) {
      final run = m.group(0)!.replaceAll('\r', '\n').replaceAll(RegExp(r'\n{3,}'), '\n\n').trim();
      if (!_isOleNoise(run) && !paragraphs.any((p) => p.contains(run))) {
        paragraphs.add(run);
      }
      if (paragraphs.length >= 250) break;
    }

    if (paragraphs.isNotEmpty) {
      final buf = StringBuffer();
      for (final p in paragraphs) {
        for (final line in p.split('\n')) {
          final l = line.trim();
          if (l.isNotEmpty) buf.writeln('<p>${_e(l)}</p>');
        }
      }
      return buf.toString();
    }
    return '<p style="color:#94A3B8;padding:20px">[DOC file — legacy binary format with no extractable text stream. Export as DOCX or PDF for full fidelity.]</p>';
  }

  static bool _isOleNoise(String s) {
    final lower = s.toLowerCase();
    return lower.contains('root entry') ||
        lower.contains('worddocument') ||
        lower.contains('1table') ||
        lower.contains('0table') ||
        lower.contains('summaryinformation') ||
        lower.contains('msworddoc') ||
        lower.startsWith('bjbj');
  }

  static Future<String> _pages(List<int> bytes) async {
    try {
      final arch = ZipDecoder().decodeBytes(bytes);
      final quickImg = arch.files
          .where((f) => f.isFile && RegExp(r'QuickLook/Thumbnail\.(jpe?g|png)$', caseSensitive: false).hasMatch(f.name))
          .firstOrNull;
      if (quickImg != null) {
        final b64 = base64Encode(quickImg.content as List<int>);
        return '<div style="text-align:center;padding:12px"><p style="color:#94A3B8;margin-bottom:10px">Apple Pages QuickLook Preview</p><img src="data:image/jpeg;base64,$b64" style="margin:0 auto;border-radius:8px;max-width:100%"/></div>';
      }
    } catch (_) {}
    return '<p style="color:#94A3B8;padding:20px">[Apple Pages file — export as DOCX or PDF for full rendering.]</p>';
  }

  static Future<String> _odtContentXml(String xmlStr) async {
    try {
      final doc = XmlDocument.parse(xmlStr);
      final buf = StringBuffer();
      for (final node in doc.findAllElements('p', namespace: '*')) {
        final t = node.innerText.trim();
        if (t.isNotEmpty) buf.write('<p>${_e(t)}</p>\n');
      }
      if (buf.isNotEmpty) return buf.toString();
    } catch (_) {}
    return '<pre>${_e(xmlStr)}</pre>';
  }

  static Future<String> _fb2(String xmlStr) async {
    try {
      final doc = XmlDocument.parse(xmlStr);
      final buf = StringBuffer();
      final binaries = <String, String>{};
      for (final b in doc.findAllElements('binary', namespace: '*')) {
        final id = b.getAttribute('id') ?? '';
        final ct = b.getAttribute('content-type') ?? 'image/jpeg';
        if (id.isNotEmpty) binaries[id] = 'data:$ct;base64,${b.innerText.replaceAll(RegExp(r'\s+'), '')}';
      }
      final title = doc.findAllElements('book-title', namespace: '*').firstOrNull?.innerText.trim();
      if (title != null && title.isNotEmpty) buf.write('<h1>${_e(title)}</h1>\n');
      for (final coverImg in doc.findAllElements('coverpage', namespace: '*').expand((c) => c.findAllElements('image', namespace: '*'))) {
        final href = (coverImg.getAttribute('l:href') ?? coverImg.getAttribute('href', namespace: '*') ?? '').replaceFirst('#', '');
        if (binaries.containsKey(href)) {
          buf.write('<img src="${binaries[href]}" alt="cover" style="max-height:360px;margin:12px auto"/>\n');
        }
      }
      for (final sec in doc.findAllElements('section', namespace: '*')) {
        for (final ch in sec.childElements) {
          if (ch.name.local == 'title') {
            buf.write('<h2>${_e(ch.innerText.trim())}</h2>\n');
          } else if (ch.name.local == 'p') {
            final t = ch.innerText.trim();
            if (t.isNotEmpty) buf.write('<p>${_e(t)}</p>\n');
          }
        }
      }
      if (buf.isNotEmpty) return buf.toString();
    } catch (_) {}
    return '<pre>${_e(xmlStr)}</pre>';
  }

  static Future<String> _enex(String xmlStr) async {
    try {
      final doc = XmlDocument.parse(xmlStr);
      final buf = StringBuffer();
      for (final note in doc.findAllElements('note', namespace: '*')) {
        final t = note.findElements('title', namespace: '*').firstOrNull?.innerText ?? 'Evernote Note';
        final created = note.findElements('created', namespace: '*').firstOrNull?.innerText ?? '';
        final content = note.findElements('content', namespace: '*').firstOrNull?.innerText ?? '';
        buf.write('<h2>${_e(t)}</h2>');
        if (created.isNotEmpty) buf.write('<p style="color:#94A3B8;font-size:12px">$created</p>');
        final inner = RegExp(r'<en-note[^>]*>([\s\S]*?)</en-note>', caseSensitive: false).firstMatch(content)?.group(1) ?? _e(content);
        buf.write('<div style="margin-bottom:24px">$inner</div><hr style="border-color:#334155"/>');
      }
      if (buf.isNotEmpty) return buf.toString();
    } catch (_) {}
    return '<pre>${_e(xmlStr)}</pre>';
  }

  static Future<String> _abw(List<int> bytes, {required bool isZipped}) async {
    try {
      final raw = isZipped
          ? utf8.decode(GZipDecoder().decodeBytes(bytes), allowMalformed: true)
          : utf8.decode(bytes, allowMalformed: true);
      final doc = XmlDocument.parse(raw);
      final buf = StringBuffer();
      for (final pEl in doc.findAllElements('p', namespace: '*')) {
        final t = pEl.innerText.trim();
        if (t.isNotEmpty) buf.write('<p>${_e(t)}</p>\n');
      }
      if (buf.isNotEmpty) return buf.toString();
    } catch (_) {}
    return '<pre>${_e(utf8.decode(bytes, allowMalformed: true))}</pre>';
  }

  static Future<String> _genericZipXmlText(List<int> bytes, {required String label}) async {
    try {
      final arch = ZipDecoder().decodeBytes(bytes);
      final buf = StringBuffer('<h2>${_e(label)}</h2>');
      for (final f in arch.files.where((f) => f.isFile && f.name.toLowerCase().endsWith('.xml')).take(30)) {
        try {
          final raw = utf8.decode(f.content as List<int>, allowMalformed: true);
          final doc = XmlDocument.parse(raw);
          for (final t in doc.descendants.whereType<XmlText>()) {
            final clean = t.value.trim();
            if (clean.length > 2) buf.write('<p>${_e(clean)}</p>\n');
          }
        } catch (_) {}
      }
      if (buf.length > label.length + 10) return buf.toString();
    } catch (_) {}
    return _doc(bytes);
  }

  // ── HTML wrapper ────────────────────────────────────────────────

  static String _wrap(String body) => '''<!DOCTYPE html>
<html>
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=5,user-scalable=yes,viewport-fit=cover">
<style>
*{box-sizing:border-box;margin:0;padding:0}
html,body{width:100%;height:100%}
body{background:#0F172A;color:#E2E8F0;font-family:-apple-system,BlinkMacSystemFont,'Segoe UI',Roboto,'Noto Sans',sans-serif;font-size:16px;line-height:1.65;padding:16px;word-wrap:break-word;overflow-wrap:break-word;-webkit-text-size-adjust:none}
@media(orientation:landscape){body{padding:8px 20px}}
h1{font-size:1.8em;font-weight:700;margin:0.6em 0 0.3em;color:#F8FAFC}
h2{font-size:1.5em;font-weight:700;margin:0.5em 0 0.3em;color:#F8FAFC}
h3{font-size:1.25em;font-weight:600;margin:0.5em 0 0.3em;color:#F1F5F9}
h4{font-size:1.1em;font-weight:600;margin:0.5em 0 0.3em;color:#F1F5F9}
h5{font-size:1em;font-weight:600;margin:0.5em 0 0.3em;color:#E2E8F0}
h6{font-size:0.9em;font-weight:600;margin:0.5em 0 0.3em;color:#CBD5E1}
p{margin:0.5em 0}
table{display:block;max-width:100%;overflow-x:auto;-webkit-overflow-scrolling:touch;border-collapse:collapse;margin:12px 0;font-size:14px}
th,td{border:1px solid #475569;padding:6px 8px;vertical-align:top}
th{background:#1E293B;font-weight:600;color:#F1F5F9}
tr:nth-child(even) td{background:rgba(255,255,255,0.02)}
img,svg{max-width:100%;height:auto;display:block;margin:8px 0;border-radius:4px}
a{color:#38BDF8;text-decoration:underline}
pre{white-space:pre-wrap;font-family:'Fira Code',Consolas,monospace;font-size:14px;background:#1E293B;padding:12px;border-radius:6px;overflow-x:auto}
ul,ol{margin:0.5em 0;padding-left:1.5em}
li{margin:0.25em 0}
blockquote{border-left:3px solid #38BDF8;margin:0.5em 0;padding:0.5em 1em;background:rgba(56,189,248,0.05)}
code{font-family:'Fira Code',Consolas,monospace;background:#1E293B;padding:2px 6px;border-radius:3px;font-size:0.9em}
</style>
</head>
<body>
$body
</body>
</html>''';
}
