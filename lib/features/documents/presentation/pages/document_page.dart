import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';
import '../../../../app/providers/service_providers.dart';
import '../../../../core/brand/makaw_brand.dart';
import '../../../../core/services/batch_share_service.dart';
import '../../../../core/utils/natural_sort.dart';
import '../../../../core/ui/makaw_folder_picker.dart';
import '../../../../core/ui/makaw_toast.dart';
import '../../../../core/ui/selection_action_bar.dart';
import '../../../../core/platform/file_exclusion_filter.dart';
import '../../../../core/platform/platform_paths.dart';
import '../../../../core/theme/makaw_theme.dart';
import '../../../media/application/media_freshness_tracker.dart';
import '../../../pdf/data/pdf_searchable_service.dart';
import '../../../pdf/presentation/pages/pdf_organizer_page.dart';
import '../../../viewer/presentation/pages/sheet_editor_page.dart';
import '../../data/services/archive_service.dart';
import '../../data/services/document_creation_service.dart';
import '../../data/services/document_export_service.dart';
import '../../data/services/document_service.dart';
import '../../domain/document_creation_policy.dart';
import '../../data/services/document_state_service.dart';
import '../../data/services/document_thumbnail_service.dart';
import '../../data/services/file_action_service.dart';
import '../../data/services/makaw_trash_service.dart';
import '../../domain/document_reader_contract.dart';
import '../widgets/folio_create_menu.dart';
import 'docs_pro_editor_page.dart';
import 'docs_pro_page.dart';
import 'jot_note_editor_page.dart';
import 'slides_editor_page.dart';
import 'todo_lists_page.dart';
import 'trash_page.dart';

enum _DocSort { recent, name, progress, size, ext }

/// Redesigned Makaw Documents Library & Reading Workspace (`DocumentWidget`).
///
/// Distinct from File Explorer ([FoldersPage]): focuses on readable knowledge,
/// 7 semantic format families across ~145 extensions, cover thumbnails,
/// SQLite [DocumentReadingState] progress bars, collections, PDF utilities,
/// and a native 3-pane workspace on Desktop (>= 900px).
class DocumentWidget extends ConsumerStatefulWidget {
  final void Function(String filePath) openFile;
  final void Function(String filePath)? onRevealInExplorer;
  final String initialTab;
  final bool autoScan;

  /// Injectable trash service (host tests point it at a temp root).
  final MakawTrashService? trashService;

  const DocumentWidget({
    super.key,
    required this.openFile,
    this.onRevealInExplorer,
    this.initialTab = 'all',
    this.autoScan = true,
    this.trashService,
  });

  @override
  ConsumerState<DocumentWidget> createState() => _DocumentWidgetState();
}

class _DocumentWidgetState extends ConsumerState<DocumentWidget> {
  static const _kAccent = Color(0xFF818CF8);
  MakawColors get _c => MakawColors.of(context);
  Color get _kDark => _c.bg;
  Color get _kSurface => _c.surface;
  Color get _kCard => _c.surfaceAlt;
  Color get _kBorder => _c.borderStrong;
  Color get _kMuted => _c.textMuted;

  late String _activeFilter;
  String? _activeExtChip;
  int? _activeCollectionId;
  String? _selectedFolder;
  bool _gridMode = false;
  bool _showSearch = false;
  bool _selectMode = false;
  bool _createMenuOpen = false;
  bool _isPullRefreshing = false;
  final Set<String> _selectedPaths = {};
  String _searchQuery = '';
  _DocSort _sortBy = _DocSort.recent;
  bool _sortReversed = false;
  DocumentFileInfo? _inspectedDoc;
  DocumentService? _boundService;
  final TextEditingController _searchCtrl = TextEditingController();

  DocumentService get _service => _boundService ?? ref.read(documentServiceProvider) ?? DocumentService();

  MakawTrashService get _trash => widget.trashService ?? MakawTrashService.instance;

  @override
  void initState() {
    super.initState();
    _initFilterFromTab(widget.initialTab);
    _boundService = ref.read(documentServiceProvider);
    _boundService?.addListener(_onServiceChanged);
    DocumentStateService.version.addListener(_onServiceChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      DocumentStateService.warmCache();
      if (widget.autoScan && _service.allDocuments.isEmpty && !_service.isScanning) {
        _service.scanAllDocuments();
      }
    });
  }

  void _initFilterFromTab(String raw) {
    final tab = raw.toLowerCase();
    switch (tab) {
      case 'pdf':
        _activeFilter = 'family:${DocumentFamily.booksComics.id}';
        _activeExtChip = 'pdf';
        break;
      case 'epub':
        _activeFilter = 'family:${DocumentFamily.booksComics.id}';
        _activeExtChip = 'epub';
        break;
      case 'comic':
        _activeFilter = 'family:${DocumentFamily.booksComics.id}';
        break;
      case 'doc':
        _activeFilter = 'family:${DocumentFamily.docsNotes.id}';
        break;
      case 'txt':
        _activeFilter = 'family:${DocumentFamily.docsNotes.id}';
        break;
      case 'xls':
      case 'sheets':
        _activeFilter = 'family:${DocumentFamily.sheetsData.id}';
        break;
      case 'html':
      case 'code':
      case 'markup':
        _activeFilter = 'family:${DocumentFamily.markupTech.id}';
        break;
      case 'slides':
        _activeFilter = 'family:${DocumentFamily.slides.id}';
        break;
      case 'pim':
        _activeFilter = 'family:${DocumentFamily.mailPim.id}';
        break;
      case 'vector':
        _activeFilter = 'family:${DocumentFamily.vectorCad.id}';
        break;
      case 'folders':
        _activeFilter = 'folders';
        break;
      default:
        _activeFilter = 'all';
    }
  }

  void _onServiceChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _boundService?.removeListener(_onServiceChanged);
    DocumentStateService.version.removeListener(_onServiceChanged);
    _searchCtrl.dispose();
    super.dispose();
  }

  // ── Filtering & Sorting ────────────────────────────────────────────────────

  List<DocumentFileInfo> _baseFilteredDocs() {
    var list = List<DocumentFileInfo>.from(_service.allDocuments);

    if (_activeCollectionId != null) {
      final paths = DocumentStateService.pathsInCollection(_activeCollectionId!);
      list = list.where((d) => paths.contains(d.filePath)).toList();
    } else if (_activeFilter == 'continue') {
      list = list.where((d) {
        final st = DocumentStateService.peekState(d.filePath);
        return st != null && (st.readingStatus == ReadingStatus.reading || st.normalizedProgress > 0.01);
      }).toList();
    } else if (_activeFilter == 'pinned') {
      list = list.where((d) {
        final st = DocumentStateService.peekState(d.filePath);
        return (st?.isPinned ?? false) || _service.isFavorite(d.id);
      }).toList();
    } else if (_activeFilter == 'unread') {
      list = list.where((d) {
        final st = DocumentStateService.peekState(d.filePath);
        return st == null || st.readingStatus == ReadingStatus.unread;
      }).toList();
    } else if (_activeFilter == 'finished') {
      list = list.where((d) {
        final st = DocumentStateService.peekState(d.filePath);
        return st?.readingStatus == ReadingStatus.finished;
      }).toList();
    } else if (_activeFilter.startsWith('family:')) {
      final famId = _activeFilter.substring('family:'.length);
      final family = DocumentFamily.values.firstWhere(
        (f) => f.id == famId,
        orElse: () => DocumentFamily.booksComics,
      );
      list = list.where((d) => DocumentFormatRegistry.familyFor(d.fileName) == family).toList();
    }

    if (_searchQuery.isNotEmpty) {
      list = list.where((d) {
        final q = _searchQuery;
        return d.fileName.toLowerCase().contains(q) ||
            DocumentService.folderDisplayName(d.folder).toLowerCase().contains(q);
      }).toList();
    }

    return list;
  }

  Map<String, int> _extCounts(List<DocumentFileInfo> docs) {
    final counts = <String, int>{};
    for (final d in docs) {
      final ext = DocumentFormatRegistry.normalizeExtension(d.fileName).toUpperCase();
      if (ext.isEmpty) continue;
      counts[ext] = (counts[ext] ?? 0) + 1;
    }
    return counts;
  }

  bool get _sortDefaultAscending =>
      _sortBy == _DocSort.name || _sortBy == _DocSort.ext;

  bool get _sortAscending => _sortReversed
      ? !_sortDefaultAscending
      : _sortDefaultAscending;

  int _compareDocs(DocumentFileInfo a, DocumentFileInfo b) {
    switch (_sortBy) {
      case _DocSort.name:
        return naturalCompare(a.fileName, b.fileName);
      case _DocSort.size:
        return b.fileSize.compareTo(a.fileSize);
      case _DocSort.ext:
        final cmp = DocumentFormatRegistry.normalizeExtension(a.fileName)
            .compareTo(DocumentFormatRegistry.normalizeExtension(b.fileName));
        return cmp != 0 ? cmp : naturalCompare(a.fileName, b.fileName);
      case _DocSort.progress:
        final pa = DocumentStateService.peekState(a.filePath)?.normalizedProgress ?? 0.0;
        final pb = DocumentStateService.peekState(b.filePath)?.normalizedProgress ?? 0.0;
        final cmp = pb.compareTo(pa);
        return cmp != 0 ? cmp : naturalCompare(a.fileName, b.fileName);
      case _DocSort.recent:
        final la = DocumentStateService.peekState(a.filePath)?.lastRead ?? a.dateTime ?? DateTime(1970);
        final lb = DocumentStateService.peekState(b.filePath)?.lastRead ?? b.dateTime ?? DateTime(1970);
        return lb.compareTo(la);
    }
  }

  List<DocumentFileInfo> _applyExtAndSort(List<DocumentFileInfo> docs) {
    var result = docs;
    if (_activeExtChip != null) {
      result = result
          .where((d) => DocumentFormatRegistry.normalizeExtension(d.fileName) == _activeExtChip)
          .toList();
    }
    result.sort((a, b) {
      final cmp = _compareDocs(a, b);
      return _sortReversed ? -cmp : cmp;
    });
    return result;
  }

  List<DocumentFileInfo> _continueDocs() {
    final all = _service.allDocuments;
    final withState = <(DocumentFileInfo, DocumentReadingState)>[];
    for (final d in all) {
      final st = DocumentStateService.peekState(d.filePath);
      if (st != null && (st.readingStatus == ReadingStatus.reading || st.normalizedProgress > 0.01)) {
        withState.add((d, st));
      }
    }
    withState.sort((a, b) => b.$2.lastRead.compareTo(a.$2.lastRead));
    return withState.map((e) => e.$1).take(10).toList();
  }

  /// Whether the reader has ever engaged with [doc] (progress, bookmarks,
  /// or a non-unread status). Seen documents are never NEW.
  bool _isSeenDoc(DocumentFileInfo doc) {
    final st = DocumentStateService.peekState(doc.filePath);
    if (st == null) return false;
    return st.normalizedProgress > 0 ||
        st.bookmarks.isNotEmpty ||
        st.readingStatus != ReadingStatus.unread;
  }

  /// NEW badge via the shared [MediaFreshnessTracker] (same rules as
  /// Music/Video): unseen + arrived ≤48h ago + first sighted ≤24h ago.
  /// Replaces the old local rule (72h mtime OR download-folder-forever),
  /// which kept stale files badged NEW indefinitely.
  bool _isNewDoc(DocumentFileInfo doc) {
    final isNew = MediaFreshnessTracker.instance.isNew(
      doc.filePath,
      fileModifiedAt: doc.dateTime,
      hasResumeOrProgress: _isSeenDoc(doc),
    );
    if (isNew) MediaFreshnessTracker.instance.markSighted(doc.filePath);
    return isNew;
  }

  /// Opens a document and clears its NEW badge immediately (seen).
  void _openDocument(String filePath) {
    MediaFreshnessTracker.instance.markOpened(filePath);
    widget.openFile(filePath);
  }

  static String _formatSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  Future<void> _copyOrMoveDocuments(List<String> paths, {required bool move}) async {
    if (paths.isEmpty) return;
    final dest = await MakawFolderPicker.pickDirectory(
      context,
      title: move ? 'Move documents to' : 'Copy documents to',
      initialPath: p.dirname(paths.first),
    );
    if (dest == null || dest.isEmpty || !mounted) return;
    final res = move
        ? await FileActionService.moveItems(paths, dest)
        : await FileActionService.copyItems(paths, dest);
    if (!mounted) return;
    setState(() {
      _selectMode = false;
      _selectedPaths.clear();
    });
    if (res.hasFailures) {
      MakawToast.error(context, res.summaryMessage);
    } else {
      MakawToast.success(context, res.summaryMessage);
    }
    await _service.scanAllDocuments();
  }

  Future<void> _duplicateDocuments(List<String> paths) async {
    if (paths.isEmpty) return;
    final res = await FileActionService.duplicateItems(paths);
    if (!mounted) return;
    setState(() {
      _selectMode = false;
      _selectedPaths.clear();
    });
    if (res.hasFailures) {
      MakawToast.error(context, res.summaryMessage);
    } else {
      MakawToast.success(context, res.summaryMessage);
    }
    await _service.scanAllDocuments();
  }

  Future<void> _deleteDocuments(List<String> paths) async {
    if (paths.isEmpty) return;
    final sc = _c;
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: sc.popupBg,
        title: Text(
          'Delete ${paths.length == 1 ? p.basename(paths.first) : '${paths.length} documents'}?',
          style: TextStyle(color: sc.textPrimary, fontSize: 16),
        ),
        content: Text(
          'Move to Makaw Trash (recoverable) or delete permanently from storage.',
          style: TextStyle(color: sc.textMuted, fontSize: 13),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text('Cancel', style: TextStyle(color: sc.textMuted))),
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'permanent'),
            child: const Text('Delete Forever', style: TextStyle(color: Colors.redAccent)),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, 'trash'),
            child: const Text('Move to Trash'),
          ),
        ],
      ),
    );
    if (choice == null || !mounted) return;
    final permanent = choice == 'permanent';
    final res = await FileActionService.deleteItems(
      paths,
      permanent: permanent,
      originWorkspace: 'documents',
      trashService: _trash,
    );
    if (!mounted) return;
    setState(() {
      _selectMode = false;
      _selectedPaths.clear();
    });
    if (!permanent && res.succeeded > 0) {
      final trashIds = res.results
          .where((r) => r.success && r.trashId != null)
          .map((r) => r.trashId!)
          .toList();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(res.summaryMessage),
          duration: const Duration(seconds: 6),
          action: trashIds.isEmpty
              ? SnackBarAction(label: 'Open Trash', onPressed: _openTrashPage)
              : SnackBarAction(
                  label: 'Undo',
                  onPressed: () async {
                    final restored = await _trash.restoreFromTrash(trashIds);
                    if (!mounted) return;
                    if (restored.hasFailures) {
                      MakawToast.error(context, restored.summaryMessage);
                    } else {
                      MakawToast.success(context, restored.summaryMessage);
                    }
                    await _service.scanAllDocuments();
                  },
                ),
        ),
      );
    } else if (res.hasFailures) {
      MakawToast.error(context, res.summaryMessage);
    } else {
      MakawToast.success(context, res.summaryMessage);
    }
    await _service.scanAllDocuments();
  }

  void _openTrashPage() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => TrashPage(onChanged: () => _service.scanAllDocuments()),
      ),
    );
  }

  // ── Create (`+` FAB) ───────────────────────────────────────────────────────

  Widget _buildCreateFab() {
    // 10 create entries (incl. Document/Slides/Sheet) need most of the
    // screen; 0.62 clipped the last entries behind the FAB.
    final maxMenuHeight = MediaQuery.of(context).size.height * 0.82;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        if (_createMenuOpen)
          Flexible(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: maxMenuHeight),
              child: SingleChildScrollView(
                child: FolioCreateMenu(onSelected: _onCreateAction),
              ),
            ),
          ),
        const SizedBox(height: 4),
        Tooltip(
          message: 'Create new',
          child: FloatingActionButton(
            key: const Key('folio-create-fab'),
            heroTag: 'folio-create-fab',
            onPressed: () =>
                setState(() => _createMenuOpen = !_createMenuOpen),
            backgroundColor: _kAccent,
            foregroundColor: Colors.black,
            child: AnimatedRotation(
              turns: _createMenuOpen ? 0.125 : 0,
              duration: const Duration(milliseconds: 150),
              child:
                  Icon(_createMenuOpen ? Icons.close_rounded : Icons.add_rounded),
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _onCreateAction(FolioCreateAction action) async {
    if (!mounted) return;
    setState(() => _createMenuOpen = false);
    switch (action) {
      case FolioCreateAction.folder:
        await _createNamedEntry(FolioCreateKind.folder);
      case FolioCreateAction.document:
        await _createNamedEntry(FolioCreateKind.document);
      case FolioCreateAction.note:
      case FolioCreateAction.text:
      case FolioCreateAction.tex:
        final kind = switch (action) {
          FolioCreateAction.note => FolioCreateKind.note,
          FolioCreateAction.text => FolioCreateKind.text,
          _ => FolioCreateKind.tex,
        };
        final saved = await Navigator.of(context).push<String>(
          MaterialPageRoute(
            builder: (_) => JotNoteEditorPage.create(
              kind: kind,
              initialDir: _selectedFolder,
            ),
          ),
        );
        if (saved != null && mounted) {
          setState(() {
            _activeCollectionId = null;
            _activeFilter = 'family:${DocumentFamily.docsNotes.id}';
            _activeExtChip = null;
          });
          await _service.scanAllDocuments();
          if (mounted) {
            MakawToast.success(context, 'Saved ${p.basename(saved)}');
          }
        }
      case FolioCreateAction.slides:
        await _createNamedEntry(FolioCreateKind.slides);
      case FolioCreateAction.spreadsheet:
        await _createNamedEntry(FolioCreateKind.spreadsheet);
      case FolioCreateAction.workbook:
        await _createNamedEntry(FolioCreateKind.workbook);
      case FolioCreateAction.webPage:
        await _createNamedEntry(FolioCreateKind.webPage);
      case FolioCreateAction.todoLists:
        await Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => const TodoListsPage()),
        );
    }
  }

  Future<void> _createNamedEntry(FolioCreateKind kind) async {
    final isFolder = kind.isFolder;
    final name = await _promptEntryName(
      title: switch (kind) {
        FolioCreateKind.folder => 'New Folder',
        FolioCreateKind.document => 'New Document',
        FolioCreateKind.spreadsheet => 'New Spreadsheet',
        FolioCreateKind.workbook => 'New Sheet',
        FolioCreateKind.slides => 'New Slides',
        FolioCreateKind.webPage => 'New Web Page',
        _ => 'New File',
      },
      hint: isFolder ? 'Folder name' : 'File name',
      confirmLabel: 'Create',
    );
    if (name == null || !mounted) return;
    final dir = _selectedFolder ??
        await DocumentCreationService.resolveDefaultDir();
    final res = await DocumentCreationService.createDocument(
      dirPath: dir,
      kind: kind,
      rawName: name,
    );
    if (!mounted) return;
    if (res.success && res.destinationPath != null) {
      final created = res.destinationPath!;
      await _service.scanAllDocuments();
      if (!mounted) return;
      MakawToast.success(
        context,
        isFolder
            ? 'Folder created: ${p.basename(created)}'
            : 'Created ${p.basename(created)}',
      );
      if (!isFolder) {
        if (kind == FolioCreateKind.spreadsheet ||
            kind == FolioCreateKind.workbook) {
          await _openSheetEditor(created);
        } else if (kind == FolioCreateKind.document) {
          await _openDocsProEditor(created);
        } else if (kind == FolioCreateKind.slides) {
          await _openSlidesEditor(created);
        } else {
          _openDocument(created);
        }
      }
    } else {
      MakawToast.error(context, res.error ?? 'Could not create the item.');
    }
  }

  Future<String?> _promptEntryName({
    required String title,
    required String hint,
    String confirmLabel = 'Create',
    String initial = '',
  }) async {
    final ctrl = TextEditingController(text: initial);
    if (initial.isNotEmpty) {
      ctrl.selection = TextSelection(
        baseOffset: 0,
        extentOffset: initial.length,
      );
    }
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) {
        final sc = MakawColors.of(ctx);
        return AlertDialog(
          backgroundColor: sc.popupBg,
          title: Text(title, style: TextStyle(color: sc.textPrimary)),
          content: TextField(
            controller: ctrl,
            autofocus: true,
            style: TextStyle(color: sc.textPrimary),
            decoration: InputDecoration(
              hintText: hint,
              hintStyle: TextStyle(color: sc.textMuted),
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
        );
      },
    );
    // Intentionally not disposed here: the dialog exit animation still
    // builds with this controller after the future completes. Controllers
    // for one-shot prompts are left to GC (matches _promptCreateCollection).
    return result;
  }

  Future<void> _openJotEditorExisting(DocumentFileInfo doc) async {
    await _openJotEditorPath(doc.filePath);
  }

  Future<void> _openJotEditorPath(String path) async {
    final saved = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => JotNoteEditorPage.existing(path),
      ),
    );
    if (saved != null && mounted) await _service.scanAllDocuments();
  }

  Future<void> _openDocsProEditor(String path) async {
    final saved = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => DocsProEditorPage.existing(path),
      ),
    );
    if (saved != null && mounted) await _service.scanAllDocuments();
  }

  Future<void> _openDocsProPage() async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => DocsProPage(openFile: widget.openFile),
      ),
    );
    if (mounted) await _service.scanAllDocuments();
  }

  Future<void> _openSlidesEditor(String path) async {
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => SlidesEditorPage(filePath: path)),
    );
    if (mounted) await _service.scanAllDocuments();
  }

  Future<void> _exportDocument(
    DocumentFileInfo doc,
    DocumentExportFormat format,
  ) async {
    final isDocx = format == DocumentExportFormat.docx;
    try {
      final file = File(doc.filePath);
      if (file.lengthSync() > 5 * 1024 * 1024) {
        MakawToast.error(context, 'File is too large to export here.');
        return;
      }
      final markdown = file.readAsStringSync();
      final name = await _promptEntryName(
        title: isDocx ? 'Export DOCX' : 'Export HTML',
        hint: 'File name',
        confirmLabel: 'Export',
        initial: p.basenameWithoutExtension(doc.fileName),
      );
      if (name == null || !mounted) return;
      final stem = sanitizeEntryStem(name);
      if (stem.isEmpty) {
        MakawToast.error(context, 'Enter a valid name.');
        return;
      }
      final fileName = '$stem${isDocx ? '.docx' : '.html'}';
      if (FileExclusionFilter.shouldExclude(p.join(doc.folder, fileName))) {
        MakawToast.error(
            context, 'That name is blocked by Makaw safety filters.');
        return;
      }
      final bytes = isDocx
          ? DocumentExportService.buildDocxBytes(
              markdown: markdown,
              baseDir: doc.folder,
              title: p.basenameWithoutExtension(doc.fileName),
            )
          : utf8.encode(DocumentExportService.buildHtml(
              markdown: markdown,
              baseDir: doc.folder,
              title: p.basenameWithoutExtension(doc.fileName),
            ));
      final dest =
          FileActionService.resolveNonCollidingPath(doc.folder, fileName);
      File(dest).writeAsBytesSync(bytes, flush: true);
      if (!mounted) return;
      MakawToast.success(context, 'Exported ${p.basename(dest)}');
      await _service.scanAllDocuments();
    } catch (e) {
      if (mounted) MakawToast.error(context, 'Export failed: $e');
    }
  }

  Future<void> _makePdfSearchable(DocumentFileInfo doc) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _c.popupBg,
        title: Text('Make searchable?',
            style: TextStyle(color: _c.textPrimary, fontSize: 16)),
        content: Text(
          'Makaw will OCR every page (up to 100) and save a searchable copy beside the original. This can take a while for long PDFs.',
          style: TextStyle(color: _c.textMuted, fontSize: 13),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Make searchable'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final progress = ValueNotifier<double?>(null);
    var dialogContext = context;
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) {
        dialogContext = ctx;
        return AlertDialog(
          backgroundColor: _c.popupBg,
          title: Text('Making searchable…',
              style: TextStyle(color: _c.textPrimary, fontSize: 16)),
          content: ValueListenableBuilder<double?>(
            valueListenable: progress,
            builder: (_, v, __) => LinearProgressIndicator(value: v),
          ),
        );
      },
    );
    try {
      final out = await PdfSearchableService().makeSearchable(
        doc.filePath,
        onProgress: (done, total) {
          if (total > 0) progress.value = done / total;
        },
      );
      if (!mounted) return;
      Navigator.of(dialogContext).pop();
      MakawToast.success(
          context, 'Searchable PDF saved: ${p.basename(out.path)}');
      await _service.scanAllDocuments();
    } catch (e) {
      if (!mounted) return;
      Navigator.of(dialogContext).pop();
      MakawToast.error(context, 'OCR failed: $e');
    } finally {
      progress.dispose();
    }
  }

  Future<void> _openSheetEditor(String path) async {
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => SheetEditorPage(filePath: path)),
    );
    if (mounted) await _service.scanAllDocuments();
  }

  Future<void> _renameDocument(DocumentFileInfo doc) async {
    final name = await _promptEntryName(
      title: 'Rename',
      hint: 'File name',
      confirmLabel: 'Rename',
      initial: doc.fileName,
    );
    if (name == null || !mounted) return;
    final res = await FileActionService.renameItem(doc.filePath, name);
    if (!mounted) return;
    if (res.success &&
        res.destinationPath != null &&
        res.destinationPath != doc.filePath) {
      final moved = res.destinationPath!;
      await DocumentStateService.rekeyPath(doc.filePath, moved);
      await _service.remapFavoritePath(doc.filePath, moved);
      if (!mounted) return;
      MakawToast.success(context, 'Renamed to ${p.basename(moved)}');
      await _service.scanAllDocuments();
    } else if (res.success) {
      MakawToast.success(context, 'Name unchanged.');
    } else {
      MakawToast.error(context, res.error ?? 'Rename failed.');
    }
  }

  Widget _buildDocSelectionBar(List<DocumentFileInfo> scope) {
    final selectedDocs =
        scope.where((d) => _selectedPaths.contains(d.filePath)).toList();
    final paths = selectedDocs.map((d) => d.filePath).toList();
    final hasSel = paths.isNotEmpty;
    final single = selectedDocs.length == 1 ? selectedDocs.first : null;
    bool isPinnedDoc(DocumentFileInfo d) =>
        (DocumentStateService.peekState(d.filePath)?.isPinned ?? false) ||
        _service.isFavorite(d.id);
    final allPinned = hasSel && selectedDocs.every(isPinnedDoc);

    void exitSelect() => setState(() {
          _selectMode = false;
          _selectedPaths.clear();
        });

    return SelectionActionBar(
      title: '${selectedDocs.length} selected',
      onClose: exitSelect,
      onSelectAll: () =>
          setState(() => _selectedPaths.addAll(scope.map((d) => d.filePath))),
      actions: [
        SelectionAction(
          label: 'Open',
          icon: Icons.menu_book_rounded,
          onTap: single == null ? null : () => _openDocument(single.filePath),
        ),
        SelectionAction(
          label: 'Share',
          icon: Icons.share_rounded,
          onTap: hasSel
              ? () => BatchShareService.showSheet(
                    context,
                    paths: paths,
                    zipPrefix: 'makaw_docs',
                  )
              : null,
        ),
        SelectionAction(
          label: 'Copy',
          icon: Icons.copy_rounded,
          onTap: hasSel ? () => _copyOrMoveDocuments(paths, move: false) : null,
        ),
        SelectionAction(
          label: 'Move',
          icon: Icons.drive_file_move_outline,
          onTap: hasSel ? () => _copyOrMoveDocuments(paths, move: true) : null,
        ),
        SelectionAction(
          label: 'Duplicate',
          icon: Icons.copy_all_rounded,
          onTap: hasSel ? () => _duplicateDocuments(paths) : null,
        ),
        SelectionAction(
          label: allPinned ? 'Unpin' : 'Pin',
          icon: Icons.star_rounded,
          onTap: hasSel
              ? () async {
                  for (final d in selectedDocs) {
                    await DocumentStateService.saveProgress(
                      d.filePath,
                      title: d.fileName,
                      isPinned: !allPinned,
                    );
                  }
                  if (mounted) exitSelect();
                }
              : null,
        ),
        SelectionAction(
          label: 'Finished',
          icon: Icons.check_circle_outline_rounded,
          onTap: hasSel
              ? () async {
                  for (final d in selectedDocs) {
                    await DocumentStateService.saveProgress(
                      d.filePath,
                      title: d.fileName,
                      scrollProgress: 1.0,
                      readingStatus: ReadingStatus.finished,
                    );
                  }
                  if (!mounted) return;
                  exitSelect();
                  MakawToast.success(context, 'Marked finished');
                }
              : null,
        ),
        SelectionAction(
          label: 'Collect',
          icon: Icons.bookmarks_outlined,
          onTap: hasSel ? () => _showBatchCollectionSheet(paths) : null,
        ),
        SelectionAction(
          label: 'Rename',
          icon: Icons.edit_rounded,
          onTap: single == null ? null : () => _renameDocument(single),
        ),
        SelectionAction(
          label: 'ZIP',
          icon: Icons.folder_zip_outlined,
          onTap: hasSel
              ? () async {
                  final outZip = p.join(
                    PlatformPaths.defaultDownloadsHint(),
                    'makaw_docs_${DateTime.now().millisecondsSinceEpoch}.zip',
                  );
                  final res = await ArchiveService.createZip(
                      sourcePaths: paths, outputZipPath: outZip);
                  if (!mounted) return;
                  exitSelect();
                  if (res.success) {
                    MakawToast.success(
                        context, 'ZIP saved: ${p.basename(outZip)}');
                  } else {
                    MakawToast.error(context, res.message);
                  }
                }
              : null,
        ),
        SelectionAction(
          label: 'Delete',
          icon: Icons.delete_outline_rounded,
          danger: true,
          filled: true,
          onTap: hasSel ? () => _deleteDocuments(paths) : null,
        ),
      ],
    );
  }

  void _showBatchCollectionSheet(List<String> paths) {
    final cols = DocumentStateService.cachedCollections;
    showModalBottomSheet(
      context: context,
      backgroundColor: _kSurface,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
      builder: (ctx) {
        final sc = MakawColors.of(ctx);
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                title: Text('Add ${paths.length} to collection',
                    style: TextStyle(
                        color: sc.textPrimary, fontWeight: FontWeight.w700)),
              ),
              if (cols.isEmpty)
                ListTile(
                  leading: const Icon(Icons.add_rounded, color: _kAccent),
                  title: Text('Create first collection...',
                      style: TextStyle(color: sc.textPrimary)),
                  onTap: () {
                    Navigator.of(ctx).pop();
                    _promptCreateCollection();
                  },
                ),
              for (final col in cols)
                ListTile(
                  leading:
                      Icon(Icons.bookmark_rounded, color: Color(col.colorHex)),
                  title: Text(col.name,
                      style: TextStyle(color: sc.textPrimary)),
                  onTap: () async {
                    Navigator.of(ctx).pop();
                    var added = 0;
                    for (final path in paths) {
                      if (!DocumentStateService.pathsInCollection(col.id)
                          .contains(path)) {
                        await DocumentStateService.addToCollection(
                            col.id, path);
                        added++;
                      }
                    }
                    if (!mounted) return;
                    setState(() {
                      _selectMode = false;
                      _selectedPaths.clear();
                    });
                    MakawToast.success(
                        context, 'Added $added to ${col.name}');
                  },
                ),
            ],
          ),
        );
      },
    );
  }

  // ── UI Build ───────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_createMenuOpen &&
          !_selectMode &&
          _selectedFolder == null &&
          !_showSearch,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_createMenuOpen) {
          setState(() => _createMenuOpen = false);
          return;
        }
        if (_selectMode) {
          setState(() {
            _selectMode = false;
            _selectedPaths.clear();
          });
          return;
        }
        if (_showSearch) {
          setState(() {
            _showSearch = false;
            _searchCtrl.clear();
            _searchQuery = '';
          });
          return;
        }
        if (_selectedFolder != null) {
          setState(() => _selectedFolder = null);
        }
      },
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isDesktop = constraints.maxWidth >= 900;
          return Scaffold(
            backgroundColor: _kDark,
            appBar: _buildAppBar(isDesktop),
            floatingActionButton: _selectMode ? null : _buildCreateFab(),
            body: isDesktop ? _buildDesktopBody() : _buildMobileBody(),
          );
        },
      ),
    );
  }

  PreferredSizeWidget _buildAppBar(bool isDesktop) {
    if (_selectedFolder != null) {
      return AppBar(
        backgroundColor: _kSurface,
        leading: IconButton(
          icon: Icon(Icons.arrow_back_rounded, color: _c.textPrimary),
          onPressed: () => setState(() => _selectedFolder = null),
        ),
        title: Text(
          DocumentService.folderDisplayName(_selectedFolder!),
          style: TextStyle(color: _c.textPrimary, fontSize: 16, fontWeight: FontWeight.w700),
        ),
      );
    }

    return AppBar(
      backgroundColor: _kSurface,
      elevation: 0,
      titleSpacing: 4,
      leading: IconButton(
        icon: Icon(Icons.arrow_back_rounded, color: _c.textPrimary),
        onPressed: () {
          if (Navigator.of(context).canPop()) Navigator.of(context).pop();
        },
      ),
      title: _showSearch && !isDesktop
          ? TextField(
              controller: _searchCtrl,
              autofocus: true,
              style: TextStyle(color: _c.textPrimary, fontSize: 15),
              decoration: InputDecoration(
                hintText: 'Search books, docs, sheets, slides...',
                hintStyle: TextStyle(color: _kMuted, fontSize: 14),
                border: InputBorder.none,
              ),
              onChanged: (v) => setState(() => _searchQuery = v.toLowerCase()),
            )
          : Row(
              children: [
                Flexible(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          MakawBrand.documents,
                          maxLines: 1,
                          style: TextStyle(color: _c.textPrimary, fontSize: 18, fontWeight: FontWeight.w700),
                        ),
                      ),
                      Text(
                        'Documents',
                        maxLines: 1,
                        style: TextStyle(color: _c.textMuted, fontSize: 10.5, fontWeight: FontWeight.w500),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  decoration: BoxDecoration(
                    color: _kAccent.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    '${_service.allDocuments.length}',
                    style: const TextStyle(color: _kAccent, fontSize: 11, fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
      actions: [
        if (!isDesktop)
          IconButton(
            icon: Icon(_showSearch ? Icons.close_rounded : Icons.search_rounded, color: _c.textPrimary),
            tooltip: _showSearch ? 'Close Search' : 'Search Folio (Documents)',
            onPressed: () {
              setState(() {
                _showSearch = !_showSearch;
                if (!_showSearch) {
                  _searchCtrl.clear();
                  _searchQuery = '';
                }
              });
            },
          ),
        if (isDesktop) ...[
          IconButton(
            icon: Icon(_gridMode ? Icons.view_list_rounded : Icons.grid_view_rounded, color: _c.textPrimary),
            tooltip: _gridMode ? 'List View' : 'Cover Grid View',
            onPressed: () => setState(() => _gridMode = !_gridMode),
          ),
          PopupMenuButton<_DocSort>(
            icon: Icon(Icons.sort_rounded, color: _c.textPrimary),
            color: _c.popupBg,
            tooltip: 'Sort Documents',
            onSelected: (s) => setState(() => _sortBy = s),
            itemBuilder: (_) => [
              _sortItem(_DocSort.recent, 'Recently Opened / Modified'),
              _sortItem(_DocSort.name, 'Name (0-9, A-Z)'),
              _sortItem(_DocSort.progress, 'Reading Progress'),
              _sortItem(_DocSort.size, 'Largest First'),
              _sortItem(_DocSort.ext, 'File Format'),
            ],
          ),
          IconButton(
            icon: Icon(
              _sortAscending ? Icons.arrow_upward_rounded : Icons.arrow_downward_rounded,
              color: _c.textPrimary,
            ),
            tooltip: _sortAscending ? 'Sort Descending' : 'Sort Ascending',
            onPressed: () => setState(() => _sortReversed = !_sortReversed),
          ),
        ],
        IconButton(
          icon: Icon(
              _selectMode ? Icons.deselect_rounded : Icons.checklist_rounded,
              color: _c.textPrimary),
          tooltip: 'Select documents',
          onPressed: () => setState(() {
            _selectMode = !_selectMode;
            if (!_selectMode) _selectedPaths.clear();
          }),
        ),
        IconButton(
          icon: Icon(Icons.delete_outline_rounded, color: _c.textPrimary),
          tooltip: 'Trash',
          onPressed: _openTrashPage,
        ),
        IconButton(
          icon: const Icon(Icons.edit_document, color: _kAccent),
          tooltip: 'Docs Pro — Documents, Sheets & Slides',
          onPressed: _openDocsProPage,
        ),
        IconButton(
          icon: Icon(Icons.build_circle_outlined, color: _kAccent),
          tooltip: 'Folio (Documents) Tools & Folders',
          onPressed: _openToolsSheet,
        ),
      ],
    );
  }

  Widget _buildMobileControlStrip(int shownCount) {
    final sortLabel = switch (_sortBy) {
      _DocSort.recent => 'Recent',
      _DocSort.name => 'Name',
      _DocSort.progress => 'Progress',
      _DocSort.size => 'Size',
      _DocSort.ext => 'Format',
    };
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 2, 12, 6),
      child: Row(
        children: [
          Expanded(
            child: Text(
              '$shownCount ${shownCount == 1 ? 'document' : 'documents'}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: _kMuted, fontSize: 11.5, fontWeight: FontWeight.w600),
            ),
          ),
          const SizedBox(width: 8),
          PopupMenuButton<_DocSort>(
            color: _c.popupBg,
            onSelected: (s) => setState(() => _sortBy = s),
            itemBuilder: (_) => [
              _sortItem(_DocSort.recent, 'Recently Opened / Modified'),
              _sortItem(_DocSort.name, 'Name (0-9, A-Z)'),
              _sortItem(_DocSort.progress, 'Reading Progress'),
              _sortItem(_DocSort.size, 'Largest First'),
              _sortItem(_DocSort.ext, 'File Format'),
            ],
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: _kCard,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: _kBorder),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.sort_rounded, color: _kMuted, size: 14),
                  const SizedBox(width: 5),
                  Text(sortLabel, style: TextStyle(color: _c.textSecondary, fontSize: 11.5, fontWeight: FontWeight.w600)),
                ],
              ),
            ),
          ),
          const SizedBox(width: 6),
          Tooltip(
            message: _sortAscending ? 'Sort Descending' : 'Sort Ascending',
            child: InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: () => setState(() => _sortReversed = !_sortReversed),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
                decoration: BoxDecoration(
                  color: _kCard,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: _kBorder),
                ),
                child: Icon(
                  _sortAscending ? Icons.arrow_upward_rounded : Icons.arrow_downward_rounded,
                  color: _kAccent,
                  size: 15,
                ),
              ),
            ),
          ),
          const SizedBox(width: 6),
          InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: () => setState(() => _gridMode = !_gridMode),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: _kCard,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: _kBorder),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(_gridMode ? Icons.view_list_rounded : Icons.grid_view_rounded, color: _kAccent, size: 14),
                  const SizedBox(width: 4),
                  Text(_gridMode ? 'List' : 'Grid', style: TextStyle(color: _c.textSecondary, fontSize: 11.5, fontWeight: FontWeight.w600)),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  PopupMenuItem<_DocSort> _sortItem(_DocSort sort, String label) {
    final active = _sortBy == sort;
    return PopupMenuItem(
      value: sort,
      child: Row(
        children: [
          Icon(active ? Icons.check_circle_rounded : Icons.circle_outlined, color: active ? _kAccent : _kMuted, size: 17),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: active ? _c.textPrimary : _c.textSecondary, fontSize: 13),
            ),
          ),
        ],
      ),
    );
  }

  // ── Mobile Body ────────────────────────────────────────────────────────────

  Widget _buildMobileBody() {
    if (_selectedFolder != null) return _buildFolderContents();
    final base = _baseFilteredDocs();
    final extCounts = _extCounts(base);
    final docs = _applyExtAndSort(base);
    final continueItems = (_activeFilter == 'all' && _searchQuery.isEmpty) ? _continueDocs() : const <DocumentFileInfo>[];

    return Column(
      children: [
        if (_selectMode) _buildDocSelectionBar(docs),
        _buildFilterPillStrip(),
        if (_activeFilter != 'folders' && extCounts.length > 1) _buildDynamicExtChips(base.length, extCounts),
        if (_activeFilter != 'folders') _buildMobileControlStrip(docs.length),
        Expanded(
          child: RefreshIndicator(
            color: _kAccent,
            onRefresh: _handlePullRefresh,
            child: _activeFilter == 'folders'
                ? _buildFoldersView()
                : docs.isEmpty && continueItems.isEmpty
                    ? _buildEmptyState()
                    : CustomScrollView(
                        slivers: [
                          if (continueItems.isNotEmpty) ...[
                            SliverToBoxAdapter(
                              child: Padding(
                                padding: const EdgeInsets.fromLTRB(14, 6, 14, 6),
                                child: Row(
                                  children: [
                                    Text('CONTINUE READING', style: TextStyle(color: _kMuted, fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: 1)),
                                    const Spacer(),
                                    Text('${continueItems.length} active', style: const TextStyle(color: _kAccent, fontSize: 11, fontWeight: FontWeight.w600)),
                                  ],
                                ),
                              ),
                            ),
                            SliverToBoxAdapter(child: _buildContinueCarousel(continueItems)),
                          ],
                          if (_gridMode)
                            SliverPadding(
                              padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
                              sliver: SliverGrid(
                                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                                  maxCrossAxisExtent: 175,
                                  childAspectRatio: 0.70,
                                  crossAxisSpacing: 10,
                                  mainAxisSpacing: 12,
                                ),
                                delegate: SliverChildBuilderDelegate(
                                  (_, i) => _buildGridCard(docs[i]),
                                  childCount: docs.length,
                                ),
                              ),
                            )
                          else
                            SliverPadding(
                              padding: const EdgeInsets.fromLTRB(12, 6, 12, 24),
                              sliver: SliverList(
                                delegate: SliverChildBuilderDelegate(
                                  (_, i) => _buildDocRow(docs[i]),
                                  childCount: docs.length,
                                ),
                              ),
                            ),
                        ],
                      ),
          ),
        ),
      ],
    );
  }

  // ── Desktop 3-Pane Body ────────────────────────────────────────────────────

  Widget _buildDesktopBody() {
    if (_selectedFolder != null) return _buildFolderContents();
    final base = _baseFilteredDocs();
    final extCounts = _extCounts(base);
    final docs = _applyExtAndSort(base);
    final selected = _inspectedDoc != null && docs.any((d) => d.filePath == _inspectedDoc!.filePath)
        ? _inspectedDoc!
        : (docs.isNotEmpty ? docs.first : null);

    return Row(
      children: [
        // Left Rail: Shelves + 7 Families + Collections
        Container(
          width: 225,
          color: _kSurface,
          child: ListView(
            padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
            children: [
              _sidebarHeader('SHELVES'),
              _sidebarTile('all', Icons.auto_stories_rounded, 'All Documents', count: _service.allDocuments.length),
              _sidebarTile('continue', Icons.play_circle_outline_rounded, 'Continue Reading', count: _continueDocs().length),
              _sidebarTile('pinned', Icons.star_rounded, 'Pinned & Starred'),
              _sidebarTile('unread', Icons.markunread_mailbox_outlined, 'Unread'),
              _sidebarTile('finished', Icons.check_circle_outline_rounded, 'Finished'),
              _sidebarTile('folders', Icons.folder_copy_outlined, 'Library Folders', count: _service.folders.length),
              const SizedBox(height: 12),
              _sidebarHeader('FORMAT FAMILIES'),
              for (final fam in DocumentFamily.values)
                _sidebarTile(
                  'family:${fam.id}',
                  _familyIcon(fam),
                  fam.label,
                  count: (_service.byFamily[fam] ?? const []).length,
                ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(child: _sidebarHeader('COLLECTIONS')),
                  IconButton(
                    icon: const Icon(Icons.add_rounded, color: _kAccent, size: 18),
                    tooltip: 'New Collection',
                    visualDensity: VisualDensity.compact,
                    onPressed: _promptCreateCollection,
                  ),
                ],
              ),
              for (final col in DocumentStateService.cachedCollections)
                ListTile(
                  dense: true,
                  selected: _activeCollectionId == col.id,
                  selectedTileColor: _kAccent.withValues(alpha: 0.16),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  leading: Icon(Icons.bookmark_rounded, color: Color(col.colorHex), size: 18),
                  title: Text(col.name, style: TextStyle(color: _c.textPrimary, fontSize: 13), overflow: TextOverflow.ellipsis),
                  trailing: Text(
                    '${DocumentStateService.pathsInCollection(col.id).length}',
                    style: TextStyle(color: _kMuted, fontSize: 11),
                  ),
                  onTap: () => setState(() {
                    _activeCollectionId = col.id;
                    _activeExtChip = null;
                  }),
                ),
            ],
          ),
        ),
        VerticalDivider(width: 1, color: _kBorder),
        // Center Pane: Search + Chips + Grid/List
        Expanded(
          child: Column(
            children: [
              if (_selectMode) _buildDocSelectionBar(docs),
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 10, 14, 6),
                child: TextField(
                  controller: _searchCtrl,
                  style: TextStyle(color: _c.textPrimary, fontSize: 13),
                  decoration: InputDecoration(
                    hintText: 'Filter by title, folder, or format...',
                    hintStyle: TextStyle(color: _kMuted, fontSize: 13),
                    prefixIcon: Icon(Icons.search_rounded, color: _kMuted, size: 18),
                    suffixIcon: _searchQuery.isNotEmpty
                        ? IconButton(
                            icon: Icon(Icons.clear, color: _kMuted, size: 16),
                            onPressed: () {
                              _searchCtrl.clear();
                              setState(() => _searchQuery = '');
                            },
                          )
                        : null,
                    filled: true,
                    fillColor: _kCard,
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(vertical: 9),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
                  ),
                  onChanged: (v) => setState(() => _searchQuery = v.toLowerCase()),
                ),
              ),
              if (_activeFilter != 'folders' && extCounts.length > 1) _buildDynamicExtChips(base.length, extCounts),
              Expanded(
                child: _activeFilter == 'folders'
                    ? _buildFoldersView()
                    : docs.isEmpty
                        ? _buildEmptyState()
                        : _gridMode
                            ? GridView.builder(
                                padding: const EdgeInsets.all(14),
                                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                                  maxCrossAxisExtent: 185,
                                  childAspectRatio: 0.72,
                                  crossAxisSpacing: 12,
                                  mainAxisSpacing: 12,
                                ),
                                itemCount: docs.length,
                                itemBuilder: (_, i) => _buildGridCard(docs[i], selected: selected?.filePath == docs[i].filePath),
                              )
                            : ListView.builder(
                                padding: const EdgeInsets.all(14),
                                itemCount: docs.length,
                                itemBuilder: (_, i) => _buildDocRow(docs[i], selected: selected?.filePath == docs[i].filePath),
                              ),
              ),
            ],
          ),
        ),
        VerticalDivider(width: 1, color: _kBorder),
        // Right Inspector Pane
        Container(
          width: 295,
          color: _kSurface,
          child: selected == null
              ? Center(child: Text('Select a document', style: TextStyle(color: _kMuted)))
              : _buildInspectorPane(selected),
        ),
      ],
    );
  }

  Widget _sidebarHeader(String label) => Padding(
    padding: const EdgeInsets.fromLTRB(10, 4, 8, 4),
    child: Text(label, style: TextStyle(color: _kMuted, fontSize: 10, fontWeight: FontWeight.w800, letterSpacing: 1.1)),
  );

  Widget _sidebarTile(String filterKey, IconData icon, String title, {int? count}) {
    final active = _activeCollectionId == null && _activeFilter == filterKey;
    return ListTile(
      dense: true,
      selected: active,
      selectedTileColor: _kAccent.withValues(alpha: 0.16),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      leading: Icon(icon, color: active ? _kAccent : _kMuted, size: 18),
      title: Text(title, style: TextStyle(color: active ? _c.textPrimary : _c.textSecondary, fontSize: 13, fontWeight: active ? FontWeight.w700 : FontWeight.w500), overflow: TextOverflow.ellipsis),
      trailing: count != null
          ? Text('$count', style: TextStyle(color: active ? _kAccent : _kMuted, fontSize: 11))
          : null,
      onTap: () => setState(() {
        _activeCollectionId = null;
        _activeFilter = filterKey;
        _activeExtChip = null;
      }),
    );
  }

  Widget _buildInspectorPane(DocumentFileInfo doc) {
    final spec = DocumentFormatRegistry.specFor(doc.fileName);
    final ext = DocumentFormatRegistry.normalizeExtension(doc.fileName).toUpperCase();
    final state = DocumentStateService.peekState(doc.filePath);
    final pct = ((state?.normalizedProgress ?? 0.0) * 100).round();
    final isPdf = ext == 'PDF' || ext == 'AI';

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Center(
            child: SizedBox(
              width: 150,
              height: 200,
              child: _DocCoverThumb(doc: doc, accent: Color(spec.accentHex), icon: _familyIcon(spec.family), ext: ext),
            ),
          ),
          const SizedBox(height: 14),
          Text(doc.fileName, style: TextStyle(color: _c.textPrimary, fontSize: 15, fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              _badge(ext, Color(spec.accentHex)),
              _badge(spec.tier.label, const Color(0xFF64748B)),
              if (state?.isPinned == true) _badge('PINNED', const Color(0xFFF59E0B)),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            state != null && state.normalizedProgress > 0
                ? 'Reading Progress: $pct% (${state.currentPage}/${state.totalPages})'
                : 'Not started yet',
            style: TextStyle(color: _c.textSecondary, fontSize: 12),
          ),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: state?.normalizedProgress ?? 0.0,
              minHeight: 5,
              backgroundColor: _c.surfaceHigh,
              color: Color(spec.accentHex),
            ),
          ),
          const SizedBox(height: 14),
          _metaLine('Family', spec.family.label),
          _metaLine('Size', _formatSize(doc.fileSize)),
          _metaLine('Folder', DocumentService.folderDisplayName(doc.folder)),
          if (state != null && state.bookmarks.isNotEmpty)
            _metaLine('Bookmarks', '${state.bookmarks.length} saved'),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: _kAccent, foregroundColor: Colors.black),
              onPressed: () => _openDocument(doc.filePath),
              icon: const Icon(Icons.menu_book_rounded, size: 18),
              label: Text(pct > 0 ? 'Resume Reading ($pct%)' : 'Open Document'),
            ),
          ),
          const SizedBox(height: 8),
          if (isPdf) ...[
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => PdfOrganizerPage(filePath: doc.filePath)),
                ),
                icon: const Icon(Icons.reorder_rounded, size: 18),
                label: const Text('Organize PDF Pages'),
              ),
            ),
            const SizedBox(height: 8),
          ],
          if (widget.onRevealInExplorer != null)
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: () => widget.onRevealInExplorer!(doc.filePath),
                icon: const Icon(Icons.folder_open_rounded, size: 18),
                label: const Text('Show in File Explorer'),
              ),
            ),
        ],
      ),
    );
  }

  Widget _metaLine(String label, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(
      children: [
        SizedBox(width: 78, child: Text(label, style: TextStyle(color: _kMuted, fontSize: 12))),
        Expanded(child: Text(value, style: TextStyle(color: _c.textPrimary, fontSize: 12), overflow: TextOverflow.ellipsis)),
      ],
    ),
  );

  // ── Strips & Carousels ─────────────────────────────────────────────────────

  Widget _buildFilterPillStrip() {
    final entries = <(String, String)>[
      ('all', 'All'),
      ('continue', 'Continue'),
      ('pinned', 'Pinned'),
      for (final f in DocumentFamily.values) ('family:${f.id}', f.shortLabel),
      ('folders', 'Folders'),
    ];
    return SizedBox(
      height: 46,
      child: ListView.builder(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        itemCount: entries.length + DocumentStateService.cachedCollections.length,
        itemBuilder: (_, idx) {
          if (idx < entries.length) {
            final (key, label) = entries[idx];
            final active = _activeCollectionId == null && _activeFilter == key;
            return Padding(
              padding: const EdgeInsets.only(right: 8),
              child: GestureDetector(
                onTap: () => setState(() {
                  _activeCollectionId = null;
                  _activeFilter = key;
                  _activeExtChip = null;
                }),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                  decoration: BoxDecoration(
                    color: active ? _kAccent : _kCard,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: active ? _kAccent : _kBorder),
                  ),
                  child: Text(
                    label,
                    style: TextStyle(color: active ? Colors.black : _c.textPrimary, fontSize: 12.5, fontWeight: FontWeight.w600),
                  ),
                ),
              ),
            );
          }
          final col = DocumentStateService.cachedCollections[idx - entries.length];
          final active = _activeCollectionId == col.id;
          return Padding(
            padding: const EdgeInsets.only(right: 8),
            child: GestureDetector(
              onTap: () => setState(() {
                _activeCollectionId = col.id;
                _activeExtChip = null;
              }),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(
                  color: active ? Color(col.colorHex) : _kCard,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: active ? Color(col.colorHex) : _kBorder),
                ),
                child: Text(col.name, style: TextStyle(color: active ? Colors.black : _c.textPrimary, fontSize: 12.5, fontWeight: FontWeight.w600)),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildDynamicExtChips(int totalCount, Map<String, int> extCounts) {
    final sortedExts = extCounts.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    return SizedBox(
      height: 36,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        children: [
          _subChip('All ($totalCount)', _activeExtChip == null, () => setState(() => _activeExtChip = null)),
          for (final e in sortedExts)
            _subChip(
              '${e.key} (${e.value})',
              _activeExtChip == e.key.toLowerCase(),
              () => setState(() => _activeExtChip = e.key.toLowerCase()),
            ),
        ],
      ),
    );
  }

  Widget _subChip(String label, bool active, VoidCallback onTap) => Padding(
    padding: const EdgeInsets.only(right: 6, bottom: 4),
    child: InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: active ? _c.surfaceHigh : _kCard,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: active ? _kAccent : _kBorder),
        ),
        child: Text(label, style: TextStyle(color: active ? _c.textPrimary : _kMuted, fontSize: 11, fontWeight: FontWeight.w600)),
      ),
    ),
  );

  Widget _buildContinueCarousel(List<DocumentFileInfo> items) {
    return SizedBox(
      height: 158,
      child: ListView.builder(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        itemCount: items.length,
        itemBuilder: (_, i) {
          final doc = items[i];
          final spec = DocumentFormatRegistry.specFor(doc.fileName);
          final ext = DocumentFormatRegistry.normalizeExtension(doc.fileName).toUpperCase();
          final st = DocumentStateService.peekState(doc.filePath);
          final progress = st?.normalizedProgress ?? 0.0;
          final pct = (progress * 100).round();
          return GestureDetector(
            onTap: () => _openDocument(doc.filePath),
            child: Container(
              width: 152,
              margin: const EdgeInsets.only(right: 10),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: _kCard,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: _kBorder),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: _DocCoverThumb(
                      doc: doc,
                      accent: Color(spec.accentHex),
                      icon: _familyIcon(spec.family),
                      ext: ext,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(doc.fileName, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: _c.textPrimary, fontSize: 12, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Text('$ext · $pct%', style: TextStyle(color: Color(spec.accentHex), fontSize: 10, fontWeight: FontWeight.w700)),
                      const Spacer(),
                      if (st != null && st.totalPages > 1)
                        Text('p.${st.currentPage}/${st.totalPages}', style: TextStyle(color: _kMuted, fontSize: 10)),
                    ],
                  ),
                  const SizedBox(height: 4),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(3),
                    child: LinearProgressIndicator(
                      value: progress,
                      minHeight: 3,
                      backgroundColor: _kBorder,
                      color: Color(spec.accentHex),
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

  // ── Grid & Row Cards ───────────────────────────────────────────────────────

  Widget _buildGridCard(DocumentFileInfo doc, {bool selected = false}) {
    final spec = DocumentFormatRegistry.specFor(doc.fileName);
    final ext = DocumentFormatRegistry.normalizeExtension(doc.fileName).toUpperCase();
    final st = DocumentStateService.peekState(doc.filePath);
    final progress = st?.normalizedProgress ?? 0.0;
    final pinned = (st?.isPinned ?? false) || _service.isFavorite(doc.id);
    final isMultiSelected = _selectMode && _selectedPaths.contains(doc.filePath);

    return GestureDetector(
      onSecondaryTapDown: (d) => _showContextMenu(doc, d.globalPosition),
      onLongPress: () => setState(() {
        _selectMode = true;
        _selectedPaths.add(doc.filePath);
      }),
      onTap: () {
        if (_selectMode) {
          setState(() {
            if (isMultiSelected) {
              _selectedPaths.remove(doc.filePath);
              if (_selectedPaths.isEmpty) _selectMode = false;
            } else {
              _selectedPaths.add(doc.filePath);
            }
          });
          return;
        }
        setState(() => _inspectedDoc = doc);
        _openDocument(doc.filePath);
      },
      child: Container(
        decoration: BoxDecoration(
          color: isMultiSelected ? _kAccent.withValues(alpha: 0.14) : _kCard,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: (isMultiSelected || selected) ? _kAccent : _kBorder,
            width: (isMultiSelected || selected) ? 1.8 : 1,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  _DocCoverThumb(doc: doc, accent: Color(spec.accentHex), icon: _familyIcon(spec.family), ext: ext),
                  Positioned(
                    top: 6,
                    left: 6,
                    child: _badge(ext, Color(spec.accentHex)),
                  ),
                  if (_selectMode)
                    Positioned(
                      top: 6,
                      right: 6,
                      child: Icon(
                        isMultiSelected ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
                        color: isMultiSelected ? _kAccent : Colors.white70,
                        size: 20,
                      ),
                    )
                  else if (pinned)
                    const Positioned(
                      top: 6,
                      right: 6,
                      child: Icon(Icons.star_rounded, color: Colors.amber, size: 17),
                    ),
                  if (progress > 0.01)
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: LinearProgressIndicator(
                        value: progress,
                        minHeight: 3,
                        backgroundColor: Colors.black54,
                        color: Color(spec.accentHex),
                      ),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(9, 8, 9, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(doc.fileName, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: _c.textPrimary, fontSize: 12, fontWeight: FontWeight.w600, height: 1.2)),
                  const SizedBox(height: 3),
                  Text(
                    '${_formatSize(doc.fileSize)} · ${DocumentService.folderDisplayName(doc.folder)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: _kMuted, fontSize: 10),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDocRow(DocumentFileInfo doc, {bool selected = false}) {
    final spec = DocumentFormatRegistry.specFor(doc.fileName);
    final ext = DocumentFormatRegistry.normalizeExtension(doc.fileName).toUpperCase();
    final accent = Color(spec.accentHex);
    final st = DocumentStateService.peekState(doc.filePath);
    final progress = st?.normalizedProgress ?? 0.0;
    final pct = (progress * 100).round();
    final pinned = (st?.isPinned ?? false) || _service.isFavorite(doc.id);
    final isNew = _isNewDoc(doc);
    final isMultiSelected = _selectMode && _selectedPaths.contains(doc.filePath);

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: GestureDetector(
        onSecondaryTapDown: (d) => _showContextMenu(doc, d.globalPosition),
        child: Material(
          color: (isMultiSelected || selected) ? _kAccent.withValues(alpha: 0.14) : _kCard,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(13),
            side: BorderSide(
              color: (isMultiSelected || selected) ? _kAccent : _kBorder,
              width: isMultiSelected ? 1.6 : 1,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () {
              if (_selectMode) {
                setState(() {
                  if (isMultiSelected) {
                    _selectedPaths.remove(doc.filePath);
                    if (_selectedPaths.isEmpty) _selectMode = false;
                  } else {
                    _selectedPaths.add(doc.filePath);
                  }
                });
                return;
              }
              setState(() => _inspectedDoc = doc);
              _openDocument(doc.filePath);
            },
            onLongPress: () => setState(() {
              _selectMode = true;
              _selectedPaths.add(doc.filePath);
            }),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
              child: Row(
                children: [
                  SizedBox(
                    width: 44,
                    height: 54,
                    child: _DocCoverThumb(doc: doc, accent: accent, icon: _familyIcon(spec.family), ext: ext, compact: true),
                  ),
                  const SizedBox(width: 11),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(doc.fileName, style: TextStyle(color: _c.textPrimary, fontSize: 13.5, fontWeight: FontWeight.w600), overflow: TextOverflow.ellipsis),
                            ),
                            if (pinned) const Padding(padding: EdgeInsets.only(left: 5), child: Icon(Icons.star_rounded, color: Colors.amber, size: 15)),
                            if (isNew) ...[
                              const SizedBox(width: 6),
                              _badge('NEW', const Color(0xFF10B981)),
                            ],
                          ],
                        ),
                        const SizedBox(height: 4),
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                '$ext · ${_formatSize(doc.fileSize)} · ${DocumentService.folderDisplayName(doc.folder)}',
                                style: TextStyle(color: _kMuted, fontSize: 11),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            if (pct > 0) ...[
                              const SizedBox(width: 8),
                              Text(
                                st != null && st.totalPages > 1 ? 'p.${st.currentPage}/${st.totalPages} ($pct%)' : '$pct%',
                                style: TextStyle(color: accent, fontSize: 11, fontWeight: FontWeight.w700),
                              ),
                            ],
                          ],
                        ),
                        if (progress > 0.01) ...[
                          const SizedBox(height: 5),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(3),
                            child: LinearProgressIndicator(
                              value: progress,
                              minHeight: 3,
                              backgroundColor: _kBorder,
                              color: accent,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  IconButton(
                    icon: Icon(
                      _selectMode
                          ? (isMultiSelected ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded)
                          : Icons.more_vert_rounded,
                      color: isMultiSelected ? _kAccent : _kMuted,
                      size: 20,
                    ),
                    onPressed: _selectMode
                        ? () => setState(() {
                              if (isMultiSelected) {
                                _selectedPaths.remove(doc.filePath);
                                if (_selectedPaths.isEmpty) _selectMode = false;
                              } else {
                                _selectedPaths.add(doc.filePath);
                              }
                            })
                        : () => _showContextMenu(doc, null),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  // ── Folders & Empty States ─────────────────────────────────────────────────

  Widget _buildFoldersView() {
    final all = _service.allDocuments;
    if (all.isEmpty) return _buildEmptyState();
    final byFolder = <String, List<DocumentFileInfo>>{};
    for (final d in all) {
      byFolder.putIfAbsent(d.folder, () => []).add(d);
    }
    final folderEntries = byFolder.entries.toList()..sort((a, b) => b.value.length.compareTo(a.value.length));
    return ListView.builder(
      padding: const EdgeInsets.all(12),
      itemCount: folderEntries.length,
      itemBuilder: (_, i) {
        final entry = folderEntries[i];
        return Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Material(
            color: _kCard,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: BorderSide(color: _kBorder)),
            clipBehavior: Clip.antiAlias,
            child: ListTile(
              onTap: () => setState(() => _selectedFolder = entry.key),
              leading: Container(
                padding: const EdgeInsets.all(9),
                decoration: BoxDecoration(color: _kAccent.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(10)),
                child: const Icon(Icons.folder_rounded, color: _kAccent, size: 22),
              ),
              title: Text(DocumentService.folderDisplayName(entry.key), style: TextStyle(color: _c.textPrimary, fontSize: 14, fontWeight: FontWeight.w600), overflow: TextOverflow.ellipsis),
              subtitle: Text('${entry.value.length} document${entry.value.length == 1 ? '' : 's'}', style: TextStyle(color: _kMuted, fontSize: 11)),
              trailing: Icon(Icons.chevron_right_rounded, color: _kMuted),
            ),
          ),
        );
      },
    );
  }

  Widget _buildFolderContents() {
    final folder = _selectedFolder!;
    final docs = _applyExtAndSort(_service.folders[folder] ?? const []);
    return Column(
      children: [
        _buildFolderBreadcrumb(folder),
        Expanded(
          child: docs.isEmpty
              ? Center(child: Text('Folder is empty', style: TextStyle(color: _kMuted)))
              : ListView.builder(
                  padding: const EdgeInsets.all(12),
                  itemCount: docs.length,
                  itemBuilder: (_, i) => _buildDocRow(docs[i]),
                ),
        ),
      ],
    );
  }

  Widget _buildFolderBreadcrumb(String folderPath) {
    final label = DocumentService.folderDisplayName(folderPath);
    return Container(
      height: 36,
      width: double.infinity,
      color: _c.surfaceAlt,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: Row(
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () => setState(() => _selectedFolder = null),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.home_rounded, size: 15, color: _kAccent),
                  const SizedBox(width: 4),
                  Text(
                    MakawBrand.documents,
                    style: TextStyle(color: _c.textMuted, fontSize: 12, fontWeight: FontWeight.w600),
                  ),
                ],
              ),
            ),
          ),
          Icon(Icons.chevron_right_rounded, size: 15, color: _c.textSubtle),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: _c.textPrimary, fontSize: 12, fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
    );
  }

  /// Scan entry points that are user-initiated must request folder access
  /// first: [DocumentService.scanAllDocuments] intentionally never opens a
  /// permission screen (launch/lifecycle scans stay silent), so calling it
  /// directly from "Scan Library" left a reinstall at 0 documents with no
  /// feedback and no recovery.
  Future<void> _scanLibraryWithAccess() async {
    if (!await _service.requestFolderScanAccess()) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text(
              'Folder scanning is off. Allow all-files access, or open an individual document.'),
        ));
      }
      return;
    }
    await _service.scanAllDocuments();
  }

  Future<void> _handlePullRefresh() async {
    if (_isPullRefreshing) return;
    setState(() => _isPullRefreshing = true);
    try {
      await _scanLibraryWithAccess();
    } finally {
      if (mounted) setState(() => _isPullRefreshing = false);
    }
  }

  Widget _buildEmptyState() {
    return ListView(
      children: [
        const SizedBox(height: 110),
        Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.menu_book_outlined, color: _kMuted, size: 50),
              const SizedBox(height: 12),
              Text(
                _service.isScanning ? 'Indexing documents...' : 'No documents matched this view',
                style: TextStyle(color: _c.textSecondary, fontSize: 15, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 6),
              Text(
                'Scan custom folders or adjust active family filters.',
                style: TextStyle(color: _kMuted, fontSize: 12),
              ),
              const SizedBox(height: 14),
              if (_service.isScanning && !_isPullRefreshing)
                const CircularProgressIndicator(strokeWidth: 2, color: _kAccent)
              else
                OutlinedButton.icon(
                  onPressed: _scanLibraryWithAccess,
                  icon: const Icon(Icons.refresh_rounded, size: 18),
                  label: const Text('Scan Library'),
                ),
            ],
          ),
        ),
      ],
    );
  }

  // ── Actions & Sheets ───────────────────────────────────────────────────────

  Future<void> _showContextMenu(DocumentFileInfo doc, Offset? pos) async {
    final st = DocumentStateService.peekState(doc.filePath);
    final pinned = (st?.isPinned ?? false) || _service.isFavorite(doc.id);
    final ext = DocumentFormatRegistry.normalizeExtension(doc.fileName).toLowerCase();

    void handle(String action) async {
      switch (action) {
        case 'open':
          _openDocument(doc.filePath);
          break;
        case 'pin':
          await DocumentStateService.togglePin(doc.filePath, title: doc.fileName);
          _service.toggleFavorite(doc.id);
          break;
        case 'finish':
          await DocumentStateService.saveProgress(
            doc.filePath,
            title: doc.fileName,
            scrollProgress: 1.0,
            readingStatus: ReadingStatus.finished,
          );
          break;
        case 'collect':
          _showAddToCollectionSheet(doc);
          break;
        case 'organize':
          if (mounted) {
            Navigator.of(context).push(MaterialPageRoute(builder: (_) => PdfOrganizerPage(filePath: doc.filePath)));
          }
          break;
        case 'ocrPdf':
          await _makePdfSearchable(doc);
          break;
        case 'reveal':
          widget.onRevealInExplorer?.call(doc.filePath);
          break;
        case 'share':
          await Share.shareXFiles([XFile(doc.filePath)]);
          break;
        case 'copy':
          await _copyOrMoveDocuments([doc.filePath], move: false);
          break;
        case 'move':
          await _copyOrMoveDocuments([doc.filePath], move: true);
          break;
        case 'duplicate':
          await _duplicateDocuments([doc.filePath]);
          break;
        case 'editDocsPro':
          await _openDocsProEditor(doc.filePath);
          break;
        case 'editJot':
          await _openJotEditorExisting(doc);
          break;
        case 'editSheet':
          await _openSheetEditor(doc.filePath);
          break;
        case 'editSlides':
          await _openSlidesEditor(doc.filePath);
          break;
        case 'exportDocx':
          await _exportDocument(doc, DocumentExportFormat.docx);
          break;
        case 'exportHtml':
          await _exportDocument(doc, DocumentExportFormat.html);
          break;
        case 'rename':
          await _renameDocument(doc);
          break;
        case 'delete':
          await _deleteDocuments([doc.filePath]);
          break;
      }
    }

    if (pos != null) {
      final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
      final picked = await showMenu<String>(
        context: context,
        color: _c.popupBg,
        position: RelativeRect.fromRect(Rect.fromLTWH(pos.dx, pos.dy, 1, 1), Offset.zero & overlay.size),
        items: _menuItems(pinned, ext),
      );
      if (picked != null) handle(picked);
    } else {
      showModalBottomSheet(
        context: context,
        backgroundColor: _kSurface,
        isScrollControlled: true,
        showDragHandle: true,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
        builder: (ctx) => SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(context).size.height * 0.8,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ListTile(
                  title: Text(doc.fileName, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: _c.textPrimary, fontWeight: FontWeight.w700)),
                  subtitle: Text('${ext.toUpperCase()} · ${_formatSize(doc.fileSize)}', style: TextStyle(color: _kMuted, fontSize: 12)),
                ),
                Divider(color: _kBorder, height: 1),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      for (final item in _menuItems(pinned, ext))
                        ListTile(
                          dense: true,
                          onTap: () {
                            Navigator.of(ctx).pop();
                            handle(item.value!);
                          },
                          title: item.child,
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
  }

  List<PopupMenuItem<String>> _menuItems(bool pinned, String ext) => [
    PopupMenuItem(value: 'open', child: Text('Open / Resume', style: TextStyle(color: _c.textPrimary))),
    if (const {'docx', 'md', 'markdown'}.contains(ext))
      PopupMenuItem(value: 'editDocsPro', child: Text('Edit in Docs Pro', style: TextStyle(color: _c.textPrimary))),
    if (jotEditableExtensions.contains(ext) && ext != 'docx')
      PopupMenuItem(value: 'editJot', child: Text('Edit in Jot', style: TextStyle(color: _c.textPrimary))),
    if (ext == 'csv' || ext == 'tsv' || ext == 'xlsx')
      PopupMenuItem(value: 'editSheet', child: Text('Edit Sheet', style: TextStyle(color: _c.textPrimary))),
    if (const {'pptx', 'pptm', 'ppsx', 'potx'}.contains(ext))
      PopupMenuItem(value: 'editSlides', child: Text('Edit Slides', style: TextStyle(color: _c.textPrimary))),
    if (ext == 'md' || ext == 'markdown' || ext == 'txt') ...[
      PopupMenuItem(value: 'exportDocx', child: Text('Export DOCX…', style: TextStyle(color: _c.textPrimary))),
      PopupMenuItem(value: 'exportHtml', child: Text('Export HTML…', style: TextStyle(color: _c.textPrimary))),
    ],
    PopupMenuItem(value: 'pin', child: Text(pinned ? 'Unpin Document' : 'Pin Document', style: TextStyle(color: _c.textPrimary))),
    PopupMenuItem(value: 'finish', child: Text('Mark as Finished', style: TextStyle(color: _c.textPrimary))),
    PopupMenuItem(value: 'collect', child: Text('Add to Collection', style: TextStyle(color: _c.textPrimary))),
    if (ext == 'pdf' || ext == 'ai')
      PopupMenuItem(value: 'organize', child: Text('Organize PDF Pages', style: TextStyle(color: _c.textPrimary))),
    if (ext == 'pdf')
      PopupMenuItem(value: 'ocrPdf', child: Text('Make searchable (OCR)…', style: TextStyle(color: _c.textPrimary))),
    if (widget.onRevealInExplorer != null)
      PopupMenuItem(value: 'reveal', child: Text('Show in File Explorer', style: TextStyle(color: _c.textPrimary))),
    PopupMenuItem(value: 'copy', child: Text('Copy to…', style: TextStyle(color: _c.textPrimary))),
    PopupMenuItem(value: 'move', child: Text('Move to…', style: TextStyle(color: _c.textPrimary))),
    PopupMenuItem(value: 'duplicate', child: Text('Duplicate', style: TextStyle(color: _c.textPrimary))),
    PopupMenuItem(value: 'rename', child: Text('Rename…', style: TextStyle(color: _c.textPrimary))),
    PopupMenuItem(value: 'share', child: Text('Share File', style: TextStyle(color: _c.textPrimary))),
    const PopupMenuItem(value: 'delete', child: Text('Delete / Move to Trash', style: TextStyle(color: Colors.redAccent))),
  ];

  void _openToolsSheet() {
    showModalBottomSheet(
      context: context,
      backgroundColor: _kSurface,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) {
        final sc = MakawColors.of(ctx);
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Folio (Documents) Tools & Library', style: TextStyle(color: sc.textPrimary, fontSize: 16, fontWeight: FontWeight.w700)),
                const SizedBox(height: 12),
                ListTile(
                  leading: const Icon(Icons.edit_note_rounded, color: Color(0xFF60A5FA)),
                  title: Text('Docs Pro', style: TextStyle(color: sc.textPrimary)),
                  subtitle: Text('Create & edit documents, sheets and slides', style: TextStyle(color: sc.textMuted, fontSize: 12)),
                  onTap: () {
                    Navigator.of(ctx).pop();
                    _openDocsProPage();
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.delete_outline_rounded, color: Colors.redAccent),
                  title: Text('Trash', style: TextStyle(color: sc.textPrimary)),
                  subtitle: Text('Restore or permanently delete removed files', style: TextStyle(color: sc.textMuted, fontSize: 12)),
                  onTap: () {
                    Navigator.of(ctx).pop();
                    _openTrashPage();
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.create_new_folder_outlined, color: _kAccent),
                  title: Text('Add Scan Folder', style: TextStyle(color: sc.textPrimary)),
                  subtitle: Text('${_service.customScanDirs.length} custom folder(s) added', style: TextStyle(color: sc.textMuted, fontSize: 12)),
                  onTap: () async {
                    Navigator.of(ctx).pop();
                    final picked = await MakawFolderPicker.pickDirectory(
                      context,
                      title: 'Add Scan Folder',
                    );
                    if (picked != null && picked.isNotEmpty) {
                      await _service.addCustomScanDir(picked);
                    }
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.bookmarks_outlined, color: Color(0xFF34D399)),
                  title: Text('Create Collection', style: TextStyle(color: sc.textPrimary)),
                  subtitle: Text('Organize study, work, or reading shelves', style: TextStyle(color: sc.textMuted, fontSize: 12)),
                  onTap: () {
                    Navigator.of(ctx).pop();
                    _promptCreateCollection();
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.checklist_rounded, color: Color(0xFF818CF8)),
                  title: Text('Todo Lists', style: TextStyle(color: sc.textPrimary)),
                  subtitle: Text('Checklists and tasks', style: TextStyle(color: sc.textMuted, fontSize: 12)),
                  onTap: () {
                    Navigator.of(ctx).pop();
                    Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const TodoListsPage()),
                    );
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.refresh_rounded, color: Color(0xFF38BDF8)),
                  title: Text('Re-scan Document Library', style: TextStyle(color: sc.textPrimary)),
                  onTap: () async {
                    Navigator.of(ctx).pop();
                    if (!await _service.requestFolderScanAccess()) {
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                          content: Text('Folder scanning is off. You can still open an individual document.'),
                        ));
                      }
                      return;
                    }
                    if (mounted) await _service.scanAllDocuments();
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _promptCreateCollection() async {
    final ctrl = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) {
        final sc = MakawColors.of(ctx);
        return AlertDialog(
          backgroundColor: sc.popupBg,
          title: Text('New Collection', style: TextStyle(color: sc.textPrimary)),
          content: TextField(
            controller: ctrl,
            autofocus: true,
            style: TextStyle(color: sc.textPrimary),
            decoration: InputDecoration(hintText: 'e.g. Research, Novels, Tax', hintStyle: TextStyle(color: sc.textMuted)),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.of(ctx).pop(ctrl.text), child: const Text('Create')),
          ],
        );
      },
    );
    if (name != null && name.trim().isNotEmpty) {
      await DocumentStateService.createCollection(name);
    }
  }

  void _showAddToCollectionSheet(DocumentFileInfo doc) {
    final cols = DocumentStateService.cachedCollections;
    showModalBottomSheet(
      context: context,
      backgroundColor: _kSurface,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
      builder: (ctx) {
        final sc = MakawColors.of(ctx);
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(title: Text('Add to Collection', style: TextStyle(color: sc.textPrimary, fontWeight: FontWeight.w700))),
              if (cols.isEmpty)
                ListTile(
                  leading: const Icon(Icons.add_rounded, color: _kAccent),
                  title: Text('Create first collection...', style: TextStyle(color: sc.textPrimary)),
                  onTap: () {
                    Navigator.of(ctx).pop();
                    _promptCreateCollection();
                  },
                ),
              for (final c in cols)
                ListTile(
                  leading: Icon(Icons.bookmark_rounded, color: Color(c.colorHex)),
                  title: Text(c.name, style: TextStyle(color: sc.textPrimary)),
                  trailing: DocumentStateService.pathsInCollection(c.id).contains(doc.filePath)
                      ? const Icon(Icons.check_rounded, color: Color(0xFF10B981))
                      : null,
                  onTap: () async {
                    Navigator.of(ctx).pop();
                    final paths = DocumentStateService.pathsInCollection(c.id);
                    if (paths.contains(doc.filePath)) {
                      await DocumentStateService.removeFromCollection(c.id, doc.filePath);
                    } else {
                      await DocumentStateService.addToCollection(c.id, doc.filePath);
                    }
                  },
                ),
            ],
          ),
        );
      },
    );
  }

  static IconData _familyIcon(DocumentFamily fam) => switch (fam) {
    DocumentFamily.booksComics => Icons.menu_book_rounded,
    DocumentFamily.docsNotes => Icons.article_outlined,
    DocumentFamily.sheetsData => Icons.table_chart_outlined,
    DocumentFamily.slides => Icons.slideshow_rounded,
    DocumentFamily.markupTech => Icons.code_rounded,
    DocumentFamily.mailPim => Icons.mail_outline_rounded,
    DocumentFamily.vectorCad => Icons.architecture_rounded,
  };

  static Widget _badge(String label, Color color) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.2),
      borderRadius: BorderRadius.circular(5),
      border: Border.all(color: color.withValues(alpha: 0.7), width: 0.8),
    ),
    child: Text(label, style: TextStyle(color: color, fontSize: 9.5, fontWeight: FontWeight.w800, letterSpacing: 0.4)),
  );
}

class _DocCoverThumb extends StatefulWidget {
  final DocumentFileInfo doc;
  final Color accent;
  final IconData icon;
  final String ext;
  final bool compact;

  const _DocCoverThumb({
    required this.doc,
    required this.accent,
    required this.icon,
    required this.ext,
    this.compact = false,
  });

  @override
  State<_DocCoverThumb> createState() => _DocCoverThumbState();
}

class _DocCoverThumbState extends State<_DocCoverThumb> {
  String? _thumbPath;

  @override
  void initState() {
    super.initState();
    _thumbPath = DocumentThumbnailService.peekCachedPath(widget.doc.filePath);
    if (_thumbPath == null) _resolve();
  }

  @override
  void didUpdateWidget(covariant _DocCoverThumb oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.doc.filePath != widget.doc.filePath) {
      _thumbPath = DocumentThumbnailService.peekCachedPath(widget.doc.filePath);
      if (_thumbPath == null) _resolve();
    }
  }

  Future<void> _resolve() async {
    final path = await DocumentThumbnailService.getThumbnailPath(widget.doc.filePath);
    if (mounted && path != null) setState(() => _thumbPath = path);
  }

  @override
  Widget build(BuildContext context) {
    if (_thumbPath != null && File(_thumbPath!).existsSync()) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(widget.compact ? 8 : 10),
        child: Image.file(File(_thumbPath!), fit: BoxFit.cover, errorBuilder: (_, __, ___) => _fallbackCard()),
      );
    }
    return _fallbackCard();
  }

  Widget _fallbackCard() {
    final c = MakawColors.of(context);
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [widget.accent.withValues(alpha: 0.24), c.surfaceHigh],
        ),
        borderRadius: BorderRadius.circular(widget.compact ? 8 : 10),
        border: Border.all(color: widget.accent.withValues(alpha: 0.25)),
      ),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(widget.icon, color: widget.accent, size: widget.compact ? 22 : 34),
            if (!widget.compact) ...[
              const SizedBox(height: 6),
              Text(
                p.basenameWithoutExtension(widget.doc.fileName),
                maxLines: 2,
                textAlign: TextAlign.center,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: c.textSecondary, fontSize: 10),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
