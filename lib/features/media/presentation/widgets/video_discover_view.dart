import 'dart:async';

import 'package:flutter/material.dart';

import '../../../browser/presentation/providers/download_service.dart';
import '../../application/cinemeta_catalog_service.dart';
import '../../application/tvmaze_catalog_service.dart';
import '../../application/video_library_organizer.dart';
import '../../application/video_series_continuity.dart';
import '../../application/video_watchlist_service.dart';
import '../../domain/entities/video_file_info.dart';

/// First-class Video Discover, Blockbuster Movies, Series Continuity,
/// Anthologies & Automated Watchlist surface inside Media → Video (`VD1`/`VD2`).
class VideoDiscoverView extends StatefulWidget {
  final List<VideoFileInfo> publicVideos;
  final bool Function(String path) isCompleted;
  final bool Function(String path) hasResume;
  final int Function(String path) resumePositionMs;
  final Set<String> favoritePaths;
  final DownloadService? downloadService;
  final void Function({
    required String title,
    String? episodeCode,
    String? episodeName,
    String? initialUrl,
  }) onAcquireVideo;
  final void Function(VideoFileInfo video) onPlayLocalVideo;
  final void Function(String savePath, String filename) onPlayDownloadedPath;
  final CinemetaCatalogService? cinemetaService;
  final TvMazeCatalogService? tvMazeService;

  const VideoDiscoverView({
    super.key,
    required this.publicVideos,
    required this.isCompleted,
    required this.hasResume,
    required this.resumePositionMs,
    required this.favoritePaths,
    required this.downloadService,
    required this.onAcquireVideo,
    required this.onPlayLocalVideo,
    required this.onPlayDownloadedPath,
    this.cinemetaService,
    this.tvMazeService,
  });

  @override
  State<VideoDiscoverView> createState() => _VideoDiscoverViewState();
}

class _VideoDiscoverViewState extends State<VideoDiscoverView> {
  final TextEditingController _searchCtrl = TextEditingController();
  final VideoWatchlistService _watchlist = VideoWatchlistService.instance;

  late final CinemetaCatalogService _cinemeta;
  late final TvMazeCatalogService _tvMaze;
  late final bool _ownsCinemeta;
  late final bool _ownsTvMaze;

  late VideoTasteProfile _profile;
  List<CinemetaTitle> _topMovies = const [];
  List<CinemetaTitle> _topSeries = const [];
  List<CinemetaTitle> _searchResults = const [];
  final Map<String, SeriesEpisodeGapReport> _reconciled = {};
  final Map<String, List<CinemetaTitle>> _franchiseMissing = {};
  List<String> _preferredGenres = const [];

  bool _loadingCatalog = true;
  bool _searching = false;

  @override
  void initState() {
    super.initState();
    _ownsCinemeta = widget.cinemetaService == null;
    _ownsTvMaze = widget.tvMazeService == null;
    _cinemeta = widget.cinemetaService ?? CinemetaCatalogService();
    _tvMaze = widget.tvMazeService ?? TvMazeCatalogService();
    _rebuildProfile();
    unawaited(_hydrateAll());
  }

  @override
  void didUpdateWidget(covariant VideoDiscoverView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.publicVideos, widget.publicVideos) ||
        oldWidget.publicVideos.length != widget.publicVideos.length) {
      _rebuildProfile();
    }
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    if (_ownsCinemeta) _cinemeta.close();
    if (_ownsTvMaze) _tvMaze.close();
    super.dispose();
  }

  void _rebuildProfile() {
    _profile = VideoTasteProfile.build(
      widget.publicVideos,
      isCompleted: widget.isCompleted,
      hasResume: widget.hasResume,
      resumePositionMs: widget.resumePositionMs,
      favoritePaths: widget.favoritePaths,
    );
  }

  Future<void> _hydrateAll() async {
    await _watchlist.load();
    if (!mounted) return;

    // 1. Reconcile active local series with TVMaze to learn genres & episode gaps.
    final genreCounts = <String, int>{};
    for (final s in _profile.activeSeries.take(6)) {
      final guide = await _tvMaze.lookupShowGuide(s.displayName);
      if (!mounted) return;
      if (guide != null) {
        for (final g in guide.genres) {
          genreCounts[g] = (genreCounts[g] ?? 0) + 1;
        }
        final report = TvMazeCatalogService.reconcileEpisodes(
          localSeries: s,
          remoteShow: guide,
        );
        setState(() => _reconciled[s.seriesKey] = report);
      }
    }

    final sortedGenres = genreCounts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    _preferredGenres =
        sortedGenres.take(4).map((e) => e.key).toList(growable: false);

    // 2. Fetch blockbuster movies & trending series (offline cached fallback inside).
    final results = await Future.wait([
      _cinemeta.fetchTopMovies(preferredGenres: _preferredGenres, limit: 20),
      _cinemeta.fetchTopSeries(preferredGenres: _preferredGenres, limit: 20),
    ]);
    if (!mounted) return;
    setState(() {
      _topMovies = results[0];
      _topSeries = results[1];
      _loadingCatalog = false;
    });

    // 3. Expand local movie collections/anthologies with missing sequels.
    for (final col in _profile.collections.take(4)) {
      final ownedNorms = {
        for (final m in col.movies)
          CinemetaCatalogService.normalizeTitle(VideoTitleParser.parse(m).cleanTitle),
      };
      final missing = await _cinemeta.fetchFranchiseInstallments(
        col.displayName,
        ownedNormalizedTitles: ownedNorms,
        limit: 5,
      );
      if (!mounted) return;
      if (missing.isNotEmpty) {
        setState(() => _franchiseMissing[col.collectionKey] = missing);
      }
    }
  }

  Future<void> _runSearch(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) {
      setState(() {
        _searchResults = const [];
        _searching = false;
      });
      return;
    }
    setState(() => _searching = true);
    final hits = await _cinemeta.searchTitles(trimmed, limit: 16);
    if (!mounted) return;
    setState(() {
      _searchResults = hits;
      _searching = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final dlSvc = widget.downloadService;
    return RefreshIndicator(
      color: const Color(0xFF38BDF8),
      backgroundColor: const Color(0xFF141826),
      onRefresh: _hydrateAll,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(12, 6, 12, 24),
        children: [
          _buildSearchBar(),
          if (_searching) const LinearProgressIndicator(minHeight: 2),
          if (_searchResults.isNotEmpty) ...[
            _sectionHeader('Search Results', Icons.search_rounded),
            _buildHorizontalPosterRail(_searchResults),
          ],
          if (_profile.activeSeries.isNotEmpty) ...[
            _sectionHeader(
              'Continue & Missing Episodes',
              Icons.playlist_play_rounded,
            ),
            for (final s in _profile.activeSeries.take(8))
              _buildSeriesContinuityCard(s),
          ],
          _sectionHeader(
            'New & Trending Blockbuster Movies',
            Icons.local_movies_rounded,
          ),
          if (_loadingCatalog && _topMovies.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 16),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (_topMovies.isEmpty)
            _emptyHint('Connect to Wi-Fi once to cache trending blockbuster movies.')
          else
            _buildHorizontalPosterRail(_topMovies),
          _sectionHeader('Trending & New Series', Icons.live_tv_rounded),
          if (_topSeries.isEmpty && !_loadingCatalog)
            _emptyHint('Connect to Wi-Fi once to cache trending series.')
          else if (_topSeries.isNotEmpty)
            _buildHorizontalPosterRail(_topSeries),
          if (_preferredGenres.isNotEmpty && _topMovies.length > 4) ...[
            _sectionHeader(
              'Because You Watch ${_preferredGenres.first}',
              Icons.auto_awesome_rounded,
            ),
            _buildHorizontalPosterRail(
              [..._topMovies, ..._topSeries]
                  .where((m) => m.genres.any(
                        (g) => _preferredGenres.contains(g),
                      ))
                  .take(12)
                  .toList(growable: false),
            ),
          ],
          if (_profile.collections.isNotEmpty) ...[
            _sectionHeader(
              'Anthologies & Franchise Collections',
              Icons.collections_bookmark_rounded,
            ),
            for (final col in _profile.collections) _buildCollectionCard(col),
          ],
          if (_watchlist.entries.isNotEmpty) ...[
            _sectionHeader('Your Watchlist', Icons.bookmark_rounded),
            for (final e in _watchlist.entries) _buildWatchlistRow(e),
          ],
          if (dlSvc != null)
            ListenableBuilder(
              listenable: dlSvc,
              builder: (_, __) {
                final vDls = dlSvc.downloads
                    .where((d) {
                      final lower = d.filename.toLowerCase();
                      return lower.endsWith('.mp4') ||
                          lower.endsWith('.mkv') ||
                          lower.endsWith('.webm') ||
                          d.state == DownloadState.downloading ||
                          d.state == DownloadState.queued;
                    })
                    .take(5)
                    .toList();
                if (vDls.isEmpty) return const SizedBox.shrink();
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _sectionHeader(
                      'Recent Video Downloads',
                      Icons.downloading_rounded,
                    ),
                    for (final d in vDls) _buildDownloadRow(d),
                  ],
                );
              },
            ),
        ],
      ),
    );
  }

  Widget _buildSearchBar() {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: const Color(0xFF151C2C),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white12),
      ),
      child: Row(
        children: [
          const Icon(Icons.explore_rounded, color: Color(0xFF38BDF8), size: 20),
          const SizedBox(width: 8),
          Expanded(
            child: TextField(
              controller: _searchCtrl,
              style: const TextStyle(color: Colors.white, fontSize: 13.5),
              textInputAction: TextInputAction.search,
              onSubmitted: _runSearch,
              decoration: const InputDecoration(
                isDense: true,
                border: InputBorder.none,
                hintText: 'Search movies, series, anthologies...',
                hintStyle: TextStyle(color: Colors.white38, fontSize: 13),
                contentPadding: EdgeInsets.symmetric(vertical: 11),
              ),
            ),
          ),
          if (_searchCtrl.text.isNotEmpty)
            IconButton(
              icon: const Icon(Icons.clear, color: Colors.white54, size: 18),
              onPressed: () {
                _searchCtrl.clear();
                unawaited(_runSearch(''));
              },
            ),
          IconButton(
            icon: const Icon(Icons.search_rounded, color: Color(0xFF38BDF8), size: 20),
            tooltip: 'Search Catalog',
            onPressed: () => unawaited(_runSearch(_searchCtrl.text)),
          ),
        ],
      ),
    );
  }

  Widget _sectionHeader(String title, IconData icon) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 12, 2, 8),
      child: Row(
        children: [
          Icon(icon, color: const Color(0xFF38BDF8), size: 17),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 14,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _emptyHint(String text) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Text(
        text,
        style: const TextStyle(color: Colors.white54, fontSize: 12),
      ),
    );
  }

  Widget _buildSeriesContinuityCard(VideoSeriesSummary s) {
    final report = _reconciled[s.seriesKey];
    final nextUnowned = report != null && report.nextAiredToDownload.isNotEmpty
        ? report.nextAiredToDownload.first.episodeCode
        : s.nextEpisodeToGet;
    final missingList = report != null
        ? report.missingEarlierAired.map((e) => e.episodeCode).toList()
        : s.missingEpisodeCodes;

    return Card(
      color: const Color(0xFF151C2C),
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    s.displayName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                Text(
                  '${s.totalEpisodes} local',
                  style: const TextStyle(color: Colors.white54, fontSize: 11.5),
                ),
              ],
            ),
            if (report?.nextUpcoming != null)
              Padding(
                padding: const EdgeInsets.only(top: 3),
                child: Text(
                  'Upcoming: ${report!.nextUpcoming!.episodeCode} • ${report.nextUpcoming!.airdate ?? 'TBA'}',
                  style: const TextStyle(color: Color(0xFF93C5FD), fontSize: 11.5),
                ),
              ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                if (s.upNext != null)
                  OutlinedButton.icon(
                    onPressed: () => widget.onPlayLocalVideo(s.upNext!.video),
                    icon: const Icon(Icons.play_arrow_rounded, size: 16),
                    label: Text('Play ${s.upNext!.episodeCode}'),
                    style: OutlinedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      foregroundColor: const Color(0xFF34D399),
                    ),
                  ),
                FilledButton.icon(
                  onPressed: () => widget.onAcquireVideo(
                    title: s.displayName,
                    episodeCode: nextUnowned,
                  ),
                  icon: const Icon(Icons.download_rounded, size: 15),
                  label: Text('Get $nextUnowned'),
                  style: FilledButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    backgroundColor: const Color(0xFF38BDF8),
                    foregroundColor: Colors.black,
                  ),
                ),
                if (missingList.isNotEmpty)
                  ActionChip(
                    visualDensity: VisualDensity.compact,
                    backgroundColor: const Color(0xFF2B2214),
                    label: Text(
                      'Missing: ${missingList.first}${missingList.length > 1 ? ' (+${missingList.length - 1})' : ''}',
                      style: const TextStyle(
                        color: Color(0xFFFBBF24),
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    onPressed: () => widget.onAcquireVideo(
                      title: s.displayName,
                      episodeCode: missingList.first,
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHorizontalPosterRail(List<CinemetaTitle> items) {
    return SizedBox(
      height: 224,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: items.length,
        separatorBuilder: (_, __) => const SizedBox(width: 10),
        itemBuilder: (_, idx) => _buildPosterCard(items[idx]),
      ),
    );
  }

  Widget _buildPosterCard(CinemetaTitle item) {
    final inWatchlist = _watchlist.containsTitle(item.name);
    return SizedBox(
      width: 124,
      child: Container(
        decoration: BoxDecoration(
          color: const Color(0xFF151C2C),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: Colors.white12),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              height: 132,
              width: double.infinity,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (item.posterUrl != null)
                    Image.network(
                      item.posterUrl!,
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) => _posterFallback(item),
                    )
                  else
                    _posterFallback(item),
                  if (item.rating != null)
                    Positioned(
                      top: 5,
                      left: 5,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 5,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black87,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          '★ ${item.rating!.toStringAsFixed(1)}',
                          style: const TextStyle(
                            color: Color(0xFFFBBF24),
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  Positioned(
                    top: 3,
                    right: 3,
                    child: InkWell(
                      onTap: () async {
                        if (!inWatchlist) {
                          await _watchlist.addEntry(
                            title: item.name,
                            kind: item.isSeries
                                ? WatchlistItemKind.series
                                : WatchlistItemKind.movie,
                            nextExpectedEpisode: item.isSeries ? 'S01E01' : null,
                          );
                          if (mounted) setState(() {});
                        }
                      },
                      child: Container(
                        padding: const EdgeInsets.all(4),
                        decoration: const BoxDecoration(
                          color: Colors.black54,
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          inWatchlist
                              ? Icons.bookmark_added_rounded
                              : Icons.bookmark_add_outlined,
                          color: inWatchlist
                              ? const Color(0xFF34D399)
                              : Colors.white,
                          size: 16,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(7, 5, 7, 6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      item.year != null ? '${item.name} (${item.year})' : item.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    SizedBox(
                      width: double.infinity,
                      height: 26,
                      child: FilledButton(
                        style: FilledButton.styleFrom(
                          padding: EdgeInsets.zero,
                          backgroundColor: const Color(0xFF38BDF8),
                          foregroundColor: Colors.black,
                        ),
                        onPressed: () => widget.onAcquireVideo(
                          title: item.name,
                          episodeCode: item.isSeries ? 'S01E01' : null,
                        ),
                        child: Text(
                          item.isSeries ? 'Get Ep 1' : 'Get Movie',
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _posterFallback(CinemetaTitle item) {
    return Container(
      color: const Color(0xFF1F2937),
      alignment: Alignment.center,
      child: Icon(
        item.isSeries ? Icons.tv_rounded : Icons.movie_creation_outlined,
        color: Colors.white38,
        size: 32,
      ),
    );
  }

  Widget _buildCollectionCard(VideoCollectionSummary col) {
    final missing = _franchiseMissing[col.collectionKey] ?? const [];
    return Card(
      color: const Color(0xFF151C2C),
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${col.displayName} (${col.movies.length} owned)',
              style: const TextStyle(
                color: Colors.white,
                fontSize: 13.5,
                fontWeight: FontWeight.w700,
              ),
            ),
            if (missing.isEmpty)
              const Padding(
                padding: EdgeInsets.only(top: 4),
                child: Text(
                  'Collection on disk.',
                  style: TextStyle(color: Colors.white54, fontSize: 11.5),
                ),
              )
            else ...[
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final m in missing)
                    FilledButton.tonalIcon(
                      onPressed: () => widget.onAcquireVideo(title: m.name),
                      icon: const Icon(Icons.download_rounded, size: 14),
                      label: Text(
                        m.year != null ? '${m.name} (${m.year})' : m.name,
                        style: const TextStyle(fontSize: 11.5),
                      ),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildWatchlistRow(WatchlistEntry entry) {
    return ListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      leading: const Icon(Icons.bookmark_rounded, color: Color(0xFF38BDF8), size: 18),
      title: Text(
        entry.title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(color: Colors.white, fontSize: 13),
      ),
      subtitle: Text(
        entry.nextExpectedEpisode != null
            ? '${entry.kind.label} • Next: ${entry.nextExpectedEpisode}'
            : entry.kind.label,
        style: const TextStyle(color: Colors.white54, fontSize: 11),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          FilledButton.tonal(
            style: FilledButton.styleFrom(visualDensity: VisualDensity.compact),
            onPressed: () => widget.onAcquireVideo(
              title: entry.title,
              episodeCode: entry.nextExpectedEpisode,
              initialUrl: entry.sourceHint,
            ),
            child: const Text('Get'),
          ),
          IconButton(
            icon: const Icon(Icons.delete_outline, color: Colors.white38, size: 18),
            onPressed: () async {
              await _watchlist.removeEntry(entry.id);
              if (mounted) setState(() {});
            },
          ),
        ],
      ),
    );
  }

  Widget _buildDownloadRow(DownloadItem d) {
    return ListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      title: Text(
        d.filename,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(color: Colors.white, fontSize: 12.5),
      ),
      subtitle: Text(
        d.state == DownloadState.completed
            ? 'Saved to Video Library'
            : '${d.state.name} • ${(d.progress * 100).round()}%',
        style: const TextStyle(color: Colors.white54, fontSize: 11),
      ),
      trailing: d.state == DownloadState.completed && d.savePath != null
          ? IconButton(
              icon: const Icon(Icons.play_arrow_rounded, color: Color(0xFF34D399)),
              onPressed: () => widget.onPlayDownloadedPath(d.savePath!, d.filename),
            )
          : null,
    );
  }
}
