import 'package:flutter/material.dart';

import '../../../../core/theme/makaw_theme.dart';
import '../../../../core/ui/makaw_toast.dart';
import '../../data/services/echo_discover/echo_catalog.dart';
import '../../data/services/echo_discover/echo_discover_service.dart';
import '../../data/services/echo_discover/echo_playlist_download_manager.dart';
import '../../data/services/music_player_service.dart';

/// Echo Discover & Charts (`AN-PARITY-ECHODISCOVER`): region-aware curated
/// chart playlists from the shared provider contract, with per-track
/// availability badges, 30s previews, local-library playback, and
/// one-click offline MP3 playlist downloads.
class EchoDiscoverView extends StatefulWidget {
  final EchoDiscoverService discover;
  final MusicPlayerService music;
  final VoidCallback? onOpenDownloads;
  final VoidCallback? onOpenLibrary;
  final VoidCallback? onOpenQueue;

  const EchoDiscoverView({
    super.key,
    required this.discover,
    required this.music,
    this.onOpenDownloads,
    this.onOpenLibrary,
    this.onOpenQueue,
  });

  @override
  State<EchoDiscoverView> createState() => _EchoDiscoverViewState();
}

class _EchoDiscoverViewState extends State<EchoDiscoverView> {
  String _region = EchoRegions.global;
  late Future<List<EchoCuratedPlaylist>> _future;
  final TextEditingController _searchCtrl = TextEditingController();
  bool _searching = false;
  String? _genre;
  String? _template;

  static const Map<String, IconData> _templateIcons = {
    'best_of': Icons.auto_awesome_rounded,
    'top_year': Icons.trending_up_rounded,
    'awards': Icons.emoji_events_rounded,
    'trending': Icons.local_fire_department_rounded,
    'new_releases': Icons.fiber_new_rounded,
    'essentials': Icons.all_inclusive_rounded,
  };

  MakawColors get _c => MakawColors.of(context);

  @override
  void initState() {
    super.initState();
    _future = widget.discover.fetchCharts(_region);
  }

  void _reload({bool force = false}) {
    setState(() {
      if (_template != null) {
        _future = widget.discover
            .fetchPlaylistTemplate(_template!, region: _region);
      } else if (_genre != null) {
        _future = widget.discover.fetchGenrePlaylists(_genre!);
      } else {
        _future =
            widget.discover.fetchCharts(_region, forceRefresh: force);
      }
    });
  }

  void _selectTemplate(String key) {
    setState(() {
      _template = _template == key ? null : key;
      _genre = null;
      _searching = false;
      _searchCtrl.clear();
      _future = _template == null
          ? widget.discover.fetchCharts(_region)
          : widget.discover
              .fetchPlaylistTemplate(_template!, region: _region);
    });
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  void _runSearch(String raw) {
    final query = raw.trim();
    setState(() {
      _genre = null;
      _template = null;
      _searching = query.isNotEmpty;
      _future = query.isEmpty
          ? widget.discover.fetchCharts(_region)
          : widget.discover.searchDiscover(query).then((p) => [p]);
    });
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 2),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _searchCtrl,
                  textInputAction: TextInputAction.search,
                  onSubmitted: _runSearch,
                  style: TextStyle(color: _c.textPrimary),
                  decoration: InputDecoration(
                    hintText: 'Search songs, artists…',
                    hintStyle: TextStyle(color: _c.textMuted),
                    prefixIcon: Icon(Icons.search_rounded,
                        color: _c.textMuted, size: 19),
                    filled: true,
                    fillColor: _c.surfaceAlt,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(24),
                      borderSide: BorderSide(color: _c.borderStrong),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(24),
                      borderSide: BorderSide(color: _c.borderStrong),
                    ),
                    contentPadding:
                        const EdgeInsets.symmetric(vertical: 10),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              IconButton(
                icon: Icon(Icons.search_rounded, color: _c.accentIndigo),
                tooltip: 'Search',
                onPressed: () => _runSearch(_searchCtrl.text),
              ),
              if (_searching)
                IconButton(
                  icon: Icon(Icons.close_rounded, color: _c.textSecondary),
                  tooltip: 'Clear search',
                  onPressed: () {
                    _searchCtrl.clear();
                    _runSearch('');
                  },
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
          child: Row(
            children: [
              for (final region in EchoRegions.all) ...[
                ChoiceChip(
                  label: Text(region),
                  selected: _region == region,
                  onSelected: (_) {
                    _searchCtrl.clear();
                    setState(() {
                      _region = region;
                      _searching = false;
                      _genre = null;
                      _future = _template == null
                          ? widget.discover.fetchCharts(region)
                          : widget.discover.fetchPlaylistTemplate(_template!,
                              region: region);
                    });
                  },
                ),
                const SizedBox(width: 8),
              ],
              const Spacer(),
              IconButton(
                icon: Icon(
                    widget.discover.offlineMode
                        ? Icons.wifi_off_rounded
                        : Icons.wifi_rounded,
                    color: _c.textSecondary),
                tooltip: widget.discover.offlineMode
                    ? 'Offline mode on — tap to go online'
                    : 'Offline mode — serve cached charts only',
                onPressed: () async {
                  await widget.discover
                      .setOfflineMode(!widget.discover.offlineMode);
                  if (!mounted) return;
                  setState(() {});
                  _reload(force: true);
                },
              ),
              IconButton(
                icon: Icon(Icons.refresh_rounded, color: _c.textSecondary),
                tooltip: 'Refresh',
                onPressed: () => _reload(force: true),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 6, 14, 2),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final g in const [
                  'Electronic',
                  'Rock',
                  'Pop',
                  'Jazz',
                  'Classical',
                  'Ambient',
                  'Latin',
                  'Afrobeats',
                  'Amapiano',
                  'Hip-Hop',
                ]) ...[
                  ChoiceChip(
                    label: Text(g),
                    selected: _genre == g,
                    onSelected: (_) {
                      setState(() {
                        _genre = g;
                        _template = null;
                        _searching = false;
                        _future = widget.discover.fetchGenrePlaylists(g);
                      });
                    },
                  ),
                  const SizedBox(width: 8),
                ],
              ],
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 4, 14, 2),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                Text('Playlists',
                    style: TextStyle(
                        color: _c.textSecondary,
                        fontSize: 12,
                        fontWeight: FontWeight.w700)),
                const SizedBox(width: 8),
                for (final entry
                    in EchoDiscoverService.playlistTemplates.entries) ...[
                  FilterChip(
                    avatar: Icon(
                      _templateIcons[entry.key] ?? Icons.queue_music_rounded,
                      size: 16,
                    ),
                    label: Text(entry.value),
                    selected: _template == entry.key,
                    onSelected: (_) => _selectTemplate(entry.key),
                  ),
                  const SizedBox(width: 8),
                ],
              ],
            ),
          ),
        ),
        if (widget.discover.offlineMode)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 2, 14, 6),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                'Offline mode — showing cached charts',
                style: TextStyle(color: _c.textMuted, fontSize: 12),
              ),
            ),
          ),
        Expanded(
          child: FutureBuilder<List<EchoCuratedPlaylist>>(
            future: _future,
            builder: (ctx, snap) {
              if (snap.connectionState == ConnectionState.waiting) {
                return const Center(child: CircularProgressIndicator());
              }
              final playlists = snap.data ?? const <EchoCuratedPlaylist>[];
              if (playlists.isEmpty) {
                return Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.wifi_off_rounded,
                            color: _c.textMuted, size: 44),
                        const SizedBox(height: 12),
                        Text(
                            _template != null
                                ? 'No playlists right now'
                                : 'No charts right now',
                            style: TextStyle(
                                color: _c.textPrimary,
                                fontSize: 15,
                                fontWeight: FontWeight.w700)),
                        const SizedBox(height: 6),
                        Text(
                          'Check your connection and refresh, or enable a self-hosted source in Settings.',
                          textAlign: TextAlign.center,
                          style:
                              TextStyle(color: _c.textMuted, fontSize: 12),
                        ),
                        const SizedBox(height: 12),
                        FilledButton.icon(
                          onPressed: () => _reload(force: true),
                          icon: const Icon(Icons.refresh_rounded, size: 17),
                          label: const Text('Refresh'),
                        ),
                      ],
                    ),
                  ),
                );
              }
              return AnimatedBuilder(
                animation: widget.music,
                builder: (_, __) => ListView.builder(
                  padding: const EdgeInsets.all(12),
                  itemCount: playlists.length,
                  itemBuilder: (_, i) => _playlistCard(playlists[i]),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  bool _isPlaylistPlaying(EchoCuratedPlaylist playlist) {
    final ctx = widget.music.playContext;
    if (ctx == null || !ctx.isDiscover) return false;
    return ctx.playlistId == playlist.id || ctx.title == playlist.title;
  }

  int _savedCount(EchoCuratedPlaylist playlist) =>
      playlist.tracks.where((t) => _isTrackSaved(t)).length;

  bool _isTrackSaved(EchoCatalogTrack track) {
    if (track.isDownloaded || track.isInLocalLibrary) return true;
    for (final job in widget.discover.manager.jobs) {
      for (final t in job.tracks) {
        if (t.trackId == track.id &&
            (t.status == EchoTrackJobStatus.completed ||
                t.status == EchoTrackJobStatus.skippedExisting)) {
          return true;
        }
      }
    }
    return false;
  }

  Widget _cover(String? url, double size) {
    final fallback = Container(
      width: size,
      height: size,
      color: _c.surfaceHigh,
      child: Icon(Icons.music_note_rounded, color: _c.textMuted),
    );
    if (url == null || url.isEmpty) return fallback;
    return ClipRRect(
      borderRadius: BorderRadius.circular(size * 0.16),
      child: Image.network(
        url,
        width: size,
        height: size,
        fit: BoxFit.cover,
        errorBuilder: (_, __, ___) => fallback,
        loadingBuilder: (_, child, progress) =>
            progress == null ? child : fallback,
      ),
    );
  }

  Widget _playlistCard(EchoCuratedPlaylist playlist) {
    final playing = _isPlaylistPlaying(playlist);
    final saved = _savedCount(playlist);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: playing
            ? _c.accentIndigo.withValues(alpha: 0.12)
            : _c.surfaceAlt,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(
            color: playing ? _c.accentIndigo : _c.borderStrong,
            width: playing ? 1.3 : 1,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: ListTile(
          onTap: () => _showPlaylistSheet(playlist),
          contentPadding: const EdgeInsets.fromLTRB(12, 4, 8, 4),
          leading: _cover(playlist.coverArtUrl, 52),
          title: Row(
            children: [
              Expanded(
                child: Text(playlist.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        color: _c.textPrimary,
                        fontSize: 14,
                        fontWeight: FontWeight.w700)),
              ),
              if (playing) ...[
                const SizedBox(width: 6),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: _c.accentIndigo.withValues(alpha: 0.18),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.graphic_eq_rounded,
                          size: 12, color: _c.accentIndigo),
                      const SizedBox(width: 3),
                      Text('Playing',
                          style: TextStyle(
                              color: _c.accentIndigo,
                              fontSize: 10,
                              fontWeight: FontWeight.w700)),
                    ],
                  ),
                ),
              ],
            ],
          ),
          subtitle: Text(
              '${playlist.sourceBadge} · ${playlist.trackCountBadge}'
              '${saved > 0 ? ' · $saved saved' : ''}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: _c.textMuted, fontSize: 12)),
          trailing: Icon(
            playing
                ? Icons.play_circle_filled_rounded
                : Icons.chevron_right_rounded,
            color: playing ? _c.accentIndigo : _c.textMuted,
          ),
        ),
      ),
    );
  }

  void _showPlaylistSheet(EchoCuratedPlaylist playlist) {
    // Capture everything the sheet needs before showing: switching sub-mode
    // or opening the player can dispose this State while the sheet animates.
    final c = _c;
    final rootCtx = Navigator.of(context, rootNavigator: true).context;
    showModalBottomSheet(
      context: context,
      backgroundColor: c.surface,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) => _EchoPlaylistSheet(
        playlist: playlist,
        colors: c,
        music: widget.music,
        discover: widget.discover,
        rootCtx: rootCtx,
        region: _region,
        onOpenDownloads: widget.onOpenDownloads,
        onOpenLibrary: widget.onOpenLibrary,
        onOpenQueue: widget.onOpenQueue,
      ),
    );
  }
}

/// Playlist detail sheet with live controls: tapping a track starts the
/// whole playlist immediately (shuffled by default), play/pause reflects
/// the shared player state, downloads show inline progress under each track
/// tile, and already-downloaded tracks are detected and skipped.
class _EchoPlaylistSheet extends StatefulWidget {
  final EchoCuratedPlaylist playlist;
  final MakawColors colors;
  final MusicPlayerService music;
  final EchoDiscoverService discover;
  final BuildContext rootCtx;
  final String region;
  final VoidCallback? onOpenDownloads;
  final VoidCallback? onOpenLibrary;
  final VoidCallback? onOpenQueue;

  const _EchoPlaylistSheet({
    required this.playlist,
    required this.colors,
    required this.music,
    required this.discover,
    required this.rootCtx,
    required this.region,
    this.onOpenDownloads,
    this.onOpenLibrary,
    this.onOpenQueue,
  });

  @override
  State<_EchoPlaylistSheet> createState() => _EchoPlaylistSheetState();
}

class _EchoPlaylistSheetState extends State<_EchoPlaylistSheet> {
  String? _resolvingId;

  MakawColors get _c => widget.colors;

  bool _isTrackCurrent(EchoCatalogTrack track) {
    final current = widget.music.currentSong;
    if (current == null) return false;
    final song = widget.discover.songForTrack(track);
    if (current.id == song.id) return true;
    if (song.filePath.isNotEmpty && current.filePath == song.filePath) {
      return true;
    }
    return current.title == song.title &&
        current.artist == song.artist &&
        (current.isStream || song.isStream);
  }

  bool _isPlaylistContextActive() {
    final ctx = widget.music.playContext;
    if (ctx == null) return false;
    return (ctx.isDiscover &&
            (ctx.playlistId == widget.playlist.id ||
                ctx.title == widget.playlist.title)) ||
        (!ctx.isDiscover && ctx.title == widget.playlist.title);
  }

  List<({EchoCatalogTrack track, SongInfo song})> _playableTracks() {
    final out = <({EchoCatalogTrack track, SongInfo song})>[];
    for (final track in widget.playlist.tracks) {
      if (!widget.discover.isPlayableTrack(track)) continue;
      out.add((track: track, song: widget.discover.songForTrack(track)));
    }
    return out;
  }

  void _playTrack(EchoCatalogTrack track) {
    final playable = _playableTracks();
    final idx = playable.indexWhere((e) => e.track.id == track.id);
    if (idx < 0) {
      MakawToast.warning(
        widget.rootCtx,
        'No playable stream or local file for this track',
        title: 'Not playable',
      );
      return;
    }
    final music = widget.music;
    if (_isTrackCurrent(track)) {
      music.togglePlayPause();
      if (mounted) setState(() {});
      return;
    }
    music.playContextQueue(
      tracks: [for (final e in playable) e.song],
      startIndex: idx,
      context: PlaybackContext(
        playlistId: widget.playlist.id,
        title: widget.playlist.title,
        sourceName: widget.playlist.sourceName,
        isDiscover: true,
      ),
      shuffle: true,
    );
    MakawToast.info(
      widget.rootCtx,
      '${track.title} · ${playable.length} tracks shuffled',
      title: 'Playing from ${widget.playlist.title}',
      actionLabel: 'Player',
      onAction: () => music.setShowNowPlaying(true),
    );
    if (mounted) setState(() {});
  }

  void _playAll() {
    final playable = _playableTracks();
    if (playable.isEmpty) {
      MakawToast.warning(widget.rootCtx, 'No playable tracks in this playlist',
          title: 'Nothing to play');
      return;
    }
    widget.music.playContextQueue(
      tracks: [for (final e in playable) e.song],
      startIndex: 0,
      context: PlaybackContext(
        playlistId: widget.playlist.id,
        title: widget.playlist.title,
        sourceName: widget.playlist.sourceName,
        isDiscover: true,
      ),
      shuffle: true,
    );
    MakawToast.info(
      widget.rootCtx,
      '${playable.length} tracks shuffled',
      title: 'Playing from ${widget.playlist.title}',
      actionLabel: 'Player',
      onAction: () => widget.music.setShowNowPlaying(true),
    );
    if (mounted) setState(() {});
  }

  Future<void> _downloadTrack(EchoCatalogTrack track) async {
    final single = EchoCuratedPlaylist(
      id: 'single-${track.id}',
      title: track.title,
      subtitle: track.sourceName,
      category: 'Single',
      region: widget.region,
      sourceName: track.sourceName,
      coverArtUrl: track.coverArtUrl,
      supportsFullMp3: true,
      tracks: [track],
    );
    try {
      final job = await widget.discover.downloadPlaylist(single);
      if (mounted) setState(() {});
      if (!mounted) return;
      final skipped = job.tracks
              .where((t) => t.status == EchoTrackJobStatus.skippedExisting)
              .length ==
          job.tracks.length;
      if (skipped && job.tracks.isNotEmpty) {
        MakawToast.info(widget.rootCtx, 'Already downloaded — nothing new to fetch');
      } else {
        MakawToast.success(widget.rootCtx, 'Downloading ${track.title}',
            actionLabel: 'Downloads', onAction: _openDownloads);
      }
    } catch (e) {
      MakawToast.error(widget.rootCtx, 'Could not start download: $e');
    }
  }

  Future<void> _downloadPlaylist() async {
    final playlist = widget.playlist;
    try {
      final job = await widget.discover.downloadPlaylist(playlist);
      if (!mounted) return;
      setState(() {});
      final pending = job.tracks
          .where((t) => t.status == EchoTrackJobStatus.queued ||
              t.status == EchoTrackJobStatus.downloading)
          .length;
      final skipped = job.tracks
          .where((t) => t.status == EchoTrackJobStatus.skippedExisting)
          .length;
      if (job.tracks.isEmpty) {
        MakawToast.warning(widget.rootCtx, 'No downloadable tracks in this playlist');
      } else if (pending == 0 && skipped > 0) {
        MakawToast.info(
          widget.rootCtx,
          'All $skipped tracks are already downloaded',
          title: 'Nothing new to fetch',
          actionLabel: 'Downloads',
          onAction: _openDownloads,
        );
      } else {
        MakawToast.success(
          widget.rootCtx,
          skipped > 0
              ? 'Downloading $pending new · skipping $skipped already saved'
              : 'Downloading $pending tracks',
          title: playlist.title,
          actionLabel: 'Downloads',
          onAction: _openDownloads,
        );
      }
    } catch (e) {
      MakawToast.error(widget.rootCtx, 'Could not start download: $e');
    }
  }

  void _openPlayer() {
    Navigator.of(context).pop();
    widget.music.setShowNowPlaying(true);
  }

  void _openDownloads() {
    Navigator.of(context).pop();
    widget.onOpenDownloads?.call();
  }

  void _openLibrary() {
    Navigator.of(context).pop();
    widget.onOpenLibrary?.call();
  }

  void _openQueue() {
    Navigator.of(context).pop();
    widget.onOpenQueue?.call();
  }

  bool _isSaved(EchoCatalogTrack track) {
    if (track.isDownloaded || track.isInLocalLibrary) return true;
    final found = _jobFor(track);
    if (found != null) {
      final status = found.track.status;
      return status == EchoTrackJobStatus.completed ||
          status == EchoTrackJobStatus.skippedExisting;
    }
    return false;
  }

  int _pendingDownloadCount() {
    var count = 0;
    for (final track in widget.playlist.tracks) {
      if (!track.canDownloadMp3) continue;
      if (_isSaved(track)) continue;
      count++;
    }
    return count;
  }

  ({EchoPlaylistJob job, EchoTrackJob track})? _jobFor(
      EchoCatalogTrack track) {
    for (final job in widget.discover.manager.jobs) {
      for (final t in job.tracks) {
        if (t.trackId == track.id) return (job: job, track: t);
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final playlist = widget.playlist;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.86),
        child: AnimatedBuilder(
          animation:
              Listenable.merge([widget.music, widget.discover.manager]),
          builder: (ctx, _) => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 6, 4),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: SizedBox(
                        width: 54,
                        height: 54,
                        child: playlist.coverArtUrl != null &&
                                playlist.coverArtUrl!.isNotEmpty
                            ? Image.network(
                                playlist.coverArtUrl!,
                                fit: BoxFit.cover,
                                errorBuilder: (_, __, ___) => _artFallback(),
                                loadingBuilder: (_, child, progress) =>
                                    progress == null ? child : _artFallback(),
                              )
                            : _artFallback(),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(playlist.title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  color: _c.textPrimary,
                                  fontSize: 16,
                                  fontWeight: FontWeight.w800)),
                          if (playlist.subtitle.isNotEmpty)
                            Text(playlist.subtitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                    color: _c.textSecondary, fontSize: 12)),
                          const SizedBox(height: 2),
                          Text(
                              '${playlist.sourceBadge} · ${playlist.trackCountBadge}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  color: _c.textMuted, fontSize: 11.5)),
                          if (_isPlaylistContextActive()) ...[
                            const SizedBox(height: 6),
                            Row(
                              children: [
                                Icon(Icons.graphic_eq_rounded,
                                    size: 14, color: _c.accentIndigo),
                                const SizedBox(width: 4),
                                Expanded(
                                  child: Text(
                                    'Playing from this playlist',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                        color: _c.accentIndigo,
                                        fontSize: 11,
                                        fontWeight: FontWeight.w700),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ],
                      ),
                    ),
                    IconButton(
                      icon: Icon(Icons.close_rounded, color: _c.textMuted),
                      tooltip: 'Close',
                      onPressed: () => Navigator.of(ctx).pop(),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 4),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.icon(
                      onPressed: _playAll,
                      icon: const Icon(Icons.play_arrow_rounded, size: 18),
                      label: const Text('Play All'),
                    ),
                    OutlinedButton.icon(
                      onPressed: _playableTracks().isEmpty ? null : _playAll,
                      icon: const Icon(Icons.shuffle_rounded, size: 17),
                      label: const Text('Shuffle'),
                    ),
                    OutlinedButton.icon(
                      onPressed: _openPlayer,
                      icon: const Icon(Icons.open_in_full_rounded, size: 16),
                      label: const Text('Player'),
                    ),
                    if (widget.onOpenQueue != null)
                      OutlinedButton.icon(
                        onPressed: _openQueue,
                        icon: const Icon(Icons.queue_music_rounded, size: 17),
                        label: const Text('Queue'),
                      ),
                    if (widget.onOpenLibrary != null)
                      OutlinedButton.icon(
                        onPressed: _openLibrary,
                        icon: const Icon(Icons.library_music_rounded, size: 17),
                        label: const Text('Library'),
                      ),
                    if (widget.onOpenDownloads != null)
                      OutlinedButton.icon(
                        onPressed: _openDownloads,
                        icon: const Icon(Icons.download_done_rounded, size: 17),
                        label: const Text('Downloads'),
                      ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
                child: _buildDownloadButton(),
              ),
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  padding: const EdgeInsets.only(bottom: 8),
                  itemCount: playlist.tracks.length,
                  itemBuilder: (_, i) => _trackRow(playlist.tracks[i]),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDownloadButton() {
    final pending = _pendingDownloadCount();
    final anyDownloadable =
        widget.playlist.tracks.any((t) => t.canDownloadMp3);
    final label = !anyDownloadable
        ? 'No downloadable tracks'
        : pending == 0
            ? 'All tracks already downloaded'
            : 'Download Playlist (MP3) · $pending';
    return SizedBox(
      width: double.infinity,
      child: FilledButton.icon(
        onPressed: pending == 0 ? null : _downloadPlaylist,
        icon: const Icon(Icons.download_rounded, size: 18),
        label: Text(label),
      ),
    );
  }

  Widget _trackRow(EchoCatalogTrack track) {
    final isCurrent = _isTrackCurrent(track);
    final playing = isCurrent && widget.music.isPlaying;
    final resolving = _resolvingId == track.id;
    final found = _jobFor(track);
    final job = found?.job;
    final jt = found?.track;
    final status = jt?.status;
    final playable = widget.discover.isPlayableTrack(track);
    final saved = _isSaved(track);
    final artistLine =
        '${track.artist}${track.durationSeconds > 0 ? ' · ${track.durationLabel}' : ''} · ${track.availabilityBadge}';

    return Material(
      color: isCurrent
          ? _c.accentIndigo.withValues(alpha: 0.12)
          : Colors.transparent,
      child: ListTile(
        onTap: () => _playTrack(track),
        selected: isCurrent,
        selectedTileColor: _c.accentIndigo.withValues(alpha: 0.10),
        contentPadding: const EdgeInsets.symmetric(horizontal: 14),
        leading: ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: SizedBox(
            width: 44,
            height: 44,
            child: track.coverArtUrl != null && track.coverArtUrl!.isNotEmpty
                ? Image.network(
                    track.coverArtUrl!,
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => _artFallback(),
                    loadingBuilder: (_, child, progress) =>
                        progress == null ? child : _artFallback(),
                  )
                : _artFallback(),
          ),
        ),
        title: Text(track.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
                color: isCurrent ? _c.accentIndigo : _c.textPrimary,
                fontSize: 13.5,
                fontWeight: isCurrent ? FontWeight.w800 : FontWeight.w600)),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(artistLine,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: _c.textMuted, fontSize: 11.5)),
            if (job != null && jt != null) _progressBlock(jt),
          ],
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (resolving)
              const Padding(
                padding: EdgeInsets.all(10),
                child: SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(strokeWidth: 2.2),
                ),
              )
            else if (playable)
              IconButton(
                icon: Icon(
                  playing
                      ? Icons.pause_circle_filled_rounded
                      : isCurrent
                          ? Icons.play_circle_filled_rounded
                          : Icons.play_circle_outline_rounded,
                  size: 26,
                ),
                tooltip: playing ? 'Pause' : 'Play',
                color: isCurrent ? _c.accentIndigo : _c.textPrimary,
                onPressed: () => _playTrack(track),
              ),
            ..._downloadActions(track, job, jt, status, saved),
          ],
        ),
      ),
    );
  }

  Widget _artFallback() => Container(
        color: _c.surfaceHigh,
        child: Icon(Icons.music_note_rounded, color: _c.textMuted),
      );

  List<Widget> _downloadActions(
    EchoCatalogTrack track,
    EchoPlaylistJob? job,
    EchoTrackJob? jt,
    EchoTrackJobStatus? status,
    bool saved,
  ) {
    if (jt == null || job == null || status == null) {
      if (saved) {
        return [
          Tooltip(
            message: track.isDownloaded
                ? 'Downloaded'
                : 'Already in your library',
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: Icon(
                track.isDownloaded
                    ? Icons.download_done_rounded
                    : Icons.library_music_rounded,
                size: 20,
                color: const Color(0xFF10B981),
              ),
            ),
          ),
        ];
      }
      if (!track.canDownloadMp3) return const [];
      return [
        IconButton(
          icon: const Icon(Icons.download_rounded),
          tooltip: 'Download MP3',
          color: _c.accentIndigo,
          onPressed: () => _downloadTrack(track),
        ),
      ];
    }
    switch (status) {
      case EchoTrackJobStatus.queued:
      case EchoTrackJobStatus.downloading:
      case EchoTrackJobStatus.transcoding:
      case EchoTrackJobStatus.tagging:
        return [
          IconButton(
            icon: const Icon(Icons.close_rounded, size: 20),
            tooltip: 'Cancel download',
            color: _c.textMuted,
            onPressed: () =>
                widget.discover.manager.cancelTrack(job.id, jt.trackId),
          ),
        ];
      case EchoTrackJobStatus.paused:
        return [
          IconButton(
            icon: const Icon(Icons.play_arrow_rounded, size: 20),
            tooltip: 'Resume download',
            color: _c.accentIndigo,
            onPressed: () =>
                widget.discover.manager.resumeTrack(job.id, jt.trackId),
          ),
        ];
      case EchoTrackJobStatus.completed:
      case EchoTrackJobStatus.skippedExisting:
        return const [
          Padding(
            padding: EdgeInsets.all(10),
            child: Icon(Icons.check_circle_rounded,
                size: 20, color: Color(0xFF10B981)),
          ),
        ];
      case EchoTrackJobStatus.failed:
      case EchoTrackJobStatus.cancelled:
        return [
          IconButton(
            icon: const Icon(Icons.refresh_rounded, size: 20),
            tooltip: 'Retry download',
            color: _c.accentIndigo,
            onPressed: () =>
                widget.discover.manager.retryTrack(job.id, jt.trackId),
          ),
          IconButton(
            icon: const Icon(Icons.delete_outline_rounded, size: 20),
            tooltip: 'Delete failed download',
            color: _c.textMuted,
            onPressed: () async {
              final removed = await widget.discover.manager
                  .removeTrack(job.id, jt.trackId);
              if (!mounted || !removed) return;
              MakawToast.success(widget.rootCtx, 'Failed download removed');
              setState(() {});
            },
          ),
        ];
    }
  }

  Widget _progressBlock(EchoTrackJob jt) {
    final status = jt.status;
    String text;
    Color color = _c.textMuted;
    double? value;
    switch (status) {
      case EchoTrackJobStatus.queued:
        text = 'Queued for download';
        value = null;
      case EchoTrackJobStatus.downloading:
        final pct = (jt.progress * 100).clamp(0, 100).round();
        text = jt.bytesTotal > 0 ? 'Downloading · $pct%' : 'Downloading…';
        value = jt.bytesTotal > 0 ? jt.progress : null;
        color = _c.accentIndigo;
      case EchoTrackJobStatus.transcoding:
        text = 'Converting to MP3…';
        value = null;
        color = _c.accentIndigo;
      case EchoTrackJobStatus.tagging:
        text = 'Tagging…';
        value = null;
        color = _c.accentIndigo;
      case EchoTrackJobStatus.paused:
        text = 'Paused · ${(jt.progress * 100).clamp(0, 100).round()}%';
        value = jt.progress;
        color = _c.textSecondary;
      case EchoTrackJobStatus.completed:
        text = 'Downloaded ✓';
        value = 1;
        color = const Color(0xFF10B981);
      case EchoTrackJobStatus.skippedExisting:
        text = 'Already downloaded';
        value = 1;
        color = const Color(0xFF10B981);
      case EchoTrackJobStatus.failed:
        text =
            'Failed${jt.error != null && jt.error!.isNotEmpty ? ' · ${jt.error}' : ''}';
        value = null;
        color = const Color(0xFFF87171);
      case EchoTrackJobStatus.cancelled:
        text = 'Cancelled';
        value = null;
    }
    final active = status == EchoTrackJobStatus.queued ||
        status == EchoTrackJobStatus.downloading ||
        status == EchoTrackJobStatus.transcoding ||
        status == EchoTrackJobStatus.tagging;
    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (active || status == EchoTrackJobStatus.paused)
            ClipRRect(
              borderRadius: BorderRadius.circular(2),
              child: LinearProgressIndicator(
                value: value,
                minHeight: 3,
                backgroundColor: _c.border,
                color: _c.accentIndigo,
              ),
            ),
          if (active || status == EchoTrackJobStatus.paused)
            const SizedBox(height: 3),
          Text(text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 10.5, color: color)),
        ],
      ),
    );
  }
}
