import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../../../app/providers/service_providers.dart';
import '../../../../core/brand/makaw_brand.dart';
import '../../../../core/platform/file_exclusion_filter.dart';
import '../../../../core/theme/makaw_theme.dart';
import '../../../../core/ui/makaw_toast.dart';
import '../../data/services/document_creation_service.dart';
import '../../data/services/document_ai_transform_service.dart';
import '../../data/services/document_export_service.dart';
import '../../data/services/document_state_service.dart';
import '../../data/services/file_action_service.dart';
import '../../data/services/office_document_writers.dart';
import '../../domain/document_creation_policy.dart';

/// Jot plain-text editor for notes (.md), text (.txt), and TeX (.tex) files.
///
/// Existing files load their content and save back in place; a changed title
/// renames the file through [FileActionService] and reading state follows.
/// New files are created on save in [initialDir] (or the default Folio
/// library directory) with a collision-safe name. Pops with the saved path.
class JotNoteEditorPage extends ConsumerStatefulWidget {
  final String? filePath;
  final FolioCreateKind kind;
  final String? initialDir;

  /// Injectable AI transform service (host tests use a fake runner).
  final DocumentAiTransformService? aiService;

  const JotNoteEditorPage.existing(String path, {super.key, this.aiService})
      : filePath = path,
        kind = FolioCreateKind.note,
        initialDir = null;

  const JotNoteEditorPage.create({
    super.key,
    required this.kind,
    this.initialDir,
    this.aiService,
  }) : filePath = null;

  @override
  ConsumerState<JotNoteEditorPage> createState() => _JotNoteEditorPageState();
}

class _JotNoteEditorPageState extends ConsumerState<JotNoteEditorPage> {
  final TextEditingController _titleCtrl = TextEditingController();
  final TextEditingController _bodyCtrl = TextEditingController();
  bool _dirty = false;
  bool _saving = false;
  bool _aiBusy = false;
  late final DocumentAiTransformService _ai =
      widget.aiService ?? DocumentAiTransformService();
  bool _initializing = true;
  String? _currentPath;
  String? _loadError;

  MakawColors get _c => MakawColors.of(context);

  @override
  void initState() {
    super.initState();
    _currentPath = widget.filePath;
    _titleCtrl.addListener(_markDirty);
    _bodyCtrl.addListener(_markDirty);
    if (widget.filePath != null) {
      _titleCtrl.text = p.basenameWithoutExtension(widget.filePath!);
      try {
        // Notes are small; a synchronous read keeps first paint simple and
        // deterministic (and avoids async-load error states entirely).
        if (_isDocxPath(widget.filePath!)) {
          _bodyCtrl.text = OfficeDocumentWriters.docxToMarkdown(
            File(widget.filePath!).readAsBytesSync(),
          );
        } else {
          _bodyCtrl.text = File(widget.filePath!).readAsStringSync();
        }
      } catch (e) {
        _loadError = '$e';
      }
      _initializing = false;
      _dirty = false;
    } else {
      _titleCtrl.text = '';
      _bodyCtrl.text = templateFor(widget.kind, widget.kind.defaultStem);
      _initializing = false;
      _dirty = false;
    }
  }

  void _markDirty() {
    if (_initializing || _dirty) return;
    if (mounted) setState(() => _dirty = true);
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _bodyCtrl.dispose();
    super.dispose();
  }

  int _wordCount(String s) {
    var count = 0;
    var inWord = false;
    for (final c in s.codeUnits) {
      final ws = c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D;
      if (!ws && !inWord) {
        count++;
        inWord = true;
      } else if (ws) {
        inWord = false;
      }
    }
    return count;
  }

  static bool _isDocxPath(String path) =>
      p.extension(path).toLowerCase() == '.docx';

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final bodyText = _bodyCtrl.text;
      if (_currentPath == null) {
        final dir = widget.initialDir ??
            await DocumentCreationService.resolveDefaultDir();
        final res = await DocumentCreationService.createEntry(
          dirPath: dir,
          kind: widget.kind,
          rawName: _titleCtrl.text,
          content: bodyText,
          bytes: widget.kind == FolioCreateKind.document
              ? OfficeDocumentWriters.buildDocxBytes(
                  title: _titleCtrl.text.trim(),
                  body: bodyText,
                )
              : null,
        );
        if (!mounted) return;
        if (res.success && res.destinationPath != null) {
          _adoptPath(res.destinationPath!);
          Navigator.of(context).pop(res.destinationPath);
        } else {
          MakawToast.error(
              context, res.error ?? 'Could not save the note.');
        }
        return;
      }

      final original = _currentPath!;
      // Synchronous write: notes are small, and save completion (rename
      // check + pop) stays deterministic instead of depending on IO timing.
      if (_isDocxPath(original)) {
        File(original).writeAsBytesSync(
          OfficeDocumentWriters.buildDocxBytes(
            title: _titleCtrl.text.trim(),
            body: bodyText,
          ),
          flush: true,
        );
      } else {
        File(original).writeAsStringSync(bodyText, flush: true);
      }
      var savedPath = original;
      final wantedStem = sanitizeEntryStem(_titleCtrl.text);
      final currentStem = p.basenameWithoutExtension(original);
      if (wantedStem.isNotEmpty && wantedStem != currentStem) {
        final newName = '$wantedStem${p.extension(original)}';
        final ren = await FileActionService.renameItem(original, newName);
        if (ren.success && ren.destinationPath != null) {
          savedPath = ren.destinationPath!;
          _currentPath = ren.destinationPath!;
          await DocumentStateService.rekeyPath(original, savedPath);
          final svc = ref.read(documentServiceProvider);
          if (svc != null) {
            await svc.remapFavoritePath(original, savedPath);
          }
        } else if (!ren.skipped) {
          if (mounted) {
            MakawToast.error(
                context, ren.error ?? 'Saved, but rename failed.');
          }
        }
      }
      if (!mounted) return;
      setState(() => _dirty = false);
      Navigator.of(context).pop(savedPath);
    } catch (e) {
      if (mounted) MakawToast.error(context, 'Save failed: $e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _adoptPath(String path) {
    _initializing = true;
    _currentPath = path;
    _titleCtrl.text = p.basenameWithoutExtension(path);
    _initializing = false;
    _dirty = false;
  }

  FolioCreateKind _kindForCurrentExt() {
    final target = _currentPath;
    if (target == null) return widget.kind;
    return switch (p.extension(target).toLowerCase()) {
      '.md' || '.markdown' => FolioCreateKind.note,
      '.docx' => FolioCreateKind.document,
      '.tex' || '.latex' => FolioCreateKind.tex,
      '.html' || '.htm' => FolioCreateKind.webPage,
      _ => FolioCreateKind.text,
    };
  }

  Future<String?> _promptName({
    required String title,
    required String hint,
    required String initial,
    String confirmLabel = 'Save As',
  }) async {
    final ctrl = TextEditingController(text: initial);
    ctrl.selection = TextSelection(baseOffset: 0, extentOffset: initial.length);
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _c.popupBg,
        title: Text(title, style: TextStyle(color: _c.textPrimary, fontSize: 16)),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          style: TextStyle(color: _c.textPrimary),
          decoration: InputDecoration(
            hintText: hint,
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
            child: Text(confirmLabel),
          ),
        ],
      ),
    );
    // Not disposed: exit animation still builds with this controller.
    return result;
  }

  Future<void> _export(DocumentExportFormat format) async {
    final isDocx = format == DocumentExportFormat.docx;
    final ext = isDocx ? '.docx' : '.html';
    final initialStem = _titleCtrl.text.trim().isNotEmpty
        ? _titleCtrl.text
        : widget.kind.defaultStem;
    final name = await _promptName(
      title: isDocx ? 'Export DOCX' : 'Export HTML',
      hint: 'File name',
      initial: initialStem,
      confirmLabel: 'Export',
    );
    if (name == null || !mounted) return;
    final stem = sanitizeEntryStem(name);
    if (stem.isEmpty) {
      MakawToast.error(context, 'Enter a valid name.');
      return;
    }
    final target = _currentPath;
    final dir = target != null
        ? p.dirname(target)
        : (widget.initialDir ??
            await DocumentCreationService.resolveDefaultDir());
    if (!mounted) return;
    final fileName = '$stem$ext';
    if (FileExclusionFilter.shouldExclude(p.join(dir, fileName))) {
      MakawToast.error(
          context, 'That name is blocked by Makaw safety filters.');
      return;
    }
    try {
      final baseDir = target != null ? p.dirname(target) : dir;
      final bytes = isDocx
          ? DocumentExportService.buildDocxBytes(
              markdown: _bodyCtrl.text,
              baseDir: baseDir,
              title: _titleCtrl.text,
            )
          : utf8.encode(DocumentExportService.buildHtml(
              markdown: _bodyCtrl.text,
              baseDir: baseDir,
              title: _titleCtrl.text,
            ));
      final dest = FileActionService.resolveNonCollidingPath(dir, fileName);
      File(dest).writeAsBytesSync(bytes, flush: true);
      if (!mounted) return;
      MakawToast.success(context, 'Exported ${p.basename(dest)}');
    } catch (e) {
      if (mounted) MakawToast.error(context, 'Export failed: $e');
    }
  }

  Future<void> _saveAs() async {
    final target = _currentPath;
    final initialStem = target != null
        ? p.basenameWithoutExtension(target)
        : _titleCtrl.text;
    final name = await _promptName(
      title: 'Save As',
      hint: 'File name',
      initial: initialStem,
    );
    if (name == null || !mounted) return;
    final dir = target != null
        ? p.dirname(target)
        : (widget.initialDir ??
            await DocumentCreationService.resolveDefaultDir());
    if (!mounted) return;
    final saveAsKind = _kindForCurrentExt();
    final res = await DocumentCreationService.createEntry(
      dirPath: dir,
      kind: saveAsKind,
      rawName: name,
      content: _bodyCtrl.text,
      bytes: saveAsKind == FolioCreateKind.document
          ? OfficeDocumentWriters.buildDocxBytes(
              title: _titleCtrl.text.trim(),
              body: _bodyCtrl.text,
            )
          : null,
    );
    if (!mounted) return;
    if (res.success && res.destinationPath != null) {
      _adoptPath(res.destinationPath!);
      setState(() {});
      MakawToast.success(
          context, 'Saved as ${p.basename(res.destinationPath!)}');
    } else {
      MakawToast.error(context, res.error ?? 'Save As failed.');
    }
  }

  Future<void> _runAiTransform(AiTransformKind kind) async {
    if (_aiBusy) return;
    final sel = _bodyCtrl.selection;
    final hasSel = sel.isValid && sel.end > sel.start;
    final source =
        hasSel ? _bodyCtrl.text.substring(sel.start, sel.end) : _bodyCtrl.text;
    if (source.trim().isEmpty) {
      MakawToast.error(context, 'Write or select some text first.');
      return;
    }
    setState(() => _aiBusy = true);
    try {
      final result = await _ai.transform(kind, source);
      if (!mounted) return;
      _showAiResult(
        kind,
        result,
        replaceRange: hasSel ? (start: sel.start, end: sel.end) : null,
      );
    } catch (e) {
      if (mounted) {
        MakawToast.error(context, e is StateError ? e.message : '$e');
      }
    } finally {
      if (mounted) setState(() => _aiBusy = false);
    }
  }

  void _showAiResult(
    AiTransformKind kind,
    String result, {
    ({int start, int end})? replaceRange,
  }) {
    showModalBottomSheet(
      context: context,
      backgroundColor: _c.surface,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
              maxHeight: MediaQuery.of(context).size.height * 0.75),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 14, 8, 4),
                child: Row(
                  children: [
                    Expanded(
                      child: Text('AI ${kind.label}',
                          style: TextStyle(
                              color: _c.textPrimary,
                              fontSize: 15,
                              fontWeight: FontWeight.w700)),
                    ),
                    IconButton(
                      icon: Icon(Icons.close_rounded, color: _c.textMuted),
                      onPressed: () => Navigator.of(ctx).pop(),
                    ),
                  ],
                ),
              ),
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(18, 4, 18, 12),
                  child: SelectableText(
                    result,
                    style: TextStyle(color: _c.textPrimary, fontSize: 14),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 4, 18, 14),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    OutlinedButton(
                      onPressed: () => Navigator.of(ctx).pop(),
                      child: const Text('Discard'),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      onPressed: () {
                        Navigator.of(ctx).pop();
                        if (replaceRange != null) {
                          final text = _bodyCtrl.text.replaceRange(
                              replaceRange.start, replaceRange.end, result);
                          _bodyCtrl.value = TextEditingValue(
                            text: text,
                            selection: TextSelection.collapsed(
                                offset: replaceRange.start + result.length),
                          );
                        } else {
                          _bodyCtrl.value = TextEditingValue(
                            text: result,
                            selection: TextSelection.collapsed(
                                offset: result.length),
                          );
                        }
                        if (mounted) {
                          MakawToast.success(context, 'Applied');
                        }
                      },
                      child: const Text('Apply'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _confirmDiscard() async {
    final discard = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _c.popupBg,
        title: Text('Discard changes?',
            style: TextStyle(color: _c.textPrimary, fontSize: 16)),
        content: Text('This note has unsaved edits.',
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
    if (discard == true && mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final isExisting = _currentPath != null;
    final ext = isExisting
        ? p.extension(_currentPath!).replaceFirst('.', '').toUpperCase()
        : widget.kind.extension.toUpperCase();
    final canExport = isExisting
        ? const {'.md', '.markdown', '.txt'}
            .contains(p.extension(_currentPath!).toLowerCase())
        : widget.kind == FolioCreateKind.note ||
            widget.kind == FolioCreateKind.text;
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
            onPressed: () => Navigator.of(context).maybePop(),
          ),
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                isExisting ? 'Edit in ${MakawBrand.jot}' : 'New ${MakawBrand.jot} Note',
                style: TextStyle(
                    color: _c.textPrimary,
                    fontSize: 16,
                    fontWeight: FontWeight.w700),
              ),
              Text(
                _dirty ? 'Unsaved changes · .$ext' : '.$ext',
                style: TextStyle(color: _c.textMuted, fontSize: 11),
              ),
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
            else if (_aiBusy)
              const Padding(
                padding: EdgeInsets.all(14),
                child: SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              )
            else
              ...[
                IconButton(
                  icon: Icon(Icons.check_rounded, color: _c.textPrimary),
                  tooltip: 'Save note',
                  onPressed: _save,
                ),
                PopupMenuButton<String>(
                  color: _c.popupBg,
                  tooltip: 'More actions',
                  onSelected: (value) {
                    if (value == 'saveAs') {
                      _saveAs();
                    } else if (value == 'exportDocx') {
                      _export(DocumentExportFormat.docx);
                    } else if (value == 'exportHtml') {
                      _export(DocumentExportFormat.html);
                    } else if (value == 'aiSummarize') {
                      _runAiTransform(AiTransformKind.summarize);
                    } else if (value == 'aiShorten') {
                      _runAiTransform(AiTransformKind.shorten);
                    } else if (value == 'aiHumanize') {
                      _runAiTransform(AiTransformKind.humanize);
                    } else if (value == 'aiProofread') {
                      _runAiTransform(AiTransformKind.proofread);
                    }
                  },
                  itemBuilder: (_) => [
                    PopupMenuItem(
                      value: 'saveAs',
                      child: Text('Save As…',
                          style: TextStyle(color: _c.textPrimary)),
                    ),
                    if (canExport) ...[
                      PopupMenuItem(
                        value: 'exportDocx',
                        child: Text('Export DOCX…',
                            style: TextStyle(color: _c.textPrimary)),
                      ),
                      PopupMenuItem(
                        value: 'exportHtml',
                        child: Text('Export HTML…',
                            style: TextStyle(color: _c.textPrimary)),
                      ),
                    ],
                    PopupMenuItem(
                      value: 'aiSummarize',
                      enabled: !_aiBusy,
                      child: Text('AI: Summarize',
                          style: TextStyle(color: _c.textPrimary)),
                    ),
                    PopupMenuItem(
                      value: 'aiShorten',
                      enabled: !_aiBusy,
                      child: Text('AI: Shorten',
                          style: TextStyle(color: _c.textPrimary)),
                    ),
                    PopupMenuItem(
                      value: 'aiHumanize',
                      enabled: !_aiBusy,
                      child: Text('AI: Humanize',
                          style: TextStyle(color: _c.textPrimary)),
                    ),
                    PopupMenuItem(
                      value: 'aiProofread',
                      enabled: !_aiBusy,
                      child: Text('AI: Proofread',
                          style: TextStyle(color: _c.textPrimary)),
                    ),
                  ],
                ),
              ],
          ],
        ),
        body: _loadError != null
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.error_outline_rounded,
                          color: _c.textMuted, size: 40),
                      const SizedBox(height: 12),
                      Text('Could not open this file.',
                          style: TextStyle(
                              color: _c.textPrimary,
                              fontSize: 15,
                              fontWeight: FontWeight.w700)),
                      const SizedBox(height: 6),
                      Text(_loadError!,
                          textAlign: TextAlign.center,
                          style: TextStyle(color: _c.textMuted, fontSize: 12)),
                    ],
                  ),
                ),
              )
            : Padding(
                padding: const EdgeInsets.fromLTRB(18, 10, 18, 12),
                child: Column(
                  children: [
                    TextField(
                      key: const Key('jot-title-field'),
                      controller: _titleCtrl,
                      style: TextStyle(
                          color: _c.textPrimary,
                          fontSize: 19,
                          fontWeight: FontWeight.w700),
                      decoration: InputDecoration(
                        hintText: widget.kind.defaultStem,
                        hintStyle: TextStyle(color: _c.textMuted),
                        border: InputBorder.none,
                      ),
                    ),
                    Divider(color: _c.border, height: 1),
                    const SizedBox(height: 6),
                    Expanded(
                      child: TextField(
                        key: const Key('jot-body-field'),
                        controller: _bodyCtrl,
                        expands: true,
                        maxLines: null,
                        minLines: null,
                        textAlignVertical: TextAlignVertical.top,
                        style: TextStyle(
                            color: _c.textPrimary, fontSize: 15, height: 1.45),
                        decoration: InputDecoration(
                          hintText: 'Start writing…',
                          hintStyle: TextStyle(color: _c.textMuted),
                          border: InputBorder.none,
                        ),
                        onChanged: (_) => setState(() {}),
                      ),
                    ),
                    Align(
                      alignment: Alignment.centerRight,
                      child: Text(
                        '${_wordCount(_bodyCtrl.text)} words',
                        style: TextStyle(color: _c.textMuted, fontSize: 11),
                      ),
                    ),
                  ],
                ),
              ),
      ),
    );
  }
}
