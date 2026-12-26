import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../../../core/brand/makaw_brand.dart';
import '../../../../core/platform/file_exclusion_filter.dart';
import '../../../../core/platform/platform_paths.dart';
import '../../../../core/theme/makaw_theme.dart';
import '../../../documents/data/services/document_service.dart';
import '../../../media/data/services/video_player_service.dart';
import '../../../music/data/services/music_player_service.dart';

Future<String> getAppDocsDir() async {
  final dir = await getApplicationDocumentsDirectory();
  return dir.path;
}

/// Result entry kinds surfaced in Universal Search (`HM3`).
enum SearchResultKind { tool, media, document, folder, file, history, web }

/// Scope filter pills for Universal Search (`HM3`).
enum SearchScope {
  all('All'),
  tools('Tools'),
  media(MakawBrand.media),
  docs(MakawBrand.documents),
  files('Files'),
  history('History');

  final String label;
  const SearchScope(this.label);
}

/// A single universal-search result.
class UniversalSearchResult {
  final SearchResultKind kind;
  final String title;
  final String subtitle;
  final IconData icon;
  final Color accent;
  final void Function() onTap;

  const UniversalSearchResult({
    required this.kind,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.accent,
    required this.onTap,
  });
}

/// Universal Search & Command Palette (`HM3`).
///
/// Distinct from the browser omnibox / NTP: queries tools, indexed workspace
/// files/folders, local Music/Video, Documents, and Browser History offline with
/// strict [FileExclusionFilter] & private-path enforcement. Only an explicit tap
/// on "Search on the Web" bridges into the browser.
class UniversalSearchPalette extends StatefulWidget {
  final void Function(String view) onOpenTool;
  final void Function(String path) onOpenFile;
  final void Function(String term) onSearchWeb;
  final List<SongInfo> songs;
  final List<VideoFileInfo> videos;
  final List<DocumentFileInfo> documents;
  final List<Map<String, dynamic>> historyEntries;
  final void Function(String url)? onOpenUrl;
  final void Function(SongInfo song)? onPlaySong;
  final void Function(VideoFileInfo video)? onPlayVideo;
  final List<String>? scanRootsOverride;

  const UniversalSearchPalette({
    super.key,
    required this.onOpenTool,
    required this.onOpenFile,
    required this.onSearchWeb,
    this.songs = const [],
    this.videos = const [],
    this.documents = const [],
    this.historyEntries = const [],
    this.onOpenUrl,
    this.onPlaySong,
    this.onPlayVideo,
    this.scanRootsOverride,
  });

  @override
  State<UniversalSearchPalette> createState() => _UniversalSearchPaletteState();
}

class _UniversalSearchPaletteState extends State<UniversalSearchPalette> {
  final TextEditingController _controller = TextEditingController();
  final FocusNode _focusNode = FocusNode();
  SearchScope _scope = SearchScope.all;
  bool _scanning = false;
  bool _scanned = false;
  final List<_FsEntry> _indexed = [];

  static const List<_ToolDef> _tools = [
    _ToolDef(MakawBrand.home, 'Home — dashboard, Continue & Recent', Icons.dashboard_rounded, Color(0xFF34D399), 'home', 'Home Perch'),
    _ToolDef(MakawBrand.studio, 'Studio — write, run & debug projects', Icons.code_rounded, Color(0xFF818CF8), 'studio', 'Code Studio Studio Anvil'),
    _ToolDef('Projects', 'Manage your workspace projects', Icons.folder_rounded, Color(0xFFFBBF24), 'projects', 'Anvil Projects'),
    _ToolDef('Git', 'Version control & repositories', Icons.account_tree_rounded, Color(0xFFF472B6), 'git', 'Anvil Git'),
    _ToolDef('Snippets', 'Reusable code & text snippets', Icons.content_paste_rounded, Color(0xFF34D399), 'snippets', 'Anvil Snippets'),
    _ToolDef(MakawBrand.shell, 'Terminal — command-line shell & SSH', Icons.terminal_rounded, Color(0xFF22D3EE), 'terminal', 'Terminal Shell Anvil'),
    _ToolDef(MakawBrand.documents, 'Documents — browse Folio library', Icons.edit_document, Color(0xFFFBBF24), 'documents', 'Documents Folio Docs Sheets Slides TeX PDF Shelf Jot'),
    _ToolDef('Docs Pro', 'Docs Pro — create & edit documents, sheets and slides', Icons.edit_note_rounded, Color(0xFF60A5FA), 'docspro', 'Docs Pro Word Document Spreadsheet Slides Presentation'),
    _ToolDef(MakawBrand.files, 'File Explorer — browse files on device', Icons.folder_open_rounded, Color(0xFF34D399), 'files', 'File Explorer Files'),
    _ToolDef('Trash', 'Recover recently trashed items', Icons.delete_outline_rounded, Color(0xFFF87171), 'trash', 'Trash'),
    _ToolDef(MakawBrand.media, 'Lounge — Echo (Music) & Cinema (Video)', Icons.video_collection_outlined, Color(0xFFF87171), 'media', 'Media Hub Media Lounge Echo Cinema'),
    _ToolDef(MakawBrand.video, 'Video player — watch movies, series & clips', Icons.smart_display_rounded, Color(0xFFF87171), 'player', 'Video Player Video Cinema'),
    _ToolDef(MakawBrand.music, 'Music player — play your audio library', Icons.music_note_rounded, Color(0xFFF472B6), 'music', 'Music Player Music Echo'),
    _ToolDef(MakawBrand.gallery, 'Iris — gallery, photo viewer & editor', Icons.auto_fix_high_rounded, Color(0xFF818CF8), 'iris', 'Images Gallery Photos Iris Photo Editor'),
    _ToolDef('Media Sniffer', 'Discover media on network', Icons.wifi_tethering_rounded, Color(0xFF22D3EE), 'sniffer', 'Compass Media Sniffer'),
    _ToolDef('Downloads', 'View downloaded files', Icons.download_rounded, Color(0xFFFB923C), 'downloads', 'Compass Downloads'),
    _ToolDef('Cloud Sync', 'Sync across devices', Icons.cloud_rounded, Color(0xFF60A5FA), 'cloud', 'Cloud Sync'),
    _ToolDef('History', 'Browse Compass browsing history', Icons.history_rounded, Color(0xFF94A3B8), 'history', 'Browser History Compass'),
    _ToolDef(MakawBrand.browser, 'Browser — open the web browser', Icons.language_rounded, Color(0xFF00A7C2), 'browser', 'Browser Web Browser Compass'),
    _ToolDef('Settings', 'App-wide preferences', Icons.settings_rounded, Color(0xFF94A3B8), 'settings', 'Settings'),
  ];

  @override
  void initState() {
    super.initState();
    _controller.addListener(() {
      if (mounted) setState(() {});
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _focusNode.requestFocus();
      _scanWorkspace();
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  Future<void> _scanWorkspace({bool force = false}) async {
    if (_scanning || (_scanned && !force)) return;
    setState(() {
      _scanning = true;
      if (force) _indexed.clear();
    });

    final seenPaths = <String>{};
    final collected = <_FsEntry>[];

    Future<void> walk(Directory dir, int depth) async {
      if (depth > 3 || collected.length >= 500) return;
      try {
        if (!await dir.exists()) return;
        await for (final entity in dir.list(recursive: false, followLinks: false)) {
          if (!mounted || collected.length >= 500) return;
          final entityPath = entity.path;
          final name = p.basename(entityPath);
          if (FileExclusionFilter.shouldExclude(entityPath)) continue;
          final isDir = entity is Directory;
          if (isDir && FileExclusionFilter.isSystemDirectory(name)) continue;

          final key = entityPath.replaceAll('\\', '/').toLowerCase();
          if (seenPaths.add(key)) {
            collected.add(_FsEntry(name: name, path: entityPath, isDir: isDir));
          }
          if (isDir) {
            await walk(entity, depth + 1);
          }
        }
      } catch (_) {
        // Skip unreadable/restricted folders cleanly.
      }
    }

    try {
      final roots = <String>[];
      if (widget.scanRootsOverride != null) {
        roots.addAll(widget.scanRootsOverride!);
      } else {
        try {
          roots.add(await getAppDocsDir());
        } catch (_) {}
        try {
          for (final dir in PlatformPaths.documentScanDirs()) {
            if (!roots.contains(dir)) roots.add(dir);
          }
        } catch (_) {}
      }

      for (final rootPath in roots) {
        if (collected.length >= 500) break;
        if (FileExclusionFilter.shouldExclude(rootPath)) continue;
        await walk(Directory(rootPath), 0);
      }
    } catch (_) {}

    if (mounted) {
      setState(() {
        _indexed
          ..clear()
          ..addAll(collected);
        _scanning = false;
        _scanned = true;
      });
    }
  }

  List<UniversalSearchResult> _results(String query) {
    final q = query.trim().toLowerCase();
    final results = <UniversalSearchResult>[];

    bool includesScope(SearchScope target) => _scope == SearchScope.all || _scope == target;

    // 1. Tools
    if (includesScope(SearchScope.tools)) {
      results.addAll(
        _tools
            .where((t) =>
                q.isEmpty ||
                t.title.toLowerCase().contains(q) ||
                t.desc.toLowerCase().contains(q) ||
                t.aliases.toLowerCase().contains(q) ||
                t.view.contains(q))
            .map((t) => UniversalSearchResult(
                  kind: SearchResultKind.tool,
                  title: t.title,
                  subtitle: '${t.desc}  ·  Tool',
                  icon: t.icon,
                  accent: t.accent,
                  onTap: () => widget.onOpenTool(t.view),
                )),
      );
    }

    // 2. Local Music & Video
    if (includesScope(SearchScope.media) && q.isNotEmpty) {
      for (final s in widget.songs) {
        if (FileExclusionFilter.shouldExclude(s.filePath)) continue;
        if (s.displayTitle.toLowerCase().contains(q) ||
            s.displayArtist.toLowerCase().contains(q) ||
            s.fileName.toLowerCase().contains(q)) {
          results.add(UniversalSearchResult(
            kind: SearchResultKind.media,
            title: s.displayTitle,
            subtitle: '${s.displayArtist} · Audio',
            icon: Icons.music_note_rounded,
            accent: const Color(0xFFF472B6),
            onTap: () => (widget.onPlaySong != null
                ? widget.onPlaySong!(s)
                : widget.onOpenFile(s.filePath)),
          ));
          if (results.where((r) => r.kind == SearchResultKind.media).length >= 20) break;
        }
      }
      var videoCount = 0;
      for (final v in widget.videos) {
        if (FileExclusionFilter.shouldExclude(v.filePath)) continue;
        if (v.fileName.toLowerCase().contains(q) || v.folder.toLowerCase().contains(q)) {
          results.add(UniversalSearchResult(
            kind: SearchResultKind.media,
            title: v.fileName,
            subtitle: '${v.folder} · Video',
            icon: Icons.movie_outlined,
            accent: const Color(0xFFF87171),
            onTap: () => (widget.onPlayVideo != null
                ? widget.onPlayVideo!(v)
                : widget.onOpenFile(v.filePath)),
          ));
          videoCount++;
          if (videoCount >= 20) break;
        }
      }
    }

    // 3. Documents
    if (includesScope(SearchScope.docs) && q.isNotEmpty) {
      var docCount = 0;
      for (final d in widget.documents) {
        if (FileExclusionFilter.shouldExclude(d.filePath)) continue;
        if (d.fileName.toLowerCase().contains(q) ||
            d.category.toLowerCase().contains(q) ||
            d.folder.toLowerCase().contains(q)) {
          results.add(UniversalSearchResult(
            kind: SearchResultKind.document,
            title: d.fileName,
            subtitle: '${d.category.toUpperCase()} · ${d.folder}',
            icon: Icons.description_outlined,
            accent: const Color(0xFFFBBF24),
            onTap: () => widget.onOpenFile(d.filePath),
          ));
          docCount++;
          if (docCount >= 20) break;
        }
      }
    }

    // 4. Files & Folders (scanned index)
    if (includesScope(SearchScope.files) && q.isNotEmpty) {
      results.addAll(
        _indexed
            .where((e) => !FileExclusionFilter.shouldExclude(e.path))
            .where((e) => e.name.toLowerCase().contains(q))
            .take(30)
            .map((e) => UniversalSearchResult(
                  kind: e.isDir ? SearchResultKind.folder : SearchResultKind.file,
                  title: e.name,
                  subtitle: e.path,
                  icon: e.isDir ? Icons.folder_rounded : Icons.insert_drive_file_outlined,
                  accent: e.isDir ? const Color(0xFFFBBF24) : const Color(0xFF94A3B8),
                  onTap: () => widget.onOpenFile(e.path),
                )),
      );
    }

    // 5. Browser History (explicit user visits only, deduplicated by URL)
    if (includesScope(SearchScope.history) && q.isNotEmpty) {
      final seenUrls = <String>{};
      var historyCount = 0;
      for (final h in widget.historyEntries) {
        final url = h['url']?.toString() ?? '';
        final title = h['title']?.toString() ?? '';
        if (url.isEmpty) continue;
        final lowerUrl = url.toLowerCase();
        if (!lowerUrl.contains(q) && !title.toLowerCase().contains(q)) continue;
        if (!seenUrls.add(lowerUrl)) continue;
        results.add(UniversalSearchResult(
          kind: SearchResultKind.history,
          title: title.isEmpty ? url : title,
          subtitle: url,
          icon: Icons.history_rounded,
          accent: const Color(0xFF38BDF8),
          onTap: () => (widget.onOpenUrl != null ? widget.onOpenUrl!(url) : widget.onSearchWeb(url)),
        ));
        historyCount++;
        if (historyCount >= 15) break;
      }
    }

    return results;
  }

  @override
  Widget build(BuildContext context) {
    final c = MakawColors.of(context);
    final query = _controller.text.trim();
    return Scaffold(
      backgroundColor: c.bg,
      body: SafeArea(
        child: Column(
          children: [
            _buildHeader(context),
            _buildSearchField(context),
            _buildScopeStrip(context),
            Expanded(
              child: _buildResultsList(context, query),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader(BuildContext context) {
    final c = MakawColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 14, 16, 8),
      child: Row(
        children: [
          Expanded(
            child: Text(
              'Universal Search & Command Palette',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: c.textSecondary,
                fontSize: 13,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          IconButton(
            icon: Icon(Icons.refresh_rounded, color: c.textSubtle, size: 20),
            onPressed: () => _scanWorkspace(force: true),
            tooltip: 'Re-index local workspace',
          ),
          IconButton(
            icon: Icon(Icons.close, color: c.textMuted, size: 22),
            onPressed: () => Navigator.of(context).pop(),
            tooltip: 'Close',
          ),
        ],
      ),
    );
  }

  Widget _buildSearchField(BuildContext context) {
    final c = MakawColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 2, 20, 10),
      child: Container(
        height: 52,
        decoration: BoxDecoration(
          color: c.surface,
          borderRadius: BorderRadius.circular(26),
          border: Border.all(color: c.borderStrong),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          children: [
            Icon(Icons.search, color: c.textMuted, size: 22),
            const SizedBox(width: 12),
            Expanded(
              child: TextField(
                controller: _controller,
                focusNode: _focusNode,
                autofocus: true,
                style: TextStyle(color: c.textPrimary, fontSize: 15.5),
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  hintText: 'Search tools, Lounge, Folio, files & history...',
                  hintStyle: TextStyle(color: c.textSubtle, fontSize: 14),
                  border: InputBorder.none,
                  isDense: true,
                ),
                onSubmitted: (value) {
                  final v = value.trim();
                  if (v.isEmpty) return;
                  final results = _results(v);
                  if (results.isNotEmpty) {
                    results.first.onTap();
                  } else {
                    widget.onSearchWeb(v);
                  }
                },
              ),
            ),
            if (_controller.text.trim().isNotEmpty)
              IconButton(
                icon: Icon(Icons.close, color: c.textMuted, size: 20),
                constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
                onPressed: _controller.clear,
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildScopeStrip(BuildContext context) {
    final c = MakawColors.of(context);
    return SizedBox(
      height: 36,
      child: ListView.separated(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        scrollDirection: Axis.horizontal,
        itemCount: SearchScope.values.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (_, i) {
          final s = SearchScope.values[i];
          final active = _scope == s;
          return ChoiceChip(
            label: Text(s.label, style: TextStyle(fontSize: 12, color: active ? Colors.white : c.textSecondary)),
            selected: active,
            onSelected: (_) => setState(() => _scope = s),
            selectedColor: c.accent,
            backgroundColor: c.surface,
            side: BorderSide(color: active ? c.accent : c.border),
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            visualDensity: VisualDensity.compact,
          );
        },
      ),
    );
  }

  Widget _buildResultsList(BuildContext context, String query) {
    if (query.isEmpty) {
      return _buildEmptyState();
    }

    final results = _results(query);
    final tools = results.where((r) => r.kind == SearchResultKind.tool);
    final media = results.where((r) => r.kind == SearchResultKind.media);
    final docs = results.where((r) => r.kind == SearchResultKind.document);
    final folders = results.where((r) => r.kind == SearchResultKind.folder);
    final files = results.where((r) => r.kind == SearchResultKind.file);
    final history = results.where((r) => r.kind == SearchResultKind.history);

    return ListView(
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        if (tools.isNotEmpty) ...[
          _buildSectionLabel('Tools'),
          ...tools.map(_buildResultTile),
        ],
        if (media.isNotEmpty) ...[
          _buildSectionLabel(MakawBrand.media),
          ...media.map(_buildResultTile),
        ],
        if (docs.isNotEmpty) ...[
          _buildSectionLabel(MakawBrand.documents),
          ...docs.map(_buildResultTile),
        ],
        if (folders.isNotEmpty) ...[
          _buildSectionLabel('Folders'),
          ...folders.map(_buildResultTile),
        ],
        if (files.isNotEmpty) ...[
          _buildSectionLabel('Files'),
          ...files.map(_buildResultTile),
        ],
        if (history.isNotEmpty) ...[
          _buildSectionLabel('Compass History'),
          ...history.map(_buildResultTile),
        ],
        const SizedBox(height: 12),
        _buildWebSuggestion(context, query, hasLocalMatches: results.isNotEmpty),
      ],
    );
  }

  Widget _buildEmptyState() {
    final c = MakawColors.of(context);
    final filtered = _results('');
    return ListView(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
      children: [
        if (_scope == SearchScope.all || _scope == SearchScope.tools) ...[
          _buildSectionLabel('Tools'),
          ...filtered.map(_buildResultTile),
          const SizedBox(height: 12),
        ],
        _buildSectionLabel('Workspace Index'),
        if (_scanning)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 20),
            child: Center(
              child: SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(strokeWidth: 2, color: c.textSubtle),
              ),
            ),
          )
        else if (_indexed.isNotEmpty)
          ..._indexed.take(30).map((e) => _buildResultTile(UniversalSearchResult(
                kind: e.isDir ? SearchResultKind.folder : SearchResultKind.file,
                title: e.name,
                subtitle: e.path,
                icon: e.isDir ? Icons.folder_rounded : Icons.insert_drive_file_outlined,
                accent: e.isDir ? const Color(0xFFFBBF24) : c.textMuted,
                onTap: () => widget.onOpenFile(e.path),
              )))
        else
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Text(
              'Type to search tools, Echo, Cinema, Folio, local files & history.',
              style: TextStyle(color: c.textSubtle, fontSize: 13),
            ),
          ),
      ],
    );
  }

  Widget _buildSectionLabel(String label) {
    final c = MakawColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
      child: Text(
        label,
        style: TextStyle(
          color: c.textMuted,
          fontSize: 12,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.4,
        ),
      ),
    );
  }

  Widget _buildResultTile(UniversalSearchResult r) {
    final c = MakawColors.of(context);
    return InkWell(
      onTap: r.onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: c.surfaceHigh,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(r.icon, color: r.accent, size: 20),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    r.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: c.textPrimary, fontSize: 15, fontWeight: FontWeight.w500),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    r.subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: c.textSubtle, fontSize: 12),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Icon(Icons.chevron_right, color: c.textSubtle, size: 18),
          ],
        ),
      ),
    );
  }

  Widget _buildWebSuggestion(
    BuildContext context,
    String query, {
    required bool hasLocalMatches,
  }) {
    final c = MakawColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
      child: Material(
        color: c.surface,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () => widget.onSearchWeb(query),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: c.surfaceHigh,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Icon(Icons.language_rounded, color: Color(0xFF38BDF8), size: 22),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Search “$query” on the Web',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: c.textPrimary, fontSize: 15, fontWeight: FontWeight.w500),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        hasLocalMatches
                            ? 'Open explicit web results in Compass (Browser)'
                            : 'No local matches — open Google results in Compass (Browser)',
                        style: TextStyle(color: c.textSubtle, fontSize: 12),
                      ),
                    ],
                  ),
                ),
                Icon(Icons.open_in_new, color: c.textSubtle, size: 18),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ToolDef {
  final String title;
  final String desc;
  final IconData icon;
  final Color accent;
  final String view;
  final String aliases;
  const _ToolDef(this.title, this.desc, this.icon, this.accent, this.view, [this.aliases = '']);
}

class _FsEntry {
  final String name;
  final String path;
  final bool isDir;
  const _FsEntry({required this.name, required this.path, required this.isDir});
}
