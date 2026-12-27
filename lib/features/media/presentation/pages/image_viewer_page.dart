import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:intl/intl.dart';
import 'package:share_plus/share_plus.dart';
import '../../../../core/platform/android_media_access.dart';
import '../../../../core/utils/stable_path_id.dart';
import '../../data/services/image_viewer_service.dart';
import 'iris_editor_page.dart';
import '../../../documents/data/services/file_action_service.dart';
import '../../../documents/presentation/pages/trash_page.dart';
import '../../../../app/providers/service_providers.dart';
import '../../../../core/brand/makaw_brand.dart';
import '../../../../core/services/batch_share_service.dart';
import '../../../../core/theme/makaw_theme.dart';
import '../../../../core/ui/makaw_folder_picker.dart';
import '../../../../core/ui/makaw_toast.dart';
import '../../../../core/ui/selection_action_bar.dart';

/// Iris — the gallery and photo tool (`MakawBrand.gallery`).
///
/// Owns everything photo-related: device photo gallery (grouped by date,
/// folders, favourites, trash), full-screen viewer (zoom, share, copy/move,
/// delete, details), and entry into [IrisEditorPage] (crop, adjust, filters,
/// background removal, OCR). Lounge no longer contains any photo features.
///
/// Opened from Home (Apps tile or quick action), the file viewer, or with an
/// [initialImagePath] to land directly on one photo (e.g. from Files/Home
/// recent). Scanning requests photo access when needed; a silent scan runs
/// when access was already granted.
class ImageViewerWidget extends ConsumerStatefulWidget {
  /// Optional photo to open straight in the full-screen viewer.
  final String? initialImagePath;

  const ImageViewerWidget({super.key, this.initialImagePath});

  @override
  ConsumerState<ImageViewerWidget> createState() => _ImageViewerWidgetState();
}

class _ImageViewerWidgetState extends ConsumerState<ImageViewerWidget> {
  String _page = 'photos';
  String? _selectedFolder;
  ImageFileInfo? _viewerImage;
  bool _selectMode = false;
  bool _standaloneViewer = false;
  int _viewerEpoch = 0;
  String _filter = 'all';
  final Set<int> _selectedIds = {};
  final _kAccent = const Color(0xFF818CF8);
  MakawColors get _c => MakawColors.of(context);
  Color get _kDark => _c.bg;
  Color get _kMuted => _c.textMuted;
  Color get _kCard => _c.surface;

  ImageViewerService? _boundService;
  ImageViewerService get _service => _boundService ?? ref.read(imageViewerServiceProvider) ?? ImageViewerService();

  @override
  void initState() {
    super.initState();
    _boundService = ref.read(imageViewerServiceProvider) ?? ImageViewerService();
    _service.addListener(_onServiceChanged);
    final initial = widget.initialImagePath;
    if (initial != null && initial.isNotEmpty) {
      final file = File(initial);
      _viewerImage = ImageFileInfo(
        id: stablePathId(initial),
        filePath: initial,
        fileName: p.basename(initial),
        folder: p.basename(p.dirname(initial)),
        dateTime: file.existsSync() ? file.statSync().modified : null,
        fileSize: file.existsSync() ? file.lengthSync() : 0,
      );
      _page = 'viewer';
      _standaloneViewer = true;
    }
    // Silent scan when photo access was already granted — but never behind
    // a single-photo viewer (the user asked for one photo, not a library
    // scan), and never force-rescan merely because the catalog is empty
    // (that would rescan on every open when there simply are no photos).
    // The empty state and the refresh action run the explicit permission
    // request instead.
    if (!_standaloneViewer) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _silentScan());
    }
  }

  Future<void> _silentScan() async {
    final svc = _service;
    if (svc.isScanning || !mounted) return;
    try {
      if (Platform.isAndroid) {
        final available =
            await AndroidMediaAccess.grantedOnly({MediaAccessKind.photos});
        if (available.contains(MediaAccessKind.photos)) {
          await svc.scanAllImages(force: svc.isCatalogDirty);
        }
      } else {
        await svc.scanAllImages(force: svc.isCatalogDirty);
      }
    } catch (_) {}
  }

  /// Explicit refresh: asks for photo access (if needed) then scans.
  Future<void> _requestPhotosAccessAndScan() async {
    final svc = _service;
    if (svc.isScanning) return;
    try {
      if (Platform.isAndroid) {
        final available =
            await AndroidMediaAccess.request({MediaAccessKind.photos});
        if (!available.contains(MediaAccessKind.photos)) {
          if (mounted) {
            MakawToast.warning(
              context,
              'Photo access is needed to show images. Enable it in Android app settings.',
            );
          }
          return;
        }
      }
      await svc.scanAllImages(force: true);
    } catch (e) {
      if (mounted) MakawToast.error(context, 'Photo scan failed: $e');
    }
  }

  Future<void> _pickAndEditPhoto() async {
    try {
      final res = await FilePicker.platform.pickFiles(type: FileType.image);
      final path = res?.files.isNotEmpty == true ? res!.files.first.path : null;
      if (path == null || path.isEmpty || !mounted) return;
      await _openEditorPath(path);
    } catch (e) {
      if (mounted) MakawToast.error(context, 'Could not open the photo picker: $e');
    }
  }

  Future<void> _openEditorPath(String path) async {
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => IrisEditorPage(filePath: path)),
    );
    await _reloadImagesAfterMutation();
    // Refresh the viewer image in case the editor overwrote this path in
    // place (FileImage is cached by path).
    if (mounted) setState(() => _viewerEpoch++);
  }

  void _onServiceChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _service.removeListener(_onServiceChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _kDark,
      appBar: _page == 'viewer' ? null : _buildAppBar(),
      body: _buildBody(),
    );
  }

  PreferredSizeWidget _buildAppBar() {
    final isPhotos = _page == 'photos';
    final isFolders = _page == 'folders' && _selectedFolder == null;
    final isFav = _page == 'favorites';

    String title;
    if (isFav) title = 'Favourites';
    else if (_selectedFolder != null) title = _selectedFolder!;
    else title = MakawBrand.gallery;

    return AppBar(
      backgroundColor: _kDark,
      foregroundColor: _c.textPrimary,
      title: isFav || _selectedFolder != null
          ? Text(title, style: TextStyle(color: _c.textPrimary, fontSize: 18, fontWeight: FontWeight.bold))
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(title, style: TextStyle(color: _c.textPrimary, fontSize: 18, fontWeight: FontWeight.bold)),
                Text('Gallery · Photos & Editor', style: TextStyle(color: _c.textMuted, fontSize: 10.5, fontWeight: FontWeight.w500)),
              ],
            ),
      leading: IconButton(
        icon: Icon(Icons.arrow_back, color: _c.textPrimary),
        tooltip: 'Back',
        onPressed: () {
          // One-step back: folder contents → folders list, then pop to hub.
          if (_selectedFolder != null) {
            setState(() {
              _selectedFolder = null;
              _page = 'folders';
            });
          } else {
            Navigator.of(context).pop();
          }
        },
      ),
      actions: [
        IconButton(
          icon: Icon(Icons.add_photo_alternate_outlined, color: _c.textPrimary),
          tooltip: 'Open a photo in Iris Editor',
          onPressed: _pickAndEditPhoto,
        ),
        IconButton(
          icon: Icon(Icons.refresh_rounded, color: _c.textPrimary),
          tooltip: 'Scan photos',
          onPressed: _requestPhotosAccessAndScan,
        ),
        if (isPhotos || isFolders)
          PopupMenuButton<String>(
            icon: Icon(Icons.more_vert, color: _c.textPrimary),
            onSelected: (v) {
              if (v == 'select') setState(() => _selectMode = !_selectMode);
              else if (v == 'trash') _openTrashPage();
              else if (v == 'favorites') setState(() => _page = 'favorites');
              else if (v == 'edit') _pickAndEditPhoto();
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'edit', child: ListTile(leading: Icon(Icons.auto_fix_high_rounded), title: Text('Edit a photo…'))),
              PopupMenuItem(value: 'select', child: ListTile(leading: Icon(Icons.checklist), title: Text('Select items'))),
              PopupMenuItem(value: 'trash', child: ListTile(leading: Icon(Icons.delete_outline), title: Text('Trash'))),
              PopupMenuItem(value: 'favorites', child: ListTile(leading: Icon(Icons.star_border), title: Text('Favourites'))),
            ],
          ),
        if (isFav)
          IconButton(
            icon: Icon(Icons.close, color: _c.textPrimary),
            onPressed: () => setState(() => _page = 'photos'),
          ),
      ],
    );
  }

  Future<void> _reloadImagesAfterMutation() async {
    _service.markCatalogDirty();
    await _service.scanAllImages();
  }

  Future<void> _openEditor(ImageFileInfo img) async {
    await _openEditorPath(img.filePath);
  }

  void _openTrashPage() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => TrashPage(onChanged: _reloadImagesAfterMutation),
      ),
    );
  }

  Future<void> _copyOrMoveImages(List<String> paths, {required bool move}) async {
    if (paths.isEmpty) return;
    final dest = await MakawFolderPicker.pickDirectory(
      context,
      title: move ? 'Move photos to' : 'Copy photos to',
      initialPath: p.dirname(paths.first),
    );
    if (dest == null || dest.isEmpty || !mounted) return;
    final res = move
        ? await FileActionService.moveItems(paths, dest)
        : await FileActionService.copyItems(paths, dest);
    if (!mounted) return;
    setState(() {
      _selectedIds.clear();
      _selectMode = false;
      if (move && _page == 'viewer') {
        _viewerImage = null;
        _page = 'photos';
      }
    });
    if (res.hasFailures) {
      MakawToast.error(context, res.summaryMessage);
    } else {
      MakawToast.success(context, res.summaryMessage);
    }
    await _reloadImagesAfterMutation();
  }

  Future<void> _deleteImages(List<String> paths) async {
    if (paths.isEmpty) return;
    final c = _c;
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: c.popupBg,
        title: Text(
          'Delete ${paths.length == 1 ? p.basename(paths.first) : '${paths.length} photos'}?',
          style: TextStyle(color: c.textPrimary, fontSize: 15),
        ),
        content: Text(
          'Move to Makaw Trash (recoverable) or delete permanently from device storage.',
          style: TextStyle(color: c.textMuted, fontSize: 13),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text('Cancel', style: TextStyle(color: c.textMuted))),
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
      originWorkspace: 'photos',
    );
    if (!mounted) return;
    setState(() {
      _selectedIds.clear();
      _selectMode = false;
      if (_page == 'viewer') {
        _viewerImage = null;
        _page = 'photos';
      }
    });
    if (!permanent && res.succeeded > 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(res.summaryMessage),
          action: SnackBarAction(
            label: 'Open Trash',
            onPressed: _openTrashPage,
          ),
        ),
      );
    } else if (res.hasFailures) {
      MakawToast.error(context, res.summaryMessage);
    } else {
      MakawToast.success(context, res.summaryMessage);
    }
    await _reloadImagesAfterMutation();
  }

  Widget _buildImageSelectBar(List<ImageFileInfo> scope) {
    final selectedPaths = _service.allImages
        .where((e) => _selectedIds.contains(e.id))
        .map((e) => e.filePath)
        .toList();
    final hasSel = selectedPaths.isNotEmpty;
    return SelectionActionBar(
      title: '${_selectedIds.length} selected',
      onClose: () => setState(() {
        _selectMode = false;
        _selectedIds.clear();
      }),
      onSelectAll: () =>
          setState(() => _selectedIds.addAll(scope.map((e) => e.id))),
      actions: [
        SelectionAction(
          label: 'Copy',
          icon: Icons.copy_rounded,
          onTap:
              hasSel ? () => _copyOrMoveImages(selectedPaths, move: false) : null,
        ),
        SelectionAction(
          label: 'Move',
          icon: Icons.drive_file_move_outline,
          onTap:
              hasSel ? () => _copyOrMoveImages(selectedPaths, move: true) : null,
        ),
        SelectionAction(
          label: 'Share',
          icon: Icons.share_rounded,
          onTap: hasSel
              ? () => BatchShareService.showSheet(
                    context,
                    paths: selectedPaths,
                    zipPrefix: 'makaw_photos',
                  )
              : null,
        ),
        SelectionAction(
          label: 'Delete',
          icon: Icons.delete_outline_rounded,
          danger: true,
          filled: true,
          onTap: hasSel ? () => _deleteImages(selectedPaths) : null,
        ),
      ],
    );
  }

  Widget _buildBody() {
    if (_page == 'viewer' && _viewerImage != null) return _buildViewer();
    if (_page == 'favorites') return _buildFavoritesPage();
    final scope = _selectedFolder != null ? (_service.folders[_selectedFolder] ?? <ImageFileInfo>[]) : _service.allImages;
    if (_selectedFolder != null) {
      return Column(
        children: [
          if (_selectMode) _buildImageSelectBar(scope),
          Expanded(child: _buildFolderContents()),
        ],
      );
    }
    return Column(
      children: [
        if (_selectMode) _buildImageSelectBar(scope),
        // Tabs
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Row(
            children: [
              _tabBtn(MakawBrand.gallery, 'photos', _page == 'photos'),
              const SizedBox(width: 12),
              _tabBtn('Folders', 'folders', _page == 'folders'),
            ],
          ),
        ),
        if (_page == 'photos') _buildFilterChips(),
        Expanded(
          child: _page == 'photos'
              ? RefreshIndicator(
                  // If a scan is already running, dismiss the spinner
                  // immediately and let it finish in the background —
                  // chaining onto it made pull-to-refresh spin for the
                  // whole (potentially long) library scan.
                  onRefresh: () => _service.isScanning
                      ? Future.value()
                      : _service.scanAllImages(force: true),
                  color: const Color(0xFF818CF8),
                  child: _buildPhotosPage(),
                )
              : _buildFoldersPage(),
        ),
      ],
    );
  }

  Widget _tabBtn(String label, String page, bool active) {
    return GestureDetector(
      onTap: () => setState(() => _page = page),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
        decoration: BoxDecoration(
          color: active ? _kAccent : _kCard,
          borderRadius: BorderRadius.circular(20),
          border: active ? null : Border.all(color: _c.border),
        ),
        child: Text(label, style: TextStyle(color: active ? Colors.black : _c.textPrimary, fontSize: 14, fontWeight: FontWeight.w600)),
      ),
    );
  }

  Widget _buildFilterChips() {
    const filters = [
      ('all', 'All photos'),
      ('favorites', 'Favourites'),
      ('camera', 'Camera'),
      ('screenshots', 'Screenshots'),
      ('whatsapp', 'WhatsApp'),
      ('downloads', 'Downloads'),
    ];
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Row(
        children: [
          for (final (key, label) in filters) ...[
            ChoiceChip(
              label: Text(label),
              selected: _filter == key,
              onSelected: (_) => setState(() => _filter = key),
            ),
            const SizedBox(width: 8),
          ],
        ],
      ),
    );
  }

  bool _matchesFilter(ImageFileInfo img) {
    final path = img.filePath.toLowerCase();
    final folder = img.folder.toLowerCase();
    return switch (_filter) {
      'favorites' => _service.isFavorite(img.id),
      'camera' => path.contains('/dcim/camera') || folder == 'camera',
      'screenshots' => path.contains('screenshot'),
      'whatsapp' => path.contains('whatsapp'),
      'downloads' => folder == 'download' || path.contains('/download/'),
      _ => true,
    };
  }

  // ─── Photos Page ──────────────────────────────────────────────────────────
  Widget _buildPhotosPage() {
    if (_service.allImages.isEmpty) {
      return SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        child: SizedBox(
          height: 400,
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.photo_library, color: _kMuted, size: 48),
                const SizedBox(height: 12),
                Text(_service.isScanning ? 'Scanning...' : 'No photos found',
                    style: TextStyle(color: _kMuted)),
                if (!_service.isScanning) ...[
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: _requestPhotosAccessAndScan,
                    icon: const Icon(Icons.photo_library_outlined, size: 18),
                    label: const Text('Scan for photos'),
                  ),
                  const SizedBox(height: 6),
                  TextButton.icon(
                    onPressed: _pickAndEditPhoto,
                    icon: const Icon(Icons.add_photo_alternate_outlined, size: 18),
                    label: const Text('Open a photo in Editor'),
                  ),
                ],
              ],
            ),
          ),
        ),
      );
    }
    // Apply the source filter, then group chronologically. The service
    // list is newest-first, so insertion order gives correctly ordered
    // year/month groups (alphabetical month sorting put September
    // before October — the old grouping bug).
    final filtered = _service.allImages.where(_matchesFilter).toList();
    if (filtered.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.photo_library_outlined, color: _kMuted, size: 48),
              const SizedBox(height: 12),
              Text('No photos match this filter',
                  style: TextStyle(color: _kMuted)),
              const SizedBox(height: 8),
              TextButton(
                onPressed: () => setState(() => _filter = 'all'),
                child: const Text('Show all photos'),
              ),
            ],
          ),
        ),
      );
    }
    // Dart's default map preserves insertion order.
    final grouped = <String, Map<String, List<ImageFileInfo>>>{};
    for (final img in filtered) {
      final d = img.dateTime ?? DateTime.now();
      final year = DateFormat('yyyy').format(d);
      final month = DateFormat('MMMM yyyy').format(d);
      grouped
          .putIfAbsent(year, () => {})
          .putIfAbsent(month, () => [])
          .add(img);
    }
    // Lazy sliver grids: each month is a SliverGrid so only visible
    // thumbnails are built/decoded. The previous shrinkWrap GridView
    // inside a ListView eagerly built every thumbnail in a month —
    // thousands of simultaneous decodes on large libraries (freeze,
    // broken tiles, OOM on lower-RAM devices).
    final slivers = <Widget>[];
    for (final year in grouped.keys) {
      final months = grouped[year]!;
      final monthKeys = months.keys.toList();
      slivers.add(SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 8, 6),
          child: Text(year,
              style: TextStyle(
                  color: _c.textPrimary,
                  fontSize: 16,
                  fontWeight: FontWeight.bold)),
        ),
      ));
      for (final month in monthKeys) {
        final images = months[month]!;
        slivers.add(SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 8, 4),
            child: Text(month,
                style: TextStyle(
                    color: _c.accentIndigo,
                    fontSize: 13,
                    fontWeight: FontWeight.w500)),
          ),
        ));
        slivers.add(SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          sliver: SliverGrid.builder(
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 3, crossAxisSpacing: 3, mainAxisSpacing: 3,
            ),
            itemCount: images.length,
            itemBuilder: (_, i) => _imageThumb(images[i]),
          ),
        ));
      }
    }
    return CustomScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: slivers,
    );
  }

  Widget _imageThumb(ImageFileInfo img) {
    final selected = _selectedIds.contains(img.id);
    return GestureDetector(
      onLongPress: () => setState(() {
        _selectMode = true;
        _selectedIds.add(img.id);
      }),
      onTap: () {
        if (_selectMode) {
          setState(() {
            if (selected) {
              _selectedIds.remove(img.id);
              if (_selectedIds.isEmpty) _selectMode = false;
            } else {
              _selectedIds.add(img.id);
            }
          });
          return;
        }
        setState(() {
          _viewerImage = img;
          _page = 'viewer';
        });
      },
      child: Container(
        decoration: BoxDecoration(
          color: _kCard,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(
            color: selected ? _kAccent : Colors.transparent,
            width: selected ? 2.2 : 0,
          ),
        ),
        child: Stack(
          fit: StackFit.expand,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: Image(
                image: ResizeImage(FileImage(File(img.filePath)), width: 300, height: 300),
                fit: BoxFit.cover,
                gaplessPlayback: true,
                filterQuality: FilterQuality.low,
                errorBuilder: (_, __, ___) => Container(
                  color: _kCard,
                  alignment: Alignment.center,
                  padding: const EdgeInsets.all(6),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.broken_image, color: Color(0xFF666680), size: 22),
                      const SizedBox(height: 4),
                      Text(
                        img.fileName,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: Color(0xFF8A8AA3), fontSize: 9),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (_selectMode)
              Positioned(
                top: 4,
                right: 4,
                child: Icon(
                  selected ? Icons.check_circle_rounded : Icons.radio_button_unchecked,
                  color: selected ? _kAccent : Colors.white70,
                  size: 20,
                ),
              ),
          ],
        ),
      ),
    );
  }

  // ─── Folders Page ─────────────────────────────────────────────────────────
  Widget _buildFoldersPage() {
    if (_service.folders.isEmpty) {
      return Center(child: Text('No folders found', style: TextStyle(color: _kMuted)));
    }
    final folders = _service.folders.entries.toList()..sort((a, b) => b.value.length.compareTo(a.value.length));
    return ListView.builder(
      padding: const EdgeInsets.all(12),
      itemCount: folders.length,
      itemBuilder: (_, i) {
        final entry = folders[i];
        final thumb = entry.value.first;
        return GestureDetector(
          onTap: () => setState(() { _selectedFolder = entry.key; _page = 'folders'; }),
          child: Container(
            margin: const EdgeInsets.only(bottom: 10),
            decoration: BoxDecoration(
              color: _kCard,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: _c.border, width: 0.6),
            ),
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: const BorderRadius.horizontal(left: Radius.circular(12)),
                  child: Image(image: ResizeImage(FileImage(File(thumb.filePath)), width: 144, height: 144), width: 72, height: 72, fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) => Container(width: 72, height: 72, color: _kDark, child: Icon(Icons.folder, color: _c.accentIndigo))),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(entry.key, style: TextStyle(color: _c.textPrimary, fontSize: 15), overflow: TextOverflow.ellipsis),
                      const SizedBox(height: 2),
                      Text('${entry.value.length} ${entry.value.length == 1 ? 'photo' : 'photos'}',
                          style: TextStyle(color: _kMuted, fontSize: 12)),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(right: 12),
                  child: Icon(Icons.chevron_right, color: _kMuted),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildFolderContents() {
    if (_selectedFolder == null) return const SizedBox();
    final images = _service.folders[_selectedFolder] ?? [];
    return GridView.builder(
      padding: const EdgeInsets.all(6),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3, crossAxisSpacing: 3, mainAxisSpacing: 3,
      ),
      itemCount: images.length,
      itemBuilder: (_, i) => _imageThumb(images[i]),
    );
  }

  // ─── Image Viewer ─────────────────────────────────────────────────────────
  Widget _buildViewer() {
    final img = _viewerImage!;
    final isFav = _service.isFavorite(img.id);
    return Theme(
      data: MakawTheme.materialDarkTheme,
      child: Builder(
        builder: (darkCtx) => Scaffold(
          backgroundColor: Colors.black,
          appBar: AppBar(
            backgroundColor: Colors.black87,
            leading: IconButton(
              icon: const Icon(Icons.arrow_back, color: Colors.white),
              onPressed: () {
                if (_standaloneViewer) {
                  Navigator.of(context).maybePop();
                } else {
                  setState(() => _page = 'photos');
                }
              },
            ),
            title: Text(img.fileName, style: const TextStyle(color: Colors.white, fontSize: 14), overflow: TextOverflow.ellipsis),
            actions: [
              IconButton(
                icon: Icon(isFav ? Icons.star : Icons.star_border, color: isFav ? _kAccent : Colors.white),
                onPressed: () { _service.toggleFavorite(img.id); setState(() {}); },
              ),
            ],
          ),
          body: Center(
            child: InteractiveViewer(
              minScale: 1.0, maxScale: 5.0,
              child: Image.file(File(img.filePath),
                  key: ValueKey('${img.filePath}#$_viewerEpoch'),
                  // Cap decode size (huge camera/JPEG files otherwise decode
                  // at full resolution and can OOM/freeze low-RAM devices);
                  // 2x screen width keeps pinch-zoom acceptable.
                  cacheWidth: (() {
                    final dpr = MediaQuery.of(darkCtx).devicePixelRatio;
                    final w = MediaQuery.of(darkCtx).size.width * dpr * 2;
                    return w.clamp(800, 2560).round();
                  })(),
                  fit: BoxFit.contain,
                  errorBuilder: (_, __, ___) => const Icon(Icons.broken_image, color: Colors.white54, size: 64)),
            ),
          ),
          bottomNavigationBar: Container(
            color: Colors.black87,
            padding: EdgeInsets.only(bottom: MediaQuery.of(darkCtx).padding.bottom + 8, top: 8),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                _iconBtn(Icons.share, 'Share', () => _shareSheet(img)),
                _iconBtn(Icons.edit_outlined, 'Edit', () => _openEditor(img)),
                _iconBtn(Icons.copy_rounded, 'Copy', () => _copyOrMoveImages([img.filePath], move: false)),
                _iconBtn(Icons.drive_file_move_outline, 'Move', () => _copyOrMoveImages([img.filePath], move: true)),
                _iconBtn(Icons.delete_outline, 'Trash', () => _deleteImages([img.filePath])),
                _iconBtn(Icons.info_outline, 'Details', () => _showImageDetails(img)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _iconBtn(IconData icon, String label, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: Colors.white, size: 24),
          const SizedBox(height: 2),
          Text(label, style: const TextStyle(color: Colors.white70, fontSize: 10)),
        ],
      ),
    );
  }

  // ─── Share Sheet ──────────────────────────────────────────────────────────
  void _shareSheet(ImageFileInfo img) {
    showModalBottomSheet(
      context: context,
      backgroundColor: _kDark,
      isScrollControlled: true,
      builder: (_) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.5, maxChildSize: 0.85, minChildSize: 0.3,
        builder: (_, scrollCtrl) => CustomScrollView(
          controller: scrollCtrl,
          slivers: [
            SliverToBoxAdapter(
              child: Column(
                children: [
                  const SizedBox(height: 8),
                  Container(width: 40, height: 4, decoration: BoxDecoration(color: _kMuted, borderRadius: BorderRadius.circular(2))),
                  const SizedBox(height: 12),
                  // Thumbnail
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: Image(image: ResizeImage(FileImage(File(img.filePath)), width: 160, height: 160), width: 80, height: 80, fit: BoxFit.cover,
                        errorBuilder: (_, __, ___) => const Icon(Icons.broken_image, color: Color(0xFF666680))),
                  ),
                  const SizedBox(height: 8),
                  Text(img.fileName, style: const TextStyle(color: Colors.white, fontSize: 13), overflow: TextOverflow.ellipsis),
                  const SizedBox(height: 20),
                ],
              ),
            ),
            SliverList(
              delegate: SliverChildListDelegate([
                _shareTile(Icons.bluetooth, 'Bluetooth', img),
                _shareTile(Icons.message, 'Messages', img),
                _shareTile(Icons.email, 'Gmail', img),
                _shareTile(Icons.share, 'More', img, isMore: true),
              ]),
            ),
          ],
        ),
      ),
    );
  }

  Widget _shareTile(IconData icon, String label, ImageFileInfo img, {bool isMore = false}) {
    return ListTile(
      leading: Icon(icon, color: Colors.white70),
      title: Text(label, style: const TextStyle(color: Colors.white)),
      trailing: isMore ? const Icon(Icons.chevron_right, color: Color(0xFF666680)) : null,
      onTap: () {
        Navigator.pop(context);
        if (isMore) {
          Share.shareXFiles([XFile(img.filePath)]);
        } else {
          Share.shareXFiles([XFile(img.filePath)], subject: label);
        }
      },
    );
  }

  void _showImageDetails(ImageFileInfo img) {
    final sizeStr = img.fileSize >= 1048576
        ? '${(img.fileSize / 1048576).toStringAsFixed(1)} MB'
        : '${(img.fileSize / 1024).toStringAsFixed(1)} KB';
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _kCard,
        title: Text(img.fileName, style: TextStyle(color: _c.textPrimary, fontSize: 15, fontWeight: FontWeight.w700)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Folder: ${img.folder}', style: TextStyle(color: _c.textSecondary, fontSize: 13)),
            const SizedBox(height: 6),
            Text('Size: $sizeStr', style: TextStyle(color: _c.textSecondary, fontSize: 13)),
            const SizedBox(height: 6),
            SelectableText('Path: ${img.filePath}', style: TextStyle(color: _kMuted, fontSize: 12)),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
        ],
      ),
    );
  }

  // ─── Favourites Page ──────────────────────────────────────────────────────
  Widget _buildFavoritesPage() {
    final favs = _service.favorites;
    if (favs.isEmpty) {
      return Center(child: Text('No favourites yet', style: TextStyle(color: _kMuted)));
    }
    return GridView.builder(
      padding: const EdgeInsets.all(6),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3, crossAxisSpacing: 3, mainAxisSpacing: 3,
      ),
      itemCount: favs.length,
      itemBuilder: (_, i) => _imageThumb(favs[i]),
    );
  }
}
