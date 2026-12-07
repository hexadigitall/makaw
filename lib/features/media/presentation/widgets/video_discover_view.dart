import 'dart:async';
import 'dart:collection';

import 'package:flutter/material.dart';

import '../../../../core/utils/media_filename_heuristics.dart';
import '../../../browser/presentation/providers/download_service.dart';
import '../../application/cinemeta_catalog_service.dart';
import '../../application/tvmaze_catalog_service.dart';
import '../../application/video_download_resolver.dart';
import '../../application/video_library_organizer.dart';
import '../../application/video_series_continuity.dart';
import '../../application/video_source_adapter.dart';
import '../../application/video_watchlist_service.dart';
import '../../domain/entities/video_file_info.dart';

/// First-class Video Discover, Blockbuster Movies, Series Continuity,
/// Open Cinema, Franchises & Verified Direct-Download surface (`VD1`/`VD2`).
class VideoDiscoverView extends StatefulWidget {
  final List<VideoFileInfo> publicVideos;
  final bool Function(String path) isCompleted;
  final bool Function(String path) hasResume;
  final int Function(String path) resumePositionMs;
  final Set<String> favoritePaths;
  final DownloadService? downloadService;
  final void Function(VideoFileInfo video) onPlayLocalVideo;
  final void Function(String savePath, String filename) onPlayDownloadedPath;
  final Future<void> Function(DownloadItem item)? onDownloadCompleted;
  final CinemetaCatalogService? cinemetaService;
  final TvMazeCatalogService? tvMazeService;
  final VideoDownloadResolver? resolver;
  final VideoConnectorRegistry? connectorRegistry;
  final VideoFeedRegistryService? feedRegistry;
  final String? initialSearchQuery;

  const VideoDiscoverView({
    super.key,
    required this.publicVideos,
    required this.isCompleted,
    required this.hasResume,
    required this.resumePositionMs,
    required this.favoritePaths,
    required this.downloadService,
    required this.onPlayLocalVideo,
    required this.onPlayDownloadedPath,
    this.onDownloadCompleted,
    this.cinemetaService,
    this.tvMazeService,
    this.resolver,
    this.connectorRegistry,
    this.feedRegistry,
    this.initialSearchQuery,
  });

  @override
  State<VideoDiscoverView> createState() => _VideoDiscoverViewState();
}

class _VideoDiscoverViewState extends State<VideoDiscoverView> {
  final TextEditingController _searchCtrl = TextEditingController();
  final VideoWatchlistService _watchlist = VideoWatchlistService.instance;

  late final CinemetaCatalogService _cinemeta;
  late final TvMazeCatalogService _tvMaze;
  late final VideoDownloadResolver _resolver;
  late final VideoConnectorRegistry _connectors;
  late final VideoFeedRegistryService _feedRegistry;
  late final bool _ownsCinemeta;
  late final bool _ownsTvMaze;
  late final bool _ownsResolver;

  late VideoTasteProfile _profile;
  List<VideoCatalogItem> _openCinema = const [];
  List<CinemetaTitle> _topMovies = const [];
  List<CinemetaTitle> _topSeries = const [];
  List<CinemetaTitle> _searchResults = const [];
  final Map<String, SeriesEpisodeGapReport> _reconciled = {};
  final Map<String, List<CinemetaTitle>> _franchiseMissing = {};
  final Map<String, VideoResolutionResult> _resolutions = {};
  final Set<String> _resolvingKeys = {};
  final Queue<VideoResolutionQuery> _resolveQueue = Queue<VideoResolutionQuery>();
  int _activeResolveCount = 0;
  static const int _maxConcurrentResolutions = 3;
  final Set<String> _notifiedCompletedIds = {};
  final Map<String, String> _enqueuedUrlByKey = {};
  final ValueNotifier<int> _resolutionTick = ValueNotifier<int>(0);
  List<String> _preferredGenres = const [];

  bool _loadingCatalog = true;
  bool _searching = false;

  @override
  void initState() {
    super.initState();
    _ownsCinemeta = widget.cinemetaService == null;
    _ownsTvMaze = widget.tvMazeService == null;
    _ownsResolver = widget.resolver == null;
    _cinemeta = widget.cinemetaService ?? CinemetaCatalogService();
    _tvMaze = widget.tvMazeService ?? TvMazeCatalogService();
    _connectors = widget.connectorRegistry ?? VideoConnectorRegistry.instance;
    _feedRegistry = widget.feedRegistry ?? VideoFeedRegistryService.instance;
    _resolver = widget.resolver ??
        VideoDownloadResolver(
          connectors: _connectors,
          feedRegistry: _feedRegistry,
        );
    widget.downloadService?.addListener(_onDownloadServiceTick);
    _connectors.addListener(_onSourcesChanged);
    _feedRegistry.addListener(_onSourcesChanged);

    final initQ = widget.initialSearchQuery?.trim() ?? '';
    if (initQ.isNotEmpty) {
      _searchCtrl.text = initQ;
    }
    _rebuildProfile();
    unawaited(_hydrateAll(initialQuery: initQ));
  }

  @override
  void didUpdateWidget(covariant VideoDiscoverView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.downloadService != widget.downloadService) {
      oldWidget.downloadService?.removeListener(_onDownloadServiceTick);
      widget.downloadService?.addListener(_onDownloadServiceTick);
    }
    if (!identical(oldWidget.publicVideos, widget.publicVideos) ||
        oldWidget.publicVideos.length != widget.publicVideos.length) {
      _rebuildProfile();
    }
    final nextQ = widget.initialSearchQuery?.trim() ?? '';
    if (nextQ.isNotEmpty &&
        nextQ != oldWidget.initialSearchQuery?.trim() &&
        nextQ != _searchCtrl.text.trim()) {
      _searchCtrl.text = nextQ;
      unawaited(_runSearch(nextQ));
    }
  }

  @override
  void dispose() {
    widget.downloadService?.removeListener(_onDownloadServiceTick);
    _connectors.removeListener(_onSourcesChanged);
    _feedRegistry.removeListener(_onSourcesChanged);
    _resolveQueue.clear();
    _resolutionTick.dispose();
    _searchCtrl.dispose();
    if (_ownsCinemeta) _cinemeta.close();
    if (_ownsTvMaze) _tvMaze.close();
    if (_ownsResolver) _resolver.close();
    super.dispose();
  }

  void _onDownloadServiceTick() {
    final dlSvc = widget.downloadService;
    if (dlSvc == null) return;
    for (final item in dlSvc.downloads) {
      if (item.state == DownloadState.completed &&
          _notifiedCompletedIds.add(item.id)) {
        final cb = widget.onDownloadCompleted;
        if (cb != null) unawaited(cb(item));
      }
    }
  }

  void _onSourcesChanged() {
    if (!mounted) return;
    _resolver.clearCache();
    _resolveQueue.clear();
    setState(() {
      _resolutions.clear();
      _resolvingKeys.clear();
    });
    _scheduleVisibleResolutions();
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

  Future<void> _hydrateAll({String initialQuery = ''}) async {
    await Future.wait([
      _watchlist.load(),
      _connectors.load(),
      _feedRegistry.load(),
    ]);
    final openItems = await OpenCinemaCatalogAdapter().fetchCatalog();
    if (!mounted) return;
    setState(() => _openCinema = openItems);
    for (final item in openItems) {
      _ensureResolved(_queryForOpenItem(item));
    }

    // 1. Reconcile active local series with TVMaze to learn genres & gaps.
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

    if (initialQuery.isNotEmpty) {
      await _runSearch(initialQuery);
    }

    // 3. Expand local movie collections/anthologies with missing sequels.
    for (final col in _profile.collections.take(4)) {
      final ownedNorms = {
        for (final m in col.movies)
          CinemetaCatalogService.normalizeTitle(
            VideoTitleParser.parse(m).cleanTitle,
          ),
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

    _scheduleVisibleResolutions();
  }

  void _scheduleVisibleResolutions() {
    for (final item in _openCinema) {
      _ensureResolved(_queryForOpenItem(item));
    }
    for (final s in _profile.activeSeries.take(6)) {
      final q = _queryForSeriesNext(s);
      _ensureResolved(q);
    }
    for (final m in _topMovies.take(8)) {
      _ensureResolved(_queryForCinemeta(m));
    }
    for (final tv in _topSeries.take(8)) {
      _ensureResolved(_queryForCinemeta(tv));
    }
    for (final sr in _searchResults.take(8)) {
      _ensureResolved(_queryForCinemeta(sr));
    }
    for (final e in _watchlist.entries.take(6)) {
      _ensureResolved(_queryForWatchlist(e));
    }
    for (final colList in _franchiseMissing.values) {
      for (final m in colList.take(4)) {
        _ensureResolved(_queryForCinemeta(m));
      }
    }
  }

  void _ensureResolved(VideoResolutionQuery query) {
    final key = query.cacheKey;
    if (_resolutions.containsKey(key) || !_resolvingKeys.add(key)) {
      return;
    }
    _resolveQueue.addLast(query);
    _pumpResolveQueue();
  }

  void _pumpResolveQueue() {
    while (mounted &&
        _activeResolveCount < _maxConcurrentResolutions &&
        _resolveQueue.isNotEmpty) {
      final query = _resolveQueue.removeFirst();
      final key = query.cacheKey;
      if (_resolutions.containsKey(key)) {
        _resolvingKeys.remove(key);
        continue;
      }
      _activeResolveCount++;
      unawaited(
        _resolver.resolve(query).then((res) {
          if (!mounted) return;
          setState(() {
            _resolvingKeys.remove(key);
            _resolutions[key] = res;
          });
          _resolutionTick.value++;
        }).catchError((_) {
          if (!mounted) return;
          setState(() {
            _resolvingKeys.remove(key);
            _resolutions.putIfAbsent(
              key,
              () => VideoResolutionResult(query: query, offers: const []),
            );
          });
          _resolutionTick.value++;
        }).whenComplete(() {
          _activeResolveCount = (_activeResolveCount - 1).clamp(0, 999);
          if (mounted) _pumpResolveQueue();
        }),
      );
    }
  }

  VideoResolutionQuery _queryForOpenItem(VideoCatalogItem item) {
    return VideoResolutionQuery(
      title: item.title,
      isSeries: item.kind == WatchlistItemKind.series,
      year: item.year,
      archiveIdentifier: item.archiveIdentifier,
      directHintUrl: item.directDownloadUrl,
    );
  }

  VideoResolutionQuery _queryForSeriesNext(VideoSeriesSummary s) {
    final report = _reconciled[s.seriesKey];
    final nextUnowned = report != null && report.nextAiredToDownload.isNotEmpty
        ? report.nextAiredToDownload.first.episodeCode
        : s.nextEpisodeToGet;
    return VideoResolutionQuery(
      title: s.displayName,
      isSeries: true,
      episodeCode: nextUnowned,
    );
  }

  VideoResolutionQuery _queryForCinemeta(CinemetaTitle item) {
    final yrMatch = RegExp(r'(19\d{2}|20\d{2})').firstMatch(item.year ?? '');
    return VideoResolutionQuery(
      title: item.name,
      imdbId: item.id.startsWith('tt') ? item.id : null,
      isSeries: item.isSeries,
      episodeCode: item.isSeries ? 'S01E01' : null,
      year: yrMatch != null ? int.tryParse(yrMatch.group(1)!) : null,
    );
  }

  VideoResolutionQuery _queryForWatchlist(WatchlistEntry entry) {
    return VideoResolutionQuery(
      title: entry.title,
      isSeries: entry.kind == WatchlistItemKind.series,
      episodeCode: entry.nextExpectedEpisode,
      directHintUrl: entry.sourceHint != null &&
              VideoConnectorRegistry.isValidHttpBaseUrl(entry.sourceHint!)
          ? entry.sourceHint
          : null,
    );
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
    for (final h in hits.take(8)) {
      _ensureResolved(_queryForCinemeta(h));
    }
  }

  Future<void> _startDirectDownload(
    VideoResolutionQuery query,
    VerifiedDownloadOffer offer,
  ) async {
    final dlSvc = widget.downloadService;
    if (dlSvc == null) return;
    _enqueuedUrlByKey[query.cacheKey] = offer.url;
    await dlSvc.enqueue(
      offer.url,
      filename: offer.filename,
      explicitUserName: offer.filename,
      requestHeaders: offer.headers.isEmpty ? null : offer.headers,
    );
    if (mounted) setState(() {});
  }

  VideoFileInfo? _findOwnedVideo(VideoResolutionQuery query) {
    final normTarget = _norm(query.title);
    if (normTarget.isEmpty) return null;
    final parsedEp = query.parsedEpisode;
    for (final v in widget.publicVideos) {
      final parsed = VideoTitleParser.parse(v);
      if (_norm(parsed.cleanTitle) != normTarget) continue;
      if (parsedEp != null) {
        if (parsed.season == parsedEp.season &&
            parsed.episode == parsedEp.episode) {
          return v;
        }
      } else if (parsed.category != VideoCategory.series) {
        return v;
      }
    }
    return null;
  }

  DownloadItem? _findDownloadItem(
    VideoResolutionQuery query,
    VideoResolutionResult? res,
  ) {
    final dlSvc = widget.downloadService;
    if (dlSvc == null) return null;
    final offerUrls = <String>{
      if (_enqueuedUrlByKey[query.cacheKey] != null)
        _enqueuedUrlByKey[query.cacheKey]!,
      if (res != null) ...res.offers.map((o) => o.url),
    };
    final offerNames = <String>{
      if (res != null) ...res.offers.map((o) => o.filename.toLowerCase()),
    };
    for (final d in dlSvc.downloads) {
      if (offerUrls.contains(d.url)) return d;
      if (offerNames.contains(d.filename.toLowerCase())) return d;
      if (query.directHintUrl != null && d.url == query.directHintUrl) return d;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final dlSvc = widget.downloadService;
    Widget buildContent() => RefreshIndicator(
      color: const Color(0xFF38BDF8),
      backgroundColor: const Color(0xFF141826),
      onRefresh: () async {
        _resolver.clearCache();
        _resolveQueue.clear();
        _resolvingKeys.clear();
        _resolutions.clear();
        await _hydrateAll();
      },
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
            _emptyHint(
              'Connect to Wi-Fi once to cache trending blockbuster movies.',
            )
          else
            _buildHorizontalPosterRail(_topMovies),
          _sectionHeader('Trending & New Series', Icons.live_tv_rounded),
          if (_topSeries.isEmpty && !_loadingCatalog)
            _emptyHint('Connect to Wi-Fi once to cache trending series.')
          else if (_topSeries.isNotEmpty)
            _buildHorizontalPosterRail(_topSeries),
          if (_openCinema.isNotEmpty) ...[
            _sectionHeader(
              'Free Direct Downloads (Open Cinema)',
              Icons.verified_rounded,
            ),
            _buildOpenCinemaRail(),
          ],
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
          if (dlSvc != null) _buildActiveDownloadsSection(dlSvc),
        ],
      ),
    );

    if (dlSvc != null) {
      return ListenableBuilder(
        listenable: dlSvc,
        builder: (_, __) => buildContent(),
      );
    }
    return buildContent();
  }

  Widget _buildActiveDownloadsSection(DownloadService dlSvc) {
    final vDls = dlSvc.downloads
        .where((d) {
          final lower = d.filename.toLowerCase();
          return lower.endsWith('.mp4') ||
              lower.endsWith('.mkv') ||
              lower.endsWith('.m4v') ||
              lower.endsWith('.webm') ||
              d.state == DownloadState.downloading ||
              d.state == DownloadState.queued ||
              d.state == DownloadState.paused;
        })
        .take(6)
        .toList();
    if (vDls.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionHeader('Recent Video Downloads', Icons.downloading_rounded),
        for (final d in vDls) _buildDownloadSummaryTile(dlSvc, d),
      ],
    );
  }

  Widget _buildDownloadSummaryTile(DownloadService dlSvc, DownloadItem d) {
    final pct = (d.progress * 100).round().clamp(0, 100);
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: const Color(0xFF151C2C),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.white12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  d.filename,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w600),
                ),
              ),
              if (d.state == DownloadState.downloading)
                IconButton(
                  icon: const Icon(Icons.pause_rounded, size: 18, color: Color(0xFF38BDF8)),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                  onPressed: () => dlSvc.pause(d),
                )
              else if (d.state == DownloadState.paused)
                IconButton(
                  icon: const Icon(Icons.play_arrow_rounded, size: 18, color: Color(0xFF38BDF8)),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                  onPressed: () => dlSvc.resume(d),
                )
              else if (d.state == DownloadState.completed && d.savePath != null)
                TextButton.icon(
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    foregroundColor: const Color(0xFF34D399),
                  ),
                  icon: const Icon(Icons.play_arrow_rounded, size: 16),
                  label: const Text('Play'),
                  onPressed: () => widget.onPlayDownloadedPath(d.savePath!, d.filename),
                )
              else if (d.state == DownloadState.failed)
                TextButton(
                  style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                  onPressed: () => dlSvc.retry(d),
                  child: const Text('Retry'),
                ),
            ],
          ),
          if (d.state == DownloadState.downloading ||
              d.state == DownloadState.queued ||
              d.state == DownloadState.paused) ...[
            const SizedBox(height: 4),
            LinearProgressIndicator(
              value: d.totalBytes > 0 ? d.progress.clamp(0.0, 1.0) : null,
              minHeight: 3,
              backgroundColor: Colors.white12,
              color: const Color(0xFF38BDF8),
            ),
            const SizedBox(height: 4),
            Text(
              d.state == DownloadState.paused
                  ? 'Paused · $pct% · ${d.receivedStr}'
                  : d.state == DownloadState.queued
                      ? 'Queued…'
                      : '$pct% · ${d.receivedStr}${d.totalBytes > 0 ? ' / ${d.sizeStr}' : ''}${d.speed > 0 ? ' · ${d.speedStr}' : ''}',
              style: const TextStyle(color: Colors.white60, fontSize: 11),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildSearchBar() {
    final sourceCount = 1 +
        _connectors.enabledConnectors.length +
        _feedRegistry.feedUrls.length;
    return Row(
      children: [
        Expanded(
          child: Container(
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
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                    onPressed: () {
                      _searchCtrl.clear();
                      unawaited(_runSearch(''));
                    },
                  ),
                IconButton(
                  icon: const Icon(Icons.search_rounded, color: Color(0xFF38BDF8), size: 20),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                  tooltip: 'Search Catalog',
                  onPressed: () => unawaited(_runSearch(_searchCtrl.text)),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 6),
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: OutlinedButton.icon(
            onPressed: _openSourcesSheet,
            icon: const Icon(Icons.hub_outlined, size: 16),
            label: Text('Sources ($sourceCount)', style: const TextStyle(fontSize: 11.5)),
            style: OutlinedButton.styleFrom(
              foregroundColor: const Color(0xFF38BDF8),
              side: const BorderSide(color: Color(0xFF38BDF8), width: 0.7),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
          ),
        ),
      ],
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

  Widget _buildOpenCinemaRail() {
    return SizedBox(
      height: 150,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: _openCinema.length,
        separatorBuilder: (_, __) => const SizedBox(width: 10),
        itemBuilder: (_, idx) {
          final item = _openCinema[idx];
          final q = _queryForOpenItem(item);
          return SizedBox(
            width: 186,
            child: Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: const Color(0xFF151C2C),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: Colors.white12),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        item.year != null ? '${item.title} (${item.year})' : item.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${item.sourceName} · ${item.licenseLabel}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 10.5),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        item.synopsis,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Colors.white54, fontSize: 11),
                      ),
                    ],
                  ),
                  _buildDirectActionControl(q, compact: true),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildSeriesContinuityCard(VideoSeriesSummary s) {
    final report = _reconciled[s.seriesKey];
    final nextUnowned = report != null && report.nextAiredToDownload.isNotEmpty
        ? report.nextAiredToDownload.first.episodeCode
        : s.nextEpisodeToGet;
    final nextQuery = VideoResolutionQuery(
      title: s.displayName,
      isSeries: true,
      episodeCode: nextUnowned,
    );
    _ensureResolved(nextQuery);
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
            if (s.upNext != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: OutlinedButton.icon(
                  onPressed: () => widget.onPlayLocalVideo(s.upNext!.video),
                  icon: const Icon(Icons.play_arrow_rounded, size: 16),
                  label: Text('Play ${s.upNext!.episodeCode}'),
                  style: OutlinedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    foregroundColor: const Color(0xFF34D399),
                  ),
                ),
              ),
            Text(
              'Next episode: $nextUnowned',
              style: const TextStyle(color: Colors.white70, fontSize: 12, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 6),
            _buildDirectActionControl(nextQuery),
            if (missingList.isNotEmpty) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final code in missingList.take(3))
                    () {
                      final missQ = VideoResolutionQuery(
                        title: s.displayName,
                        isSeries: true,
                        episodeCode: code,
                      );
                      _ensureResolved(missQ);
                      return _buildCompactMissingChip(code, missQ);
                    }(),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildCompactMissingChip(String code, VideoResolutionQuery query) {
    final res = _resolutions[query.cacheKey];
    final owned = _findOwnedVideo(query);
    final dl = _findDownloadItem(query, res);
    if (owned != null || (dl != null && dl.state == DownloadState.completed)) {
      return ActionChip(
        visualDensity: VisualDensity.compact,
        backgroundColor: const Color(0xFF142E24),
        label: Text('Play $code', style: const TextStyle(color: Color(0xFF34D399), fontSize: 11.5)),
        onPressed: () {
          if (owned != null) {
            widget.onPlayLocalVideo(owned);
          } else if (dl?.savePath != null) {
            widget.onPlayDownloadedPath(dl!.savePath!, dl.filename);
          }
        },
      );
    }
    if (dl != null &&
        (dl.state == DownloadState.downloading || dl.state == DownloadState.queued)) {
      return Chip(
        visualDensity: VisualDensity.compact,
        backgroundColor: const Color(0xFF1E293B),
        label: Text(
          '$code · ${(dl.progress * 100).round()}%',
          style: const TextStyle(color: Color(0xFF38BDF8), fontSize: 11.5),
        ),
      );
    }
    final best = res?.bestOffer;
    if (best != null) {
      return ActionChip(
        visualDensity: VisualDensity.compact,
        backgroundColor: const Color(0xFF2B2214),
        label: Text(
          'Download $code${best.sizeLabel.isNotEmpty ? ' · ${best.sizeLabel}' : ''}',
          style: const TextStyle(color: Color(0xFFFBBF24), fontSize: 11.5),
        ),
        onPressed: () => unawaited(_startDirectDownload(query, best)),
      );
    }
    return Chip(
      visualDensity: VisualDensity.compact,
      backgroundColor: const Color(0xFF1F2937),
      label: Text(
        _resolvingKeys.contains(query.cacheKey) ? 'Missing $code…' : 'Missing $code',
        style: const TextStyle(color: Colors.white60, fontSize: 11),
      ),
    );
  }

  Widget _buildHorizontalPosterRail(List<CinemetaTitle> items) {
    return SizedBox(
      height: 232,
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
    final query = _queryForCinemeta(item);
    _ensureResolved(query);

    return SizedBox(
      width: 132,
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () => unawaited(_openTitleDetailSheet(item)),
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
                height: 128,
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
                          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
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
                      _buildDirectActionControl(query, compact: true),
                    ],
                  ),
                ),
              ),
            ],
          ),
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
              const SizedBox(height: 8),
              for (final m in missing) ...[
                () {
                  final q = _queryForCinemeta(m);
                  _ensureResolved(q);
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          m.year != null ? '${m.name} (${m.year})' : m.name,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 4),
                        _buildDirectActionControl(q),
                      ],
                    ),
                  );
                }(),
              ],
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildWatchlistRow(WatchlistEntry entry) {
    final q = _queryForWatchlist(entry);
    _ensureResolved(q);
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: const Color(0xFF151C2C),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.white12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.bookmark_rounded, color: Color(0xFF38BDF8), size: 17),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  entry.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600),
                ),
              ),
              IconButton(
                icon: const Icon(Icons.delete_outline, color: Colors.white38, size: 18),
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                onPressed: () async {
                  await _watchlist.removeEntry(entry.id);
                  if (mounted) setState(() {});
                },
              ),
            ],
          ),
          if (entry.nextExpectedEpisode != null)
            Text(
              '${entry.kind.label} • Next: ${entry.nextExpectedEpisode}',
              style: const TextStyle(color: Colors.white54, fontSize: 11),
            ),
          const SizedBox(height: 6),
          _buildDirectActionControl(q),
        ],
      ),
    );
  }

  /// Core honest per-tile action control: Play | Live Progress | Retry |
  /// Verified Download (+ quality picker) | Checking... | Add Source.
  Widget _buildDirectActionControl(
    VideoResolutionQuery query, {
    bool compact = false,
  }) {
    final owned = _findOwnedVideo(query);
    if (owned != null) {
      return SizedBox(
        width: compact ? double.infinity : null,
        height: compact ? 28 : 34,
        child: OutlinedButton.icon(
          onPressed: () => widget.onPlayLocalVideo(owned),
          icon: const Icon(Icons.play_arrow_rounded, size: 15),
          label: Text(
            'Play',
            style: TextStyle(fontSize: compact ? 11 : 12, fontWeight: FontWeight.w700),
          ),
          style: OutlinedButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            foregroundColor: const Color(0xFF34D399),
            side: const BorderSide(color: Color(0xFF34D399)),
          ),
        ),
      );
    }

    final res = _resolutions[query.cacheKey];
    final dlSvc = widget.downloadService;
    final activeItem = _findDownloadItem(query, res);

    if (activeItem != null) {
      if (activeItem.state == DownloadState.completed && activeItem.savePath != null) {
        return SizedBox(
          width: compact ? double.infinity : null,
          height: compact ? 28 : 34,
          child: FilledButton.icon(
            onPressed: () => widget.onPlayDownloadedPath(
              activeItem.savePath!,
              activeItem.filename,
            ),
            icon: const Icon(Icons.play_arrow_rounded, size: 15),
            label: Text(
              'Play',
              style: TextStyle(fontSize: compact ? 11 : 12, fontWeight: FontWeight.w700),
            ),
            style: FilledButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              backgroundColor: const Color(0xFF34D399),
              foregroundColor: Colors.black,
            ),
          ),
        );
      }

      if (activeItem.state == DownloadState.failed && dlSvc != null) {
        return SizedBox(
          width: compact ? double.infinity : null,
          height: compact ? 28 : 34,
          child: FilledButton.icon(
            onPressed: () => dlSvc.retry(activeItem),
            icon: const Icon(Icons.refresh_rounded, size: 15),
            label: Text('Retry', style: TextStyle(fontSize: compact ? 11 : 12)),
            style: FilledButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              backgroundColor: Colors.orangeAccent,
              foregroundColor: Colors.black,
            ),
          ),
        );
      }

      if (dlSvc != null) {
        final pct = (activeItem.progress * 100).round().clamp(0, 100);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: LinearProgressIndicator(
                          value: activeItem.totalBytes > 0
                              ? activeItem.progress.clamp(0.0, 1.0)
                              : null,
                          minHeight: compact ? 4 : 5,
                          backgroundColor: Colors.white12,
                          color: const Color(0xFF38BDF8),
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        activeItem.state == DownloadState.paused
                            ? 'Paused · $pct%'
                            : activeItem.state == DownloadState.queued
                                ? 'Queued…'
                                : compact
                                    ? '$pct% · ${activeItem.receivedStr}'
                                    : '$pct% · ${activeItem.receivedStr}${activeItem.totalBytes > 0 ? ' / ${activeItem.sizeStr}' : ''}${activeItem.speed > 0 ? ' · ${activeItem.speedStr}' : ''}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Color(0xFF93C5FD), fontSize: 10),
                      ),
                    ],
                  ),
                ),
                InkWell(
                  onTap: () => activeItem.state == DownloadState.paused
                      ? dlSvc.resume(activeItem)
                      : dlSvc.pause(activeItem),
                  child: Padding(
                    padding: const EdgeInsets.only(left: 4),
                    child: Icon(
                      activeItem.state == DownloadState.paused
                          ? Icons.play_arrow_rounded
                          : Icons.pause_rounded,
                      size: 16,
                      color: const Color(0xFF38BDF8),
                    ),
                  ),
                ),
                InkWell(
                  onTap: () => unawaited(dlSvc.cancel(activeItem)),
                  child: const Padding(
                    padding: EdgeInsets.only(left: 3),
                    child: Icon(Icons.close_rounded, size: 15, color: Colors.white54),
                  ),
                ),
              ],
            ),
          ],
        );
      }
    }

    final best = res?.bestOffer;
    if (best != null) {
      final btnText = compact
          ? (best.sizeLabel.isNotEmpty ? best.sizeLabel : 'Download')
          : 'Download · ${best.compactLabel}';
      return Row(
        mainAxisSize: compact ? MainAxisSize.max : MainAxisSize.min,
        children: [
          if (compact)
            Expanded(
              child: SizedBox(
                height: 28,
                child: FilledButton.icon(
                  onPressed: dlSvc == null
                      ? null
                      : () => unawaited(_startDirectDownload(query, best)),
                  icon: const Icon(Icons.download_rounded, size: 13),
                  label: Text(
                    btnText,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700),
                  ),
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    backgroundColor: const Color(0xFF38BDF8),
                    foregroundColor: Colors.black,
                  ),
                ),
              ),
            )
          else
            FilledButton.icon(
              onPressed: dlSvc == null
                  ? null
                  : () => unawaited(_startDirectDownload(query, best)),
              icon: const Icon(Icons.download_rounded, size: 15),
              label: Text(
                btnText,
                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
              ),
              style: FilledButton.styleFrom(
                visualDensity: VisualDensity.compact,
                backgroundColor: const Color(0xFF38BDF8),
                foregroundColor: Colors.black,
              ),
            ),
          if ((res?.offers.length ?? 0) > 1)
            IconButton(
              icon: const Icon(Icons.tune_rounded, size: 16, color: Color(0xFF93C5FD)),
              padding: EdgeInsets.zero,
              constraints: BoxConstraints(
                minWidth: compact ? 24 : 32,
                minHeight: compact ? 26 : 32,
              ),
              tooltip: 'Choose quality',
              onPressed: () => unawaited(_openQualityPickerSheet(query, res!.offers)),
            ),
        ],
      );
    }

    if (_resolvingKeys.contains(query.cacheKey)) {
      return SizedBox(
        width: compact ? double.infinity : null,
        height: compact ? 28 : 32,
        child: OutlinedButton.icon(
          onPressed: null,
          icon: const SizedBox(
            width: 11,
            height: 11,
            child: CircularProgressIndicator(strokeWidth: 1.8),
          ),
          label: Text(
            'Checking…',
            style: TextStyle(fontSize: compact ? 10.5 : 11.5, color: Colors.white54),
          ),
          style: OutlinedButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            side: const BorderSide(color: Colors.white24),
          ),
        ),
      );
    }

    return SizedBox(
      width: compact ? double.infinity : null,
      height: compact ? 28 : 32,
      child: OutlinedButton.icon(
        onPressed: _openSourcesSheet,
        icon: const Icon(Icons.hub_outlined, size: 13),
        label: Text(
          'Add Source',
          style: TextStyle(fontSize: compact ? 10.5 : 11.5),
        ),
        style: OutlinedButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          foregroundColor: Colors.white70,
          side: const BorderSide(color: Colors.white24),
        ),
      ),
    );
  }

  Future<void> _openQualityPickerSheet(
    VideoResolutionQuery query,
    List<VerifiedDownloadOffer> offers,
  ) async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF141826),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.all(14),
          children: [
            Text(
              'Verified Direct Files — ${query.title}${query.normalizedEpisodeCode != null ? ' ${query.normalizedEpisodeCode}' : ''}',
              style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            for (final o in offers)
              ListTile(
                dense: true,
                leading: Icon(
                  o.withinBudget ? Icons.verified_rounded : Icons.video_file_outlined,
                  color: o.withinBudget ? const Color(0xFF34D399) : const Color(0xFF38BDF8),
                ),
                title: Text(
                  o.compactLabel,
                  style: const TextStyle(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w600),
                ),
                subtitle: Text(
                  '${o.sourceName} · ${o.filename}${o.withinBudget ? ' · Optimal' : ''}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white54, fontSize: 11.5),
                ),
                trailing: FilledButton(
                  style: FilledButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    backgroundColor: const Color(0xFF38BDF8),
                    foregroundColor: Colors.black,
                  ),
                  onPressed: () {
                    Navigator.pop(ctx);
                    unawaited(_startDirectDownload(query, o));
                  },
                  child: const Text('Download'),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _openTitleDetailSheet(CinemetaTitle item) async {
    final query = _queryForCinemeta(item);
    _ensureResolved(query);
    List<TvMazeEpisodeInfo>? seriesEps;
    var loadingEps = item.isSeries;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF121624),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (sheetCtx) => StatefulBuilder(
        builder: (_, setSheet) {
          if (item.isSeries && loadingEps) {
            unawaited(
              _tvMaze.lookupShowWithEpisodes(item.name).then((guide) {
                if (!sheetCtx.mounted) return;
                setSheet(() {
                  seriesEps =
                      guide?.episodes.reversed.take(16).toList() ?? const [];
                  loadingEps = false;
                });
                for (final e in seriesEps!.take(4)) {
                  _ensureResolved(
                    VideoResolutionQuery(
                      title: item.name,
                      imdbId: item.id.startsWith('tt') ? item.id : null,
                      isSeries: true,
                      season: e.season,
                      episode: e.number,
                      episodeCode: e.episodeCode,
                    ),
                  );
                }
              }),
            );
          }
          return DraggableScrollableSheet(
            expand: false,
            initialChildSize: 0.72,
            minChildSize: 0.45,
            maxChildSize: 0.92,
            builder: (_, scrollCtrl) {
              return ListenableBuilder(
                listenable: Listenable.merge([
                  _resolutionTick,
                  if (widget.downloadService != null) widget.downloadService!,
                ]),
                builder: (_, __) => ListView(
                  controller: scrollCtrl,
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (item.posterUrl != null)
                          ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: Image.network(
                              item.posterUrl!,
                              width: 72,
                              height: 104,
                              fit: BoxFit.cover,
                              errorBuilder: (_, __, ___) =>
                                  const SizedBox.shrink(),
                            ),
                          ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                item.year != null
                                    ? '${item.name} (${item.year})'
                                    : item.name,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 16.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 4),
                              if (item.genres.isNotEmpty)
                                Text(
                                  item.genres.join(' · '),
                                  style: const TextStyle(
                                    color: Color(0xFF93C5FD),
                                    fontSize: 12,
                                  ),
                                ),
                              if (item.rating != null)
                                Text(
                                  '★ ${item.rating!.toStringAsFixed(1)} IMDb',
                                  style: const TextStyle(
                                    color: Color(0xFFFBBF24),
                                    fontSize: 12,
                                  ),
                                ),
                              const SizedBox(height: 8),
                              _buildDirectActionControl(query),
                            ],
                          ),
                        ),
                      ],
                    ),
                    if (item.description != null &&
                        item.description!.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      Text(
                        item.description!,
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 12.5,
                        ),
                      ),
                    ],
                    if (item.isSeries) ...[
                      const Divider(height: 22),
                      const Text(
                        'Recent Episodes',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 8),
                      if (loadingEps)
                        const Center(
                          child: Padding(
                            padding: EdgeInsets.all(16),
                            child: CircularProgressIndicator(),
                          ),
                        )
                      else if (seriesEps == null || seriesEps!.isEmpty)
                        const Text(
                          'No episode guide entries returned.',
                          style: TextStyle(color: Colors.white54, fontSize: 12),
                        )
                      else
                        for (final ep in seriesEps!)
                          () {
                            final epQ = VideoResolutionQuery(
                              title: item.name,
                              imdbId: item.id.startsWith('tt') ? item.id : null,
                              isSeries: true,
                              season: ep.season,
                              episode: ep.number,
                              episodeCode: ep.episodeCode,
                            );
                            _ensureResolved(epQ);
                            return Container(
                              margin: const EdgeInsets.only(bottom: 8),
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: const Color(0xFF151C2C),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '${ep.episodeCode}${ep.name.isNotEmpty ? ' — ${ep.name}' : ''}',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  _buildDirectActionControl(epQ),
                                ],
                              ),
                            );
                          }(),
                    ],
                  ],
                ),
              );
            },
          );
        },
      ),
    );
  }

  Future<void> _openSourcesSheet() async {
    final addonUrlCtrl = TextEditingController();
    final jfNameCtrl = TextEditingController();
    final jfUrlCtrl = TextEditingController();
    final jfKeyCtrl = TextEditingController();
    final compUrlCtrl = TextEditingController();
    final compTokenCtrl = TextEditingController();
    final rssUrlCtrl = TextEditingController();
    String? statusMsg;
    var busy = false;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF121624),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (sheetCtx) => StatefulBuilder(
        builder: (_, setSheet) => SafeArea(
          child: Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.of(sheetCtx).viewInsets.bottom,
            ),
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
              children: [
                const Text(
                  'Direct Video Download Sources',
                  style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 4),
                const Text(
                  'Connect verified HTTP media addons, Jellyfin/Emby servers, Makaw PC Companion, or direct RSS feeds. Makaw checks links in the background so Download starts immediately with no browser.',
                  style: TextStyle(color: Colors.white60, fontSize: 12),
                ),
                if (statusMsg != null) ...[
                  const SizedBox(height: 8),
                  Text(statusMsg!, style: const TextStyle(color: Color(0xFF38BDF8), fontSize: 12)),
                ],
                const Divider(height: 20),
                const ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.verified_rounded, color: Color(0xFF34D399), size: 20),
                  title: Text('Internet Archive & Open Cinema', style: TextStyle(color: Colors.white, fontSize: 13)),
                  subtitle: Text('Built-in verified public-domain direct MP4s', style: TextStyle(color: Colors.white54, fontSize: 11)),
                  trailing: Text('Active', style: TextStyle(color: Color(0xFF34D399), fontSize: 11.5, fontWeight: FontWeight.w700)),
                ),
                for (final c in _connectors.connectors)
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.extension_rounded, color: Color(0xFF38BDF8), size: 20),
                    title: Text(c.name, style: const TextStyle(color: Colors.white, fontSize: 13)),
                    subtitle: Text('${c.type.label} · ${c.baseUrl}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white54, fontSize: 11)),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Switch(
                          value: c.enabled,
                          onChanged: (v) async {
                            await _connectors.toggleConnector(c.id, v);
                            if (sheetCtx.mounted) setSheet(() {});
                          },
                        ),
                        IconButton(
                          icon: const Icon(Icons.delete_outline, color: Colors.white38, size: 18),
                          onPressed: () async {
                            await _connectors.removeConnector(c.id);
                            if (sheetCtx.mounted) setSheet(() {});
                          },
                        ),
                      ],
                    ),
                  ),
                for (final feed in _feedRegistry.feedUrls)
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.rss_feed_rounded, color: Color(0xFFF59E0B), size: 20),
                    title: Text(feed, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 12.5)),
                    subtitle: const Text('Direct Video RSS Feed', style: TextStyle(color: Colors.white54, fontSize: 11)),
                    trailing: IconButton(
                      icon: const Icon(Icons.delete_outline, color: Colors.white38, size: 18),
                      onPressed: () async {
                        await _feedRegistry.removeFeedUrl(feed);
                        if (sheetCtx.mounted) setSheet(() {});
                      },
                    ),
                  ),
                const Divider(height: 20),
                const Text('Add Stremio Stream Addon (manifest.json)', style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600)),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: addonUrlCtrl,
                        style: const TextStyle(color: Colors.white, fontSize: 12.5),
                        decoration: const InputDecoration(
                          isDense: true,
                          hintText: 'https://.../manifest.json',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      onPressed: busy
                          ? null
                          : () async {
                              setSheet(() => busy = true);
                              final res = await _connectors.addStremioAddon(addonUrlCtrl.text);
                              if (!sheetCtx.mounted) return;
                              setSheet(() {
                                busy = false;
                                statusMsg = res.error ?? 'Connected ${res.connector!.name}';
                                if (res.error == null) addonUrlCtrl.clear();
                              });
                            },
                      child: const Text('Add'),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                const Text('Add Jellyfin / Emby Server', style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600)),
                const SizedBox(height: 6),
                TextField(
                  controller: jfNameCtrl,
                  style: const TextStyle(color: Colors.white, fontSize: 12.5),
                  decoration: const InputDecoration(isDense: true, hintText: 'Name (e.g. Home Server)', border: OutlineInputBorder()),
                ),
                const SizedBox(height: 6),
                TextField(
                  controller: jfUrlCtrl,
                  style: const TextStyle(color: Colors.white, fontSize: 12.5),
                  decoration: const InputDecoration(isDense: true, hintText: 'http://192.168.1.50:8096', border: OutlineInputBorder()),
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: jfKeyCtrl,
                        style: const TextStyle(color: Colors.white, fontSize: 12.5),
                        decoration: const InputDecoration(isDense: true, hintText: 'API Key (optional)', border: OutlineInputBorder()),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      onPressed: () async {
                        final res = await _connectors.addJellyfinServer(
                          name: jfNameCtrl.text,
                          baseUrl: jfUrlCtrl.text,
                          apiKey: jfKeyCtrl.text,
                        );
                        if (!sheetCtx.mounted) return;
                        setSheet(() {
                          statusMsg = res.error ?? 'Connected ${res.connector!.name}';
                          if (res.error == null) {
                            jfNameCtrl.clear();
                            jfUrlCtrl.clear();
                            jfKeyCtrl.clear();
                          }
                        });
                      },
                      child: const Text('Add'),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                const Text('Add Makaw PC Companion (LAN)', style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600)),
                const SizedBox(height: 6),
                TextField(
                  controller: compUrlCtrl,
                  style: const TextStyle(color: Colors.white, fontSize: 12.5),
                  decoration: const InputDecoration(isDense: true, hintText: 'http://192.168.1.25:4742', border: OutlineInputBorder()),
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: compTokenCtrl,
                        style: const TextStyle(color: Colors.white, fontSize: 12.5),
                        decoration: const InputDecoration(isDense: true, hintText: 'Pairing Bearer Token', border: OutlineInputBorder()),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      onPressed: () async {
                        final res = await _connectors.addCompanionServer(
                          name: '',
                          baseUrl: compUrlCtrl.text,
                          token: compTokenCtrl.text,
                        );
                        if (!sheetCtx.mounted) return;
                        setSheet(() {
                          statusMsg = res.error ?? 'Connected ${res.connector!.name}';
                          if (res.error == null) {
                            compUrlCtrl.clear();
                            compTokenCtrl.clear();
                          }
                        });
                      },
                      child: const Text('Add'),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                const Text('Add Direct Video RSS Feed', style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600)),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: rssUrlCtrl,
                        style: const TextStyle(color: Colors.white, fontSize: 12.5),
                        decoration: const InputDecoration(isDense: true, hintText: 'https://.../feed.xml', border: OutlineInputBorder()),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      onPressed: () async {
                        final ok = await _feedRegistry.addFeedUrl(rssUrlCtrl.text);
                        if (!sheetCtx.mounted) return;
                        setSheet(() {
                          statusMsg = ok ? 'Added RSS video feed.' : 'Enter a valid http(s) feed URL.';
                          if (ok) rssUrlCtrl.clear();
                        });
                      },
                      child: const Text('Add'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
    addonUrlCtrl.dispose();
    jfNameCtrl.dispose();
    jfUrlCtrl.dispose();
    jfKeyCtrl.dispose();
    compUrlCtrl.dispose();
    compTokenCtrl.dispose();
    rssUrlCtrl.dispose();
  }

  static String _norm(String raw) =>
      MediaFilenameHeuristics.stripExtension(raw)
          .toLowerCase()
          .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
          .trim();
}
