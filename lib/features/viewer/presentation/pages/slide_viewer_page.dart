import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path/path.dart' as p;
import 'package:xml/xml.dart';
import '../../../../core/services/text_action_service.dart';
import '../../../../core/ui/in_app_browser_sheet.dart';
import '../../../../core/utils/natural_sort.dart';
import '../../../documents/application/document_narration_extractor.dart';
import '../../../documents/data/services/document_state_service.dart';
import '../../../documents/presentation/pages/slides_editor_page.dart';
import '../../data/services/pptx_parser.dart';

/// Interactive Presentation & Slide Deck Viewer (`PPTX`, `PPTM`, `PPSX`, `POTX`,
/// `ODP`, `OTP`, `FODP`, `KEY`, plus text/metadata recovery for binary `PPT`).
class SlideViewerPage extends StatefulWidget {
  final String filePath;
  final String title;
  final VoidCallback? onClose;
  final bool temporary; // A borrowed attachment has no durable reading-state key.

  const SlideViewerPage({
    super.key,
    required this.filePath,
    this.title = '',
    this.onClose,
    this.temporary = false,
  });

  @override
  State<SlideViewerPage> createState() => _SlideViewerPageState();
}

class _SlideViewerPageState extends State<SlideViewerPage> {
  final List<SlideModel> _slides = [];
  bool _loading = true;
  String? _error;
  bool _isLegacyBinary = false;
  bool _showNotes = false;
  int _currentSlide = 0;
  late PageController _pageCtrl;

  @override
  void initState() {
    super.initState();
    _pageCtrl = PageController();
    _loadDeck();
  }

  @override
  void dispose() {
    _saveProgress();
    _pageCtrl.dispose();
    super.dispose();
  }

  Future<void> _saveProgress() async {
    if (widget.temporary || _slides.isEmpty) return;
    await DocumentStateService.saveProgress(
      widget.filePath,
      title: widget.title.isNotEmpty ? widget.title : p.basename(widget.filePath),
      currentPage: _currentSlide + 1,
      totalPages: _slides.length,
      scrollProgress: ((_currentSlide + 1) / _slides.length).clamp(0.0, 1.0),
    );
  }

  Future<void> _loadDeck() async {
    try {
      final file = File(widget.filePath);
      if (!file.existsSync()) {
        setState(() {
          _error = 'File not found';
          _loading = false;
        });
        return;
      }
      final ext = p.extension(widget.filePath).replaceAll('.', '').toLowerCase();
      final bytes = await file.readAsBytes();
      final slides = <SlideModel>[];

      if (ext == 'fodp') {
        slides.addAll(_parseOdpXml(utf8.decode(bytes, allowMalformed: true)));
      } else if (_looksLikeZip(bytes)) {
        final archive = ZipDecoder().decodeBytes(bytes);
        if (const {'pptx', 'pptm', 'ppsx', 'ppsm', 'potx', 'potm'}.contains(ext)) {
          slides.addAll(PptxParser.parse(archive));
        } else if (const {'odp', 'otp'}.contains(ext)) {
          final contentFile = archive.findFile('content.xml');
          if (contentFile != null) {
            slides.addAll(_parseOdpXml(utf8.decode(contentFile.content as List<int>, allowMalformed: true)));
          }
        } else if (ext == 'key') {
          slides.addAll(_parseKeynote(archive));
        }
      } else {
        // Legacy binary (.ppt / .pps / .sdd): try extracting clean printable runs
        final recovered = _recoverLegacyText(bytes);
        if (recovered.isNotEmpty) {
          for (var i = 0; i < recovered.length; i += 8) {
            final chunk = recovered.sublist(i, (i + 8).clamp(0, recovered.length));
            slides.add(SlideModel(
              index: slides.length + 1,
              title: chunk.first,
              lines: chunk.skip(1).toList(),
            ));
          }
        } else {
          _isLegacyBinary = true;
        }
      }

      final saved = await DocumentStateService.getState(widget.filePath);
      final restored = (saved != null && slides.isNotEmpty)
          ? (saved.currentPage - 1).clamp(0, slides.length - 1)
          : 0;

      if (!mounted) return;
      _pageCtrl.dispose();
      _pageCtrl = PageController(initialPage: restored);
      setState(() {
        _slides
          ..clear()
          ..addAll(slides);
        _currentSlide = restored;
        _loading = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = 'Could not read presentation: $e';
          _loading = false;
        });
      }
    }
  }

  static bool _looksLikeZip(List<int> b) =>
      b.length >= 4 && b[0] == 0x50 && b[1] == 0x4B && b[2] == 0x03 && b[3] == 0x04;

  static List<SlideModel> _parseOdpXml(String xmlStr) {
    final result = <SlideModel>[];
    try {
      final doc = XmlDocument.parse(xmlStr);
      final pages = doc.findAllElements('page', namespace: '*');
      var idx = 0;
      for (final page in pages) {
        idx++;
        final lines = page
            .findAllElements('p', namespace: '*')
            .map((p) => p.innerText.trim())
            .where((t) => t.isNotEmpty)
            .toList();
        final notes = page
            .findAllElements('notes', namespace: '*')
            .expand((n) => n.findAllElements('p', namespace: '*'))
            .map((p) => p.innerText.trim())
            .where((t) => t.isNotEmpty)
            .join('\n');
        result.add(SlideModel(
          index: idx,
          title: lines.isNotEmpty ? lines.first : 'Slide $idx',
          lines: lines.length > 1 ? lines.sublist(1) : const [],
          notes: notes,
        ));
      }
    } catch (_) {}
    return result;
  }

  static List<SlideModel> _parseKeynote(Archive archive) {
    final quickLookImgs = archive.files
        .where((f) =>
            f.isFile &&
            RegExp(r'QuickLook/.*\.(jpe?g|png)$', caseSensitive: false).hasMatch(f.name))
        .toList()
      ..sort((a, b) => naturalCompare(a.name, b.name));
    if (quickLookImgs.isNotEmpty) {
      return [
        for (var i = 0; i < quickLookImgs.length; i++)
          SlideModel(
            index: i + 1,
            title: 'Keynote Preview ${i + 1}',
            lines: const [],
            imageBytes: Uint8List.fromList(quickLookImgs[i].content as List<int>),
          ),
      ];
    }
    return const [];
  }

  static List<String> _recoverLegacyText(List<int> bytes) {
    final decoded = utf8.decode(bytes, allowMalformed: true);
    final matches = RegExp(r'[A-Za-z0-9][A-Za-z0-9 ,.:;\-\(\)/?!%]{8,140}').allMatches(decoded);
    final seen = <String>{};
    final out = <String>[];
    for (final m in matches) {
      final line = m.group(0)!.trim();
      if (line.contains('Microsoft') || line.contains('PowerPoint') || line.contains('Arial')) continue;
      if (seen.add(line)) out.add(line);
      if (out.length >= 120) break;
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final name = widget.title.isNotEmpty ? widget.title : p.basename(widget.filePath);
    return Scaffold(
      backgroundColor: const Color(0xFF0A0F1A),
      appBar: AppBar(
        backgroundColor: const Color(0xFF141826),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded, color: Colors.white),
          onPressed: widget.onClose ?? () => Navigator.of(context).pop(),
        ),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(name, style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w600), overflow: TextOverflow.ellipsis),
            if (_slides.isNotEmpty)
              Text('Slide ${_currentSlide + 1} of ${_slides.length}', style: const TextStyle(color: Color(0xFFF59E0B), fontSize: 11)),
          ],
        ),
        actions: [
          if (!widget.temporary &&
              const {'pptx', 'pptm', 'ppsx', 'potx'}
                  .contains(p.extension(widget.filePath).replaceAll('.', '').toLowerCase()))
            IconButton(
              icon: const Icon(Icons.edit_outlined, color: Colors.white70, size: 20),
              tooltip: 'Edit Slides',
              onPressed: () async {
                await Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => SlidesEditorPage(filePath: widget.filePath),
                  ),
                );
                if (mounted) {
                  setState(() {
                    _loading = true;
                    _error = null;
                  });
                  await _loadDeck();
                }
              },
            ),
          if (_slides.isNotEmpty)
            IconButton(
              icon: const Icon(Icons.headphones_rounded, color: Colors.white70, size: 20),
              tooltip: 'Listen to Slide',
              onPressed: () {
                final s = _slides[_currentSlide];
                if (s.title.trim().isEmpty &&
                    s.lines.isEmpty &&
                    s.notes.trim().isEmpty) {
                  return;
                }
                showStructuredReadAloudDialog(
                  context,
                  planBuilder: (mode) {
                    final blocks = <NarrationBlock>[];
                    if (s.title.trim().isNotEmpty) {
                      blocks.add(NarrationBlock(
                        sourceId: 'slide_${_currentSlide}_title',
                        kind: NarrationBlockKind.heading,
                        text: s.title.trim(),
                        includedInMainText: true,
                      ));
                    }
                    for (var i = 0; i < s.lines.length; i++) {
                      final line = s.lines[i].trim();
                      if (line.isEmpty) continue;
                      blocks.add(NarrationBlock(
                        sourceId: 'slide_${_currentSlide}_line_$i',
                        kind: NarrationBlockKind.listItem,
                        text: line,
                        includedInMainText: true,
                      ));
                    }
                    if (s.notes.trim().isNotEmpty) {
                      blocks.add(NarrationBlock(
                        sourceId: 'slide_${_currentSlide}_notes',
                        kind: NarrationBlockKind.aside,
                        text: 'Speaker notes: ${s.notes.trim()}',
                        includedInMainText: false,
                      ));
                    }
                    if (mode == NarrationMode.verbatim) {
                      return NarrationPlan(
                        mode: mode,
                        language: 'en',
                        spokenBlocks: List.unmodifiable(blocks),
                      );
                    }
                    return NarrationPlan(
                      mode: mode,
                      language: 'en',
                      spokenBlocks: List.unmodifiable(
                        blocks.where((b) => b.includedInMainText),
                      ),
                      omittedBlocks: List.unmodifiable(
                        blocks.where((b) => !b.includedInMainText),
                      ),
                    );
                  },
                );
              },
            ),
          if (_slides.isNotEmpty && _slides[_currentSlide].notes.isNotEmpty)
            IconButton(
              icon: Icon(_showNotes ? Icons.speaker_notes : Icons.speaker_notes_outlined, color: const Color(0xFFF59E0B)),
              tooltip: 'Speaker Notes',
              onPressed: () => setState(() => _showNotes = !_showNotes),
            ),
          IconButton(
            icon: const Icon(Icons.open_in_new_rounded, color: Colors.white70, size: 20),
            tooltip: 'Open Externally',
            onPressed: () => OpenFilex.open(widget.filePath),
          ),
        ],
      ),
      body: _buildBody(),
    );
  }

  Widget _buildBody() {
    if (_loading) return const Center(child: CircularProgressIndicator(color: Color(0xFFF59E0B)));
    if (_error != null) {
      return Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(_error!, style: const TextStyle(color: Colors.white60))));
    }
    if (_isLegacyBinary || _slides.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.slideshow_rounded, color: Color(0xFFF59E0B), size: 52),
              const SizedBox(height: 12),
              const Text('Presentation Preview Unavailable', style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              const Text(
                'This legacy or Apple Keynote deck contains binary streams not directly decoded inline. Open in your installed viewer app for full animations.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Color(0xFF94A3B8), fontSize: 13),
              ),
              const SizedBox(height: 14),
              ElevatedButton.icon(
                onPressed: () => OpenFilex.open(widget.filePath),
                icon: const Icon(Icons.open_in_new_rounded, size: 18),
                label: const Text('Open Externally'),
              ),
            ],
          ),
        ),
      );
    }

    final activeSlide = _slides[_currentSlide];
    return Column(
      children: [
        Expanded(
          child: PageView.builder(
            controller: _pageCtrl,
            itemCount: _slides.length,
            onPageChanged: (idx) {
              setState(() => _currentSlide = idx);
              _saveProgress();
            },
            itemBuilder: (_, idx) => _buildSlideCard(_slides[idx]),
          ),
        ),
        if (_showNotes && activeSlide.notes.isNotEmpty)
          Container(
            width: double.infinity,
            constraints: const BoxConstraints(maxHeight: 150),
            padding: const EdgeInsets.all(14),
            decoration: const BoxDecoration(
              color: Color(0xFF1E293B),
              border: Border(top: BorderSide(color: Color(0xFF334155))),
            ),
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('SPEAKER NOTES', style: TextStyle(color: Color(0xFFF59E0B), fontSize: 10, fontWeight: FontWeight.w800, letterSpacing: 1)),
                  const SizedBox(height: 6),
                  Text(activeSlide.notes, style: const TextStyle(color: Colors.white70, fontSize: 13, height: 1.45)),
                ],
              ),
            ),
          ),
        SizedBox(
          height: 74,
          child: ListView.builder(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            itemCount: _slides.length,
            itemBuilder: (_, idx) {
              final selected = idx == _currentSlide;
              final s = _slides[idx];
              return GestureDetector(
                onTap: () => _pageCtrl.animateToPage(idx, duration: const Duration(milliseconds: 200), curve: Curves.easeOut),
                child: Container(
                  width: 96,
                  margin: const EdgeInsets.only(right: 8),
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: selected ? const Color(0xFFF59E0B).withValues(alpha: 0.18) : const Color(0xFF141826),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: selected ? const Color(0xFFF59E0B) : const Color(0xFF283148),
                      width: selected ? 1.5 : 1,
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('#${s.index}', style: TextStyle(color: selected ? const Color(0xFFF59E0B) : Colors.white54, fontSize: 10, fontWeight: FontWeight.w700)),
                      const SizedBox(height: 2),
                      Expanded(
                        child: Text(s.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 10)),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  /// Faithful positioned rendering: elements are laid out at their authored
  /// fractions of the slide size with run-level formatting, real tables,
  /// bar-chart summaries from cached series data, and every embedded image.
  Widget _buildPositionedSlide(SlideModel slide) {
    final aspect = slide.widthEmu / slide.heightEmu;
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Center(
        child: AspectRatio(
          aspectRatio: aspect,
          child: Container(
            decoration: BoxDecoration(
              color: slide.backgroundColor != null
                  ? Color(slide.backgroundColor!)
                  : null,
              gradient: slide.backgroundColor == null
                  ? const LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [Color(0xFF1E293B), Color(0xFF0F172A)],
                    )
                  : null,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: const Color(0xFF334155)),
              boxShadow: const [
                BoxShadow(color: Colors.black54, blurRadius: 18, offset: Offset(0, 8))
              ],
            ),
            clipBehavior: Clip.antiAlias,
            child: LayoutBuilder(
              builder: (ctx, box) {
                final w = box.maxWidth;
                final h = box.maxHeight;
                // Points-to-px scale: slide width in points = emu/12700.
                final pxPerPt = w / (slide.widthEmu / 12700);
                return Stack(
                  children: [
                    for (final el in slide.elements)
                      Positioned.fromRect(
                        rect: Rect.fromLTWH(
                          el.x * w,
                          el.y * h,
                          el.w * w,
                          el.h * h,
                        ),
                        child: _buildElement(slide, el, pxPerPt),
                      ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildElement(SlideModel slide, SlideElement el, double pxPerPt) {
    switch (el.kind) {
      case SlideElementKind.image:
        if (el.imageIndex < 0 || el.imageIndex >= slide.images.length) {
          return const SizedBox.shrink();
        }
        return Image.memory(
          slide.images[el.imageIndex],
          fit: BoxFit.cover,
          gaplessPlayback: true,
          errorBuilder: (_, __, ___) => const Center(
            child: Icon(Icons.broken_image,
                color: Colors.white38, size: 28),
          ),
        );
      case SlideElementKind.table:
        return _buildTableElement(el, pxPerPt);
      case SlideElementKind.chart:
        return _buildChartElement(el);
      case SlideElementKind.text:
        final isTitle = el.placeholderType == 'title' ||
            el.placeholderType == 'ctrTitle' ||
            el.placeholderType == 'subTitle';
        return Padding(
          padding: const EdgeInsets.all(4),
          child: Column(
            crossAxisAlignment: el.paragraphs.isNotEmpty &&
                    el.paragraphs.first.align == 'ctr'
                ? CrossAxisAlignment.center
                : CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final para in el.paragraphs)
                Padding(
                  padding: EdgeInsets.only(
                    left: para.level * 14.0,
                    bottom: 3,
                  ),
                  child: RichText(
                    text: TextSpan(
                      children: [
                        if (!isTitle && para.level >= 0)
                          const TextSpan(
                            text: '•  ',
                            style: TextStyle(color: Color(0xFFF59E0B)),
                          ),
                        for (final run in para.runs)
                          TextSpan(
                            text: run.text,
                            style: TextStyle(
                              color: run.colorArgb != null
                                  ? Color(run.colorArgb!)
                                  : isTitle
                                      ? Colors.white
                                      : const Color(0xFFE2E8F0),
                              fontSize: (run.sizePt ??
                                      (isTitle ? 28 : 16)) *
                                  pxPerPt /
                                  1.0,
                              fontWeight: run.bold || isTitle
                                  ? FontWeight.w700
                                  : FontWeight.normal,
                              fontStyle:
                                  run.italic ? FontStyle.italic : FontStyle.normal,
                              height: 1.25,
                            ),
                          ),
                      ],
                    ),
                    maxLines: 12,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
          ),
        );
    }
  }

  Widget _buildTableElement(SlideElement el, double pxPerPt) {
    if (el.tableRows.isEmpty) return const SizedBox.shrink();
    final cols = el.tableRows
        .fold<int>(0, (m, r) => r.length > m ? r.length : m);
    if (cols == 0) return const SizedBox.shrink();
    final cellSize = (11 * pxPerPt).clamp(8.0, 20.0);
    return Container(
      decoration: BoxDecoration(
        border: Border.all(color: const Color(0xFF475569)),
        borderRadius: BorderRadius.circular(6),
      ),
      clipBehavior: Clip.antiAlias,
      child: Table(
        columnWidths: {
          for (var i = 0; i < cols; i++) i: const FlexColumnWidth(1),
        },
        children: [
          for (var r = 0; r < el.tableRows.length; r++)
            TableRow(
              decoration: BoxDecoration(
                color: r == 0
                    ? const Color(0xFF334155)
                    : r.isOdd
                        ? const Color(0xFF1E293B).withValues(alpha: 0.85)
                        : const Color(0xFF0F172A).withValues(alpha: 0.85),
              ),
              children: [
                for (var c = 0; c < cols; c++)
                  Padding(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 6, vertical: 4),
                    child: Text(
                      c < el.tableRows[r].length ? el.tableRows[r][c] : '',
                      style: TextStyle(
                        color: r == 0 ? Colors.white : const Color(0xFFE2E8F0),
                        fontSize: cellSize,
                        fontWeight:
                            r == 0 ? FontWeight.w700 : FontWeight.normal,
                      ),
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _buildChartElement(SlideElement el) {
    if (el.chartValues.isEmpty) {
      return Center(
        child: Text(
          el.chartTitle.isNotEmpty ? el.chartTitle : 'Chart',
          style: const TextStyle(color: Colors.white70, fontSize: 13),
        ),
      );
    }
    final maxV = el.chartValues.fold<double>(0, (m, v) => v > m ? v : m);
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: const Color(0xFF0F172A).withValues(alpha: 0.85),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFF475569)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (el.chartTitle.isNotEmpty)
            Text(
              el.chartTitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                  color: Colors.white,
                  fontSize: 13,
                  fontWeight: FontWeight.w700),
            ),
          const SizedBox(height: 8),
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (var i = 0; i < el.chartValues.length; i++)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 3),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          const Spacer(),
                          Flexible(
                            child: FractionallySizedBox(
                              heightFactor: maxV <= 0
                                  ? 0.05
                                  : (el.chartValues[i] / maxV)
                                      .clamp(0.04, 1.0),
                              child: Container(
                                decoration: const BoxDecoration(
                                  color: Color(0xFFF59E0B),
                                  borderRadius: BorderRadius.vertical(
                                      top: Radius.circular(4)),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            i < el.chartLabels.length
                                ? el.chartLabels[i]
                                : '${el.chartValues[i].round()}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                color: Color(0xFFCBD5E1), fontSize: 9),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSlideCard(SlideModel slide) {
    // Keynote QuickLook previews are image-only; PPTX slides keep their
    // text card with the embedded picture shown inside it below.
    if (slide.imageBytes != null && slide.title.startsWith('Keynote Preview')) {
      return Center(
        child: InteractiveViewer(
          minScale: 0.8,
          maxScale: 4.0,
          child: Image.memory(slide.imageBytes!, fit: BoxFit.contain),
        ),
      );
    }
    if (slide.elements.isNotEmpty) {
      return _buildPositionedSlide(slide);
    }
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Center(
        child: AspectRatio(
          aspectRatio: 16 / 9,
          child: Container(
            padding: const EdgeInsets.all(22),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xFF1E293B), Color(0xFF0F172A)],
              ),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: const Color(0xFF334155)),
              boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 18, offset: Offset(0, 8))],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF59E0B).withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text('SLIDE ${slide.index}', style: const TextStyle(color: Color(0xFFF59E0B), fontSize: 10, fontWeight: FontWeight.w800)),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  slide.title,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w700, height: 1.25),
                ),
                const SizedBox(height: 12),
                if (slide.imageBytes != null) ...[
                  Flexible(
                    flex: 2,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: Image.memory(
                        slide.imageBytes!,
                        fit: BoxFit.contain,
                        width: double.infinity,
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                Expanded(
                  child: slide.lines.isEmpty
                      ? const SizedBox.shrink()
                      : ListView.separated(
                          itemCount: slide.lines.length,
                          separatorBuilder: (_, __) => const SizedBox(height: 6),
                          itemBuilder: (_, i) => Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Padding(
                                padding: EdgeInsets.only(top: 6, right: 8),
                                child: Icon(Icons.circle, size: 6, color: Color(0xFFF59E0B)),
                              ),
                              Expanded(
                                child: Text(slide.lines[i], style: const TextStyle(color: Color(0xFFCBD5E1), fontSize: 14, height: 1.4)),
                              ),
                            ],
                          ),
                        ),
                ),
                MakawExtractedLinksBar(
                  text: '${slide.title}\n${slide.lines.join('\n')}\n${slide.notes}',
                  sourceTitle: 'Slide ${slide.index}',
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
