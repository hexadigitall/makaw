import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';
import '../../data/services/music_player_service.dart';
import '../../../documents/data/services/file_action_service.dart';
import '../../../documents/data/services/makaw_trash_service.dart';
import '../../../documents/presentation/pages/trash_page.dart';
import '../../../media/data/services/media_thumbnail_service.dart';
import '../../../../core/services/batch_share_service.dart';
import '../../../../core/services/global_player_state.dart';
import '../../../../core/theme/makaw_theme.dart';
import '../../../../core/ui/selection_action_bar.dart';
import '../../../../core/ui/selection_undo_snack.dart';

class MusicPlaylistPage extends StatefulWidget {
  final MusicPlayerService service;
  final String playlistName;

  /// Injectable trash service (host tests point it at a temp root).
  final MakawTrashService? trashService;

  const MusicPlaylistPage({
    super.key,
    required this.service,
    required this.playlistName,
    this.trashService,
  });

  @override
  State<MusicPlaylistPage> createState() => _MusicPlaylistPageState();
}

class _MusicPlaylistPageState extends State<MusicPlaylistPage> {
  bool _selectMode = false;
  final Set<int> _selectedIds = {};

  MusicPlayerService get s => widget.service;
  String get pn => widget.playlistName;
  MakawColors get _c => MakawColors.of(context);
  MakawTrashService get _trash =>
      widget.trashService ?? MakawTrashService.instance;

  List<SongInfo> get _songs => s.getPlaylistSongs(pn);

  @override
  void initState() {
    super.initState();
    s.addListener(_onChange);
  }

  @override
  void dispose() {
    s.removeListener(_onChange);
    super.dispose();
  }

  void _onChange() { if (mounted) setState(() {}); }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        duration: const Duration(seconds: 2),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  String fmtMs(int ms) {
    final d = Duration(milliseconds: ms);
    if (d.inSeconds >= 3600) {
      return '${d.inHours}:${(d.inMinutes % 60).toString().padLeft(2, '0')}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';
    }
    return '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';
  }

  void _enterSelectMode() {
    setState(() { _selectMode = true; _selectedIds.clear(); });
  }

  void _exitSelectMode() {
    setState(() { _selectMode = false; _selectedIds.clear(); });
  }

  PlaybackContext get _playlistContext => PlaybackContext(
        playlistId: 'user-playlist:$pn',
        title: pn,
        sourceName: 'Makaw Playlist',
      );

  void _playAll() {
    final list = _songs;
    if (list.isNotEmpty) {
      s.playSong(0, fromList: list, context: _playlistContext);
    }
  }

  void _shufflePlay() {
    final list = _songs;
    if (list.isEmpty) return;
    s.playShuffled(list, context: _playlistContext);
  }

  void _deleteSelected() {
    final songs = _songs;
    final ids = songs
        .where((song) => _selectedIds.contains(song.id))
        .map((song) => song.id)
        .toList();
    if (ids.isEmpty) return;
    showDialog(
      context: context,
      builder: (ctx) {
        final c = MakawColors.of(ctx);
        return AlertDialog(
          backgroundColor: c.popupBg,
          title: Text('Remove selected songs?', style: TextStyle(color: c.textPrimary)),
          content: Text('This removes them from the playlist. The files stay on your device.', style: TextStyle(color: c.textMuted)),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            TextButton(
              onPressed: () {
                s.removeSongsFromPlaylist(pn, ids);
                _exitSelectMode();
                Navigator.pop(ctx);
                final messenger = ScaffoldMessenger.maybeOf(context);
                messenger?.hideCurrentSnackBar();
                messenger?.showSnackBar(
                  SnackBar(
                    content: Text('Removed ${ids.length} from $pn'),
                    duration: const Duration(seconds: 6),
                    behavior: SnackBarBehavior.floating,
                    action: SnackBarAction(
                      label: 'Undo',
                      onPressed: () {
                        for (final id in ids) {
                          s.addToPlaylist(pn, id);
                        }
                      },
                    ),
                  ),
                );
              },
              child: const Text('Remove', style: TextStyle(color: Colors.redAccent)),
            ),
          ],
        );
      },
    );
  }

  Future<TrashUndoOutcome> _restoreTrashedSongs(List<String> trashIds) async {
    final restored = await _trash.restoreFromTrash(trashIds);
    await s.scanAllSongs(force: true);
    return TrashUndoOutcome(
      restored.summaryMessage,
      failed: restored.hasFailures,
    );
  }

  void _selectAction(String v) {
    final songs = _songs;
    final sel = songs.where((song) => _selectedIds.contains(song.id)).toList();
    if (v == 'play_next') {
      for (final song in sel.reversed) widget.service.playNext(song);
      _exitSelectMode();
    } else if (v == 'add_queue') {
      for (final song in sel) widget.service.addToQueue(song);
      _exitSelectMode();
    } else if (v == 'add_playlist') {
      if (sel.isNotEmpty) _addToPlaylistSheet(sel.map((song) => song.id).toList());
      _exitSelectMode();
    } else if (v == 'share') {
      final paths = sel.map((song) => song.filePath).toList();
      _exitSelectMode();
      if (paths.isNotEmpty) {
        BatchShareService.showSheet(
          context,
          paths: paths,
          zipPrefix: 'makaw_music',
        );
      }
    } else if (v == 'delete') {
      if (sel.isEmpty) return;
      showDialog(
        context: context,
        builder: (ctx) {
          final c = MakawColors.of(ctx);
          return AlertDialog(
            backgroundColor: c.popupBg,
            title: Text(
              'Remove ${sel.length} track${sel.length == 1 ? '' : 's'}?',
              style: TextStyle(color: c.textPrimary),
            ),
            content: Text(
              'Move selected files to Makaw Trash (recoverable) or delete permanently from device storage?',
              style: TextStyle(color: c.textMuted, fontSize: 13),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
              TextButton(
                onPressed: () async {
                  Navigator.pop(ctx);
                  final res = await FileActionService.deleteItems(
                    sel.map((song) => song.filePath).toList(),
                    permanent: true,
                    originWorkspace: 'music_playlist',
                    trashService: _trash,
                  );
                  final removedPaths = res.results
                      .where((r) => r.success)
                      .map((r) => r.sourcePath)
                      .toList();
                  if (removedPaths.isNotEmpty) {
                    s.removeSongsByPaths(removedPaths);
                  }
                  await s.scanAllSongs(force: true);
                  if (mounted) {
                    _exitSelectMode();
                    _toast(res.summaryMessage);
                  }
                },
                child: const Text('Delete Forever', style: TextStyle(color: Colors.redAccent)),
              ),
              TextButton(
                onPressed: () async {
                  Navigator.pop(ctx);
                  final res = await FileActionService.deleteItems(
                    sel.map((song) => song.filePath).toList(),
                    permanent: false,
                    originWorkspace: 'music_playlist',
                    trashService: _trash,
                  );
                  final removedPaths = res.results
                      .where((r) => r.success)
                      .map((r) => r.sourcePath)
                      .toList();
                  if (removedPaths.isNotEmpty) {
                    s.removeSongsByPaths(removedPaths);
                  }
                  await s.scanAllSongs(force: true);
                  if (!mounted) return;
                  _exitSelectMode();
                  final trashIds = res.results
                      .where((r) => r.success && r.trashId != null)
                      .map((r) => r.trashId!)
                      .toList();
                  showTrashUndoSnackBar(
                    context,
                    message: res.summaryMessage,
                    trashIds: trashIds,
                    onUndo: _restoreTrashedSongs,
                    onOpenTrash: () {
                      if (!mounted) return;
                      Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => const TrashPage()),
                      );
                    },
                  );
                },
                child: Text('Move to Trash', style: TextStyle(color: c.accent, fontWeight: FontWeight.w700)),
              ),
            ],
          );
        },
      );
    } else if (v == 'properties') {
      if (sel.length == 1) _showProperties(sel);
    }
  }

  void _showProperties(List<SongInfo> songs) {
    if (songs.isEmpty) return;
    final song = songs.first;
    showDialog(
      context: context,
      builder: (ctx) {
        final c = MakawColors.of(ctx);
        return AlertDialog(
          backgroundColor: c.popupBg,
          title: Text(song.displayTitle, style: TextStyle(color: c.textPrimary, fontSize: 16)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _propRow('Artist', song.displayArtist),
              _propRow('Album', song.displayAlbum),
              _propRow('Duration', fmtMs(song.duration)),
              _propRow('File', song.fileName),
              _propRow('Path', song.filePath),
              _propRow('Size', '${(song.size / 1024 / 1024).toStringAsFixed(1)} MB'),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: Text('Close', style: TextStyle(color: c.accent))),
          ],
        );
      },
    );
  }

  Widget _propRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 72,
            child: Text('$label:', style: TextStyle(color: _c.textMuted, fontSize: 13)),
          ),
          Expanded(
            child: Text(value, style: TextStyle(color: _c.textSecondary, fontSize: 13)),
          ),
        ],
      ),
    );
  }

  void _addToPlaylistSheet(List<int> songIds) {
    showModalBottomSheet(
      context: context,
      backgroundColor: _c.popupBg,
      builder: (ctx) {
        final c = MakawColors.of(ctx);
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.all(12),
              child: Text('Add to Playlist', style: TextStyle(color: c.textPrimary, fontSize: 16)),
            ),
            Divider(color: c.divider),
            ...s.playlists.where((p) => p.name != pn).map((p) => ListTile(
              title: Text(p.name, style: TextStyle(color: c.textPrimary)),
              subtitle: Text('${p.songIds.length} songs', style: TextStyle(color: c.textMuted, fontSize: 12)),
              onTap: () {
                for (final id in songIds) {
                  s.addToPlaylist(p.name, id);
                }
                Navigator.pop(ctx);
              },
            )),
            ListTile(
              leading: Icon(Icons.add, color: c.accent),
              title: Text('New Playlist', style: TextStyle(color: c.accent)),
              onTap: () {
                Navigator.pop(ctx);
                _newPlaylistDialog(songIds);
              },
          ),
        ],
      );
      },
    );
  }

  void _newPlaylistDialog(List<int> songIds) {
    final ctrl = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) {
        final c = MakawColors.of(ctx);
        return AlertDialog(
          backgroundColor: c.popupBg,
          title: Text('New Playlist', style: TextStyle(color: c.textPrimary)),
          content: TextField(
            controller: ctrl, autofocus: true,
            style: TextStyle(color: c.textPrimary),
            decoration: InputDecoration(
              hintText: 'Playlist name',
              hintStyle: TextStyle(color: c.textMuted),
              enabledBorder: UnderlineInputBorder(borderSide: BorderSide(color: c.borderStrong)),
              focusedBorder: UnderlineInputBorder(borderSide: BorderSide(color: c.accent)),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            TextButton(
              onPressed: () {
                final name = ctrl.text.trim();
                if (name.isNotEmpty) {
                  for (final id in songIds) {
                    s.addToPlaylist(name, id);
                  }
                  Navigator.pop(ctx);
                }
              },
              child: Text('Create', style: TextStyle(color: c.accent)),
            ),
          ],
        );
      },
    );
  }

  Widget _buildSelectBar() {
    final songs = _songs;
    final selected = songs.where((song) => _selectedIds.contains(song.id)).toList();
    final hasSel = selected.isNotEmpty;
    final allSelected = songs.isNotEmpty && selected.length == songs.length;
    return SelectionActionBar(
      title: '${selected.length} selected',
      subtitle: selected.length < songs.length ? 'of ${songs.length} in playlist' : null,
      onClose: _exitSelectMode,
      selectAllLabel: allSelected ? 'Deselect all' : 'Select all',
      onSelectAll: songs.isEmpty
          ? null
          : () => setState(() {
                if (allSelected) {
                  _selectedIds.removeAll(songs.map((song) => song.id));
                } else {
                  _selectedIds.addAll(songs.map((song) => song.id));
                }
              }),
      actions: [
        SelectionAction(
          label: 'Play next',
          icon: Icons.playlist_play_rounded,
          tooltip: 'Play next',
          onTap: hasSel ? () => _selectAction('play_next') : null,
        ),
        SelectionAction(
          label: 'Queue',
          icon: Icons.playlist_add_rounded,
          tooltip: 'Add to queue',
          onTap: hasSel ? () => _selectAction('add_queue') : null,
        ),
        SelectionAction(
          label: 'Playlist',
          icon: Icons.playlist_add_check_rounded,
          tooltip: 'Add to another playlist',
          onTap: hasSel ? () => _selectAction('add_playlist') : null,
        ),
        SelectionAction(
          label: 'Share',
          icon: Icons.share_rounded,
          tooltip: 'Share selected',
          onTap: hasSel ? () => _selectAction('share') : null,
        ),
        SelectionAction(
          label: 'Properties',
          icon: Icons.info_outline_rounded,
          tooltip: 'Properties (single song)',
          onTap: selected.length == 1 ? () => _selectAction('properties') : null,
        ),
        SelectionAction(
          label: 'Remove',
          icon: Icons.playlist_remove_rounded,
          tooltip: 'Remove from playlist',
          onTap: hasSel ? _deleteSelected : null,
        ),
        SelectionAction(
          label: 'Delete files',
          icon: Icons.delete_outline_rounded,
          tooltip: 'Delete selected files',
          danger: true,
          filled: true,
          onTap: hasSel ? () => _selectAction('delete') : null,
        ),
      ],
    );
  }

  Widget _buildHeader() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      child: Row(
        children: [
          IconButton(
            icon: Icon(Icons.arrow_back, color: _c.textPrimary, size: 22),
            onPressed: () => Navigator.pop(context),
          ),
          const Spacer(),
          IconButton(
            icon: Icon(Icons.checklist_rounded, color: _c.accent, size: 22),
            tooltip: 'Select songs',
            onPressed: _enterSelectMode,
          ),
          IconButton(
            icon: Icon(Icons.add, color: _c.accent, size: 22),
            tooltip: 'Add songs',
            onPressed: () async {
              final result = await Navigator.push<bool>(
                context,
                MaterialPageRoute(builder: (_) => MusicAddMusicPage(service: s, playlistName: pn)),
              );
              if (result == true && mounted) setState(() {});
            },
          ),
          PopupMenuButton<String>(
            icon: Icon(Icons.more_vert, color: _c.textPrimary, size: 22),
            color: _c.popupBg,
            onSelected: (v) {
              if (v == 'select') {
                setState(() { _selectMode = true; _selectedIds.clear(); });
              } else if (v == 'refresh') {
                if (_songs.isNotEmpty)
                  s.playSong(0, fromList: _songs, context: _playlistContext);
              }
            },
            itemBuilder: (_) => [
              const PopupMenuItem(value: 'select', child: Text('Select')),
              const PopupMenuItem(value: 'refresh', child: Text('Refresh')),
            ],
          ),
        ],
      ),
    );
  }

  /// Delegates to the shared freshness tracker (48h arrival + 24h sighted
  /// ceilings, cleared once played) — replaces the old local 72h/7-day
  /// download-folder rule that kept stale songs badged NEW.
  bool _isNewSong(SongInfo song) => s.isNewSong(song);

  Widget _songItem(SongInfo song, int index) {
    final isCurrent = s.currentSong?.id == song.id;
    final isPlaying = isCurrent && s.isPlaying;
    final isSel = _selectedIds.contains(song.id);
    final isNew = _isNewSong(song);

    return GestureDetector(
      onLongPress: _selectMode ? null : () => setState(() { _selectMode = true; _selectedIds.add(song.id); }),
      child: Container(
        decoration: BoxDecoration(
          color: isSel
              ? const Color(0xFF2A2A4E)
              : (isCurrent ? const Color(0xFF818CF8).withValues(alpha: 0.14) : Colors.transparent),
          border: isCurrent
              ? Border.all(color: const Color(0xFF818CF8).withValues(alpha: 0.6), width: 1.2)
              : null,
          borderRadius: isCurrent ? BorderRadius.circular(8) : null,
        ),
        child: Material(
          type: MaterialType.transparency,
          child: ListTile(
          leading: _selectMode
              ? Checkbox(
                  value: isSel,
                  onChanged: (v) {
                    setState(() {
                      if (v == true) { _selectedIds.add(song.id); }
                      else { _selectedIds.remove(song.id); if (_selectedIds.isEmpty) _selectMode = false; }
                    });
                  },
                  activeColor: const Color(0xFF818CF8),
                  checkColor: Colors.white,
                )
              : Container(
                  width: 44, height: 44,
                  decoration: BoxDecoration(color: _c.surfaceAlt, borderRadius: BorderRadius.circular(8)),
                  child: Icon(
                    isCurrent ? (isPlaying ? Icons.equalizer : Icons.play_arrow) : Icons.music_note,
                    color: _c.accent,
                    size: 22,
                  ),
                ),
          title: Row(
            children: [
              Expanded(
                child: Text(
                  song.displayTitle,
                  style: TextStyle(
                    color: isCurrent ? _c.accent : _c.textPrimary,
                    fontWeight: isCurrent ? FontWeight.bold : FontWeight.normal,
                    fontSize: 14,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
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
            '${song.displayArtist}  \u2022  ${fmtMs(song.duration)}',
            style: TextStyle(color: isCurrent ? _c.accent.withValues(alpha: 0.8) : _c.textMuted, fontSize: 12),
          ),
          trailing: _selectMode
              ? null
              : PopupMenuButton<String>(
                  icon: const Icon(Icons.more_vert, color: Color(0xFF666680), size: 20),
                  onSelected: (v) {
                    if (v == 'remove') {
                      s.removeSongsFromPlaylist(pn, [song.id]);
                      _toast('Removed from $pn');
                      setState(() {});
                    } else if (v == 'play_next') {
                      s.playNext(song);
                      _toast('Playing next');
                    } else if (v == 'add_queue') {
                      s.addToQueue(song);
                      _toast('Added to queue');
                    } else if (v == 'add_playlist') {
                      _addToPlaylistSheet([song.id]);
                    } else if (v == 'share') {
                      Share.shareXFiles([XFile(song.filePath)]);
                    }
                  },
                  itemBuilder: (_) => [
                    const PopupMenuItem(
                      value: 'remove',
                      child: Row(
                        children: [
                          Icon(Icons.remove_circle_outline, color: Colors.redAccent, size: 18),
                          SizedBox(width: 8),
                          Text('Remove from playlist', style: TextStyle(color: Colors.redAccent)),
                        ],
                      ),
                    ),
                    const PopupMenuItem(value: 'play_next', child: Text('Play Next')),
                    const PopupMenuItem(value: 'add_queue', child: Text('Add to Queue')),
                    const PopupMenuItem(value: 'add_playlist', child: Text('Add to Another Playlist')),
                    const PopupMenuItem(value: 'share', child: Text('Share')),
                  ],
                ),
          onTap: () {
            if (_selectMode) {
              setState(() {
                if (_selectedIds.contains(song.id)) { _selectedIds.remove(song.id); if (_selectedIds.isEmpty) _selectMode = false; }
                else { _selectedIds.add(song.id); }
              });
            } else {
              s.playSong(index, fromList: _songs, context: _playlistContext);
            }
          },
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final songs = _songs;

    return PopScope(
      canPop: true,
      onPopInvokedWithResult: (didPop, _) {
        GlobalPlayerState.instance.popToolRoute('playlist');
      },
      child: Scaffold(
        backgroundColor: _c.bg,
      body: SafeArea(
        child: Column(
          children: [
            if (_selectMode) _buildSelectBar(),
            _buildHeader(),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(pn,
                    style: TextStyle(color: _c.textPrimary, fontSize: 24, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 4),
                  Text('${songs.length} songs',
                    style: TextStyle(color: _c.textMuted, fontSize: 13),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      _actionBtn(Icons.play_arrow, 'Play', songs.isNotEmpty ? _playAll : null),
                      const SizedBox(width: 12),
                      _actionBtn(Icons.shuffle, 'Shuffle', songs.isNotEmpty ? _shufflePlay : null),
                    ],
                  ),
                ],
              ),
            ),
            Divider(color: _c.divider, height: 1),
            Expanded(
              child: songs.isEmpty
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.playlist_play, color: _c.textMuted, size: 48),
                          const SizedBox(height: 12),
                          Text('No songs in this playlist', style: TextStyle(color: _c.textMuted, fontSize: 14)),
                          const SizedBox(height: 8),
                          TextButton.icon(
                            onPressed: () async {
                              final result = await Navigator.push<bool>(
                                context,
                                MaterialPageRoute(builder: (_) => MusicAddMusicPage(service: s, playlistName: pn)),
                              );
                              if (result == true && mounted) setState(() {});
                            },
                            icon: Icon(Icons.add, size: 18, color: _c.accent),
                            label: Text('Add Music', style: TextStyle(color: _c.accent)),
                          ),
                        ],
                      ),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.only(bottom: 16),
                      itemCount: songs.length,
                      itemBuilder: (_, i) => _songItem(songs[i], i),
                    ),
            ),
            if (s.currentSong != null) _buildMiniPlayer(),
          ],
        ),
      ),
      ),
    );
  }

  Widget _buildMiniPlayer() {
    final song = s.currentSong;
    if (song == null) return const SizedBox.shrink();

    final progress = s.duration.inMilliseconds > 0
        ? (s.position.inMilliseconds / s.duration.inMilliseconds).clamp(0.0, 1.0)
        : 0.0;

    return Container(
      color: _c.surface,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          LinearProgressIndicator(
            value: progress,
            backgroundColor: _c.borderStrong,
            valueColor: AlwaysStoppedAnimation<Color>(_c.accent),
            minHeight: 2,
          ),
          InkWell(
            onTap: () {
              s.setShowNowPlaying(true);
              if (Navigator.of(context).canPop()) {
                Navigator.of(context).pop();
              }
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(
                children: [
                  MediaArtworkWidget(
                    filePath: song.filePath,
                    artworkUrl: song.artworkUrl,
                    isVideo: false,
                    width: 44,
                    height: 44,
                    borderRadius: BorderRadius.circular(8),
                    fallbackColor: _c.surfaceAlt,
                    iconColor: _c.accent,
                  ),
                  const SizedBox(width: 12),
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
                            color: _c.textPrimary,
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          song.displayArtist,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: _c.textMuted,
                            fontSize: 12,
                          ),
                        ),
                        if (s.playContext != null) ...[
                          const SizedBox(height: 2),
                          Text(
                            'Playing from ${s.playContext!.label}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: _c.accent,
                              fontSize: 10.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  IconButton(
                    icon: Icon(Icons.skip_previous_rounded, color: _c.textSecondary, size: 24),
                    constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                    padding: EdgeInsets.zero,
                    onPressed: () => s.previousSong(),
                  ),
                  IconButton(
                    icon: Icon(
                      s.isPlaying ? Icons.pause_circle_filled_rounded : Icons.play_circle_filled_rounded,
                      color: _c.accent,
                      size: 38,
                    ),
                    constraints: const BoxConstraints(minWidth: 42, minHeight: 42),
                    padding: EdgeInsets.zero,
                    onPressed: () => s.togglePlayPause(),
                  ),
                  IconButton(
                    icon: Icon(Icons.skip_next_rounded, color: _c.textSecondary, size: 24),
                    constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                    padding: EdgeInsets.zero,
                    onPressed: () => s.nextSong(),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _actionBtn(IconData icon, String label, VoidCallback? onPressed) {
    return TextButton.icon(
      onPressed: onPressed,
      icon: Icon(icon, size: 20, color: const Color(0xFF818CF8)),
      label: Text(label, style: const TextStyle(color: Color(0xFF818CF8), fontSize: 14)),
      style: TextButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
        side: const BorderSide(color: Color(0xFF818CF8)),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
    );
  }
}

class MusicAddMusicPage extends StatefulWidget {
  final MusicPlayerService service;
  final String playlistName;

  const MusicAddMusicPage({super.key, required this.service, required this.playlistName});

  @override
  State<MusicAddMusicPage> createState() => _MusicAddMusicPageState();
}

class _MusicAddMusicPageState extends State<MusicAddMusicPage> {

  /// Staged playlist membership: starts as the playlist's current songs and
  /// every row can be checked/unchecked freely. Applying on Done adds new
  /// picks and removes deselected existing tracks in one commit.
  late final Set<int> _workingIds;
  final TextEditingController _searchCtrl = TextEditingController();
  String _search = '';

  MusicPlayerService get s => widget.service;

  @override
  void initState() {
    super.initState();
    _workingIds = s.getPlaylistSongIds(widget.playlistName).toSet();
    _searchCtrl.addListener(() => setState(() => _search = _searchCtrl.text.toLowerCase()));
  }

  bool get _hasPendingChanges {
    final existing = _existingIds.toSet();
    return _workingIds.length != existing.length ||
        !_workingIds.containsAll(existing);
  }

  void _toggleWorking(int id) {
    setState(() {
      if (!_workingIds.remove(id)) _workingIds.add(id);
    });
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  List<SongInfo> get _allSongs {
    final songs = s.allSongs;
    if (_search.isEmpty) return songs;
    return songs.where((s) =>
      s.displayTitle.toLowerCase().contains(_search) ||
      s.displayArtist.toLowerCase().contains(_search)
    ).toList();
  }

  List<int> get _existingIds => s.getPlaylistSongIds(widget.playlistName);
  bool get _allSelected {
    final songs = _allSongs;
    return songs.isNotEmpty && songs.every((s) => _workingIds.contains(s.id));
  }

  void _toggleSelectAll() {
    setState(() {
      if (_allSelected) {
        _workingIds.clear();
      } else {
        _workingIds.addAll(_allSongs.map((s) => s.id));
      }
    });
  }

  void _accept() {
    final existing = _existingIds.toSet();
    final adds = _workingIds.difference(existing).toList();
    final removes = existing.difference(_workingIds).toList();
    if (adds.isNotEmpty) {
      s.addSongsToPlaylist(widget.playlistName, adds);
    }
    if (removes.isNotEmpty) {
      s.removeSongsFromPlaylist(widget.playlistName, removes);
    }
    Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final c = MakawColors.of(context);
    final songs = _allSongs;

    return Scaffold(
      backgroundColor: c.bg,
      body: SafeArea(
        child: Column(
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
              child: Row(
                children: [
                  IconButton(
                    icon: Icon(Icons.close, color: c.textPrimary, size: 22),
                    onPressed: () => Navigator.pop(context, false),
                  ),
                  Expanded(
                    child: Text('${_workingIds.length} in playlist',
                      style: TextStyle(color: c.textPrimary, fontSize: 16, fontWeight: FontWeight.w500),
                    ),
                  ),
                  IconButton(
                    icon: Icon(Icons.search, color: c.accent, size: 22),
                    onPressed: () {
                      showDialog(
                        context: context,
                        builder: (ctx) {
                          final dc = MakawColors.of(ctx);
                          return AlertDialog(
                            backgroundColor: dc.popupBg,
                            content: TextField(
                              controller: _searchCtrl, autofocus: true,
                              style: TextStyle(color: dc.textPrimary),
                              decoration: InputDecoration(
                                hintText: 'Search songs...',
                                hintStyle: TextStyle(color: dc.textMuted),
                                enabledBorder: UnderlineInputBorder(borderSide: BorderSide(color: dc.borderStrong)),
                                focusedBorder: UnderlineInputBorder(borderSide: BorderSide(color: dc.accent)),
                              ),
                            ),
                            actions: [
                              TextButton(
                                onPressed: () { _searchCtrl.clear(); Navigator.pop(ctx); },
                                child: Text('Clear', style: TextStyle(color: dc.textMuted)),
                              ),
                            ],
                          );
                        },
                      );
                    },
                  ),
                  IconButton(
                    icon: Icon(Icons.check, color: c.accent, size: 22),
                    onPressed: _hasPendingChanges ? _accept : null,
                  ),
                ],
              ),
            ),
            if (_search.isNotEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                child: Row(
                  children: [
                    Text('Results for "$_search"',
                      style: TextStyle(color: c.textMuted, fontSize: 12)),
                    const Spacer(),
                    TextButton(
                      onPressed: () { _searchCtrl.clear(); },
                      child: Text('Clear', style: TextStyle(color: c.accent, fontSize: 12)),
                    ),
                  ],
                ),
              ),
            if (songs.isNotEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                child: Row(
                  children: [
                    Text('${songs.length} songs',
                      style: TextStyle(color: c.textMuted, fontSize: 12)),
                    const Spacer(),
                    TextButton.icon(
                      onPressed: _toggleSelectAll,
                      icon: Icon(
                        _allSelected ? Icons.deselect : Icons.select_all,
                        size: 18, color: c.accent,
                      ),
                      label: Text(_allSelected ? 'Deselect All' : 'Select All',
                        style: TextStyle(color: c.accent, fontSize: 12)),
                    ),
                  ],
                ),
              ),
            Divider(color: c.divider, height: 1),
            Expanded(
              child: songs.isEmpty
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(_search.isNotEmpty ? Icons.search_off : Icons.music_note,
                              color: c.textMuted, size: 48),
                          const SizedBox(height: 12),
                          Text(_search.isNotEmpty ? 'No songs match your search' : 'No songs found',
                              style: TextStyle(color: c.textMuted)),
                        ],
                      ),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.only(bottom: 80),
                      itemCount: songs.length,
                      itemBuilder: (_, i) {
                        final song = songs[i];
                        final wasExisting = _existingIds.contains(song.id);
                        final isMember = _workingIds.contains(song.id);
                        final pendingRemoval = wasExisting && !isMember;

                        return Material(
                          color: isMember ? c.surfaceAlt : Colors.transparent,
                          child: ListTile(
                            leading: Checkbox(
                              value: isMember,
                              onChanged: (v) => _toggleWorking(song.id),
                              activeColor: c.accent,
                              checkColor: Colors.white,
                            ),
                            title: Text(song.displayTitle,
                              style: TextStyle(
                                color: isMember ? c.textMuted : c.textPrimary,
                                fontSize: 14,
                                decoration: pendingRemoval
                                    ? TextDecoration.lineThrough
                                    : TextDecoration.none,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: Text('${song.displayArtist}  \u2022  ${Duration(milliseconds: song.duration).inMinutes}:${(Duration(milliseconds: song.duration).inSeconds % 60).toString().padLeft(2, '0')}',
                              style: TextStyle(color: c.textMuted, fontSize: 12),
                            ),
                            trailing: isMember
                                ? Icon(Icons.check, color: c.textMuted, size: 18)
                                : null,
                            onTap: () => _toggleWorking(song.id),
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
