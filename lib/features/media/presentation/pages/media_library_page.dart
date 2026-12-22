import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import '../../../../core/brand/makaw_brand.dart';
import '../../../../core/platform/platform_paths.dart';
import '../../../../core/platform/android_media_access.dart';
import '../../../../core/services/batch_share_service.dart';
import '../../../../core/theme/makaw_theme.dart';
import '../../../../core/ui/selection_action_bar.dart';
import '../../../../core/ui/selection_undo_snack.dart';
import '../../../../core/widgets/responsive.dart';
import '../../../../core/widgets/adaptive_container.dart';
import '../../../documents/data/services/archive_service.dart';
import '../../../documents/data/services/file_action_service.dart';
import '../../../documents/data/services/makaw_trash_service.dart';
import '../../../documents/presentation/pages/trash_page.dart';
import '../../../music/data/services/music_player_service.dart';
import '../../../terminal/data/workstation_companion_service.dart';
import '../../data/services/video_player_service.dart';
import '../../application/lan_peer_discovery.dart';
import '../../data/services/image_viewer_service.dart';
import '../../data/services/media_thumbnail_service.dart';

enum MediaCategory { all, music, video, photos, needsAttention }

/// Unified Media Library Screen.
///
/// Implements PRD Section 4 & Milestone M3:
/// "Media Hub > Music + Video + Gallery + Sniffer + Lyrics + Subtitles -> One Library
/// One Library (Music | Video | Photos), one player system."
class MediaLibraryPage extends StatefulWidget {
  final MusicPlayerService musicService;
  final VideoPlayerService videoService;
  final ImageViewerService imageService;
  final void Function(SongInfo song, List<SongInfo> queue) onPlaySong;
  final void Function(VideoFileInfo video) onPlayVideo;
  final void Function(ImageFileInfo image) onOpenImage;
  final VoidCallback onHome;
  final VoidCallback? onOpenMusicPlayer;
  final VoidCallback? onOpenVideoPlayer;
  final MediaCategory initialCategory;

  /// Injectable trash service (host tests point it at a temp root).
  final MakawTrashService? trashService;

  const MediaLibraryPage({
    super.key,
    required this.musicService,
    required this.videoService,
    required this.imageService,
    required this.onPlaySong,
    required this.onPlayVideo,
    required this.onOpenImage,
    required this.onHome,
    this.onOpenMusicPlayer,
    this.onOpenVideoPlayer,
    this.initialCategory = MediaCategory.all,
    this.trashService,
  });

  @visibleForTesting
  static void resetMiniPlayerDismissalForTest() {
    _MediaLibraryPageState._sessionDismissedMiniKey = null;
  }

  @override
  State<MediaLibraryPage> createState() => _MediaLibraryPageState();
}

class _MediaLibraryPageState extends State<MediaLibraryPage> {
  static String? _sessionDismissedMiniKey;

  late MediaCategory _selectedCategory = widget.initialCategory;
  String _searchQuery = '';
  final TextEditingController _searchController = TextEditingController();
  bool _selectMode = false;
  final Set<String> _selectedPaths = {};
  Timer? _deferredScanTimer;

  MakawTrashService get _trash => widget.trashService ?? MakawTrashService.instance;

  void _toggleSelectPath(String path) {
    setState(() {
      if (_selectedPaths.contains(path)) {
        _selectedPaths.remove(path);
        if (_selectedPaths.isEmpty) _selectMode = false;
      } else {
        _selectMode = true;
        _selectedPaths.add(path);
      }
    });
  }

  void _exitSelectMode() => setState(() {
    _selectMode = false;
    _selectedPaths.clear();
  });

  void _enterSelectMode() => setState(() {
    _selectMode = true;
    _selectedPaths.clear();
  });

  /// Paths currently shown by the active category + search filter. Batch
  /// actions, Select all and the count are scoped to this visible set so a
  /// hidden selection can never be deleted by accident.
  List<String> _selectionScope() {
    switch (_selectedCategory) {
      case MediaCategory.all:
        return [
          ..._filteredVideos.take(8).map((v) => v.filePath),
          ..._filteredSongs.take(6).map((s) => s.filePath),
          ..._filteredImages.take(10).map((i) => i.filePath),
        ];
      case MediaCategory.music:
      case MediaCategory.needsAttention:
        return _filteredSongs.map((s) => s.filePath).toList();
      case MediaCategory.video:
        return _filteredVideos.map((v) => v.filePath).toList();
      case MediaCategory.photos:
        return _filteredImages.map((i) => i.filePath).toList();
    }
  }

  List<String> _visibleSelectedPaths() {
    final scope = _selectionScope().toSet();
    return _selectedPaths.where(scope.contains).toList();
  }

  void _pruneSelectionToScope() {
    final scope = _selectionScope().toSet();
    _selectedPaths.removeWhere((path) => !scope.contains(path));
    if (_selectMode && _selectedPaths.isEmpty) {
      _selectMode = false;
    }
  }

  void _setCategory(MediaCategory category) {
    setState(() {
      _selectedCategory = category;
      _pruneSelectionToScope();
    });
  }

  void _setSearchQuery(String value) {
    setState(() {
      _searchQuery = value.trim();
      _pruneSelectionToScope();
    });
  }

  Future<TrashUndoOutcome> _restoreTrashedMedia(List<String> trashIds) async {
    final restored = await _trash.restoreFromTrash(trashIds);
    await Future.wait([
      widget.musicService.scanAllSongs(force: true),
      widget.videoService.scanAllVideos(force: true),
      widget.imageService.scanAllImages(force: true),
    ]);
    return TrashUndoOutcome(
      restored.summaryMessage,
      failed: restored.hasFailures,
    );
  }

  static const _accent = Color(0xFFF87171); // Media Red / Coral
  Color get _surface => MakawColors.of(context).surface;
  Color get _surfaceHigh => MakawColors.of(context).surfaceHigh;

  @override
  void initState() {
    super.initState();
    widget.musicService.addListener(_onServiceChanged);
    widget.videoService.addListener(_onServiceChanged);
    _deferredScanTimer = Timer(const Duration(milliseconds: 260), () {
      if (!mounted) return;
      widget.musicService.scanAllSongs(force: false);
      widget.videoService.scanAllVideos(force: false);
      // Photos scan silently when access was already granted (no dialog on
      // open); first-run grants still happen via the explicit Refresh path.
      unawaited(() async {
        try {
          final available = Platform.isAndroid
              ? await AndroidMediaAccess.grantedOnly({MediaAccessKind.photos})
              : const {MediaAccessKind.photos};
          if (available.contains(MediaAccessKind.photos)) {
            await widget.imageService.scanAllImages(force: false);
          }
        } catch (_) {}
      }());
    });
  }

  @override
  void dispose() {
    _deferredScanTimer?.cancel();
    widget.musicService.removeListener(_onServiceChanged);
    widget.videoService.removeListener(_onServiceChanged);
    _searchController.dispose();
    super.dispose();
  }

  bool _refreshRequested = false;

  Future<void> _requestLibraryRefresh() async {
    if (_refreshRequested) return;
    _refreshRequested = true;
    final requested = switch (_selectedCategory) {
      MediaCategory.music => {MediaAccessKind.music},
      MediaCategory.video => {MediaAccessKind.video},
      MediaCategory.photos => {MediaAccessKind.photos},
      _ => MediaAccessKind.values.toSet(),
    };
    try {
      final available = Platform.isAndroid
          ? await AndroidMediaAccess.request(requested)
          : requested;
      if (!mounted) return;
      if (available.length != requested.length) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Some local media is unavailable. Manage media access in Android app settings.'),
        ));
      }
      await Future.wait<void>([
        if (available.contains(MediaAccessKind.music)) widget.musicService.scanAllSongs(force: true),
        if (available.contains(MediaAccessKind.video)) widget.videoService.scanAllVideos(force: true),
        if (available.contains(MediaAccessKind.photos)) widget.imageService.scanAllImages(force: true),
      ]);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('The library could not refresh. Try again.'),
        ));
      }
    } finally {
      _refreshRequested = false;
    }
  }

  String? get _activeMiniPlayerKey {
    final song = widget.musicService.currentSong;
    if (song != null) return 'song:${song.filePath}';
    final activeVideo = widget.videoService.activeVideoPath;
    if (activeVideo != null && activeVideo.isNotEmpty) return 'video:$activeVideo';
    return null;
  }

  void _onServiceChanged() {
    if (_sessionDismissedMiniKey != null) {
      final activeKey = _activeMiniPlayerKey;
      final isActivelyPlaying =
          (activeKey != null && activeKey.startsWith('song:') && widget.musicService.isPlaying) ||
              (activeKey != null && activeKey.startsWith('video:') && widget.videoService.isVideoPlaying);
      if (activeKey == null || activeKey != _sessionDismissedMiniKey || isActivelyPlaying) {
        _sessionDismissedMiniKey = null;
      }
    }
    if (mounted) setState(() {});
  }

  void _dismissMiniPlayer(String activeKey) {
    setState(() => _sessionDismissedMiniKey = activeKey);
    if (activeKey.startsWith('song:')) {
      if (widget.musicService.isPlaying) {
        widget.musicService.togglePlayPause();
      }
    } else if (activeKey.startsWith('video:')) {
      widget.videoService.stopActiveVideo();
    }
  }

  List<SongInfo> get _filteredSongs {
    final all = widget.musicService.allSongs;
    return all.where((s) {
      if (_selectedCategory == MediaCategory.needsAttention) {
        final missingArtist = s.artist.isEmpty || s.artist.toLowerCase() == 'unknown';
        final missingTitle = s.title.isEmpty || s.title.toLowerCase() == 'unknown';
        return missingArtist || missingTitle;
      }
      if (_searchQuery.isEmpty) return true;
      final q = _searchQuery.toLowerCase();
      return s.title.toLowerCase().contains(q) || s.artist.toLowerCase().contains(q);
    }).toList();
  }

  List<VideoFileInfo> get _filteredVideos {
    if (_selectedCategory == MediaCategory.needsAttention) return const [];
    final all = widget.videoService.publicVideos;
    if (_searchQuery.isEmpty) return all;
    final q = _searchQuery.toLowerCase();
    return all.where((v) => v.fileName.toLowerCase().contains(q)).toList();
  }

  List<ImageFileInfo> get _filteredImages {
    if (_selectedCategory == MediaCategory.needsAttention) return const [];
    final all = widget.imageService.allImages;
    if (_searchQuery.isEmpty) return all;
    final q = _searchQuery.toLowerCase();
    return all.where((img) => img.fileName.toLowerCase().contains(q)).toList();
  }

  @override
  Widget build(BuildContext context) {
    final c = MakawColors.of(context);
    final isDesktop = Responsive.isDesktop(context);

    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(
        backgroundColor: c.isDark ? const Color(0xFF0B1120) : c.surface,
        foregroundColor: c.textPrimary,
        elevation: 0,
        leading: IconButton(
          icon: Icon(Icons.arrow_back_rounded, color: c.textPrimary),
          onPressed: widget.onHome,
          tooltip: 'Back',
        ),
        title: Row(
          children: [
            Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                color: _accent.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Icon(Icons.video_collection_outlined, color: _accent, size: 18),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    MakawBrand.media,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontFamily: 'Outfit', fontWeight: FontWeight.bold, fontSize: 18),
                  ),
                  Text(
                    'Media Library',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: c.textMuted, fontSize: 10.5, fontWeight: FontWeight.w500),
                  ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: Icon(
              _selectMode ? Icons.close_rounded : Icons.checklist_rounded,
              color: c.textSecondary,
            ),
            tooltip: _selectMode ? 'Close selection' : 'Select items',
            onPressed: _selectMode ? _exitSelectMode : _enterSelectMode,
          ),
          PopupMenuButton<String>(
            icon: Icon(Icons.more_vert_rounded, color: c.textSecondary),
            tooltip: 'Library options',
            onSelected: (value) {
              if (value == 'lan_sync') {
                _openLanShareSheet();
              } else if (value == 'refresh') {
                unawaited(_requestLibraryRefresh());
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem<String>(
                value: 'lan_sync',
                child: Row(
                  children: [
                    Icon(Icons.devices_rounded, size: 18),
                    SizedBox(width: 10),
                    Text('LAN Share & Sync'),
                  ],
                ),
              ),
              PopupMenuItem<String>(
                value: 'refresh',
                child: Row(
                  children: [
                    Icon(Icons.sync_rounded, size: 18),
                    SizedBox(width: 10),
                    Text('Refresh Library'),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: SafeArea(
        child: PopScope(
          canPop: !_selectMode,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop && _selectMode) _exitSelectMode();
          },
          child: AdaptiveContainer(
            child: Column(
              children: [
                if (_selectMode) _buildSelectionActionBar() else _buildTopControls(),
                Expanded(child: _buildContent(isDesktop)),
                if (_activeMiniPlayerKey case final activeMiniKey?
                    when activeMiniKey != _sessionDismissedMiniKey)
                  _buildMiniPlayer(activeMiniKey)
                else
                  const SizedBox(height: 16),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSelectionActionBar() {
    final scope = _selectionScope();
    final selectedPaths = _visibleSelectedPaths();
    final hasSel = selectedPaths.isNotEmpty;
    final allSelected = scope.isNotEmpty && selectedPaths.length == scope.length;
    final selectedSongs = _filteredSongs
        .where((s) => selectedPaths.contains(s.filePath))
        .toList();
    final selectedVideos = _filteredVideos
        .where((v) => selectedPaths.contains(v.filePath))
        .toList();
    final canPlay = selectedSongs.isNotEmpty || selectedVideos.isNotEmpty;
    final inView = scope.length;

    return SelectionActionBar(
      title: '${selectedPaths.length} selected',
      subtitle: selectedPaths.length < inView ? 'of $inView shown' : null,
      onClose: _exitSelectMode,
      selectAllLabel: allSelected ? 'Deselect all' : 'Select all',
      onSelectAll: scope.isEmpty
          ? null
          : () => setState(() {
                if (allSelected) {
                  _selectedPaths.removeAll(scope);
                } else {
                  _selectedPaths.addAll(scope);
                }
              }),
      actions: [
        SelectionAction(
          label: 'Play',
          icon: Icons.play_arrow_rounded,
          tooltip: 'Play selected',
          onTap: canPlay
              ? () {
                  if (selectedSongs.isNotEmpty) {
                    widget.onPlaySong(selectedSongs.first, selectedSongs);
                  } else {
                    widget.onPlayVideo(selectedVideos.first);
                  }
                  _exitSelectMode();
                }
              : null,
        ),
        SelectionAction(
          label: 'ZIP',
          icon: Icons.folder_zip_outlined,
          tooltip: 'Archive selected as ZIP',
          onTap: hasSel ? _zipSelectedMedia : null,
        ),
        SelectionAction(
          label: 'Share',
          icon: Icons.share_rounded,
          tooltip: 'Share selected',
          onTap: hasSel
              ? () => BatchShareService.showSheet(
                    context,
                    paths: selectedPaths,
                    zipPrefix: 'makaw_media',
                  )
              : null,
        ),
        SelectionAction(
          label: 'Delete',
          icon: Icons.delete_outline_rounded,
          tooltip: 'Delete selected',
          danger: true,
          filled: true,
          onTap: hasSel ? _confirmDeleteSelected : null,
        ),
      ],
    );
  }

  Future<void> _zipSelectedMedia() async {
    final paths = _visibleSelectedPaths();
    if (paths.isEmpty) return;
    final outDir = PlatformPaths.defaultDownloadsHint();
    final outZip = p.join(outDir, 'makaw_media_${DateTime.now().millisecondsSinceEpoch}.zip');
    final res = await ArchiveService.createZip(sourcePaths: paths, outputZipPath: outZip);
    if (!mounted) return;
    _exitSelectMode();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(res.success ? 'ZIP saved: ${p.basename(outZip)}' : res.message),
      ),
    );
  }

  Future<void> _confirmDeleteSelected() async {
    final paths = _visibleSelectedPaths();
    if (paths.isEmpty) return;
    final c = MakawColors.of(context);
    final count = paths.length;
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: c.popupBg,
        title: Text('Remove $count file${count == 1 ? '' : 's'}?', style: TextStyle(color: c.textPrimary)),
        content: Text(
          'Move to Trash to keep files recoverable, or permanently remove them from storage.',
          style: TextStyle(color: c.textMuted),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'permanent'),
            child: const Text('Delete permanently', style: TextStyle(color: Colors.redAccent)),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: _accent),
            onPressed: () => Navigator.pop(ctx, 'trash'),
            child: const Text('Move to Trash'),
          ),
        ],
      ),
    );
    if (choice == null || !mounted) return;
    final res = await FileActionService.deleteItems(
      paths,
      permanent: choice == 'permanent',
      originWorkspace: 'media',
      trashService: _trash,
    );
    final removedMusicPaths = res.results
        .where((r) => r.success)
        .map((r) => r.sourcePath)
        .toList();
    if (removedMusicPaths.isNotEmpty) {
      widget.musicService.removeSongsByPaths(removedMusicPaths);
    }
    if (!mounted) return;
    _exitSelectMode();
    await Future.wait([
      widget.musicService.scanAllSongs(force: true),
      widget.videoService.scanAllVideos(force: true),
      widget.imageService.scanAllImages(force: true),
    ]);
    if (!mounted) return;
    if (choice == 'trash') {
      final trashIds = res.results
          .where((r) => r.success && r.trashId != null)
          .map((r) => r.trashId!)
          .toList();
      showTrashUndoSnackBar(
        context,
        message: res.summaryMessage,
        trashIds: trashIds,
        onUndo: _restoreTrashedMedia,
        onOpenTrash: () {
          if (!mounted) return;
          Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => const TrashPage()),
          );
        },
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(res.summaryMessage),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Widget _buildMiniPlayer(String activeKey) {
    final c = MakawColors.of(context);
    final song = widget.musicService.currentSong;
    Widget? content;

    if (song != null) {
      final progress = widget.musicService.duration.inMilliseconds > 0
          ? (widget.musicService.position.inMilliseconds / widget.musicService.duration.inMilliseconds).clamp(0.0, 1.0)
          : 0.0;
      content = Container(
        color: c.surface,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            LinearProgressIndicator(
              value: progress,
              backgroundColor: c.surfaceHigh,
              valueColor: AlwaysStoppedAnimation<Color>(c.accentTeal),
              minHeight: 2,
            ),
            InkWell(
              onTap: () {
                if (widget.onOpenMusicPlayer != null) {
                  widget.onOpenMusicPlayer!();
                } else {
                  widget.onPlaySong(song, widget.musicService.queue.isNotEmpty ? widget.musicService.queue : [song]);
                }
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                child: Row(
                  children: [
                    MediaArtworkWidget(
                      filePath: song.filePath,
                      isVideo: false,
                      width: 40,
                      height: 40,
                      borderRadius: BorderRadius.circular(8),
                      fallbackColor: c.surfaceHigh,
                      iconColor: c.accentTeal,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            song.displayTitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: c.textPrimary,
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            song.displayArtist,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: c.textMuted,
                              fontSize: 11.5,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      icon: Icon(Icons.skip_previous_rounded, color: c.textSecondary, size: 22),
                      constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                      padding: EdgeInsets.zero,
                      onPressed: () => widget.musicService.previousSong(),
                    ),
                    IconButton(
                      icon: Icon(
                        widget.musicService.isPlaying ? Icons.pause_circle_filled_rounded : Icons.play_circle_filled_rounded,
                        color: c.accentTeal,
                        size: 36,
                      ),
                      constraints: const BoxConstraints(minWidth: 38, minHeight: 38),
                      padding: EdgeInsets.zero,
                      onPressed: () => widget.musicService.togglePlayPause(),
                    ),
                    IconButton(
                      icon: Icon(Icons.skip_next_rounded, color: c.textSecondary, size: 22),
                      constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                      padding: EdgeInsets.zero,
                      onPressed: () => widget.musicService.nextSong(),
                    ),
                    IconButton(
                      icon: Icon(Icons.close_rounded, color: c.textMuted, size: 20),
                      tooltip: 'Dismiss mini-player',
                      constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                      padding: EdgeInsets.zero,
                      onPressed: () => _dismissMiniPlayer(activeKey),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      );
    } else {
      final activeVideo = widget.videoService.activeVideoPath;
      if (activeVideo != null && activeVideo.isNotEmpty) {
        final title = widget.videoService.activeVideoTitle ?? activeVideo.split('\\').last.split('/').last;
        final progress = widget.videoService.resumeProgress(activeVideo);
        final isPlaying = widget.videoService.isVideoPlaying;

        content = Container(
          color: c.surface,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              LinearProgressIndicator(
                value: progress,
                backgroundColor: c.surfaceHigh,
                valueColor: AlwaysStoppedAnimation<Color>(c.accentIndigo),
                minHeight: 2,
              ),
              InkWell(
                onTap: () {
                  final video = widget.videoService.allVideos.firstWhere(
                    (v) => v.filePath == activeVideo,
                    orElse: () => VideoFileInfo(
                      id: 0,
                      filePath: activeVideo,
                      fileName: title,
                      folder: '',
                      fileSize: 0,
                    ),
                  );
                  widget.onPlayVideo(video);
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  child: Row(
                    children: [
                      MediaArtworkWidget(
                        filePath: activeVideo,
                        isVideo: true,
                        width: 40,
                        height: 40,
                        borderRadius: BorderRadius.circular(8),
                        fallbackColor: c.surfaceHigh,
                        iconColor: c.accentIndigo,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: c.textPrimary,
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              isPlaying ? 'Playing video' : 'Paused',
                              style: TextStyle(
                                color: c.textMuted,
                                fontSize: 11.5,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        icon: Icon(
                          isPlaying ? Icons.pause_circle_filled_rounded : Icons.play_circle_filled_rounded,
                          color: c.accentIndigo,
                          size: 36,
                        ),
                        constraints: const BoxConstraints(minWidth: 38, minHeight: 38),
                        padding: EdgeInsets.zero,
                        onPressed: () => widget.videoService.toggleActiveVideoPlayPause(),
                      ),
                      IconButton(
                        icon: Icon(Icons.close_rounded, color: c.textMuted, size: 20),
                        tooltip: 'Dismiss mini-player',
                        constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                        padding: EdgeInsets.zero,
                        onPressed: () => _dismissMiniPlayer(activeKey),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      }
    }

    if (content == null) return const SizedBox.shrink();
    return Dismissible(
      key: ValueKey('media_mini_$activeKey'),
      direction: DismissDirection.horizontal,
      onDismissed: (_) => _dismissMiniPlayer(activeKey),
      background: Container(
        color: c.surfaceHigh,
        alignment: Alignment.centerLeft,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: Icon(Icons.close_rounded, color: c.textMuted),
      ),
      secondaryBackground: Container(
        color: c.surfaceHigh,
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: Icon(Icons.close_rounded, color: c.textMuted),
      ),
      child: content,
    );
  }

  Widget _buildTopControls() {
    final c = MakawColors.of(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      color: c.isDark ? const Color(0xFF0B1120) : c.surface,
      child: Column(
        children: [
          // Search input
          Container(
            height: 42,
            decoration: BoxDecoration(
              color: c.isDark ? _surface : c.surfaceAlt,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: c.border),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: [
                Icon(Icons.search_rounded, color: c.textMuted, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _searchController,
                    style: TextStyle(color: c.textPrimary, fontSize: 14),
                    decoration: InputDecoration(
                      hintText: 'Search Echo, Cinema, or Iris...',
                      hintStyle: TextStyle(color: c.textSubtle, fontSize: 14),
                      border: InputBorder.none,
                      isDense: true,
                    ),
                    onChanged: _setSearchQuery,
                  ),
                ),
                if (_searchQuery.isNotEmpty)
                  GestureDetector(
                    onTap: () {
                      _searchController.clear();
                      _setSearchQuery('');
                    },
                    child: Icon(Icons.close_rounded, color: c.textMuted, size: 18),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          // Category pills
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                _buildCategoryPill('All Media', MediaCategory.all, Icons.dashboard_outlined),
                const SizedBox(width: 8),
                _buildCategoryPill(MakawBrand.music, MediaCategory.music, Icons.music_note_rounded,
                    semanticLabel: MakawBrand.musicLabel),
                const SizedBox(width: 8),
                _buildCategoryPill(MakawBrand.video, MediaCategory.video, Icons.play_circle_outline_rounded,
                    semanticLabel: MakawBrand.videoLabel),
                const SizedBox(width: 8),
                _buildCategoryPill(MakawBrand.gallery, MediaCategory.photos, Icons.photo_library_outlined,
                    semanticLabel: MakawBrand.photosLabel),
                const SizedBox(width: 8),
                _buildCategoryPill('Needs Attention', MediaCategory.needsAttention, Icons.flag_outlined),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCategoryPill(
    String label,
    MediaCategory category,
    IconData icon, {
    String? semanticLabel,
  }) {
    final c = MakawColors.of(context);
    final isSelected = _selectedCategory == category;
    final accessibleLabel = semanticLabel ?? label;
    return Semantics(
      button: true,
      selected: isSelected,
      label: accessibleLabel,
      child: Tooltip(
        message: accessibleLabel,
        waitDuration: const Duration(milliseconds: 500),
        child: InkWell(
      onTap: () => _setCategory(category),
      borderRadius: BorderRadius.circular(20),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: isSelected ? _accent : _surface,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: isSelected ? _accent : c.border,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15, color: isSelected ? Colors.white : c.textSecondary),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                color: isSelected ? Colors.white : c.textSecondary,
                fontSize: 12,
                fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
        ),
      ),
    );
  }

  Widget _buildContent(bool isDesktop) {
    Widget content;
    switch (_selectedCategory) {
      case MediaCategory.all:
        content = _buildAllUnified(isDesktop);
        break;
      case MediaCategory.music:
        content = _buildMusicList();
        break;
      case MediaCategory.video:
        content = _buildVideoGrid(isDesktop);
        break;
      case MediaCategory.photos:
        content = _buildPhotoGrid(isDesktop);
        break;
      case MediaCategory.needsAttention:
        content = _buildNeedsAttentionList();
        break;
    }
    return RefreshIndicator(
      color: _accent,
      backgroundColor: _surface,
      onRefresh: () async {
        await Future.wait([
          widget.musicService.scanAllSongs(force: true),
          widget.videoService.scanAllVideos(force: true),
          widget.imageService.scanAllImages(),
        ]);
      },
      child: content,
    );
  }

  Widget _buildAllUnified(bool isDesktop) {
    final songs = _filteredSongs;
    final videos = _filteredVideos;
    final images = _filteredImages;

    if (songs.isEmpty && videos.isEmpty && images.isEmpty) {
      return _buildEmptyState('No media found', 'Scan your device or download media to get started.');
    }

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (videos.isNotEmpty) ...[
          _buildSectionHeader(
            '${MakawBrand.video} (${videos.length})',
            widget.onOpenVideoPlayer ?? () => _setCategory(MediaCategory.video),
            actionLabel: MakawBrand.videoLabel,
            actionIcon: Icons.smart_display_rounded,
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 150,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: videos.length.clamp(0, 8),
              separatorBuilder: (_, __) => const SizedBox(width: 12),
              itemBuilder: (ctx, i) => _buildVideoCard(videos[i], 160),
            ),
          ),
          const SizedBox(height: 24),
        ],
        if (songs.isNotEmpty) ...[
          _buildSectionHeader(
            '${MakawBrand.music} (${songs.length})',
            widget.onOpenMusicPlayer ?? () => _setCategory(MediaCategory.music),
            actionLabel: MakawBrand.musicLabel,
            actionIcon: Icons.library_music_rounded,
          ),
          const SizedBox(height: 8),
          ...songs.take(6).map((s) => _buildSongTile(s, songs)),
          const SizedBox(height: 24),
        ],
        if (images.isNotEmpty) ...[
          _buildSectionHeader('${MakawBrand.gallery} (${images.length})', () => _setCategory(MediaCategory.photos)),
          const SizedBox(height: 8),
          SizedBox(
            height: 110,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: images.length.clamp(0, 10),
              separatorBuilder: (_, __) => const SizedBox(width: 10),
              itemBuilder: (ctx, i) => _buildPhotoCard(images[i]),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildSectionHeader(
    String title,
    VoidCallback onSeeAll, {
    String actionLabel = 'See all',
    IconData? actionIcon,
  }) {
    final c = MakawColors.of(context);
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          title,
          style: TextStyle(
            color: c.textPrimary,
            fontSize: 16,
            fontWeight: FontWeight.bold,
            fontFamily: 'Outfit',
          ),
        ),
        TextButton.icon(
          onPressed: onSeeAll,
          icon: Icon(
            actionIcon ?? (actionLabel == 'See all' ? Icons.chevron_right_rounded : Icons.open_in_new_rounded),
            size: 16,
            color: _accent,
          ),
          label: Text(actionLabel, style: const TextStyle(color: _accent, fontSize: 13, fontWeight: FontWeight.w600)),
        ),
      ],
    );
  }

  Widget _buildMusicList() {
    final c = MakawColors.of(context);
    final songs = _filteredSongs;
    return ListView(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      children: [
        if (widget.onOpenMusicPlayer != null)
          InkWell(
            onTap: widget.onOpenMusicPlayer,
            borderRadius: BorderRadius.circular(12),
            child: Container(
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: c.isDark
                      ? const [Color(0xFF1E1B4B), Color(0xFF312E81)]
                      : const [Color(0xFFEEF2FF), Color(0xFFE0E7FF)],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: c.accentIndigo.withValues(alpha: 0.4)),
                boxShadow: [
                  BoxShadow(color: Colors.black.withValues(alpha: c.isDark ? 0.3 : 0.06), blurRadius: 6, offset: const Offset(0, 2)),
                ],
              ),
              child: Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: c.accentIndigo.withValues(alpha: 0.18),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(Icons.library_music_rounded, color: c.accentIndigo, size: 22),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Open Echo (Music) Tool',
                          style: TextStyle(color: c.textPrimary, fontSize: 14, fontWeight: FontWeight.bold),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Playlists \u2022 Albums \u2022 Folders \u2022 Artists \u2022 Queue',
                          style: TextStyle(color: c.isDark ? const Color(0xFFA5B4FC) : MakawTheme.brandIndigo, fontSize: 11),
                        ),
                      ],
                    ),
                  ),
                  Icon(Icons.arrow_forward_ios_rounded, color: c.accentIndigo, size: 16),
                ],
              ),
            ),
          ),
        if (songs.isEmpty)
          _buildEmptyState('No songs found', 'Add music to your device library to listen.')
        else
          ...songs.map((s) => _buildSongTile(s, songs)),
      ],
    );
  }

  Widget _buildSongTile(SongInfo song, List<SongInfo> queue) {
    final c = MakawColors.of(context);
    final isCurrent = widget.musicService.currentSong?.id == song.id;
    final isPlaying = isCurrent && widget.musicService.isPlaying;
    final isNew = widget.musicService.isNewSong(song);
    widget.musicService.markSongSighted(song.filePath);
    final selected = _selectedPaths.contains(song.filePath);

    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      decoration: BoxDecoration(
        color: selected
            ? c.accent.withValues(alpha: 0.16)
            : (isCurrent ? _accent.withValues(alpha: 0.12) : _surface),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: selected
              ? c.accent
              : (isCurrent ? _accent.withValues(alpha: 0.6) : c.border),
          width: (selected || isCurrent) ? 1.5 : 1,
        ),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
        onLongPress: () => _toggleSelectPath(song.filePath),
        leading: Stack(
          alignment: Alignment.center,
          children: [
            MediaArtworkWidget(
              filePath: song.filePath,
              isVideo: false,
              width: 44,
              height: 44,
              borderRadius: BorderRadius.circular(8),
            ),
            if (isCurrent)
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: Colors.black45,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(
                  isPlaying ? Icons.equalizer_rounded : Icons.play_arrow_rounded,
                  color: _accent,
                  size: 24,
                ),
              ),
          ],
        ),
        title: Row(
          children: [
            Expanded(
              child: Text(
                song.title.isNotEmpty ? song.title : 'Unknown Title',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: isCurrent ? _accent : c.textPrimary,
                  fontWeight: isCurrent ? FontWeight.bold : FontWeight.w600,
                  fontSize: 14,
                ),
              ),
            ),
            if (song.formatBadge.isNotEmpty) ...[
              const SizedBox(width: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                decoration: BoxDecoration(
                  color: song.isLossless
                      ? const Color(0xFF06B6D4).withValues(alpha: 0.18)
                      : (widget.musicService.hasMultipleFormats(song)
                          ? const Color(0xFFF59E0B).withValues(alpha: 0.22)
                          : const Color(0xFF6366F1).withValues(alpha: 0.14)),
                  borderRadius: BorderRadius.circular(4),
                  border: Border.all(
                    color: song.isLossless
                        ? const Color(0xFF06B6D4)
                        : (widget.musicService.hasMultipleFormats(song)
                            ? const Color(0xFFF59E0B)
                            : const Color(0xFF6366F1).withValues(alpha: 0.6)),
                    width: 0.8,
                  ),
                ),
                child: Text(
                  song.formatBadge,
                  style: TextStyle(
                    color: song.isLossless
                        ? (c.isDark ? const Color(0xFF06B6D4) : const Color(0xFF0E7490))
                        : (widget.musicService.hasMultipleFormats(song)
                            ? (c.isDark ? const Color(0xFFF59E0B) : const Color(0xFFB45309))
                            : c.accentIndigo),
                    fontSize: 9.5,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 0.5,
                  ),
                ),
              ),
            ],
            if (isNew) ...[
              const SizedBox(width: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                decoration: BoxDecoration(
                  color: const Color(0xFF10B981).withValues(alpha: 0.2),
                  borderRadius: BorderRadius.circular(4),
                  border: Border.all(color: const Color(0xFF10B981), width: 0.8),
                ),
                child: const Text('NEW', style: TextStyle(color: Color(0xFF10B981), fontSize: 9, fontWeight: FontWeight.bold, letterSpacing: 0.5)),
              ),
            ],
          ],
        ),
        subtitle: Text(
          song.artist.isNotEmpty ? song.artist : 'Unknown Artist',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: isCurrent ? _accent.withValues(alpha: 0.85) : c.textMuted, fontSize: 12),
        ),
        trailing: _selectMode
            ? Icon(
                selected ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
                color: selected ? c.accent : c.textMuted,
              )
            : IconButton(
                icon: Icon(
                  isPlaying ? Icons.pause_circle_filled_rounded : (isCurrent ? Icons.play_circle_fill_rounded : Icons.play_arrow_rounded),
                  color: _accent,
                  size: 26,
                ),
                onPressed: () => widget.onPlaySong(song, queue),
                tooltip: isPlaying ? 'Pause' : 'Play',
              ),
        onTap: () => _selectMode ? _toggleSelectPath(song.filePath) : widget.onPlaySong(song, queue),
        ),
      ),
    );
  }

  Widget _buildVideoGrid(bool isDesktop) {
    final c = MakawColors.of(context);
    final videos = _filteredVideos;
    final cols = isDesktop ? 4 : 2;

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (widget.onOpenVideoPlayer != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: InkWell(
              onTap: widget.onOpenVideoPlayer,
              borderRadius: BorderRadius.circular(12),
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: c.surface,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: c.accent.withValues(alpha: 0.35)),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: c.isDark ? 0.2 : 0.06),
                      blurRadius: 6,
                      offset: const Offset(0, 2),
                    ),
                  ],
                ),
                child: Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: c.accent.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(Icons.smart_display_rounded, color: c.accent, size: 22),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Open Cinema (Video) Tool',
                            style: TextStyle(color: c.textPrimary, fontSize: 14, fontWeight: FontWeight.bold),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'Playlists \u2022 Folders \u2022 Resume Watching \u2022 Video Browser',
                            style: TextStyle(color: c.accent, fontSize: 11),
                          ),
                        ],
                      ),
                    ),
                    Icon(Icons.arrow_forward_ios_rounded, color: c.accent, size: 16),
                  ],
                ),
              ),
            ),
          ),
        if (videos.isEmpty)
          _buildEmptyState('No videos found', 'No video files detected in storage.')
        else
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: cols,
              crossAxisSpacing: 12,
              mainAxisSpacing: 12,
              childAspectRatio: 1.25,
            ),
            itemCount: videos.length,
            itemBuilder: (ctx, i) => _buildVideoCard(videos[i], null),
          ),
      ],
    );
  }

  Widget _buildVideoCard(VideoFileInfo video, double? width) {
    final c = MakawColors.of(context);
    final progress = widget.videoService.resumeProgress(video.filePath);
    final isCurrent = widget.videoService.activeVideoPath == video.filePath;
    final isPlaying = isCurrent && widget.videoService.isVideoPlaying;
    final isNew = widget.videoService.isNewFile(video.filePath);
    widget.videoService.markVideoSighted(video.filePath);
    final selected = _selectedPaths.contains(video.filePath);

    return InkWell(
      onLongPress: () => _toggleSelectPath(video.filePath),
      onTap: () => _selectMode ? _toggleSelectPath(video.filePath) : widget.onPlayVideo(video),
      borderRadius: BorderRadius.circular(10),
      child: Container(
        width: width,
        decoration: BoxDecoration(
          color: selected
              ? c.accent.withValues(alpha: 0.16)
              : (isCurrent ? _accent.withValues(alpha: 0.12) : _surface),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: selected
                ? c.accent
                : (isCurrent ? _accent.withValues(alpha: 0.8) : c.border),
            width: (selected || isCurrent) ? 2 : 1,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  MediaArtworkWidget(
                    filePath: video.filePath,
                    isVideo: true,
                    borderRadius: const BorderRadius.vertical(top: Radius.circular(10)),
                  ),
                  if (_selectMode)
                    Positioned(
                      top: 6,
                      right: 6,
                      child: Icon(
                        selected ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
                        color: selected ? const Color(0xFF38BDF8) : Colors.white70,
                        size: 20,
                      ),
                    ),
                  if (isCurrent)
                    Container(
                      decoration: const BoxDecoration(
                        color: Colors.black38,
                        borderRadius: BorderRadius.vertical(top: Radius.circular(10)),
                      ),
                      alignment: Alignment.center,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color: _accent,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(isPlaying ? Icons.equalizer_rounded : Icons.pause_rounded, color: Colors.black, size: 14),
                            const SizedBox(width: 4),
                            Text(isPlaying ? 'PLAYING' : 'PAUSED', style: const TextStyle(color: Colors.black, fontSize: 10, fontWeight: FontWeight.bold)),
                          ],
                        ),
                      ),
                    ),
                  if (isNew)
                    Positioned(
                      top: 6,
                      left: 6,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                        decoration: BoxDecoration(
                          color: const Color(0xFF10B981),
                          borderRadius: BorderRadius.circular(4),
                          boxShadow: const [BoxShadow(color: Colors.black38, blurRadius: 2)],
                        ),
                        child: const Text('NEW', style: TextStyle(color: Colors.white, fontSize: 9, fontWeight: FontWeight.bold, letterSpacing: 0.5)),
                      ),
                    ),
                  if (progress > 0)
                    Positioned(
                      bottom: 0,
                      left: 0,
                      right: 0,
                      child: LinearProgressIndicator(
                        value: progress,
                        minHeight: 3.5,
                        color: _accent,
                        backgroundColor: Colors.black38,
                      ),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(8),
              child: Text(
                video.fileName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: isCurrent ? _accent : MakawColors.of(context).textPrimary, fontSize: 12, fontWeight: isCurrent ? FontWeight.bold : FontWeight.w500),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPhotoGrid(bool isDesktop) {
    final images = _filteredImages;
    if (images.isEmpty) {
      return _buildEmptyState('No photos found', 'No photo files detected in storage.');
    }
    final cols = isDesktop ? 6 : 3;
    return GridView.builder(
      padding: const EdgeInsets.all(16),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: cols,
        crossAxisSpacing: 8,
        mainAxisSpacing: 8,
      ),
      itemCount: images.length,
      itemBuilder: (ctx, i) => _buildPhotoCard(images[i]),
    );
  }

  Widget _buildPhotoCard(ImageFileInfo image) {
    final selected = _selectedPaths.contains(image.filePath);
    return InkWell(
      onLongPress: () => _toggleSelectPath(image.filePath),
      onTap: () => _selectMode ? _toggleSelectPath(image.filePath) : widget.onOpenImage(image),
      borderRadius: BorderRadius.circular(8),
      child: Container(
        width: 100,
        height: 100,
        decoration: BoxDecoration(
          color: _surfaceHigh,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: selected ? const Color(0xFF38BDF8) : Colors.transparent,
            width: selected ? 2.2 : 0,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          fit: StackFit.expand,
          children: [
            Image(
              image: ResizeImage(
                FileImage(File(image.filePath)),
                width: 220,
                height: 220,
              ),
              fit: BoxFit.cover,
              gaplessPlayback: true,
              errorBuilder: (_, __, ___) => const Center(
                child: Icon(Icons.image_rounded, color: Colors.white24, size: 32),
              ),
            ),
            if (_selectMode)
              Positioned(
                top: 4,
                right: 4,
                child: Icon(
                  selected ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
                  color: selected ? const Color(0xFF38BDF8) : Colors.white70,
                  size: 20,
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildNeedsAttentionList() {
    final songs = _filteredSongs;
    if (songs.isEmpty) {
      return _buildEmptyState(
        'Library in great shape!',
        'No tracks with missing artist or title metadata found.',
      );
    }
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: Colors.amber.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: Colors.amber.withValues(alpha: 0.3)),
          ),
          child: const Row(
            children: [
              Icon(Icons.warning_amber_rounded, color: Colors.amber, size: 20),
              SizedBox(width: 10),
              Expanded(
                child: Text(
                  'These tracks are missing proper artist or album metadata.',
                  style: TextStyle(color: Colors.amber, fontSize: 13),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        ...songs.map((s) => _buildSongTile(s, songs)),
      ],
    );
  }

  Future<void> _openLanShareSheet() async {
    var pairings = await WorkstationCompanionClient.loadSaved();
    if (!mounted) return;
    final pairCtrl = TextEditingController();
    var busy = false;
    var scanningPeers = false;
    var discoveredPeers = <LanPeerAnnouncement>[];
    String? statusMsg;

    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: MakawColors.of(context).surface,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetCtx) => StatefulBuilder(
        builder: (sheetCtx, setSheet) {
          final c = MakawColors.of(sheetCtx);
          return Padding(
            padding: EdgeInsets.fromLTRB(
              16,
              16,
              16,
              MediaQuery.viewInsetsOf(sheetCtx).bottom + 20,
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.devices_rounded, color: Color(0xFF38BDF8), size: 22),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'LAN Share & Sync',
                          style: TextStyle(
                            color: c.textPrimary,
                            fontSize: 16.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Pair with a local Makaw Workstation Companion over Wi-Fi to sync watch progress and pull media with SHA-256 verification.',
                    style: TextStyle(color: c.textMuted, fontSize: 12),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      OutlinedButton.icon(
                        onPressed: (busy || scanningPeers)
                            ? null
                            : () async {
                                setSheet(() {
                                  scanningPeers = true;
                                  statusMsg = 'Scanning Wi-Fi for Makaw devices...';
                                });
                                final found = await LanPeerDiscoveryService.discoverPeers();
                                if (!sheetCtx.mounted) return;
                                setSheet(() {
                                  scanningPeers = false;
                                  discoveredPeers = found;
                                  statusMsg = found.isEmpty
                                      ? 'No peers answered UDP broadcast — paste makaw-pair:// link below'
                                      : 'Found ${found.length} Makaw peer${found.length == 1 ? '' : 's'}';
                                });
                              },
                        icon: Icon(
                          scanningPeers ? Icons.sync_rounded : Icons.wifi_find_rounded,
                          size: 16,
                        ),
                        label: Text(scanningPeers ? 'Scanning…' : 'Scan Wi-Fi'),
                      ),
                    ],
                  ),
                  if (discoveredPeers.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    for (final peer in discoveredPeers)
                      Card(
                        color: c.surfaceAlt,
                        margin: const EdgeInsets.only(bottom: 6),
                        child: ListTile(
                          dense: true,
                          leading: const Icon(Icons.laptop_mac_rounded, color: Color(0xFF38BDF8)),
                          title: Text(peer.deviceName, style: TextStyle(color: c.textPrimary, fontSize: 13)),
                          subtitle: Text('${peer.host}:${peer.port}', style: TextStyle(color: c.textMuted, fontSize: 11.5)),
                          trailing: TextButton(
                            onPressed: () {
                              pairCtrl.text = peer.pairingPrefix;
                              setSheet(() => statusMsg = 'Enter token from ${peer.deviceName} to finish pairing');
                            },
                            child: const Text('Use'),
                          ),
                        ),
                      ),
                  ],
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: pairCtrl,
                          style: TextStyle(color: c.textPrimary, fontSize: 13),
                          decoration: const InputDecoration(
                            isDense: true,
                            hintText: 'makaw-pair://192.168.1.10:47791?token=...',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      FilledButton(
                        onPressed: busy
                            ? null
                            : () async {
                                final parsed = CompanionPairing.parsePairingUri(pairCtrl.text);
                                if (parsed == null) {
                                  setSheet(() => statusMsg = 'Invalid makaw-pair:// link');
                                  return;
                                }
                                await WorkstationCompanionClient.savePairing(parsed);
                                pairings = await WorkstationCompanionClient.loadSaved();
                                pairCtrl.clear();
                                if (sheetCtx.mounted) {
                                  setSheet(() => statusMsg = 'Paired ${parsed.name}');
                                }
                              },
                        child: const Text('Pair'),
                      ),
                    ],
                  ),
                  if (statusMsg != null) ...[
                    const SizedBox(height: 8),
                    Text(statusMsg!, style: TextStyle(color: c.accent, fontSize: 12)),
                  ],
                  const SizedBox(height: 12),
                  if (pairings.isEmpty)
                    Text(
                      'No paired Makaw devices saved yet.',
                      style: TextStyle(color: c.textMuted, fontSize: 12.5),
                    )
                  else
                    for (final pairing in pairings)
                      Card(
                        color: c.surfaceAlt,
                        margin: const EdgeInsets.only(bottom: 8),
                        child: Padding(
                          padding: const EdgeInsets.all(10),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${pairing.name} (${pairing.host}:${pairing.port})',
                                style: TextStyle(
                                  color: c.textPrimary,
                                  fontWeight: FontWeight.w600,
                                  fontSize: 13.5,
                                ),
                              ),
                              const SizedBox(height: 8),
                              Wrap(
                                spacing: 8,
                                runSpacing: 6,
                                children: [
                                  OutlinedButton.icon(
                                    onPressed: busy
                                        ? null
                                        : () async {
                                            setSheet(() {
                                              busy = true;
                                              statusMsg = 'Syncing progress with ${pairing.name}...';
                                            });
                                            try {
                                              final merged =
                                                  await WorkstationCompanionClient.syncMediaProgress(
                                                pairing,
                                                widget.videoService.exportContinuityPayload(),
                                              );
                                              final updated =
                                                  widget.videoService.applyContinuityPayload(merged);
                                              if (sheetCtx.mounted) {
                                                setSheet(() => statusMsg =
                                                    'Synced with ${pairing.name}: $updated positions updated');
                                              }
                                            } catch (e) {
                                              if (sheetCtx.mounted) {
                                                setSheet(() => statusMsg = 'Sync failed: $e');
                                              }
                                            } finally {
                                              if (sheetCtx.mounted) {
                                                setSheet(() => busy = false);
                                              }
                                            }
                                          },
                                    icon: const Icon(Icons.sync_rounded, size: 16),
                                    label: const Text('Sync Progress'),
                                  ),
                                  OutlinedButton.icon(
                                    onPressed: busy
                                        ? null
                                        : () async {
                                            setSheet(() {
                                              busy = true;
                                              statusMsg = 'Listing ${pairing.name}...';
                                            });
                                            try {
                                              final entries =
                                                  await WorkstationCompanionClient.listRemoteDir(pairing);
                                              if (!sheetCtx.mounted) return;
                                              setSheet(() => busy = false);
                                              await _showRemotePullDialog(sheetCtx, pairing, entries);
                                            } catch (e) {
                                              if (sheetCtx.mounted) {
                                                setSheet(() {
                                                  busy = false;
                                                  statusMsg = 'Browse failed: $e';
                                                });
                                              }
                                            }
                                          },
                                    icon: const Icon(Icons.download_rounded, size: 16),
                                    label: const Text('Browse & Pull'),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                ],
              ),
            ),
          );
        },
      ),
    );
    pairCtrl.dispose();
  }

  Future<void> _showRemotePullDialog(
    BuildContext parentCtx,
    CompanionPairing pairing,
    List<Map<String, dynamic>> entries,
  ) async {
    final files = entries.where((e) => e['isDir'] != true).toList();
    await showDialog<void>(
      context: parentCtx,
      builder: (dCtx) => AlertDialog(
        backgroundColor: MakawColors.of(dCtx).popupBg,
        title: Text('Pull from ${pairing.name}',
            style: TextStyle(color: MakawColors.of(dCtx).textPrimary, fontSize: 15.5)),
        content: SizedBox(
          width: double.maxFinite,
          child: files.isEmpty
              ? const Text('No shared media files in root directory.')
              : ListView.builder(
                  shrinkWrap: true,
                  itemCount: files.length,
                  itemBuilder: (_, i) {
                    final item = files[i];
                    final name = (item['name'] as String?) ?? '';
                    final path = (item['path'] as String?) ?? name;
                    return ListTile(
                      dense: true,
                      leading: const Icon(Icons.insert_drive_file_outlined, size: 18),
                      title: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
                      onTap: () async {
                        Navigator.pop(dCtx);
                        try {
                          final out = await WorkstationCompanionClient.pullMediaFile(
                            pairing,
                            remotePath: path,
                            destinationDir: Directory(PlatformPaths.defaultDownloadsHint()),
                          );
                          if (!mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                'Saved ${p.basename(out.file.path)} (${out.verified ? "SHA-256 verified" : "unverified"})',
                              ),
                            ),
                          );
                          unawaited(widget.videoService.scanAllVideos(force: true));
                          unawaited(widget.musicService.scanAllSongs(force: true));
                        } catch (e) {
                          if (!mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text('Pull failed: $e')),
                          );
                        }
                      },
                    );
                  },
                ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dCtx), child: const Text('Close')),
        ],
      ),
    );
  }

  Widget _buildEmptyState(String title, String subtitle) {
    final c = MakawColors.of(context);
    return LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: constraints.hasBoundedHeight ? constraints.maxHeight : 260,
          ),
          child: Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.perm_media_outlined, size: 48, color: c.textSubtle),
                  const SizedBox(height: 12),
                  Text(title, style: TextStyle(color: c.textPrimary, fontSize: 16, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 6),
                  Text(subtitle, textAlign: TextAlign.center, style: TextStyle(color: c.textMuted, fontSize: 13)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
