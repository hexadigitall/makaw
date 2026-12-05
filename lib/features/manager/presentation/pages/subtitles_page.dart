import 'package:flutter/material.dart';

import '../../../../core/storage/subtitle_service.dart';
import '../../../../core/theme/makaw_theme.dart';

/// Saved Subtitles Manager with portrait/landscape aligned AppBar detail navigation,
/// tabular timestamps, and PopScope unwinding.
class SubtitlesPage extends StatefulWidget {
  const SubtitlesPage({super.key});

  @override
  State<SubtitlesPage> createState() => _SubtitlesPageState();
}

class _SubtitlesPageState extends State<SubtitlesPage> {
  List<_MediaGroup> _groups = [];
  bool _isLoading = true;
  String _query = '';
  final _searchController = TextEditingController();
  String? _selectedMedia;
  String _selectedMediaTitle = '';
  List<SubtitleCue> _selectedCues = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _exitDetail() {
    setState(() {
      _selectedMedia = null;
      _selectedMediaTitle = '';
      _selectedCues = [];
    });
  }

  Future<void> _load() async {
    setState(() => _isLoading = true);
    final q = _query.trim();
    final cues = q.isNotEmpty ? await SubtitleService.search(q) : await SubtitleService.listMedia();
    final grouped = <String, List<SubtitleCue>>{};
    for (final c in cues) {
      grouped.putIfAbsent(c.mediaId, () => []);
      grouped[c.mediaId]!.add(c);
    }
    final groups = grouped.entries
        .map((e) => _MediaGroup(e.key, e.value.first.mediaTitle, e.value))
        .toList()
      ..sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
    if (mounted) {
      setState(() {
        _groups = groups;
        _isLoading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = MakawColors.of(context);
    final inDetail = _selectedMedia != null;

    return PopScope(
      canPop: !inDetail,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && inDetail) _exitDetail();
      },
      child: Scaffold(
        backgroundColor: c.bg,
        appBar: AppBar(
          backgroundColor: c.surface,
          leading: IconButton(
            icon: Icon(Icons.arrow_back, color: c.textPrimary),
            onPressed: () {
              if (inDetail) {
                _exitDetail();
              } else {
                Navigator.of(context).pop();
              }
            },
          ),
          title: inDetail
              ? Text(
                  _selectedMediaTitle,
                  style: TextStyle(color: c.textPrimary, fontSize: 16, fontWeight: FontWeight.w600),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                )
              : TextField(
                  controller: _searchController,
                  style: TextStyle(color: c.textPrimary, fontSize: 16),
                  decoration: InputDecoration(
                    hintText: 'Search subtitles',
                    hintStyle: TextStyle(color: c.textSubtle, fontSize: 16),
                    border: InputBorder.none,
                    prefixIcon: Icon(Icons.search, color: c.textSubtle, size: 22),
                    prefixIconConstraints: const BoxConstraints(minWidth: 40),
                  ),
                  onChanged: (v) {
                    _query = v.trim();
                    _load();
                  },
                ),
          actions: [
            if (!inDetail && _query.isNotEmpty)
              IconButton(
                icon: Icon(Icons.close, color: c.textSecondary),
                onPressed: () {
                  _searchController.clear();
                  _query = '';
                  _load();
                },
              ),
            if (inDetail)
              IconButton(
                icon: const Icon(Icons.delete_outline, color: Color(0xFFF87171)),
                tooltip: 'Delete saved subtitles',
                onPressed: () async {
                  await SubtitleService.deleteMedia(_selectedMedia!);
                  if (!mounted) return;
                  _exitDetail();
                  await _load();
                },
              ),
          ],
        ),
        body: _isLoading
            ? const Center(child: CircularProgressIndicator(color: Color(0xFFF87171)))
            : inDetail
                ? _buildDetail(context)
                : _groups.isEmpty
                    ? _buildEmptyState(context)
                    : _buildList(context),
      ),
    );
  }

  Widget _buildEmptyState(BuildContext context) {
    final c = MakawColors.of(context);
    return LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: constraints.maxHeight),
          child: Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.subtitles_outlined, size: 64, color: c.textSubtle),
                  const SizedBox(height: 16),
                  Text(
                    _query.isNotEmpty ? 'No results' : 'No saved subtitles',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: c.textMuted, fontSize: 16, fontWeight: FontWeight.w500),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Subtitles saved from the video player appear here',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: c.textSubtle, fontSize: 13),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildList(BuildContext context) {
    final c = MakawColors.of(context);
    return ListView.builder(
      padding: const EdgeInsets.only(bottom: 24),
      itemCount: _groups.length,
      itemBuilder: (_, i) {
        final g = _groups[i];
        return ListTile(
          leading: CircleAvatar(
            backgroundColor: c.surface,
            child: const Icon(Icons.closed_caption, color: Color(0xFFF87171)),
          ),
          title: Text(
            g.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: c.textPrimary, fontSize: 14),
          ),
          subtitle: Text('${g.cues.length} cues', style: TextStyle(color: c.textMuted, fontSize: 12)),
          trailing: Icon(Icons.chevron_right, color: c.textSubtle),
          onTap: () async {
            final cues = await SubtitleService.cuesForMedia(g.mediaId);
            if (!mounted) return;
            setState(() {
              _selectedMedia = g.mediaId;
              _selectedMediaTitle = g.title;
              _selectedCues = cues;
            });
          },
        );
      },
    );
  }

  Widget _buildDetail(BuildContext context) {
    final c = MakawColors.of(context);
    return ListView.builder(
      padding: const EdgeInsets.all(16),
      itemCount: _selectedCues.length,
      itemBuilder: (_, i) {
        final cue = _selectedCues[i];
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 96,
                child: Text(
                  '${_fmtTime(cue.startMs)} → ${_fmtTime(cue.endMs)}',
                  style: TextStyle(
                    color: c.textSubtle,
                    fontSize: 11.5,
                    fontFamily: 'monospace',
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  cue.text,
                  style: TextStyle(color: c.textPrimary, fontSize: 14, height: 1.5),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  String _fmtTime(int ms) {
    final s = (ms / 1000).floor();
    final mm = (s ~/ 60).toString().padLeft(2, '0');
    final ss = (s % 60).toString().padLeft(2, '0');
    return '$mm:$ss';
  }
}

class _MediaGroup {
  final String mediaId;
  final String title;
  final List<SubtitleCue> cues;
  _MediaGroup(this.mediaId, this.title, this.cues);
}
