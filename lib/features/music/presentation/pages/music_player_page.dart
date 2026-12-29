import 'dart:async';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio/just_audio.dart';
import 'package:open_filex/open_filex.dart';
import 'package:palette_generator/palette_generator.dart';
import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';
import '../../../../core/brand/makaw_brand.dart';
import '../../data/services/music_player_service.dart';
import '../../application/audio_tag_editor_service.dart';
import '../../application/music_smart_mixes.dart';
import '../../../documents/data/services/file_action_service.dart';
import '../../../documents/data/services/makaw_trash_service.dart';
import '../../../media/data/services/media_thumbnail_service.dart';
import '../../data/services/echo_discover/echo_discover_service.dart';
import 'echo_discover_view.dart';
import 'echo_downloads_view.dart';
import '../../../../app/providers/service_providers.dart';
import '../../../../core/services/batch_share_service.dart';
import '../../../../core/ui/makaw_folder_picker.dart';
import '../../../../core/ui/selection_action_bar.dart';
import '../../../../core/ui/selection_undo_snack.dart';
import 'music_playlist_page.dart';
import 'lyrics_creator_page.dart';
import '../../../../core/storage/lrc_storage_service.dart';
import '../../../../core/services/global_player_state.dart';
import '../../../../core/theme/makaw_color_utils.dart';
import '../../../../core/theme/makaw_theme.dart';
import '../../../documents/presentation/pages/folders_page.dart';
import '../../../documents/presentation/pages/trash_page.dart';
import '../widgets/artist_info_sheet.dart';
import '../widgets/music_visualizer_bars.dart';
import '../widgets/synced_lyrics_view.dart';

class MusicPlayerWidget extends ConsumerStatefulWidget {
  final VoidCallback? onOpenVideos;
  final VoidCallback? onOpenSettings;

  /// Injectable trash service (host tests point it at a temp root).
  final MakawTrashService? trashService;

  const MusicPlayerWidget({
    super.key,
    this.onOpenVideos,
    this.onOpenSettings,
    this.trashService,
  });

  @override
  ConsumerState<MusicPlayerWidget> createState() => _MusicPlayerWidgetState();
}

class _MusicPlayerWidgetState extends ConsumerState<MusicPlayerWidget> {
  MusicPlayerService? _boundService;
  MusicPlayerService get _service => _boundService ?? ref.read(musicPlayerServiceProvider) ?? MusicPlayerService();
  MakawTrashService get _trash =>
      widget.trashService ?? MakawTrashService.instance;
  final TextEditingController _searchCtrl = TextEditingController();
  final Set<int> _selectedIds = {};
  bool _selectMode = false;
  String _echoSubMode = 'library';
  late final EchoDiscoverService _discover =
      EchoDiscoverService(music: _service);

  void _enterSelectMode() => setState(() {
    _selectMode = true;
    _selectedIds.clear();
  });

  void _exitSelectMode() => setState(() {
    _selectMode = false;
    _selectedIds.clear();
  });
  bool _isPullRefreshing = false;
  bool _isSearchPage = false;
  bool _showLyrics = false;
  bool _driveMode = false;
  String _lyricsText = '';
  bool _lyricsLoading = false;
  List<LrcLine> _lrcLines = [];
  String _lyricsSource = '';
  int _lyricsOffsetMs = 0;
  bool get _hasLrc => _lrcLines.isNotEmpty;

  // Dynamic color palette from album art
  Color _dominantColor = MakawColorUtils.defaultNowPlayingBg;
  Color _accentColor = MakawColorUtils.defaultNowPlayingAccent;
  Color _onAccentColor = Colors.white;
  bool _paletteLoading = false;
  int _prevSongId = -1;

  @override
  void initState() {
    super.initState();
    _boundService = ref.read(musicPlayerServiceProvider) ?? MusicPlayerService();
    _service.addListener(_onChange);
    _service.externalStreamResolver = _discover.resolveYouTubeAudio;
    final ctx = _service.playContext;
    if (ctx != null) {
      if (ctx.isDiscover) {
        _echoSubMode = 'discover';
      } else if (ctx.playlistId.startsWith('downloads')) {
        _echoSubMode = 'downloads';
      }
    }
    unawaited(_service.loadLyricsOffsets().then((_) {
      if (!mounted) return;
      final cur = _service.currentSong;
      if (cur != null) {
        final saved = _service.lyricsOffsetForSong(cur.filePath);
        if (saved != _lyricsOffsetMs) {
          setState(() => _lyricsOffsetMs = saved);
        }
      }
    }));
    // Defer the scan past the first build pass — scanAllSongs() fires
    // notifyListeners synchronously, which would setState on the parent
    // (MakawHome) while MusicPlayerWidget's route is still mid-build.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _service.scanAllSongs(force: false);
    });
  }

  @override
  void dispose() {
    if (_service.externalStreamResolver == _discover.resolveYouTubeAudio) {
      _service.externalStreamResolver = null;
    }
    _service.removeListener(_onChange);
    _searchCtrl.dispose();
    super.dispose();
  }

  /// Returns from Now Playing/queue to the tool that owns the current queue
  /// (Discover playlist, Downloads job, user playlist or Library).
  void _openSourceContext() {
    final ctx = _service.playContext;
    _service.setShowNowPlaying(false);
    if (!mounted) return;
    if (ctx == null) return;
    if (ctx.isDiscover) {
      setState(() => _echoSubMode = 'discover');
      return;
    }
    if (ctx.playlistId.startsWith('downloads')) {
      setState(() => _echoSubMode = 'downloads');
      return;
    }
    if (ctx.playlistId.startsWith('user-playlist:') ||
        ctx.playlistId.startsWith('playlist:')) {
      _service.setSelectedTab('Playlists');
    }
    setState(() => _echoSubMode = 'library');
  }

  Widget _sourceContextChip({bool dark = false, bool compact = false}) {
    final ctx = _service.playContext;
    if (ctx == null) return const SizedBox.shrink();
    final fg = dark ? Colors.white : _c.textSecondary;
    final accent = dark ? _accentColor : _c.accentIndigo;
    final icon = ctx.isDiscover
        ? Icons.explore_rounded
        : ctx.playlistId.startsWith('downloads')
            ? Icons.download_done_rounded
            : ctx.playlistId == 'video-audio'
                ? Icons.movie_rounded
                : Icons.queue_music_rounded;
    final label = ctx.sourceLabel.isNotEmpty
        ? '${ctx.sourceLabel} · ${ctx.label}'
        : ctx.label;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: _openSourceContext,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: EdgeInsets.symmetric(
            horizontal: compact ? 8 : 10,
            vertical: compact ? 3 : 5,
          ),
          decoration: BoxDecoration(
            color: accent.withValues(alpha: dark ? 0.16 : 0.10),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: accent.withValues(alpha: 0.35)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: compact ? 12 : 14, color: accent),
              const SizedBox(width: 5),
              Flexible(
                child: Text(
                  'Playing from $label',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: fg,
                    fontSize: compact ? 10.5 : 11.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(width: 3),
              Icon(Icons.chevron_right_rounded,
                  size: compact ? 14 : 16, color: accent),
            ],
          ),
        ),
      ),
    );
  }

  void _onChange() {
    if (mounted) {
      if (_service.currentSong != null && _service.currentSong!.id != _prevSongId) {
        _lyricsText = '';
        _lrcLines = [];
        _lyricsSource = '';
        _lyricsOffsetMs = _service.lyricsOffsetForSong(_service.currentSong!.filePath);
        _updateDominantColor();
        if (_showLyrics) {
          _fetchLyrics(forceOnline: true);
        }
      }
      setState(() {});
    }
  }

  String fmtDur(Duration d) {
    if (d.inSeconds >= 3600) {
      return '${d.inHours}:${(d.inMinutes % 60).toString().padLeft(2, '0')}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';
    }
    return '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';
  }

  String fmtMs(int ms) => fmtDur(Duration(milliseconds: ms));

  // ─── Palette Extraction ─────────────────────────────────────────────────────
  Future<void> _updateDominantColor() async {
    final song = _service.currentSong;
    if (song == null || song.id == _prevSongId || _paletteLoading) return;
    _prevSongId = song.id;
    _paletteLoading = true;
    Color nextBg = MakawColorUtils.defaultNowPlayingBg;
    Color nextAccent = MakawColorUtils.defaultNowPlayingAccent;
    Color nextOnAccent = Colors.white;
    try {
      final bytes = await MediaThumbnailService.instance.getThumbnail(song.filePath, isVideo: false);
      if (bytes != null && bytes.isNotEmpty) {
        final provider = MemoryImage(bytes);
        final palette = await PaletteGenerator.fromImageProvider(
          provider,
          maximumColorCount: 16,
        ).timeout(const Duration(seconds: 3));
        if (palette.dominantColor != null) {
          final normalized = MakawColorUtils.normalizeNowPlayingPalette(
            palette.dominantColor!.color,
          );
          nextBg = normalized.dominantBg;
          nextAccent = normalized.accent;
          nextOnAccent = normalized.onAccent;
        }
      }
    } catch (_) {}
    if (mounted) {
      setState(() {
        _dominantColor = nextBg;
        _accentColor = nextAccent;
        _onAccentColor = nextOnAccent;
      });
    }
    _paletteLoading = false;
  }

  // ─── Lyrics ────────────────────────────────────────────────────────────────
  Future<void> _fetchLyrics({bool forceOnline = false}) async {
    final song = _service.currentSong;
    if (song == null) return;
    setState(() {
      _lyricsLoading = true;
      _lyricsText = '';
      _lrcLines = [];
      _lyricsSource = '';
    });

    final resolved = await LrcStorageService.resolveLyrics(
      songPath: song.filePath,
      title: song.displayTitle,
      artist: song.displayArtist,
      album: song.displayAlbum,
      allowOnline: forceOnline || _service.autoFetchLyrics,
    );
    if (!mounted) return;
    setState(() {
      _lrcLines = resolved.syncedLines;
      _lyricsText = resolved.plainText;
      _lyricsSource = resolved.sourceLabel;
      _lyricsLoading = false;
    });
  }

  Future<void> _openLyricsCreator() async {
    final song = _service.currentSong;
    if (song == null) return;
    final saved = await Navigator.of(context).push<ResolvedLyrics>(
      MaterialPageRoute(
        builder: (_) => LyricsCreatorPage(
          service: _service,
          song: song,
          initialLines: _lrcLines,
          initialPlainText: _lyricsText,
        ),
      ),
    );
    if (!mounted) return;
    if (saved != null) {
      setState(() {
        _lrcLines = saved.syncedLines;
        _lyricsText = saved.plainText;
        _lyricsSource = saved.sourceLabel;
      });
    }
    await _fetchLyrics(forceOnline: false);
  }

  Future<void> _importLrcFile() async {
    final song = _service.currentSong;
    if (song == null) return;
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['lrc', 'txt'],
      );
      final path = result?.files.single.path;
      if (path == null) return;
      final raw = await File(path).readAsString();
      final parsed = LrcStorageService.parseLrc(raw);
      final saved = await LrcStorageService.saveLyricsForSong(
        songPath: song.filePath,
        title: song.displayTitle,
        artist: song.displayArtist,
        album: song.displayAlbum,
        syncedLines: parsed,
        plainText: parsed.isEmpty ? raw : '',
      );
      if (!mounted) return;
      setState(() {
        _lrcLines = parsed;
        _lyricsText = parsed.isEmpty ? raw : '';
        _lyricsSource = 'Imported .lrc';
      });
      _toast('Saved to MakawLyrics (${p.basename(saved)})');
    } catch (e) {
      _toast('Import failed: $e');
    }
  }

  Future<void> _pasteLyricsFromClipboard() async {
    final song = _service.currentSong;
    if (song == null) return;
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final raw = data?.text?.trim() ?? '';
    if (raw.isEmpty) {
      _toast('Clipboard is empty');
      return;
    }
    final parsed = LrcStorageService.parseLrc(raw);
    await LrcStorageService.saveLyricsForSong(
      songPath: song.filePath,
      title: song.displayTitle,
      artist: song.displayArtist,
      album: song.displayAlbum,
      syncedLines: parsed,
      plainText: parsed.isEmpty ? raw : '',
    );
    if (!mounted) return;
    setState(() {
      _lrcLines = parsed;
      _lyricsText = parsed.isEmpty ? raw : '';
      _lyricsSource = parsed.isNotEmpty ? 'Pasted .lrc' : 'Pasted text';
    });
    _toast(parsed.isNotEmpty
        ? 'Imported ${parsed.length} timed lines to MakawLyrics'
        : 'Pasted lyrics — open Studio to add timers');
  }

  Future<void> _openMakawLyricsFolder() async {
    final folder = await LrcStorageService.lyricsFolderPath();
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => FoldersPage(
          initialPath: folder,
          openFile: (path) async => OpenFilex.open(path),
        ),
      ),
    );
  }

  void _expandLyricsFullscreen() {
    final song = _service.currentSong;
    if (song == null) return;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF0A0F1A),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => AnimatedBuilder(
          animation: _service,
          builder: (_, __) => SafeArea(
            child: SizedBox(
              height: MediaQuery.of(ctx).size.height * 0.92,
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                    child: Row(
                      children: [
                        IconButton(
                          icon: const Icon(Icons.keyboard_arrow_down, color: Colors.white),
                          onPressed: () => Navigator.pop(ctx),
                        ),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                song.displayTitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w700),
                              ),
                              Text(
                                song.displayArtist,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(color: Colors.white54, fontSize: 12),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: 'Copy .lrc',
                          icon: const Icon(Icons.copy_all_rounded, color: Colors.white70, size: 20),
                          onPressed: () async {
                            final out = _hasLrc
                                ? LrcStorageService.formatLrc(
                                    lines: _lrcLines,
                                    title: song.displayTitle,
                                    artist: song.displayArtist,
                                    album: song.displayAlbum,
                                  )
                                : _lyricsText;
                            await Clipboard.setData(ClipboardData(text: out));
                            _toast('Copied lyrics to clipboard');
                          },
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: SyncedLyricsView(
                      syncedLines: _lrcLines,
                      plainText: _lyricsText,
                      sourceLabel: _lyricsSource,
                      position: _service.position,
                      accentColor: _accentColor,
                      isLoading: _lyricsLoading,
                      offsetMs: _lyricsOffsetMs,
                      onOffsetChanged: (o) {
                        setState(() => _lyricsOffsetMs = o);
                        final cur = _service.currentSong;
                        if (cur != null) {
                          unawaited(_service.setLyricsOffsetForSong(cur.filePath, o));
                        }
                        setModalState(() {});
                      },
                      onSeekToLine: (d) => _service.seek(d),
                      onOpenCreator: () {
                        Navigator.pop(ctx);
                        _openLyricsCreator();
                      },
                      onSearchOnline: () => _fetchLyrics(forceOnline: true),
                      onImportFile: _importLrcFile,
                      onPasteClipboard: _pasteLyricsFromClipboard,
                      onOpenLyricsFolder: _openMakawLyricsFolder,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  // ─── LRC-aware now-playing body ────────────────────────────────────────────
  Widget _buildLyricsView() {
    return Container(
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.42),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
      ),
      child: SyncedLyricsView(
        syncedLines: _lrcLines,
        plainText: _lyricsText,
        sourceLabel: _lyricsSource,
        position: _service.position,
        accentColor: _accentColor,
        isLoading: _lyricsLoading,
        offsetMs: _lyricsOffsetMs,
        onOffsetChanged: (o) {
          setState(() => _lyricsOffsetMs = o);
          final cur = _service.currentSong;
          if (cur != null) {
            unawaited(_service.setLyricsOffsetForSong(cur.filePath, o));
          }
        },
        onSeekToLine: (d) => _service.seek(d),
        onOpenCreator: _openLyricsCreator,
        onSearchOnline: () => _fetchLyrics(forceOnline: true),
        onImportFile: _importLrcFile,
        onPasteClipboard: _pasteLyricsFromClipboard,
        onOpenLyricsFolder: _openMakawLyricsFolder,
        onExpandFullscreen: _expandLyricsFullscreen,
      ),
    );
  }

  // ─── End lyrics ────────────────────────────────────────────────────────────

  MakawColors get _c => MakawColors.of(context);

  @override
  Widget build(BuildContext context) {
    final showingNowPlaying = _service.showNowPlaying && _service.currentSong != null;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_service.showNowPlaying) {
          _service.setShowNowPlaying(false);
          return;
        }
        if (_isSearchPage) {
          setState(() {
            _isSearchPage = false;
            _searchCtrl.clear();
          });
          return;
        }
        Navigator.of(context).pop();
      },
      child: showingNowPlaying
          ? Theme(
              data: MakawTheme.materialDarkTheme,
              child: Scaffold(
                backgroundColor: const Color(0xFF0F0F1A),
                body: _buildNowPlaying(),
              ),
            )
          : Scaffold(
              backgroundColor: _c.bg,
              body: _isSearchPage
                  ? _buildSearchPage()
                  : Column(
                      children: [
                        _buildHeader(),
                        _buildEchoSubModeBar(),
                        Expanded(
                          child: _echoSubMode == 'discover'
                              ? EchoDiscoverView(
                                  discover: _discover,
                                  music: _service,
                                  onOpenDownloads: () => setState(
                                      () => _echoSubMode = 'downloads'),
                                  onOpenLibrary: () =>
                                      setState(() => _echoSubMode = 'library'),
                                  onOpenQueue: _queueSheet,
                                )
                              : _echoSubMode == 'downloads'
                                  ? EchoDownloadsView(
                                      manager: _discover.manager,
                                      music: _service,
                                      onOpenLibrary: () =>
                                          setState(() => _echoSubMode = 'library'),
                                      onOpenDiscover: () =>
                                          setState(() => _echoSubMode = 'discover'),
                                    )
                                  : _buildTabs(),
                        ),
                        if (_service.hasQueue || _service.currentSong != null) _buildMiniPlayer(),
                        _buildFooter(),
                      ],
                    ),
            ),
    );
  }

  Widget _buildEchoSubModeBar() {
    Widget pill(String key, String label, IconData icon) {
      return Padding(
        padding: const EdgeInsets.only(right: 8),
        child: ChoiceChip(
          label: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 15),
              const SizedBox(width: 5),
              Text(label),
            ],
          ),
          selected: _echoSubMode == key,
          onSelected: (_) => setState(() => _echoSubMode = key),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 2, 14, 8),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            pill('library', 'Library', Icons.library_music_rounded),
            pill('discover', 'Discover & Charts', Icons.explore_rounded),
            pill('downloads', 'Downloads', Icons.download_rounded),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader() {
    final isLandscape = MediaQuery.of(context).orientation == Orientation.landscape;
    return Container(
      padding: EdgeInsets.only(top: MediaQuery.of(context).padding.top + 6, left: 6, right: 8, bottom: 4),
      child: Column(
        children: [
          Row(
            children: [
              IconButton(
                icon: Icon(Icons.arrow_back_rounded, color: _c.textPrimary, size: 22),
                onPressed: () {
                  if (_service.showNowPlaying) {
                    _service.setShowNowPlaying(false);
                    return;
                  }
                  if (_isSearchPage) {
                    setState(() {
                      _isSearchPage = false;
                      _searchCtrl.clear();
                    });
                    return;
                  }
                  Navigator.of(context).pop();
                },
              ),
              Container(
                padding: const EdgeInsets.all(7),
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [Color(0xFF6366F1), Color(0xFF8B5CF6)],
                  ),
                  borderRadius: BorderRadius.circular(10),
                  boxShadow: [
                    BoxShadow(
                      color: const Color(0xFF6366F1).withValues(alpha: 0.35),
                      blurRadius: 8,
                      offset: const Offset(0, 2),
                    ),
                  ],
                ),
                child: const Icon(Icons.music_note_rounded, color: Colors.white, size: 16),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      MakawBrand.music,
                      style: TextStyle(
                        color: _c.textPrimary,
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.3,
                      ),
                    ),
                    Text(
                      'Makaw Music',
                      style: TextStyle(
                        color: _c.textMuted,
                        fontSize: 10.5,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
              if (isLandscape)
                SizedBox(
                  width: 220,
                  child: Padding(
                    padding: const EdgeInsets.only(left: 8),
                    child: TextField(
                      controller: _searchCtrl,
                      readOnly: true,
                      onTap: () => setState(() => _isSearchPage = true),
                      style: TextStyle(color: _c.textPrimary, fontSize: 13),
                      decoration: InputDecoration(
                        hintText: 'Search songs, albums...',
                        hintStyle: TextStyle(color: _c.textMuted),
                        prefixIcon: Icon(Icons.search_rounded, color: _c.textMuted, size: 19),
                        suffixIcon: _searchCtrl.text.isNotEmpty
                            ? IconButton(
                                icon: Icon(Icons.clear, color: _c.textMuted, size: 18),
                                onPressed: () { _searchCtrl.clear(); setState(() {}); })
                            : null,
                        filled: true,
                        fillColor: _c.surfaceAlt,
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(22), borderSide: BorderSide(color: _c.divider)),
                        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(22), borderSide: BorderSide(color: _c.divider)),
                        contentPadding: const EdgeInsets.symmetric(vertical: 8),
                      ),
                    ),
                  ),
                ),
              IconButton(
                icon: Icon(Icons.checklist_rounded, color: _c.accent, size: 21),
                tooltip: 'Select songs',
                onPressed: _enterSelectMode,
              ),
              IconButton(
                icon: Icon(Icons.refresh_rounded, color: _c.accent, size: 21),
                tooltip: 'Rescan media',
                onPressed: () => _service.scanAllSongs(force: true),
              ),
              PopupMenuButton<String>(
                icon: Icon(Icons.more_vert_rounded, color: _c.accent, size: 21),
                color: _c.popupBg,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: BorderSide(color: _c.borderStrong)),
                onSelected: (v) {
                  if (v == 'select') _enterSelectMode();
                  else if (v == 'scan') _service.scanAllSongs(force: true);
                  else if (v == 'settings') _openMusicSettings();
                },
                itemBuilder: (_) => [
                  PopupMenuItem(value: 'select', child: ListTile(title: Text('Select songs', style: TextStyle(color: _c.textPrimary, fontSize: 13)), leading: Icon(Icons.checklist_rounded, color: _c.accent))),
                  PopupMenuItem(value: 'scan', child: ListTile(title: Text('Refresh Library', style: TextStyle(color: _c.textPrimary, fontSize: 13)), leading: Icon(Icons.refresh_rounded, color: _c.accent))),
                  PopupMenuItem(value: 'settings', child: ListTile(title: Text('Echo (Music) Settings', style: TextStyle(color: _c.textPrimary, fontSize: 13)), leading: Icon(Icons.settings_rounded, color: _c.accent))),
                ],
              ),
            ],
          ),
          if (!isLandscape)
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 4, 10, 6),
              child: TextField(
                controller: _searchCtrl,
                readOnly: true,
                onTap: () => setState(() => _isSearchPage = true),
                style: TextStyle(color: _c.textPrimary, fontSize: 13),
                decoration: InputDecoration(
                  hintText: 'Search songs, playlists, artists...',
                  hintStyle: TextStyle(color: _c.textSubtle, fontSize: 13),
                  prefixIcon: Icon(Icons.search_rounded, color: _c.accent, size: 20),
                  suffixIcon: _searchCtrl.text.isNotEmpty
                      ? IconButton(
                          icon: Icon(Icons.clear, color: _c.textMuted, size: 18),
                          onPressed: () { _searchCtrl.clear(); setState(() {}); })
                      : null,
                  filled: true,
                  fillColor: _c.surfaceAlt,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide(color: _c.divider)),
                  enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide(color: _c.divider)),
                  contentPadding: const EdgeInsets.symmetric(vertical: 9),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildSearchPage() {
    final query = _searchCtrl.text.toLowerCase();
    final results = _service.allSongs.where((s) =>
        s.displayTitle.toLowerCase().contains(query) ||
        s.displayArtist.toLowerCase().contains(query)).toList();
    return SafeArea(
      child: Column(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
            child: Row(
              children: [
                IconButton(
                  icon: Icon(Icons.arrow_back_rounded, color: _c.textPrimary),
                  onPressed: () { _searchCtrl.clear(); setState(() => _isSearchPage = false); },
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: TextField(
                    controller: _searchCtrl,
                    autofocus: true,
                    onChanged: (_) => setState(() {}),
                    style: TextStyle(color: _c.textPrimary, fontSize: 14),
                    decoration: InputDecoration(
                      hintText: 'Search songs, artists, albums...',
                      hintStyle: TextStyle(color: _c.textSubtle),
                      prefixIcon: Icon(Icons.search_rounded, color: _c.accent, size: 20),
                      filled: true,
                      fillColor: _c.surfaceAlt,
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide(color: _c.divider)),
                      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide(color: _c.divider)),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (_selectMode) _selectBar(results),
          Expanded(
            child: query.isEmpty
                ? Center(child: Text('Type to search your music library', style: TextStyle(color: _c.textSubtle)))
                : ListView.builder(
                    itemCount: results.length,
                    itemBuilder: (_, i) => _songItem(results[i], i, results),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildTabs() {
    final search = _searchCtrl.text.toLowerCase();
    return DefaultTabController(
      length: 5,
      initialIndex: ['Songs', 'Playlists', 'Folders', 'Albums', 'Artists'].indexOf(_service.selectedTab).clamp(0, 4),
      child: Column(
        children: [
          Container(
            margin: const EdgeInsets.fromLTRB(12, 2, 12, 6),
            height: 38,
            decoration: BoxDecoration(
              color: _c.surfaceAlt,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: _c.divider, width: 1),
            ),
            child: TabBar(
              onTap: (i) => _service.setSelectedTab(['Songs', 'Playlists', 'Folders', 'Albums', 'Artists'][i]),
              indicator: BoxDecoration(
                borderRadius: BorderRadius.circular(16),
                gradient: const LinearGradient(
                  colors: [Color(0xFF6366F1), Color(0xFF8B5CF6)],
                ),
                boxShadow: [
                  BoxShadow(
                    color: const Color(0xFF6366F1).withValues(alpha: 0.35),
                    blurRadius: 8,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
              indicatorSize: TabBarIndicatorSize.tab,
              dividerColor: Colors.transparent,
              labelColor: Colors.white,
              unselectedLabelColor: _c.textMuted,
              labelStyle: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.bold),
              unselectedLabelStyle: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500),
              isScrollable: true,
              tabAlignment: TabAlignment.start,
              padding: const EdgeInsets.all(3),
              labelPadding: const EdgeInsets.symmetric(horizontal: 15),
              tabs: const [
                Tab(text: 'Songs'), Tab(text: 'Playlists'), Tab(text: 'Folders'),
                Tab(text: 'Albums'), Tab(text: 'Artists'),
              ],
            ),
          ),
          Expanded(
            child: TabBarView(
              children: [
                _songsTab(search), _playlistsTab(search), _groupTab(search, 'folders'),
                _groupTab(search, 'albums'), _groupTab(search, 'artists'),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ---------- Songs Tab ----------
  Widget _songsTab(String search) {
    final songs = search.isEmpty
        ? _service.allSongs
        : _service.allSongs.where((s) =>
            s.displayTitle.toLowerCase().contains(search) ||
            s.displayArtist.toLowerCase().contains(search)).toList();

    if (_service.isScanning && _service.allSongs.isEmpty) {
      return const Center(child: CircularProgressIndicator(color: Color(0xFF818CF8)));
    }
    if (songs.isEmpty) {
      return RefreshIndicator(
        color: _c.accent,
        backgroundColor: _c.surface,
        onRefresh: _handlePullRefresh,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          children: [
            SizedBox(
              height: 300,
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.music_note, color: _c.textMuted, size: 48),
                    const SizedBox(height: 12),
                    Text(_service.scanError.isNotEmpty ? _service.scanError : 'No songs found',
                        style: TextStyle(color: _c.textMuted)),
                  ],
                ),
              ),
            ),
          ],
        ),
      );
    }

    final isLandscape = MediaQuery.of(context).orientation == Orientation.landscape;
    final listView = Expanded(
      child: RefreshIndicator(
        color: _c.accent,
        backgroundColor: _c.surface,
        onRefresh: _handlePullRefresh,
        child: ListView.builder(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.only(bottom: 8),
          itemCount: songs.length,
          itemBuilder: (_, i) => _songItem(songs[i], i, songs),
        ),
      ),
    );

    if (isLandscape) {
      final navBottom = MediaQuery.of(context).padding.bottom;
      return Stack(
        children: [
          Column(
            children: [
              if (_service.isScanning && !_isPullRefreshing && songs.isNotEmpty)
                const LinearProgressIndicator(
                  minHeight: 2,
                  color: Color(0xFF818CF8),
                  backgroundColor: Colors.transparent,
                ),
              if (_selectMode) _selectBar(songs),
              listView,
            ],
          ),
          if (!_selectMode)
            Positioned(
              bottom: 16 + navBottom, right: 80,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  FloatingActionButton(
                    heroTag: 'play_land',
                    onPressed: songs.isEmpty ? null : () => _service.playSong(0, fromList: songs),
                    backgroundColor: _c.accent,
                    child: const Icon(Icons.play_arrow, color: Colors.white),
                  ),
                  const SizedBox(width: 8),
                  FloatingActionButton(
                    heroTag: 'shuffle_land',
                    onPressed: songs.isEmpty ? null : () => _service.playShuffled(songs),
                    backgroundColor: _c.surfaceHigh,
                    child: Icon(Icons.shuffle, color: _c.accent),
                  ),
                ],
              ),
            ),
        ],
      );
    }

    return Column(
      children: [
        if (_service.isScanning && !_isPullRefreshing && songs.isNotEmpty)
          const LinearProgressIndicator(
            minHeight: 2,
            color: Color(0xFF818CF8),
            backgroundColor: Colors.transparent,
          ),
        if (_selectMode) _selectBar(songs),
        _toolBar(songs),
        listView,
      ],
    );
  }

  Widget _toolBar(List<SongInfo> songs) {
    int totalMs = 0;
    for (final s in songs) {
      totalMs += s.duration;
    }
    final totalDurStr = fmtMs(totalMs);

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: _c.surfaceAlt,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _c.divider, width: 1),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(5),
                decoration: BoxDecoration(
                  color: const Color(0xFF6366F1).withValues(alpha: 0.16),
                  shape: BoxShape.circle,
                ),
                child: Icon(Icons.music_note_rounded, color: _c.accent, size: 15),
              ),
              const SizedBox(width: 8),
              Text(
                '${songs.length} Tracks',
                style: TextStyle(color: _c.textPrimary, fontSize: 13, fontWeight: FontWeight.bold),
              ),
              if (songs.isNotEmpty) ...[
                Text(
                  '  \u2022  $totalDurStr',
                  style: TextStyle(color: _c.textMuted, fontSize: 12),
                ),
              ],
              const Spacer(),
              _sortBtn(),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 38,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        colors: [Color(0xFF6366F1), Color(0xFF8B5CF6)],
                      ),
                      borderRadius: BorderRadius.circular(20),
                      boxShadow: [
                        BoxShadow(
                          color: const Color(0xFF6366F1).withValues(alpha: 0.35),
                          blurRadius: 8,
                          offset: const Offset(0, 2),
                        ),
                      ],
                    ),
                    child: ElevatedButton.icon(
                      onPressed: songs.isEmpty ? null : () => _service.playSong(0, fromList: songs),
                      icon: const Icon(Icons.play_arrow_rounded, size: 20, color: Colors.white),
                      label: const Text('Play All', style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold)),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.transparent,
                        shadowColor: Colors.transparent,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: SizedBox(
                  height: 38,
                  child: OutlinedButton.icon(
                    onPressed: songs.isEmpty ? null : () => _service.playShuffled(songs),
                    icon: Icon(Icons.shuffle_rounded, size: 18, color: _c.accent),
                    label: Text('Shuffle', style: TextStyle(color: _c.accent, fontSize: 13, fontWeight: FontWeight.w600)),
                    style: OutlinedButton.styleFrom(
                      side: BorderSide(color: _c.borderStrong, width: 1),
                      backgroundColor: _c.surface,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _sortBtn() {
    String label;
    switch (_service.sortMode) {
      case 'name': label = 'A-Z'; break;
      case 'name_desc': label = 'Z-A'; break;
      case 'date': label = 'Date'; break;
      case 'duration': label = 'Length'; break;
      case 'size': label = 'Size'; break;
      default: label = 'A-Z';
    }
    return PopupMenuButton<String>(
      onSelected: (v) => _service.setSortMode(v),
      color: _c.popupBg,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: BorderSide(color: _c.borderStrong)),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4.5),
        decoration: BoxDecoration(
          color: _c.surface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: _c.borderStrong, width: 1),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.sort_rounded, color: _c.accent, size: 14),
            const SizedBox(width: 4),
            Text(label, style: TextStyle(color: _c.accent, fontSize: 11, fontWeight: FontWeight.bold)),
          ],
        ),
      ),
      itemBuilder: (_) => [
        PopupMenuItem(value: 'name', child: Text('Name (A-Z)', style: TextStyle(color: _c.textPrimary, fontSize: 13))),
        PopupMenuItem(value: 'name_desc', child: Text('Name (Z-A)', style: TextStyle(color: _c.textPrimary, fontSize: 13))),
        PopupMenuItem(value: 'date', child: Text('Date Added', style: TextStyle(color: _c.textPrimary, fontSize: 13))),
        PopupMenuItem(value: 'duration', child: Text('Length', style: TextStyle(color: _c.textPrimary, fontSize: 13))),
        PopupMenuItem(value: 'size', child: Text('Size', style: TextStyle(color: _c.textPrimary, fontSize: 13))),
      ],
    );
  }

  Widget _selectBar(List<SongInfo> songs) {
    final selected = songs.where((s) => _selectedIds.contains(s.id)).toList();
    final hasSel = selected.isNotEmpty;
    final allSelected = songs.isNotEmpty && selected.length == songs.length;
    return SelectionActionBar(
      title: '${selected.length} selected',
      subtitle: selected.length < songs.length ? 'of ${songs.length} shown' : null,
      onClose: _exitSelectMode,
      selectAllLabel: allSelected ? 'Deselect all' : 'Select all',
      onSelectAll: songs.isEmpty
          ? null
          : () => setState(() {
                if (allSelected) {
                  _selectedIds.removeAll(songs.map((s) => s.id));
                } else {
                  _selectedIds.addAll(songs.map((s) => s.id));
                }
              }),
      actions: [
        SelectionAction(
          label: 'Play next',
          icon: Icons.playlist_play_rounded,
          tooltip: 'Play next',
          onTap: hasSel
              ? () {
                  for (final s in selected.reversed) {
                    _service.playNext(s);
                  }
                  _exitSelectMode();
                }
              : null,
        ),
        SelectionAction(
          label: 'Queue',
          icon: Icons.playlist_add_rounded,
          tooltip: 'Add to queue',
          onTap: hasSel
              ? () {
                  for (final s in selected) {
                    _service.addToQueue(s);
                  }
                  _exitSelectMode();
                }
              : null,
        ),
        SelectionAction(
          label: 'Playlist',
          icon: Icons.playlist_add_check_rounded,
          tooltip: 'Add to playlist',
          onTap: hasSel
              ? () {
                  _addToPlaylistSheet(selected.map((s) => s.id).toList());
                  _exitSelectMode();
                }
              : null,
        ),
        SelectionAction(
          label: 'Share',
          icon: Icons.share_rounded,
          tooltip: 'Share selected',
          onTap: hasSel
              ? () {
                  final paths = selected.map((s) => s.filePath).toList();
                  _exitSelectMode();
                  BatchShareService.showSheet(
                    context,
                    paths: paths,
                    zipPrefix: 'makaw_music',
                  );
                }
              : null,
        ),
        SelectionAction(
          label: 'Delete',
          icon: Icons.delete_outline_rounded,
          tooltip: 'Delete selected',
          danger: true,
          filled: true,
          onTap: hasSel ? () => _deleteSelected(songs) : null,
        ),
      ],
    );
  }

  Future<void> _handlePullRefresh() async {
    if (_isPullRefreshing) return;
    setState(() => _isPullRefreshing = true);
    try {
      await _service.scanAllSongs(force: true);
    } finally {
      if (mounted) setState(() => _isPullRefreshing = false);
    }
  }

  Future<TrashUndoOutcome> _restoreTrashedSongs(List<String> trashIds) async {
    final restored = await _trash.restoreFromTrash(trashIds);
    await _service.scanAllSongs(force: true);
    return TrashUndoOutcome(
      restored.summaryMessage,
      failed: restored.hasFailures,
    );
  }

  void _deleteSelected(List<SongInfo> songs) {
    final targets = songs.where((s) => _selectedIds.contains(s.id)).toList();
    if (targets.isEmpty) return;
    showDialog(
      context: context,
      builder: (ctx) {
        final dc = MakawColors.of(ctx);
        return AlertDialog(
          backgroundColor: dc.popupBg,
          title: Text(
            'Remove ${targets.length} selected track${targets.length == 1 ? '' : 's'}?',
            style: TextStyle(color: dc.textPrimary),
          ),
          content: Text(
            'Move selected audio files to Makaw Trash (recoverable) or delete permanently from device storage?',
            style: TextStyle(color: dc.textSecondary, fontSize: 13),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            TextButton(
              onPressed: () async {
                Navigator.pop(ctx);
                final res = await FileActionService.deleteItems(
                  targets.map((s) => s.filePath).toList(),
                  permanent: true,
                  originWorkspace: 'music',
                  trashService: _trash,
                );
                final removedPaths = res.results
                    .where((r) => r.success)
                    .map((r) => r.sourcePath)
                    .toList();
                if (removedPaths.isNotEmpty) {
                  _service.removeSongsByPaths(removedPaths);
                }
                if (!mounted) return;
                _exitSelectMode();
                _toast(res.summaryMessage);
                await _service.scanAllSongs(force: true);
              },
              child: const Text('Delete Forever', style: TextStyle(color: Colors.redAccent)),
            ),
            TextButton(
              onPressed: () async {
                Navigator.pop(ctx);
                final res = await FileActionService.deleteItems(
                  targets.map((s) => s.filePath).toList(),
                  permanent: false,
                  originWorkspace: 'music',
                  trashService: _trash,
                );
                final removedPaths = res.results
                    .where((r) => r.success)
                    .map((r) => r.sourcePath)
                    .toList();
                if (removedPaths.isNotEmpty) {
                  _service.removeSongsByPaths(removedPaths);
                }
                if (!mounted) return;
                _exitSelectMode();
                await _service.scanAllSongs(force: true);
                if (!mounted) return;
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
              child: Text('Move to Trash', style: TextStyle(color: dc.accent, fontWeight: FontWeight.w700)),
            ),
          ],
        );
      },
    );
  }

  Widget _songItem(SongInfo song, int index, List<SongInfo>? list) {
    final isCurrent = _service.currentSong?.id == song.id;
    final isPlaying = isCurrent && _service.isPlaying;
    final isFav = _service.isFavorite(song.id);
    final isSel = _selectedIds.contains(song.id);
    final isNew = _service.isNewSong(song);
    _service.markSongSighted(song.filePath);

    return Dismissible(
      key: ValueKey('music_song_${song.filePath}_$index'),
      direction: _selectMode ? DismissDirection.none : DismissDirection.startToEnd,
      background: Container(
        margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 2.5),
        padding: const EdgeInsets.symmetric(horizontal: 18),
        decoration: BoxDecoration(
          color: _c.accent.withValues(alpha: 0.18),
          borderRadius: BorderRadius.circular(12),
        ),
        alignment: Alignment.centerLeft,
        child: Row(
          children: [
            Icon(Icons.playlist_play_rounded, color: _c.accent, size: 22),
            const SizedBox(width: 8),
            Text(
              'Play Next',
              style: TextStyle(
                color: _c.accent,
                fontWeight: FontWeight.w700,
                fontSize: 13,
              ),
            ),
          ],
        ),
      ),
      confirmDismiss: (_) async {
        _service.playNext(song);
        _toast('Queued next: ${song.displayTitle}');
        return false;
      },
      child: Container(
      margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 2.5),
      decoration: BoxDecoration(
        color: isSel
            ? const Color(0xFF818CF8).withValues(alpha: 0.16)
            : (isCurrent
                ? const Color(0xFF6366F1).withValues(alpha: 0.10)
                : _c.surfaceAlt),
        border: Border.all(
          color: isCurrent
              ? const Color(0xFF6366F1).withValues(alpha: 0.65)
              : (isSel ? const Color(0xFF818CF8) : _c.divider),
          width: isCurrent ? 1.2 : 0.8,
        ),
        borderRadius: BorderRadius.circular(12),
        boxShadow: isCurrent
            ? [
                BoxShadow(
                  color: const Color(0xFF6366F1).withValues(alpha: 0.15),
                  blurRadius: 10,
                  offset: const Offset(0, 2),
                ),
              ]
            : null,
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () {
            if (_selectMode) {
              setState(() {
                if (_selectedIds.contains(song.id)) { _selectedIds.remove(song.id); if (_selectedIds.isEmpty) _selectMode = false; }
                else { _selectedIds.add(song.id); }
              });
            } else {
              _service.playSong(index, fromList: list);
            }
          },
          onLongPress: () => setState(() { _selectMode = true; _selectedIds.add(song.id); }),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: Row(
              children: [
                Stack(
                  alignment: Alignment.center,
                  children: [
                    _thumb(song.filePath, song.artworkUrl),
                    if (isCurrent)
                      Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          color: Colors.black54,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Center(
                          child: MusicVisualizerBars(
                            isPlaying: isPlaying,
                            height: 16,
                            barWidth: 2.5,
                            color: const Color(0xFF818CF8),
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              song.displayTitle,
                              style: TextStyle(
                                color: isCurrent ? _c.accent : _c.textPrimary,
                                fontWeight: isCurrent ? FontWeight.bold : FontWeight.w600,
                                fontSize: 13.5,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (song.formatBadge.isNotEmpty) ...[
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                              decoration: BoxDecoration(
                                color: song.isLossless
                                    ? const Color(0xFF06B6D4).withValues(alpha: 0.18)
                                    : (_service.hasMultipleFormats(song)
                                        ? const Color(0xFFF59E0B).withValues(alpha: 0.22)
                                        : const Color(0xFF6366F1).withValues(alpha: 0.14)),
                                borderRadius: BorderRadius.circular(4),
                                border: Border.all(
                                  color: song.isLossless
                                      ? const Color(0xFF06B6D4)
                                      : (_service.hasMultipleFormats(song)
                                          ? const Color(0xFFF59E0B)
                                          : const Color(0xFF6366F1).withValues(alpha: 0.6)),
                                  width: 0.8,
                                ),
                              ),
                              child: Text(
                                song.formatBadge,
                                style: TextStyle(
                                  color: song.isLossless
                                      ? const Color(0xFF06B6D4)
                                      : (_service.hasMultipleFormats(song)
                                          ? const Color(0xFFF59E0B)
                                          : const Color(0xFF818CF8)),
                                  fontSize: 9,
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
                              child: const Text('NEW', style: TextStyle(color: Color(0xFF10B981), fontSize: 8.5, fontWeight: FontWeight.bold, letterSpacing: 0.5)),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 3),
                      Text(
                        '${song.displayArtist}  \u2022  ${fmtMs(song.duration)}',
                        style: TextStyle(
                          color: isCurrent ? _c.accent.withValues(alpha: 0.85) : _c.textMuted,
                          fontSize: 11.5,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  icon: Icon(
                    isFav ? Icons.favorite_rounded : Icons.favorite_outline_rounded,
                    color: isFav ? const Color(0xFFEF4444) : _c.textSubtle,
                    size: 19,
                  ),
                  onPressed: () {
                    _service.toggleFavorite(song.id);
                    _toast(isFav ? 'Removed from Favourites' : 'Added to Favourites');
                  },
                ),
                _songMenu(song, list),
              ],
            ),
          ),
        ),
      ),
    ),
    );
  }

  Widget _thumb([String? filePath, String? artworkUrl]) {
    if ((filePath != null && filePath.isNotEmpty) ||
        (artworkUrl != null && artworkUrl.isNotEmpty)) {
      return MediaArtworkWidget(
        filePath: filePath ?? '',
        artworkUrl: artworkUrl,
        isVideo: false,
        width: 44,
        height: 44,
        borderRadius: BorderRadius.circular(8),
        fallbackColor: _c.surface,
        iconColor: _c.accent,
      );
    }
    return Container(
      width: 44, height: 44,
      decoration: BoxDecoration(color: _c.surface, borderRadius: BorderRadius.circular(8)),
      child: Icon(Icons.music_note_rounded, color: _c.accent, size: 22),
    );
  }

  Widget _songMenu(SongInfo song, List<SongInfo>? list) {
    return PopupMenuButton<String>(
      icon: Icon(Icons.more_vert, color: _c.textMuted, size: 18),
      color: _c.popupBg,
      onSelected: (v) {
        if (v == 'play') _service.playSongInfo(song);
        else if (v == 'play_next') _service.playNext(song);
        else if (v == 'add_queue') _service.addToQueue(song);
        else if (v == 'add_playlist') _addToPlaylistSheet([song.id]);
        else if (v == 'edit_tags') _showEditTagsDialog(song);
        else if (v == 'rename') _renameDialog(song);
        else if (v == 'copy') _copyOrMoveSong(song, move: false);
        else if (v == 'move') _copyOrMoveSong(song, move: true);
        else if (v == 'share') _shareSong(song);
        else if (v == 'delete') _deleteSong(song);
      },
      itemBuilder: (_) => [
        const PopupMenuItem(value: 'play', child: Text('Play')),
        const PopupMenuItem(value: 'play_next', child: Text('Play Next')),
        const PopupMenuItem(value: 'add_queue', child: Text('Add to Queue')),
        const PopupMenuItem(value: 'add_playlist', child: Text('Add to Playlist')),
        const PopupMenuItem(value: 'edit_tags', child: Text('Edit Tags')),
        const PopupMenuItem(value: 'rename', child: Text('Rename File')),
        const PopupMenuItem(value: 'copy', child: Text('Copy to…')),
        const PopupMenuItem(value: 'move', child: Text('Move to…')),
        const PopupMenuItem(value: 'share', child: Text('Share')),
        const PopupMenuItem(value: 'delete', child: Text('Move to Trash / Delete', style: TextStyle(color: Colors.redAccent))),
      ],
    );
  }

  Future<void> _showEditTagsDialog(SongInfo song) async {
    final saved = _service.tagOverrideForSong(song.filePath) ??
        AudioTagEditorService.readMp3Id3Tags(File(song.filePath));
    final titleCtrl = TextEditingController(
      text: (saved?.title.isNotEmpty == true) ? saved!.title : song.displayTitle,
    );
    final artistCtrl = TextEditingController(
      text: (saved?.artist.isNotEmpty == true) ? saved!.artist : song.artist,
    );
    final albumCtrl = TextEditingController(
      text: (saved?.album.isNotEmpty == true) ? saved!.album : song.album,
    );
    final yearCtrl = TextEditingController(text: saved?.year ?? '');
    final genreCtrl = TextEditingController(text: saved?.genre ?? '');
    final trackCtrl = TextEditingController(text: saved?.trackNumber ?? '');

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dCtx) => AlertDialog(
        backgroundColor: _c.surface,
        title: Text('Edit Track Metadata', style: TextStyle(color: _c.textPrimary, fontSize: 16)),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: titleCtrl,
                style: TextStyle(color: _c.textPrimary),
                decoration: const InputDecoration(labelText: 'Title'),
              ),
              TextField(
                controller: artistCtrl,
                style: TextStyle(color: _c.textPrimary),
                decoration: const InputDecoration(labelText: 'Artist'),
              ),
              TextField(
                controller: albumCtrl,
                style: TextStyle(color: _c.textPrimary),
                decoration: const InputDecoration(labelText: 'Album'),
              ),
              TextField(
                controller: yearCtrl,
                keyboardType: TextInputType.number,
                style: TextStyle(color: _c.textPrimary),
                decoration: const InputDecoration(labelText: 'Year'),
              ),
              TextField(
                controller: genreCtrl,
                style: TextStyle(color: _c.textPrimary),
                decoration: const InputDecoration(labelText: 'Genre'),
              ),
              TextField(
                controller: trackCtrl,
                keyboardType: TextInputType.number,
                style: TextStyle(color: _c.textPrimary),
                decoration: const InputDecoration(labelText: 'Track #'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dCtx, false),
            child: Text('Cancel', style: TextStyle(color: _c.textMuted)),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dCtx, true),
            child: const Text('Save Tags'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final updated = await _service.updateSongTags(
      song,
      title: titleCtrl.text,
      artist: artistCtrl.text,
      album: albumCtrl.text,
      year: yearCtrl.text,
      genre: genreCtrl.text,
      trackNumber: trackCtrl.text,
    );
    if (!mounted) return;
    _toast(updated != null ? 'Updated metadata for ${updated.displayTitle}' : 'Unable to edit protected track');
  }

  Future<void> _shareSong(SongInfo song) async {
    try {
      if (!File(song.filePath).existsSync()) {
        _toast('Audio file not found');
        return;
      }
      await Share.shareXFiles([XFile(song.filePath)], text: song.displayTitle);
    } catch (_) {
      _toast('Could not share track');
    }
  }

  Future<void> _copyOrMoveSong(SongInfo song, {required bool move}) async {
    final dest = await MakawFolderPicker.pickDirectory(
      context,
      title: move ? 'Move track to…' : 'Copy track to…',
      initialPath: p.dirname(song.filePath),
    );
    if (dest == null || dest.isEmpty || !mounted) return;
    final res = move
        ? await FileActionService.moveItems([song.filePath], dest)
        : await FileActionService.copyItems([song.filePath], dest);
    if (move) {
      for (final r in res.results) {
        if (r.success && (r.destinationPath ?? '').isNotEmpty) {
          _service.remapSongPath(r.sourcePath, r.destinationPath!);
        }
      }
    }
    if (!mounted) return;
    _toast(res.summaryMessage);
    if (res.succeeded > 0) {
      await _service.scanAllSongs(force: true);
    }
  }

  void _deleteSong(SongInfo song) {
    showDialog(
      context: context,
      builder: (ctx) {
        final dc = MakawColors.of(ctx);
        return AlertDialog(
          backgroundColor: dc.popupBg,
          title: Text('Remove track?', style: TextStyle(color: dc.textPrimary)),
          content: Text(
            'Move "${song.displayTitle}" to Makaw Trash (recoverable) or delete it permanently from device storage?',
            style: TextStyle(color: dc.textSecondary, fontSize: 13),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            TextButton(
              onPressed: () async {
                Navigator.pop(ctx);
                final res = await FileActionService.deleteItems(
                  [song.filePath],
                  permanent: true,
                  originWorkspace: 'music',
                );
                if (res.succeeded > 0) {
                  _service.removeSongsByPaths([song.filePath]);
                }
                if (!mounted) return;
                _toast(res.summaryMessage);
                await _service.scanAllSongs(force: true);
              },
              child: const Text('Delete Forever', style: TextStyle(color: Colors.redAccent)),
            ),
            TextButton(
              onPressed: () async {
                Navigator.pop(ctx);
                final res = await FileActionService.deleteItems(
                  [song.filePath],
                  permanent: false,
                  originWorkspace: 'music',
                );
                if (res.succeeded > 0) {
                  _service.removeSongsByPaths([song.filePath]);
                }
                if (!mounted) return;
                _toast(res.summaryMessage);
                await _service.scanAllSongs(force: true);
              },
              child: Text('Move to Trash', style: TextStyle(color: dc.accent, fontWeight: FontWeight.w700)),
            ),
          ],
        );
      },
    );
  }

  // ---------- Playlists Tab ----------
  Widget _playlistsTab(String search) {
    final q = search.trim().toLowerCase();
    final lists = q.isEmpty
        ? _service.playlists
        : _service.playlists.where((p) => p.name.toLowerCase().contains(q)).toList();
    final smartMixes = q.isEmpty
        ? _service.smartMixes
        : _service.smartMixes
            .where((m) =>
                m.title.toLowerCase().contains(q) ||
                m.subtitle.toLowerCase().contains(q))
            .toList();

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          child: Row(
            children: [
              Text(
                '${lists.length + 1} Playlists',
                style: TextStyle(color: _c.textMuted, fontSize: 13, fontWeight: FontWeight.bold),
              ),
              const Spacer(),
              ElevatedButton.icon(
                onPressed: _newPlaylistDialog,
                icon: const Icon(Icons.add_rounded, size: 16, color: Colors.white),
                label: const Text('New Playlist', style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold)),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF6366F1),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  visualDensity: VisualDensity.compact,
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.only(bottom: 12),
            children: [
              Container(
                margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 3.5),
                decoration: BoxDecoration(
                  color: _c.surfaceAlt,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: _c.divider, width: 0.8),
                ),
                child: Material(
                  type: MaterialType.transparency,
                  borderRadius: BorderRadius.circular(12),
                  clipBehavior: Clip.antiAlias,
                  child: ListTile(
                  leading: Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        colors: [Color(0xFFEC4899), Color(0xFF8B5CF6)],
                      ),
                      borderRadius: BorderRadius.circular(10),
                      boxShadow: [
                        BoxShadow(
                          color: const Color(0xFFEC4899).withValues(alpha: 0.3),
                          blurRadius: 8,
                          offset: const Offset(0, 2),
                        ),
                      ],
                    ),
                    child: const Icon(Icons.favorite_rounded, color: Colors.white, size: 22),
                  ),
                  title: Text('Favourites', style: TextStyle(color: _c.textPrimary, fontSize: 14, fontWeight: FontWeight.bold)),
                  subtitle: Text('${_service.favorites.length} tracks', style: TextStyle(color: _c.textMuted, fontSize: 12)),
                  trailing: PopupMenuButton<String>(
                    icon: Icon(Icons.more_vert_rounded, color: _c.textMuted, size: 18),
                    color: _c.popupBg,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: BorderSide(color: _c.borderStrong)),
                    onSelected: (v) {
                      if (v == 'open') {
                        GlobalPlayerState.instance.pushToolRoute('playlist');
                        Navigator.push(context, MaterialPageRoute(builder: (_) => MusicPlaylistPage(
                          service: _service, playlistName: 'Favourites',
                        ))).then((_) {
                          GlobalPlayerState.instance.popToolRoute('playlist');
                        });
                      } else if (v == 'play' && _service.favorites.isNotEmpty) {
                        _service.playSong(0, fromList: _service.favorites);
                      }
                    },
                    itemBuilder: (_) => [
                      PopupMenuItem(value: 'open', child: Text('Open', style: TextStyle(color: _c.textPrimary))),
                      PopupMenuItem(value: 'play', child: Text('Play', style: TextStyle(color: _c.textPrimary))),
                    ],
                  ),
                  onTap: () {
                    GlobalPlayerState.instance.pushToolRoute('playlist');
                    Navigator.push(context, MaterialPageRoute(builder: (_) => MusicPlaylistPage(
                      service: _service, playlistName: 'Favourites',
                    ))).then((_) {
                      GlobalPlayerState.instance.popToolRoute('playlist');
                    });
                  },
                  ),
                ),
              ),
              if (smartMixes.isNotEmpty) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 12, 14, 6),
                  child: Row(
                    children: [
                      Icon(Icons.auto_awesome_rounded, size: 15, color: _c.accent),
                      const SizedBox(width: 6),
                      Text(
                        'Smart Mixes',
                        style: TextStyle(
                          color: _c.textSecondary,
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.4,
                        ),
                      ),
                    ],
                  ),
                ),
                ...smartMixes.map((mix) => _smartMixTile(mix)),
              ],
              ...lists.map((pl) {
                final s = _service.getPlaylistSongs(pl.name);
                return Container(
                  margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 3.5),
                  decoration: BoxDecoration(
                    color: _c.surfaceAlt,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: _c.divider, width: 0.8),
                  ),
                  child: Material(
                    type: MaterialType.transparency,
                    borderRadius: BorderRadius.circular(12),
                    clipBehavior: Clip.antiAlias,
                    child: ListTile(
                    leading: Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          colors: [Color(0xFF6366F1), Color(0xFF06B6D4)],
                        ),
                        borderRadius: BorderRadius.circular(10),
                        boxShadow: [
                          BoxShadow(
                            color: const Color(0xFF6366F1).withValues(alpha: 0.3),
                            blurRadius: 8,
                            offset: const Offset(0, 2),
                          ),
                        ],
                      ),
                      child: const Icon(Icons.playlist_play_rounded, color: Colors.white, size: 24),
                    ),
                    title: Text(pl.name, style: TextStyle(color: _c.textPrimary, fontSize: 14, fontWeight: FontWeight.bold)),
                    subtitle: Text('${s.length} tracks', style: TextStyle(color: _c.textMuted, fontSize: 12)),
                    trailing: PopupMenuButton<String>(
                      icon: Icon(Icons.more_vert_rounded, color: _c.textMuted, size: 18),
                      color: _c.popupBg,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: BorderSide(color: _c.borderStrong)),
                      onSelected: (v) {
                        if (v == 'open') {
                          GlobalPlayerState.instance.pushToolRoute('playlist');
                          Navigator.push(context, MaterialPageRoute(builder: (_) => MusicPlaylistPage(
                            service: _service, playlistName: pl.name,
                          ))).then((_) {
                            GlobalPlayerState.instance.popToolRoute('playlist');
                          });
                        } else if (v == 'play' && s.isNotEmpty) _service.playSong(0, fromList: s);
                        else if (v == 'rename') _renamePlaylistDialog(pl.name);
                        else if (v == 'export') _exportPlaylistM3u8(pl.name, s);
                        else if (v == 'delete') _service.deletePlaylist(pl.name);
                      },
                      itemBuilder: (_) => [
                        PopupMenuItem(value: 'open', child: Text('Open', style: TextStyle(color: _c.textPrimary))),
                        PopupMenuItem(value: 'play', child: Text('Play', style: TextStyle(color: _c.textPrimary))),
                        PopupMenuItem(value: 'rename', child: Text('Rename', style: TextStyle(color: _c.textPrimary))),
                        PopupMenuItem(value: 'export', child: Text('Export .m3u8', style: TextStyle(color: _c.textPrimary))),
                        const PopupMenuItem(value: 'delete', child: Text('Delete', style: TextStyle(color: Colors.redAccent))),
                      ],
                    ),
                    onTap: () {
                      GlobalPlayerState.instance.pushToolRoute('playlist');
                      Navigator.push(context, MaterialPageRoute(builder: (_) => MusicPlaylistPage(
                        service: _service, playlistName: pl.name,
                      ))).then((_) {
                        GlobalPlayerState.instance.popToolRoute('playlist');
                      });
                    },
                    ),
                  ),
                );
              }),
            ],
          ),
        ),
      ],
    );
  }

  Widget _smartMixTile(MusicSmartMix mix) {
    final (IconData icon, List<Color> gradientColors) = switch (mix.kind) {
      SmartMixKind.mostPlayed => (
          Icons.local_fire_department_rounded,
          [const Color(0xFFF97316), const Color(0xFFEF4444)],
        ),
      SmartMixKind.recentlyAdded => (
          Icons.new_releases_rounded,
          [const Color(0xFF10B981), const Color(0xFF06B6D4)],
        ),
      SmartMixKind.neverPlayed => (
          Icons.explore_rounded,
          [const Color(0xFF8B5CF6), const Color(0xFF3B82F6)],
        ),
      SmartMixKind.forgottenFavorites => (
          Icons.history_rounded,
          [const Color(0xFFEC4899), const Color(0xFFF59E0B)],
        ),
    };
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 3.5),
      decoration: BoxDecoration(
        color: _c.surfaceAlt,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _c.divider, width: 0.8),
      ),
      child: Material(
        type: MaterialType.transparency,
        borderRadius: BorderRadius.circular(12),
        clipBehavior: Clip.antiAlias,
        child: ListTile(
        leading: Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            gradient: LinearGradient(colors: gradientColors),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(icon, color: Colors.white, size: 22),
        ),
        title: Text(
          mix.title,
          style: TextStyle(color: _c.textPrimary, fontSize: 14, fontWeight: FontWeight.bold),
        ),
        subtitle: Text(
          mix.subtitle,
          style: TextStyle(color: _c.textMuted, fontSize: 12),
        ),
        trailing: IconButton(
          icon: Icon(Icons.play_circle_fill_rounded, color: _c.accent, size: 28),
          onPressed: () {
            if (mix.tracks.isEmpty) return;
            _service.playSong(0, fromList: mix.tracks);
            _toast('Playing ${mix.title} (${mix.tracks.length} tracks)');
          },
        ),
        onTap: () {
          if (mix.tracks.isEmpty) return;
          _service.playSong(0, fromList: mix.tracks);
          _toast('Playing ${mix.title} (${mix.tracks.length} tracks)');
        },
        ),
      ),
    );
  }

  void _newPlaylistDialog({List<int> songIds = const []}) {
    final ctrl = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) {
        final dc = MakawColors.of(ctx);
        return AlertDialog(
          backgroundColor: dc.popupBg,
          title: Text('New Playlist', style: TextStyle(color: dc.textPrimary)),
          content: TextField(
            controller: ctrl, autofocus: true,
            style: TextStyle(color: dc.textPrimary),
            decoration: InputDecoration(
              hintText: 'Playlist name',
              hintStyle: TextStyle(color: dc.textMuted),
              enabledBorder: UnderlineInputBorder(borderSide: BorderSide(color: dc.borderStrong)),
              focusedBorder: UnderlineInputBorder(borderSide: BorderSide(color: dc.accent)),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            TextButton(
              onPressed: () {
                final name = ctrl.text.trim();
                if (name.isNotEmpty) {
                  final validIds = songIds.where((id) => id > 0).toList();
                  if (validIds.isNotEmpty) {
                    for (final id in validIds) {
                      _service.addToPlaylist(name, id);
                    }
                    _toast('Created "$name" and added ${validIds.length} track${validIds.length == 1 ? '' : 's'}');
                  } else {
                    _service.addToPlaylist(name, -1);
                    _toast('Created playlist "$name"');
                  }
                  Navigator.pop(ctx);
                }
              },
              child: Text('Create', style: TextStyle(color: dc.accent)),
            ),
          ],
        );
      },
    );
  }

  void _renamePlaylistDialog(String oldName) {
    final ctrl = TextEditingController(text: oldName);
    showDialog(
      context: context,
      builder: (ctx) {
        final dc = MakawColors.of(ctx);
        return AlertDialog(
          backgroundColor: dc.popupBg,
          title: Text('Rename Playlist', style: TextStyle(color: dc.textPrimary)),
          content: TextField(
            controller: ctrl, autofocus: true,
            style: TextStyle(color: dc.textPrimary),
            decoration: InputDecoration(
              hintText: 'New name',
              hintStyle: TextStyle(color: dc.textMuted),
              enabledBorder: UnderlineInputBorder(borderSide: BorderSide(color: dc.borderStrong)),
              focusedBorder: UnderlineInputBorder(borderSide: BorderSide(color: dc.accent)),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            TextButton(
              onPressed: () {
                final newName = ctrl.text.trim();
                if (newName.isNotEmpty && newName != oldName) {
                  final ok = _service.renamePlaylist(oldName, newName);
                  if (!ok) {
                    _toast('A playlist with that name already exists');
                    return;
                  }
                  _toast('Renamed to "$newName"');
                }
                Navigator.pop(ctx);
              },
              child: Text('Rename', style: TextStyle(color: dc.accent)),
            ),
          ],
        );
      },
    );
  }

  void _exportPlaylistM3u8(String playlistName, List<SongInfo> songs) async {
    if (songs.isEmpty) { _toast('Playlist is empty'); return; }
    final content = StringBuffer('#EXTM3U\n');
    for (final s in songs) {
      final dur = (s.duration / 1000).round();
      content.writeln('#EXTINF:$dur,${s.displayArtist} - ${s.displayTitle}');
      content.writeln(s.filePath);
    }
    try {
      final dir = Directory('/storage/emulated/0/Download');
      if (!await dir.exists()) await dir.create(recursive: true);
      final file = File('${dir.path}/$playlistName.m3u8');
      await file.writeAsString(content.toString());
      _toast('Exported to Download/$playlistName.m3u8');
    } catch (e) {
      _toast('Export failed: $e');
    }
  }

  // ---------- Grouped Tabs ----------
  Widget _groupTab(String search, String type) {
    Map<String, List<SongInfo>> map;
    IconData icon;
    List<Color> gradientColors;
    switch (type) {
      case 'folders':
        map = _service.folders;
        icon = Icons.folder_rounded;
        gradientColors = const [Color(0xFFF59E0B), Color(0xFFF97316)];
        break;
      case 'albums':
        map = _service.albums;
        icon = Icons.album_rounded;
        gradientColors = const [Color(0xFF8B5CF6), Color(0xFF6366F1)];
        break;
      default:
        map = _service.artists;
        icon = Icons.person_rounded;
        gradientColors = const [Color(0xFF06B6D4), Color(0xFF0EA5E9)];
        break;
    }
    var keys = map.keys.toList();
    if (search.isNotEmpty) keys = keys.where((k) => k.toLowerCase().contains(search)).toList();
    keys.sort();

    if (keys.isEmpty) {
      return Center(child: Text(
        type == 'folders' ? 'No folders found' : type == 'albums' ? 'No albums found' : 'No artists found',
        style: TextStyle(color: _c.textSubtle)));
    }

    return ListView(
      padding: const EdgeInsets.symmetric(vertical: 6),
      children: keys.map((k) {
        final count = map[k]!.length;
        return Container(
          margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 3.5),
          decoration: BoxDecoration(
            color: _c.surfaceAlt,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: _c.divider, width: 0.8),
          ),
          child: ListTile(
            leading: Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                gradient: LinearGradient(colors: gradientColors),
                borderRadius: BorderRadius.circular(10),
                boxShadow: [
                  BoxShadow(
                    color: gradientColors.first.withValues(alpha: 0.3),
                    blurRadius: 8,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
              child: Icon(icon, color: Colors.white, size: 22),
            ),
            title: Text(
              k.split(Platform.pathSeparator).last,
              style: TextStyle(color: _c.textPrimary, fontSize: 14, fontWeight: FontWeight.bold),
            ),
            subtitle: Text(
              '$count ${count == 1 ? "track" : "tracks"}',
              style: TextStyle(color: _c.textMuted, fontSize: 12),
            ),
            trailing: Icon(Icons.chevron_right_rounded, color: _c.textSubtle, size: 20),
            onTap: () => _openGroup(k, map[k]!),
          ),
        );
      }).toList(),
    );
  }

  void _openGroup(String title, List<SongInfo> songs) {
    showModalBottomSheet(
      context: context,
      backgroundColor: _c.bg,
      isScrollControlled: true,
      builder: (ctx) {
        final dc = MakawColors.of(ctx);
        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.75, maxChildSize: 0.95, minChildSize: 0.5,
          builder: (_, scrollCtrl) => CustomScrollView(
            controller: scrollCtrl,
            slivers: [
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    children: [
                      IconButton(icon: Icon(Icons.close, color: dc.textPrimary), onPressed: () => Navigator.pop(ctx)),
                      const SizedBox(width: 8),
                      Expanded(child: Text(title, style: TextStyle(color: dc.textPrimary, fontSize: 16, fontWeight: FontWeight.bold))),
                      TextButton.icon(
                        onPressed: () { _service.playSong(0, fromList: songs); Navigator.pop(ctx); },
                        icon: Icon(Icons.play_arrow, size: 18, color: dc.accent),
                        label: Text('Play All', style: TextStyle(color: dc.accent)),
                      ),
                    ],
                  ),
                ),
              ),
              SliverList(
                delegate: SliverChildBuilderDelegate(
                  (_, i) => _songItem(songs[i], i, songs),
                  childCount: songs.length,
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  // ---------- Mini Player ----------
  Widget _buildMiniPlayer() {
    final s = _service.currentSong;
    if (s == null) return const SizedBox.shrink();
    final isFav = _service.isFavorite(s.id);
    final progress = _service.duration > Duration.zero
        ? (_service.position.inMilliseconds / _service.duration.inMilliseconds).clamp(0.0, 1.0)
        : 0.0;

    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 0, 10, 6),
      child: GestureDetector(
        onTap: () => _service.setShowNowPlaying(true),
        child: Container(
          decoration: BoxDecoration(
            color: _c.surface.withValues(alpha: 0.96),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: _accentColor.withValues(alpha: 0.45),
              width: 1,
            ),
            boxShadow: [
              BoxShadow(
                color: _accentColor.withValues(alpha: 0.22),
                blurRadius: 18,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: Stack(
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  child: Row(
                    children: [
                      _thumbSmall(s.filePath, s.artworkUrl),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              s.displayTitle,
                              style: TextStyle(
                                color: _c.textPrimary,
                                fontSize: 13,
                                fontWeight: FontWeight.bold,
                              ),
                              overflow: TextOverflow.ellipsis,
                              maxLines: 1,
                            ),
                            const SizedBox(height: 2.5),
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    s.displayArtist,
                                    style: TextStyle(
                                      color: _accentColor.withValues(alpha: 0.9),
                                      fontSize: 11,
                                      fontWeight: FontWeight.w500,
                                    ),
                                    overflow: TextOverflow.ellipsis,
                                    maxLines: 1,
                                  ),
                                ),
                                const SizedBox(width: 6),
                                MusicVisualizerBars(
                                  isPlaying: _service.isPlaying,
                                  height: 11,
                                  barWidth: 2,
                                  spacing: 1.5,
                                  color: _accentColor,
                                ),
                              ],
                            ),
                            if (_service.playContext != null) ...[
                              const SizedBox(height: 4),
                              Align(
                                alignment: Alignment.centerLeft,
                                child: _sourceContextChip(compact: true),
                              ),
                            ],
                          ],
                        ),
                      ),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        icon: Icon(
                          isFav ? Icons.favorite_rounded : Icons.favorite_outline_rounded,
                          color: isFav ? const Color(0xFFEF4444) : _c.textMuted,
                          size: 20,
                        ),
                        onPressed: () {
                          _service.toggleFavorite(s.id);
                          _toast(isFav ? 'Removed from Favourites' : 'Added to Favourites');
                        },
                      ),
                      GestureDetector(
                        onTap: () => _service.togglePlayPause(),
                        child: Container(
                          width: 36,
                          height: 36,
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              colors: [_accentColor, _accentColor.withValues(alpha: 0.85)],
                            ),
                            shape: BoxShape.circle,
                            boxShadow: [
                              BoxShadow(
                                color: _accentColor.withValues(alpha: 0.4),
                                blurRadius: 8,
                                offset: const Offset(0, 2),
                              ),
                            ],
                          ),
                          child: Icon(
                            _service.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                            color: Colors.white,
                            size: 22,
                          ),
                        ),
                      ),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        icon: Icon(Icons.skip_next_rounded, color: _c.textSecondary, size: 24),
                        onPressed: () => _service.nextSong(),
                      ),
                    ],
                  ),
                ),
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: LinearProgressIndicator(
                    value: progress,
                    minHeight: 2.5,
                    backgroundColor: _c.border,
                    valueColor: AlwaysStoppedAnimation(_accentColor),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _thumbSmall([String? filePath, String? artworkUrl]) {
    if ((filePath != null && filePath.isNotEmpty) ||
        (artworkUrl != null && artworkUrl.isNotEmpty)) {
      return MediaArtworkWidget(
        filePath: filePath ?? '',
        artworkUrl: artworkUrl,
        isVideo: false,
        width: 40,
        height: 40,
        borderRadius: BorderRadius.circular(8),
        fallbackColor: _c.surface,
        iconColor: _c.accent,
      );
    }
    return Container(
      width: 40, height: 40,
      decoration: BoxDecoration(color: _c.surface, borderRadius: BorderRadius.circular(8)),
      child: Icon(Icons.music_note_rounded, color: _c.accent, size: 20),
    );
  }

  // ---------- Footer ----------
  Widget _buildFooter() {
    return Container(
      decoration: BoxDecoration(
        color: _c.surface,
        border: Border(top: BorderSide(color: _c.divider, width: 1)),
      ),
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).padding.bottom + 2, top: 4),
      child: Row(
        children: [
          _navItem(Icons.library_music_rounded, 'My Music', true, null),
          _navItem(Icons.smart_display_rounded, 'Videos', false, widget.onOpenVideos),
          _navItem(Icons.settings_rounded, 'Settings', false, widget.onOpenSettings ?? _openMusicSettings),
        ],
      ),
    );
  }

  Widget _navItem(IconData icon, String label, bool selected, VoidCallback? onTap) {
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: selected ? _c.accent : _c.textSubtle, size: 22),
              const SizedBox(height: 3),
              Text(
                label,
                style: TextStyle(
                  color: selected ? _c.accent : _c.textSubtle,
                  fontSize: 10.5,
                  fontWeight: selected ? FontWeight.bold : FontWeight.w500,
                ),
              ),
              const SizedBox(height: 2),
              if (selected)
                Container(
                  width: 4,
                  height: 4,
                  decoration: BoxDecoration(
                    color: _c.accent,
                    shape: BoxShape.circle,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  // ─── Now Playing ──────────────────────────────────────────────────────────────
  Widget _buildNowPlaying() {
    final song = _service.currentSong!;
    final isFav = _service.isFavorite(song.id);
    final pct = _service.duration > Duration.zero
        ? (_service.position.inMilliseconds / _service.duration.inMilliseconds).clamp(0.0, 1.0)
        : 0.0;

    final mediaSize = MediaQuery.of(context).size;
    final isLandscape = MediaQuery.of(context).orientation == Orientation.landscape;
    final artSize = isLandscape ? (mediaSize.height * 0.44).clamp(110.0, 180.0) : 280.0;

    return Scaffold(
      backgroundColor: _driveMode ? Colors.black : null,
      body: _driveMode
          ? Container(
              color: Colors.black,
              child: SafeArea(
                child: _npDriveMode(song, isFav, pct),
              ),
            )
          : AnimatedContainer(
              duration: const Duration(milliseconds: 600),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    _dominantColor,
                    _dominantColor.withValues(alpha: 0.85),
                    const Color(0xFF0F0F1A),
                  ],
                ),
              ),
              child: SafeArea(
                child: isLandscape
                    ? _npLandscape(song, isFav, artSize, pct)
                    : _npPortrait(song, isFav, artSize, pct),
              ),
            ),
    );
  }

  Widget _npDriveMode(SongInfo song, bool isFav, double pct) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 22),
      child: Column(
        children: [
          SizedBox(
            width: double.infinity,
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 8,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(
                    color: const Color(0xFF0F172A),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: const Color(0xFF38BDF8), width: 1.5),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.directions_car_rounded, color: Color(0xFF38BDF8), size: 16),
                      SizedBox(width: 6),
                      Text(
                        'DRIVE MODE',
                        style: TextStyle(
                          color: Color(0xFF38BDF8),
                          fontSize: 11.5,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1.0,
                        ),
                      ),
                    ],
                  ),
                ),
                OutlinedButton.icon(
                  onPressed: () => setState(() => _driveMode = false),
                  icon: const Icon(Icons.close_rounded, color: Colors.white, size: 18),
                  label: const Text(
                    'Exit Drive Mode',
                    style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
                  ),
                  style: OutlinedButton.styleFrom(
                    side: const BorderSide(color: Colors.white54, width: 1.5),
                    minimumSize: const Size(120, 46),
                  ),
                ),
              ],
            ),
          ),
          const Spacer(),
          Text(
            song.displayTitle,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 24,
              fontWeight: FontWeight.w800,
              height: 1.2,
            ),
          ),
          const SizedBox(height: 8),
          InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () => showArtistInfoSheet(context, song.displayArtist),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              child: Text(
                song.displayArtist,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Color(0xFF38BDF8),
                  fontSize: 17,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
          if (_service.playContext != null) ...[
            const SizedBox(height: 8),
            _sourceContextChip(dark: true, compact: true),
          ],
          const SizedBox(height: 24),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
              value: pct,
              minHeight: 8,
              color: const Color(0xFF38BDF8),
              backgroundColor: Colors.white24,
            ),
          ),
          const Spacer(),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              SizedBox(
                width: 76,
                height: 76,
                child: OutlinedButton(
                  onPressed: () => _service.previousSong(),
                  style: OutlinedButton.styleFrom(
                    shape: const CircleBorder(),
                    side: const BorderSide(color: Colors.white70, width: 2),
                    padding: EdgeInsets.zero,
                  ),
                  child: const Icon(Icons.skip_previous_rounded, color: Colors.white, size: 40),
                ),
              ),
              SizedBox(
                width: 92,
                height: 92,
                child: FilledButton(
                  onPressed: () => _service.togglePlayPause(),
                  style: FilledButton.styleFrom(
                    shape: const CircleBorder(),
                    backgroundColor: const Color(0xFF38BDF8),
                    foregroundColor: Colors.black,
                    padding: EdgeInsets.zero,
                  ),
                  child: Icon(
                    _service.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                    size: 52,
                  ),
                ),
              ),
              SizedBox(
                width: 76,
                height: 76,
                child: OutlinedButton(
                  onPressed: () => _service.nextSong(),
                  style: OutlinedButton.styleFrom(
                    shape: const CircleBorder(),
                    side: const BorderSide(color: Colors.white70, width: 2),
                    padding: EdgeInsets.zero,
                  ),
                  child: const Icon(Icons.skip_next_rounded, color: Colors.white, size: 40),
                ),
              ),
            ],
          ),
          const SizedBox(height: 22),
          SizedBox(
            height: 52,
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: () => _service.toggleFavorite(song.id),
              icon: Icon(
                isFav ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                color: isFav ? const Color(0xFFEC4899) : Colors.white,
                size: 24,
              ),
              label: Text(
                isFav ? 'Favourited' : 'Add to Favourites',
                style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w700),
              ),
              style: OutlinedButton.styleFrom(
                side: const BorderSide(color: Colors.white38, width: 1.5),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _npPortrait(SongInfo song, bool isFav, double artSize, double pct) {
    return Column(
      children: [
        // ── Header: down arrow + title + queue ──
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          child: Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.1),
                  shape: BoxShape.circle,
                ),
                child: IconButton(
                  padding: EdgeInsets.zero,
                  icon: const Icon(Icons.keyboard_arrow_down_rounded, color: Colors.white, size: 26),
                  onPressed: () => _service.setShowNowPlaying(false),
                ),
              ),
              const Spacer(),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  MusicVisualizerBars(
                    isPlaying: _service.isPlaying,
                    height: 12,
                    barWidth: 2,
                    spacing: 1.5,
                    color: _accentColor,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    'NOW PLAYING',
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.75),
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 2.0,
                    ),
                  ),
                ],
              ),
              const Spacer(),
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.1),
                  shape: BoxShape.circle,
                ),
                child: IconButton(
                  padding: EdgeInsets.zero,
                  tooltip: 'Drive Mode',
                  icon: const Icon(Icons.directions_car_rounded, color: Colors.white, size: 19),
                  onPressed: () => setState(() => _driveMode = true),
                ),
              ),
              const SizedBox(width: 8),
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.1),
                  shape: BoxShape.circle,
                ),
                child: IconButton(
                  padding: EdgeInsets.zero,
                  icon: const Icon(Icons.queue_music_rounded, color: Colors.white, size: 20),
                  onPressed: _queueSheet,
                ),
              ),
            ],
          ),
        ),

        // ── Album Art ──
        Expanded(
          flex: 4,
          child: LayoutBuilder(
            builder: (_, constraints) {
              final effectiveArt = artSize
                  .clamp(110.0, (constraints.maxWidth - 32).clamp(110.0, 280.0))
                  .clamp(110.0, (constraints.maxHeight - 8).clamp(110.0, 280.0));
              return Center(
                child: Hero(
                  tag: 'album_art_${song.id}',
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 500),
                    width: effectiveArt,
                    height: effectiveArt,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(24),
                      boxShadow: [
                        BoxShadow(color: _accentColor.withValues(alpha: 0.38), blurRadius: 42, spreadRadius: 4),
                      ],
                      color: _dominantColor.withValues(alpha: 0.6),
                    ),
                    child: _showLyrics
                        ? ClipRRect(borderRadius: BorderRadius.circular(24), child: _buildLyricsView())
                        : MediaArtworkWidget(
                            filePath: song.filePath,
                            artworkUrl: song.artworkUrl,
                            isVideo: false,
                            width: effectiveArt,
                            height: effectiveArt,
                            borderRadius: BorderRadius.circular(24),
                            fit: BoxFit.cover,
                            fallbackColor: _dominantColor.withValues(alpha: 0.6),
                            iconColor: const Color(0xFF818CF8),
                          ),
                  ),
                ),
              );
            },
          ),
        ),

        if (song.formatBadge.isNotEmpty || song.sourceBadge.isNotEmpty) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3.5),
            decoration: BoxDecoration(
              color: song.isLossless
                  ? const Color(0xFF06B6D4).withValues(alpha: 0.18)
                  : song.isStream
                      ? _accentColor.withValues(alpha: 0.18)
                      : Colors.white.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: song.isLossless
                    ? const Color(0xFF06B6D4)
                    : song.isStream
                        ? _accentColor.withValues(alpha: 0.55)
                        : Colors.white.withValues(alpha: 0.2),
                width: 1,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  song.isLossless ? Icons.auto_awesome : Icons.graphic_eq_rounded,
                  size: 13,
                  color: song.isLossless ? const Color(0xFF06B6D4) : _accentColor,
                ),
                const SizedBox(width: 5),
                Text(
                  song.formatBadge.isNotEmpty
                      ? (song.isLossless
                          ? 'LOSSLESS AUDIO \u2022 ${song.formatBadge}'
                          : 'AUDIO \u2022 ${song.formatBadge}')
                      : 'STREAMING \u2022 ${song.sourceBadge}',
                  style: TextStyle(
                    color: song.isLossless
                        ? const Color(0xFF06B6D4)
                        : song.isStream
                            ? _accentColor
                            : Colors.white70,
                    fontSize: 10.5,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 0.8,
                  ),
                ),
              ],
            ),
          ),
        ],

        const SizedBox(height: 12),

        // ── Song Info ──
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32),
          child: Column(
            children: [
              Text(
                song.displayTitle,
                style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.bold),
                overflow: TextOverflow.ellipsis,
                maxLines: 2,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 4),
              InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: () =>
                    showArtistInfoSheet(context, song.displayArtist),
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  child: Text(
                    song.displayArtist,
                    style: TextStyle(
                        color: _accentColor,
                        fontSize: 15,
                        fontWeight: FontWeight.w600),
                    overflow: TextOverflow.ellipsis,
                    maxLines: 1,
                    textAlign: TextAlign.center,
                  ),
                ),
              ),
              if (song.displayAlbum.isNotEmpty) ...[
                const SizedBox(height: 2),
                InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: () => showAlbumInfoSheet(
                    context,
                    album: song.displayAlbum,
                    artist: song.displayArtist,
                  ),
                  child: Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    child: Text(
                      song.displayAlbum,
                      style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.72),
                          fontSize: 12),
                      overflow: TextOverflow.ellipsis,
                      maxLines: 1,
                      textAlign: TextAlign.center,
                    ),
                  ),
                ),
              ],
              if (_service.playContext != null) ...[
                const SizedBox(height: 8),
                _sourceContextChip(dark: true, compact: true),
              ],
            ],
          ),
        ),

        const SizedBox(height: 12),

        // ── Action Row ──
        _buildActionRow(song, isFav),

        const SizedBox(height: 8),

        // ── Progress Bar ──
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Column(
            children: [
              SliderTheme(
                data: SliderThemeData(
                  trackHeight: 3.5,
                  thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
                  activeTrackColor: _accentColor,
                  inactiveTrackColor: Colors.white.withValues(alpha: 0.24),
                  thumbColor: Colors.white,
                  overlayColor: _accentColor.withValues(alpha: 0.2),
                ),
                child: Slider(
                  value: pct,
                  onChanged: (v) => _service.seek(Duration(milliseconds: (v * _service.duration.inMilliseconds).round())),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(fmtDur(_service.position), style: TextStyle(color: Colors.white.withValues(alpha: 0.78), fontSize: 12)),
                    Text(fmtDur(_service.duration), style: TextStyle(color: Colors.white.withValues(alpha: 0.78), fontSize: 12)),
                  ],
                ),
              ),
            ],
          ),
        ),

        // ── Playback Controls ──
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              IconButton(
                icon: Icon(
                  Icons.shuffle_rounded,
                  color: _service.isShuffled ? _accentColor : Colors.white.withValues(alpha: 0.78),
                  size: 22,
                ),
                onPressed: () => _service.toggleShuffle(),
              ),
              IconButton(
                icon: const Icon(Icons.skip_previous_rounded, color: Colors.white, size: 34),
                onPressed: () => _service.previousSong(),
              ),
              GestureDetector(
                onTap: () => _service.togglePlayPause(),
                child: Container(
                  width: 68,
                  height: 68,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: LinearGradient(
                      colors: [_accentColor, _accentColor.withValues(alpha: 0.85)],
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: _accentColor.withValues(alpha: 0.45),
                        blurRadius: 22,
                        spreadRadius: 2,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: Icon(
                    _service.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                    color: _onAccentColor,
                    size: 40,
                  ),
                ),
              ),
              IconButton(
                icon: const Icon(Icons.skip_next_rounded, color: Colors.white, size: 34),
                onPressed: () => _service.nextSong(),
              ),
              IconButton(
                icon: Icon(
                  _service.loopMode == LoopMode.off ? Icons.repeat_rounded :
                  _service.loopMode == LoopMode.one ? Icons.repeat_one_rounded : Icons.repeat_rounded,
                  color: _service.loopMode != LoopMode.off ? _accentColor : Colors.white.withValues(alpha: 0.78),
                  size: 22,
                ),
                onPressed: () => _service.cycleLoopMode(),
              ),
            ],
          ),
        ),

        const SizedBox(height: 12),
      ],
    );
  }

  Widget _npLandscape(SongInfo song, bool isFav, double artSize, double pct) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: SingleChildScrollView(
        child: Column(
          children: [
            // Header
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: Row(
                children: [
                  IconButton(
                    icon: const Icon(Icons.keyboard_arrow_down, color: Colors.white, size: 28),
                    onPressed: () => _service.setShowNowPlaying(false),
                  ),
                  const Spacer(),
                  Text('Now Playing', style: TextStyle(color: Colors.white.withValues(alpha: 0.6), fontSize: 13)),
                  const Spacer(),
                  IconButton(
                    tooltip: 'Drive Mode',
                    icon: const Icon(Icons.directions_car_rounded, color: Colors.white70, size: 21),
                    onPressed: () => setState(() => _driveMode = true),
                  ),
                  IconButton(
                    icon: const Icon(Icons.queue_music, color: Colors.white70, size: 22),
                    onPressed: _queueSheet,
                  ),
                ],
              ),
            ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Hero(
                  tag: 'album_art_${song.id}',
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 500),
                    width: artSize, height: artSize,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(16),
                      boxShadow: [BoxShadow(color: _accentColor.withValues(alpha: 0.3), blurRadius: 30)],
                      color: _dominantColor.withValues(alpha: 0.6),
                    ),
                    child: _showLyrics
                        ? ClipRRect(borderRadius: BorderRadius.circular(16), child: _buildLyricsView())
                        : MediaArtworkWidget(
                            filePath: song.filePath,
                            artworkUrl: song.artworkUrl,
                            isVideo: false,
                            width: artSize,
                            height: artSize,
                            borderRadius: BorderRadius.circular(16),
                            fit: BoxFit.cover,
                            fallbackColor: _dominantColor.withValues(alpha: 0.6),
                            iconColor: const Color(0xFF818CF8),
                          ),
                  ),
                ),
                const SizedBox(width: 20),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(song.displayTitle, style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold),
                          overflow: TextOverflow.ellipsis, maxLines: 2),
                      const SizedBox(height: 4),
                      InkWell(
                        borderRadius: BorderRadius.circular(8),
                        onTap: () =>
                            showArtistInfoSheet(context, song.displayArtist),
                        child: Text(song.displayArtist,
                            style: TextStyle(
                                color: _accentColor, fontSize: 14)),
                      ),
                      if (_service.playContext != null) ...[
                        const SizedBox(height: 6),
                        _sourceContextChip(dark: true, compact: true),
                      ],
                      const SizedBox(height: 12),
                      _buildActionRow(song, isFav),
                      const SizedBox(height: 12),
                      SliderTheme(
                        data: SliderThemeData(
                          trackHeight: 3, thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5),
                          activeTrackColor: _accentColor, inactiveTrackColor: Colors.white.withValues(alpha: 0.24),
                          thumbColor: Colors.white,
                        ),
                        child: Slider(
                          value: pct,
                          onChanged: (v) => _service.seek(Duration(milliseconds: (v * _service.duration.inMilliseconds).round())),
                        ),
                      ),
                      Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                        Text(fmtDur(_service.position), style: TextStyle(color: Colors.white.withValues(alpha: 0.78), fontSize: 11)),
                        Text(fmtDur(_service.duration), style: TextStyle(color: Colors.white.withValues(alpha: 0.78), fontSize: 11)),
                      ]),
                    ],
                  ),
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  IconButton(
                    icon: Icon(Icons.shuffle, color: _service.isShuffled ? _accentColor : Colors.white.withValues(alpha: 0.78), size: 22),
                    onPressed: () => _service.toggleShuffle(),
                  ),
                  IconButton(
                    icon: const Icon(Icons.skip_previous_rounded, color: Colors.white, size: 30),
                    onPressed: () => _service.previousSong(),
                  ),
                  GestureDetector(
                    onTap: () => _service.togglePlayPause(),
                    child: Container(
                      width: 56, height: 56,
                      decoration: BoxDecoration(shape: BoxShape.circle, color: _accentColor),
                      child: Icon(_service.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                          color: _onAccentColor, size: 34),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.skip_next_rounded, color: Colors.white, size: 30),
                    onPressed: () => _service.nextSong(),
                  ),
                  IconButton(
                    icon: Icon(
                      _service.loopMode == LoopMode.off ? Icons.repeat_rounded :
                      _service.loopMode == LoopMode.one ? Icons.repeat_one_rounded : Icons.repeat_rounded,
                      color: _service.loopMode != LoopMode.off ? _accentColor : Colors.white.withValues(alpha: 0.78), size: 22,
                    ),
                    onPressed: () => _service.cycleLoopMode(),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildActionRow(SongInfo song, bool isFav) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
        _actionChip(Icons.favorite, isFav ? 'Favourited' : 'Favourite', isFav, () {
          _service.toggleFavorite(song.id);
          _toast(isFav ? 'Removed from Favourites' : 'Added to Favourites');
        }),
        const SizedBox(width: 12),
        _actionChip(Icons.timer_outlined, _service.hasTimer ? '${_service.timerMinutes}m' : 'Timer', _service.hasTimer, () => _timerSheet()),
        const SizedBox(width: 12),
        _actionChip(Icons.lyrics, 'Lyrics', _showLyrics, () {
          setState(() => _showLyrics = !_showLyrics);
          if (_showLyrics && _lrcLines.isEmpty && _lyricsText.isEmpty) {
            _fetchLyrics(forceOnline: true);
          }
        }),
        const SizedBox(width: 12),
        _actionChip(Icons.speed, '${_service.player.speed}x', _service.player.speed != 1.0, () => _speedSheet()),
        const SizedBox(width: 12),
        PopupMenuButton<String>(
          color: MakawTheme.darkPopupBg,
          tooltip: 'More track options',
          onSelected: (v) => _npMenu(v, song),
          itemBuilder: (_) => const [
            PopupMenuItem(value: 'add_playlist', child: ListTile(title: Text('Add to Playlist', style: TextStyle(color: Colors.white)), leading: Icon(Icons.playlist_add, color: Colors.white70))),
            PopupMenuItem(value: 'tag_editor', child: ListTile(title: Text('Edit Tags', style: TextStyle(color: Colors.white)), leading: Icon(Icons.edit, color: Colors.white70))),
            PopupMenuItem(value: 'edit_lyrics', child: ListTile(title: Text('Lyrics Creator / Studio', style: TextStyle(color: Colors.white)), leading: Icon(Icons.edit_note, color: Colors.white70))),
            PopupMenuItem(value: 'lyrics_folder', child: ListTile(title: Text('Open MakawLyrics Folder', style: TextStyle(color: Colors.white)), leading: Icon(Icons.folder_open, color: Colors.white70))),
            PopupMenuItem(value: 'rename', child: ListTile(title: Text('Rename File', style: TextStyle(color: Colors.white)), leading: Icon(Icons.drive_file_rename_outline, color: Colors.white70))),
            PopupMenuItem(value: 'share', child: ListTile(title: Text('Share', style: TextStyle(color: Colors.white)), leading: Icon(Icons.share, color: Colors.white70))),
            PopupMenuItem(value: 'delete', child: ListTile(title: Text('Delete', style: TextStyle(color: Colors.redAccent)), leading: Icon(Icons.delete, color: Colors.redAccent))),
          ],
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.13),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.22),
                    width: 1,
                  ),
                ),
                child: const Icon(
                  Icons.more_horiz_rounded,
                  color: Colors.white,
                  size: 20,
                ),
              ),
              const SizedBox(height: 5),
              Text(
                'More',
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.78),
                  fontSize: 10.5,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ],
      ),
    );
  }

  Widget _actionChip(IconData icon, String label, bool active, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: active ? _accentColor.withValues(alpha: 0.24) : Colors.white.withValues(alpha: 0.13),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: active ? _accentColor.withValues(alpha: 0.72) : Colors.white.withValues(alpha: 0.22),
                width: 1,
              ),
              boxShadow: active
                  ? [
                      BoxShadow(
                        color: _accentColor.withValues(alpha: 0.25),
                        blurRadius: 10,
                        offset: const Offset(0, 2),
                      ),
                    ]
                  : null,
            ),
            child: Icon(
              icon,
              color: active ? (icon == Icons.favorite || icon == Icons.favorite_rounded ? const Color(0xFFEF4444) : _accentColor) : Colors.white.withValues(alpha: 0.90),
              size: 20,
            ),
          ),
          const SizedBox(height: 5),
          Text(
            label,
            style: TextStyle(
              color: active ? _accentColor : Colors.white.withValues(alpha: 0.78),
              fontSize: 10.5,
              fontWeight: active ? FontWeight.bold : FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }

  void _npMenu(String v, SongInfo song) {
    if (v == 'add_playlist') _addToPlaylistSheet([song.id]);
    else if (v == 'tag_editor') _showEditTagsDialog(song);
    else if (v == 'edit_lyrics') _openLyricsCreator();
    else if (v == 'lyrics_folder') _openMakawLyricsFolder();
    else if (v == 'rename') _renameDialog(song);
    else if (v == 'share') {
      if (File(song.filePath).existsSync()) {
        Share.shareXFiles([XFile(song.filePath)]);
      } else {
        _toast('Audio file not found');
      }
    }
    else if (v == 'delete') _deleteSong(song);
  }

  void _renameDialog(SongInfo song) {
    final ctrl = TextEditingController(text: p.basenameWithoutExtension(song.filePath));
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _c.surface,
        title: Text('Rename Track File', style: TextStyle(color: _c.textPrimary)),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          style: TextStyle(color: _c.textPrimary),
          decoration: InputDecoration(
            hintText: 'New filename',
            hintStyle: TextStyle(color: _c.textMuted),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
            onPressed: () async {
              final nextName = ctrl.text.trim();
              if (nextName.isEmpty) return;
              Navigator.pop(ctx);
              final renamed = await _service.renameSongFile(song, nextName);
              if (!mounted) return;
              _toast(
                renamed != null
                    ? 'Renamed to ${p.basename(renamed.filePath)}'
                    : 'Could not rename track (invalid name or file already exists)',
              );
            },
            child: const Text('Rename'),
          ),
        ],
      ),
    );
  }

  void _addToPlaylistSheet(List<int> songIds) {
    showModalBottomSheet(
      context: context,
      backgroundColor: _c.popupBg,
      isScrollControlled: true,
      builder: (sheetCtx) {
        final dc = MakawColors.of(sheetCtx);
        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.5, maxChildSize: 0.8, minChildSize: 0.3,
          builder: (_, scrollCtrl) => CustomScrollView(
            controller: scrollCtrl,
            slivers: [
              SliverToBoxAdapter(
                child: Padding(padding: const EdgeInsets.all(16),
                    child: Text('Add to Playlist', style: TextStyle(color: dc.textPrimary, fontSize: 16, fontWeight: FontWeight.bold))),
              ),
              if (songIds.any((id) => _service.favorites.every((s) => s.id != id)))
                SliverToBoxAdapter(
                  child: ListTile(
                    leading: Icon(Icons.favorite, color: dc.accent),
                    title: Text('Favourites', style: TextStyle(color: dc.textPrimary)),
                    onTap: () {
                      for (final id in songIds) {
                        if (!_service.isFavorite(id)) _service.toggleFavorite(id);
                      }
                      Navigator.pop(sheetCtx);
                      _toast('Added to Favourites');
                    },
                  ),
                ),
              SliverList(
                delegate: SliverChildBuilderDelegate(
                  (_, i) {
                    final pl = _service.playlists[i];
                    return ListTile(
                      leading: Icon(Icons.playlist_play, color: dc.accent),
                      title: Text(pl.name, style: TextStyle(color: dc.textPrimary)),
                      onTap: () {
                        for (final id in songIds) {
                          _service.addToPlaylist(pl.name, id);
                        }
                        Navigator.pop(sheetCtx);
                        _toast('Added ${songIds.length} track${songIds.length == 1 ? '' : 's'} to ${pl.name}');
                      },
                    );
                  },
                  childCount: _service.playlists.length,
                ),
              ),
              SliverToBoxAdapter(
                child: ListTile(
                  leading: Icon(Icons.add, color: dc.accent),
                  title: Text('New Playlist', style: TextStyle(color: dc.accent)),
                  onTap: () { Navigator.pop(sheetCtx); _newPlaylistDialog(songIds: songIds); },
                ),
              ),
              const SliverToBoxAdapter(child: SizedBox(height: 16)),
            ],
          ),
        );
      },
    );
  }

  void _queueSheet() {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (sheetCtx) => MusicQueueSheet(
        service: _service,
        onOpenPlayer: () {
          Navigator.pop(sheetCtx);
          _service.setShowNowPlaying(true);
        },
        onOpenSource: () {
          Navigator.pop(sheetCtx);
          _openSourceContext();
        },
      ),
    );
  }

  void _timerSheet() {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF1A1A2E),
      isScrollControlled: true,
      builder: (_) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.5, maxChildSize: 0.7, minChildSize: 0.3,
        builder: (_, scrollCtrl) => CustomScrollView(
          controller: scrollCtrl,
          slivers: [
            SliverToBoxAdapter(
              child: Padding(padding: const EdgeInsets.all(16),
                  child: Text('Sleep Timer', style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold))),
            ),
            SliverList(
              delegate: SliverChildListDelegate([
                _timerOpt('Off', 0), _timerOpt('5 minutes', 5), _timerOpt('10 minutes', 10),
                _timerOpt('15 minutes', 15), _timerOpt('30 minutes', 30), _timerOpt('1 hour', 60),
                _timerOpt('90 minutes', 90), _timerOpt('2 hours', 120),
              ]),
            ),
            const SliverToBoxAdapter(child: SizedBox(height: 16)),
          ],
        ),
      ),
    );
  }

  Widget _timerOpt(String label, int mins) {
    return ListTile(
      title: Text(label, style: TextStyle(color: _service.timerMinutes == mins ? const Color(0xFF818CF8) : Colors.white)),
      trailing: _service.timerMinutes == mins ? const Icon(Icons.check, color: Color(0xFF818CF8), size: 20) : null,
      onTap: () { _service.setTimer(mins); Navigator.pop(context); },
    );
  }

  void _speedSheet() {
    final speeds = [0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0];
    final cur = _service.player.speed;
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF1A1A2E),
      isScrollControlled: true,
      builder: (_) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.5, maxChildSize: 0.7, minChildSize: 0.3,
        builder: (_, scrollCtrl) => CustomScrollView(
          controller: scrollCtrl,
          slivers: [
            SliverToBoxAdapter(
              child: Padding(padding: const EdgeInsets.all(16),
                  child: Text('Playback Speed', style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold))),
            ),
            SliverList(
              delegate: SliverChildListDelegate(
                speeds.map((s) => ListTile(
                  title: Text('${s}x', style: TextStyle(color: cur == s ? const Color(0xFF818CF8) : Colors.white)),
                  trailing: cur == s ? const Icon(Icons.check, color: Color(0xFF818CF8), size: 20) : null,
                  onTap: () { _service.setPlaybackSpeed(s); Navigator.pop(context); },
                )).toList(),
              ),
            ),
            const SliverToBoxAdapter(child: SizedBox(height: 16)),
          ],
        ),
      ),
    );
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(msg), backgroundColor: const Color(0xFF1A1A2E),
      behavior: SnackBarBehavior.floating, duration: const Duration(seconds: 2),
    ));
  }

  // ─── Settings ──────────────────────────────────────────────────────────────
  void _openMusicSettings() {
    showModalBottomSheet(
      context: context,
      backgroundColor: _c.surface,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (_) => StatefulBuilder(
        builder: (ctx, setDlg) {
          final dc = MakawColors.of(ctx);
          return DraggableScrollableSheet(
            initialChildSize: 0.78,
            maxChildSize: 0.94,
            minChildSize: 0.45,
            expand: false,
            builder: (_, sc) => CustomScrollView(
              controller: sc,
              slivers: [
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 14, 16, 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Center(
                          child: Container(
                            width: 40,
                            height: 4,
                            decoration: BoxDecoration(
                              color: dc.borderStrong,
                              borderRadius: BorderRadius.circular(2),
                            ),
                          ),
                        ),
                        const SizedBox(height: 14),
                        Row(
                          children: [
                            Text(
                              'Music Settings',
                              style: TextStyle(color: dc.textPrimary, fontSize: 19, fontWeight: FontWeight.bold),
                            ),
                            const Spacer(),
                            TextButton.icon(
                              onPressed: () {
                                _service.scanAllSongs(force: true);
                                Navigator.pop(ctx);
                              },
                              icon: Icon(Icons.refresh_rounded, size: 16, color: dc.accent),
                              label: Text('Scan', style: TextStyle(color: dc.accent)),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                _settingsSectionHeader('Audio & Equalizer'),
                SliverToBoxAdapter(
                  child: ListTile(
                    leading: Icon(Icons.equalizer_rounded, color: dc.accent),
                    title: Text('Equalizer, Bass & Loudness', style: TextStyle(color: dc.textPrimary, fontSize: 14)),
                    subtitle: Text(
                      _service.eqEnabled
                          ? 'Active: ${_service.eqPreset}'
                              '${_service.bassBoost > 0 ? " + Bass ${(_service.bassBoost * 100).round()}%" : ""}'
                              '${_service.loudnessGain > 0 ? " + Loudness ${(_service.loudnessGain * 100).round()}%" : ""}'
                          : 'Off (Tap to tune 5-band EQ & gain)',
                      style: TextStyle(color: dc.textMuted, fontSize: 12),
                    ),
                    trailing: Switch(
                      value: _service.eqEnabled,
                      activeColor: dc.accent,
                      onChanged: (v) async {
                        await _service.setEqEnabled(v);
                        setDlg(() {});
                      },
                    ),
                    onTap: () => _openEqualizerSheet(ctx, setDlg),
                  ),
                ),
                SliverToBoxAdapter(
                  child: SwitchListTile(
                    secondary: Icon(Icons.compare_arrows_rounded, color: dc.accent),
                    title: Text('Crossfade Transitions', style: TextStyle(color: dc.textPrimary, fontSize: 14)),
                    subtitle: Text(
                      _service.crossfadeEnabled
                          ? 'Smooth fade out (${_service.crossfadeSec}s before end)'
                          : 'Gapless direct transitions',
                      style: TextStyle(color: dc.textMuted, fontSize: 12),
                    ),
                    value: _service.crossfadeEnabled,
                    activeColor: dc.accent,
                    onChanged: (v) {
                      _service.setCrossfade(v);
                      setDlg(() {});
                    },
                  ),
                ),
                SliverToBoxAdapter(
                  child: _settingsTile(
                    Icons.speed_rounded,
                    'Playback speed: ${_service.player.speed}x',
                    () => _speedSheet(),
                  ),
                ),
                SliverToBoxAdapter(
                  child: _settingsTile(
                    Icons.tune_rounded,
                    'Audio buffer: ${_service.bufferMs}ms',
                    () => _showBufferPicker(ctx, setDlg),
                  ),
                ),
                SliverToBoxAdapter(
                  child: _settingsTile(
                    Icons.bedtime_outlined,
                    _service.hasTimer
                        ? 'Sleep timer: ${_service.timerMinutes}m remaining (10s fade-out)'
                        : 'Sleep timer: Off',
                    () => _timerSheet(),
                  ),
                ),
                _settingsSectionHeader('Library & Scanner'),
                SliverToBoxAdapter(
                  child: _settingsTile(
                    Icons.sort_rounded,
                    'Default sort: ${_sortLabel(_service.sortMode)}',
                    () => _showSortPicker(ctx, setDlg),
                  ),
                ),
                SliverToBoxAdapter(
                  child: SwitchListTile(
                    secondary: Icon(Icons.filter_alt_outlined, color: dc.accent),
                    title: Text('Skip short clips (< 30s)', style: TextStyle(color: dc.textPrimary, fontSize: 14)),
                    subtitle: Text(
                      'Hide ringtones, notifications, and voice notes during scan',
                      style: TextStyle(color: dc.textMuted, fontSize: 12),
                    ),
                    value: _service.skipShortAudio,
                    activeColor: dc.accent,
                    onChanged: (v) {
                      _service.setSkipShortAudio(v);
                      _service.scanAllSongs(force: true);
                      setDlg(() {});
                    },
                  ),
                ),
                _settingsSectionHeader('Lyrics & Studio'),
                SliverToBoxAdapter(
                  child: SwitchListTile(
                    secondary: Icon(Icons.cloud_download_outlined, color: dc.accent),
                    title: Text('Auto-search online synced lyrics', style: TextStyle(color: dc.textPrimary, fontSize: 14)),
                    subtitle: Text(
                      'Queries lrclib.net / lyrics.ovh when offline .lrc is missing',
                      style: TextStyle(color: dc.textMuted, fontSize: 12),
                    ),
                    value: _service.autoFetchLyrics,
                    activeColor: dc.accent,
                    onChanged: (v) {
                      _service.setAutoFetchLyrics(v);
                      setDlg(() {});
                    },
                  ),
                ),
                SliverToBoxAdapter(
                  child: SwitchListTile(
                    secondary: Icon(Icons.save_alt_rounded, color: dc.accent),
                    title: Text('Save fetched lyrics to MakawLyrics folder', style: TextStyle(color: dc.textPrimary, fontSize: 14)),
                    subtitle: Text(
                      'Caches downloaded .lrc files locally for offline use & sharing',
                      style: TextStyle(color: dc.textMuted, fontSize: 12),
                    ),
                    value: _service.saveLrcToFolder,
                    activeColor: dc.accent,
                    onChanged: (v) {
                      _service.setSaveLrcToFolder(v);
                      setDlg(() {});
                    },
                  ),
                ),
              if (_service.currentSong != null)
                SliverToBoxAdapter(
                  child: _settingsTile(
                    Icons.timer_outlined,
                    'Open Lyrics Creator for current song',
                    () {
                      Navigator.pop(ctx);
                      _openLyricsCreator();
                    },
                  ),
                ),
              SliverToBoxAdapter(
                child: _settingsTile(
                  Icons.folder_open_rounded,
                  'Browse MakawLyrics (.lrc) folder',
                  () {
                    Navigator.pop(ctx);
                    _openMakawLyricsFolder();
                  },
                ),
              ),
              _settingsSectionHeader('System & Info'),
              SliverToBoxAdapter(
                child: _settingsTile(
                  Icons.notifications_none_rounded,
                  'Media Notification: ${_service.notificationStatus}',
                  () => _showAbout(ctx),
                ),
              ),
              SliverToBoxAdapter(
                child: _settingsTile(Icons.info_outline_rounded, 'About Echo (Music)', () => _showAbout(ctx)),
              ),
              const SliverToBoxAdapter(child: SizedBox(height: 36)),
            ],
          ),
        );
        },
      ),
    );
  }

  Widget _settingsSectionHeader(String title) {
    return SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
        child: Text(
          title.toUpperCase(),
          style: const TextStyle(
            color: Color(0xFF818CF8),
            fontSize: 11,
            fontWeight: FontWeight.w700,
            letterSpacing: 1.0,
          ),
        ),
      ),
    );
  }

  void _openEqualizerSheet(BuildContext parentCtx, void Function(void Function()) parentSetDlg) {
    final parentColors = MakawColors.of(parentCtx);
    showModalBottomSheet(
      context: parentCtx,
      backgroundColor: parentColors.surface,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setEqState) {
          final dc = MakawColors.of(ctx);
          final bands = _service.eqBandDb;
          final freqs = _service.eqFreqsHz;
          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.equalizer_rounded, color: dc.accent),
                      const SizedBox(width: 8),
                      Text(
                        'Equalizer & Tone',
                        style: TextStyle(color: dc.textPrimary, fontSize: 17, fontWeight: FontWeight.w700),
                      ),
                      const Spacer(),
                      Switch(
                        value: _service.eqEnabled,
                        activeColor: dc.accent,
                        onChanged: (v) async {
                          await _service.setEqEnabled(v);
                          setEqState(() {});
                          parentSetDlg(() {});
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: MusicPlayerService.eqPresets.keys.map((preset) {
                      final active = _service.eqPreset == preset;
                      return ChoiceChip(
                        label: Text(preset),
                        selected: active,
                        selectedColor: dc.accent,
                        backgroundColor: dc.surfaceAlt,
                        labelStyle: TextStyle(
                          color: active ? Colors.white : dc.textSecondary,
                          fontSize: 12,
                          fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                        ),
                        onSelected: (_) async {
                          await _service.applyEqPreset(preset);
                          setEqState(() {});
                          parentSetDlg(() {});
                        },
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('Bass Boost', style: TextStyle(color: dc.textSecondary, fontSize: 13)),
                      Text('${(_service.bassBoost * 100).round()}%', style: TextStyle(color: dc.accent, fontSize: 12, fontWeight: FontWeight.w700)),
                    ],
                  ),
                  Slider(
                    value: _service.bassBoost,
                    min: 0.0,
                    max: 1.0,
                    activeColor: dc.accent,
                    inactiveColor: dc.borderStrong,
                    onChanged: (v) async {
                      await _service.setBassBoost(v);
                      setEqState(() {});
                      parentSetDlg(() {});
                    },
                  ),
                  const SizedBox(height: 6),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('Loudness Boost', style: TextStyle(color: dc.textSecondary, fontSize: 13)),
                      Text('${(_service.loudnessGain * 100).round()}%', style: TextStyle(color: dc.accent, fontSize: 12, fontWeight: FontWeight.w700)),
                    ],
                  ),
                  Slider(
                    value: _service.loudnessGain,
                    min: 0.0,
                    max: 1.0,
                    activeColor: dc.accent,
                    inactiveColor: dc.borderStrong,
                    onChanged: (v) async {
                      await _service.setLoudnessGain(v);
                      setEqState(() {});
                      parentSetDlg(() {});
                    },
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    height: 185,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: List.generate(bands.length, (i) {
                        final hz = i < freqs.length ? freqs[i] : 1000;
                        final label = hz >= 1000 ? '${(hz / 1000).toStringAsFixed(hz % 1000 == 0 ? 0 : 1)}k' : '${hz}Hz';
                        final db = bands[i].clamp(-12.0, 12.0);
                        return Expanded(
                          child: Column(
                            children: [
                              Text('${db >= 0 ? '+' : ''}${db.toStringAsFixed(0)}', style: TextStyle(color: dc.textSecondary, fontSize: 10)),
                              Expanded(
                                child: RotatedBox(
                                  quarterTurns: -1,
                                  child: Slider(
                                    value: db,
                                    min: -12.0,
                                    max: 12.0,
                                    activeColor: _service.eqEnabled ? dc.accent : dc.borderStrong,
                                    inactiveColor: dc.divider,
                                    onChanged: (val) async {
                                      await _service.setEqBandDb(i, val);
                                      setEqState(() {});
                                      parentSetDlg(() {});
                                    },
                                  ),
                                ),
                              ),
                              Text(label, style: TextStyle(color: dc.textMuted, fontSize: 10.5)),
                            ],
                          ),
                        );
                      }),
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

  String _sortLabel(String mode) {
    switch (mode) {
      case 'name': return 'A-Z';
      case 'name_desc': return 'Z-A';
      case 'date': return 'Newest first';
      case 'duration': return 'Longest first';
      case 'size': return 'Largest first';
      default: return 'A-Z';
    }
  }

  void _showSortPicker(BuildContext ctx, void Function(void Function()) setDlg) {
    final modes = ['name', 'name_desc', 'date', 'duration', 'size'];
    final labels = ['A-Z', 'Z-A', 'Newest first', 'Longest first', 'Largest first'];
    showDialog(
      context: ctx,
      builder: (dCtx) {
        final dc = MakawColors.of(dCtx);
        return AlertDialog(
          backgroundColor: dc.popupBg,
          title: Text('Sort Order', style: TextStyle(color: dc.textPrimary)),
          content: Column(mainAxisSize: MainAxisSize.min, children: List.generate(modes.length, (i) =>
            RadioListTile<String>(
              title: Text(labels[i], style: TextStyle(color: dc.textPrimary, fontSize: 14)),
              value: modes[i], groupValue: _service.sortMode,
              activeColor: dc.accent,
              onChanged: (v) { _service.setSortMode(v!); Navigator.pop(dCtx); setDlg(() {}); },
            ),
          )),
        );
      },
    );
  }

  void _showBufferPicker(BuildContext ctx, void Function(void Function()) setDlg) {
    final values = [500, 1000, 2000, 3000, 5000];
    showDialog(
      context: ctx,
      builder: (dCtx) {
        final dc = MakawColors.of(dCtx);
        return AlertDialog(
          backgroundColor: dc.popupBg,
          title: Text('Audio Buffer', style: TextStyle(color: dc.textPrimary)),
          content: Column(mainAxisSize: MainAxisSize.min, children: values.map((v) =>
            RadioListTile<int>(
              title: Text('${v}ms', style: TextStyle(color: dc.textPrimary, fontSize: 14)),
              value: v, groupValue: _service.bufferMs,
              activeColor: dc.accent,
              onChanged: (val) { _service.setBufferMs(val!); Navigator.pop(dCtx); setDlg(() {}); },
            ),
          ).toList()),
        );
      },
    );
  }

  void _showAbout(BuildContext ctx) {
    Navigator.pop(ctx);
    showDialog(
      context: context,
      builder: (dCtx) {
        final dc = MakawColors.of(dCtx);
        return AlertDialog(
          backgroundColor: dc.popupBg,
          title: Text('Echo (Music)', style: TextStyle(color: dc.textPrimary, fontSize: 16)),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Version 1.0', style: TextStyle(color: dc.textMuted, fontSize: 13)),
            const SizedBox(height: 8),
            Text('Music player for local audio files. Supports shuffle, lyrics (LRC/plain), playlists, and more.', style: TextStyle(color: dc.textSecondary, fontSize: 13)),
          ]),
          actions: [TextButton(onPressed: () => Navigator.pop(dCtx), child: Text('Close', style: TextStyle(color: dc.accent)))],
        );
      },
    );
  }

  Widget _settingsTile(IconData icon, String label, VoidCallback onTap) {
    return ListTile(
      leading: Icon(icon, color: _c.accent, size: 22),
      title: Text(label, style: TextStyle(color: _c.textPrimary, fontSize: 14)),
      trailing: Icon(Icons.chevron_right, color: _c.textMuted, size: 20),
      onTap: onTap,
    );
  }
}

class MusicQueueSheet extends StatefulWidget {
  final MusicPlayerService service;
  final VoidCallback? onOpenPlayer;
  final VoidCallback? onOpenSource;
  const MusicQueueSheet({
    super.key,
    required this.service,
    this.onOpenPlayer,
    this.onOpenSource,
  });

  @override
  State<MusicQueueSheet> createState() => _MusicQueueSheetState();
}

class _MusicQueueSheetState extends State<MusicQueueSheet> {
  MusicPlayerService get _service => widget.service;

  @override
  void initState() {
    super.initState();
    _service.addListener(_onChange);
  }

  @override
  void dispose() {
    _service.removeListener(_onChange);
    super.dispose();
  }

  void _onChange() {
    if (mounted) setState(() {});
  }

  String _fmtDurMs(int ms) {
    if (ms <= 0) return '';
    final d = Duration(milliseconds: ms);
    final m = d.inMinutes;
    final s = (d.inSeconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    final s = _service;
    final cur = s.currentSong;
    final upNext = s.currentIndex >= 0 && s.currentIndex + 1 < s.queue.length
        ? s.queue.sublist(s.currentIndex + 1)
        : <SongInfo>[];

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.72,
      maxChildSize: 0.94,
      minChildSize: 0.45,
      builder: (_, scrollCtrl) => Container(
        decoration: const BoxDecoration(
          color: Color(0xFF0F0F1A),
          borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
          border: Border(top: BorderSide(color: Color(0xFF283148), width: 1)),
        ),
        child: Column(
          children: [
            // ── Drag Handle ──
            Container(
              margin: const EdgeInsets.only(top: 10),
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.22),
                borderRadius: BorderRadius.circular(2),
              ),
            ),

            // ── Header ──
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 12, 8),
              child: Row(
                children: [
                  const Text(
                    'Playing Queue',
                    style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(
                      color: const Color(0xFF818CF8).withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      '${s.queue.length} tracks',
                      style: const TextStyle(color: Color(0xFF818CF8), fontSize: 11.5, fontWeight: FontWeight.w600),
                    ),
                  ),
                  const Spacer(),
                  if (widget.onOpenPlayer != null)
                    TextButton.icon(
                      onPressed: widget.onOpenPlayer,
                      style: TextButton.styleFrom(
                        foregroundColor: const Color(0xFF818CF8),
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        minimumSize: Size.zero,
                      ),
                      icon: const Icon(Icons.open_in_full_rounded, size: 15),
                      label: const Text('Player', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                    ),
                  if (s.queue.isNotEmpty)
                    IconButton(
                      icon: Icon(Icons.playlist_add_check_rounded, color: Colors.white.withValues(alpha: 0.6), size: 22),
                      onPressed: () => _saveQueueAsPlaylist(s),
                      tooltip: 'Save as Playlist',
                    ),
                  if (s.queue.isNotEmpty)
                    IconButton(
                      icon: Icon(Icons.delete_outline_rounded, color: Colors.white.withValues(alpha: 0.5), size: 20),
                      onPressed: () {
                        s.clearQueue();
                        Navigator.pop(context);
                      },
                      tooltip: 'Clear Queue',
                    ),
                ],
              ),
            ),

            // ── Queue source context ──
            if (s.playContext != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 12, 8),
                child: Row(
                  children: [
                    Icon(
                      s.playContext!.isDiscover
                          ? Icons.explore_rounded
                          : s.playContext!.playlistId.startsWith('downloads')
                              ? Icons.download_done_rounded
                              : Icons.queue_music_rounded,
                      size: 15,
                      color: const Color(0xFF818CF8),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        'Playing from ${(s.playContext!.sourceLabel.isNotEmpty && s.playContext!.sourceLabel != s.playContext!.label) ? '${s.playContext!.sourceLabel} · ' : ''}${s.playContext!.label}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    if (widget.onOpenSource != null)
                      TextButton(
                        onPressed: widget.onOpenSource,
                        style: TextButton.styleFrom(
                          foregroundColor: const Color(0xFF818CF8),
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 2),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        child: const Text('View',
                            style: TextStyle(
                                fontSize: 12, fontWeight: FontWeight.w700)),
                      ),
                  ],
                ),
              ),

            // ── Scrollable Content ──
            Expanded(
              child: ListView(
                controller: scrollCtrl,
                padding: EdgeInsets.only(bottom: MediaQuery.of(context).padding.bottom + 24),
                children: [
                  // ── NOW PLAYING Section ──
                  if (cur != null) ...[
                    _sectionHeader('NOW PLAYING'),
                    _queueItem(cur, s.currentIndex, isPlaying: true),
                  ],

                  // ── UP NEXT Section ──
                  if (upNext.isNotEmpty) ...[
                    _sectionHeader('UP NEXT (${upNext.length})'),
                    ReorderableListView.builder(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      buildDefaultDragHandles: false,
                      itemCount: upNext.length,
                      onReorder: (oldIdx, newIdx) => _reorderQueue(
                        s,
                        oldIdx + s.currentIndex + 1,
                        newIdx + s.currentIndex + 1,
                      ),
                      itemBuilder: (_, i) {
                        final realIdx = i + s.currentIndex + 1;
                        return _queueItem(upNext[i], realIdx, key: ValueKey('${upNext[i].id}_$realIdx'));
                      },
                    ),
                  ],

                  // ── AUTO-PLAY & PLAYBACK MODES Section ──
                  _sectionHeader('PLAYBACK MODE'),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                    child: Row(
                      children: [
                        Expanded(
                          child: InkWell(
                            onTap: s.cycleLoopMode,
                            borderRadius: BorderRadius.circular(12),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                              decoration: BoxDecoration(
                                color: s.loopMode != LoopMode.off
                                    ? const Color(0xFF818CF8).withValues(alpha: 0.14)
                                    : const Color(0xFF161D30),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: s.loopMode != LoopMode.off
                                      ? const Color(0xFF818CF8).withValues(alpha: 0.4)
                                      : Colors.white10,
                                ),
                              ),
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(
                                    s.loopMode == LoopMode.one ? Icons.repeat_one_rounded : Icons.repeat_rounded,
                                    color: s.loopMode != LoopMode.off ? const Color(0xFF818CF8) : Colors.white54,
                                    size: 17,
                                  ),
                                  const SizedBox(width: 6),
                                  Text(
                                    s.loopMode == LoopMode.one
                                        ? 'Repeat One'
                                        : s.loopMode == LoopMode.all
                                            ? 'Repeat All'
                                            : 'Repeat Off',
                                    style: TextStyle(
                                      color: s.loopMode != LoopMode.off ? Colors.white : Colors.white60,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: InkWell(
                            onTap: s.toggleShuffle,
                            borderRadius: BorderRadius.circular(12),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                              decoration: BoxDecoration(
                                color: s.isShuffled
                                    ? const Color(0xFF818CF8).withValues(alpha: 0.14)
                                    : const Color(0xFF161D30),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: s.isShuffled
                                      ? const Color(0xFF818CF8).withValues(alpha: 0.4)
                                      : Colors.white10,
                                ),
                              ),
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(
                                    Icons.shuffle_rounded,
                                    color: s.isShuffled ? const Color(0xFF818CF8) : Colors.white54,
                                    size: 17,
                                  ),
                                  const SizedBox(width: 6),
                                  Text(
                                    s.isShuffled ? 'Smart Shuffle' : 'In Order',
                                    style: TextStyle(
                                      color: s.isShuffled ? Colors.white : Colors.white60,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  if (s.isShuffled) ...[
                                    const SizedBox(width: 4),
                                    IconButton(
                                      icon: const Icon(Icons.refresh_rounded,
                                          size: 16),
                                      tooltip: 'Reshuffle',
                                      visualDensity: VisualDensity.compact,
                                      constraints: const BoxConstraints(
                                          minWidth: 28, minHeight: 28),
                                      padding: EdgeInsets.zero,
                                      color: const Color(0xFF818CF8),
                                      onPressed: s.reshuffle,
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),

                  if (s.queue.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 48),
                      child: Center(
                        child: Column(
                          children: [
                            Icon(Icons.queue_music, color: Colors.white.withValues(alpha: 0.15), size: 48),
                            const SizedBox(height: 12),
                            Text('Queue is empty', style: TextStyle(color: Colors.white.withValues(alpha: 0.3), fontSize: 14)),
                            const SizedBox(height: 4),
                            Text('Play a song to start', style: TextStyle(color: Colors.white.withValues(alpha: 0.2), fontSize: 12)),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _sectionHeader(String label) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
      child: Text(
        label,
        style: TextStyle(
          color: Colors.white.withValues(alpha: 0.42),
          fontSize: 11,
          fontWeight: FontWeight.w700,
          letterSpacing: 1.1,
        ),
      ),
    );
  }

  Widget _queueItem(SongInfo song, int index, {bool isPlaying = false, Key? key}) {
    final durStr = _fmtDurMs(song.duration);
    final reorderIndex = isPlaying ? index : (index - (_service.currentIndex + 1));

    return ReorderableDelayedDragStartListener(
      key: key ?? ValueKey('${song.id}_$index'),
      index: reorderIndex.clamp(0, _service.queue.length),
      enabled: !isPlaying,
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
        decoration: BoxDecoration(
          color: isPlaying ? const Color(0xFF818CF8).withValues(alpha: 0.12) : Colors.transparent,
          borderRadius: BorderRadius.circular(12),
        ),
        child: ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
          leading: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (!isPlaying)
                ReorderableDragStartListener(
                  index: reorderIndex.clamp(0, _service.queue.length),
                  child: Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: Icon(Icons.drag_handle_rounded, color: Colors.white.withValues(alpha: 0.28), size: 20),
                  ),
                ),
              Stack(
                alignment: Alignment.center,
                children: [
                  MediaArtworkWidget(
                    filePath: song.filePath,
                    artworkUrl: song.artworkUrl,
                    isVideo: false,
                    width: 44,
                    height: 44,
                    borderRadius: BorderRadius.circular(10),
                    fallbackColor: const Color(0xFF1E293B),
                    iconColor: const Color(0xFF818CF8),
                  ),
                  if (isPlaying)
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.48),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Center(
                        child: MusicVisualizerBars(
                          isPlaying: _service.isPlaying,
                          color: const Color(0xFF818CF8),
                          height: 14,
                          barWidth: 2.5,
                          spacing: 2,
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
          title: Text(
            song.displayTitle,
            style: TextStyle(
              color: isPlaying ? const Color(0xFFA5B4FC) : Colors.white,
              fontSize: 14,
              fontWeight: isPlaying ? FontWeight.w700 : FontWeight.w500,
            ),
            overflow: TextOverflow.ellipsis,
            maxLines: 1,
          ),
          subtitle: Text(
            '${song.displayArtist}${song.formatBadge.isNotEmpty ? " · ${song.formatBadge}" : ""}${durStr.isNotEmpty ? " · $durStr" : ""}',
            style: TextStyle(color: Colors.white.withValues(alpha: 0.5), fontSize: 11.5),
            overflow: TextOverflow.ellipsis,
            maxLines: 1,
          ),
          trailing: isPlaying
              ? IconButton(
                  icon: Icon(
                    _service.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                    color: const Color(0xFF818CF8),
                    size: 24,
                  ),
                  onPressed: _service.togglePlayPause,
                )
              : IconButton(
                  icon: Icon(Icons.close_rounded, color: Colors.white.withValues(alpha: 0.35), size: 18),
                  onPressed: () => _service.removeFromQueue(index),
                  tooltip: 'Remove from Queue',
                ),
          onTap: () => _service.playFromQueue(index),
        ),
      ),
    );
  }

  void _reorderQueue(MusicPlayerService s, int oldIdx, int newIdx) {
    s.reorderQueue(oldIdx, newIdx);
  }

  void _saveQueueAsPlaylist(MusicPlayerService s) {
    final ctrl = TextEditingController(text: 'Queue ${DateTime.now().month}/${DateTime.now().day}');
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1A1A2E),
        title: const Text('Save Queue as Playlist', style: TextStyle(color: Colors.white, fontSize: 16)),
        content: TextField(
          controller: ctrl, autofocus: true,
          style: const TextStyle(color: Colors.white),
          decoration: const InputDecoration(
            hintText: 'Playlist name',
            hintStyle: TextStyle(color: Color(0xFF94A3B8)),
            enabledBorder: UnderlineInputBorder(borderSide: BorderSide(color: Color(0xFF2A2A4E))),
            focusedBorder: UnderlineInputBorder(borderSide: BorderSide(color: Color(0xFF818CF8))),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          TextButton(
            onPressed: () {
              if (ctrl.text.isNotEmpty) {
                final ids = s.queue.map((sq) => sq.id).toList();
                for (final id in ids) {
                  s.addToPlaylist(ctrl.text, id);
                }
                Navigator.pop(ctx);
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                  content: Text('Saved ${ids.length} tracks to "${ctrl.text}"'),
                  backgroundColor: const Color(0xFF1A1A2E),
                  behavior: SnackBarBehavior.floating,
                ));
              }
            },
            child: const Text('Save', style: TextStyle(color: Color(0xFF818CF8))),
          ),
        ],
      ),
    );
  }
}
