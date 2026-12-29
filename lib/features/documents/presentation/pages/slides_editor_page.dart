import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../../../../core/platform/file_exclusion_filter.dart';
import '../../../../core/theme/makaw_theme.dart';
import '../../../../core/ui/makaw_toast.dart';
import '../../../documents/data/services/file_action_service.dart';
import '../../../documents/domain/document_creation_policy.dart';
import '../../../viewer/data/services/pptx_parser.dart';
import '../../data/services/office_document_writers.dart';

/// Editable slide deck for `.pptx` files — the Slides authoring surface
/// (AN-PARITY-SLIDES). Each slide is a title + body lines; decks are read
/// through [PptxParser] and written back as real OOXML packages by
/// [OfficeDocumentWriters.buildPptxBytes].
///
/// Scope is honest: slide text (title + body paragraphs, pipe-lines become
/// real tables) and slide order are authored, and embedded images are
/// carried through on save; layouts, themes, notes and animations from
/// imported decks are not preserved (a notice says so when editing an
/// imported deck).
class SlidesEditorPage extends StatefulWidget {
  final String filePath;

  const SlidesEditorPage({super.key, required this.filePath});

  @override
  State<SlidesEditorPage> createState() => _SlidesEditorPageState();
}

class _SlideDraft {
  _SlideDraft({
    String title = '',
    String body = '',
    this.images = const [],
  })  : titleCtrl = TextEditingController(text: title),
        bodyCtrl = TextEditingController(text: body);

  final TextEditingController titleCtrl;
  final TextEditingController bodyCtrl;

  /// Embedded images carried through from the imported deck.
  final List<Uint8List> images;

  void dispose() {
    titleCtrl.dispose();
    bodyCtrl.dispose();
  }
}

class _SlidesEditorPageState extends State<SlidesEditorPage> {
  static const _accent = Color(0xFFF472B6);

  late String _currentPath;
  final List<_SlideDraft> _drafts = [];
  bool _dirty = false;
  bool _saving = false;
  bool _initializing = true;
  bool _importedComplex = false;
  String? _error;

  MakawColors get _c => MakawColors.of(context);

  @override
  void initState() {
    super.initState();
    _currentPath = widget.filePath;
    _loadSync();
  }

  @override
  void dispose() {
    for (final d in _drafts) {
      d.dispose();
    }
    super.dispose();
  }

  void _loadSync() {
    try {
      final bytes = File(widget.filePath).readAsBytesSync();
      final slides = PptxParser.parse(ZipDecoder().decodeBytes(bytes));
      for (final s in slides) {
        final draft = _SlideDraft(
          title: s.title,
          body: s.lines.join('\n'),
          images: s.images,
        );
        draft.titleCtrl.addListener(_markDirty);
        draft.bodyCtrl.addListener(_markDirty);
        _drafts.add(draft);
      }
      _importedComplex = slides.any(
        (s) => s.notes.trim().isNotEmpty,
      );
      if (_drafts.isEmpty) _addSlideInternal();
    } catch (e) {
      _error = 'Could not read this presentation: $e';
    } finally {
      _initializing = false;
      _dirty = false;
    }
  }

  void _markDirty() {
    if (_initializing || _dirty) return;
    if (mounted) setState(() => _dirty = true);
  }

  void _addSlideInternal() {
    final draft = _SlideDraft();
    draft.titleCtrl.addListener(_markDirty);
    draft.bodyCtrl.addListener(_markDirty);
    _drafts.add(draft);
  }

  void _addSlide() {
    setState(() {
      _addSlideInternal();
      _dirty = true;
    });
  }

  void _deleteSlide(int index) {
    if (_drafts.length <= 1) {
      _drafts[index].titleCtrl.clear();
      _drafts[index].bodyCtrl.clear();
      setState(() => _dirty = true);
      return;
    }
    setState(() {
      _drafts.removeAt(index).dispose();
      _dirty = true;
    });
  }

  List<PptxSlideContent> _buildContent() => [
        for (final d in _drafts)
          PptxSlideContent(
            title: d.titleCtrl.text.trim(),
            lines: d.bodyCtrl.text
                .split('\n')
                .map((l) => l.trimRight())
                .toList(),
            images: d.images,
          ),
      ];

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final bytes = OfficeDocumentWriters.buildPptxBytes(
        slides: _buildContent(),
      );
      File(_currentPath).writeAsBytesSync(bytes, flush: true);
      if (!mounted) return;
      setState(() => _dirty = false);
      MakawToast.success(context, 'Saved ${p.basename(_currentPath)}');
    } catch (e) {
      if (mounted) MakawToast.error(context, 'Save failed: $e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<String?> _promptName(String initial) async {
    final ctrl = TextEditingController(text: initial);
    ctrl.selection = TextSelection(baseOffset: 0, extentOffset: initial.length);
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _c.popupBg,
        title: Text('Save As',
            style: TextStyle(color: _c.textPrimary, fontSize: 16)),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          style: TextStyle(color: _c.textPrimary),
          decoration: InputDecoration(
            hintText: 'File name',
            hintStyle: TextStyle(color: _c.textMuted),
          ),
          onSubmitted: (v) => Navigator.of(ctx).pop(v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(ctrl.text),
            child: const Text('Save As'),
          ),
        ],
      ),
    );
    return result;
  }

  Future<void> _saveAs() async {
    final name = await _promptName(p.basenameWithoutExtension(_currentPath));
    if (name == null || !mounted) return;
    final stem = sanitizeEntryStem(name);
    if (stem.isEmpty) {
      MakawToast.error(context, 'Enter a valid name.');
      return;
    }
    final dir = p.dirname(_currentPath);
    final fileName = '$stem.pptx';
    final probe = p.join(dir, fileName);
    if (FileExclusionFilter.shouldExclude(probe)) {
      MakawToast.error(context, 'That name is blocked by Makaw safety filters.');
      return;
    }
    final unchanged = p.basename(_currentPath) == fileName;
    final dest = unchanged
        ? _currentPath
        : FileActionService.resolveNonCollidingPath(dir, fileName);
    try {
      final bytes = OfficeDocumentWriters.buildPptxBytes(
        slides: _buildContent(),
      );
      File(dest).writeAsBytesSync(bytes, flush: true);
      if (!mounted) return;
      setState(() {
        _currentPath = dest;
        _dirty = false;
      });
      MakawToast.success(context, 'Saved as ${p.basename(dest)}');
    } catch (e) {
      if (mounted) MakawToast.error(context, 'Save As failed: $e');
    }
  }

  Future<void> _confirmDiscard() async {
    final discard = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _c.popupBg,
        title: Text('Discard changes?',
            style: TextStyle(color: _c.textPrimary, fontSize: 16)),
        content: Text('This deck has unsaved edits.',
            style: TextStyle(color: _c.textMuted, fontSize: 13)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Keep editing'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Discard'),
          ),
        ],
      ),
    );
    if (discard == true && mounted) Navigator.of(context).pop(_currentPath);
  }

  void _handleBack() {
    if (!_dirty) {
      Navigator.of(context).pop(_currentPath);
    } else {
      _confirmDiscard();
    }
  }

  @override
  Widget build(BuildContext context) {
    final dims = '${_drafts.length} slide${_drafts.length == 1 ? '' : 's'}${_dirty ? ' · Unsaved' : ''}';
    return PopScope(
      canPop: !_dirty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _confirmDiscard();
      },
      child: Scaffold(
        backgroundColor: _c.bg,
        appBar: AppBar(
          backgroundColor: _c.surface,
          elevation: 0,
          leading: IconButton(
            icon: Icon(Icons.arrow_back_rounded, color: _c.textPrimary),
            tooltip: 'Back',
            onPressed: _handleBack,
          ),
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                p.basename(_currentPath),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    color: _c.textPrimary,
                    fontSize: 15,
                    fontWeight: FontWeight.w700),
              ),
              Text(dims,
                  style: TextStyle(color: _c.textMuted, fontSize: 11)),
            ],
          ),
          actions: [
            if (_saving)
              const Padding(
                padding: EdgeInsets.all(14),
                child: SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              )
            else
              IconButton(
                icon: Icon(Icons.check_rounded, color: _c.textPrimary),
                tooltip: 'Save deck',
                onPressed: _error == null ? _save : null,
              ),
            PopupMenuButton<String>(
              color: _c.popupBg,
              tooltip: 'More actions',
              onSelected: (value) {
                if (value == 'saveAs') _saveAs();
              },
              itemBuilder: (_) => [
                PopupMenuItem(
                  value: 'saveAs',
                  child: Text('Save As…',
                      style: TextStyle(color: _c.textPrimary)),
                ),
              ],
            ),
          ],
        ),
        body: _error != null
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.error_outline_rounded,
                          color: _c.textMuted, size: 44),
                      const SizedBox(height: 12),
                      Text('Could not open this deck.',
                          style: TextStyle(
                              color: _c.textPrimary,
                              fontSize: 15,
                              fontWeight: FontWeight.w700)),
                      const SizedBox(height: 6),
                      Text(_error!,
                          textAlign: TextAlign.center,
                          style: TextStyle(color: _c.textMuted, fontSize: 12)),
                    ],
                  ),
                ),
              )
            : ListView(
                padding: const EdgeInsets.fromLTRB(14, 14, 14, 96),
                children: [
                  if (_importedComplex)
                    Container(
                      margin: const EdgeInsets.only(bottom: 12),
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: _accent.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        'This imported deck has speaker notes; saving keeps '
                        'titles, text, tables and images (notes are not preserved).',
                        style: TextStyle(color: _c.textSecondary, fontSize: 12),
                      ),
                    ),
                  for (var i = 0; i < _drafts.length; i++)
                    _buildSlideCard(i),
                ],
              ),
        floatingActionButton: _error == null
            ? FloatingActionButton.extended(
                onPressed: _addSlide,
                backgroundColor: _accent,
                foregroundColor: Colors.white,
                icon: const Icon(Icons.add_rounded),
                label: const Text('Add slide'),
              )
            : null,
      ),
    );
  }

  Widget _buildSlideCard(int index) {
    final d = _drafts[index];
    return Container(
      key: ValueKey('slide-editor-$index'),
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.fromLTRB(14, 10, 8, 14),
      decoration: BoxDecoration(
        color: _c.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _c.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: _accent.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  'Slide ${index + 1}',
                  style: const TextStyle(
                    color: _accent,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const Spacer(),
              IconButton(
                icon: Icon(Icons.delete_outline_rounded, color: _c.textMuted),
                tooltip: 'Delete slide',
                onPressed: () => _deleteSlide(index),
              ),
            ],
          ),
          const SizedBox(height: 4),
          TextField(
            key: ValueKey('slide-title-$index'),
            controller: d.titleCtrl,
            style: TextStyle(
                color: _c.textPrimary, fontSize: 16, fontWeight: FontWeight.w700),
            decoration: InputDecoration(
              labelText: 'Title',
              labelStyle: TextStyle(color: _c.textMuted),
              hintText: 'Slide title',
              hintStyle: TextStyle(color: _c.textMuted),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
              ),
              isDense: true,
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            key: ValueKey('slide-body-$index'),
            controller: d.bodyCtrl,
            minLines: 3,
            maxLines: 8,
            style: TextStyle(color: _c.textPrimary, fontSize: 14),
            decoration: InputDecoration(
              labelText: 'Body (one line per bullet)',
              labelStyle: TextStyle(color: _c.textMuted),
              alignLabelWithHint: true,
              hintText: 'First point\nSecond point',
              hintStyle: TextStyle(color: _c.textMuted),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
              ),
              isDense: true,
            ),
          ),
        ],
      ),
    );
  }
}
