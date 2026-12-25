import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../../../../core/platform/file_exclusion_filter.dart';
import '../../../../core/theme/makaw_theme.dart';
import '../../../../core/ui/makaw_toast.dart';
import '../../../documents/data/services/file_action_service.dart';
import '../../../documents/data/services/office_document_writers.dart';
import '../../../documents/domain/document_creation_policy.dart';
import '../../data/services/delimited_sheet_codec.dart';

/// Editable grid for Sheets: delimited files (CSV/TSV) and Excel workbooks
/// (`.xlsx`) — the Sheets authoring surface (AN-PARITY-SHEETS). CSV/TSV
/// round-trip through [DelimitedSheetCodec]; XLSX loads its first worksheet
/// through [OfficeDocumentWriters.readXlsxFirstSheet] and saves back as a
/// real OOXML package (single sheet, cell text).
///
/// Tap a cell to edit inline; tap a row number or column letter for
/// insert/delete actions. Save writes the whole sheet back; Save As writes
/// a collision-safe sibling and switches editing to it. Grids over 250×48
/// cells open with a too-large notice instead of editing.
class SheetEditorPage extends StatefulWidget {
  final String filePath;

  const SheetEditorPage({super.key, required this.filePath});

  @override
  State<SheetEditorPage> createState() => _SheetEditorPageState();
}

class _SheetEditorPageState extends State<SheetEditorPage> {
  static const _maxRows = 250;
  static const _maxCols = 48;
  static const _maxBytes = 2 * 1024 * 1024;
  static const _cellW = 120.0;
  static const _cellH = 40.0;
  static const _idxW = 36.0;

  late String _currentPath;
  List<List<String>> _rows = [];
  int _colCount = 0;
  String _delimiter = ',';
  String? _sheetName;
  bool _dirty = false;
  bool _saving = false;
  bool _tooLarge = false;
  String? _error;
  ({int r, int c})? _editing;
  final TextEditingController _editCtrl = TextEditingController();

  MakawColors get _c => MakawColors.of(context);

  @override
  void initState() {
    super.initState();
    _currentPath = widget.filePath;
    _loadSync();
  }

  @override
  void dispose() {
    _editCtrl.dispose();
    super.dispose();
  }

  void _loadSync() {
    try {
      final bytes = File(widget.filePath).readAsBytesSync();
      final ext = p.extension(widget.filePath).toLowerCase();
      List<List<String>> decoded;
      if (ext == '.xlsx') {
        final sheet = OfficeDocumentWriters.readXlsxFirstSheet(bytes);
        if (sheet == null) {
          _error = 'Could not read this workbook. Open it in a spreadsheet '
              'app or export a readable copy.';
          return;
        }
        _sheetName = sheet.name;
        _delimiter = ',';
        decoded = sheet.rows;
      } else {
        if (bytes.length > _maxBytes) {
          _tooLarge = true;
          return;
        }
        var raw = utf8.decode(bytes, allowMalformed: true);
        final bom = String.fromCharCode(0xFEFF);
        if (raw.startsWith(bom)) raw = raw.substring(1);
        _delimiter = ext == '.tsv'
            ? String.fromCharCode(9)
            : DelimitedSheetCodec.detectDelimiter(raw);
        decoded = DelimitedSheetCodec.decode(raw, delimiter: _delimiter);
      }
      _colCount = decoded.fold<int>(0, (m, r) => r.length > m ? r.length : m);
      _rows = decoded
          .map((r) => [...r, ...List<String>.filled(_colCount - r.length, '')])
          .toList();
      if (_rows.length > _maxRows || _colCount > _maxCols) {
        _tooLarge = true;
      }
      if (_rows.isEmpty) {
        _rows = [
          ['']
        ];
        _colCount = 1;
      }
    } catch (e) {
      _error = '$e';
    }
  }

  /// Writes [_rows] back to [path] in the format its extension names.
  void _writeRowsTo(String path) {
    if (p.extension(path).toLowerCase() == '.xlsx') {
      final sheetName = _sheetName ??
          p.basenameWithoutExtension(path);
      final bytes = OfficeDocumentWriters.buildXlsxBytes(
        rows: _rows,
        sheetName: sheetName,
      );
      File(path).writeAsBytesSync(bytes, flush: true);
    } else {
      final encoded = DelimitedSheetCodec.encode(_rows, delimiter: _delimiter);
      File(path).writeAsStringSync(encoded, flush: true);
    }
  }

  String get _dims => '${_rows.length} rows × $_colCount cols';

  String _colName(int i) {
    var n = i + 1;
    var s = '';
    while (n > 0) {
      n--;
      s = String.fromCharCode(65 + (n % 26)) + s;
      n ~/= 26;
    }
    return s;
  }

  void _commitEdit() {
    final e = _editing;
    if (e == null) return;
    final v = _editCtrl.text;
    if (_rows[e.r][e.c] != v) {
      _rows[e.r][e.c] = v;
      _dirty = true;
    }
    _editing = null;
  }

  void _beginEdit(int r, int c) {
    _commitEdit();
    _editing = (r: r, c: c);
    _editCtrl.text = _rows[r][c];
    _editCtrl.selection = TextSelection(
      baseOffset: 0,
      extentOffset: _editCtrl.text.length,
    );
    setState(() {});
  }

  void _insertRowAt(int index) {
    _rows.insert(index, List<String>.filled(_colCount, ''));
    _dirty = true;
    setState(() {});
  }

  void _deleteRow(int index) {
    if (_rows.length <= 1) {
      _rows[0] = List<String>.filled(_colCount, '');
    } else {
      _rows.removeAt(index);
    }
    _editing = null;
    _dirty = true;
    setState(() {});
  }

  void _insertColAt(int index) {
    for (final row in _rows) {
      row.insert(index, '');
    }
    _colCount++;
    _dirty = true;
    setState(() {});
  }

  void _deleteCol(int index) {
    if (_colCount <= 1) return;
    for (final row in _rows) {
      row.removeAt(index);
    }
    _colCount--;
    _editing = null;
    _dirty = true;
    setState(() {});
  }

  Future<String?> _promptName({
    required String title,
    required String hint,
    String confirmLabel = 'Save As',
    required String initial,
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

  Future<void> _save() async {
    _commitEdit();
    if (_saving) return;
    setState(() => _saving = true);
    try {
      _writeRowsTo(_currentPath);
      if (!mounted) return;
      setState(() => _dirty = false);
      MakawToast.success(context, 'Saved');
    } catch (e) {
      if (mounted) MakawToast.error(context, 'Save failed: $e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _saveAs(String initialStem) async {
    _commitEdit();
    if (mounted) setState(() {});
    final name = await _promptName(
      title: 'Save As',
      hint: 'File name',
      initial: initialStem,
    );
    if (name == null || !mounted) return;
    final stem = sanitizeEntryStem(name);
    if (stem.isEmpty) {
      MakawToast.error(context, 'Enter a valid name.');
      return;
    }
    final ext = p.extension(_currentPath);
    final dir = p.dirname(_currentPath);
    final fileName = '$stem$ext';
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
      _writeRowsTo(dest);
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
        content: Text('This sheet has unsaved edits.',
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

  void _handleBack() {
    _commitEdit();
    if (!mounted) return;
    setState(() {});
    if (!_dirty) {
      Navigator.of(context).pop(_currentPath);
    } else {
      _confirmDiscard();
    }
  }

  void _showActions(String title, List<Widget> tiles) {
    showModalBottomSheet(
      context: context,
      backgroundColor: _c.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text(title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      color: _c.textPrimary, fontWeight: FontWeight.w700)),
            ),
            Divider(color: _c.border, height: 1),
            ...tiles,
          ],
        ),
      ),
    );
  }

  Widget _actionTile(
    BuildContext sheetCtx, {
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    bool danger = false,
  }) {
    return ListTile(
      dense: true,
      leading: Icon(icon, color: danger ? Colors.redAccent : _c.textSecondary),
      title: Text(label,
          style: TextStyle(color: danger ? Colors.redAccent : _c.textPrimary)),
      onTap: () {
        Navigator.of(sheetCtx).pop();
        onTap();
      },
    );
  }

  void _rowActions(int r) {
    _showActions('Row ${r + 1}', [
      _actionTile(
        context,
        icon: Icons.arrow_upward_rounded,
        label: 'Insert row above',
        onTap: () => _insertRowAt(r),
      ),
      _actionTile(
        context,
        icon: Icons.arrow_downward_rounded,
        label: 'Insert row below',
        onTap: () => _insertRowAt(r + 1),
      ),
      _actionTile(
        context,
        icon: Icons.delete_outline_rounded,
        label: 'Delete row',
        danger: true,
        onTap: () => _deleteRow(r),
      ),
    ]);
  }

  void _colActions(int c) {
    _showActions('Column ${_colName(c)}', [
      _actionTile(
        context,
        icon: Icons.arrow_back_rounded,
        label: 'Insert column left',
        onTap: () => _insertColAt(c),
      ),
      _actionTile(
        context,
        icon: Icons.arrow_forward_rounded,
        label: 'Insert column right',
        onTap: () => _insertColAt(c + 1),
      ),
      _actionTile(
        context,
        icon: Icons.delete_outline_rounded,
        label: 'Delete column',
        danger: true,
        onTap: () {
          if (_colCount <= 1) {
            MakawToast.error(context, 'A sheet needs at least one column.');
            return;
          }
          _deleteCol(c);
        },
      ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_dirty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _handleBack();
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
              Text(
                _dirty ? 'Unsaved · $_dims' : _dims,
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
            else
              IconButton(
                icon: Icon(Icons.check_rounded, color: _c.textPrimary),
                tooltip: 'Save sheet',
                onPressed: _save,
              ),
            PopupMenuButton<String>(
              color: _c.popupBg,
              tooltip: 'More actions',
              onSelected: (value) {
                if (value == 'saveAs') {
                  _saveAs(p.basenameWithoutExtension(_currentPath));
                }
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
            ? _notice(
                Icons.error_outline_rounded,
                'Could not open this sheet.',
                _error!,
              )
            : _tooLarge
                ? _notice(
                    Icons.table_chart_outlined,
                    'Too large to edit here.',
                    'Sheets over $_maxRows rows, $_maxCols columns, or 2 MB open in the read-only viewer instead.',
                  )
                : _buildGrid(),
      ),
    );
  }

  Widget _notice(IconData icon, String title, String message) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: _c.textMuted, size: 44),
            const SizedBox(height: 12),
            Text(title,
                style: TextStyle(
                    color: _c.textPrimary,
                    fontSize: 15,
                    fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            Text(message,
                textAlign: TextAlign.center,
                style: TextStyle(color: _c.textMuted, fontSize: 12)),
          ],
        ),
      ),
    );
  }

  Widget _buildGrid() {
    return Column(
      children: [
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _headerRow(),
                  for (var r = 0; r < _rows.length; r++) _dataRow(r),
                ],
              ),
            ),
          ),
        ),
        SafeArea(
          top: false,
          child: Container(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
            decoration: BoxDecoration(
              color: _c.surface,
              border: Border(top: BorderSide(color: _c.border)),
            ),
            child: Row(
              children: [
                OutlinedButton.icon(
                  onPressed: () => _insertRowAt(_rows.length),
                  icon: const Icon(Icons.add_rounded, size: 16),
                  label: const Text('Add row'),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  onPressed: () => _insertColAt(_colCount),
                  icon: const Icon(Icons.add_rounded, size: 16),
                  label: const Text('Add column'),
                ),
                const Spacer(),
                Text('Tap a cell to edit',
                    style: TextStyle(color: _c.textMuted, fontSize: 11)),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _headerRow() {
    return Container(
      height: _cellH,
      decoration: BoxDecoration(
        color: _c.surfaceHigh,
        border: Border(bottom: BorderSide(color: _c.borderStrong)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: _idxW,
            child: Icon(Icons.grid_view_rounded,
                size: 15, color: _c.textMuted),
          ),
          for (var c = 0; c < _colCount; c++)
            InkWell(
              key: ValueKey('sheet-colhdr-$c'),
              onTap: () => _colActions(c),
              child: Container(
                width: _cellW,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  border: Border(right: BorderSide(color: _c.border)),
                ),
                child: Text(
                  _colName(c),
                  style: TextStyle(
                      color: _c.textSecondary,
                      fontSize: 12,
                      fontWeight: FontWeight.w800),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _dataRow(int r) {
    return Container(
      height: _cellH,
      decoration: BoxDecoration(
        color: _c.surfaceAlt,
        border: Border(bottom: BorderSide(color: _c.border)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          InkWell(
            key: ValueKey('sheet-rowidx-$r'),
            onTap: () => _rowActions(r),
            child: SizedBox(
              width: _idxW,
              child: Center(
                child: Text(
                  '${r + 1}',
                  style: TextStyle(
                      color: _c.textMuted,
                      fontSize: 11,
                      fontWeight: FontWeight.w700),
                ),
              ),
            ),
          ),
          for (var c = 0; c < _colCount; c++) _dataCell(r, c),
        ],
      ),
    );
  }

  Widget _dataCell(int r, int c) {
    final editing = _editing?.r == r && _editing?.c == c;
    if (editing) {
      return SizedBox(
        width: _cellW,
        height: _cellH,
        child: TextField(
          key: const Key('sheet-cell-edit'),
          controller: _editCtrl,
          autofocus: true,
          style: TextStyle(color: _c.textPrimary, fontSize: 13),
          decoration: InputDecoration(
            filled: true,
            fillColor: const Color(0xFF10B981).withValues(alpha: 0.14),
            isDense: true,
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            border: const OutlineInputBorder(
              borderSide: BorderSide(color: Color(0xFF10B981)),
            ),
          ),
          onSubmitted: (_) => setState(_commitEdit),
          onTapOutside: (_) => setState(_commitEdit),
        ),
      );
    }
    return SizedBox(
      width: _cellW,
      height: _cellH,
      child: InkWell(
        key: ValueKey('sheet-cell-$r-$c'),
        onTap: () => _beginEdit(r, c),
        child: Container(
          alignment: Alignment.centerLeft,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: BoxDecoration(
            border: Border(right: BorderSide(color: _c.border)),
          ),
          child: Text(
            _rows[r][c],
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: _c.textPrimary, fontSize: 13),
          ),
        ),
      ),
    );
  }
}
