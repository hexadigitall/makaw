import 'package:flutter/material.dart';

import '../../../../core/theme/makaw_theme.dart';
import '../../../../core/ui/makaw_toast.dart';
import '../../data/services/echo_discover/echo_catalog.dart';
import '../../data/services/echo_discover/echo_discover_service.dart';
import '../../data/services/music_player_service.dart';
import '../../domain/entities/song_info.dart';

/// Echo Discover & Charts (`AN-PARITY-ECHODISCOVER`): region-aware curated
/// chart playlists from the shared provider contract, with per-track
/// availability badges, 30s previews, local-library playback, and
/// one-click offline MP3 playlist downloads.
class EchoDiscoverView extends StatefulWidget {
  final EchoDiscoverService discover;
  final MusicPlayerService music;
  final VoidCallback? onOpenDownloads;

  const EchoDiscoverView({
    super.key,
    required this.discover,
    required this.music,
    this.onOpenDownloads,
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

  MakawColors get _c => MakawColors.of(context);

  @override
  void initState() {
    super.initState();
    _future = widget.discover.fetchCharts(_region);
  }

  void _reload({bool force = false}) {
    setState(() {
      _future = widget.discover.fetchCharts(_region, forceRefresh: force);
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
                    });
                    _reload();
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
                tooltip: 'Refresh charts',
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
                        Text('No charts right now',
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
              return ListView.builder(
                padding: const EdgeInsets.all(12),
                itemCount: playlists.length,
                itemBuilder: (_, i) => _playlistCard(playlists[i]),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _playlistCard(EchoCuratedPlaylist playlist) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: _c.surfaceAlt,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: _c.borderStrong),
        ),
        clipBehavior: Clip.antiAlias,
        child: ListTile(
          onTap: () => _showPlaylistSheet(playlist),
          leading: ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: SizedBox(
              width: 52,
              height: 52,
              child: playlist.coverArtUrl != null
                  ? Image.network(
                      playlist.coverArtUrl!,
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) => _artFallback(),
                    )
                  : _artFallback(),
            ),
          ),
          title: Text(playlist.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  color: _c.textPrimary,
                  fontSize: 14,
                  fontWeight: FontWeight.w700)),
          subtitle: Text(
              '${playlist.sourceBadge} · ${playlist.trackCountBadge}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: _c.textMuted, fontSize: 12)),
          trailing: Icon(Icons.chevron_right_rounded, color: _c.textMuted),
        ),
      ),
    );
  }

  Widget _artFallback([MakawColors? colors]) {
    final c = colors ?? _c;
    return Container(
      color: c.surfaceHigh,
      child: Icon(Icons.music_note_rounded, color: c.textMuted),
    );
  }

  Future<void> _playPreview(EchoCatalogTrack track, BuildContext rootCtx) async {
    var url = track.previewUrl;
    if (track.id.startsWith('yt-')) {
      final resolved =
          await widget.discover.resolveYouTubeAudio(track.id.substring(3));
      url = resolved?.url;
      if (url == null || url.isEmpty) {
        MakawToast.error(rootCtx, 'Could not load this stream right now');
        return;
      }
    }
    if (url == null || url.isEmpty) return;
    widget.music.playSongInfo(SongInfo(
      id: track.id.hashCode.abs(),
      title: track.title,
      artist: track.artist,
      album: track.album,
      filePath: url,
      duration: track.durationSeconds * 1000,
    ));
  }

  void _playLocal(EchoCatalogTrack track) {
    final path = track.resolvedLocalPath;
    if (path == null) return;
    final local = widget.music.allSongs
        .where((s) => s.filePath == path)
        .firstOrNull;
    if (local != null) widget.music.playSongInfo(local);
  }

  Future<void> _downloadTrack(
    EchoCatalogTrack track, {
    required BuildContext toastCtx,
    bool openDownloads = true,
  }) async {
    final single = EchoCuratedPlaylist(
      id: 'single-${track.id}',
      title: track.title,
      subtitle: track.sourceName,
      category: 'Single',
      region: _region,
      sourceName: track.sourceName,
      coverArtUrl: track.coverArtUrl,
      supportsFullMp3: true,
      tracks: [track],
    );
    await widget.discover.downloadPlaylist(single);
    MakawToast.success(toastCtx, 'Added to downloads');
    if (openDownloads) widget.onOpenDownloads?.call();
  }

  void _showPlaylistSheet(EchoCuratedPlaylist playlist) {
    // Capture everything the sheet needs before showing: tapping
    // Download switches Echo to the Downloads sub-mode, which disposes
    // this State while the sheet is still animating out. Using the
    // page's `context`/`_c` from inside the sheet builder then throws
    // ("Null check operator used on a null value") and white-screens.
    final c = _c;
    final rootCtx = Navigator.of(context, rootNavigator: true).context;
    showModalBottomSheet(
      context: context,
      backgroundColor: c.surface,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(ctx).height * 0.82),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 16, 18, 4),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(playlist.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  color: c.textPrimary,
                                  fontSize: 16,
                                  fontWeight: FontWeight.w800)),
                          Text(
                              '${playlist.sourceBadge} · ${playlist.trackCountBadge}',
                              style: TextStyle(
                                  color: c.textMuted, fontSize: 12)),
                        ],
                      ),
                    ),
                    IconButton(
                      icon: Icon(Icons.close_rounded, color: c.textMuted),
                      onPressed: () => Navigator.of(ctx).pop(),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 8, 18, 6),
                child: FilledButton.icon(
                  onPressed: playlist.downloadableCount == 0
                      ? null
                      : () async {
                          Navigator.of(ctx).pop();
                          await widget.discover.downloadPlaylist(playlist);
                          MakawToast.success(rootCtx,
                              'Downloading ${playlist.downloadableCount} tracks');
                          widget.onOpenDownloads?.call();
                        },
                  icon: const Icon(Icons.download_rounded, size: 18),
                  label: Text(playlist.downloadableCount > 0
                      ? 'Download Playlist (MP3) · ${playlist.downloadableCount}'
                      : 'No downloadable tracks'),
                ),
              ),
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: playlist.tracks.length,
                  itemBuilder: (_, i) => _trackRow(
                      playlist.tracks[i], c, ctx, rootCtx),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _trackRow(
    EchoCatalogTrack track,
    MakawColors c,
    BuildContext sheetCtx,
    BuildContext rootCtx,
  ) {
    final inLibrary = track.isInLocalLibrary;
    return ListTile(
      leading: ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: SizedBox(
          width: 44,
          height: 44,
          child: track.coverArtUrl != null
              ? Image.network(
                  track.coverArtUrl!,
                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) => _artFallback(c),
                )
              : _artFallback(c),
        ),
      ),
      title: Text(track.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
              color: c.textPrimary,
              fontSize: 13.5,
              fontWeight: FontWeight.w600)),
      subtitle: Text(
          '${track.artist}${track.durationSeconds > 0 ? ' · ${track.durationLabel}' : ''} · ${track.availabilityBadge}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: c.textMuted, fontSize: 11.5)),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (track.previewUrl != null && track.previewUrl!.isNotEmpty)
            IconButton(
              icon: const Icon(Icons.play_circle_outline_rounded),
              tooltip: 'Preview',
              color: c.accentIndigo,
              onPressed: () => _playPreview(track, rootCtx),
            ),
          if (inLibrary)
            IconButton(
              icon: const Icon(Icons.library_music_rounded),
              tooltip: 'Play from library',
              color: c.accentIndigo,
              onPressed: () => _playLocal(track),
            )
          else if (track.canDownloadMp3)
            IconButton(
              icon: const Icon(Icons.download_rounded),
              tooltip: 'Download MP3',
              color: c.accentIndigo,
              onPressed: () {
                Navigator.of(sheetCtx).pop();
                _downloadTrack(track, toastCtx: rootCtx);
              },
            ),
        ],
      ),
    );
  }
}
