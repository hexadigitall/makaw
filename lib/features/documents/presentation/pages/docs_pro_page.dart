import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../../../app/providers/service_providers.dart';
import '../../../../core/theme/makaw_theme.dart';
import '../../../../core/ui/makaw_toast.dart';
import '../../../viewer/presentation/pages/sheet_editor_page.dart';
import '../../data/services/document_creation_service.dart';
import '../../data/services/document_service.dart';
import '../../domain/document_creation_policy.dart';
import 'docs_pro_editor_page.dart';
import 'slides_editor_page.dart';

enum _DocsProFilter { all, documents, sheets, slides }

extension _DocsProFilterX on _DocsProFilter {
  String get label => switch (this) {
        _DocsProFilter.all => 'All',
        _DocsProFilter.documents => 'Documents',
        _DocsProFilter.sheets => 'Sheets',
        _DocsProFilter.slides => 'Slides',
      };
}

/// Docs Pro — Android counterpart of the Windows Docs Pro / Docs Studio
/// hub. One library for authored office work: Word documents and Markdown
/// open in the rich Docs Pro editor, spreadsheets in Sheets, decks in
/// Slides; everything else opens in the standard viewer via [openFile].
class DocsProPage extends ConsumerStatefulWidget {
  final void Function(String path)? openFile;

  const DocsProPage({super.key, this.openFile});

  @override
  ConsumerState<DocsProPage> createState() => _DocsProPageState();
}

class _DocsProPageState extends ConsumerState<DocsProPage> {
  static const _accent = Color(0xFF60A5FA);
  _DocsProFilter _filter = _DocsProFilter.all;
  DocumentService? _boundService;
  bool _listenerAttached = false;

  MakawColors get _c => MakawColors.of(context);

  DocumentService get _service =>
      _boundService ??
      ref.read(documentServiceProvider) ??
      DocumentService();

  @override
  void initState() {
    super.initState();
    _boundService = ref.read(documentServiceProvider);
    if (_boundService != null && !_listenerAttached) {
      _boundService!.addListener(_onChanged);
      _listenerAttached = true;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _service.scanAllDocuments();
    });
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    if (_listenerAttached) _boundService?.removeListener(_onChanged);
    super.dispose();
  }

  String _extOf(String path) => p.extension(path).toLowerCase();

  bool _matches(DocumentFileInfo d) {
    final ext = _extOf(d.filePath);
    return switch (_filter) {
      _DocsProFilter.all => true,
      _DocsProFilter.documents =>
        ['.docx', '.docm', '.md', '.markdown', '.txt', '.odt', '.rtf']
            .contains(ext),
      _DocsProFilter.sheets => ['.xlsx', '.xlsm', '.csv', '.tsv'].contains(ext),
      _DocsProFilter.slides =>
        ['.pptx', '.pptm', '.ppsx', '.potx'].contains(ext),
    };
  }

  bool _isDocsProEditable(String path) =>
      ['.docx', '.md', '.markdown'].contains(_extOf(path));

  Future<void> _openDocsPro(String path) async {
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => DocsProEditorPage.existing(path)),
    );
    if (mounted) await _service.scanAllDocuments();
  }

  Future<void> _openSheet(String path) async {
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => SheetEditorPage(filePath: path)),
    );
    if (mounted) await _service.scanAllDocuments();
  }

  Future<void> _openSlides(String path) async {
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => SlidesEditorPage(filePath: path)),
    );
    if (mounted) await _service.scanAllDocuments();
  }

  void _openDocument(DocumentFileInfo d) {
    final ext = _extOf(d.filePath);
    if (_isDocsProEditable(d.filePath)) {
      _openDocsPro(d.filePath);
    } else if (['.xlsx', '.xlsm', '.csv', '.tsv'].contains(ext)) {
      _openSheet(d.filePath);
    } else if (['.pptx', '.pptm', '.ppsx', '.potx'].contains(ext)) {
      _openSlides(d.filePath);
    } else {
      widget.openFile?.call(d.filePath);
    }
  }

  Future<String?> _promptName(String title) async {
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
            hintText: 'File name',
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
            child: const Text('Create'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    return res;
  }

  Future<void> _create(FolioCreateKind kind) async {
    final title = switch (kind) {
      FolioCreateKind.document => 'New Document',
      FolioCreateKind.workbook => 'New Sheet',
      FolioCreateKind.slides => 'New Slides',
      _ => 'New File',
    };
    final name = await _promptName(title);
    if (name == null || !mounted) return;
    final dir = await DocumentCreationService.resolveDefaultDir();
    if (!mounted) return;
    final res = await DocumentCreationService.createDocument(
      dirPath: dir,
      kind: kind,
      rawName: name,
    );
    if (!mounted) return;
    if (!res.success || res.destinationPath == null) {
      MakawToast.error(context, res.error ?? 'Could not create the file.');
      return;
    }
    final created = res.destinationPath!;
    await _service.scanAllDocuments();
    if (!mounted) return;
    switch (kind) {
      case FolioCreateKind.document:
        await _openDocsPro(created);
      case FolioCreateKind.workbook:
        await _openSheet(created);
      case FolioCreateKind.slides:
        await _openSlides(created);
      default:
        widget.openFile?.call(created);
    }
  }

  IconData _iconFor(String path) {
    final ext = _extOf(path);
    if (['.xlsx', '.xlsm', '.csv', '.tsv'].contains(ext)) {
      return Icons.table_chart_outlined;
    }
    if (['.pptx', '.pptm', '.ppsx', '.potx'].contains(ext)) {
      return Icons.slideshow_outlined;
    }
    if (['.pdf'].contains(ext)) return Icons.picture_as_pdf_outlined;
    return Icons.description_outlined;
  }

  Color _colorFor(String path) {
    final ext = _extOf(path);
    if (['.xlsx', '.xlsm', '.csv', '.tsv'].contains(ext)) {
      return const Color(0xFF4ADE80);
    }
    if (['.pptx', '.pptm', '.ppsx', '.potx'].contains(ext)) {
      return const Color(0xFFF472B6);
    }
    if (['.pdf'].contains(ext)) return const Color(0xFFF87171);
    return _accent;
  }

  String _formatSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).round()} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  @override
  Widget build(BuildContext context) {
    final docs = _service.allDocuments.where(_matches).toList()
      ..sort((a, b) => (b.dateTime ?? DateTime(0)).compareTo(a.dateTime ?? DateTime(0)));
    return Scaffold(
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
              'Docs Pro',
              style: TextStyle(
                  color: _c.textPrimary,
                  fontSize: 18,
                  fontWeight: FontWeight.w700),
            ),
            Text(
              'Documents · Sheets · Slides',
              style: TextStyle(color: _c.textMuted, fontSize: 11),
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: Icon(Icons.refresh_rounded, color: _c.textPrimary),
            tooltip: 'Rescan library',
            onPressed: () => _service.scanAllDocuments(),
          ),
        ],
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: () => _create(FolioCreateKind.document),
                    icon: const Icon(Icons.description_outlined, size: 18),
                    label: const Text('Document'),
                    style: FilledButton.styleFrom(
                      backgroundColor: _accent,
                      foregroundColor: Colors.white,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => _create(FolioCreateKind.workbook),
                    icon: const Icon(Icons.table_chart_outlined, size: 18),
                    label: const Text('Sheet'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => _create(FolioCreateKind.slides),
                    icon: const Icon(Icons.slideshow_outlined, size: 18),
                    label: const Text('Slides'),
                  ),
                ),
              ],
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: Row(
              children: [
                for (final f in _DocsProFilter.values) ...[
                  ChoiceChip(
                    label: Text(f.label),
                    selected: _filter == f,
                    onSelected: (_) => setState(() => _filter = f),
                  ),
                  const SizedBox(width: 8),
                ],
              ],
            ),
          ),
          Expanded(
            child: docs.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.folder_open_outlined,
                              color: _c.textMuted, size: 48),
                          const SizedBox(height: 12),
                          Text(
                            _service.isScanning
                                ? 'Scanning your library…'
                                : 'No ${_filter.label.toLowerCase()} yet',
                            style: TextStyle(color: _c.textMuted),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'Create one with the buttons above, or rescan your folders.',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: _c.textSubtle, fontSize: 12),
                          ),
                        ],
                      ),
                    ),
                  )
                : RefreshIndicator(
                    onRefresh: () => _service.scanAllDocuments(),
                    child: ListView.builder(
                      padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
                      itemCount: docs.length,
                      itemBuilder: (_, i) => _buildRow(docs[i]),
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildRow(DocumentFileInfo d) {
    final ext = _extOf(d.filePath);
    final editable = _isDocsProEditable(d.filePath) ||
        ['.xlsx', '.xlsm', '.csv', '.tsv', '.pptx', '.pptm', '.ppsx', '.potx']
            .contains(ext);
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: _c.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _c.border),
      ),
      child: Material(
        color: Colors.transparent,
        child: ListTile(
        leading: Container(
          width: 42,
          height: 42,
          decoration: BoxDecoration(
            color: _colorFor(d.filePath).withValues(alpha: 0.16),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(_iconFor(d.filePath), color: _colorFor(d.filePath)),
        ),
        title: Text(
          d.fileName,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: _c.textPrimary, fontWeight: FontWeight.w600),
        ),
        subtitle: Text(
          '${ext.replaceFirst('.', '').toUpperCase()} · ${_formatSize(d.fileSize)}${d.folder.isNotEmpty ? ' · ${p.basename(d.folder)}' : ''}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: _c.textMuted, fontSize: 12),
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (editable)
              const Icon(Icons.edit_outlined, color: _accent, size: 18),
            const SizedBox(width: 4),
            Icon(Icons.chevron_right_rounded, color: _c.textMuted),
          ],
        ),
          onTap: () => _openDocument(d),
        ),
      ),
    );
  }
}
