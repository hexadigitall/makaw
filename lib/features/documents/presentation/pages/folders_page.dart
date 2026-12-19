import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';

import '../../../../core/platform/platform_paths.dart';
import '../../../../core/services/batch_share_service.dart';
import '../../../../core/theme/makaw_theme.dart';
import '../../../../core/ui/makaw_folder_picker.dart';
import '../../../../core/utils/natural_sort.dart';
import '../../../media/data/services/media_thumbnail_service.dart';
import '../../data/services/archive_service.dart';
import '../../data/services/device_file_browser.dart';
import '../../data/services/file_action_service.dart';
import 'trash_page.dart';

/// Full-device File Explorer for the Files / Documents ecosystem.
///
/// Includes fast background recursive search, category filtering, multi-select,
/// sort controls, breadcrumb navigation, and full Zip/RAR/Tar/Gz archive
/// creation, inspection, and extraction.
class FoldersPage extends StatefulWidget {
  final void Function(String filePath) openFile;
  final String? initialPath;
  final String? highlightPath;
  final bool autoOpenHighlight;
  final bool? hasStoragePermissionOverride;

  const FoldersPage({
    super.key,
    required this.openFile,
    this.initialPath,
    this.highlightPath,
    this.autoOpenHighlight = false,
    this.hasStoragePermissionOverride,
  });

  @override
  State<FoldersPage> createState() => _FoldersPageState();
}

class _FoldersPageState extends State<FoldersPage> {
  final List<String> _pathStack = [];
  List<DeviceEntry> _entries = [];
  bool _loading = false;
  String? _error;
  DirectoryAccessIssue _accessIssue = DirectoryAccessIssue.none;
  int _loadTicket = 0;
  bool _permissionGranted = true;
  final ScrollController _dirScrollCtrl = ScrollController();
  String? _highlightedPath;
  bool _handledHighlight = false;

  // Search & Filter state
  bool _searchMode = false;
  final TextEditingController _searchCtrl = TextEditingController();
  String _searchQuery = '';
  String _searchCategory = 'all';
  bool _searching = false;
  List<DeviceEntry> _searchResults = [];
  Timer? _searchDebounce;
  int _searchTicket = 0;

  // Sort & Multi-select state
  String _sortBy = 'name'; // name | date | size | type
  bool _sortAscending = true;
  bool _selectMode = false;
  final Set<String> _selectedPaths = {};

  bool get _isHome => _pathStack.isEmpty;
  String get _currentPath => _isHome ? '/' : _pathStack.last;

  static const _kAccent = Color(0xFF818CF8);
  MakawColors get _c => MakawColors.of(context);
  Color get _kDark => _c.bg;
  Color get _kCard => _c.surface;
  Color get _kBorder => _c.divider;

  void _seedInitialPathStack(String targetDir) {
    final sep = Platform.pathSeparator;
    final cleanTarget = targetDir.endsWith(sep) && targetDir.length > 1
        ? targetDir.substring(0, targetDir.length - 1)
        : targetDir;
    final root = PlatformPaths.storageRoot();
    final cleanRoot = root.endsWith(sep) && root.length > 1
        ? root.substring(0, root.length - 1)
        : root;
    if (cleanTarget.toLowerCase() == cleanRoot.toLowerCase() ||
        cleanTarget.toLowerCase().startsWith('${cleanRoot.toLowerCase()}$sep')) {
      _pathStack.add(cleanRoot);
      if (cleanTarget.length > cleanRoot.length) {
        final rel = cleanTarget.substring(cleanRoot.length + 1);
        var accum = cleanRoot;
        for (final part in rel.split(sep)) {
          if (part.isEmpty) continue;
          accum = '$accum$sep$part';
          _pathStack.add(accum);
        }
      }
    } else {
      _pathStack.add(cleanTarget);
    }
  }

  @override
  void initState() {
    super.initState();
    _highlightedPath = widget.highlightPath;
    final init = widget.initialPath;
    if (init != null && init.isNotEmpty && Directory(init).existsSync()) {
      _seedInitialPathStack(init);
    } else if (_highlightedPath != null && _highlightedPath!.isNotEmpty) {
      final parent = Directory(_highlightedPath!).parent.path;
      if (Directory(parent).existsSync()) _seedInitialPathStack(parent);
    }
    _ensurePermission();
  }

  @override
  void dispose() {
    _dirScrollCtrl.dispose();
    _searchDebounce?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _ensurePermission({bool request = false}) async {
    final ok = widget.hasStoragePermissionOverride ??
        await (request
            ? DeviceFileBrowser.ensureManageStoragePermission()
            : DeviceFileBrowser.hasManageStoragePermission());
    if (mounted) setState(() => _permissionGranted = ok);
    if (ok && !_isHome) _load(_currentPath);
  }

  void _go(String path) {
    setState(() {
      _searchMode = false;
      _searchCtrl.clear();
      _searchQuery = '';
      _selectMode = false;
      _selectedPaths.clear();
      _pathStack.add(path);
    });
    _load(path);
  }

  void _jumpToPath(String path) {
    setState(() {
      _selectMode = false;
      _selectedPaths.clear();
      _pathStack
        ..clear()
        ..add(path);
    });
    _load(path);
  }

  void _back() {
    if (_selectMode) {
      setState(() {
        _selectMode = false;
        _selectedPaths.clear();
      });
      return;
    }
    if (_searchMode) {
      setState(() {
        _searchMode = false;
        _searchCtrl.clear();
        _searchQuery = '';
        _searchResults = [];
      });
      return;
    }
    if (_pathStack.isEmpty) {
      if (Navigator.of(context).canPop()) Navigator.of(context).pop();
      return;
    }
    setState(() => _pathStack.removeLast());
    if (!_isHome) _load(_currentPath);
  }

  Future<void> _load(String path) async {
    final ticket = ++_loadTicket;
    setState(() {
      _loading = true;
      _error = null;
      _accessIssue = DirectoryAccessIssue.none;
    });

    final result = await DeviceFileBrowser.inspectDirectory(
      path,
      hasPermissionOverride: widget.hasStoragePermissionOverride,
    );
    if (!mounted || ticket != _loadTicket) return;

    if (!result.isOk) {
      setState(() {
        _loading = false;
        _entries = [];
        _accessIssue = result.issue;
        _error = result.message ?? 'Cannot read $path';
      });
      return;
    }

    final entries = List<DeviceEntry>.from(result.entries);
    _applySort(entries);
    setState(() {
      _entries = entries;
      _loading = false;
      _error = null;
      _accessIssue = DirectoryAccessIssue.none;
    });
    _scrollToHighlightedEntry();
  }

  void _scrollToHighlightedEntry() {
    final target = _highlightedPath;
    if (target == null || target.isEmpty || _handledHighlight) return;
    _handledHighlight = true;
    final normTarget = target.replaceAll('\\', '/').toLowerCase();
    final idx = _entries.indexWhere(
      (e) => e.path.replaceAll('\\', '/').toLowerCase() == normTarget,
    );
    if (idx < 0) return;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_dirScrollCtrl.hasClients) {
        final targetOffset = (idx * 68.0).clamp(0.0, _dirScrollCtrl.position.maxScrollExtent);
        _dirScrollCtrl.animateTo(
          targetOffset,
          duration: const Duration(milliseconds: 280),
          curve: Curves.easeOutCubic,
        );
      }
      if (widget.autoOpenHighlight) {
        final entry = _entries[idx];
        if (!entry.isDirectory && ArchiveService.isArchivePath(entry.path)) {
          _openArchiveSheet(entry);
        }
      }
    });
  }

  void _applySort(List<DeviceEntry> list) {
    list.sort((a, b) {
      if (a.isDirectory != b.isDirectory) return a.isDirectory ? -1 : 1;
      int cmp;
      switch (_sortBy) {
        case 'date':
          cmp = a.modified.compareTo(b.modified);
          break;
        case 'size':
          cmp = a.size.compareTo(b.size);
          break;
        case 'type':
          cmp = a.ext.compareTo(b.ext);
          if (cmp == 0) cmp = naturalCompare(a.name, b.name);
          break;
        case 'name':
        default:
          cmp = naturalCompare(a.name, b.name);
          break;
      }
      return _sortAscending ? cmp : -cmp;
    });
  }

  void _triggerSearch(String value) {
    _searchDebounce?.cancel();
    setState(() => _searchQuery = value);
    final q = value.trim();
    if (q.isEmpty && _searchCategory == 'all') {
      setState(() {
        _searching = false;
        _searchResults = [];
      });
      return;
    }
    final ticket = ++_searchTicket;
    setState(() => _searching = true);
    _searchDebounce = Timer(const Duration(milliseconds: 200), () async {
      final root = _isHome ? PlatformPaths.storageRoot() : _currentPath;
      final hits = await DeviceFileBrowser.searchRecursive(
        rootPath: root,
        query: q,
        category: _searchCategory,
      );
      if (!mounted || ticket != _searchTicket) return;
      setState(() {
        _searchResults = hits;
        _searching = false;
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: Scaffold(
        backgroundColor: _kDark,
        appBar: _buildAppBar(),
        body: Column(
          children: [
            if (_searchMode) _buildSearchFilterChips(),
            if (!_searchMode && !_isHome) _buildBreadcrumbBar(),
            if (_selectMode) _buildSelectionBar(),
            Expanded(
              child: _searchMode
                  ? _buildSearchResultsBody()
                  : (_isHome ? _buildHome() : _buildDirectory()),
            ),
          ],
        ),
      ),
    );
  }

  PreferredSizeWidget _buildAppBar() {
    if (_searchMode) {
      return AppBar(
        backgroundColor: _kCard,
        leading: IconButton(
          icon: Icon(Icons.arrow_back_rounded, color: _c.textPrimary),
          onPressed: _back,
        ),
        title: TextField(
          controller: _searchCtrl,
          autofocus: true,
          style: TextStyle(color: _c.textPrimary, fontSize: 15),
          decoration: InputDecoration(
            hintText: _isHome
                ? 'Fast search across device storage...'
                : 'Search in ${_displayName(_currentPath)}...',
            hintStyle: TextStyle(color: _c.textSubtle, fontSize: 14),
            border: InputBorder.none,
          ),
          onChanged: _triggerSearch,
        ),
        actions: [
          if (_searchCtrl.text.isNotEmpty)
            IconButton(
              icon: Icon(Icons.clear_rounded, color: _c.textSecondary),
              onPressed: () {
                _searchCtrl.clear();
                _triggerSearch('');
              },
            ),
        ],
      );
    }

    return AppBar(
      backgroundColor: _kDark,
      elevation: 0,
      title: _isHome
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Files',
                  style: TextStyle(color: _c.textPrimary, fontSize: 18, fontWeight: FontWeight.w800),
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  'File Explorer',
                  style: TextStyle(color: _c.textMuted, fontSize: 10.5, fontWeight: FontWeight.w500),
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            )
          : Text(
              _displayName(_currentPath),
              style: TextStyle(color: _c.textPrimary, fontSize: 18, fontWeight: FontWeight.w800),
              overflow: TextOverflow.ellipsis,
            ),
      leading: IconButton(
        icon: Icon(Icons.arrow_back_rounded, color: _c.textPrimary),
        onPressed: _back,
      ),
      actions: [
        IconButton(
          icon: const Icon(Icons.search_rounded, color: _kAccent),
          tooltip: 'Fast Search',
          onPressed: () => setState(() => _searchMode = true),
        ),
        if (!_isHome) ...[
          IconButton(
            icon: Icon(Icons.create_new_folder_outlined, color: _c.textSecondary, size: 22),
            tooltip: 'New Folder',
            onPressed: _createFolderDialog,
          ),
          PopupMenuButton<String>(
            icon: Icon(Icons.sort_rounded, color: _c.textSecondary, size: 22),
            color: _c.popupBg,
            tooltip: 'Sort',
            onSelected: (v) {
              setState(() {
                if (_sortBy != v) {
                  _sortBy = v;
                  _sortAscending = v == 'name' || v == 'type';
                }
                _applySort(_entries);
              });
            },
            itemBuilder: (_) => [
              _sortOption('name', 'Name'),
              _sortOption('date', 'Date Modified'),
              _sortOption('size', 'Size'),
              _sortOption('type', 'File Type'),
            ],
          ),
          IconButton(
            icon: Icon(
              _sortAscending ? Icons.arrow_upward_rounded : Icons.arrow_downward_rounded,
              color: _c.textSecondary,
              size: 22,
            ),
            tooltip: _sortAscending ? 'Sort Descending' : 'Sort Ascending',
            onPressed: () {
              setState(() {
                _sortAscending = !_sortAscending;
                _applySort(_entries);
              });
            },
          ),
        ],
        IconButton(
          icon: Icon(Icons.delete_outline_rounded, color: _c.textSecondary, size: 22),
          tooltip: 'Trash',
          onPressed: () {
            Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => TrashPage(
                  onChanged: () {
                    if (!_isHome && mounted) _load(_currentPath);
                  },
                ),
              ),
            );
          },
        ),
        IconButton(
          icon: Icon(Icons.refresh_rounded, color: _c.textSecondary),
          tooltip: 'Refresh',
          onPressed: () => _isHome ? _ensurePermission() : _load(_currentPath),
        ),
      ],
    );
  }

  PopupMenuItem<String> _sortOption(String value, String label) {
    final selected = _sortBy == value;
    return PopupMenuItem(
      value: value,
      child: Row(
        children: [
          Icon(
            selected ? Icons.radio_button_checked : Icons.radio_button_off,
            size: 16,
            color: selected ? _kAccent : _c.textSubtle,
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: selected ? _kAccent : _c.textPrimary, fontSize: 13),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSearchFilterChips() {
    const cats = [
      ('all', 'All', Icons.apps_rounded),
      ('folders', 'Folders', Icons.folder_rounded),
      ('docs', 'Docs', Icons.description_rounded),
      ('media', 'Media', Icons.perm_media_rounded),
      ('archives', 'Zip / RAR', Icons.folder_zip_rounded),
      ('code', 'Code', Icons.code_rounded),
    ];
    return Container(
      height: 44,
      color: _kCard,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: ListView(
        scrollDirection: Axis.horizontal,
        children: [
          for (final cat in cats)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
              child: FilterChip(
                selected: _searchCategory == cat.$1,
                avatar: Icon(cat.$3, size: 14, color: _searchCategory == cat.$1 ? Colors.white : _kAccent),
                label: Text(cat.$2, style: TextStyle(fontSize: 11.5, color: _searchCategory == cat.$1 ? Colors.white : _c.textSecondary)),
                backgroundColor: _kDark,
                selectedColor: const Color(0xFF6366F1),
                side: BorderSide(color: _searchCategory == cat.$1 ? _kAccent : _c.borderStrong),
                showCheckmark: false,
                visualDensity: VisualDensity.compact,
                onSelected: (_) {
                  setState(() => _searchCategory = cat.$1);
                  _triggerSearch(_searchCtrl.text);
                },
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildBreadcrumbBar() {
    final crumbs = <({String label, String path})>[];
    final normCurrent = _currentPath.replaceAll('\\', '/');
    const internalPrefix = '/storage/emulated/0';

    if (normCurrent == internalPrefix || normCurrent.startsWith('$internalPrefix/')) {
      crumbs.add((label: 'Internal Storage', path: internalPrefix));
      final rel = normCurrent.length > internalPrefix.length
          ? normCurrent.substring(internalPrefix.length + 1)
          : '';
      var accum = internalPrefix;
      for (final seg in rel.split('/').where((s) => s.isNotEmpty)) {
        accum = '$accum/$seg';
        crumbs.add((label: seg, path: accum));
      }
    } else {
      final parts = _currentPath.split(RegExp(r'[\\/]')).where((s) => s.isNotEmpty).toList();
      for (var i = 0; i < parts.length; i++) {
        final targetParts = parts.sublist(0, i + 1);
        final targetPath = Platform.isWindows
            ? '${targetParts.first}\\${targetParts.skip(1).join('\\')}'
            : '/${targetParts.join('/')}';
        crumbs.add((label: parts[i], path: targetPath));
      }
    }

    return Container(
      height: 36,
      color: _c.surfaceAlt,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: crumbs.length + 1,
        separatorBuilder: (_, __) => Icon(Icons.chevron_right_rounded, size: 15, color: _c.textSubtle),
        itemBuilder: (_, idx) {
          if (idx == 0) {
            return InkWell(
              onTap: () => setState(() => _pathStack.clear()),
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 4),
                child: Center(child: Icon(Icons.home_rounded, size: 16, color: _kAccent)),
              ),
            );
          }
          final crumb = crumbs[idx - 1];
          final isLast = idx == crumbs.length;
          return InkWell(
            onTap: isLast ? null : () => _jumpToPath(crumb.path),
            child: Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Text(
                  crumb.label,
                  style: TextStyle(
                    color: isLast ? _c.textPrimary : _c.textMuted,
                    fontSize: 12,
                    fontWeight: isLast ? FontWeight.bold : FontWeight.w500,
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildSelectionBar() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      color: _c.surface,
      child: Row(
        children: [
          IconButton(
            icon: Icon(Icons.close_rounded, color: _c.textSecondary, size: 20),
            visualDensity: VisualDensity.compact,
            onPressed: () => setState(() {
              _selectMode = false;
              _selectedPaths.clear();
            }),
          ),
          Text('${_selectedPaths.length} selected', style: TextStyle(color: _c.textPrimary, fontWeight: FontWeight.bold, fontSize: 13)),
          const Spacer(),
          IconButton(
            icon: Icon(Icons.drive_file_move_outlined, color: _c.textSecondary, size: 20),
            tooltip: 'Move to…',
            visualDensity: VisualDensity.compact,
            onPressed: _selectedPaths.isEmpty ? null : () => _copyOrMovePaths(_selectedPaths.toList(), move: true),
          ),
          IconButton(
            icon: Icon(Icons.copy_outlined, color: _c.textSecondary, size: 19),
            tooltip: 'Copy to…',
            visualDensity: VisualDensity.compact,
            onPressed: _selectedPaths.isEmpty ? null : () => _copyOrMovePaths(_selectedPaths.toList(), move: false),
          ),
          IconButton(
            icon: const Icon(Icons.copy_all_rounded, color: Colors.cyanAccent, size: 19),
            tooltip: 'Duplicate',
            visualDensity: VisualDensity.compact,
            onPressed: _selectedPaths.isEmpty ? null : () => _duplicatePaths(_selectedPaths.toList()),
          ),
          IconButton(
            icon: const Icon(Icons.delete_outline_rounded, color: Colors.redAccent, size: 21),
            tooltip: 'Delete',
            visualDensity: VisualDensity.compact,
            onPressed: _selectedPaths.isEmpty ? null : () => _deletePathsDialog(_selectedPaths.toList()),
          ),
          PopupMenuButton<String>(
            icon: Icon(Icons.more_vert_rounded, color: _c.textSecondary, size: 20),
            color: _c.popupBg,
            tooltip: 'More selection actions',
            onSelected: (v) {
              if (v == 'select_all') {
                final src = _searchMode ? _searchResults : _entries;
                setState(() => _selectedPaths.addAll(src.map((e) => e.path)));
              } else if (v == 'zip' && _selectedPaths.isNotEmpty) {
                _compressDialog(_selectedPaths.toList());
              } else if (v == 'share' && _selectedPaths.isNotEmpty) {
                BatchShareService.showSheet(
                  context,
                  paths: _selectedPaths.toList(),
                  zipPrefix: 'makaw_files',
                );
              } else if (v == 'copy_paths' && _selectedPaths.isNotEmpty) {
                BatchShareService.copyPaths(_selectedPaths.toList());
                _toast('Copied ${_selectedPaths.length} path${_selectedPaths.length == 1 ? '' : 's'}');
              } else if (v == 'duplicate' && _selectedPaths.isNotEmpty) {
                _duplicatePaths(_selectedPaths.toList());
              }
            },
            itemBuilder: (_) => [
              PopupMenuItem(value: 'select_all', child: Text('Select All', style: TextStyle(color: _c.textPrimary))),
              if (_selectedPaths.isNotEmpty) ...[
                PopupMenuItem(value: 'duplicate', child: Text('Duplicate', style: TextStyle(color: _c.textPrimary))),
                PopupMenuItem(value: 'zip', child: Text('Compress to .zip', style: TextStyle(color: _c.textPrimary))),
                PopupMenuItem(value: 'share', child: Text('Share files…', style: TextStyle(color: _c.textPrimary))),
                PopupMenuItem(value: 'copy_paths', child: Text('Copy file paths', style: TextStyle(color: _c.textPrimary))),
              ],
            ],
          ),
        ],
      ),
    );
  }

  // ─── Quick-access home ────────────────────────────────────────────────────

  Widget _buildHome() {
    if (!_permissionGranted) return _buildPermissionBanner();
    final roots = DeviceFileBrowser.quickAccessRoots();
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        // Hero Fast Search Banner
        InkWell(
          onTap: () => setState(() => _searchMode = true),
          borderRadius: BorderRadius.circular(14),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: _kCard,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: _kAccent.withValues(alpha: 0.35)),
            ),
            child: Row(
              children: [
                const Icon(Icons.search_rounded, color: _kAccent, size: 20),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Search any file, folder, .zip or .rar across device...',
                    style: TextStyle(color: _c.textMuted, fontSize: 13),
                  ),
                ),
                const Icon(Icons.bolt_rounded, color: Color(0xFFFBBF24), size: 18),
              ],
            ),
          ),
        ),
        const SizedBox(height: 18),
        Row(
          children: [
            const Icon(Icons.storage_rounded, color: _kAccent, size: 18),
            const SizedBox(width: 8),
            Text('Quick access', style: TextStyle(color: _c.textPrimary, fontSize: 15, fontWeight: FontWeight.bold)),
          ],
        ),
        const SizedBox(height: 10),
        for (final r in roots) _buildRootTile(r),
        const SizedBox(height: 12),
        Divider(color: _c.divider),
        const SizedBox(height: 4),
        Text(
          'Long-press any files or folders to compress (.zip / .tar.gz). Tap any .zip or .rar to inspect and extract.',
          style: TextStyle(color: _c.textSubtle, fontSize: 12),
        ),
      ],
    );
  }

  Widget _buildPermissionBanner() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.folder_off, size: 56, color: _c.textSubtle),
            const SizedBox(height: 16),
            Text('Full file access required',
                style: TextStyle(color: _c.textPrimary, fontSize: 16, fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            Text('Enable "All files access" to browse, search, zip & extract files.',
                style: TextStyle(color: _c.textMuted, fontSize: 13), textAlign: TextAlign.center),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: () => _ensurePermission(request: true),
              style: FilledButton.styleFrom(backgroundColor: _kAccent),
              icon: const Icon(Icons.shield),
              label: const Text('Grant access'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRootTile(QuickAccessRoot r) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: _kCard,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: _c.border, width: 0.6),
        ),
        clipBehavior: Clip.antiAlias,
        child: ListTile(
          onTap: () => _go(r.path),
          leading: Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(color: _rootColor(r.kind).withValues(alpha: 0.15), borderRadius: BorderRadius.circular(8)),
            child: Icon(_rootIcon(r.kind), color: _rootColor(r.kind), size: 24),
          ),
          title: Text(r.label, style: TextStyle(color: _c.textPrimary, fontSize: 14, fontWeight: FontWeight.w600)),
          subtitle: Text(r.path, style: TextStyle(color: _c.textSubtle, fontSize: 11), overflow: TextOverflow.ellipsis),
          trailing: Icon(Icons.chevron_right_rounded, color: _c.textSubtle),
        ),
      ),
    );
  }

  IconData _rootIcon(IconKind k) {
    switch (k) {
      case IconKind.home: return Icons.home_rounded;
      case IconKind.download: return Icons.download_rounded;
      case IconKind.doc: return Icons.description_rounded;
      case IconKind.picture: return Icons.photo_rounded;
      case IconKind.music: return Icons.music_note_rounded;
      case IconKind.video: return Icons.movie_rounded;
      case IconKind.android: return Icons.android_rounded;
      case IconKind.root: return Icons.storage_rounded;
    }
  }

  Color _rootColor(IconKind k) {
    switch (k) {
      case IconKind.home: return const Color(0xFF38BDF8);
      case IconKind.download: return const Color(0xFFFB923C);
      case IconKind.doc: return const Color(0xFFFBBF24);
      case IconKind.picture: return const Color(0xFF38BDF8);
      case IconKind.music: return const Color(0xFFF472B6);
      case IconKind.video: return const Color(0xFFF87171);
      case IconKind.android: return const Color(0xFF22D3EE);
      case IconKind.root: return const Color(0xFF34D399);
    }
  }

  // ─── Search Results ───────────────────────────────────────────────────────

  Widget _buildSearchResultsBody() {
    if (_searching) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(color: _kAccent),
            const SizedBox(height: 12),
            Text('Searching storage...', style: TextStyle(color: _c.textMuted, fontSize: 13)),
          ],
        ),
      );
    }
    if (_searchQuery.trim().isEmpty && _searchCategory == 'all') {
      return Center(
        child: Text('Type a filename or tap a category chip above',
            style: TextStyle(color: _c.textSubtle, fontSize: 13)),
      );
    }
    if (_searchResults.isEmpty) {
      return Center(
        child: Text('No matching files or folders found',
            style: TextStyle(color: _c.textSubtle, fontSize: 14)),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.all(12),
      itemCount: _searchResults.length,
      itemBuilder: (_, i) => _buildEntry(_searchResults[i], showParentPath: true),
    );
  }

  // ─── Directory listing ────────────────────────────────────────────────────

  Widget _buildDirectory() {
    if (_loading && _entries.isEmpty) {
      return const Center(child: CircularProgressIndicator(color: _kAccent));
    }
    if (_error != null) return _buildAccessIssueState();
    if (_entries.isEmpty) {
      return Center(child: Text('Folder is empty', style: TextStyle(color: _c.textSubtle)));
    }
    return RefreshIndicator(
      color: _kAccent,
      backgroundColor: _kCard,
      onRefresh: () => _load(_currentPath),
      child: ListView.builder(
        controller: _dirScrollCtrl,
        padding: const EdgeInsets.all(12),
        itemCount: _entries.length,
        itemBuilder: (_, i) => _buildEntry(_entries[i]),
      ),
    );
  }

  Widget _buildAccessIssueState() {
    final issue = _accessIssue;
    IconData icon = Icons.error_outline;
    Color iconColor = const Color(0xFFF87171);
    String title = _error ?? 'Cannot read $_currentPath';
    String detail = 'This folder could not be opened.';
    final actions = <Widget>[];

    switch (issue) {
      case DirectoryAccessIssue.missingPermission:
        icon = Icons.folder_off_outlined;
        title = 'All files access required';
        detail = 'Enable "All files access" in Android settings to browse device storage.';
        actions.add(
          FilledButton.icon(
            onPressed: () => _ensurePermission(request: true),
            style: FilledButton.styleFrom(backgroundColor: _kAccent),
            icon: const Icon(Icons.shield_outlined, size: 18),
            label: const Text('Grant access'),
          ),
        );
        break;
      case DirectoryAccessIssue.androidProtectedSandbox:
        icon = Icons.lock_outline_rounded;
        iconColor = const Color(0xFFFBBF24);
        title = '${_displayName(_currentPath)} is protected by Android';
        detail =
            'Android 11+ restricts access to other apps\' private folders (Android/data & Android/obb), even when All Files Access is granted.';
        final makawAppDir = '${PlatformPaths.storageRoot()}/Android/data/com.hexadigitall.makaw';
        if (DeviceFileBrowser.isDirectoryReadable(makawAppDir)) {
          actions.add(
            FilledButton.icon(
              onPressed: () => _go(makawAppDir),
              style: FilledButton.styleFrom(backgroundColor: _kAccent),
              icon: const Icon(Icons.folder_special_rounded, size: 18),
              label: const Text('Open Makaw App Data'),
            ),
          );
        }
        final androidMediaDir = '${PlatformPaths.storageRoot()}/Android/media';
        if (DeviceFileBrowser.isDirectoryReadable(androidMediaDir)) {
          actions.add(
            OutlinedButton.icon(
              onPressed: () => _jumpToPath(androidMediaDir),
              icon: const Icon(Icons.perm_media_outlined, size: 18, color: _kAccent),
              label: const Text('Open Android Media'),
            ),
          );
        }
        actions.add(
          OutlinedButton.icon(
            onPressed: _back,
            icon: Icon(Icons.arrow_back_rounded, size: 18, color: _c.textSecondary),
            label: Text('Go Back', style: TextStyle(color: _c.textPrimary)),
          ),
        );
        break;
      case DirectoryAccessIssue.osProtectedSystemPath:
        icon = Icons.admin_panel_settings_outlined;
        iconColor = const Color(0xFFFBBF24);
        title = '${_displayName(_currentPath)} is restricted';
        detail =
            'System locations above Internal Storage are protected by Android on non-rooted devices.';
        actions.add(
          FilledButton.icon(
            onPressed: () => _jumpToPath(PlatformPaths.storageRoot()),
            style: FilledButton.styleFrom(backgroundColor: _kAccent),
            icon: const Icon(Icons.smartphone_rounded, size: 18),
            label: const Text('Open Internal Storage'),
          ),
        );
        actions.add(
          OutlinedButton.icon(
            onPressed: _back,
            icon: Icon(Icons.arrow_back_rounded, size: 18, color: _c.textSecondary),
            label: Text('Go Back', style: TextStyle(color: _c.textPrimary)),
          ),
        );
        break;
      case DirectoryAccessIssue.notFound:
      case DirectoryAccessIssue.ioError:
      case DirectoryAccessIssue.none:
        detail = 'Check that the folder still exists or try refreshing.';
        actions.add(
          FilledButton.icon(
            onPressed: () => _load(_currentPath),
            style: FilledButton.styleFrom(backgroundColor: _kAccent),
            icon: const Icon(Icons.refresh_rounded, size: 18),
            label: const Text('Retry'),
          ),
        );
        actions.add(
          OutlinedButton.icon(
            onPressed: _back,
            icon: Icon(Icons.arrow_back_rounded, size: 18, color: _c.textSecondary),
            label: Text('Go Back', style: TextStyle(color: _c.textPrimary)),
          ),
        );
        break;
    }

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: iconColor, size: 48),
            const SizedBox(height: 12),
            Text(
              title,
              textAlign: TextAlign.center,
              style: TextStyle(color: _c.textPrimary, fontSize: 15, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            Text(
              detail,
              textAlign: TextAlign.center,
              style: TextStyle(color: _c.textMuted, fontSize: 12.5, height: 1.45),
            ),
            const SizedBox(height: 18),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: actions,
            ),
          ],
        ),
      ),
    );
  }

  static const _videoExts = {'mp4', 'mkv', 'webm', 'avi', 'mov', 'flv', 'wmv', '3gp', 'm4v'};
  static const _audioExts = {'mp3', 'wav', 'aac', 'flac', 'ogg', 'm4a', 'wma', 'opus'};
  static const _imgExts = {'jpg', 'jpeg', 'png', 'gif', 'webp', 'bmp'};

  Widget _buildLeading(DeviceEntry e) {
    final ext = e.ext.toLowerCase();
    if (_imgExts.contains(ext)) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: Image.file(
          File(e.path),
          width: 42,
          height: 42,
          fit: BoxFit.cover,
          cacheWidth: 100,
          cacheHeight: 100,
          errorBuilder: (_, __, ___) => _defaultLeading(e),
        ),
      );
    }
    if (_audioExts.contains(ext) || _videoExts.contains(ext)) {
      return MediaArtworkWidget(
        filePath: e.path,
        isVideo: _videoExts.contains(ext),
        width: 42,
        height: 42,
        borderRadius: BorderRadius.circular(8),
        fallback: _defaultLeading(e),
      );
    }
    return _defaultLeading(e);
  }

  Widget _defaultLeading(DeviceEntry e) {
    return Container(
      width: 42,
      height: 42,
      decoration: BoxDecoration(
        color: _fileColor(e.ext).withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Center(child: Icon(_fileIcon(e.ext), color: _fileColor(e.ext), size: 21)),
    );
  }

  Widget _buildEntry(DeviceEntry e, {bool showParentPath = false}) {
    final selected = _selectedPaths.contains(e.path);
    final isHighlighted = _highlightedPath != null &&
        _highlightedPath!.replaceAll('\\', '/').toLowerCase() == e.path.replaceAll('\\', '/').toLowerCase();
    final isArchive = !e.isDirectory && ArchiveService.isArchivePath(e.path);

    void handleTap() {
      if (_selectMode) {
        setState(() {
          if (selected) {
            _selectedPaths.remove(e.path);
            if (_selectedPaths.isEmpty) _selectMode = false;
          } else {
            _selectedPaths.add(e.path);
          }
        });
        return;
      }
      if (e.isDirectory) {
        _go(e.path);
      } else if (isArchive) {
        _openArchiveSheet(e);
      } else {
        widget.openFile(e.path);
      }
    }

    final isRestrictedDir = e.isDirectory && DeviceFileBrowser.isAndroidRestrictedPath(e.path);

    return Padding(
      padding: const EdgeInsets.only(bottom: 5),
      child: Material(
        color: selected
            ? _c.accentIndigo.withValues(alpha: 0.14)
            : (isHighlighted ? _c.accentTeal.withValues(alpha: 0.14) : _kCard),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(11),
          side: BorderSide(
            color: selected
                ? _kAccent
                : (isHighlighted ? const Color(0xFF14B8A6) : _kBorder),
            width: (selected || isHighlighted) ? 1.4 : 0.6,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: ListTile(
          onTap: handleTap,
          onLongPress: () => setState(() {
            _selectMode = true;
            _selectedPaths.add(e.path);
          }),
          leading: e.isDirectory
              ? Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: (isRestrictedDir ? const Color(0xFFFBBF24) : _kAccent).withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Icon(
                    isRestrictedDir ? Icons.folder_off_outlined : Icons.folder_rounded,
                    color: isRestrictedDir ? const Color(0xFFFBBF24) : _kAccent,
                    size: 24,
                  ),
                )
              : _buildLeading(e),
          title: Text(e.name, style: TextStyle(color: _c.textPrimary, fontSize: 14, fontWeight: FontWeight.w500), overflow: TextOverflow.ellipsis),
          subtitle: Text(
            showParentPath
                ? '${e.isDirectory ? 'Folder' : e.sizeLabel}  \u2022  ${p.dirname(e.path)}'
                : (isRestrictedDir
                    ? 'Restricted by Android 11+'
                    : (e.isDirectory ? 'Folder' : '${e.sizeLabel}  \u2022  ${_fmtDate(e.modified)}')),
            style: TextStyle(color: _c.textSubtle, fontSize: 11),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: _selectMode
              ? Checkbox(
                  value: selected,
                  activeColor: _kAccent,
                  onChanged: (_) => handleTap(),
                )
              : PopupMenuButton<String>(
                  icon: Icon(Icons.more_vert_rounded, color: _c.textMuted, size: 19),
                  color: _c.popupBg,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: BorderSide(color: _c.borderStrong)),
                  onSelected: (v) {
                    if (v == 'open') handleTap();
                    else if (v == 'extract') _extractArchive(e.path, createSubfolder: true);
                    else if (v == 'extract_here') _extractArchive(e.path, createSubfolder: false);
                    else if (v == 'copy') _copyOrMovePaths([e.path], move: false);
                    else if (v == 'move') _copyOrMovePaths([e.path], move: true);
                    else if (v == 'duplicate') _duplicatePaths([e.path]);
                    else if (v == 'zip') _compressDialog([e.path]);
                    else if (v == 'targz') _compressDialog([e.path], format: 'tar.gz');
                    else if (v == 'rename') _renameDialog(e);
                    else if (v == 'share' && !e.isDirectory) Share.shareXFiles([XFile(e.path)]);
                    else if (v == 'info') _showPropertiesDialog(e);
                    else if (v == 'delete') _deletePathsDialog([e.path]);
                  },
                  itemBuilder: (_) => [
                    PopupMenuItem(value: 'open', child: Text(e.isDirectory ? 'Open Folder' : (isArchive ? 'Inspect Archive' : 'Open'), style: TextStyle(color: _c.textPrimary))),
                    if (isArchive) ...[
                      const PopupMenuItem(value: 'extract', child: Text('Extract to Folder', style: TextStyle(color: Color(0xFFFB923C), fontWeight: FontWeight.w600))),
                      PopupMenuItem(value: 'extract_here', child: Text('Extract Here', style: TextStyle(color: _c.textPrimary))),
                    ],
                    PopupMenuItem(value: 'copy', child: Text('Copy to…', style: TextStyle(color: _c.textPrimary))),
                    PopupMenuItem(value: 'move', child: Text('Move to…', style: TextStyle(color: _c.textPrimary))),
                    PopupMenuItem(value: 'duplicate', child: Text('Duplicate', style: TextStyle(color: Colors.cyanAccent))),
                    PopupMenuItem(value: 'zip', child: Text('Compress (.zip)', style: TextStyle(color: _c.accent))),
                    PopupMenuItem(value: 'targz', child: Text('Compress (.tar.gz)', style: TextStyle(color: _c.textPrimary))),
                    PopupMenuItem(value: 'rename', child: Text('Rename', style: TextStyle(color: _c.textPrimary))),
                    if (!e.isDirectory)
                      PopupMenuItem(value: 'share', child: Text('Share', style: TextStyle(color: _c.textPrimary))),
                    PopupMenuItem(value: 'info', child: Text('Properties', style: TextStyle(color: _c.textPrimary))),
                    const PopupMenuItem(value: 'delete', child: Text('Delete', style: TextStyle(color: Colors.redAccent))),
                  ],
                ),
        ),
      ),
    );
  }

  // ─── Archive Operations (Zip / RAR / Tar.gz) ──────────────────────────────

  Future<void> _openArchiveSheet(DeviceEntry archiveEntry) async {
    showModalBottomSheet(
      context: context,
      backgroundColor: _kCard,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => DraggableScrollableSheet(
        initialChildSize: 0.65,
        maxChildSize: 0.92,
        minChildSize: 0.4,
        expand: false,
        builder: (_, sc) => FutureBuilder<List<ArchiveEntryInfo>>(
          future: ArchiveService.inspectArchive(archiveEntry.path),
          builder: (_, snap) {
            final entries = snap.data ?? const [];
            return Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 12, 10),
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFB923C).withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: const Icon(Icons.folder_zip_rounded, color: Color(0xFFFB923C), size: 24),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(archiveEntry.name, style: TextStyle(color: _c.textPrimary, fontSize: 15, fontWeight: FontWeight.bold), overflow: TextOverflow.ellipsis),
                            Text(
                              snap.connectionState == ConnectionState.waiting
                                  ? 'Inspecting archive...'
                                  : '${entries.length} items  \u2022  ${archiveEntry.sizeLabel}',
                              style: TextStyle(color: _c.textMuted, fontSize: 12),
                            ),
                          ],
                        ),
                      ),
                      IconButton(icon: Icon(Icons.close, color: _c.textSubtle), onPressed: () => Navigator.pop(ctx)),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                  child: Row(
                    children: [
                      Expanded(
                        child: ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFFFB923C),
                            foregroundColor: Colors.black,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                          ),
                          icon: const Icon(Icons.unarchive_rounded, size: 18),
                          label: const Text('Extract to Folder', style: TextStyle(fontWeight: FontWeight.bold)),
                          onPressed: () {
                            Navigator.pop(ctx);
                            _extractArchive(archiveEntry.path, createSubfolder: true);
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: _c.textPrimary,
                            side: BorderSide(color: _c.borderStrong),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                          ),
                          icon: const Icon(Icons.drive_folder_upload_rounded, size: 18),
                          label: const Text('Extract Here'),
                          onPressed: () {
                            Navigator.pop(ctx);
                            _extractArchive(archiveEntry.path, createSubfolder: false);
                          },
                        ),
                      ),
                    ],
                  ),
                ),
                Divider(color: _kBorder),
                Expanded(
                  child: snap.connectionState == ConnectionState.waiting
                      ? const Center(child: CircularProgressIndicator(color: Color(0xFFFB923C)))
                      : entries.isEmpty
                          ? Center(
                              child: Padding(
                                padding: const EdgeInsets.all(24),
                                child: Text(
                                  'Archive preview unavailable for this format — tap Extract to attempt extraction.',
                                  style: TextStyle(color: _c.textMuted, fontSize: 13),
                                  textAlign: TextAlign.center,
                                ),
                              ),
                            )
                          : ListView.builder(
                              controller: sc,
                              itemCount: entries.length,
                              itemBuilder: (_, i) {
                                final item = entries[i];
                                return ListTile(
                                  dense: true,
                                  leading: Icon(
                                    item.isDirectory ? Icons.folder_rounded : Icons.insert_drive_file_outlined,
                                    color: item.isDirectory ? _kAccent : _c.textMuted,
                                    size: 19,
                                  ),
                                  title: Text(item.name, style: TextStyle(color: _c.textPrimary, fontSize: 13), overflow: TextOverflow.ellipsis),
                                  trailing: item.isDirectory
                                      ? null
                                      : Text(_fmtBytes(item.size), style: TextStyle(color: _c.textSubtle, fontSize: 11)),
                                );
                              },
                            ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Future<void> _extractArchive(String archivePath, {required bool createSubfolder}) async {
    final parent = p.dirname(archivePath);
    final stem = p.basenameWithoutExtension(archivePath).replaceAll(RegExp(r'\.tar$', caseSensitive: false), '');
    final destDir = createSubfolder ? ArchiveService.uniquePath(p.join(parent, stem)) : parent;

    _showProgressDialog('Extracting ${p.basename(archivePath)}...');
    final res = await ArchiveService.extractArchive(archivePath: archivePath, destinationDir: destDir);
    if (!mounted) return;
    Navigator.of(context, rootNavigator: true).pop(); // close progress dialog

    if (res.success) {
      if (!_isHome) _load(_currentPath);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: const Color(0xFF10B981),
          behavior: SnackBarBehavior.floating,
          content: Text(res.message, style: const TextStyle(color: Colors.black, fontWeight: FontWeight.w600)),
          action: SnackBarAction(
            label: 'Open Folder',
            textColor: Colors.black,
            onPressed: () => _go(res.outputPath),
          ),
        ),
      );
    } else if (res.canTryExternalFallback) {
      showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: _kCard,
          title: Text('Archive Notice', style: TextStyle(color: _c.textPrimary, fontSize: 16)),
          content: Text(res.message, style: TextStyle(color: _c.textMuted, fontSize: 13)),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: Text('Close', style: TextStyle(color: _c.textMuted))),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFFB923C), foregroundColor: Colors.black),
              onPressed: () {
                Navigator.pop(ctx);
                OpenFilex.open(archivePath);
              },
              child: const Text('Open Externally'),
            ),
          ],
        ),
      );
    } else {
      _toast(res.message);
    }
  }

  Future<void> _compressDialog(List<String> sourcePaths, {String format = 'zip'}) async {
    if (sourcePaths.isEmpty) return;
    final defaultBase = sourcePaths.length == 1
        ? p.basenameWithoutExtension(sourcePaths.first)
        : 'Makaw_Archive_${DateTime.now().millisecondsSinceEpoch}';
    final ctrl = TextEditingController(text: defaultBase);
    final ext = format == 'tar.gz' ? 'tar.gz' : 'zip';

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _kCard,
        title: Text('Compress to .$ext', style: TextStyle(color: _c.textPrimary, fontSize: 16, fontWeight: FontWeight.bold)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('${sourcePaths.length} ${sourcePaths.length == 1 ? 'item' : 'items'} selected',
                style: TextStyle(color: _c.textMuted, fontSize: 12)),
            const SizedBox(height: 12),
            TextField(
              controller: ctrl,
              autofocus: true,
              style: TextStyle(color: _c.textPrimary, fontSize: 14),
              decoration: InputDecoration(
                labelText: 'Archive Name',
                suffixText: '.$ext',
                labelStyle: TextStyle(color: _c.textMuted),
                enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: _c.borderStrong)),
                focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: _kAccent)),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text('Cancel', style: TextStyle(color: _c.textMuted))),
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(backgroundColor: _kAccent, foregroundColor: Colors.white),
            icon: const Icon(Icons.folder_zip_rounded, size: 17),
            label: const Text('Compress'),
            onPressed: () => Navigator.pop(ctx, true),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    final rawName = ctrl.text.trim().isEmpty ? defaultBase : ctrl.text.trim();
    final parent = _isHome ? p.dirname(sourcePaths.first) : _currentPath;
    final cleanName = rawName.endsWith('.$ext') ? rawName : '$rawName.$ext';
    final outPath = ArchiveService.uniquePath(p.join(parent, p.basename(cleanName)));

    _showProgressDialog('Compressing to ${p.basename(outPath)}...');
    final res = format == 'tar.gz'
        ? await ArchiveService.createTarGz(sourcePaths: sourcePaths, outputPath: outPath)
        : await ArchiveService.createZip(sourcePaths: sourcePaths, outputZipPath: outPath);
    if (!mounted) return;
    Navigator.of(context, rootNavigator: true).pop();

    setState(() {
      _selectMode = false;
      _selectedPaths.clear();
    });
    if (!_isHome) _load(_currentPath);
    _toast(res.message);
  }

  void _showProgressDialog(String msg) {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => AlertDialog(
        backgroundColor: _kCard,
        content: Row(
          children: [
            const CircularProgressIndicator(color: Color(0xFFFB923C)),
            const SizedBox(width: 16),
            Expanded(child: Text(msg, style: TextStyle(color: _c.textPrimary, fontSize: 13))),
          ],
        ),
      ),
    );
  }

  // ─── Folder / File Operations ─────────────────────────────────────────────

  Future<void> _createFolderDialog() async {
    final ctrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _kCard,
        title: Text('New Folder', style: TextStyle(color: _c.textPrimary, fontSize: 16)),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          style: TextStyle(color: _c.textPrimary),
          decoration: InputDecoration(hintText: 'Folder name', hintStyle: TextStyle(color: _c.textSubtle)),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text('Cancel', style: TextStyle(color: _c.textMuted))),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Create', style: TextStyle(color: _kAccent))),
        ],
      ),
    );
    if (ok == true && ctrl.text.trim().isNotEmpty) {
      try {
        await Directory(p.join(_currentPath, ctrl.text.trim())).create(recursive: true);
        _load(_currentPath);
      } catch (e) {
        _toast('Failed to create folder: $e');
      }
    }
  }

  Future<void> _renameDialog(DeviceEntry entry) async {
    final ctrl = TextEditingController(text: entry.name);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _kCard,
        title: Text('Rename', style: TextStyle(color: _c.textPrimary, fontSize: 16)),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          style: TextStyle(color: _c.textPrimary),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text('Cancel', style: TextStyle(color: _c.textMuted))),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Rename', style: TextStyle(color: _kAccent))),
        ],
      ),
    );
    if (ok == true && ctrl.text.trim().isNotEmpty && ctrl.text.trim() != entry.name) {
      final newPath = p.join(p.dirname(entry.path), ctrl.text.trim());
      try {
        if (entry.isDirectory) {
          await Directory(entry.path).rename(newPath);
        } else {
          await File(entry.path).rename(newPath);
        }
        if (!_isHome) _load(_currentPath);
        if (_searchMode) _triggerSearch(_searchCtrl.text);
      } catch (e) {
        _toast('Rename failed: $e');
      }
    }
  }

  Future<void> _duplicatePaths(List<String> paths) async {
    if (paths.isEmpty) return;
    final res = await FileActionService.duplicateItems(paths);
    if (!mounted) return;
    setState(() {
      _selectMode = false;
      _selectedPaths.clear();
    });
    if (!_isHome) _load(_currentPath);
    if (_searchMode) _triggerSearch(_searchCtrl.text);
    _toast(res.summaryMessage);
  }

  Future<void> _copyOrMovePaths(List<String> paths, {required bool move}) async {
    if (paths.isEmpty) return;
    final dest = await MakawFolderPicker.pickDirectory(
      context,
      title: move ? 'Move to Folder' : 'Copy to Folder',
      initialPath: _currentPath.isNotEmpty ? _currentPath : PlatformPaths.storageRoot(),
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
    if (!_isHome) _load(_currentPath);
    if (_searchMode) _triggerSearch(_searchCtrl.text);
    _toast(res.summaryMessage);
  }

  Future<void> _deletePathsDialog(List<String> paths) async {
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _kCard,
        title: Text('Remove ${paths.length} ${paths.length == 1 ? 'item' : 'items'}?',
            style: TextStyle(color: _c.textPrimary, fontSize: 16)),
        content: Text(
          'Move to Trash to keep items recoverable, or permanently delete them from storage.',
          style: TextStyle(color: _c.textMuted, fontSize: 13),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text('Cancel', style: TextStyle(color: _c.textMuted))),
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'permanent'),
            child: const Text('Delete permanently', style: TextStyle(color: Colors.redAccent)),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: _kAccent),
            onPressed: () => Navigator.pop(ctx, 'trash'),
            child: const Text('Move to Trash'),
          ),
        ],
      ),
    );
    if (choice == null) return;
    final res = await FileActionService.deleteItems(
      paths,
      permanent: choice == 'permanent',
      originWorkspace: 'files',
    );
    if (!mounted) return;
    setState(() {
      _selectMode = false;
      _selectedPaths.clear();
    });
    if (!_isHome) _load(_currentPath);
    if (_searchMode) _triggerSearch(_searchCtrl.text);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(res.summaryMessage),
        behavior: SnackBarBehavior.floating,
        action: choice == 'trash'
            ? SnackBarAction(
                label: 'Open Trash',
                onPressed: () {
                  if (!mounted) return;
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => TrashPage(
                        onChanged: () {
                          if (!_isHome && mounted) _load(_currentPath);
                        },
                      ),
                    ),
                  );
                },
              )
            : null,
      ),
    );
  }

  void _showPropertiesDialog(DeviceEntry e) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _kCard,
        title: Text(e.name, style: TextStyle(color: _c.textPrimary, fontSize: 15)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Path: ${e.path}', style: TextStyle(color: _c.textMuted, fontSize: 12)),
            const SizedBox(height: 6),
            Text('Type: ${e.isDirectory ? 'Folder' : '${e.ext.toUpperCase()} File'}', style: TextStyle(color: _c.textSecondary, fontSize: 12)),
            if (!e.isDirectory) Text('Size: ${e.sizeLabel} (${e.size} B)', style: TextStyle(color: _c.textSecondary, fontSize: 12)),
            Text('Modified: ${e.modified.toLocal().toString().split('.').first}', style: TextStyle(color: _c.textSecondary, fontSize: 12)),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close', style: TextStyle(color: _kAccent))),
        ],
      ),
    );
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), duration: const Duration(seconds: 2), behavior: SnackBarBehavior.floating),
    );
  }

  String _fmtDate(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  String _fmtBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1048576) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / 1048576).toStringAsFixed(1)} MB';
  }

  IconData _fileIcon(String ext) {
    const video = {'mp4', 'mkv', 'webm', 'avi', 'mov', 'flv', 'wmv', '3gp', 'm4v'};
    const audio = {'mp3', 'wav', 'aac', 'flac', 'ogg', 'm4a', 'wma', 'opus'};
    const img = {'jpg', 'jpeg', 'png', 'gif', 'webp', 'bmp', 'svg'};
    const docs = {'pdf', 'epub', 'doc', 'docx', 'odt', 'rtf', 'pages'};
    const code = {'dart', 'js', 'ts', 'py', 'java', 'kt', 'c', 'cpp', 'h', 'go', 'rs', 'json', 'xml', 'yaml', 'yml', 'ini', 'cfg', 'html', 'htm', 'css', 'sh', 'sql', 'lrc', 'srt'};
    if (video.contains(ext)) return Icons.movie_rounded;
    if (audio.contains(ext)) return Icons.music_note_rounded;
    if (img.contains(ext)) return Icons.image_rounded;
    if (docs.contains(ext)) return Icons.description_rounded;
    if (code.contains(ext)) return Icons.code_rounded;
    if (ext == 'apk') return Icons.android_rounded;
    if (ArchiveService.supportedArchiveExts.contains(ext)) return Icons.folder_zip_rounded;
    return Icons.insert_drive_file_rounded;
  }

  Color _fileColor(String ext) {
    const video = {'mp4', 'mkv', 'webm', 'avi', 'mov', 'flv', 'wmv', '3gp', 'm4v'};
    const audio = {'mp3', 'wav', 'aac', 'flac', 'ogg', 'm4a', 'wma', 'opus'};
    const img = {'jpg', 'jpeg', 'png', 'gif', 'webp', 'bmp', 'svg'};
    const docs = {'pdf', 'epub', 'doc', 'docx', 'odt', 'rtf', 'pages'};
    const code = {'dart', 'js', 'ts', 'py', 'java', 'kt', 'c', 'cpp', 'h', 'go', 'rs', 'json', 'xml', 'yaml', 'yml', 'ini', 'cfg', 'html', 'htm', 'css', 'sh', 'sql', 'lrc', 'srt'};
    if (video.contains(ext)) return const Color(0xFFF87171);
    if (audio.contains(ext)) return const Color(0xFFF472B6);
    if (img.contains(ext)) return const Color(0xFF38BDF8);
    if (docs.contains(ext)) return const Color(0xFFFBBF24);
    if (code.contains(ext)) return const Color(0xFF22D3EE);
    if (ext == 'apk') return const Color(0xFF34D399);
    if (ArchiveService.supportedArchiveExts.contains(ext)) return const Color(0xFFFB923C);
    return const Color(0xFF94A3B8);
  }

  String _displayName(String path) {
    final norm = path.replaceAll('\\', '/').replaceAll(RegExp(r'/+$'), '');
    if (norm.isEmpty || path == '/' || path == r'\') return 'Device root';
    if (norm.toLowerCase() == '/storage/emulated/0') return 'Internal Storage';
    final parts = path.split(RegExp(r'[\\/]')).where((p) => p.isNotEmpty).toList();
    return parts.isNotEmpty ? parts.last : path;
  }
}
