import 'package:flutter/material.dart';
import '../../../../core/storage/subtitle_service.dart';
import '../../../../core/theme/makaw_theme.dart';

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

  Future<void> _load() async {
    setState(() => _isLoading = true);
    final q = _query.trim();
    var cues = q.isNotEmpty ? await SubtitleService.search(q) : await SubtitleService.listMedia();
    final grouped = <String, List<SubtitleCue>>{};
    for (final c in cues) {
      grouped.putIfAbsent(c.mediaId, () => []);
      grouped[c.mediaId]!.add(c);
    }
    final groups = grouped.entries
        .map((e) => _MediaGroup(e.key, e.value.first.mediaTitle, e.value))
        .toList()
      ..sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
    if (mounted) setState(() {
      _groups = groups;
      _isLoading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = MakawColors.of(context);
    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(
        backgroundColor: c.surface,
        leading: IconButton(
          icon: Icon(Icons.arrow_back, color: c.textPrimary),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: TextField(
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
          if (_query.isNotEmpty)
            IconButton(
              icon: Icon(Icons.close, color: c.textSecondary),
              onPressed: () {
                _searchController.clear();
                _query = '';
                _load();
              },
            ),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator(color: Color(0xFFF87171)))
          : _selectedMedia != null
              ? _buildDetail(context)
              : _groups.isEmpty
                  ? _buildEmptyState(context)
                  : _buildList(context),
    );
  }

  Widget _buildEmptyState(BuildContext context) {
    final c = MakawColors.of(context);
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.subtitles_outlined, size: 64, color: c.textSubtle),
          const SizedBox(height: 16),
          Text(
            _query.isNotEmpty ? 'No results' : 'No saved subtitles',
            style: TextStyle(color: c.textMuted, fontSize: 16),
          ),
          const SizedBox(height: 8),
          Text('Subtitles saved from the video player appear here',
              style: TextStyle(color: c.textSubtle, fontSize: 13)),
        ],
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
          title: Text(g.title, style: TextStyle(color: c.textPrimary, fontSize: 14)),
          subtitle: Text('${g.cues.length} cues', style: TextStyle(color: c.textMuted, fontSize: 12)),
          trailing: Icon(Icons.chevron_right, color: c.textSubtle),
          onTap: () async {
            final cues = await SubtitleService.cuesForMedia(g.mediaId);
            setState(() {
              _selectedMedia = g.mediaId;
              _selectedCues = cues;
            });
          },
        );
      },
    );
  }

  Widget _buildDetail(BuildContext context) {
    final c = MakawColors.of(context);
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Row(
            children: [
              IconButton(
                icon: Icon(Icons.arrow_back, color: c.textSecondary),
                onPressed: () => setState(() {
                  _selectedMedia = null;
                  _selectedCues = [];
                }),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  _groups.isEmpty ? '' : (_groups.firstWhere((g) => g.mediaId == _selectedMedia).title),
                  style: TextStyle(color: c.textPrimary, fontSize: 16, fontWeight: FontWeight.w600),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              IconButton(
                icon: const Icon(Icons.delete_outline, color: Color(0xFFF87171)),
                onPressed: () async {
                  await SubtitleService.deleteMedia(_selectedMedia!);
                  setState(() {
                    _selectedMedia = null;
                    _selectedCues = [];
                  });
                  await _load();
                },
              ),
            ],
          ),
        ),
        Divider(color: c.divider),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.all(16),
            itemCount: _selectedCues.length,
            itemBuilder: (_, i) {
              final cue = _selectedCues[i];
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${_fmtTime(cue.startMs)} → ${_fmtTime(cue.endMs)}',
                      style: TextStyle(color: c.textSubtle, fontSize: 12),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(cue.text,
                          style: TextStyle(color: c.textPrimary, fontSize: 14, height: 1.5)),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ],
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
