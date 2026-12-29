import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../../../app/providers/service_providers.dart';
import '../../../../core/platform/file_exclusion_filter.dart';
import '../../../../core/theme/makaw_theme.dart';
import '../../../../core/ui/makaw_toast.dart';
import '../../data/services/document_ai_transform_service.dart';
import '../../data/services/document_creation_service.dart';
import '../../data/services/document_export_service.dart';
import '../../data/services/document_state_service.dart';
import '../../data/services/file_action_service.dart';
import '../../data/services/office_document_writers.dart';
import '../../domain/document_creation_policy.dart';
import '../../domain/file_action_contract.dart';

/// Block kinds in the Docs Pro structured editor. Serialization goes
/// through the app's markdown-lite model (the same subset
/// [DocumentExportService] writes to DOCX and [OfficeDocumentWriters]
/// reads back), so DOCX and Markdown documents share one editing surface.
enum DocsProBlockKind {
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
  table,
  image,
}

extension DocsProBlockKindX on DocsProBlockKind {
  String get label => switch (this) {
        DocsProBlockKind.heading1 => 'Heading 1',
        DocsProBlockKind.heading2 => 'Heading 2',
        DocsProBlockKind.heading3 => 'Heading 3',
        DocsProBlockKind.paragraph => 'Paragraph',
        DocsProBlockKind.bullet => 'Bullet',
        DocsProBlockKind.numbered => 'Numbered',
        DocsProBlockKind.quote => 'Quote',
        DocsProBlockKind.code => 'Code',
        DocsProBlockKind.equation => 'Equation',
        DocsProBlockKind.hr => 'Divider',
        DocsProBlockKind.table => 'Table',
        DocsProBlockKind.image => 'Image',
      };
}

/// One editable block (plain data; the page wraps text in controllers).
class DocsProBlock {
  DocsProBlockKind kind;
  String text;
  DocsProBlock(this.kind, this.text);
}

/// Formats a citation in APA 7th, MLA 9th, or Chicago style from loose
/// fields. Missing fields degrade gracefully (no fabricated DOIs/URLs).
String formatDocsProCitation({
  required String style,
  required String author,
  required String year,
  required String title,
  required String source,
}) {
  final a = author.trim();
  final y = year.trim();
  final t = title.trim().replaceAll(RegExp(r'\.$'), '');
  final s = source.trim().replaceAll(RegExp(r'\.$'), '');
  String joinParts(List<String> parts) =>
      parts.where((p) => p.isNotEmpty).join(' ');
  final aNoDot = a.replaceAll(RegExp(r'\.$'), '');
  switch (style) {
    case 'MLA':
      final parts = <String>[
        if (aNoDot.isNotEmpty) '$aNoDot.',
        if (t.isNotEmpty) '"$t."',
        if (s.isNotEmpty) '$s,',
        if (y.isNotEmpty) '$y.',
      ];
      return joinParts(parts).trim();
    case 'Chicago':
      final parts = <String>[
        if (aNoDot.isNotEmpty) '$aNoDot.',
        if (y.isNotEmpty) '$y.',
        if (t.isNotEmpty) '"$t."',
        if (s.isNotEmpty) '$s.',
      ];
      return joinParts(parts).trim();
    default: // APA
      final authorYear = [
        if (a.isNotEmpty) a,
        if (y.isNotEmpty) '($y)',
      ].join(' ');
      final parts = <String>[
        if (authorYear.isNotEmpty) '$authorYear.',
        if (t.isNotEmpty) '$t.',
        if (s.isNotEmpty) '$s.',
      ];
      return joinParts(parts).trim();
  }
}

/// Parses markdown-lite into Docs Pro blocks.
List<DocsProBlock> docsProParseBlocks(String markdown) {
  final lines = markdown.replaceAll('\r\n', '\n').split('\n');
  final blocks = <DocsProBlock>[];
  final para = StringBuffer();
  void flushPara() {
    final t = para.toString().trim();
    if (t.isNotEmpty) blocks.add(DocsProBlock(DocsProBlockKind.paragraph, t));
    para.clear();
  }

  var i = 0;
  while (i < lines.length) {
    final line = lines[i];
    final trimmed = line.trim();
    if (trimmed.startsWith('```')) {
      flushPara();
      final buf = StringBuffer();
      i++;
      while (i < lines.length && !lines[i].trim().startsWith('```')) {
        buf.writeln(lines[i]);
        i++;
      }
      blocks.add(DocsProBlock(DocsProBlockKind.code, buf.toString().trimRight()));
      i++;
      continue;
    }
    if (trimmed.startsWith(r'$$')) {
      flushPara();
      final buf = StringBuffer();
      final first = trimmed.substring(2).trim();
      if (first.isNotEmpty && !first.startsWith(r'$$')) buf.writeln(first);
      i++;
      while (i < lines.length && !lines[i].trim().startsWith(r'$$')) {
        buf.writeln(lines[i]);
        i++;
      }
      blocks.add(
          DocsProBlock(DocsProBlockKind.equation, buf.toString().trim()));
      i++;
      continue;
    }
    if (trimmed.isEmpty) {
      flushPara();
      i++;
      continue;
    }
    // Table: header row followed by a |---| separator row.
    if (trimmed.startsWith('|') &&
        i + 1 < lines.length &&
        RegExp(r'^\s*\|[\s:|-]+\|\s*$').hasMatch(lines[i + 1]) &&
        lines[i + 1].contains('-')) {
      flushPara();
      final buf = StringBuffer();
      while (i < lines.length && lines[i].trim().startsWith('|')) {
        buf.writeln(lines[i].trim());
        i++;
      }
      blocks.add(
          DocsProBlock(DocsProBlockKind.table, buf.toString().trimRight()));
      continue;
    }
    final imageMatch = RegExp(r'^!\[([^\]]*)\]\(([^)]+)\)').firstMatch(trimmed);
    if (imageMatch != null) {
      flushPara();
      blocks.add(DocsProBlock(DocsProBlockKind.image, imageMatch.group(2)!));
      i++;
      continue;
    }
    if (trimmed == '---' || trimmed == '***' || trimmed == '___') {
      flushPara();
      blocks.add(DocsProBlock(DocsProBlockKind.hr, ''));
      i++;
      continue;
    }
    if (trimmed.startsWith('###')) {
      flushPara();
      blocks.add(DocsProBlock(
          DocsProBlockKind.heading3, trimmed.replaceFirst(RegExp(r'^#+\s*'), '')));
      i++;
      continue;
    }
    if (trimmed.startsWith('##')) {
      flushPara();
      blocks.add(DocsProBlock(
          DocsProBlockKind.heading2, trimmed.replaceFirst(RegExp(r'^#+\s*'), '')));
      i++;
      continue;
    }
    if (trimmed.startsWith('#')) {
      flushPara();
      blocks.add(DocsProBlock(
          DocsProBlockKind.heading1, trimmed.replaceFirst(RegExp(r'^#+\s*'), '')));
      i++;
      continue;
    }
    if (trimmed.startsWith('>')) {
      flushPara();
      final buf = StringBuffer();
      while (i < lines.length && lines[i].trim().startsWith('>')) {
        if (buf.isNotEmpty) buf.write(' ');
        buf.write(lines[i].trim().replaceFirst(RegExp(r'^>\s?'), ''));
        i++;
      }
      blocks.add(DocsProBlock(DocsProBlockKind.quote, buf.toString().trim()));
      continue;
    }
    if (trimmed.startsWith('- ') || trimmed.startsWith('* ')) {
      flushPara();
      blocks.add(DocsProBlock(
          DocsProBlockKind.bullet, trimmed.substring(2).trim()));
      i++;
      continue;
    }
    final numbered = RegExp(r'^\d+\.\s+(.*)$').firstMatch(trimmed);
    if (numbered != null) {
      flushPara();
      blocks.add(DocsProBlock(DocsProBlockKind.numbered, numbered.group(1)!));
      i++;
      continue;
    }
    if (para.isNotEmpty) para.write(' ');
    para.write(trimmed);
    i++;
  }
  flushPara();
  return blocks;
}

/// Serializes Docs Pro blocks back to markdown-lite.
String docsProSerializeBlocks(List<DocsProBlock> blocks) {
  final out = <String>[];
  var numberedRun = 0;
  for (final b in blocks) {
    final t = b.text.trim();
    switch (b.kind) {
      case DocsProBlockKind.heading1:
        numberedRun = 0;
        if (t.isNotEmpty) out.add('# $t');
      case DocsProBlockKind.heading2:
        numberedRun = 0;
        if (t.isNotEmpty) out.add('## $t');
      case DocsProBlockKind.heading3:
        numberedRun = 0;
        if (t.isNotEmpty) out.add('### $t');
      case DocsProBlockKind.paragraph:
        numberedRun = 0;
        if (t.isNotEmpty) out.add(t);
      case DocsProBlockKind.bullet:
        numberedRun = 0;
        if (t.isNotEmpty) out.add('- $t');
      case DocsProBlockKind.numbered:
        numberedRun++;
        if (t.isNotEmpty) out.add('$numberedRun. $t');
      case DocsProBlockKind.quote:
        numberedRun = 0;
        if (t.isNotEmpty) out.add('> $t');
      case DocsProBlockKind.code:
        numberedRun = 0;
        out.add('```\n$t\n```');
      case DocsProBlockKind.equation:
        numberedRun = 0;
        out.add('\$\$\n$t\n\$\$');
      case DocsProBlockKind.hr:
        numberedRun = 0;
        out.add('---');
      case DocsProBlockKind.table:
        numberedRun = 0;
        if (t.isNotEmpty) out.add(t);
      case DocsProBlockKind.image:
        numberedRun = 0;
        if (t.isNotEmpty) out.add('![]($t)');
    }
  }
  return out.join('\n\n');
}

/// Docs Pro — the full-featured document editor for `.docx` and Markdown
/// (Android counterpart of Windows Docs Pro / Docs Studio). Documents are
/// edited as structured blocks (headings, lists, quotes, code, equations,
/// tables, images) with a formatting toolbar, undo/redo, scholarly
/// skeleton, AI transforms and DOCX/Markdown/HTML output. Sheets and
/// Slides keep their dedicated editors.
class DocsProEditorPage extends ConsumerStatefulWidget {
  final String filePath;
  final DocumentAiTransformService? aiService;

  const DocsProEditorPage.existing(
    this.filePath, {
    super.key,
    this.aiService,
  });

  @override
  ConsumerState<DocsProEditorPage> createState() => _DocsProEditorPageState();
}

class _BlockState {
  _BlockState(this.kind, String text)
      : controller = TextEditingController(text: text);
  DocsProBlockKind kind;
  final TextEditingController controller;
  void dispose() => controller.dispose();
}

class _DocsProEditorPageState extends ConsumerState<DocsProEditorPage> {
  static const _accent = Color(0xFF60A5FA);

  late String _currentPath;
  final TextEditingController _titleCtrl = TextEditingController();
  final List<_BlockState> _blocks = [];
  final List<String> _undoStack = [];
  final List<String> _redoStack = [];
  int _focused = -1;
  bool _dirty = false;
  bool _saving = false;
  bool _aiBusy = false;
  bool _initializing = true;
  String? _error;
  late final DocumentAiTransformService _ai =
      widget.aiService ?? DocumentAiTransformService();

  MakawColors get _c => MakawColors.of(context);
  bool get _isDocx =>
      p.extension(_currentPath).toLowerCase() == '.docx';
  bool get _isMarkdownLike => ['.md', '.markdown'].contains(
        p.extension(_currentPath).toLowerCase(),
      );

  @override
  void initState() {
    super.initState();
    _currentPath = widget.filePath;
    _loadSync();
    _initializing = false;
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    for (final b in _blocks) {
      b.dispose();
    }
    super.dispose();
  }

  void _loadSync() {
    try {
      final file = File(widget.filePath);
      if (!_isDocx && !_isMarkdownLike) {
        _error =
            'Docs Pro edits Word (.docx) and Markdown documents. Use Sheets for spreadsheets and Slides for presentations.';
        _titleCtrl.text = p.basenameWithoutExtension(widget.filePath);
        return;
      }
      _titleCtrl.text = p.basenameWithoutExtension(widget.filePath);
      final markdown = _isDocx
          ? OfficeDocumentWriters.docxToMarkdown(file.readAsBytesSync())
          : file.readAsStringSync();
      _setBlocksFromMarkdown(markdown, notify: false);
      if (_blocks.isEmpty) {
        _blocks.add(_BlockState(DocsProBlockKind.paragraph, ''));
      }
    } catch (e) {
      _error = 'Could not open this document: $e';
    }
  }

  void _setBlocksFromMarkdown(String markdown, {bool notify = true}) {
    for (final b in _blocks) {
      b.dispose();
    }
    _blocks.clear();
    for (final b in docsProParseBlocks(markdown)) {
      _blocks.add(_BlockState(b.kind, b.text));
    }
    if (notify && mounted) setState(() {});
  }

  List<DocsProBlock> _currentBlocks() => [
        for (final b in _blocks)
          DocsProBlock(b.kind, b.controller.text),
      ];

  String _serialize() => docsProSerializeBlocks(_currentBlocks());

  void _markDirty() {
    if (_initializing || _dirty) return;
    if (mounted) setState(() => _dirty = true);
  }

  void _snapshot() {
    _undoStack.add(_serialize());
    if (_undoStack.length > 50) _undoStack.removeAt(0);
    _redoStack.clear();
  }

  void _undo() {
    if (_undoStack.isEmpty) return;
    _redoStack.add(_serialize());
    _setBlocksFromMarkdown(_undoStack.removeLast());
    _markDirty();
  }

  void _redo() {
    if (_redoStack.isEmpty) return;
    _undoStack.add(_serialize());
    _setBlocksFromMarkdown(_redoStack.removeLast());
    _markDirty();
  }

  _BlockState _newBlock(DocsProBlockKind kind) =>
      _BlockState(kind, kind == DocsProBlockKind.table ? '| Column | Column |\n| --- | --- |\n|  |  |' : '');

  void _insertBlock(DocsProBlockKind kind) {
    _snapshot();
    final at = _focused >= 0 ? _focused + 1 : _blocks.length;
    setState(() {
      _blocks.insert(at.clamp(0, _blocks.length), _newBlock(kind));
      _focused = at;
      _dirty = true;
    });
  }

  void _deleteBlock(int index) {
    if (index < 0 || index >= _blocks.length) return;
    _snapshot();
    setState(() {
      _blocks.removeAt(index).dispose();
      if (_blocks.isEmpty) {
        _blocks.add(_BlockState(DocsProBlockKind.paragraph, ''));
      }
      _focused = _focused.clamp(0, _blocks.length - 1);
      _dirty = true;
    });
  }

  void _moveBlock(int index, int delta) {
    final target = index + delta;
    if (target < 0 || target >= _blocks.length) return;
    _snapshot();
    setState(() {
      final b = _blocks.removeAt(index);
      _blocks.insert(target, b);
      _focused = target;
      _dirty = true;
    });
  }

  void _wrapSelection(String before, String after) {
    if (_focused < 0 || _focused >= _blocks.length) return;
    final ctrl = _blocks[_focused].controller;
    final sel = ctrl.selection;
    _snapshot();
    final text = ctrl.text;
    final start = sel.isValid ? sel.start : 0;
    final end = sel.isValid ? sel.end : text.length;
    final selected = (start >= 0 && end > start)
        ? text.substring(start, end)
        : text;
    final replacement = '$before$selected$after';
    ctrl.value = TextEditingValue(
      text: text.replaceRange(
        start >= 0 && end > start ? start : 0,
        end > start ? end : text.length,
        replacement,
      ),
      selection: TextSelection(
        baseOffset: (start >= 0 && end > start ? start : 0) + before.length,
        extentOffset:
            (start >= 0 && end > start ? start : 0) + before.length + selected.length,
      ),
    );
    setState(() => _dirty = true);
  }

  Future<void> _insertLink() async {
    final url = await _promptText('Insert link', 'https://…');
    if (url == null || url.trim().isEmpty || !mounted) return;
    _wrapSelection('[', '](${url.trim()})');
  }

  Future<String?> _promptText(String title, String hint) async {
    final ctrl = TextEditingController();
    final res = await showDialog<String>(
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
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text),
            child: const Text('Insert'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    return res;
  }

  Future<void> _insertImage({_BlockState? target}) async {
    final res = await FilePicker.platform.pickFiles(type: FileType.image);
    final path = res?.files.isNotEmpty == true ? res!.files.first.path : null;
    if (path == null || path.isEmpty || !mounted) return;
    _snapshot();
    setState(() {
      if (target != null) {
        target.controller.text = path;
      } else {
        final b = _BlockState(DocsProBlockKind.image, path);
        _blocks.insert((_focused + 1).clamp(0, _blocks.length), b);
      }
      _dirty = true;
    });
  }

  Future<void> _insertCitation() async {
    final authorCtrl = TextEditingController();
    final yearCtrl = TextEditingController(
        text: DateTime.now().year.toString());
    final titleCtrl = TextEditingController();
    final sourceCtrl = TextEditingController();
    var style = 'APA';
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) => AlertDialog(
          backgroundColor: _c.popupBg,
          title: Text('Insert citation',
              style: TextStyle(color: _c.textPrimary, fontSize: 16)),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<String>(
                  value: style,
                  decoration: const InputDecoration(labelText: 'Style'),
                  items: const [
                    DropdownMenuItem(value: 'APA', child: Text('APA 7th')),
                    DropdownMenuItem(value: 'MLA', child: Text('MLA 9th')),
                    DropdownMenuItem(
                        value: 'Chicago', child: Text('Chicago')),
                  ],
                  onChanged: (v) => setDlgState(() => style = v ?? 'APA'),
                ),
                TextField(
                  controller: authorCtrl,
                  decoration: const InputDecoration(
                      labelText: 'Author (e.g. Smith, J. A.)'),
                ),
                TextField(
                  controller: yearCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'Year'),
                ),
                TextField(
                  controller: titleCtrl,
                  decoration: const InputDecoration(labelText: 'Title'),
                ),
                TextField(
                  controller: sourceCtrl,
                  decoration:
                      const InputDecoration(labelText: 'Source / journal'),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(
                ctx,
                formatDocsProCitation(
                  style: style,
                  author: authorCtrl.text,
                  year: yearCtrl.text,
                  title: titleCtrl.text,
                  source: sourceCtrl.text,
                ),
              ),
              child: const Text('Insert'),
            ),
          ],
        ),
      ),
    );
    if (result == null || result.trim().isEmpty || !mounted) return;
    _snapshot();
    setState(() {
      // Ensure a References section exists at the end of the document.
      final hasRefs = _blocks.any((b) =>
          b.kind == DocsProBlockKind.heading1 &&
          b.controller.text.trim().toLowerCase().startsWith('references'));
      if (!hasRefs) {
        _blocks.add(_BlockState(DocsProBlockKind.heading1, 'References'));
      }
      final cite =
          _BlockState(DocsProBlockKind.bullet, result.trim());
      final at = _focused >= 0 ? _focused + 1 : _blocks.length;
      _blocks.insert(at.clamp(0, _blocks.length), cite);
      _focused = at;
      _dirty = true;
    });
    _toast('Citation inserted into References');
  }

  void _insertScholarlySkeleton() {
    _snapshot();
    final skeleton = <DocsProBlock>[
      DocsProBlock(DocsProBlockKind.heading1, 'Abstract'),
      DocsProBlock(DocsProBlockKind.paragraph,
          'Summarize the purpose, method, key findings and conclusion of this work (150–250 words).'),
      DocsProBlock(DocsProBlockKind.heading1, 'Keywords'),
      DocsProBlock(DocsProBlockKind.paragraph, 'keyword one; keyword two; keyword three'),
      DocsProBlock(DocsProBlockKind.heading1, '1. Introduction'),
      DocsProBlock(DocsProBlockKind.paragraph, 'Introduce the topic, research question and why it matters.'),
      DocsProBlock(DocsProBlockKind.heading1, 'References'),
      DocsProBlock(DocsProBlockKind.paragraph, 'List cited sources in APA style, one per line as Bullets.'),
    ];
    setState(() {
      _blocks.addAll(skeleton.map((b) => _BlockState(b.kind, b.text)));
      _dirty = true;
    });
    _toast('Scholarly skeleton added');
  }

  Future<void> _runAi(AiTransformKind kind) async {
    if (_aiBusy) return;
    if (_focused < 0 || _focused >= _blocks.length) {
      _toast('Tap a block first, then run AI on it');
      return;
    }
    final source = _blocks[_focused].controller.text.trim();
    if (source.isEmpty) {
      _toast('That block is empty');
      return;
    }
    setState(() => _aiBusy = true);
    try {
      final result = await _ai.transform(kind, source);
      if (!mounted) return;
      final apply = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: _c.popupBg,
          title: Text('AI ${kind.label}',
              style: TextStyle(color: _c.textPrimary, fontSize: 16)),
          content: SingleChildScrollView(
            child: Text(result, style: TextStyle(color: _c.textSecondary)),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Apply'),
            ),
          ],
        ),
      );
      if (apply == true && mounted) {
        _snapshot();
        setState(() {
          _blocks[_focused].controller.text = result;
          _dirty = true;
        });
      }
    } catch (e) {
      if (mounted) {
        _toast(e is StateError ? e.message : '$e');
      }
    } finally {
      if (mounted) setState(() => _aiBusy = false);
    }
  }

  Future<void> _save({bool popOnSave = true}) async {
    if (_saving || _error != null) return;
    setState(() => _saving = true);
    try {
      final original = _currentPath;
      final markdown = _serialize();
      final title = _titleCtrl.text.trim();
      if (_isDocx) {
        File(original).writeAsBytesSync(
          OfficeDocumentWriters.buildDocxBytes(title: title, body: markdown),
          flush: true,
        );
      } else {
        File(original).writeAsStringSync(markdown, flush: true);
      }
      var savedPath = original;
      final wantedStem = sanitizeEntryStem(title);
      final currentStem = p.basenameWithoutExtension(original);
      if (wantedStem.isNotEmpty && wantedStem != currentStem) {
        final newName = '$wantedStem${p.extension(original)}';
        final ren = await FileActionService.renameItem(original, newName);
        if (ren.success && ren.destinationPath != null) {
          savedPath = ren.destinationPath!;
          _currentPath = savedPath;
          await DocumentStateService.rekeyPath(original, savedPath);
          final svc = ref.read(documentServiceProvider);
          if (svc != null) {
            await svc.remapFavoritePath(original, savedPath);
          }
        } else if (!ren.skipped && mounted) {
          _toast(ren.error ?? 'Saved, but rename failed.');
        }
      }
      if (!mounted) return;
      setState(() => _dirty = false);
      if (popOnSave) {
        Navigator.of(context).pop(savedPath);
      } else {
        _toast('Saved ${p.basename(savedPath)}');
      }
    } catch (e) {
      if (mounted) _toast('Save failed: $e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _saveAs() async {
    final format = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _c.popupBg,
        title: Text('Save As', style: TextStyle(color: _c.textPrimary, fontSize: 16)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final opt in [
              ('docx', 'Word document (.docx)'),
              ('md', 'Markdown (.md)'),
              ('html', 'Web page (.html)'),
            ])
              ListTile(
                title: Text(opt.$2, style: TextStyle(color: _c.textPrimary)),
                onTap: () => Navigator.pop(ctx, opt.$1),
              ),
          ],
        ),
      ),
    );
    if (format == null || !mounted) return;
    final name = await _promptText('Save As', 'File name');
    if (name == null || name.trim().isEmpty || !mounted) return;
    final stem = sanitizeEntryStem(name);
    if (stem.isEmpty) {
      _toast('Enter a valid name.');
      return;
    }
    final dir = p.dirname(_currentPath);
    final probe = p.join(dir, '$stem.$format');
    if (FileExclusionFilter.shouldExclude(probe)) {
      _toast('That name is blocked by Makaw safety filters.');
      return;
    }
    try {
      final markdown = _serialize();
      final FileActionItemResult res;
      if (format == 'docx') {
        res = await DocumentCreationService.createEntry(
          dirPath: dir,
          kind: FolioCreateKind.document,
          rawName: stem,
          content: markdown,
          bytes: OfficeDocumentWriters.buildDocxBytes(
            title: _titleCtrl.text.trim(),
            body: markdown,
          ),
        );
      } else if (format == 'html') {
        res = await DocumentCreationService.createEntry(
          dirPath: dir,
          kind: FolioCreateKind.webPage,
          rawName: stem,
          content: DocumentExportService.buildHtml(
            markdown: markdown,
            baseDir: dir,
            title: _titleCtrl.text.trim(),
          ),
        );
      } else {
        res = await DocumentCreationService.createEntry(
          dirPath: dir,
          kind: FolioCreateKind.note,
          rawName: stem,
          content: markdown,
        );
      }
      if (!mounted) return;
      if (res.success && res.destinationPath != null) {
        if (format == 'html') {
          _toast('Exported as ${p.basename(res.destinationPath!)}');
        } else {
          setState(() {
            _currentPath = res.destinationPath!;
            _titleCtrl.text = p.basenameWithoutExtension(_currentPath);
            _dirty = false;
          });
          _toast('Saved as ${p.basename(res.destinationPath!)}');
        }
      } else {
        _toast(res.error ?? 'Save As failed.');
      }
    } catch (e) {
      if (mounted) _toast('Save As failed: $e');
    }
  }

  Future<void> _confirmDiscard() async {
    final discard = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _c.popupBg,
        title: Text('Discard changes?',
            style: TextStyle(color: _c.textPrimary, fontSize: 16)),
        content: Text('This document has unsaved edits.',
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

  void _toast(String msg) => MakawToast.show(context, msg);

  int get _wordCount {
    var n = 0;
    for (final b in _blocks) {
      n += b.controller.text
          .split(RegExp(r'\s+'))
          .where((w) => w.trim().isNotEmpty)
          .length;
    }
    return n;
  }

  @override
  Widget build(BuildContext context) {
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
                'Docs Pro',
                style: TextStyle(
                    color: _c.textPrimary,
                    fontSize: 15,
                    fontWeight: FontWeight.w700),
              ),
              Text(
                _error != null
                    ? 'Cannot edit'
                    : '${p.basename(_currentPath)}${_dirty ? ' · Unsaved' : ''} · $_wordCount words',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: _c.textMuted, fontSize: 11),
              ),
            ],
          ),
          actions: [
            IconButton(
              icon: Icon(Icons.undo_rounded, color: _c.textPrimary),
              tooltip: 'Undo',
              onPressed: _undoStack.isEmpty ? null : _undo,
            ),
            IconButton(
              icon: Icon(Icons.redo_rounded, color: _c.textPrimary),
              tooltip: 'Redo',
              onPressed: _redoStack.isEmpty ? null : _redo,
            ),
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
                tooltip: 'Save document',
                onPressed: _error == null ? () => _save() : null,
              ),
            PopupMenuButton<String>(
              color: _c.popupBg,
              tooltip: 'More actions',
              onSelected: (value) {
                switch (value) {
                  case 'saveAs':
                    _saveAs();
                  case 'skeleton':
                    _insertScholarlySkeleton();
                  case 'ai_summarize':
                    _runAi(AiTransformKind.summarize);
                  case 'ai_shorten':
                    _runAi(AiTransformKind.shorten);
                  case 'ai_humanize':
                    _runAi(AiTransformKind.humanize);
                  case 'ai_proofread':
                    _runAi(AiTransformKind.proofread);
                }
              },
              itemBuilder: (_) => [
                PopupMenuItem(
                  value: 'saveAs',
                  child: Text('Save As…',
                      style: TextStyle(color: _c.textPrimary)),
                ),
                PopupMenuItem(
                  value: 'skeleton',
                  child: Text('Insert scholarly skeleton',
                      style: TextStyle(color: _c.textPrimary)),
                ),
                const PopupMenuDivider(),
                PopupMenuItem(
                  value: 'ai_summarize',
                  child: Text('AI: Summarize block',
                      style: TextStyle(color: _c.textPrimary)),
                ),
                PopupMenuItem(
                  value: 'ai_shorten',
                  child: Text('AI: Shorten block',
                      style: TextStyle(color: _c.textPrimary)),
                ),
                PopupMenuItem(
                  value: 'ai_humanize',
                  child: Text('AI: Humanize block',
                      style: TextStyle(color: _c.textPrimary)),
                ),
                PopupMenuItem(
                  value: 'ai_proofread',
                  child: Text('AI: Proofread block',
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
                      Text(_error!,
                          textAlign: TextAlign.center,
                          style: TextStyle(color: _c.textMuted, fontSize: 13)),
                    ],
                  ),
                ),
              )
            : Column(
                children: [
                  _buildToolbar(),
                  Expanded(
                    child: ListView(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
                      children: [
                        TextField(
                          controller: _titleCtrl,
                          onChanged: (_) => _markDirty(),
                          style: TextStyle(
                            color: _c.textPrimary,
                            fontSize: 24,
                            fontWeight: FontWeight.w800,
                          ),
                          decoration: InputDecoration(
                            hintText: 'Document title',
                            hintStyle: TextStyle(color: _c.textSubtle),
                            border: InputBorder.none,
                          ),
                        ),
                        Divider(color: _c.border),
                        for (var i = 0; i < _blocks.length; i++)
                          _buildBlockCard(i),
                        const SizedBox(height: 12),
                        OutlinedButton.icon(
                          onPressed: () =>
                              _insertBlock(DocsProBlockKind.paragraph),
                          icon: const Icon(Icons.add_rounded, size: 18),
                          label: const Text('Add paragraph'),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
      ),
    );
  }

  Widget _buildToolbar() {
    Widget tool(IconData icon, String tip, VoidCallback onTap) => IconButton(
          icon: Icon(icon, color: _c.textPrimary, size: 20),
          tooltip: tip,
          onPressed: onTap,
        );
    Widget textTool(String label, String tip, VoidCallback onTap) => TextButton(
          onPressed: onTap,
          style: TextButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            minimumSize: const Size(0, 36),
          ),
          child: Text(label,
              style: TextStyle(color: _c.textPrimary, fontWeight: FontWeight.w700)),
        );
    return Container(
      decoration: BoxDecoration(
        color: _c.surface,
        border: Border(bottom: BorderSide(color: _c.border)),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        child: Row(
          children: [
            tool(Icons.format_bold_rounded, 'Bold', () => _wrapSelection('**', '**')),
            tool(Icons.format_italic_rounded, 'Italic', () => _wrapSelection('*', '*')),
            tool(Icons.code_rounded, 'Inline code', () => _wrapSelection('`', '`')),
            tool(Icons.link_rounded, 'Insert link', _insertLink),
            const VerticalDivider(width: 16),
            textTool('H1', 'Heading 1', () => _insertBlock(DocsProBlockKind.heading1)),
            textTool('H2', 'Heading 2', () => _insertBlock(DocsProBlockKind.heading2)),
            textTool('H3', 'Heading 3', () => _insertBlock(DocsProBlockKind.heading3)),
            tool(Icons.format_list_bulleted_rounded, 'Bullet list',
                () => _insertBlock(DocsProBlockKind.bullet)),
            tool(Icons.format_list_numbered_rounded, 'Numbered list',
                () => _insertBlock(DocsProBlockKind.numbered)),
            tool(Icons.format_quote_rounded, 'Quote',
                () => _insertBlock(DocsProBlockKind.quote)),
            tool(Icons.code_outlined, 'Code block',
                () => _insertBlock(DocsProBlockKind.code)),
            tool(Icons.functions_rounded, 'Equation',
                () => _insertBlock(DocsProBlockKind.equation)),
            tool(Icons.table_chart_outlined, 'Table',
                () => _insertBlock(DocsProBlockKind.table)),
            tool(Icons.horizontal_rule_rounded, 'Divider',
                () => _insertBlock(DocsProBlockKind.hr)),
            tool(Icons.library_books_rounded, 'Insert citation', _insertCitation),
            tool(Icons.image_outlined, 'Insert image', _insertImage),
            if (_aiBusy)
              const Padding(
                padding: EdgeInsets.all(10),
                child: SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildBlockCard(int index) {
    final block = _blocks[index];
    final focused = _focused == index;
    TextStyle styleFor(DocsProBlockKind kind) {
      final base = TextStyle(color: _c.textPrimary, fontSize: 15, height: 1.35);
      return switch (kind) {
        DocsProBlockKind.heading1 =>
          base.copyWith(fontSize: 22, fontWeight: FontWeight.w800),
        DocsProBlockKind.heading2 =>
          base.copyWith(fontSize: 18, fontWeight: FontWeight.w700),
        DocsProBlockKind.heading3 =>
          base.copyWith(fontSize: 16, fontWeight: FontWeight.w700),
        DocsProBlockKind.quote =>
          base.copyWith(fontStyle: FontStyle.italic, color: _c.textSecondary),
        DocsProBlockKind.code ||
        DocsProBlockKind.equation ||
        DocsProBlockKind.table =>
          base.copyWith(fontFamily: 'monospace', fontSize: 13),
        _ => base,
      };
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: focused ? _c.surfaceAlt : _c.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: focused ? _accent : _c.border,
          width: focused ? 1.4 : 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              PopupMenuButton<DocsProBlockKind>(
                tooltip: 'Block type',
                color: _c.popupBg,
                initialValue: block.kind,
                onSelected: (kind) {
                  _snapshot();
                  setState(() {
                    block.kind = kind;
                    _dirty = true;
                  });
                },
                itemBuilder: (_) => [
                  for (final k in DocsProBlockKind.values)
                    PopupMenuItem(
                      value: k,
                      child: Text(k.label,
                          style: TextStyle(color: _c.textPrimary)),
                    ),
                ],
                child: Padding(
                  padding: const EdgeInsets.only(left: 10),
                  child: Chip(
                    label: Text(block.kind.label,
                        style: const TextStyle(fontSize: 11)),
                    visualDensity: VisualDensity.compact,
                  ),
                ),
              ),
              const Spacer(),
              IconButton(
                icon: Icon(Icons.arrow_upward_rounded,
                    color: _c.textMuted, size: 18),
                tooltip: 'Move up',
                onPressed: index == 0 ? null : () => _moveBlock(index, -1),
              ),
              IconButton(
                icon: Icon(Icons.arrow_downward_rounded,
                    color: _c.textMuted, size: 18),
                tooltip: 'Move down',
                onPressed: index == _blocks.length - 1
                    ? null
                    : () => _moveBlock(index, 1),
              ),
              IconButton(
                icon: Icon(Icons.delete_outline_rounded,
                    color: _c.textMuted, size: 18),
                tooltip: 'Delete block',
                onPressed: () => _deleteBlock(index),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: block.kind == DocsProBlockKind.hr
                ? Divider(color: _c.borderStrong, thickness: 1.5)
                : block.kind == DocsProBlockKind.image
                    ? _buildImageBlock(block)
                    : TextField(
                        controller: block.controller,
                        minLines: 1,
                        maxLines: block.kind == DocsProBlockKind.code ||
                                block.kind == DocsProBlockKind.table
                            ? 10
                            : 6,
                        style: styleFor(block.kind),
                        decoration: InputDecoration(
                          hintText: switch (block.kind) {
                            DocsProBlockKind.heading1 => 'Heading',
                            DocsProBlockKind.bullet => 'List item',
                            DocsProBlockKind.numbered => 'List item',
                            DocsProBlockKind.quote => 'Quote',
                            DocsProBlockKind.code => 'Code',
                            DocsProBlockKind.equation => 'LaTeX equation',
                            DocsProBlockKind.table => '| A | B |\n| --- | --- |\n|  |  |',
                            _ => 'Write here…',
                          },
                          hintStyle: TextStyle(color: _c.textSubtle),
                          border: InputBorder.none,
                          isDense: true,
                        ),
                        onTap: () {
                          if (_focused != index) {
                            setState(() => _focused = index);
                          }
                        },
                        onChanged: (_) => _markDirty(),
                      ),
          ),
        ],
      ),
    );
  }

  Widget _buildImageBlock(_BlockState block) {
    final path = block.controller.text.trim();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (path.isNotEmpty && File(path).existsSync())
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: Image.file(
              File(path),
              height: 160,
              width: double.infinity,
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => const Icon(Icons.broken_image,
                  color: Colors.white54, size: 40),
            ),
          ),
        const SizedBox(height: 6),
        Text(
          path.isEmpty ? 'No image selected' : p.basename(path),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: _c.textMuted, fontSize: 12),
        ),
        TextButton.icon(
          onPressed: () => _insertImage(target: block),
          icon: const Icon(Icons.image_outlined, size: 16),
          label: const Text('Choose image'),
        ),
      ],
    );
  }
}
