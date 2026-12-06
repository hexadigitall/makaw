import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../../../browser/data/services/ad_blocker_service.dart';
import '../../../browser/data/services/content_blocker_service.dart';
import '../../../browser/presentation/providers/download_service.dart';

/// Parsed quality and codec metadata extracted from a media URL or filename.
class VideoStreamHints {
  final String? resolution;
  final String? codec;

  const VideoStreamHints({this.resolution, this.codec});

  bool get isCompactCodec => codec == 'HEVC/x265' || codec == 'AV1';

  String get badge =>
      [if (resolution != null) resolution!, if (codec != null) codec!].join(' • ');
}

/// Detected downloadable video candidate paired with probed size and hints.
class DetectedVideoStream {
  final String url;
  final int? sizeBytes;
  final VideoStreamHints hints;

  const DetectedVideoStream({
    required this.url,
    this.sizeBytes,
    required this.hints,
  });
}

/// User-configured quick source pinned strictly by the user in `SharedPreferences`.
///
/// Defaults to an empty list — Makaw ships zero hardcoded third-party streaming
/// or file-host URLs.
class UserVideoSource {
  static const String prefsKey = 'video_user_sources_v1';

  final String id;
  final String label;
  final String urlTemplate;

  const UserVideoSource({
    required this.id,
    required this.label,
    required this.urlTemplate,
  });

  /// Replaces `{query}` in [urlTemplate] with the URL-encoded search term.
  String resolveUrl(String query) {
    if (!urlTemplate.contains('{query}')) return urlTemplate;
    return urlTemplate.replaceAll(
      '{query}',
      Uri.encodeQueryComponent(query.trim()),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'label': label,
        'urlTemplate': urlTemplate,
      };

  static UserVideoSource? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    final id = raw['id']?.toString().trim() ?? '';
    final label = raw['label']?.toString().trim() ?? '';
    final tpl = raw['urlTemplate']?.toString().trim() ?? '';
    if (id.isEmpty || label.isEmpty || tpl.isEmpty) return null;
    final uri = Uri.tryParse(tpl.replaceAll('{query}', 'sample'));
    if (uri == null) return null;
    final scheme = uri.scheme.toLowerCase();
    if ((scheme != 'http' && scheme != 'https') || uri.host.trim().isEmpty) {
      return null;
    }
    return UserVideoSource(id: id, label: label, urlTemplate: tpl);
  }

  /// Validates a user-entered URL or `{query}` template before saving.
  static UserVideoSource? create({
    required String label,
    required String rawUrl,
    String? id,
  }) {
    var candidate = rawUrl.trim();
    if (candidate.isEmpty) return null;

    final schemeMatch = RegExp(r'^([a-zA-Z][a-zA-Z0-9+.-]*):').firstMatch(candidate);
    if (schemeMatch != null) {
      final scheme = schemeMatch.group(1)!.toLowerCase();
      if (scheme != 'http' && scheme != 'https') return null;
    } else {
      candidate = 'https://$candidate';
    }

    final parsed = Uri.tryParse(candidate.replaceAll('{query}', 'sample'));
    if (parsed == null) return null;
    final scheme = parsed.scheme.toLowerCase();
    if (scheme != 'http' && scheme != 'https') return null;
    final host = parsed.host.trim().toLowerCase();
    if (host.isEmpty || (!host.contains('.') && host != 'localhost')) {
      return null;
    }

    final resolvedLabel = label.trim().isEmpty ? host : label.trim();
    final resolvedId = (id != null && id.trim().isNotEmpty)
        ? id.trim()
        : '${host}_${DateTime.now().microsecondsSinceEpoch}';
    return UserVideoSource(
      id: resolvedId,
      label: resolvedLabel,
      urlTemplate: candidate,
    );
  }

  static Future<List<UserVideoSource>> loadAll() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(prefsKey);
      if (raw == null || raw.trim().isEmpty) return const [];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return decoded
          .map(UserVideoSource.fromJson)
          .whereType<UserVideoSource>()
          .toList(growable: false);
    } catch (_) {
      return const [];
    }
  }

  static Future<void> saveAll(List<UserVideoSource> sources) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      prefsKey,
      jsonEncode(sources.map((s) => s.toJson()).toList(growable: false)),
    );
  }
}

/// Embedded In-Video Browser & Direct Stream Grabber (`VD2`).
///
/// Lets users browse their own chosen sources, inspect detected media stream
/// sizes against episode/movie size budgets, and queue downloads directly into
/// Media → Video without leaving the Video Tool.
class InVideoAcquisitionSheet extends StatefulWidget {
  static const int defaultSeriesBudgetMb = 200;
  static const int defaultMovieBudgetMb = 400;

  final String title;
  final String? episodeCode;
  final String? episodeName;
  final String? initialUrl;
  final int? maxSizeBudgetMb;
  final DownloadService? downloadService;
  final void Function(DownloadItem item)? onDownloadStarted;
  final void Function(DownloadItem item)? onDownloadCompleted;

  const InVideoAcquisitionSheet({
    super.key,
    required this.title,
    this.episodeCode,
    this.episodeName,
    this.initialUrl,
    this.maxSizeBudgetMb,
    this.downloadService,
    this.onDownloadStarted,
    this.onDownloadCompleted,
  });

  static const Set<String> _directMediaExts = {
    '.mp4',
    '.mkv',
    '.webm',
    '.mov',
    '.m4v',
    '.avi',
    '.ts',
    '.m3u8',
  };

  /// Returns `200 MB` when acquiring a series episode, else `400 MB` for movies.
  static int defaultBudgetMb({String? episodeCode}) =>
      (episodeCode?.trim().isNotEmpty ?? false)
          ? defaultSeriesBudgetMb
          : defaultMovieBudgetMb;

  /// True when [sizeBytes] is strictly known (> 0) and within [maxBudgetMb].
  static bool fitsSizeBudget(int? sizeBytes, {required int maxBudgetMb}) =>
      sizeBytes != null &&
      sizeBytes > 0 &&
      sizeBytes <= maxBudgetMb * 1024 * 1024;

  /// Formats a byte count cleanly for stream picker chips and warnings.
  static String formatSizeMb(int sizeBytes) {
    if (sizeBytes <= 0) return 'Unknown';
    if (sizeBytes < 1024 * 1024) {
      return '${(sizeBytes / 1024).round()} KB';
    }
    if (sizeBytes < 1024 * 1024 * 1024) {
      return '${(sizeBytes / (1024 * 1024)).round()} MB';
    }
    return '${(sizeBytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }

  /// Extracts resolution and codec tokens commonly embedded in stream URLs.
  static VideoStreamHints classifyStreamHints(String url) {
    final lower = url.toLowerCase();
    String? resolution;
    if (RegExp(r'(^|[^0-9])(2160p|4k)([^a-z0-9]|$)').hasMatch(lower)) {
      resolution = '4K';
    } else if (RegExp(r'(^|[^0-9])1080p([^a-z0-9]|$)').hasMatch(lower)) {
      resolution = '1080p';
    } else if (RegExp(r'(^|[^0-9])720p([^a-z0-9]|$)').hasMatch(lower)) {
      resolution = '720p';
    } else if (RegExp(r'(^|[^0-9])480p([^a-z0-9]|$)').hasMatch(lower)) {
      resolution = '480p';
    } else if (RegExp(r'(^|[^0-9])360p([^a-z0-9]|$)').hasMatch(lower)) {
      resolution = '360p';
    }

    String? codec;
    if (RegExp(r'(^|[^a-z0-9])(x265|h\.?265|hevc)([^a-z0-9]|$)').hasMatch(lower)) {
      codec = 'HEVC/x265';
    } else if (RegExp(r'(^|[^a-z0-9])av1([^a-z0-9]|$)').hasMatch(lower)) {
      codec = 'AV1';
    } else if (RegExp(r'(^|[^a-z0-9])(x264|h\.?264|avc)([^a-z0-9]|$)').hasMatch(lower)) {
      codec = 'H.264/x264';
    }
    return VideoStreamHints(resolution: resolution, codec: codec);
  }

  /// Returns true when [url] uses an unsafe scheme or is flagged by ad/content blockers.
  static bool shouldBlockNavigation(
    String url, {
    required bool adBlocked,
    required bool contentBlocked,
  }) {
    final uri = Uri.tryParse(url.trim());
    final scheme = uri?.scheme.toLowerCase() ?? '';
    if (scheme != 'http' && scheme != 'https') return true;
    return adBlocked || contentBlocked;
  }

  /// Returns true when [rawUrl] points to a downloadable HTTP(S) media stream/file.
  static bool isDirectMediaUrl(String rawUrl) {
    final clean = rawUrl.trim();
    if (clean.isEmpty) return false;
    final uri = Uri.tryParse(clean);
    if (uri == null) return false;
    final scheme = uri.scheme.toLowerCase();
    if (scheme != 'http' && scheme != 'https') return false;
    if (uri.host.trim().isEmpty) return false;

    final pathLower = uri.path.toLowerCase();
    if (_directMediaExts.any((ext) => pathLower.endsWith(ext))) {
      return true;
    }
    final queryLower = uri.query.toLowerCase();
    if (_directMediaExts.any((ext) => queryLower.contains(ext))) {
      return true;
    }
    return false;
  }

  /// Builds a clean filename prefix so downloads land organized in Video Library (`DN1`).
  static String buildSuggestedEpisodeName({
    required String title,
    String? episodeCode,
    String? episodeName,
  }) {
    final parts = <String>[title.trim()];
    final ep = episodeCode?.trim() ?? '';
    final name = episodeName?.trim() ?? '';
    if (ep.isNotEmpty) parts.add(ep);
    if (name.isNotEmpty) parts.add(name);
    return parts
        .where((p) => p.isNotEmpty)
        .join(' - ')
        .replaceAll(RegExp(r'[\\/:*?"<>|]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  static String buildSearchUrl(String title, {String? episodeCode}) {
    final ep = episodeCode?.trim() ?? '';
    final query = ep.isNotEmpty ? '${title.trim()} $ep' : title.trim();
    return Uri.https('www.google.com', '/search', {'q': query}).toString();
  }

  @override
  State<InVideoAcquisitionSheet> createState() =>
      _InVideoAcquisitionSheetState();
}

class _InVideoAcquisitionSheetState extends State<InVideoAcquisitionSheet> {
  final AdBlockerService _adBlocker = AdBlockerService();
  final ContentBlockerService _contentBlocker = ContentBlockerService();
  InAppWebViewController? _webController;
  late final TextEditingController _addressCtrl;
  final List<String> _detectedMedia = [];
  final Map<String, int?> _streamSizes = {};
  final Set<String> _probingUrls = {};
  List<UserVideoSource> _userSources = const [];
  String _currentUrl = '';
  double _pageProgress = 0;
  bool _canGoBack = false;
  DownloadItem? _activeDownload;
  String? _completedNotifiedId;

  int get _budgetMb =>
      widget.maxSizeBudgetMb ??
      InVideoAcquisitionSheet.defaultBudgetMb(episodeCode: widget.episodeCode);

  bool get _isEpisodeTarget => widget.episodeCode?.trim().isNotEmpty ?? false;

  String get _searchQuery {
    final ep = widget.episodeCode?.trim() ?? '';
    return ep.isNotEmpty ? '${widget.title.trim()} $ep' : widget.title.trim();
  }

  String get _suggestedName => InVideoAcquisitionSheet.buildSuggestedEpisodeName(
        title: widget.title,
        episodeCode: widget.episodeCode,
        episodeName: widget.episodeName,
      );

  String get _resolvedInitialUrl {
    final raw = widget.initialUrl?.trim() ?? '';
    if (raw.startsWith('https://') || raw.startsWith('http://')) {
      return raw;
    }
    return InVideoAcquisitionSheet.buildSearchUrl(
      widget.title,
      episodeCode: widget.episodeCode,
    );
  }

  @override
  void initState() {
    super.initState();
    _currentUrl = _resolvedInitialUrl;
    _addressCtrl = TextEditingController(text: _currentUrl);
    if (InVideoAcquisitionSheet.isDirectMediaUrl(_currentUrl)) {
      _detectedMedia.add(_currentUrl);
      unawaited(_probeStreamSize(_currentUrl));
    }
    unawaited(_contentBlocker.loadSettings());
    unawaited(_loadUserSources());
  }

  @override
  void dispose() {
    _addressCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadUserSources() async {
    final loaded = await UserVideoSource.loadAll();
    if (!mounted) return;
    setState(() => _userSources = loaded);
  }

  Future<void> _probeStreamSize(String url) async {
    if (_streamSizes.containsKey(url) || !_probingUrls.add(url)) return;
    int? parsedLen;
    try {
      final resp = await http
          .head(Uri.parse(url))
          .timeout(const Duration(seconds: 4));
      final rawLen = resp.headers['content-length'];
      if (rawLen != null) {
        final v = int.tryParse(rawLen.trim());
        if (v != null && v > 0) parsedLen = v;
      }
    } catch (_) {
      parsedLen = null;
    } finally {
      _probingUrls.remove(url);
    }
    if (!mounted) return;
    setState(() => _streamSizes[url] = parsedLen);
  }

  void _recordMediaUrl(String url) {
    final clean = url.trim();
    if (!InVideoAcquisitionSheet.isDirectMediaUrl(clean)) return;
    if (_detectedMedia.contains(clean)) return;
    if (!mounted) return;
    setState(() => _detectedMedia.add(clean));
    unawaited(_probeStreamSize(clean));
  }

  Future<void> _navigateTo(String rawInput) async {
    final trimmed = rawInput.trim();
    if (trimmed.isEmpty) return;

    String targetUrl;
    final lower = trimmed.toLowerCase();
    if (lower.startsWith('https://') || lower.startsWith('http://')) {
      targetUrl = trimmed;
    } else if (!trimmed.contains(' ') && trimmed.contains('.')) {
      targetUrl = 'https://$trimmed';
    } else {
      targetUrl = Uri.https('www.google.com', '/search', {'q': trimmed}).toString();
    }

    final uri = Uri.tryParse(targetUrl);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) return;

    setState(() {
      _currentUrl = targetUrl;
      _addressCtrl.text = targetUrl;
    });
    await _webController?.loadUrl(
      urlRequest: URLRequest(url: WebUri(targetUrl)),
    );
  }

  Future<void> _pinCurrentOrCustomSource() async {
    final currentUri = Uri.tryParse(_currentUrl);
    final labelCtrl = TextEditingController(
      text: currentUri?.host.replaceFirst(RegExp(r'^www\.'), '') ?? '',
    );
    final urlCtrl = TextEditingController(text: _currentUrl);

    final created = await showDialog<UserVideoSource>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF141826),
        title: const Text(
          'Pin Quick Source',
          style: TextStyle(color: Colors.white, fontSize: 16),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: labelCtrl,
              style: const TextStyle(color: Colors.white, fontSize: 13),
              decoration: const InputDecoration(
                labelText: 'Label',
                hintText: 'e.g. My Media Server',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: urlCtrl,
              style: const TextStyle(color: Colors.white, fontSize: 13),
              decoration: const InputDecoration(
                labelText: 'URL or template',
                hintText: 'https://example.org/search?q={query}',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              final item = UserVideoSource.create(
                label: labelCtrl.text,
                rawUrl: urlCtrl.text,
              );
              if (item == null) {
                ScaffoldMessenger.of(ctx).showSnackBar(
                  const SnackBar(content: Text('Enter a valid http(s) URL.')),
                );
                return;
              }
              Navigator.pop(ctx, item);
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
    labelCtrl.dispose();
    urlCtrl.dispose();

    if (created == null || !mounted) return;
    final next = [..._userSources, created];
    await UserVideoSource.saveAll(next);
    if (!mounted) return;
    setState(() => _userSources = next);
  }

  Future<void> _confirmRemoveSource(UserVideoSource source) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF141826),
        title: const Text(
          'Remove Quick Source?',
          style: TextStyle(color: Colors.white, fontSize: 16),
        ),
        content: Text(
          'Remove "${source.label}" from your pinned sources?',
          style: const TextStyle(color: Colors.white70, fontSize: 13),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Keep'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final next = _userSources.where((s) => s.id != source.id).toList();
    await UserVideoSource.saveAll(next);
    if (!mounted) return;
    setState(() => _userSources = next);
  }

  Future<void> _queueDirectDownload(
    String url, {
    String? suggestedFilename,
  }) async {
    final mgr = widget.downloadService;
    if (mgr == null) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Download manager is initializing...')),
      );
      return;
    }
    final item = await mgr.enqueue(
      url,
      filename: suggestedFilename,
      explicitUserName: _suggestedName,
      isPrivate: false,
      pageTitle: widget.title,
      pageUrl: _currentUrl.isNotEmpty ? _currentUrl : url,
    );
    widget.onDownloadStarted?.call(item);
    if (!mounted) return;
    setState(() => _activeDownload = item);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Downloading into Video Library: $_suggestedName')),
    );
  }

  Future<bool> _confirmOverBudgetDownload(int contentLength) async {
    final sizeText = InVideoAcquisitionSheet.formatSizeMb(contentLength);
    final proceed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF141826),
        title: Text(
          'Over $_budgetMb MB target',
          style: const TextStyle(color: Colors.white, fontSize: 16),
        ),
        content: Text(
          'This file is $sizeText, above your $_budgetMb MB '
          '${_isEpisodeTarget ? 'episode' : 'movie'} target. Download anyway?',
          style: const TextStyle(color: Colors.white70, fontSize: 13),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Download Anyway'),
          ),
        ],
      ),
    );
    return proceed == true;
  }

  List<DetectedVideoStream> _sortedDetectedStreams() {
    final list = _detectedMedia
        .map(
          (url) => DetectedVideoStream(
            url: url,
            sizeBytes: _streamSizes[url],
            hints: InVideoAcquisitionSheet.classifyStreamHints(url),
          ),
        )
        .toList();
    list.sort((a, b) {
      final aFits = InVideoAcquisitionSheet.fitsSizeBudget(
        a.sizeBytes,
        maxBudgetMb: _budgetMb,
      );
      final bFits = InVideoAcquisitionSheet.fitsSizeBudget(
        b.sizeBytes,
        maxBudgetMb: _budgetMb,
      );
      if (aFits != bFits) return aFits ? -1 : 1;
      if (a.hints.isCompactCodec != b.hints.isCompactCodec) {
        return a.hints.isCompactCodec ? -1 : 1;
      }
      final aBytes = a.sizeBytes ?? 1 << 60;
      final bBytes = b.sizeBytes ?? 1 << 60;
      return aBytes.compareTo(bBytes);
    });
    return list;
  }

  Future<void> _showDetectedStreamsPicker() async {
    if (_detectedMedia.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Navigate or play the video to detect downloadable streams.'),
        ),
      );
      return;
    }
    for (final url in _detectedMedia) {
      unawaited(_probeStreamSize(url));
    }
    final streams = _sortedDetectedStreams();
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF141826),
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.all(14),
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Detected Streams (${streams.length})',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: const Color(0xFF1E293B),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    'Target: <= $_budgetMb MB (${_isEpisodeTarget ? 'Episode' : 'Movie'})',
                    style: const TextStyle(
                      color: Color(0xFF38BDF8),
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            for (final s in streams) _buildStreamPickerTile(ctx, s),
          ],
        ),
      ),
    );
  }

  Widget _buildStreamPickerTile(BuildContext sheetCtx, DetectedVideoStream s) {
    final sizeBytes = s.sizeBytes;
    final hasSize = sizeBytes != null && sizeBytes > 0;
    final fits = InVideoAcquisitionSheet.fitsSizeBudget(
      sizeBytes,
      maxBudgetMb: _budgetMb,
    );
    final sizeLabel = hasSize
        ? InVideoAcquisitionSheet.formatSizeMb(sizeBytes)
        : 'Size checking';
    final badgeColor = !hasSize
        ? Colors.white54
        : (fits ? const Color(0xFF34D399) : const Color(0xFFFBBF24));
    final hintText = s.hints.badge;

    return ListTile(
      dense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
      leading: Icon(Icons.video_file_rounded, color: badgeColor),
      title: Text(
        Uri.tryParse(s.url)?.pathSegments.lastOrNull ?? s.url,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(color: Colors.white, fontSize: 13),
      ),
      subtitle: Wrap(
        spacing: 6,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
            decoration: BoxDecoration(
              color: badgeColor.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(
              sizeLabel,
              style: TextStyle(
                color: badgeColor,
                fontSize: 10.5,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          if (hintText.isNotEmpty)
            Text(
              hintText,
              style: const TextStyle(color: Color(0xFF38BDF8), fontSize: 11),
            ),
        ],
      ),
      trailing: FilledButton(
        onPressed: () {
          Navigator.pop(sheetCtx);
          unawaited(_queueDirectDownload(s.url));
        },
        child: const Text('Get'),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final directMode = InVideoAcquisitionSheet.isDirectMediaUrl(_resolvedInitialUrl);
    return FractionallySizedBox(
      heightFactor: 0.92,
      child: Scaffold(
        backgroundColor: const Color(0xFF0E1320),
        appBar: AppBar(
          backgroundColor: const Color(0xFF141B2D),
          leading: IconButton(
            icon: const Icon(Icons.close_rounded, color: Colors.white),
            onPressed: () => Navigator.pop(context),
          ),
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _suggestedName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 14.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
              Text(
                Uri.tryParse(_currentUrl)?.host ?? 'In-Video Downloader',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white54, fontSize: 11),
              ),
            ],
          ),
          actions: [
            if (_canGoBack)
              IconButton(
                icon: const Icon(Icons.arrow_back_rounded, color: Colors.white70),
                tooltip: 'Back',
                onPressed: () => _webController?.goBack(),
              ),
            TextButton.icon(
              onPressed: _showDetectedStreamsPicker,
              icon: Icon(
                Icons.download_for_offline_rounded,
                size: 18,
                color: _detectedMedia.isNotEmpty
                    ? const Color(0xFF34D399)
                    : Colors.white54,
              ),
              label: Text(
                _detectedMedia.isEmpty
                    ? 'Streams'
                    : 'Get (${_detectedMedia.length})',
                style: TextStyle(
                  color: _detectedMedia.isNotEmpty
                      ? const Color(0xFF34D399)
                      : Colors.white70,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
          bottom: (!directMode && _pageProgress > 0 && _pageProgress < 1)
              ? PreferredSize(
                  preferredSize: const Size.fromHeight(2),
                  child: LinearProgressIndicator(
                    value: _pageProgress,
                    minHeight: 2,
                    color: const Color(0xFF38BDF8),
                    backgroundColor: Colors.transparent,
                  ),
                )
              : null,
        ),
        body: Column(
          children: [
            if (!directMode) _buildSourceBar(),
            if (_activeDownload != null && widget.downloadService != null)
              ListenableBuilder(
                listenable: widget.downloadService!,
                builder: (_, __) {
                  final dl = _activeDownload!;
                  if (dl.state == DownloadState.completed &&
                      _completedNotifiedId != dl.id) {
                    _completedNotifiedId = dl.id;
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (mounted) widget.onDownloadCompleted?.call(dl);
                    });
                  }
                  final pct = (dl.progress * 100).round();
                  return Container(
                    width: double.infinity,
                    color: const Color(0xFF102A24),
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                    child: Row(
                      children: [
                        const Icon(Icons.downloading_rounded,
                            color: Color(0xFF34D399), size: 18),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            dl.state == DownloadState.completed
                                ? 'Saved to Video Library: ${dl.filename}'
                                : '${dl.filename} • $pct%',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: Colors.white, fontSize: 12),
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            if (directMode)
              Padding(
                padding: const EdgeInsets.all(20),
                child: Card(
                  color: const Color(0xFF151E32),
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Direct Video Source Ready',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          _resolvedInitialUrl,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Colors.white70, fontSize: 12),
                        ),
                        const SizedBox(height: 14),
                        SizedBox(
                          width: double.infinity,
                          child: FilledButton.icon(
                            onPressed: () =>
                                _queueDirectDownload(_resolvedInitialUrl),
                            icon: const Icon(Icons.download_rounded),
                            label: const Text('Download to Video Library'),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              )
            else
              Expanded(
                child: InAppWebView(
                  initialUrlRequest: URLRequest(url: WebUri(_resolvedInitialUrl)),
                  initialSettings: InAppWebViewSettings(
                    javaScriptEnabled: true,
                    useOnDownloadStart: true,
                    useShouldOverrideUrlLoading: true,
                    javaScriptCanOpenWindowsAutomatically: false,
                    mediaPlaybackRequiresUserGesture: false,
                    contentBlockers: _adBlocker.getContentBlockerRules(),
                  ),
                  onWebViewCreated: (ctrl) => _webController = ctrl,
                  onProgressChanged: (_, p) {
                    if (mounted) setState(() => _pageProgress = p / 100.0);
                  },
                  onLoadStop: (ctrl, url) async {
                    final canBack = await ctrl.canGoBack();
                    if (!mounted) return;
                    final resolved = url?.toString() ?? _currentUrl;
                    setState(() {
                      _currentUrl = resolved;
                      _addressCtrl.text = resolved;
                      _canGoBack = canBack;
                    });
                  },
                  shouldOverrideUrlLoading: (_, navAction) async {
                    final targetUrl = navAction.request.url?.toString() ?? '';
                    final blocked = InVideoAcquisitionSheet.shouldBlockNavigation(
                      targetUrl,
                      adBlocked: _adBlocker.isBlocked(targetUrl),
                      contentBlocked: _contentBlocker.shouldBlockUrl(targetUrl),
                    );
                    return blocked
                        ? NavigationActionPolicy.CANCEL
                        : NavigationActionPolicy.ALLOW;
                  },
                  onCreateWindow: (_, __) async => false,
                  onLoadResource: (_, resource) {
                    final u = resource.url?.toString();
                    if (u != null) _recordMediaUrl(u);
                  },
                  onDownloadStartRequest: (_, req) async {
                    final url = req.url.toString();
                    if (req.contentLength > 0) {
                      _streamSizes[url] = req.contentLength;
                    }
                    _recordMediaUrl(url);
                    if (req.contentLength > _budgetMb * 1024 * 1024) {
                      final ok = await _confirmOverBudgetDownload(req.contentLength);
                      if (!ok || !mounted) return;
                    }
                    await _queueDirectDownload(
                      url,
                      suggestedFilename: req.suggestedFilename,
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildSourceBar() {
    return Container(
      color: const Color(0xFF101726),
      padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 36,
                  child: TextField(
                    controller: _addressCtrl,
                    style: const TextStyle(color: Colors.white, fontSize: 12.5),
                    textInputAction: TextInputAction.go,
                    onSubmitted: _navigateTo,
                    decoration: InputDecoration(
                      isDense: true,
                      filled: true,
                      fillColor: const Color(0xFF192236),
                      hintText: 'Enter URL or search...',
                      hintStyle: const TextStyle(color: Colors.white38, fontSize: 12),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: BorderSide.none,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              IconButton(
                onPressed: _pinCurrentOrCustomSource,
                tooltip: 'Pin Quick Source',
                icon: const Icon(
                  Icons.bookmark_add_outlined,
                  color: Color(0xFF38BDF8),
                  size: 20,
                ),
              ),
            ],
          ),
          if (_userSources.isNotEmpty) ...[
            const SizedBox(height: 6),
            SizedBox(
              height: 30,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: _userSources.length,
                separatorBuilder: (_, __) => const SizedBox(width: 6),
                itemBuilder: (_, idx) {
                  final src = _userSources[idx];
                  return GestureDetector(
                    onLongPress: () => _confirmRemoveSource(src),
                    child: ActionChip(
                      visualDensity: VisualDensity.compact,
                      backgroundColor: const Color(0xFF1B263B),
                      label: Text(
                        src.label,
                        style: const TextStyle(color: Colors.white, fontSize: 11.5),
                      ),
                      onPressed: () => _navigateTo(src.resolveUrl(_searchQuery)),
                    ),
                  );
                },
              ),
            ),
          ],
        ],
      ),
    );
  }
}
