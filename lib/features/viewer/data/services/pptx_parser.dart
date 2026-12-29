import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

import '../../../../core/utils/natural_sort.dart';

/// One parsed slide: title/body text in presentation order, speaker notes,
/// the first embedded raster image (capped) when the slide has one, plus
/// the full_fidelity positional element model ([elements]) used by the
/// slide viewer to reproduce layout, formatting, tables, charts and
/// multiple images instead of a flattened text card.
class SlideModel {
  final int index;
  final String title;
  final List<String> lines;
  final String notes;
  final Uint8List? imageBytes;

  /// All embedded images on this slide, in document order.
  final List<Uint8List> images;

  /// Positioned content elements (fractions are relative to slide size).
  final List<SlideElement> elements;

  /// Slide size in English Metric Units (914400/in). Defaults 16:9.
  final int widthEmu;
  final int heightEmu;

  /// Solid slide background (ARGB) when the slide declares one.
  final int? backgroundColor;

  const SlideModel({
    required this.index,
    required this.title,
    this.lines = const [],
    this.notes = '',
    this.imageBytes,
    this.images = const [],
    this.elements = const [],
    this.widthEmu = 12192000,
    this.heightEmu = 6858000,
    this.backgroundColor,
  });
}

enum SlideElementKind { text, image, table, chart }

/// One styled text run inside a paragraph.
class SlideRun {
  final String text;
  final bool bold;
  final bool italic;
  final double? sizePt;
  final int? colorArgb;
  const SlideRun(this.text,
      {this.bold = false, this.italic = false, this.sizePt, this.colorArgb});
}

/// One rich paragraph: runs plus outline level and alignment.
class SlideParagraph {
  final List<SlideRun> runs;
  final int level;
  final String align;
  const SlideParagraph(this.runs, {this.level = 0, this.align = 'l'});

  String get plainText => runs.map((r) => r.text).join();
}

/// A positioned slide element. Coordinates are fractions (0..1) of the
/// slide size; missing transforms fall back to a stacked layout.
class SlideElement {
  final SlideElementKind kind;
  final double x;
  final double y;
  final double w;
  final double h;
  final String placeholderType;
  final List<SlideParagraph> paragraphs;
  final int imageIndex;
  final List<List<String>> tableRows;
  final String chartTitle;
  final List<double> chartValues;
  final List<String> chartLabels;

  /// Transient relationship id used while parsing (before resolution to
  /// [imageIndex]); null on resolved elements.
  final String? embedId;

  const SlideElement({
    required this.kind,
    required this.x,
    required this.y,
    required this.w,
    required this.h,
    this.placeholderType = '',
    this.paragraphs = const [],
    this.imageIndex = -1,
    this.tableRows = const [],
    this.chartTitle = '',
    this.chartValues = const [],
    this.chartLabels = const [],
    this.embedId,
  });

  String get plainText =>
      paragraphs.map((p) => p.plainText).join('\n').trim();
}

/// Pure-Dart PPTX/PPTM/PPSX/POTX reader.
///
/// Slide order comes from `ppt/presentation.xml` (`sldIdLst` + rels), not
/// from file names, so reordered decks display as authored. Speaker notes
/// and images are resolved through each slide's `.rels` part, whose targets
/// routinely use different numbers than the slide itself.
class PptxParser {
  PptxParser._();

  static const int maxImageBytes = 3 * 1024 * 1024;
  static final RegExp _slideFileRe =
      RegExp(r'^ppt/slides/slide\d+\.xml$', caseSensitive: false);
  static final RegExp _slideNumRe =
      RegExp(r'slide(\d+)\.xml', caseSensitive: false);

  static List<SlideModel> parse(Archive archive) {
    final byName = <String, ArchiveFile>{
      for (final f in archive.files)
        if (f.isFile) f.name.toLowerCase(): f,
    };

    final ordered = _orderedSlideFiles(archive, byName);
    final slideSize = _slideSize(byName);
    final drafts =
        <({String title, List<String> lines, String notes, List<({String part, Uint8List bytes})> images, List<SlideElement> elements, int widthEmu, int heightEmu, int? backgroundColor})>[];
    for (var i = 0; i < ordered.length; i++) {
      final file = ordered[i];
      final slideNum = _slideNumRe.firstMatch(file.name)?.group(1) ?? '${i + 1}';
      final rels = _parseRels(
        byName['ppt/slides/_rels/slide$slideNum.xml.rels'],
      );
      final raw = utf8.decode(file.content as List<int>, allowMalformed: true);
      final parsed = _parseSlideXml(raw, rels, byName, slideSize);

      var notes = '';
      final notesTarget = _targetEndingWith(rels, 'notesSlides/');
      if (notesTarget != null) {
        final notesFile = byName[_normalizePart('ppt/slides/', notesTarget)];
        if (notesFile != null) {
          notes = _extractNotes(
            utf8.decode(notesFile.content as List<int>, allowMalformed: true),
          );
        }
      }

      final images = <({String part, Uint8List bytes})>[];
      for (final embedId in parsed.imageEmbeds) {
        final target = rels[embedId];
        if (target == null) continue;
        final partName = _normalizePart('ppt/slides/', target);
        final part = byName[partName];
        if (part == null) continue;
        final bytes = part.content as List<int>;
        if (bytes.length > maxImageBytes) continue;
        if (images.any((im) => im.part == partName)) continue;
        images.add((part: partName, bytes: Uint8List.fromList(bytes)));
      }

      // Resolve positioned picture elements to indexes into the
      // de-duplicated image list built above (document order).
      final resolvedElements = <SlideElement>[];
      for (final el in parsed.elements) {
        if (el.kind == SlideElementKind.image) {
          final embedId = el.embedId;
          final target = embedId == null ? null : rels[embedId];
          if (target == null) continue;
          final partName = _normalizePart('ppt/slides/', target);
          final idx = images.indexWhere((im) => im.part == partName);
          if (idx < 0) continue;
          resolvedElements.add(SlideElement(
            kind: el.kind,
            x: el.x,
            y: el.y,
            w: el.w,
            h: el.h,
            placeholderType: el.placeholderType,
            imageIndex: idx,
          ));
        } else {
          resolvedElements.add(el);
        }
      }

      drafts.add((
        title: parsed.title,
        lines: parsed.lines,
        notes: notes,
        images: images,
        elements: resolvedElements,
        widthEmu: slideSize.$1,
        heightEmu: slideSize.$2,
        backgroundColor: parsed.backgroundColor,
      ));
    }
    return _finishSlides(drafts);
  }

  /// Deck-level cleanup: running headers/footers repeat verbatim on most
  /// slides, and a stock logo image repeats with them. Neither is slide
  /// content — dropping them keeps titles meaningful on real decks where
  /// shapes carry no title placeholders (verified against a 19-slide deck
  /// whose every title otherwise became the running header).
  static List<SlideModel> _finishSlides(
    List<({String title, List<String> lines, String notes, List<({String part, Uint8List bytes})> images, List<SlideElement> elements, int widthEmu, int heightEmu, int? backgroundColor})> drafts,
  ) {
    final n = drafts.length;
    final chrome = <String>{};
    final imageCounts = <String, int>{};
    if (n >= 3) {
      final lineSlides = <String, int>{};
      for (final d in drafts) {
        for (final line in d.lines.toSet()) {
          lineSlides[line] = (lineSlides[line] ?? 0) + 1;
        }
        if (d.title.isNotEmpty) {
          lineSlides[d.title] = (lineSlides[d.title] ?? 0) + 1;
        }
        for (final part in d.images.map((im) => im.part).toSet()) {
          imageCounts[part] = (imageCounts[part] ?? 0) + 1;
        }
      }
      lineSlides.forEach((line, count) {
        if (count > n * 0.4) chrome.add(line);
      });
    }

    final result = <SlideModel>[];
    for (var i = 0; i < drafts.length; i++) {
      final d = drafts[i];
      var lines = _mergeNumberTokens(d.lines)
          .where((l) => !chrome.contains(l))
          .toList();
      // Trailing lone slide-number line (e.g. "3" on slide 3) is furniture.
      if (lines.isNotEmpty &&
          RegExp(r'^\d{1,3}$').hasMatch(lines.last) &&
          lines.last == '${i + 1}') {
        lines = lines.sublist(0, lines.length - 1);
      }
      var title = d.title;
      if (title.isEmpty) {
        final idx = lines.indexWhere((l) => !chrome.contains(l));
        if (idx >= 0) {
          title = lines.removeAt(idx);
        }
      }
      // First embedded image that is not deck-wide furniture (stock logo);
      // screenshot slides fall through to their real screenshot image.
      Uint8List? image;
      for (final cand in d.images) {
        final repeated = n >= 3 && (imageCounts[cand.part] ?? 0) > n * 0.4;
        if (!repeated) {
          image = cand.bytes;
          break;
        }
      }
      // Drop positioned text elements that are pure deck chrome
      // (running header/footer repeated verbatim on most slides).
      final elements = d.elements.where((el) {
        if (el.kind != SlideElementKind.text) return true;
        final text = el.plainText.trim();
        return text.isEmpty || !chrome.contains(text);
      }).toList();
      result.add(SlideModel(
        index: i + 1,
        title: title.isNotEmpty ? title : 'Slide ${i + 1}',
        lines: lines,
        notes: d.notes,
        imageBytes: image,
        images: [for (final im in d.images) im.bytes],
        elements: elements,
        widthEmu: d.widthEmu,
        heightEmu: d.heightEmu,
        backgroundColor: d.backgroundColor,
      ));
    }
    return result;
  }

  /// Numbered-shape decks put "1", "2", ... in their own shapes/lines:
  /// fold a leading lone number into the following line ("1 The challenge").
  static List<String> _mergeNumberTokens(List<String> lines) {
    final out = <String>[];
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      if (RegExp(r'^\d{1,2}$').hasMatch(line) && i + 1 < lines.length) {
        out.add('$line ${lines[i + 1]}');
        i++;
      } else {
        out.add(line);
      }
    }
    return out;
  }

  static List<ArchiveFile> _orderedSlideFiles(
    Archive archive,
    Map<String, ArchiveFile> byName,
  ) {
    final pres = byName['ppt/presentation.xml'];
    final presRels = _parseRels(byName['ppt/_rels/presentation.xml.rels']);
    if (pres != null && presRels.isNotEmpty) {
      try {
        final doc = XmlDocument.parse(
          utf8.decode(pres.content as List<int>, allowMalformed: true),
        );
        final ordered = <ArchiveFile>[];
        final seen = <String>{};
        for (final sldId in doc.findAllElements('sldId', namespace: '*')) {
          final rid = sldId.getAttribute('r:id') ??
              sldId.getAttribute('{http://schemas.openxmlformats.org/officeDocument/2006/relationships}id');
          if (rid == null) continue;
          final target = presRels[rid];
          if (target == null) continue;
          final partName = _normalizePart('ppt/', target);
          final file = byName[partName];
          if (file != null && seen.add(partName)) ordered.add(file);
        }
        if (ordered.isNotEmpty) return ordered;
      } catch (_) {
        // Fall through to filename order.
      }
    }
    return archive.files
        .where((f) => f.isFile && _slideFileRe.hasMatch(f.name))
        .toList()
      ..sort((a, b) => naturalCompare(a.name, b.name));
  }

  static String _normalizePart(String baseDir, String target) {
    var t = target.replaceAll('\\', '/');
    while (t.startsWith('./')) {
      t = t.substring(2);
    }
    if (t.startsWith('/')) return t.substring(1).toLowerCase();
    // Slide parts live under ppt/slides/; rel targets are relative to that
    // folder (e.g. "../media/image1.png", "notesSlides/notesSlide1.xml").
    final parts = baseDir.split('/').where((p) => p.isNotEmpty).toList();
    for (final seg in t.split('/')) {
      if (seg == '..') {
        if (parts.isNotEmpty) parts.removeLast();
      } else if (seg.isNotEmpty && seg != '.') {
        parts.add(seg);
      }
    }
    return parts.join('/').toLowerCase();
  }

  static Map<String, String> _parseRels(ArchiveFile? file) {
    if (file == null) return const {};
    try {
      final doc = XmlDocument.parse(
        utf8.decode(file.content as List<int>, allowMalformed: true),
      );
      final out = <String, String>{};
      for (final rel in doc.findAllElements('Relationship', namespace: '*')) {
        final id = rel.getAttribute('Id');
        final target = rel.getAttribute('Target');
        if (id != null && target != null) out[id] = target;
      }
      return out;
    } catch (_) {
      return const {};
    }
  }

  static String? _targetEndingWith(Map<String, String> rels, String suffix) {
    for (final target in rels.values) {
      if (target.replaceAll('\\', '/').contains(suffix)) return target;
    }
    return null;
  }

  static (int, int) _slideSize(Map<String, ArchiveFile> byName) {
    final pres = byName['ppt/presentation.xml'];
    if (pres != null) {
      try {
        final doc = XmlDocument.parse(
          utf8.decode(pres.content as List<int>, allowMalformed: true),
        );
        final sz = doc.findAllElements('sldSz', namespace: '*').firstOrNull;
        final cx = int.tryParse(sz?.getAttribute('cx') ?? '');
        final cy = int.tryParse(sz?.getAttribute('cy') ?? '');
        if (cx != null && cy != null && cx > 0 && cy > 0) return (cx, cy);
      } catch (_) {}
    }
    return (12192000, 6858000);
  }

  static ({double x, double y, double w, double h}) _fractionTransform(
    XmlElement scope,
    (int, int) size,
    int fallbackIndex,
  ) {
    double frac(String? v, double total) {
      final n = int.tryParse(v ?? '');
      if (n == null || total <= 0) return 0;
      return n / total;
    }

    final xfrm = scope.findAllElements('xfrm', namespace: '*').firstOrNull;
    if (xfrm == null) {
      return (x: 0.05, y: (0.08 + fallbackIndex * 0.14).clamp(0.0, 0.85), w: 0.9, h: 0.16);
    }
    final off = xfrm.findAllElements('off', namespace: '*').firstOrNull;
    final ext = xfrm.findAllElements('ext', namespace: '*').firstOrNull;
    var x = frac(off?.getAttribute('x'), size.$1.toDouble());
    var y = frac(off?.getAttribute('y'), size.$2.toDouble());
    var w = frac(ext?.getAttribute('cx'), size.$1.toDouble());
    var h = frac(ext?.getAttribute('cy'), size.$2.toDouble());
    if (w <= 0) w = 0.9;
    if (h <= 0) h = 0.16;
    x = x.clamp(0.0, 0.98);
    y = y.clamp(0.0, 0.98);
    w = w.clamp(0.02, 1.0 - x);
    h = h.clamp(0.02, 1.0 - y);
    return (x: x, y: y, w: w, h: h);
  }

  static List<SlideParagraph> _richParagraphs(XmlElement scope) {
    final out = <SlideParagraph>[];
    for (final p in scope.findAllElements('p', namespace: '*')) {
      final pPr = p.childElements.where((c) => c.name.local == 'pPr').firstOrNull;
      final lvl = int.tryParse(pPr?.getAttribute('lvl') ?? '') ?? 0;
      final align = pPr?.getAttribute('algn') ?? 'l';
      final runs = <SlideRun>[];
      for (final node in p.descendants) {
        if (node is! XmlElement) continue;
        if (node.name.local == 'br') {
          runs.add(const SlideRun(' '));
        } else if (node.name.local == 'r') {
          final t = node
                  .findAllElements('t', namespace: '*')
                  .firstOrNull
                  ?.innerText ??
              '';
          if (t.isEmpty) continue;
          final rPr =
              node.childElements.where((c) => c.name.local == 'rPr').firstOrNull;
          final bAttr = rPr?.getAttribute('b');
          final iAttr = rPr?.getAttribute('i');
          final szRaw = double.tryParse(rPr?.getAttribute('sz') ?? '');
          int? color;
          final fill = rPr
              ?.findAllElements('solidFill', namespace: '*')
              .firstOrNull;
          final srgb = fill
              ?.findAllElements('srgbClr', namespace: '*')
              .firstOrNull
              ?.getAttribute('val');
          if (srgb != null) {
            final v = int.tryParse(srgb, radix: 16);
            if (v != null) color = 0xFF000000 | v;
          }
          runs.add(SlideRun(
            t,
            bold: bAttr == '1' || bAttr == 'true',
            italic: iAttr == '1' || iAttr == 'true',
            sizePt: szRaw == null ? null : szRaw / 100,
            colorArgb: color,
          ));
        }
      }
      if (runs.isNotEmpty) {
        out.add(SlideParagraph(runs, level: lvl, align: align));
      }
    }
    return out;
  }

  static ({String title, String chartTitle, List<double> chartValues, List<String> chartLabels})
      _parseChartPart(List<int> bytes) {
    try {
      final doc = XmlDocument.parse(utf8.decode(bytes, allowMalformed: true));
      final titleEl = doc.findAllElements('title', namespace: '*').firstOrNull;
      final chartTitle = titleEl == null
          ? ''
          : titleEl
              .findAllElements('t', namespace: '*')
              .map((e) => e.innerText)
              .join(' ')
              .trim();
      final ser = doc.findAllElements('ser', namespace: '*').firstOrNull;
      final values = <double>[];
      final labels = <String>[];
      if (ser != null) {
        final numCache =
            ser.findAllElements('numCache', namespace: '*').firstOrNull;
        if (numCache != null) {
          for (final v in numCache.findAllElements('v', namespace: '*')) {
            final d = double.tryParse(v.innerText.trim());
            if (d != null) values.add(d);
          }
        }
        final strCache =
            ser.findAllElements('strCache', namespace: '*').firstOrNull;
        if (strCache != null) {
          for (final v in strCache.findAllElements('v', namespace: '*')) {
            labels.add(v.innerText.trim());
          }
        }
      }
      return (
        title: chartTitle,
        chartTitle: chartTitle,
        chartValues: values.take(12).toList(),
        chartLabels: labels.take(12).toList(),
      );
    } catch (_) {
      return (title: '', chartTitle: '', chartValues: const [], chartLabels: const []);
    }
  }

  static ({String title, List<String> lines, List<String> imageEmbeds, List<SlideElement> elements, int? backgroundColor})
      _parseSlideXml(
    String xmlStr,
    Map<String, String> rels,
    Map<String, ArchiveFile> byName,
    (int, int) slideSize,
  ) {
    var title = '';
    final lines = <String>[];
    final imageEmbeds = <String>[];
    final elements = <SlideElement>[];
    int? backgroundColor;
    try {
      final doc = XmlDocument.parse(xmlStr);
      final sld = doc.findAllElements('sld', namespace: '*').firstOrNull;
      final tree = sld?.findAllElements('spTree', namespace: '*').firstOrNull;
      if (tree == null) {
        // Degenerate slide: fall back to any paragraph text (title picked
        // at deck level so running headers do not win by position).
        lines.addAll(_paragraphsOf(doc));
        return (
          title: title,
          lines: lines,
          imageEmbeds: imageEmbeds,
          elements: elements,
          backgroundColor: backgroundColor,
        );
      }

      // Slide background: cSld/bg/bgPr/solidFill/srgbClr.
      final bgFill = sld
          ?.findAllElements('bg', namespace: '*')
          .firstOrNull
          ?.findAllElements('srgbClr', namespace: '*')
          .firstOrNull
          ?.getAttribute('val');
      if (bgFill != null) {
        final v = int.tryParse(bgFill, radix: 16);
        if (v != null) backgroundColor = 0xFF000000 | v;
      }

      for (final child in tree.childElements) {
        switch (child.name.local) {
          case 'sp':
            final phType = _placeholderType(child);
            final paras = _paragraphsOf(child);
            if (paras.isEmpty) continue;
            if (phType != 'hdr' &&
                phType != 'ftr' &&
                phType != 'dt' &&
                phType != 'slidenum') {
              final t = _fractionTransform(child, slideSize, elements.length);
              elements.add(SlideElement(
                kind: SlideElementKind.text,
                x: t.x,
                y: t.y,
                w: t.w,
                h: t.h,
                placeholderType: phType ?? '',
                paragraphs: _richParagraphs(child),
              ));
            }
            if ((phType == 'title' || phType == 'ctrTitle') && title.isEmpty) {
              title = paras.join('\n');
            } else if (phType == 'body' ||
                phType == 'obj' ||
                phType == 'chart' ||
                phType == null) {
              lines.addAll(paras);
            } else if (phType == 'subTitle' && title.isEmpty) {
              title = paras.join('\n');
            } else if (phType != 'hdr' &&
                phType != 'ftr' &&
                phType != 'dt' &&
                phType != 'slidenum') {
              lines.addAll(paras);
            }
            break;
          case 'graphicFrame':
            // Tables (a:tbl) and diagrams: one line per table row, plus a
            // positioned table element. Charts (c:chart) resolve through
            // the slide rels to their chart part for cached series data.
            final tbls = child.findAllElements('tbl', namespace: '*').toList();
            if (tbls.isNotEmpty) {
              final rows = <List<String>>[];
              for (final tbl in tbls) {
                for (final tr in tbl.findAllElements('tr', namespace: '*')) {
                  final cells = tr
                      .childElements
                      .where((c) => c.name.local == 'tc')
                      .map((tc) => _paragraphsOf(tc).join(' '))
                      .toList();
                  final row = cells.join(' | ').trim();
                  if (row.isNotEmpty) lines.add(row);
                  if (cells.any((c) => c.trim().isNotEmpty)) rows.add(cells);
                }
              }
              if (rows.isNotEmpty) {
                final t = _fractionTransform(child, slideSize, elements.length);
                elements.add(SlideElement(
                  kind: SlideElementKind.table,
                  x: t.x,
                  y: t.y,
                  w: t.w,
                  h: t.h,
                  tableRows: rows,
                ));
              }
            } else {
              final chartEl =
                  child.findAllElements('chart', namespace: '*').firstOrNull;
              final chartRid = chartEl?.getAttribute('r:id') ??
                  chartEl?.getAttribute(
                      '{http://schemas.openxmlformats.org/officeDocument/2006/relationships}id');
              final chartTarget = chartRid == null ? null : rels[chartRid];
              if (chartTarget != null) {
                final partName = _normalizePart('ppt/slides/', chartTarget);
                final part = byName[partName];
                if (part != null) {
                  final parsedChart =
                      _parseChartPart(part.content as List<int>);
                  final t =
                      _fractionTransform(child, slideSize, elements.length);
                  elements.add(SlideElement(
                    kind: SlideElementKind.chart,
                    x: t.x,
                    y: t.y,
                    w: t.w,
                    h: t.h,
                    chartTitle: parsedChart.chartTitle,
                    chartValues: parsedChart.chartValues,
                    chartLabels: parsedChart.chartLabels,
                  ));
                }
              }
            }
            break;
          case 'pic':
            final embed = _blipEmbed(child);
            if (embed != null) {
              imageEmbeds.add(embed);
              final t = _fractionTransform(child, slideSize, elements.length);
              elements.add(SlideElement(
                kind: SlideElementKind.image,
                x: t.x,
                y: t.y,
                w: t.w,
                h: t.h,
                embedId: embed,
              ));
            }
            break;
          default:
            // Group shapes (p:grpSp) etc.: harvest nested shapes' text and
            // pictures as positioned elements.
            final paras = _paragraphsOf(child);
            if (paras.isNotEmpty) lines.addAll(paras);
            for (final nestedSp
                in child.findAllElements('sp', namespace: '*')) {
              final nestedParas = _richParagraphs(nestedSp);
              if (nestedParas.isEmpty) continue;
              final t =
                  _fractionTransform(nestedSp, slideSize, elements.length);
              elements.add(SlideElement(
                kind: SlideElementKind.text,
                x: t.x,
                y: t.y,
                w: t.w,
                h: t.h,
                placeholderType: _placeholderType(nestedSp) ?? '',
                paragraphs: nestedParas,
              ));
            }
            for (final nestedPic
                in child.findAllElements('pic', namespace: '*')) {
              final embed = _blipEmbed(nestedPic);
              if (embed == null) continue;
              if (!imageEmbeds.contains(embed)) imageEmbeds.add(embed);
              final t =
                  _fractionTransform(nestedPic, slideSize, elements.length);
              elements.add(SlideElement(
                kind: SlideElementKind.image,
                x: t.x,
                y: t.y,
                w: t.w,
                h: t.h,
                embedId: embed,
              ));
            }
            break;
        }
      }
      // Pictures nested inside shapes (p:sp/p:picBlipFill) also count.
      for (final blip in doc.findAllElements('blip', namespace: '*')) {
        final embed = blip.getAttribute('r:embed') ??
            blip.getAttribute(
                '{http://schemas.openxmlformats.org/officeDocument/2006/relationships}embed');
        if (embed != null && !imageEmbeds.contains(embed)) {
          imageEmbeds.add(embed);
        }
      }
      // No positional title fallback here: deck-level cleanup chooses the
      // first non-chrome line once repeated headers/footers are known.
    } catch (_) {
      lines.addAll(_fallbackLines(xmlStr));
    }
    return (
      title: title,
      lines: lines,
      imageEmbeds: imageEmbeds,
      elements: elements,
      backgroundColor: backgroundColor,
    );
  }

  static String? _placeholderType(XmlElement shape) {
    for (final el in shape.findAllElements('ph', namespace: '*')) {
      return el.getAttribute('type');
    }
    return null;
  }

  static String? _blipEmbed(XmlElement el) {
    for (final blip in el.findAllElements('blip', namespace: '*')) {
      final embed = blip.getAttribute('r:embed') ??
          blip.getAttribute(
              '{http://schemas.openxmlformats.org/officeDocument/2006/relationships}embed');
      if (embed != null) return embed;
    }
    return null;
  }

  /// Paragraph texts (local name `p`) using the *first* matching namespace
  /// ancestry only — `a:p` elements. Runs join without separators; line
  /// breaks (`a:br`) become spaces.
  static List<String> _paragraphsOf(XmlNode scope) {
    final out = <String>[];
    for (final p in scope.findAllElements('p', namespace: '*')) {
      final buf = StringBuffer();
      for (final node in p.descendants) {
        if (node is XmlElement && node.name.local == 't') {
          buf.write(node.innerText);
        } else if (node is XmlElement && node.name.local == 'br') {
          buf.write(' ');
        }
      }
      final text = buf.toString().trim();
      if (text.isNotEmpty) out.add(text);
    }
    return out;
  }

  static String _extractNotes(String xmlStr) {
    try {
      final doc = XmlDocument.parse(xmlStr);
      final lines = _paragraphsOf(doc);
      // Notes slides repeat the slide number in a placeholder; drop a
      // leading bare number line (e.g. "3") when more text follows.
      if (lines.length > 1 && RegExp(r'^\d+$').hasMatch(lines.first)) {
        lines.removeAt(0);
      }
      return lines.join('\n');
    } catch (_) {
      return '';
    }
  }

  static List<String> _fallbackLines(String xmlStr) {
    try {
      final doc = XmlDocument.parse(xmlStr);
      return doc
          .findAllElements('t', namespace: '*')
          .map((e) => e.innerText.trim())
          .where((t) => t.isNotEmpty)
          .toList();
    } catch (_) {
      return const [];
    }
  }
}
