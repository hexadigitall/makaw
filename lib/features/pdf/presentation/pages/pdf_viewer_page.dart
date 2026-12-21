import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'dart:convert';
import 'pdf_organizer_page.dart';
import 'pdf_merger_page.dart';
import '../../data/pdf_page_notes.dart';
import '../../../documents/application/document_narration_extractor.dart';
import '../../../documents/application/pdf_narration_extractor.dart';
import '../../../documents/data/services/document_state_service.dart';
import '../../../../core/services/text_action_service.dart';
import '../../../../core/ui/in_app_browser_sheet.dart';
import '../../../../core/ui/makaw_toast.dart';

class _SearchResult {
  final int page;
  final int start;
  final int end;
  const _SearchResult({required this.page, required this.start, required this.end});
}

/// Computes continuous `0.0..1.0` reading progress across a PDF file.
double computePdfProgressFraction({
  required int currentPageZeroBased,
  required int totalPages,
  double? scrollOffset,
  double? maxScrollExtent,
}) {
  if (totalPages <= 0) return 0.0;
  if (maxScrollExtent != null &&
      maxScrollExtent.isFinite &&
      maxScrollExtent > 1.0 &&
      scrollOffset != null &&
      scrollOffset.isFinite) {
    return (scrollOffset / maxScrollExtent).clamp(0.0, 1.0);
  }
  if (totalPages == 1) return 1.0;
  return ((currentPageZeroBased + 1) / totalPages).clamp(0.0, 1.0);
}

/// Maps a `0.0..1.0` scrubber fraction to a 0-based page index `[0, totalPages - 1]`.
int resolvePdfPageForFraction(double fraction, int totalPages) {
  if (totalPages <= 1) return 0;
  return (fraction.clamp(0.0, 1.0) * (totalPages - 1)).round().clamp(0, totalPages - 1);
}

/// Computes the zoom scale so [pageWidth] fills [viewportWidth] cleanly with
/// horizontal [margin] preserved (preventing portrait right/left cropping).
double computePdfFitWidthZoom({
  required double viewportWidth,
  required double pageWidth,
  double margin = 8.0,
}) {
  if (!viewportWidth.isFinite ||
      !pageWidth.isFinite ||
      viewportWidth <= 0 ||
      pageWidth <= 0) {
    return 1.0;
  }
  final usableWidth = math.max(1.0, viewportWidth - margin * 2);
  return (usableWidth / pageWidth).clamp(0.25, 4.0);
}

class MakawPdfViewerPage extends StatefulWidget {
  final String filePath;
  final String title;
  final VoidCallback? onClose;
  final bool temporary; // A borrowed attachment has no durable reading-state key.

  const MakawPdfViewerPage({super.key, required this.filePath, this.title = '', this.onClose, this.temporary = false});

  @override
  State<MakawPdfViewerPage> createState() => _MakawPdfViewerPageState();
}

class _MakawPdfViewerPageState extends State<MakawPdfViewerPage> with SingleTickerProviderStateMixin {
  PdfViewerController? _controller;
  PdfViewerController? _listenedController;
  PdfDocument? _document;
  bool _isLoading = true;
  int _currentPage = 0;
  int _totalPages = 0;
  double _zoom = 1.0;
  double _fileProgress = 0.0;
  bool _isScrubbing = false;
  double _scrubFraction = 0.0;

  bool _showChrome = true;
  late AnimationController _chromeAnim;
  late Animation<double> _chromeFade;

  bool _isSearchActive = false;
  final _searchCtrl = TextEditingController();
  List<_SearchResult> _searchResults = [];
  int _currentSearchIndex = -1;
  bool _isSearching = false;

  bool _showSidebar = false;
  int _sidebarTab = 0;

  List<int> _bookmarks = [];

  // Sticky per-page notes (1-based page keys) and view rotation (quarter turns).
  Map<int, PdfPageNote> _pageNotes = {};
  int _rotationQuarterTurns = 0;

  // Non-destructive text selection (Stack overlay, never a modal route).
  String _selectionText = '';
  Rect? _menuTargetRect; // screen rect anchor for the floating context menu
  bool _showSelectionMenu = false;
  double _canvasTopInset = 0;
  Offset? _doubleTapGlobalPos;

  // Persistent TTS HUD.
  bool _showTtsHud = false;
  String _hudText = '';
  String _hudSource = '';
  NarrationMode _narrationMode = NarrationMode.mainText;
  final Map<int, PdfPageText> _pageTextCache = {};

  static const _kDark = Color(0xFF0F0F1A);
  static const _kCard = Color(0xFF1A1A2E);
  static const _kAccent = Color(0xFF818CF8);
  static const _kMuted = Color(0xFF666680);
  static const _kBarHeight = 48.0;

  @override
  void initState() {
    super.initState();
    _loadBookmarks();
    _loadPageNotes();
    _loadRotation();
    _chromeAnim = AnimationController(vsync: this, duration: const Duration(milliseconds: 200));
    _chromeFade = CurvedAnimation(parent: _chromeAnim, curve: Curves.easeOut);
    _chromeAnim.forward();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
      systemNavigationBarColor: _kDark,
      systemNavigationBarIconBrightness: Brightness.light,
    ));
  }

  @override
  void dispose() {
    _listenedController?.removeListener(_onControllerTransformChanged);
    _savePosition();
    _searchCtrl.dispose();
    _chromeAnim.dispose();
    SystemChrome.restoreSystemUIOverlays();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
      systemNavigationBarColor: Color(0xFF0B1119),
      systemNavigationBarIconBrightness: Brightness.light,
    ));
    super.dispose();
  }

  void _toggleChrome() {
    setState(() => _showChrome = !_showChrome);
    if (_showChrome) {
      _chromeAnim.forward();
    } else {
      _chromeAnim.reverse();
    }
  }

  void _onDocumentChanged(PdfDocument? document) {
    if (document == null) return;
    _document = document;
    _totalPages = document.pages.length;
    setState(() { _isLoading = false; });
  }

  bool _positionRestored = false;

  Future<void> _restorePosition() async {
    if (widget.temporary) return;
    if (_positionRestored) return;
    _positionRestored = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final data = prefs.getString('pdf_pos_${widget.filePath.hashCode}');
      if (data != null) {
        final map = jsonDecode(data) as Map<String, dynamic>;
        final page = map['page'] as int? ?? 0;
        if (page > 0 && page < _totalPages && _controller != null) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            _controller?.goToPage(pageNumber: page + 1);
            setState(() => _currentPage = page);
            ScaffoldMessenger.of(context).hideCurrentSnackBar();
            MakawToast.info(
              context,
              'Resumed at page ${page + 1} of $_totalPages',
              title: 'PDF Progress Restored',
            );
          });
        }
      }
    } catch (_) {}
  }

  void _attachControllerListener(PdfViewerController ctrl) {
    if (_listenedController == ctrl) return;
    _listenedController?.removeListener(_onControllerTransformChanged);
    _listenedController = ctrl;
    ctrl.addListener(_onControllerTransformChanged);
  }

  void _onControllerTransformChanged() {
    final ctrl = _controller;
    if (!mounted || ctrl == null || _totalPages <= 0 || _isScrubbing) return;
    try {
      final docH = ctrl.documentSize.height;
      final viewRect = ctrl.visibleRect;
      final maxScroll = docH - viewRect.height;
      final nextProgress = computePdfProgressFraction(
        currentPageZeroBased: _currentPage,
        totalPages: _totalPages,
        scrollOffset: viewRect.top,
        maxScrollExtent: maxScroll,
      );
      final nextZoom = ctrl.currentZoom;
      if ((nextProgress - _fileProgress).abs() >= 0.002 || (nextZoom - _zoom).abs() >= 0.01) {
        setState(() {
          _fileProgress = nextProgress;
          _zoom = nextZoom;
        });
      }
    } catch (_) {
      // Controller layout may not be ready during teardown/relayout.
    }
  }

  Future<void> _savePosition() async {
    if (widget.temporary) return;
    try {
      final progress = _fileProgress > 0
          ? _fileProgress
          : computePdfProgressFraction(
              currentPageZeroBased: _currentPage,
              totalPages: _totalPages,
            );
      await DocumentStateService.saveProgress(
        widget.filePath,
        title: widget.title,
        currentPage: _currentPage + 1,
        totalPages: _totalPages > 0 ? _totalPages : 1,
        scrollProgress: progress,
        zoomScale: _zoom,
        bookmarks: _bookmarks,
      );
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('pdf_pos_${widget.filePath.hashCode}', jsonEncode({
        'page': _currentPage,
        'total': _totalPages,
        'zoom': _zoom,
        'ts': DateTime.now().toIso8601String(),
      }));
    } catch (_) {}
  }

  void _toggleBookmark() {
    setState(() {
      if (_bookmarks.contains(_currentPage)) {
        _bookmarks.remove(_currentPage);
      } else {
        _bookmarks.add(_currentPage);
      }
      _bookmarks.sort();
    });
    _saveBookmarks();
  }

  Future<void> _saveBookmarks() async {
    if (widget.temporary) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('pdf_bm_${widget.filePath.hashCode}', jsonEncode(_bookmarks));
  }

  Future<void> _loadBookmarks() async {
    if (widget.temporary) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final data = prefs.getString('pdf_bm_${widget.filePath.hashCode}');
      if (data != null) {
        setState(() => _bookmarks = (jsonDecode(data) as List).cast<int>());
      }
    } catch (_) {}
  }

  // ── Sticky page notes & rotation ───────────────────────────────────────

  PdfPageNote? get _currentPageNote => _pageNotes[_currentPage + 1];

  String get _documentTitle {
    if (widget.title.trim().isNotEmpty) return widget.title.trim();
    return widget.filePath.split(RegExp(r'[\\/]')).last;
  }

  Future<void> _loadPageNotes() async {
    if (widget.temporary) return;
    final loaded = await PdfPageNotesService.load(widget.filePath);
    if (!mounted || loaded.isEmpty) return;
    setState(() {
      _pageNotes = {...loaded, ..._pageNotes};
    });
  }

  Future<void> _persistPageNotes() async {
    if (widget.temporary) return;
    try {
      await PdfPageNotesService.save(widget.filePath, _pageNotes);
    } catch (_) {}
  }

  Future<void> _loadRotation() async {
    if (widget.temporary) return;
    final turns = await PdfPageNotesService.loadRotation(widget.filePath);
    if (!mounted || turns == _rotationQuarterTurns) return;
    setState(() => _rotationQuarterTurns = turns);
  }

  Future<void> _persistRotation() async {
    if (widget.temporary) return;
    try {
      await PdfPageNotesService.saveRotation(widget.filePath, _rotationQuarterTurns);
    } catch (_) {}
  }

  void _rotateClockwise() {
    setState(() => _rotationQuarterTurns = (_rotationQuarterTurns + 1) % 4);
    _persistRotation();
    final label = _rotationQuarterTurns == 0
        ? 'Rotation reset'
        : 'Rotated ${_rotationQuarterTurns * 90}°';
    if (mounted) MakawToast.info(context, label);
  }

  Future<void> _showPageNoteEditor({int? pageNumber}) async {
    final pageNo = pageNumber ?? (_currentPage + 1);
    if (pageNo < 1) return;
    final existing = _pageNotes[pageNo];
    final result = await showDialog<String>(
      context: context,
      builder: (_) => _PdfPageNoteDialog(
        pageNo: pageNo,
        initialText: existing?.text ?? '',
        hasExisting: existing != null,
      ),
    );
    if (result == null || !mounted) return;
    setState(() {
      if (result.isEmpty) {
        _pageNotes.remove(pageNo);
      } else {
        _pageNotes[pageNo] = PdfPageNote(
          page: pageNo,
          text: result,
          updatedAt: DateTime.now(),
        );
      }
    });
    await _persistPageNotes();
    if (!mounted) return;
    MakawToast.success(
      context,
      result.isEmpty ? 'Deleted note for page $pageNo' : 'Saved note for page $pageNo',
    );
  }

  Future<void> _jumpToNotePage(int pageNo) async {
    if (pageNo < 1 || (_totalPages > 0 && pageNo > _totalPages)) return;
    setState(() {
      _currentPage = pageNo - 1;
      _showSidebar = false;
    });
    await _controller?.goToPage(pageNumber: pageNo, duration: const Duration(milliseconds: 140));
  }

  void _showNotesSheet() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: _kCard,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final sorted = _pageNotes.values.toList()
            ..sort((a, b) => a.page.compareTo(b.page));
          return ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.72),
            child: SafeArea(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    margin: const EdgeInsets.only(top: 8),
                    width: 32,
                    height: 4,
                    decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(2)),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 10, 8, 4),
                    child: Row(
                      children: [
                        const Icon(Icons.sticky_note_2_rounded, color: _kAccent, size: 18),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Page Notes (${sorted.length})',
                            style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w600),
                          ),
                        ),
                        TextButton.icon(
                          onPressed: sorted.isEmpty
                              ? null
                              : () {
                                  Navigator.pop(ctx);
                                  _exportNotes();
                                },
                          icon: const Icon(Icons.file_download_outlined, size: 16),
                          label: const Text('Export .md', style: TextStyle(fontSize: 12)),
                          style: TextButton.styleFrom(foregroundColor: _kAccent),
                        ),
                      ],
                    ),
                  ),
                  ListTile(
                    dense: true,
                    leading: const Icon(Icons.note_add_rounded, color: _kAccent, size: 20),
                    title: Text(
                      _pageNotes.containsKey(_currentPage + 1)
                          ? 'Edit note for page ${_currentPage + 1}'
                          : 'Add note for page ${_currentPage + 1}',
                      style: const TextStyle(color: Colors.white, fontSize: 14),
                    ),
                    onTap: () {
                      Navigator.pop(ctx);
                      _showPageNoteEditor();
                    },
                  ),
                  const Divider(color: Color(0xFF2D3748), height: 1),
                  if (sorted.isEmpty)
                    const Padding(
                      padding: EdgeInsets.fromLTRB(20, 18, 20, 24),
                      child: Text(
                        'No page notes yet. Tap the note icon or "Add note" to write a sticky note for the current page.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: _kMuted, fontSize: 12.5, height: 1.4),
                      ),
                    )
                  else
                    Flexible(
                      child: ListView.builder(
                        shrinkWrap: true,
                        padding: const EdgeInsets.only(bottom: 8),
                        itemCount: sorted.length,
                        itemBuilder: (_, i) {
                          final note = sorted[i];
                          final snippet = note.text.replaceAll(RegExp(r'\s+'), ' ');
                          return ListTile(
                            dense: true,
                            leading: const Icon(Icons.sticky_note_2_outlined, color: _kAccent, size: 18),
                            title: Text(
                              'Page ${note.page}',
                              style: const TextStyle(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w600),
                            ),
                            subtitle: Text(
                              snippet,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: Colors.white70, fontSize: 12),
                            ),
                            trailing: IconButton(
                              icon: const Icon(Icons.delete_outline_rounded, color: _kMuted, size: 18),
                              tooltip: 'Delete note',
                              onPressed: () async {
                                setState(() => _pageNotes.remove(note.page));
                                setSheetState(() {});
                                await _persistPageNotes();
                                if (!mounted) return;
                                MakawToast.success(context, 'Deleted note for page ${note.page}');
                              },
                            ),
                            onTap: () {
                              Navigator.pop(ctx);
                              _jumpToNotePage(note.page);
                            },
                          );
                        },
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _exportNotes() async {
    if (_pageNotes.values.every((n) => n.text.trim().isEmpty)) {
      if (mounted) MakawToast.info(context, 'No page notes to export');
      return;
    }
    try {
      final file = await PdfPageNotesService.exportMarkdown(
        filePath: widget.filePath,
        title: _documentTitle,
        notes: _pageNotes,
      );
      if (!mounted) return;
      final name = file.path.split(RegExp(r'[\\/]')).last;
      MakawToast.success(
        context,
        'Exported notes to $name',
        title: 'PDF Notes Exported',
        actionLabel: 'Share',
        onAction: () {
          Share.shareXFiles([XFile(file.path)], subject: 'Notes for $_documentTitle');
        },
      );
    } catch (e) {
      if (mounted) MakawToast.error(context, 'Could not export notes: $e');
    }
  }

  Future<void> _performSearch(String query) async {
    if (query.isEmpty || _document == null) {
      setState(() { _searchResults = []; _currentSearchIndex = -1; });
      return;
    }
    setState(() { _isSearching = true; _searchResults = []; });
    try {
      final results = <_SearchResult>[];
      final doc = _document!;
      for (var i = 0; i < doc.pages.length; i += 20) {
        final end = math.min(i + 20, doc.pages.length);
        for (var p = i; p < end; p++) {
          try {
            final pageText = await doc.pages[p].loadText();
            final text = pageText.fullText;
            if (text.isNotEmpty) {
              final lower = text.toLowerCase();
              final qLower = query.toLowerCase();
              var idx = 0;
              while ((idx = lower.indexOf(qLower, idx)) != -1) {
                results.add(_SearchResult(page: p, start: idx, end: idx + qLower.length));
                idx += qLower.length;
              }
            }
          } catch (_) {}
        }
        if (i + 20 < doc.pages.length) {
          await Future.delayed(Duration.zero);
          if (!mounted) return;
          setState(() => _searchResults = List.from(results));
        }
      }
      setState(() {
        _searchResults = results;
        _currentSearchIndex = results.isNotEmpty ? 0 : -1;
        _isSearching = false;
      });
      if (results.isNotEmpty) _jumpToSearchResult(0);
    } catch (_) {
      setState(() => _isSearching = false);
    }
  }

  void _jumpToSearchResult(int index) {
    if (index < 0 || index >= _searchResults.length) return;
    final result = _searchResults[index];
    setState(() => _currentSearchIndex = index);
    _controller?.goToPage(pageNumber: result.page + 1);
  }

  void _onTextSelectionChange(List<PdfTextRanges> selections) {
    if (!mounted) return;
    final nonEmpty = selections.where((s) => s.ranges.isNotEmpty).toList();
    if (nonEmpty.isEmpty) {
      if (_showSelectionMenu) {
        _clearSelectionAndMenu();
      }
      return;
    }
    final buffer = StringBuffer();
    for (final s in nonEmpty) {
      for (final r in s.ranges) {
        final full = s.pageText.fullText;
        final start = r.start < full.length ? r.start : full.length;
        final end = r.end <= full.length ? r.end : full.length;
        if (end > start) buffer.write(full.substring(start, end));
      }
    }
    final selected = buffer.toString().trim();
    if (selected.isEmpty) return;
    setState(() {
      _selectionText = selected;
      _menuTargetRect = _screenRectForSelection(nonEmpty.first);
      _showSelectionMenu = true;
    });
  }

  /// The selection menu is a Stack overlay (not a modal route) so pdfrx never
  /// loses focus and the highlight/handles survive until an explicit action or
  /// a tap-away on the canvas.

  // Map a document-space point to the viewer's local (viewport) coordinates
  // using the controller's transform matrix (the same math pdfrx uses for its
  // own text-selection overlay).
  Offset _docToViewport(Offset doc) {
    final s = _controller!.value.storage;
    final w = doc.dx * s[3] + doc.dy * s[7] + s[15];
    final px = (doc.dx * s[0] + doc.dy * s[4] + s[12]) / w;
    final py = (doc.dx * s[1] + doc.dy * s[5] + s[13]) / w;
    return Offset(px, py);
  }

  /// Maps a point in the (possibly rotated) PDF viewer's local coordinate
  /// space to the unrotated outer canvas Stack coordinates.
  Offset _viewerLocalToOuter(Offset local, Size viewSize, int quarterTurns) {
    switch (quarterTurns % 4) {
      case 1:
        return Offset(viewSize.height - local.dy, local.dx);
      case 2:
        return Offset(viewSize.width - local.dx, viewSize.height - local.dy);
      case 3:
        return Offset(local.dy, viewSize.width - local.dx);
      default:
        return local;
    }
  }

  // Screen-space rect (in the outer Stack) of a selection's bounding box.
  Rect? _screenRectForSelection(PdfTextRanges sel) {
    final ctrl = _controller;
    if (ctrl == null) return null;
    final page = sel.pageNumber;
    final docRect = ctrl.calcRectForRectInsidePage(pageNumber: page, rect: sel.bounds);
    final viewSize = ctrl.viewSize;
    final tl = _viewerLocalToOuter(
      _docToViewport(docRect.topLeft),
      viewSize,
      _rotationQuarterTurns,
    );
    final br = _viewerLocalToOuter(
      _docToViewport(docRect.bottomRight),
      viewSize,
      _rotationQuarterTurns,
    );
    return Rect.fromPoints(tl, br).translate(0, _canvasTopInset);
  }

  void _clearSelectionAndMenu() {
    setState(() {
      _showSelectionMenu = false;
      _selectionText = '';
      _menuTargetRect = null;
    });
  }

  void _toggleSearch() {
    setState(() {
      _isSearchActive = !_isSearchActive;
      if (!_isSearchActive) {
        _searchResults = [];
        _currentSearchIndex = -1;
        _searchCtrl.clear();
      }
    });
  }

  // ── Build ──────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final file = File(widget.filePath);
    if (!file.existsSync()) {
      return Scaffold(
        backgroundColor: _kDark,
        appBar: AppBar(
          title: Text(widget.title, style: const TextStyle(fontSize: 14)),
          backgroundColor: _kCard,
          leading: IconButton(tooltip: MaterialLocalizations.of(context).backButtonTooltip, icon: const Icon(Icons.arrow_back, color: Colors.white), onPressed: _hasOverlay ? _dismissOverlay : widget.onClose ?? () => Navigator.pop(context)),
        ),
        body: const Center(child: Text('File not found', style: TextStyle(color: Colors.white54))),
      );
    }

    final page = Scaffold(
      backgroundColor: _kDark,
      body: Builder(
        builder: (context) {
          ErrorWidget.builder = (FlutterErrorDetails details) {
            debugPrint('=== PDF VIEWER ERROR ===');
            debugPrint('${details.exception}');
            debugPrint('${details.stack}');
            return Container(
              color: _kDark,
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(Icons.error_outline, color: Colors.redAccent, size: 48),
                  const SizedBox(height: 16),
                  const Text('PDF Viewer Error', style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 8),
                  Text('${details.exception}', style: const TextStyle(color: Colors.white70, fontSize: 12), textAlign: TextAlign.center),
                ],
              ),
            );
          };
          // Chrome is an overlay. To keep the first page's header (and every
          // page's top) visible below the top bar instead of hidden behind it,
          // the canvas is inset below the top chrome rather than overlapped.
          final chromeInsetTop = _showChrome
              ? MediaQuery.of(context).padding.top + _kBarHeight + (_isSearchActive ? 48.0 : 0.0)
              : 0.0;
          _canvasTopInset = chromeInsetTop;
          return Stack(
            children: [
              // Canvas — full screen (or inset below top chrome), tap to toggle chrome
              Positioned(
                top: chromeInsetTop,
                left: 0,
                right: 0,
                bottom: 0,
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onDoubleTapDown: (d) => _doubleTapGlobalPos = d.globalPosition,
                  onDoubleTap: _toggleDoubleTapZoom,
                  onTap: () {
                    if (_showSelectionMenu) {
                      _clearSelectionAndMenu();
                      return;
                    }
                    if (_showSidebar) {
                      setState(() => _showSidebar = false);
                    } else {
                      _toggleChrome();
                    }
                  },
                  child: RotatedBox(
                    key: const ValueKey('pdf-rotated-viewer'),
                    quarterTurns: _rotationQuarterTurns,
                    child: PdfViewer.file(
                    widget.filePath,
                    params: PdfViewerParams(
                      enableTextSelection: true,
                      linkHandlerParams: PdfLinkHandlerParams(
                        enableAutoLinkDetection: true,
                        onLinkTap: (link) {
                          if (link.url != null) {
                            MakawExternalLinks.open(
                              context,
                              link.url.toString(),
                              sourceTitle: widget.title,
                            );
                          } else if (link.dest != null) {
                            _controller?.goToDest(link.dest);
                          }
                        },
                      ),
                      boundaryMargin: const EdgeInsets.all(double.infinity),
                      minScale: 0.25,
                      maxScale: 6.0,
                      useAlternativeFitScaleAsMinScale: true,
                      panAxis: PanAxis.free,
                      panEnabled: true,
                      scaleEnabled: true,
                      backgroundColor: _kDark,
                      calculateInitialZoom: (document, controller, fitZoom, coverZoom) {
                        if (document.pages.isEmpty) return fitZoom;
                        final idx = _currentPage.clamp(0, document.pages.length - 1);
                        return computePdfFitWidthZoom(
                          viewportWidth: controller.viewSize.width,
                          pageWidth: document.pages[idx].width,
                          margin: controller.params.margin,
                        );
                      },
                      onViewSizeChanged: (viewSize, oldSize, ctrl) {
                        if (oldSize == null ||
                            (oldSize.width - viewSize.width).abs() < 8.0) {
                          return;
                        }
                        if (_document == null || _document!.pages.isEmpty) return;
                        final idx = _currentPage.clamp(0, _document!.pages.length - 1);
                        final fitWidth = computePdfFitWidthZoom(
                          viewportWidth: viewSize.width,
                          pageWidth: _document!.pages[idx].width,
                          margin: ctrl.params.margin,
                        );
                        unawaited(
                          ctrl.setZoom(
                            ctrl.centerPosition,
                            fitWidth,
                            duration: const Duration(milliseconds: 120),
                          ),
                        );
                      },
                      errorBannerBuilder: (context, error, stackTrace, documentRef) =>
                          const Center(
                            child: Padding(
                              padding: EdgeInsets.all(24),
                              child: Text(
                                'Could not render this PDF document.',
                                textAlign: TextAlign.center,
                                style: TextStyle(color: Colors.white70, fontSize: 14),
                              ),
                            ),
                          ),
                      pageAnchor: PdfPageAnchor.top,
                      // Render slightly above fit-to-screen for readable text,
                      // but cap it well below the raw devicePixelRatio so a
                      // high-dpi device doesn't rasterize every page at 3x —
                      // that stalls pan/scroll. Offscreen pages get re-rendered
                      // sharper by pdfrx as the user zooms.
                      getPageRenderingScale: (context, page, controller, estimatedScale) {
                        final base = estimatedScale <= 0 ? 1.0 : estimatedScale;
                        final target = base * 1.5;
                        return target > 3.0 ? 3.0 : target;
                      },
                      onDocumentChanged: _onDocumentChanged,
                      onPageChanged: (pageNumber) {
                        if (pageNumber != null) {
                          setState(() {
                            _currentPage = (pageNumber - 1).clamp(0, math.max(0, _totalPages - 1));
                            if (!_isScrubbing) {
                              try {
                                final ctrl = _controller;
                                if (ctrl != null) {
                                  _fileProgress = computePdfProgressFraction(
                                    currentPageZeroBased: _currentPage,
                                    totalPages: _totalPages,
                                    scrollOffset: ctrl.visibleRect.top,
                                    maxScrollExtent: ctrl.documentSize.height - ctrl.visibleRect.height,
                                  );
                                } else {
                                  _fileProgress = computePdfProgressFraction(
                                    currentPageZeroBased: _currentPage,
                                    totalPages: _totalPages,
                                  );
                                }
                              } catch (_) {
                                _fileProgress = computePdfProgressFraction(
                                  currentPageZeroBased: _currentPage,
                                  totalPages: _totalPages,
                                );
                              }
                            }
                          });
                          _savePosition();
                        }
                      },
                      onTextSelectionChange: _onTextSelectionChange,
                      onViewerReady: (doc, ctrl) {
                        _controller = ctrl;
                        _totalPages = doc.pages.length;
                        _document = doc;
                        _attachControllerListener(ctrl);
                        if (mounted) {
                          setState(() {
                            _isLoading = false;
                            _fileProgress = computePdfProgressFraction(
                              currentPageZeroBased: _currentPage,
                              totalPages: _totalPages,
                            );
                          });
                        }
                        _restorePosition();
                      },
                    ),
                    ),
                  ),
                ),
              ),

              // Sidebar drawer (slides from left)
              if (_showSidebar) _buildSidebar(),

              // Chrome overlay — fades in/out
              if (_showChrome) ...[
                _buildTopBar(),
                _buildBottomBar(),
              ],

              // Minimal always-on edge reading progress hairline while chrome is tucked
              if (!_showChrome && _totalPages > 0)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: IgnorePointer(
                    child: LinearProgressIndicator(
                      value: _fileProgress.clamp(0.0, 1.0),
                      minHeight: 2.5,
                      backgroundColor: Colors.white10,
                      color: _kAccent,
                    ),
                  ),
                ),

              // Loading
              if (_isLoading)
                Center(
                  child: Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(color: _kCard.withOpacity(0.8), borderRadius: BorderRadius.circular(12)),
                    child: const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2, color: _kAccent)),
                  ),
                ),

                // Floating text-selection context menu (Stack overlay — non-modal).
                if (_showSelectionMenu && _menuTargetRect != null)
                  _buildFloatingSelectionMenu(),

                // Persistent TTS HUD (mounted by header & context Read Aloud).
                if (_showTtsHud) _buildTtsHud(),
            ],
          );
        },
      ),
    );
    return PopScope(
      canPop: !_hasOverlay,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _dismissOverlay();
      },
      child: page,
    );
  }

  bool get _hasOverlay =>
      _showTtsHud || _showSelectionMenu || _showSidebar || _isSearchActive;

  void _dismissOverlay() {
    if (_showTtsHud) { _dismissTtsHud(); }
    else if (_showSelectionMenu) { _clearSelectionAndMenu(); }
    else if (_showSidebar) { setState(() => _showSidebar = false); }
    else if (_isSearchActive) { _toggleSearch(); }
  }

  // ── Top Bar ────────────────────────────────────────────────────────────

  Widget _buildTopBar() {
    final topPad = MediaQuery.of(context).padding.top;
    return Positioned(
      top: 0, left: 0, right: 0,
      child: AnimatedBuilder(
        animation: _chromeFade,
        builder: (_, __) => Opacity(
          opacity: _chromeFade.value,
          child: Container(
            padding: EdgeInsets.only(top: topPad),
            color: _kDark,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Primary row: back | title | actions
                SizedBox(
                  height: _kBarHeight,
                  child: Row(
                    children: [
                      const SizedBox(width: 4),
                      IconButton(
                        icon: const Icon(Icons.arrow_back_ios_new, color: Colors.white, size: 20),
                        tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                        onPressed: _hasOverlay ? _dismissOverlay : widget.onClose ?? () => Navigator.pop(context),
                        splashRadius: 20,
                      ),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          widget.title.isNotEmpty ? widget.title : widget.filePath.split('\\').last.split('/').last,
                          style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w500),
                          overflow: TextOverflow.ellipsis,
                          maxLines: 1,
                        ),
                      ),
                      IconButton(
                        icon: Icon(
                          _bookmarks.contains(_currentPage) ? Icons.bookmark : Icons.bookmark_border,
                          color: _bookmarks.contains(_currentPage) ? _kAccent : Colors.white70,
                          size: 20,
                        ),
                        onPressed: _toggleBookmark,
                        splashRadius: 18,
                      ),
                      IconButton(
                        constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
                        padding: EdgeInsets.zero,
                        icon: Icon(
                          _currentPageNote != null
                              ? Icons.sticky_note_2_rounded
                              : Icons.sticky_note_2_outlined,
                          color: _currentPageNote != null ? _kAccent : Colors.white70,
                          size: 20,
                        ),
                        tooltip: _currentPageNote != null
                            ? 'Edit note for page ${_currentPage + 1}'
                            : 'Add note for page ${_currentPage + 1}',
                        onPressed: _showPageNoteEditor,
                        splashRadius: 18,
                      ),
                      IconButton(
                        icon: const Icon(Icons.search_rounded, color: Colors.white70, size: 20),
                        onPressed: _toggleSearch,
                        splashRadius: 18,
                      ),
                      IconButton(
                        icon: const Icon(Icons.more_vert_rounded, color: Colors.white70, size: 20),
                        onPressed: _showMenuSheet,
                        splashRadius: 18,
                      ),
                      const SizedBox(width: 4),
                    ],
                  ),
                ),

                // Search bar (slides in below)
                if (_isSearchActive) _buildSearchBar(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ── Search Bar ─────────────────────────────────────────────────────────

  Widget _buildSearchBar() {
    return Container(
      height: 48,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              controller: _searchCtrl,
              autofocus: true,
              style: const TextStyle(color: Colors.white, fontSize: 14),
              decoration: InputDecoration(
                hintText: 'Search in document...',
                hintStyle: const TextStyle(color: _kMuted, fontSize: 13),
                prefixIcon: const Padding(
                  padding: EdgeInsets.only(left: 8, right: 4),
                  child: Icon(Icons.search, color: _kMuted, size: 18),
                ),
                prefixIconConstraints: const BoxConstraints(minWidth: 32, minHeight: 0),
                suffixIcon: _searchCtrl.text.isNotEmpty
                    ? GestureDetector(
                        onTap: () { _searchCtrl.clear(); _performSearch(''); },
                        child: const Padding(
                          padding: EdgeInsets.only(right: 8),
                          child: Icon(Icons.close, color: _kMuted, size: 16),
                        ),
                      )
                    : null,
                filled: true,
                fillColor: _kCard,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide.none),
                contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 0),
                isDense: true,
              ),
              onSubmitted: _performSearch,
              onChanged: (v) {
                if (v.length >= 3) _performSearch(v);
              },
            ),
          ),
          if (_searchResults.isNotEmpty) ...[
            const SizedBox(width: 8),
            Text(
              '${_currentSearchIndex + 1}/${_searchResults.length}',
              style: const TextStyle(color: _kMuted, fontSize: 12),
            ),
            const SizedBox(width: 2),
            SizedBox(
              width: 36, height: 36,
              child: IconButton(
                padding: EdgeInsets.zero,
                iconSize: 18,
                icon: const Icon(Icons.keyboard_arrow_up, color: Colors.white70),
                onPressed: _currentSearchIndex > 0 ? () => _jumpToSearchResult(_currentSearchIndex - 1) : null,
              ),
            ),
            SizedBox(
              width: 36, height: 36,
              child: IconButton(
                padding: EdgeInsets.zero,
                iconSize: 18,
                icon: const Icon(Icons.keyboard_arrow_down, color: Colors.white70),
                onPressed: _currentSearchIndex < _searchResults.length - 1 ? () => _jumpToSearchResult(_currentSearchIndex + 1) : null,
              ),
            ),
          ] else if (_isSearching) ...[
            const SizedBox(width: 12),
            const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 1.5, color: _kAccent)),
          ],
        ],
      ),
    );
  }

  // ── Bottom Bar ─────────────────────────────────────────────────────────

  Future<void> _showJumpToPageDialog() async {
    if (_totalPages <= 1) return;
    final ctrl = TextEditingController(text: '${_currentPage + 1}');
    final target = await showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _kCard,
        title: const Text('Go to Page', style: TextStyle(color: Colors.white, fontSize: 16)),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          keyboardType: TextInputType.number,
          style: const TextStyle(color: Colors.white),
          decoration: InputDecoration(
            hintText: '1 - $_totalPages',
            hintStyle: const TextStyle(color: _kMuted),
            filled: true,
            fillColor: _kDark,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
          ),
          onSubmitted: (v) => Navigator.pop(ctx, int.tryParse(v.trim())),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, int.tryParse(ctrl.text.trim())),
            child: const Text('Go'),
          ),
        ],
      ),
    );
    if (target != null && target >= 1 && target <= _totalPages) {
      final idx = target - 1;
      setState(() {
        _currentPage = idx;
        _fileProgress = computePdfProgressFraction(
          currentPageZeroBased: idx,
          totalPages: _totalPages,
        );
      });
      await _controller?.goToPage(pageNumber: target, duration: const Duration(milliseconds: 160));
      _savePosition();
    }
  }

  Widget _buildBottomBar() {
    final bottomPad = MediaQuery.of(context).padding.bottom;
    final activeFraction = (_isScrubbing ? _scrubFraction : _fileProgress).clamp(0.0, 1.0);
    final displayPageZero = _isScrubbing
        ? resolvePdfPageForFraction(_scrubFraction, _totalPages)
        : _currentPage;
    final pct = (activeFraction * 100).round();

    return Positioned(
      bottom: 0,
      left: 0,
      right: 0,
      child: AnimatedBuilder(
        animation: _chromeFade,
        builder: (_, __) => Opacity(
          opacity: _chromeFade.value,
          child: Container(
            padding: EdgeInsets.fromLTRB(8, 4, 8, bottomPad + 6),
            decoration: BoxDecoration(
              color: _kDark.withOpacity(0.95),
              border: const Border(top: BorderSide(color: Color(0xFF23263B), width: 0.7)),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_isScrubbing && _totalPages > 0)
                  Container(
                    margin: const EdgeInsets.only(bottom: 2),
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                    decoration: BoxDecoration(
                      color: _kCard,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: _kAccent.withOpacity(0.45)),
                    ),
                    child: Text(
                      'Page ${displayPageZero + 1} of $_totalPages  ·  $pct%',
                      style: const TextStyle(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.w600),
                    ),
                  ),
                SliderTheme(
                  data: SliderThemeData(
                    trackHeight: 2.5,
                    activeTrackColor: _kAccent,
                    inactiveTrackColor: _kAccent.withOpacity(0.22),
                    thumbColor: _kAccent,
                    thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
                    overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
                    overlayColor: _kAccent.withOpacity(0.18),
                  ),
                  child: Slider(
                    value: activeFraction,
                    min: 0.0,
                    max: 1.0,
                    onChangeStart: _totalPages <= 1
                        ? null
                        : (v) => setState(() {
                              _isScrubbing = true;
                              _scrubFraction = v.clamp(0.0, 1.0);
                            }),
                    onChanged: _totalPages <= 1
                        ? null
                        : (v) {
                            final targetIdx = resolvePdfPageForFraction(v, _totalPages);
                            setState(() {
                              _isScrubbing = true;
                              _scrubFraction = v.clamp(0.0, 1.0);
                              _fileProgress = _scrubFraction;
                              _currentPage = targetIdx;
                            });
                            _controller?.goToPage(
                              pageNumber: targetIdx + 1,
                              duration: Duration.zero,
                            );
                          },
                    onChangeEnd: _totalPages <= 1
                        ? null
                        : (v) {
                            final targetIdx = resolvePdfPageForFraction(v, _totalPages);
                            setState(() {
                              _isScrubbing = false;
                              _currentPage = targetIdx;
                              _fileProgress = v.clamp(0.0, 1.0);
                            });
                            _controller?.goToPage(
                              pageNumber: targetIdx + 1,
                              duration: const Duration(milliseconds: 120),
                            );
                            _savePosition();
                          },
                  ),
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      iconSize: 20,
                      color: Colors.white70,
                      onPressed: _currentPage > 0
                          ? () => _controller?.goToPage(pageNumber: _currentPage, duration: const Duration(milliseconds: 140))
                          : null,
                      icon: const Icon(Icons.chevron_left_rounded),
                      tooltip: 'Previous Page',
                    ),
                    InkWell(
                      onTap: _showJumpToPageDialog,
                      borderRadius: BorderRadius.circular(14),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                        decoration: BoxDecoration(
                          color: _kCard,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Text(
                          _totalPages > 0
                              ? 'Page ${displayPageZero + 1} / $_totalPages  ·  $pct%'
                              : 'Loading...',
                          style: const TextStyle(color: Colors.white70, fontSize: 12, fontWeight: FontWeight.w600),
                        ),
                      ),
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      iconSize: 19,
                      color: Colors.white70,
                      onPressed: _fitPageWidth,
                      icon: const Icon(Icons.fit_screen_rounded),
                      tooltip: 'Fit Width',
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      iconSize: 20,
                      color: Colors.white70,
                      onPressed: _currentPage < _totalPages - 1
                          ? () => _controller?.goToPage(pageNumber: _currentPage + 2, duration: const Duration(milliseconds: 140))
                          : null,
                      icon: const Icon(Icons.chevron_right_rounded),
                      tooltip: 'Next Page',
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  double _currentFitWidthScale() {
    final ctrl = _controller;
    final doc = _document;
    if (ctrl == null || doc == null || doc.pages.isEmpty) return 1.0;
    final idx = _currentPage.clamp(0, doc.pages.length - 1);
    return computePdfFitWidthZoom(
      viewportWidth: ctrl.viewSize.width,
      pageWidth: doc.pages[idx].width,
      margin: ctrl.params.margin,
    );
  }

  void _fitPageWidth() {
    final ctrl = _controller;
    if (ctrl == null) return;
    final target = _currentFitWidthScale();
    unawaited(
      ctrl.setZoom(
        ctrl.centerPosition,
        target,
        duration: const Duration(milliseconds: 180),
      ),
    );
  }

  void _toggleDoubleTapZoom() {
    final ctrl = _controller;
    if (ctrl == null) return;
    final fitWidth = _currentFitWidthScale();
    final isZoomedIn = _zoom > fitWidth * 1.25;
    final nextZoom = isZoomedIn ? fitWidth : (fitWidth * 2.0).clamp(fitWidth, 5.0);
    final focal = _doubleTapGlobalPos != null
        ? ctrl.globalToDocument(_doubleTapGlobalPos!) ?? ctrl.centerPosition
        : ctrl.centerPosition;
    unawaited(
      ctrl.setZoom(
        focal,
        nextZoom,
        duration: const Duration(milliseconds: 200),
      ),
    );
  }

  // ── Bottom Sheet Menu ──────────────────────────────────────────────────

  void _showMenuSheet() {
    showModalBottomSheet(
      context: context,
      backgroundColor: _kCard,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) => ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.8),
        child: SafeArea(
        child: SingleChildScrollView(
          child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Handle
            Container(
              margin: const EdgeInsets.only(top: 8),
              width: 32, height: 4,
              decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(2)),
            ),
            const SizedBox(height: 16),

            // Zoom info
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Row(
                children: [
                  const Icon(Icons.zoom_out_map, color: _kMuted, size: 18),
                  const SizedBox(width: 12),
                  const Text('Zoom', style: TextStyle(color: _kMuted, fontSize: 13)),
                  const Spacer(),
                  TextButton(
                    onPressed: () {
                      _fitPageWidth();
                      setSheetState(() {});
                    },
                    child: const Text('Fit', style: TextStyle(color: _kAccent, fontSize: 12)),
                  ),
                  // Zoom buttons
                  _menuZoomBtn(Icons.remove, () {
                    _controller?.setZoom(_controller?.centerPosition ?? Offset.zero, _zoom / 1.2);
                    setSheetState(() {});
                  }),
                  Container(
                    margin: const EdgeInsets.symmetric(horizontal: 8),
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
                    decoration: BoxDecoration(color: _kDark, borderRadius: BorderRadius.circular(4)),
                    child: Text('${(_zoom * 100).round()}%', style: const TextStyle(color: Colors.white70, fontSize: 12)),
                  ),
                  _menuZoomBtn(Icons.add, () {
                    _controller?.setZoom(_controller?.centerPosition ?? Offset.zero, _zoom * 1.2);
                    setSheetState(() {});
                  }),
                ],
              ),
            ),

            const SizedBox(height: 4),
            const Divider(color: Color(0xFF2D3748), height: 1),
            const SizedBox(height: 4),

            _menuTile(Icons.grid_view_rounded, 'Organize Pages', () {
              Navigator.pop(ctx);
              Navigator.push(context, MaterialPageRoute(builder: (_) => PdfOrganizerPage(filePath: widget.filePath)));
            }),
            _menuTile(Icons.merge_type_rounded, 'Merge PDFs', () {
              Navigator.pop(ctx);
              Navigator.push(context, MaterialPageRoute(builder: (_) => const PdfMergerPage()));
            }),
            _menuTile(Icons.record_voice_over_rounded, 'Read Aloud', () {
              Navigator.pop(ctx);
              _mountTtsHud();
            }),
            _menuTile(
              Icons.sticky_note_2_rounded,
              _pageNotes.isEmpty ? 'Page Notes' : 'Page Notes (${_pageNotes.length})',
              () {
                Navigator.pop(ctx);
                _showNotesSheet();
              },
            ),
            _menuTile(
              Icons.note_add_rounded,
              _currentPageNote == null
                  ? 'Add Note for Page ${_currentPage + 1}'
                  : 'Edit Note for Page ${_currentPage + 1}',
              () {
                Navigator.pop(ctx);
                _showPageNoteEditor();
              },
            ),
            _menuTile(Icons.file_download_outlined, 'Export Notes (.md)', () {
              Navigator.pop(ctx);
              _exportNotes();
            }),
            _menuTile(
              Icons.rotate_right_rounded,
              _rotationQuarterTurns == 0
                  ? 'Rotate 90°'
                  : 'Rotate 90° (now ${_rotationQuarterTurns * 90}°)',
              () {
                _rotateClockwise();
                setSheetState(() {});
              },
            ),
            _menuTile(Icons.info_outline_rounded, 'Document Info', () {
              Navigator.pop(ctx);
              _showDocumentInfo();
            }),
            const SizedBox(height: 8),
          ],
        ),
        ),
        ),
        ),
      ),
    );
  }

  Widget _menuZoomBtn(IconData icon, VoidCallback onPressed) {
    return SizedBox(
      width: 36, height: 36,
      child: IconButton(
        padding: EdgeInsets.zero,
        iconSize: 18,
        icon: Icon(icon, color: Colors.white70),
        onPressed: onPressed,
      ),
    );
  }

  Widget _menuTile(IconData icon, String label, VoidCallback onTap) {
    return ListTile(
      leading: Icon(icon, color: _kMuted, size: 20),
      title: Text(label, style: const TextStyle(color: Colors.white, fontSize: 14)),
      dense: true,
      onTap: onTap,
    );
  }

  // ── Sidebar ────────────────────────────────────────────────────────────

  Widget _buildSidebar() {
    return Positioned(
      top: MediaQuery.of(context).padding.top,
      left: 0, bottom: 0,
      width: 260,
      child: GestureDetector(
        onTap: () {},
        child: Container(
          decoration: const BoxDecoration(
            color: _kCard,
            boxShadow: [BoxShadow(color: Colors.black54, blurRadius: 12, offset: Offset(4, 0))],
          ),
          child: Column(
            children: [
              // Tabs
              SizedBox(
                height: 40,
                child: Row(
                  children: [
                    _sidebarTabBtn(0, Icons.grid_view_rounded, 'Pages'),
                    _sidebarTabBtn(1, Icons.toc_rounded, 'Outline'),
                    _sidebarTabBtn(2, Icons.bookmark_rounded, 'Marks'),
                  ],
                ),
              ),
              const Divider(color: Color(0xFF2D3748), height: 1),
              Expanded(child: _buildSidebarContent()),
            ],
          ),
        ),
      ),
    );
  }

  Widget _sidebarTabBtn(int idx, IconData icon, String label) {
    final active = _sidebarTab == idx;
    return Expanded(
      child: GestureDetector(
        onTap: () => setState(() => _sidebarTab = idx),
        child: Container(
          alignment: Alignment.center,
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: active ? _kAccent : Colors.transparent, width: 2)),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: active ? _kAccent : _kMuted, size: 14),
              const SizedBox(width: 4),
              Text(label, style: TextStyle(color: active ? _kAccent : _kMuted, fontSize: 11, fontWeight: FontWeight.w500)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSidebarContent() {
    switch (_sidebarTab) {
      case 0: return _buildThumbnailsList();
      case 1: return _buildOutlinesList();
      case 2: return _buildBookmarksList();
      default: return const SizedBox();
    }
  }

  Widget _buildThumbnailsList() {
    if (_document == null) return const Center(child: CircularProgressIndicator(color: _kAccent, strokeWidth: 1.5));
    final pages = _document!.pages;
    return ListView.builder(
      padding: const EdgeInsets.all(8),
      itemCount: pages.length,
      itemBuilder: (_, i) {
        final isActive = i == _currentPage;
        return GestureDetector(
          onTap: () {
            _controller?.goToPage(pageNumber: i + 1);
            setState(() => _showSidebar = false);
          },
          child: Container(
            margin: const EdgeInsets.only(bottom: 6),
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: isActive ? _kAccent.withOpacity(0.15) : Colors.transparent,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: isActive ? _kAccent : const Color(0xFF2D3748), width: 1),
            ),
            child: Column(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: SizedBox(
                    height: 100,
                    child: PdfPageView(
                      document: _document!,
                      pageNumber: i + 1,
                      alignment: Alignment.center,
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '${i + 1}',
                      style: TextStyle(
                        color: isActive ? _kAccent : _kMuted,
                        fontSize: 11,
                        fontWeight: isActive ? FontWeight.w600 : FontWeight.w400,
                      ),
                    ),
                    if (_pageNotes.containsKey(i + 1)) ...[
                      const SizedBox(width: 4),
                      const Icon(Icons.sticky_note_2_rounded, color: Color(0xFFFBBF24), size: 11),
                    ],
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildOutlinesList() {
    if (_document == null) return const Center(child: CircularProgressIndicator(color: _kAccent, strokeWidth: 1.5));
    return ListView.builder(
      padding: const EdgeInsets.all(8),
      itemCount: _document!.pages.length,
      itemBuilder: (_, i) {
        return ListTile(
          dense: true,
          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 0),
          leading: Text('${i + 1}', style: const TextStyle(color: _kMuted, fontSize: 12)),
          title: Text('Page ${i + 1}', style: const TextStyle(color: Colors.white, fontSize: 13)),
          onTap: () {
            _controller?.goToPage(pageNumber: i + 1);
            setState(() => _showSidebar = false);
          },
        );
      },
    );
  }

  Widget _buildBookmarksList() {
    if (_bookmarks.isEmpty) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.bookmark_border_rounded, color: _kMuted, size: 32),
            SizedBox(height: 8),
            Text('No bookmarks', style: TextStyle(color: _kMuted, fontSize: 13)),
            SizedBox(height: 2),
            Text('Tap bookmark icon to save pages', style: TextStyle(color: _kMuted, fontSize: 11)),
          ],
        ),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.all(8),
      itemCount: _bookmarks.length,
      itemBuilder: (_, i) {
        final page = _bookmarks[i];
        return ListTile(
          dense: true,
          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 0),
          leading: const Icon(Icons.bookmark_rounded, color: _kAccent, size: 16),
          title: Text('Page ${page + 1}', style: const TextStyle(color: Colors.white, fontSize: 13)),
          trailing: GestureDetector(
            onTap: () {
              setState(() => _bookmarks.remove(page));
              _saveBookmarks();
            },
            child: const Icon(Icons.close_rounded, color: _kMuted, size: 16),
          ),
          onTap: () {
            _controller?.goToPage(pageNumber: page + 1);
            setState(() => _showSidebar = false);
          },
        );
      },
    );
  }

  // ── Document Info ──────────────────────────────────────────────────────

  void _showDocumentInfo() {
    final file = File(widget.filePath);
    final size = file.lengthSync();
    final sizeStr = size > 1024 * 1024
        ? '${(size / (1024 * 1024)).toStringAsFixed(1)} MB'
        : '${(size / 1024).toStringAsFixed(1)} KB';
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _kCard,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        title: const Text('Document Info', style: TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w600)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _infoRow('File', widget.filePath.split('\\').last.split('/').last),
            _infoRow('Pages', '$_totalPages'),
            _infoRow('Size', sizeStr),
            _infoRow('Zoom', '${(_zoom * 100).round()}%'),
            _infoRow('Bookmarks', '${_bookmarks.length}'),
            _infoRow('Page notes', '${_pageNotes.length}'),
            if (_rotationQuarterTurns != 0)
              _infoRow('Rotation', '${_rotationQuarterTurns * 90}°'),
            if (_searchResults.isNotEmpty) _infoRow('Search matches', '${_searchResults.length}'),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Close', style: TextStyle(color: _kAccent)),
          ),
        ],
      ),
    );
  }

  Widget _infoRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: const TextStyle(color: _kMuted, fontSize: 13)),
          const SizedBox(width: 16),
          Flexible(child: Text(value, style: const TextStyle(color: Colors.white, fontSize: 13), overflow: TextOverflow.ellipsis)),
        ],
      ),
    );
  }

  // ── Read Aloud ─────────────────────────────────────────────────────────

  void _showToast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(msg, maxLines: 2, overflow: TextOverflow.ellipsis),
      duration: const Duration(seconds: 2),
      behavior: SnackBarBehavior.floating,
    ));
  }

  Future<PdfPageText?> _loadPageTextCached(int pageIndex) async {
    if (_document == null ||
        pageIndex < 0 ||
        pageIndex >= _document!.pages.length) {
      return null;
    }
    final cached = _pageTextCache[pageIndex];
    if (cached != null) return cached;
    try {
      final pt = await _document!.pages[pageIndex].loadText();
      _pageTextCache[pageIndex] = pt;
      return pt;
    } catch (_) {
      return null;
    }
  }

  NarrationPlan _buildPdfPagePlanSync(
    int pageIndex,
    PdfPage page,
    PdfPageText pt,
    NarrationMode mode,
  ) {
    final boxes = <PdfTextBox>[
      for (final f in pt.fragments)
        PdfTextBox(
          text: f.text,
          left: f.bounds.left,
          top: f.bounds.top,
          right: f.bounds.right,
          bottom: f.bounds.bottom,
        ),
    ];
    return PdfNarrationExtractor.extractPage(
      pageNumber: pageIndex + 1,
      boxes: boxes,
      pageWidth: page.width,
      pageHeight: page.height,
      mode: mode,
      fallbackPlainText: pt.fullText,
    );
  }

  Future<String> _pageText(int pageIndex) async {
    final pt = await _loadPageTextCached(pageIndex);
    return pt?.fullText.trim() ?? '';
  }

  // -- Persistent TTS HUD ------------------------------------------------

  void _mountTtsHud() {
    setState(() => _showTtsHud = true);
  }

  Future<void> _dismissTtsHud() async {
    await TextActionService.stopSpeaking();
    if (!mounted) return;
    setState(() {
      _showTtsHud = false;
      _hudText = '';
      _hudSource = '';
      if (_showSelectionMenu) {
        _clearSelectionAndMenu();
      }
    });
  }

  Future<void> _playHudTarget(String text, String source) async {
    final clean = text.trim();
    if (clean.isEmpty) {
      _showToast('No selectable text on this page');
      if (mounted) setState(() {});
      return;
    }
    NarrationPlan buildSelectionPlan(NarrationMode mode) =>
        PdfNarrationExtractor.extractPlainText(
          pageNumber: _currentPage + 1,
          plainText: clean,
          mode: mode,
        );
    final initialPlan = buildSelectionPlan(_narrationMode);
    setState(() {
      _showTtsHud = true;
      _hudText = initialPlan.fullTranscript.isNotEmpty
          ? initialPlan.fullTranscript
          : clean;
      _hudSource = source;
    });
    await TextActionService.playNarrationPlan(
      initialPlan,
      planBuilder: buildSelectionPlan,
    );
  }

  Future<void> _playPageInHud() async {
    if (_document == null ||
        _currentPage < 0 ||
        _currentPage >= _document!.pages.length) {
      _showToast('No selectable text on this page');
      return;
    }

    var activePage = _currentPage;
    final firstPt = await _loadPageTextCached(activePage);
    if (firstPt == null || firstPt.fullText.trim().isEmpty) {
      _showToast('No selectable text on this page');
      if (mounted) setState(() {});
      return;
    }

    NarrationPlan planForPage(int idx, PdfPageText pt, NarrationMode mode) =>
        _buildPdfPagePlanSync(idx, _document!.pages[idx], pt, mode);

    final initialPlan = planForPage(activePage, firstPt, _narrationMode);
    if (initialPlan.spokenBlocks.isEmpty &&
        planForPage(activePage, firstPt, NarrationMode.verbatim)
            .spokenBlocks
            .isEmpty) {
      _showToast('No selectable text on this page');
      if (mounted) setState(() {});
      return;
    }

    if (mounted) {
      setState(() {
        _showTtsHud = true;
        _hudText = initialPlan.fullTranscript;
        _hudSource = 'Page ${activePage + 1}';
      });
    }

    await TextActionService.playNarrationPlan(
      initialPlan,
      planBuilder: (mode) => planForPage(
        activePage,
        _pageTextCache[activePage] ?? firstPt,
        mode,
      ),
      onLoadNextPage: () async {
        final doc = _document;
        if (doc == null) return null;
        var nextIdx = activePage + 1;
        while (nextIdx < doc.pages.length) {
          final nextPt = await _loadPageTextCached(nextIdx);
          if (nextPt != null && nextPt.fullText.trim().isNotEmpty) {
            final mode =
                TextActionService.activeNarrationMode ?? _narrationMode;
            final nextPlan = planForPage(nextIdx, nextPt, mode);
            if (nextPlan.spokenBlocks.isNotEmpty ||
                planForPage(nextIdx, nextPt, NarrationMode.verbatim)
                    .spokenBlocks
                    .isNotEmpty) {
              activePage = nextIdx;
              unawaited(
                _controller?.goToPage(pageNumber: nextIdx + 1) ??
                    Future<void>.value(),
              );
              if (mounted) {
                setState(() {
                  _currentPage = nextIdx;
                  _hudSource = 'Page ${nextIdx + 1}';
                  _hudText = nextPlan.fullTranscript;
                });
              }
              return nextPlan;
            }
          }
          nextIdx++;
        }
        return null;
      },
    );
  }

  Future<void> _playSelectionInHud() async {
    if (_selectionText.isEmpty) return;
    await _playHudTarget(_selectionText, 'Selection');
  }

  // Context-menu Read Aloud: read the selection if present, else intelligently
  // read the current page and continue smoothly into subsequent pages.
  Future<void> _readContextAloud() async {
    if (_selectionText.isNotEmpty) {
      await _playHudTarget(_selectionText, 'Selection');
    } else {
      await _playPageInHud();
    }
  }

  // -- Floating selection context menu -----------------------------------

  bool get _isSingleWord => _selectionText.split(RegExp(r'\s+')).length == 1;

  Widget _buildFloatingSelectionMenu() {
    final target = _menuTargetRect!;
    final screen = MediaQuery.of(context).size;
    const menuHeight = 48.0;
    // Place the menu above or below the selection so it never occludes it.
    final placeAbove = target.top - menuHeight - 12 >= 0;
    final top = placeAbove ? target.top - menuHeight - 12 : target.bottom + 12;
    var left = target.left - 8;
    if (left < 0) left = 0;
    if (left > screen.width - 300) left = screen.width - 300;

    return Positioned(
      top: top,
      left: left,
      child: Material(
        elevation: 8,
        borderRadius: BorderRadius.circular(12),
        color: const Color(0xFF1E293B),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _selectionMenuItem(Icons.content_copy_rounded, 'Copy', () {
              TextActionService.copyToClipboard(_selectionText);
              _clearSelectionAndMenu();
              _showToast('Copied to clipboard');
            }),
            _selectionMenuItem(Icons.record_voice_over_rounded, 'Read Aloud', _readContextAloud),
            if (_isSingleWord)
              _selectionMenuItem(Icons.volume_up_rounded, 'Pronounce', () {
                _clearSelectionAndMenu();
                TextActionService.pronounce(_selectionText);
              }),
          ],
        ),
      ),
    );
  }

  Widget _selectionMenuItem(IconData icon, String label, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 18, color: Colors.white),
            const SizedBox(width: 6),
            Text(label, style: const TextStyle(color: Colors.white, fontSize: 12)),
          ],
        ),
      ),
    );
  }

  Widget _hudBtn(IconData icon, String label, VoidCallback? onTap) {
    final color = onTap == null ? const Color(0xFF475569) : const Color(0xFF22D3EE);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: color, size: 20),
            const SizedBox(height: 2),
            Text(label, style: TextStyle(color: color, fontSize: 10)),
          ],
        ),
      ),
    );
  }

  Widget _buildTtsHud() {
    // Only speech state changes should refresh the HUD, not a timer on the reader.
    return ValueListenableBuilder<int>(
      valueListenable: TextActionService.speechVersion,
      builder: (_, __, ___) {
        final speaking = TextActionService.isSpeaking;
        final paused = TextActionService.isPaused;
        final hasSelection = _selectionText.isNotEmpty;
        final idx = TextActionService.currentChunkIndex;
        final total = TextActionService.totalChunks;
        final speed = TextActionService.speechMultiplier;
        final curLine = TextActionService.currentChunkText;
        final preview = curLine.isNotEmpty ? curLine : _hudText;
        const speeds = [0.8, 1.0, 1.25, 1.5, 1.8];
        final speedLabel =
            "${speed.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '')}x";

        return Positioned(
          left: 12,
          right: 12,
          bottom: MediaQuery.of(context).padding.bottom + (_showChrome ? 92 : 16),
          child: Material(
            elevation: 12,
            borderRadius: BorderRadius.circular(18),
            color: const Color(0xF5141928),
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: _kAccent.withValues(alpha: 0.4)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 10, 8, 0),
                    child: Row(
                      children: [
                        const Icon(Icons.headphones_rounded, color: Color(0xFFF472B6), size: 18),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            total > 0
                                ? '${_hudSource.isEmpty ? "Listening" : _hudSource} · ${idx + 1}/$total'
                                : (_hudSource.isEmpty ? 'Reading' : _hudSource),
                            style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (TextActionService.canSwitchNarrationMode)
                          Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: InkWell(
                              borderRadius: BorderRadius.circular(10),
                              onTap: () {
                                final isVerbatim =
                                    TextActionService.activeNarrationMode ==
                                        NarrationMode.verbatim;
                                final next = isVerbatim
                                    ? NarrationMode.mainText
                                    : NarrationMode.verbatim;
                                setState(() => _narrationMode = next);
                                TextActionService.switchNarrationMode(next);
                              },
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 3,
                                ),
                                decoration: BoxDecoration(
                                  color: TextActionService.activeNarrationMode ==
                                          NarrationMode.verbatim
                                      ? const Color(0xFF334155)
                                      : _kAccent.withValues(alpha: 0.22),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Text(
                                  TextActionService.activeNarrationMode ==
                                          NarrationMode.verbatim
                                      ? 'Full'
                                      : 'Smart',
                                  style: TextStyle(
                                    color: TextActionService.activeNarrationMode ==
                                            NarrationMode.verbatim
                                        ? Colors.white70
                                        : _kAccent,
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        InkWell(
                          borderRadius: BorderRadius.circular(10),
                          onTap: () {
                            final curIdx = speeds.indexWhere((s) => (s - speed).abs() < 0.05);
                            TextActionService.setSpeechMultiplier(speeds[(curIdx + 1) % speeds.length]);
                          },
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(color: _kCard, borderRadius: BorderRadius.circular(10)),
                            child: Text(speedLabel, style: const TextStyle(color: _kAccent, fontSize: 11, fontWeight: FontWeight.w700)),
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.close, color: Colors.white54, size: 18),
                          onPressed: _dismissTtsHud,
                          splashRadius: 16,
                          visualDensity: VisualDensity.compact,
                        ),
                      ],
                    ),
                  ),
                  if (preview.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(14, 4, 14, 2),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            preview,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11.5, height: 1.3),
                          ),
                          if (TextActionService.omittedSummary.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 2),
                              child: Text(
                                TextActionService.omittedSummary,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Color(0xFF64748B),
                                  fontSize: 10.5,
                                  fontStyle: FontStyle.italic,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(8, 4, 8, 10),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: [
                        _hudBtn(Icons.skip_previous_rounded, 'Prev', idx > 0 ? TextActionService.skipPrevious : null),
                        _hudBtn(
                          speaking && !paused
                              ? Icons.pause_rounded
                              : Icons.play_arrow_rounded,
                          paused ? 'Resume' : (speaking ? 'Pause' : 'Play'),
                          () async {
                            if (TextActionService.isPaused) {
                              await TextActionService.resumeSpeaking();
                            } else if (TextActionService.isSpeaking) {
                              await TextActionService.pauseSpeaking();
                            } else {
                              final text = _hudText.isNotEmpty ? _hudText : await _pageText(_currentPage);
                              final src = _hudSource.isNotEmpty ? _hudSource : 'Page ${_currentPage + 1}';
                              await _playHudTarget(text, src);
                            }
                          },
                        ),
                        _hudBtn(Icons.skip_next_rounded, 'Next', idx + 1 < total ? TextActionService.skipNext : null),
                        _hudBtn(Icons.menu_book_rounded, 'Page', _playPageInHud),
                        if (hasSelection) _hudBtn(Icons.highlight_rounded, 'Selection', _playSelectionInHud),
                        _hudBtn(Icons.stop_rounded, 'Stop', TextActionService.stopSpeaking),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Sticky note editor dialog for a single PDF page. Owns its text controller
/// so the field survives the dialog's exit animation safely.
class _PdfPageNoteDialog extends StatefulWidget {
  final int pageNo;
  final String initialText;
  final bool hasExisting;

  const _PdfPageNoteDialog({
    required this.pageNo,
    required this.initialText,
    required this.hasExisting,
  });

  @override
  State<_PdfPageNoteDialog> createState() => _PdfPageNoteDialogState();
}

class _PdfPageNoteDialogState extends State<_PdfPageNoteDialog> {
  late final TextEditingController _ctrl = TextEditingController(text: widget.initialText);

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: _MakawPdfViewerPageState._kCard,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      title: Text(
        'Page ${widget.pageNo} note',
        style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w600),
      ),
      content: TextField(
        controller: _ctrl,
        autofocus: true,
        minLines: 3,
        maxLines: 6,
        style: const TextStyle(color: Colors.white, fontSize: 14),
        decoration: InputDecoration(
          hintText: 'Write a sticky note for this page...',
          hintStyle: const TextStyle(color: _MakawPdfViewerPageState._kMuted, fontSize: 13),
          filled: true,
          fillColor: _MakawPdfViewerPageState._kDark,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
        ),
      ),
      actions: [
        if (widget.hasExisting)
          TextButton(
            onPressed: () => Navigator.pop(context, ''),
            child: const Text('Delete', style: TextStyle(color: Color(0xFFF87171))),
          ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel', style: TextStyle(color: _MakawPdfViewerPageState._kMuted)),
        ),
        ElevatedButton(
          onPressed: () => Navigator.pop(context, _ctrl.text.trim()),
          child: const Text('Save'),
        ),
      ],
    );
  }
}