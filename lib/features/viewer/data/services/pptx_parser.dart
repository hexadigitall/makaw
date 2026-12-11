import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

import '../../../../core/utils/natural_sort.dart';

/// One parsed slide: title/body text in presentation order, speaker notes,
/// and the first embedded raster image (capped) when the slide has one.
class SlideModel {
  final int index;
  final String title;
  final List<String> lines;
  final String notes;
  final Uint8List? imageBytes;

  const SlideModel({
    required this.index,
    required this.title,
    this.lines = const [],
    this.notes = '',
    this.imageBytes,
  });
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
    final drafts =
        <({String title, List<String> lines, String notes, List<({String part, Uint8List bytes})> images})>[];
    for (var i = 0; i < ordered.length; i++) {
      final file = ordered[i];
      final slideNum = _slideNumRe.firstMatch(file.name)?.group(1) ?? '${i + 1}';
      final rels = _parseRels(
        byName['ppt/slides/_rels/slide$slideNum.xml.rels'],
      );
      final raw = utf8.decode(file.content as List<int>, allowMalformed: true);
      final parsed = _parseSlideXml(raw);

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

      drafts.add((
        title: parsed.title,
        lines: parsed.lines,
        notes: notes,
        images: images,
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
    List<({String title, List<String> lines, String notes, List<({String part, Uint8List bytes})> images})> drafts,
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
      result.add(SlideModel(
        index: i + 1,
        title: title.isNotEmpty ? title : 'Slide ${i + 1}',
        lines: lines,
        notes: d.notes,
        imageBytes: image,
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

  static ({String title, List<String> lines, List<String> imageEmbeds})
      _parseSlideXml(String xmlStr) {
    var title = '';
    final lines = <String>[];
    final imageEmbeds = <String>[];
    try {
      final doc = XmlDocument.parse(xmlStr);
      final sld = doc.findAllElements('sld', namespace: '*').firstOrNull;
      final tree = sld?.findAllElements('spTree', namespace: '*').firstOrNull;
      if (tree == null) {
        // Degenerate slide: fall back to any paragraph text (title picked
        // at deck level so running headers do not win by position).
        lines.addAll(_paragraphsOf(doc));
        return (title: title, lines: lines, imageEmbeds: imageEmbeds);
      }

      for (final child in tree.childElements) {
        switch (child.name.local) {
          case 'sp':
            final phType = _placeholderType(child);
            final paras = _paragraphsOf(child);
            if (paras.isEmpty) continue;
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
            // Tables (a:tbl) and diagrams: one line per table row.
            for (final tbl in child.findAllElements('tbl', namespace: '*')) {
              for (final tr in tbl.findAllElements('tr', namespace: '*')) {
                final cells = tr
                    .childElements
                    .where((c) => c.name.local == 'tc')
                    .map((tc) => _paragraphsOf(tc).join(' '))
                    .toList();
                final row = cells.join(' | ').trim();
                if (row.isNotEmpty) lines.add(row);
              }
            }
            break;
          case 'pic':
            final embed = _blipEmbed(child);
            if (embed != null) imageEmbeds.add(embed);
            break;
          default:
            // Group shapes (p:grpSp) etc.: harvest nested shapes' text.
            final paras = _paragraphsOf(child);
            if (paras.isNotEmpty) lines.addAll(paras);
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
    return (title: title, lines: lines, imageEmbeds: imageEmbeds);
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
