import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../../data/project_search_service.dart';

/// Anvil Find in Files panel (AN-PARITY-FINDINFILES): bounded,
/// `FileExclusionFilter`-guarded literal search across the open project.
/// Tapping a hit opens its file in the editor.
class ProjectSearchPanel extends StatefulWidget {
  final Directory projectDir;
  final void Function(File file) onOpenFile;

  const ProjectSearchPanel({
    super.key,
    required this.projectDir,
    required this.onOpenFile,
  });

  @override
  State<ProjectSearchPanel> createState() => _ProjectSearchPanelState();
}

class _ProjectSearchPanelState extends State<ProjectSearchPanel> {
  final TextEditingController _controller = TextEditingController();
  Timer? _debounce;
  ProjectSearchResult? _result;
  String _query = '';
  bool _searching = false;
  int _runId = 0;

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _onChanged(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), () => _run(value));
  }

  Future<void> _run(String query) async {
    final runId = ++_runId;
    final trimmed = query.trim();
    if (trimmed.isEmpty) {
      if (mounted) {
        setState(() {
          _result = null;
          _query = '';
          _searching = false;
        });
      }
      return;
    }
    if (mounted) setState(() => _searching = true);
    final result = await ProjectSearchService(widget.projectDir).search(trimmed);
    if (!mounted || runId != _runId) return;
    setState(() {
      _result = result;
      _query = trimmed;
      _searching = false;
    });
  }

  String _statusLine() {
    if (_searching) return 'Searching…';
    final result = _result;
    if (result == null) return 'Searches project files (exclusions apply).';
    final hits = result.hits.length;
    final files = result.fileCount;
    final base =
        '$hits ${hits == 1 ? 'match' : 'matches'} in $files ${files == 1 ? 'file' : 'files'} · ${result.filesScanned} scanned';
    return result.truncated ? '$base · truncated' : base;
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
          child: TextField(
            key: const Key('projectSearchField'),
            controller: _controller,
            onChanged: _onChanged,
            onSubmitted: _run,
            style: const TextStyle(color: Colors.white, fontSize: 13),
            decoration: InputDecoration(
              hintText: 'Search in files',
              hintStyle: const TextStyle(color: Colors.white38, fontSize: 13),
              prefixIcon: const Icon(Icons.search, size: 17, color: Colors.white54),
              suffixIcon: _controller.text.isEmpty
                  ? null
                  : IconButton(
                      tooltip: 'Clear search',
                      icon: const Icon(Icons.clear, size: 16, color: Colors.white54),
                      onPressed: () {
                        _controller.clear();
                        _onChanged('');
                      },
                    ),
              filled: true,
              fillColor: const Color(0xFF1E293B),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(6),
                borderSide: BorderSide.none,
              ),
              contentPadding: const EdgeInsets.symmetric(vertical: 8),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text(
              _statusLine(),
              style: const TextStyle(color: Colors.white38, fontSize: 11),
            ),
          ),
        ),
        const SizedBox(height: 6),
        Expanded(child: _buildResults()),
      ],
    );
  }

  Widget _buildResults() {
    final result = _result;
    if (_searching && result == null) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    }
    if (result == null) {
      return const Center(
        child: Text(
          'Type to search across the project.',
          style: TextStyle(color: Colors.white38, fontSize: 12),
        ),
      );
    }
    if (result.hits.isEmpty) {
      return Center(
        child: Text(
          'No matches for “$_query”.',
          style: const TextStyle(color: Colors.white38, fontSize: 12),
        ),
      );
    }

    // Group consecutive hits by file, preserving scan order.
    final groups = <String, List<ProjectSearchHit>>{};
    final order = <String>[];
    for (final hit in result.hits) {
      final group = groups.putIfAbsent(hit.fullPath, () {
        order.add(hit.fullPath);
        return [];
      });
      group.add(hit);
    }

    final rows = <Widget>[];
    for (final path in order) {
      final group = groups[path]!;
      rows.add(
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
          child: Text(
            '${group.first.relativePath} (${group.length})',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: Colors.white70,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      );
      for (final hit in group) {
        rows.add(
          InkWell(
            key: Key('searchHit:${hit.locationLabel}'),
            onTap: () => widget.onOpenFile(File(hit.fullPath)),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 12, 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'L${hit.lineNumber}',
                    style: const TextStyle(color: Color(0xFF60A5FA), fontSize: 11),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      hit.previewLine,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white54, fontSize: 12),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      }
    }

    return ListView.builder(
      itemCount: rows.length,
      itemBuilder: (context, index) => rows[index],
    );
  }
}
