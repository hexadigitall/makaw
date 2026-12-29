import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;

import '../../../../core/platform/file_exclusion_filter.dart';
import '../../../../core/theme/makaw_theme.dart';
import '../../../../core/ui/makaw_toast.dart';
import '../../../documents/data/services/file_action_service.dart';
import '../../../documents/domain/document_creation_policy.dart';
import '../../data/services/iris_image_edit_service.dart';
import '../../data/services/iris_ocr_service.dart';

/// Iris photo editor: crop, rotate, flip, adjust, filters, solid-background
/// removal, and OCR text extraction over a working copy. The original file
/// is never overwritten implicitly — **Save** writes an `_edited` sibling
/// (mirroring the Windows lossless-copy model), Save As prompts for a name,
/// and overwriting the original requires explicit confirmation. Undo keeps
/// the last 8 states. Images over 2048px are resized for editing (stated in
/// the subtitle); background removal is solid-color flood removal, not AI
/// matting.
class IrisEditorPage extends StatefulWidget {
  final String filePath;
  final IrisOcrService? ocrService;

  const IrisEditorPage({super.key, required this.filePath, this.ocrService});

  @override
  State<IrisEditorPage> createState() => _IrisEditorPageState();
}

class _IrisEditorPageState extends State<IrisEditorPage> {
  static const _accent = Color(0xFF818CF8);
  static const _maxHistory = 8;
  static const _maxEditDim = 2048;

  late String _currentPath;
  late final IrisOcrService _ocr;
  img.Image? _current;
  Uint8List? _previewBytes;
  final List<Uint8List> _history = [];
  Uint8List? _savedPng;
  bool _saving = false;
  bool _dirty = false;
  bool _savedOnce = false;
  bool _ocrBusy = false;
  bool _resizedNote = false;
  String? _error;

  bool _cropMode = false;
  Offset? _cropStart;
  Offset? _cropCurrent;
  Rect? _imageRect;

  bool _showAdjust = false;
  bool _showFilters = false;
  double _brightness = 0;
  double _contrast = 0;
  double _saturation = 0;
  double _exposure = 0;
  double _shadows = 0;
  double _highlights = 0;
  double _vibrance = 0;
  double _tint = 0;
  double _warmth = 0;
  double _clarity = 0;
  double _texture = 0;
  double _dehaze = 0;
  double _blacks = 0;
  double _whites = 0;
  double _gamma = 0;
  List<List<int>>? _histRgb;
  img.Image? _adjustBase;
  img.Image? _adjustPreviewBase;
  bool _blurMode = false;
  IrisBgFill _bgMode = IrisBgFill.transparent;
  IrisFilter _filter = IrisFilter.none;
  img.Image? _filterBase;
  bool _fromFilter = false;

  MakawColors get _c => MakawColors.of(context);

  @override
  void initState() {
    super.initState();
    _currentPath = widget.filePath;
    _ocr = widget.ocrService ?? IrisOcrService();
    _loadSync();
  }

  void _loadSync() {
    try {
      final bytes = File(widget.filePath).readAsBytesSync();
      var decoded = IrisImageEditService.decode(bytes);
      if (decoded == null) {
        _error = 'Could not decode this image.';
        return;
      }
      if (decoded.width > _maxEditDim || decoded.height > _maxEditDim) {
        decoded = img.copyResize(
          decoded,
          width: decoded.width >= decoded.height ? _maxEditDim : null,
          height: decoded.height > decoded.width ? _maxEditDim : null,
        );
        _resizedNote = true;
      }
      _current = decoded;
      _refreshPreview();
      _savedPng = IrisImageEditService.encodePng(_current!);
    } catch (e) {
      _error = '$e';
    }
  }

  void _refreshPreview() {
    final current = _current;
    if (current == null) return;
    _previewBytes = IrisImageEditService.encodePng(current);
    _updateHistogram(current);
  }

  void _updateHistogram(img.Image image) {
    try {
      var small = image;
      if (small.width > 256 || small.height > 256) {
        small = img.copyResize(
          image,
          width: image.width >= image.height ? 256 : null,
          height: image.height > image.width ? 256 : null,
        );
      }
      _histRgb = IrisImageEditService.channelHistogram(small);
    } catch (_) {}
  }

  void _pushHistory() {
    final current = _current;
    if (current == null) return;
    _history.add(IrisImageEditService.encodePng(current));
    if (_history.length > _maxHistory) _history.removeAt(0);
  }

  void _resetAdjustSliders() {
    _brightness = 0;
    _contrast = 0;
    _saturation = 0;
    _exposure = 0;
    _shadows = 0;
    _highlights = 0;
    _vibrance = 0;
    _tint = 0;
    _warmth = 0;
    _clarity = 0;
    _texture = 0;
    _dehaze = 0;
    _blacks = 0;
    _whites = 0;
    _gamma = 0;
  }

  void _applyOp(img.Image next) {
    // A discrete op invalidates any in-progress Adjust preview (its base
    // predates this op) and — unless the op comes from the filter row
    // itself — any remembered filter base.
    _adjustBase = null;
    _adjustPreviewBase = null;
    _resetAdjustSliders();
    if (!_fromFilter) {
      _filterBase = null;
      _filter = IrisFilter.none;
    }
    _pushHistory();
    _current = next;
    _dirty = true;
    _refreshPreview();
    setState(() {});
  }

  void _undo() {
    if (_history.isEmpty || _current == null) return;
    final bytes = _history.removeLast();
    final decoded = IrisImageEditService.decode(bytes);
    if (decoded == null) return;
    _current = decoded;
    _resetAdjustSliders();
    _adjustBase = null;
    _adjustPreviewBase = null;
    _filter = IrisFilter.none;
    _filterBase = null;
    _dirty = _savedPng == null ||
        !_bytesEqual(IrisImageEditService.encodePng(_current!), _savedPng!);
    _refreshPreview();
    setState(() {});
  }

  bool _bytesEqual(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  // ── Save flows ─────────────────────────────────────────────────────────────

  String _extFor(img.Image image) =>
      IrisImageEditService.hasAlpha(image) ? '.png' : '.jpg';

  Uint8List _encodeFor(img.Image image, String ext) {
    if (ext.toLowerCase() == '.png') {
      return IrisImageEditService.encodePng(image);
    }
    return IrisImageEditService.encodeJpg(image);
  }

  Future<void> _savePrimary() async {
    final current = _current;
    if (current == null || _saving) return;
    setState(() => _saving = true);
    try {
      var dest = _currentPath;
      if (!_savedOnce && _currentPath == widget.filePath) {
        final ext = _extFor(current);
        final stem = p.basenameWithoutExtension(_currentPath);
        dest = FileActionService.resolveNonCollidingPath(
          p.dirname(_currentPath),
          '${stem}_edited$ext',
        );
      }
      File(dest).writeAsBytesSync(_encodeFor(current, p.extension(dest)),
          flush: true);
      _currentPath = dest;
      _savedOnce = true;
      _savedPng = IrisImageEditService.encodePng(current);
      _history.clear();
      _dirty = false;
      if (mounted) {
        setState(() {});
        MakawToast.success(context, 'Saved ${p.basename(dest)}');
      }
    } catch (e) {
      if (mounted) MakawToast.error(context, 'Save failed: $e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<String?> _promptName(String title, String initial) async {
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
    final current = _current;
    if (current == null) return;
    final name = await _promptName(
      'Save As',
      p.basenameWithoutExtension(_currentPath),
    );
    if (name == null || !mounted) return;
    final stem = sanitizeEntryStem(name);
    if (stem.isEmpty) {
      MakawToast.error(context, 'Enter a valid name.');
      return;
    }
    final ext = _extFor(current);
    final dir = p.dirname(_currentPath);
    final fileName = '$stem$ext';
    if (FileExclusionFilter.shouldExclude(p.join(dir, fileName))) {
      MakawToast.error(
          context, 'That name is blocked by Makaw safety filters.');
      return;
    }
    final dest = p.basename(_currentPath) == fileName
        ? _currentPath
        : FileActionService.resolveNonCollidingPath(dir, fileName);
    try {
      File(dest).writeAsBytesSync(_encodeFor(current, ext), flush: true);
      _currentPath = dest;
      _savedOnce = true;
      _savedPng = IrisImageEditService.encodePng(current);
      _history.clear();
      _dirty = false;
      if (mounted) {
        setState(() {});
        MakawToast.success(context, 'Saved as ${p.basename(dest)}');
      }
    } catch (e) {
      if (mounted) MakawToast.error(context, 'Save As failed: $e');
    }
  }

  Future<void> _overwriteOriginal() async {
    final current = _current;
    if (current == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _c.popupBg,
        title: Text('Overwrite original?',
            style: TextStyle(color: _c.textPrimary, fontSize: 16)),
        content: Text(
            'The original file ${p.basename(widget.filePath)} will be replaced by the edited version. This cannot be undone.',
            style: TextStyle(color: _c.textMuted, fontSize: 13)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Overwrite'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      final ext = p.extension(widget.filePath);
      File(widget.filePath)
          .writeAsBytesSync(_encodeFor(current, ext), flush: true);
      _currentPath = widget.filePath;
      _savedOnce = true;
      _savedPng = IrisImageEditService.encodePng(current);
      _history.clear();
      _dirty = false;
      if (mounted) {
        setState(() {});
        MakawToast.success(context, 'Original updated');
      }
    } catch (e) {
      if (mounted) MakawToast.error(context, 'Overwrite failed: $e');
    }
  }

  // ── Background removal ─────────────────────────────────────────────────────

  Future<void> _removeBackgroundFlow() async {
    final current = _current;
    if (current == null) return;
    var tol = 48.0;
    var feather = 0.35;
    var edgeBias = 0.0;
    var sampleEdges = false;
    var mode = _bgMode;

    var small = current;
    if (small.width > 240 || small.height > 240) {
      small = img.copyResize(
        small,
        width: small.width >= small.height ? 240 : null,
        height: small.height > small.width ? 240 : null,
      );
    }

    Uint8List computePreview() {
      final removed = IrisImageEditService.removeSolidBackground(
        small,
        tolerance: tol.round(),
        feather: feather,
        edgeBias: edgeBias.round(),
        sampleEdges: sampleEdges,
      );
      return IrisImageEditService.encodePng(
        IrisImageEditService.compositeBackground(removed, mode),
      );
    }

    var preview = computePreview();
    void refresh(StateSetter setSheetState) {
      preview = computePreview();
      setSheetState(() {});
    }

    final applied = await showModalBottomSheet<
        ({double tol, double feather, double edgeBias, bool sampleEdges, IrisBgFill mode})>(
      context: context,
      backgroundColor: _c.surface,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) => SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(18, 14, 18, 18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('Remove background',
                    style: TextStyle(
                        color: _c.textPrimary,
                        fontSize: 16,
                        fontWeight: FontWeight.w700)),
                const SizedBox(height: 4),
                Text(
                    'Floods from the backdrop inward, protecting enclosed subjects. Tune the sub-tools below — the preview is live.',
                    style: TextStyle(color: _c.textMuted, fontSize: 12)),
                const SizedBox(height: 12),
                Container(
                  height: 150,
                  decoration: BoxDecoration(
                    color: _c.surfaceAlt,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: _c.border),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Image.memory(
                    preview,
                    fit: BoxFit.contain,
                    gaplessPlayback: true,
                    errorBuilder: (_, __, ___) => const Center(
                      child: Icon(Icons.broken_image,
                          color: Colors.white54, size: 36),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Text('BACKDROP SAMPLE',
                    style: TextStyle(
                        color: _c.textMuted,
                        fontSize: 11,
                        fontWeight: FontWeight.w700)),
                const SizedBox(height: 6),
                SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment(
                        value: false,
                        label: Text('Corners'),
                        icon: Icon(Icons.crop_free_rounded, size: 16)),
                    ButtonSegment(
                        value: true,
                        label: Text('Edges (gradients)'),
                        icon: Icon(Icons.border_all_rounded, size: 16)),
                  ],
                  selected: {sampleEdges},
                  onSelectionChanged: (s) {
                    sampleEdges = s.first;
                    refresh(setSheetState);
                  },
                ),
                const SizedBox(height: 12),
                Text('FILL',
                    style: TextStyle(
                        color: _c.textMuted,
                        fontSize: 11,
                        fontWeight: FontWeight.w700)),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final m in IrisBgFill.values)
                      ChoiceChip(
                        label: Text(m.label),
                        selected: mode == m,
                        onSelected: (_) {
                          mode = m;
                          refresh(setSheetState);
                        },
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                _bgSliderRow(
                  'Tolerance',
                  tol.round().toString(),
                  tol,
                  4,
                  128,
                  31,
                  (v) {
                    tol = v;
                    refresh(setSheetState);
                  },
                ),
                _bgSliderRow(
                  'Feather (soft edge)',
                  '${(feather * 100).round()}%',
                  feather,
                  0,
                  1,
                  20,
                  (v) {
                    feather = v;
                    refresh(setSheetState);
                  },
                ),
                _bgSliderRow(
                  'Edge protect',
                  edgeBias == 0
                      ? 'Off'
                      : edgeBias > 0
                          ? '+${edgeBias.round()} px'
                          : '${edgeBias.round()} px',
                  edgeBias,
                  -3,
                  3,
                  6,
                  (v) {
                    edgeBias = v;
                    refresh(setSheetState);
                  },
                ),
                const SizedBox(height: 6),
                Text(
                  'Tolerance: how close a color must be to the backdrop. Feather softens the cut edge. Edge protect grows the subject edge (+), or eats halo (−). Edges sampling handles gradient/vignette backdrops; busy photos stay protected because the flood can’t cross enclosed subjects.',
                  style: TextStyle(color: _c.textSubtle, fontSize: 11.5),
                ),
                const SizedBox(height: 12),
                Align(
                  alignment: Alignment.centerRight,
                  child: FilledButton(
                    onPressed: () => Navigator.of(ctx).pop((
                      tol: tol,
                      feather: feather,
                      edgeBias: edgeBias,
                      sampleEdges: sampleEdges,
                      mode: mode,
                    )),
                    child: const Text('Remove background'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (applied == null || !mounted) return;
    setState(() => _bgMode = applied.mode);
    final removed = IrisImageEditService.removeSolidBackground(
      current,
      tolerance: applied.tol.round(),
      feather: applied.feather,
      edgeBias: applied.edgeBias.round(),
      sampleEdges: applied.sampleEdges,
    );
    _applyOp(IrisImageEditService.compositeBackground(removed, applied.mode));
    MakawToast.success(context, 'Background removed');
  }

  Widget _bgSliderRow(
    String label,
    String valueLabel,
    double value,
    double min,
    double max,
    int divisions,
    ValueChanged<double> onChanged,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(label,
                style: TextStyle(
                    color: _c.textPrimary, fontWeight: FontWeight.w600)),
            const Spacer(),
            Text(valueLabel, style: TextStyle(color: _c.textMuted)),
          ],
        ),
        Slider(
          value: value.clamp(min, max),
          min: min,
          max: max,
          divisions: divisions,
          label: valueLabel,
          onChanged: onChanged,
        ),
      ],
    );
  }

  // ── OCR ────────────────────────────────────────────────────────────────────

  Future<void> _straightenFlow() async {
    final current = _current;
    if (current == null) return;
    var angle = 0.0;
    final applied = await showModalBottomSheet<double>(
      context: context,
      backgroundColor: _c.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 14, 18, 18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Straighten',
                    style: TextStyle(
                        color: _c.textPrimary,
                        fontSize: 15,
                        fontWeight: FontWeight.w700)),
                const SizedBox(height: 4),
                Text('Rotate ${angle.toStringAsFixed(1)}°',
                    style: TextStyle(color: _c.textMuted, fontSize: 12)),
                Slider(
                  value: angle,
                  min: -45,
                  max: 45,
                  divisions: 90,
                  onChanged: (v) => setSheetState(() => angle = v),
                ),
                Align(
                  alignment: Alignment.centerRight,
                  child: FilledButton(
                    onPressed: () => Navigator.of(ctx).pop(angle),
                    child: const Text('Apply straighten'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (applied == null || !mounted) return;
    _applyOp(IrisImageEditService.straighten(current, applied));
  }

  Future<void> _watermarkFlow() async {
    final current = _current;
    if (current == null) return;
    final ctrl = TextEditingController(text: '© Makaw');
    final text = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _c.popupBg,
        title: Text('Watermark text',
            style: TextStyle(color: _c.textPrimary, fontSize: 16)),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          style: TextStyle(color: _c.textPrimary),
          decoration: InputDecoration(
            hintText: 'e.g. © Makaw, your name, a brand',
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
            child: const Text('Insert'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (text == null || text.trim().isEmpty || !mounted) return;
    _applyOp(IrisImageEditService.watermark(current, text.trim()));
  }

  Future<void> _resizeFlow() async {
    final current = _current;
    if (current == null) return;
    final edge = await showModalBottomSheet<int>(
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
              title: Text('Resize longest edge',
                  style: TextStyle(
                      color: _c.textPrimary, fontWeight: FontWeight.w700)),
            ),
            for (final e in const [512, 1024, 2048])
              ListTile(
                leading: const Icon(Icons.photo_size_select_large_rounded),
                title: Text('$e px'),
                subtitle: Text(
                    'Current: ${current.width} × ${current.height}'),
                onTap: () => Navigator.of(ctx).pop(e),
              ),
          ],
        ),
      ),
    );
    if (edge == null || !mounted) return;
    _applyOp(IrisImageEditService.resizeToMaxEdge(current, edge));
  }

  Future<void> _extractText() async {
    final current = _current;
    if (current == null || _ocrBusy) return;
    setState(() => _ocrBusy = true);
    Directory? tmpDir;
    try {
      tmpDir = Directory.systemTemp.createTempSync('makaw_iris_ocr_');
      final probe = File(p.join(tmpDir.path, 'ocr.png'))
        ..writeAsBytesSync(IrisImageEditService.encodePng(current),
            flush: true);
      final text = await _ocr.recognizeText(probe.path);
      try {
        tmpDir.deleteSync(recursive: true);
      } catch (_) {}
      if (!mounted) return;
      if (text.trim().isEmpty) {
        MakawToast.error(context, 'No text found in this image.');
        return;
      }
      _showOcrResult(text);
    } catch (e) {
      if (mounted) MakawToast.error(context, 'Text extraction failed: $e');
    } finally {
      if (mounted) setState(() => _ocrBusy = false);
    }
  }

  void _showOcrResult(String text) {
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
                      child: Text('Extracted text',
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
                    text,
                    style: TextStyle(color: _c.textPrimary, fontSize: 14),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 4, 18, 14),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    OutlinedButton.icon(
                      icon: const Icon(Icons.copy_rounded, size: 16),
                      label: const Text('Copy'),
                      onPressed: () async {
                        await Clipboard.setData(ClipboardData(text: text));
                        if (ctx.mounted) {
                          MakawToast.success(ctx, 'Text copied');
                        }
                      },
                    ),
                    const SizedBox(width: 8),
                    FilledButton.icon(
                      icon: const Icon(Icons.save_alt_rounded, size: 16),
                      label: const Text('Save .txt'),
                      onPressed: () async {
                        Navigator.of(ctx).pop();
                        await _saveOcrText(text);
                      },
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

  Future<void> _saveOcrText(String text) async {
    final name = await _promptName(
      'Save extracted text',
      '${p.basenameWithoutExtension(_currentPath)}-text',
    );
    if (name == null || !mounted) return;
    final stem = sanitizeEntryStem(name);
    if (stem.isEmpty) {
      MakawToast.error(context, 'Enter a valid name.');
      return;
    }
    final dir = p.dirname(_currentPath);
    final fileName = '$stem.txt';
    if (FileExclusionFilter.shouldExclude(p.join(dir, fileName))) {
      MakawToast.error(
          context, 'That name is blocked by Makaw safety filters.');
      return;
    }
    try {
      final dest =
          FileActionService.resolveNonCollidingPath(dir, fileName);
      File(dest).writeAsStringSync(text, flush: true);
      if (mounted) MakawToast.success(context, 'Saved ${p.basename(dest)}');
    } catch (e) {
      if (mounted) MakawToast.error(context, 'Save failed: $e');
    }
  }

  // ── Back / discard ─────────────────────────────────────────────────────────

  Future<void> _confirmDiscard() async {
    final discard = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _c.popupBg,
        title: Text('Discard changes?',
            style: TextStyle(color: _c.textPrimary, fontSize: 16)),
        content: Text('This photo has unsaved edits.',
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
    if (!_dirty) {
      Navigator.of(context).pop();
    } else {
      _confirmDiscard();
    }
  }

  // ── Build ──────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final current = _current;
    final dims = current == null
        ? ''
        : '${current.width} × ${current.height}${_dirty ? ' · Unsaved' : ''}${_resizedNote ? ' · 2048px edit copy' : ''}';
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
              if (dims.isNotEmpty)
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
                tooltip: 'Save edited copy',
                onPressed: _savePrimary,
              ),
            PopupMenuButton<String>(
              color: _c.popupBg,
              tooltip: 'More actions',
              onSelected: (value) {
                if (value == 'saveAs') {
                  _saveAs();
                } else if (value == 'overwrite') {
                  _overwriteOriginal();
                } else if (value == 'ocr') {
                  _extractText();
                }
              },
              itemBuilder: (_) => [
                PopupMenuItem(
                  value: 'saveAs',
                  child: Text('Save As…',
                      style: TextStyle(color: _c.textPrimary)),
                ),
                PopupMenuItem(
                  value: 'overwrite',
                  child: Text('Overwrite original…',
                      style: TextStyle(color: Colors.redAccent)),
                ),
                PopupMenuItem(
                  value: 'ocr',
                  child: Text('Extract text (OCR)',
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
                      Text('Could not open this photo.',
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
            : current == null
                ? const Center(child: CircularProgressIndicator())
                : Column(
                    children: [
                      Expanded(child: _buildPreview(current)),
                      if (_showAdjust) _buildAdjustPanel(),
                      if (_showFilters) _buildFilterPanel(),
                      if (_cropMode) _buildCropPanel(),
                      _buildToolbar(),
                    ],
                  ),
      ),
    );
  }

  Widget _buildPreview(img.Image image) {
    final bytes = _previewBytes;
    if (bytes == null) return const Center(child: CircularProgressIndicator());
    return LayoutBuilder(
      builder: (ctx, constraints) {
        final scale = (constraints.maxWidth / image.width)
            .clamp(0.0, constraints.maxHeight / image.height);
        final dw = image.width * scale;
        final dh = image.height * scale;
        _imageRect = Rect.fromLTWH(
          (constraints.maxWidth - dw) / 2,
          (constraints.maxHeight - dh) / 2,
          dw,
          dh,
        );
        final imageWidget = Image.memory(
          bytes,
          fit: BoxFit.contain,
          gaplessPlayback: true,
        );
        Widget content = _cropMode
            ? imageWidget
            : InteractiveViewer(
                minScale: 0.5,
                maxScale: 5,
                child: imageWidget,
              );
        final cropRect = _normalizedCropRect();
        return Stack(
          fit: StackFit.expand,
          children: [
            CustomPaint(painter: _CheckerPainter()),
            Center(child: content),
            if (_cropMode)
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onPanStart: (d) => setState(() {
                    _cropStart = d.localPosition;
                    _cropCurrent = d.localPosition;
                  }),
                  onPanUpdate: (d) => setState(() => _cropCurrent = d.localPosition),
                  onPanEnd: (_) => setState(() {}),
                ),
              ),
            if (_cropMode && cropRect != null)
              Positioned.fromRect(
                rect: cropRect,
                child: Container(
                  decoration: BoxDecoration(
                    border: Border.all(color: _accent, width: 2),
                    color: _accent.withValues(alpha: 0.12),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  Rect? _normalizedCropRect() {
    final start = _cropStart;
    final current = _cropCurrent;
    if (start == null || current == null) return null;
    return Rect.fromPoints(start, current);
  }

  void _applyCrop() {
    final current = _current;
    final rect = _normalizedCropRect();
    final imageRect = _imageRect;
    if (current == null || rect == null || imageRect == null) return;
    final scale = imageRect.width / current.width;
    if (scale <= 0) return;
    var x = ((rect.left - imageRect.left) / scale).round();
    var y = ((rect.top - imageRect.top) / scale).round();
    var w = (rect.width / scale).round();
    var h = (rect.height / scale).round();
    x = x.clamp(0, current.width - 1).toInt();
    y = y.clamp(0, current.height - 1).toInt();
    w = w.clamp(1, current.width - x).toInt();
    h = h.clamp(1, current.height - y).toInt();
    if (w == current.width && h == current.height && x == 0 && y == 0) {
      setState(() {
        _cropMode = false;
        _blurMode = false;
        _cropStart = null;
        _cropCurrent = null;
      });
      return;
    }
    if (_blurMode) {
      _applyOp(IrisImageEditService.blurRegion(current, x, y, w, h));
    } else {
      _applyOp(IrisImageEditService.crop(current, x, y, w, h));
    }
    setState(() {
      _cropMode = false;
        _blurMode = false;
      _cropStart = null;
      _cropCurrent = null;
    });
  }

  Widget _buildToolbar() {
    return SafeArea(
      top: false,
      child: Container(
        decoration: BoxDecoration(
          color: _c.surface,
          border: Border(top: BorderSide(color: _c.border)),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              _tool(Icons.rotate_right_rounded, 'Rotate', () {
                final c = _current;
                if (c != null) _applyOp(IrisImageEditService.rotate90(c));
              }),
              _tool(Icons.flip_rounded, 'Flip H', () {
                final c = _current;
                if (c != null) {
                  _applyOp(IrisImageEditService.flipHorizontal(c));
                }
              }),
              _tool(Icons.swap_vert_rounded, 'Flip V', () {
                final c = _current;
                if (c != null) {
                  _applyOp(IrisImageEditService.flipVertical(c));
                }
              }),
              _tool(Icons.crop_rounded, 'Crop', () {
                setState(() {
                  _cropMode = !_cropMode;
                  _cropStart = null;
                  _cropCurrent = null;
                  if (_cropMode) {
                    _showAdjust = false;
                    _showFilters = false;
                  }
                });
              }, active: _cropMode),
              _tool(Icons.tune_rounded, 'Adjust', () {
                if (_showAdjust) _commitAdjust();
                setState(() {
                  _showAdjust = !_showAdjust;
                  if (_showAdjust) {
                    _showFilters = false;
                    _cropMode = false;
        _blurMode = false;
                    _adjustBase ??= _current;
                  }
                });
              }, active: _showAdjust),
              _tool(Icons.auto_fix_high_rounded, 'Filter', () {
                setState(() {
                  _showFilters = !_showFilters;
                  if (_showFilters) {
                    _showAdjust = false;
                    _cropMode = false;
        _blurMode = false;
                    _blurMode = false;
                  }
                });
              }, active: _showFilters),
              _tool(Icons.auto_awesome_rounded, 'Enhance', () {
                final c = _current;
                if (c != null) {
                  _applyOp(IrisImageEditService.autoEnhance(c));
                }
              }),
              _tool(Icons.straighten_rounded, 'Straighten', _straightenFlow),
              _tool(Icons.blur_on_rounded, 'Blur', () {
                setState(() {
                  _blurMode = !_blurMode;
                  _cropStart = null;
                  _cropCurrent = null;
                  if (_blurMode) {
                    _cropMode = true;
                    _showAdjust = false;
                    _showFilters = false;
                  } else {
                    _cropMode = false;
        _blurMode = false;
                  }
                });
              }, active: _blurMode),
              _tool(Icons.branding_watermark_rounded, 'Mark', _watermarkFlow),
              _tool(Icons.aspect_ratio_rounded, 'Resize', _resizeFlow),
              _tool(Icons.person_off_outlined, 'Remove BG',
                  _removeBackgroundFlow),
              _tool(Icons.text_fields_rounded, 'Text', _extractText,
                  busy: _ocrBusy),
              _tool(Icons.undo_rounded, 'Undo',
                  _history.isEmpty ? null : _undo),
            ],
          ),
        ),
      ),
    );
  }

  Widget _tool(IconData icon, String label, VoidCallback? onTap,
      {bool active = false, bool busy = false}) {
    final enabled = onTap != null && !busy;
    return GestureDetector(
      onTap: enabled ? onTap : null,
      child: Container(
        margin: const EdgeInsets.only(right: 8),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: active
              ? _accent.withValues(alpha: 0.18)
              : _c.surfaceAlt,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
              color: active ? _accent : _c.borderStrong),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (busy)
              const SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            else
              Icon(icon,
                  size: 22,
                  color: enabled
                      ? (active ? _accent : _c.textPrimary)
                      : _c.textMuted),
            const SizedBox(height: 2),
            Text(label,
                style: TextStyle(
                    color: enabled
                        ? (active ? _accent : _c.textSecondary)
                        : _c.textMuted,
                    fontSize: 10,
                    fontWeight: FontWeight.w600)),
          ],
        ),
      ),
    );
  }

  Widget _buildAdjustPanel() {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      decoration: BoxDecoration(
        color: _c.surface,
        border: Border(top: BorderSide(color: _c.border)),
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.5,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
            children: [
              Text('Adjust',
                  style: TextStyle(
                      color: _c.textPrimary,
                      fontSize: 13,
                      fontWeight: FontWeight.w700)),
              const Spacer(),
              TextButton(
                onPressed: () {
                  _adjustBase = null;
                  _adjustPreviewBase = null;
                  _resetAdjustSliders();
                  _refreshPreview();
                  setState(() {});
                },
                child: const Text('Reset'),
              ),
              TextButton(
                onPressed: () {
                  _commitAdjust();
                  if (mounted) setState(() => _showAdjust = false);
                },
                child: const Text('Done'),
              ),
            ],
          ),
          Flexible(
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
          _sliderRow('Brightness', _brightness, (v) => _brightness = v),
          _sliderRow('Contrast', _contrast, (v) => _contrast = v),
          _sliderRow('Color', _saturation, (v) => _saturation = v),
          _sliderRow('Exposure', _exposure, (v) => _exposure = v),
          _sliderRow('Shadows', _shadows, (v) => _shadows = v),
          _sliderRow('Highlights', _highlights, (v) => _highlights = v),
          _sliderRow('Vibrance', _vibrance, (v) => _vibrance = v),
          _sliderRow('Tint', _tint, (v) => _tint = v),
          _sliderRow('Warmth', _warmth, (v) => _warmth = v),
          _sliderRow('Clarity', _clarity, (v) => _clarity = v),
          _sliderRow('Texture', _texture, (v) => _texture = v),
          _sliderRow('Dehaze', _dehaze, (v) => _dehaze = v),
          _sliderRow('Blacks', _blacks, (v) => _blacks = v),
          _sliderRow('Whites', _whites, (v) => _whites = v),
          _sliderRow('Gamma', _gamma, (v) => _gamma = v),
          if (_histRgb != null) _buildHistogram(),
                ],
              ),
            ),
          ),
        ],
      ),
    ),
  );
  }

  Widget _buildHistogram() {
    final hist = _histRgb;
    if (hist == null || hist.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text('Histogram',
                  style: TextStyle(
                      color: _c.textMuted,
                      fontSize: 11,
                      fontWeight: FontWeight.w700)),
              const Spacer(),
              const Text('R · G · B · Luma',
                  style: TextStyle(color: Colors.white38, fontSize: 10)),
            ],
          ),
          const SizedBox(height: 6),
          Container(
            height: 64,
            width: double.infinity,
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.35),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: Colors.white12),
            ),
            child: CustomPaint(painter: _HistogramPainter(hist)),
          ),
        ],
      ),
    );
  }

  Widget _sliderRow(
    String label,
    double value,
    ValueChanged<double> onChanged,
  ) {
    return Row(
      children: [
        SizedBox(
          width: 76,
          child: Text(label,
              style: TextStyle(color: _c.textSecondary, fontSize: 12)),
        ),
        Expanded(
          child: Slider(
            value: value,
            min: -1,
            max: 1,
            onChanged: (v) {
              _adjustBase ??= _current;
              setState(() {
                onChanged(v);
                _refreshAdjustPreview();
              });
            },
          ),
        ),
        SizedBox(
          width: 40,
          child: Text('${(value * 100).round()}',
              textAlign: TextAlign.end,
              style: TextStyle(color: _c.textMuted, fontSize: 12)),
        ),
      ],
    );
  }

  img.Image _computeAdjust(img.Image base) =>
      IrisImageEditService.applyAdjustValues(
        base,
        brightness: _brightness,
        contrast: _contrast,
        saturation: _saturation,
        exposure: _exposure,
        shadows: _shadows,
        highlights: _highlights,
        vibrance: _vibrance,
        tint: _tint,
        warmth: _warmth,
        clarity: _clarity,
        texture: _texture,
        dehaze: _dehaze,
        blackPoint: _blacks * 0.35,
        whitePoint: 1 - _whites * 0.35,
        gamma: pow(2, _gamma).toDouble(),
      );

  /// Live preview while dragging sliders: recomputes from the captured
  /// base (downscaled for speed) without touching [_current] or history.
  /// The committed image is only produced by [_commitAdjust], exactly once.
  void _refreshAdjustPreview() {
    final base = _adjustBase;
    if (base == null) return;
    var small = _adjustPreviewBase;
    if (small == null) {
      small = (base.width > 512 || base.height > 512)
          ? img.copyResize(
              base,
              width: base.width >= base.height ? 512 : null,
              height: base.height > base.width ? 512 : null,
            )
          : base;
      _adjustPreviewBase = small;
    }
    final adjusted = _computeAdjust(small);
    _updateHistogram(adjusted);
    _previewBytes = IrisImageEditService.hasAlpha(adjusted)
        ? IrisImageEditService.encodePng(adjusted)
        : IrisImageEditService.encodeJpg(adjusted, quality: 85);
  }

  void _commitAdjust() {
    final base = _adjustBase;
    if (base == null) return;
    _adjustBase = null;
    _adjustPreviewBase = null;
    final anyNonZero = _brightness != 0 ||
        _contrast != 0 ||
        _saturation != 0 ||
        _exposure != 0 ||
        _shadows != 0 ||
        _highlights != 0 ||
        _vibrance != 0 ||
        _tint != 0 ||
        _warmth != 0 ||
        _clarity != 0 ||
        _texture != 0 ||
        _dehaze != 0 ||
        _blacks != 0 ||
        _whites != 0 ||
        _gamma != 0;
    if (!anyNonZero) {
      _resetAdjustSliders();
      _refreshPreview();
      setState(() {});
      return;
    }
    final next = _computeAdjust(base);
    _resetAdjustSliders();
    _applyOp(next);
  }

  Widget _buildFilterPanel() {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
      decoration: BoxDecoration(
        color: _c.surface,
        border: Border(top: BorderSide(color: _c.border)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Presets',
              style: TextStyle(
                  color: _c.textPrimary,
                  fontSize: 13,
                  fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final preset in IrisPreset.values)
                ActionChip(
                  label: Text(preset.label),
                  onPressed: () {
                    final c = _current;
                    if (c != null) {
                      _applyOp(IrisImageEditService.applyPreset(c, preset));
                    }
                  },
                ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [
              ActionChip(
                label: const Text('Sharpen'),
                onPressed: () {
                  final c = _current;
                  if (c != null) {
                    _applyOp(IrisImageEditService.sharpen(c));
                  }
                },
              ),
              ActionChip(
                label: const Text('Vignette'),
                onPressed: () {
                  final c = _current;
                  if (c != null) {
                    _applyOp(IrisImageEditService.vignette(c));
                  }
                },
              ),
              ActionChip(
                label: const Text('Grain'),
                onPressed: () {
                  final c = _current;
                  if (c != null) {
                    _applyOp(IrisImageEditService.grain(c));
                  }
                },
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Text('Filter',
                  style: TextStyle(
                      color: _c.textPrimary,
                      fontSize: 13,
                      fontWeight: FontWeight.w700)),
              const Spacer(),
              for (final f in const [
                IrisFilter.mono,
                IrisFilter.sepia,
                IrisFilter.invert,
              ])
                Padding(
                  padding: const EdgeInsets.only(left: 8),
                  child: ChoiceChip(
                    label: Text(f.label),
                    selected: _filter == f,
                    onSelected: (_) {
                      if (_filter == f) {
                        // Deselect restores the exact pre-filter image —
                        // never _undo(), which would pop an unrelated op.
                        final base = _filterBase;
                        if (base != null) {
                          _fromFilter = true;
                          _applyOp(base);
                          _fromFilter = false;
                        } else {
                          _undo();
                        }
                        setState(() {
                          _filter = IrisFilter.none;
                          _filterBase = null;
                        });
                      } else {
                        // Switching filters re-applies from the remembered
                        // pre-filter base instead of compounding on top of
                        // the previously filtered image.
                        final base = _filterBase ?? _current;
                        if (base != null) {
                          _fromFilter = true;
                          _applyOp(f.apply(base));
                          _fromFilter = false;
                          setState(() {
                            _filterBase = base;
                            _filter = f;
                          });
                        }
                      }
                    },
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildCropPanel() {
    final hasRect = _normalizedCropRect() != null;
    const aspects = <(String, int, int)>[
      ('1:1', 1, 1),
      ('4:3', 4, 3),
      ('3:2', 3, 2),
      ('16:9', 16, 9),
      ('9:16', 9, 16),
      ('4:5', 4, 5),
    ];
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
      decoration: BoxDecoration(
        color: _c.surface,
        border: Border(top: BorderSide(color: _c.border)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                    _blurMode
                        ? 'Drag on the photo to select the area to blur.'
                        : 'Drag on the photo to select the crop area.',
                    style:
                        TextStyle(color: _c.textSecondary, fontSize: 12)),
              ),
              TextButton(
                onPressed: () => setState(() {
                  _cropMode = false;
                  _blurMode = false;
                  _cropStart = null;
                  _cropCurrent = null;
                }),
                child: const Text('Cancel'),
              ),
              const SizedBox(width: 6),
              FilledButton(
                onPressed: hasRect ? _applyCrop : null,
                child: Text(_blurMode ? 'Apply blur' : 'Apply crop'),
              ),
            ],
          ),
          if (!_blurMode) ...[
            const SizedBox(height: 8),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final (label, rw, rh) in aspects) ...[
                    ChoiceChip(
                      label: Text(label),
                      selected: false,
                      onSelected: (_) {
                        final c = _current;
                        if (c == null) return;
                        _applyOp(IrisImageEditService.cropToAspect(c, rw, rh));
                        setState(() {
                          _cropMode = false;
                          _blurMode = false;
                          _cropStart = null;
                          _cropCurrent = null;
                        });
                      },
                    ),
                    const SizedBox(width: 8),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _CheckerPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    const cell = 18.0;
    final light = Paint()..color = const Color(0xFF3A3A44);
    final dark = Paint()..color = const Color(0xFF23232B);
    canvas.drawRect(Offset.zero & size, dark);
    var row = 0;
    for (var y = 0.0; y < size.height; y += cell, row++) {
      var col = 0;
      for (var x = 0.0; x < size.width; x += cell, col++) {
        if ((row + col) % 2 == 0) {
          canvas.drawRect(Rect.fromLTWH(x, y, cell, cell), light);
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// RGB + luma histogram painter for the Adjust panel (32–64 bins/channel).
class _HistogramPainter extends CustomPainter {
  final List<List<int>> channels; // [R, G, B, Luma]
  const _HistogramPainter(this.channels);

  @override
  void paint(Canvas canvas, Size size) {
    if (channels.isEmpty || size.width <= 0) return;
    var maxV = 1;
    for (final ch in channels) {
      for (final v in ch) {
        if (v > maxV) maxV = v;
      }
    }
    const colors = [
      Color(0x99FF5252),
      Color(0x9918FF8A),
      Color(0x995280FF),
      Color(0xCCFFFFFF),
    ];
    final bins = channels.first.length;
    final barW = size.width / bins;
    for (var c = 0; c < channels.length && c < colors.length; c++) {
      final paint = Paint()..color = colors[c];
      final ch = channels[c];
      for (var i = 0; i < ch.length && i < bins; i++) {
        final h = (ch[i] / maxV) * size.height;
        if (h <= 0) continue;
        canvas.drawRect(
          Rect.fromLTWH(i * barW, size.height - h, barW * 0.85, h),
          paint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _HistogramPainter oldDelegate) =>
      !identical(oldDelegate.channels, channels);
}
