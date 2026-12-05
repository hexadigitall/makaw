import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:open_filex/open_filex.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../../../../core/storage/lrc_storage_service.dart';
import '../../../../core/storage/lyric_service.dart';
import '../../../../core/theme/makaw_theme.dart';
import '../../../documents/presentation/pages/folders_page.dart';
import '../../../music/data/services/music_player_service.dart';
import '../../../music/presentation/pages/lyrics_creator_page.dart';

class LyricsPage extends StatefulWidget {
  const LyricsPage({super.key});

  @override
  State<LyricsPage> createState() => _LyricsPageState();
}

class _LyricsPageState extends State<LyricsPage> with SingleTickerProviderStateMixin {
  late TabController _tabCtrl;
  List<_SongGroup> _groups = [];
  List<File> _lrcFiles = [];
  String _lyricsFolder = '';
  bool _isLoading = true;
  String _query = '';
  final _searchController = TextEditingController();

  _SongGroup? _selectedGroup;
  List<Lyric> _selectedLines = [];
  File? _selectedFile;
  String _selectedFileContent = '';

  @override
  void initState() {
    super.initState();
    _tabCtrl = TabController(length: 2, vsync: this);
    _load();
  }

  @override
  void dispose() {
    _tabCtrl.dispose();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _isLoading = true);
    final q = _query.trim().toLowerCase();

    final folder = await LrcStorageService.lyricsFolderPath();
    final files = await LrcStorageService.listFolderLrcFiles();
    final filteredFiles = q.isEmpty
        ? files
        : files.where((f) => p.basename(f.path).toLowerCase().contains(q)).toList();

    final search = q.isNotEmpty ? await LyricService.search(_query.trim()) : await LyricService.listSongs();
    final grouped = <String, List<Lyric>>{};
    for (final l in search) {
      grouped.putIfAbsent(l.songId, () => []).add(l);
    }
    final groups = grouped.entries
        .map((e) => _SongGroup(e.key, e.value.first.songTitle, e.value.first.artist, e.value))
        .toList()
      ..sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));

    if (mounted) {
      setState(() {
        _lyricsFolder = folder;
        _lrcFiles = filteredFiles;
        _groups = groups;
        _isLoading = false;
      });
    }
  }

  void _toast(String msg) {
    if (!mounted) return;
    final c = MakawColors.of(context);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg, style: TextStyle(color: c.textPrimary)),
        backgroundColor: c.surface,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _pasteNewLrc() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final titleCtrl = TextEditingController();
    final artistCtrl = TextEditingController();
    final bodyCtrl = TextEditingController(text: data?.text ?? '');

    if (!mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        final c = MakawColors.of(ctx);
        return AlertDialog(
          backgroundColor: c.surface,
          title: Text('Save Pasted Lyrics / .LRC', style: TextStyle(color: c.textPrimary, fontSize: 16)),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: titleCtrl,
                  style: TextStyle(color: c.textPrimary),
                  decoration: InputDecoration(
                    labelText: 'Song Title *',
                    labelStyle: TextStyle(color: c.textSecondary),
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: artistCtrl,
                  style: TextStyle(color: c.textPrimary),
                  decoration: InputDecoration(
                    labelText: 'Artist',
                    labelStyle: TextStyle(color: c.textSecondary),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: bodyCtrl,
                  maxLines: 8,
                  style: TextStyle(color: c.textPrimary, fontSize: 12.5, fontFamily: 'monospace'),
                  decoration: InputDecoration(
                    hintText: '[00:12.40] Line of lyrics...',
                    hintStyle: TextStyle(color: c.textSubtle),
                    border: const OutlineInputBorder(),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFF472B6), foregroundColor: Colors.black),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Save .lrc'),
            ),
          ],
        );
      },
    );

    if (ok != true) return;
    final title = titleCtrl.text.trim();
    final body = bodyCtrl.text.trim();
    if (title.isEmpty || body.isEmpty) {
      _toast('Song title and lyrics are required');
      return;
    }
    final parsed = LrcStorageService.parseLrc(body);
    await LrcStorageService.saveLyricsForSong(
      songPath: '',
      title: title,
      artist: artistCtrl.text.trim(),
      syncedLines: parsed,
      plainText: parsed.isEmpty ? body : '',
    );
    _toast('Saved to MakawLyrics folder');
    await _load();
  }

  Future<void> _importFile() async {
    try {
      final picked = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['lrc', 'txt'],
      );
      final src = picked?.files.single.path;
      if (src == null) return;
      final folder = await LrcStorageService.lyricsFolderPath();
      final destPath = p.join(folder, p.basename(src));
      final raw = await File(src).readAsString();
      await File(destPath).writeAsString(raw);
      final base = p.basenameWithoutExtension(src);
      final parsed = LrcStorageService.parseLrc(raw);
      await LrcStorageService.saveLyricsForSong(
        songPath: '',
        title: base,
        artist: '',
        syncedLines: parsed,
        plainText: parsed.isEmpty ? raw : '',
      );
      _toast('Imported ${p.basename(src)} into MakawLyrics');
      await _load();
    } catch (e) {
      _toast('Import error: $e');
    }
  }

  Future<void> _launchCreatorForSong() async {
    final music = MusicPlayerService.shared;
    SongInfo? target = music?.currentSong;
    if (target == null && music != null && music.allSongs.isNotEmpty) {
      target = await showModalBottomSheet<SongInfo>(
        context: context,
        backgroundColor: MakawColors.of(context).surface,
        builder: (ctx) {
          final c = MakawColors.of(ctx);
          return ListView.builder(
            itemCount: music.allSongs.length,
            itemBuilder: (_, i) {
              final s = music.allSongs[i];
              return ListTile(
                leading: const Icon(Icons.music_note, color: Color(0xFFF472B6)),
                title: Text(s.displayTitle, style: TextStyle(color: c.textPrimary)),
                subtitle: Text(s.displayArtist, style: TextStyle(color: c.textMuted)),
                onTap: () => Navigator.pop(ctx, s),
              );
            },
          );
        },
      );
    }
    if (target == null || music == null) {
      _toast('Play or scan a song in Music to time lyrics');
      return;
    }
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => LyricsCreatorPage(service: music, song: target!)),
    );
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final c = MakawColors.of(context);
    final inDetail = _selectedGroup != null || _selectedFile != null;
    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(
        backgroundColor: c.surface,
        leading: IconButton(
          icon: Icon(Icons.arrow_back, color: c.textPrimary),
          onPressed: () {
            if (inDetail) {
              setState(() {
                _selectedGroup = null;
                _selectedLines = [];
                _selectedFile = null;
                _selectedFileContent = '';
              });
            } else {
              Navigator.of(context).pop();
            }
          },
        ),
        title: inDetail
            ? Text(
                _selectedFile != null
                    ? p.basenameWithoutExtension(_selectedFile!.path)
                    : _selectedGroup!.title,
                style: TextStyle(color: c.textPrimary, fontSize: 16, fontWeight: FontWeight.w600),
              )
            : TextField(
                controller: _searchController,
                style: TextStyle(color: c.textPrimary, fontSize: 16),
                decoration: InputDecoration(
                  hintText: 'Search lyrics & .lrc files',
                  hintStyle: TextStyle(color: c.textSubtle, fontSize: 15),
                  border: InputBorder.none,
                  prefixIcon: Icon(Icons.search, color: c.textSubtle, size: 22),
                  prefixIconConstraints: const BoxConstraints(minWidth: 36),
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
          if (!inDetail) ...[
            IconButton(
              tooltip: 'Paste .lrc / Lyrics',
              icon: Icon(Icons.content_paste_rounded, color: c.textSecondary),
              onPressed: _pasteNewLrc,
            ),
            IconButton(
              tooltip: 'Import .lrc File',
              icon: Icon(Icons.file_upload_outlined, color: c.textSecondary),
              onPressed: _importFile,
            ),
            IconButton(
              tooltip: 'Open MakawLyrics Folder',
              icon: const Icon(Icons.folder_open_rounded, color: Color(0xFFF472B6)),
              onPressed: () {
                if (_lyricsFolder.isEmpty) return;
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => FoldersPage(
                      initialPath: _lyricsFolder,
                      openFile: (path) async => OpenFilex.open(path),
                    ),
                  ),
                );
              },
            ),
          ],
        ],
        bottom: inDetail
            ? null
            : TabBar(
                controller: _tabCtrl,
                indicatorColor: const Color(0xFFF472B6),
                labelColor: c.textPrimary,
                unselectedLabelColor: c.textMuted,
                tabs: [
                  Tab(text: 'MakawLyrics (${_lrcFiles.length})'),
                  Tab(text: 'Library (${_groups.length})'),
                ],
              ),
      ),
      floatingActionButton: inDetail
          ? null
          : FloatingActionButton.extended(
              backgroundColor: const Color(0xFFF472B6),
              foregroundColor: Colors.black,
              icon: const Icon(Icons.timer_outlined),
              label: const Text('Lyrics Creator', style: TextStyle(fontWeight: FontWeight.w700)),
              onPressed: _launchCreatorForSong,
            ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator(color: Color(0xFFF472B6)))
          : _selectedFile != null
              ? _buildFileDetail()
              : _selectedGroup != null
                  ? _buildDbDetail()
                  : TabBarView(
                      controller: _tabCtrl,
                      children: [
                        _lrcFiles.isEmpty ? _buildEmptyFilesState() : _buildFilesList(),
                        _groups.isEmpty ? _buildEmptyState() : _buildDbList(),
                      ],
                    ),
    );
  }

  Widget _buildEmptyFilesState() {
    final c = MakawColors.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.folder_special_outlined, size: 60, color: c.textSubtle),
            const SizedBox(height: 14),
            Text('No .lrc files in MakawLyrics yet', style: TextStyle(color: c.textSecondary, fontSize: 15, fontWeight: FontWeight.w600)),
            const SizedBox(height: 6),
            Text(_lyricsFolder, textAlign: TextAlign.center, style: TextStyle(color: c.textSubtle, fontSize: 11.5)),
            const SizedBox(height: 16),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: [
                OutlinedButton.icon(
                  onPressed: _pasteNewLrc,
                  icon: const Icon(Icons.content_paste, size: 16),
                  label: const Text('Paste Lyrics'),
                ),
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFF472B6), foregroundColor: Colors.black),
                  onPressed: _launchCreatorForSong,
                  icon: const Icon(Icons.timer, size: 16),
                  label: const Text('Open Lyrics Creator'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEmptyState() {
    final c = MakawColors.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.lyrics_outlined, size: 60, color: c.textSubtle),
            const SizedBox(height: 14),
            Text(
              _query.isNotEmpty ? 'No results' : 'No saved library lyrics',
              textAlign: TextAlign.center,
              style: TextStyle(color: c.textMuted, fontSize: 15),
            ),
            const SizedBox(height: 6),
            Text(
              'Synced lyrics fetched or created in Music appear here',
              textAlign: TextAlign.center,
              style: TextStyle(color: c.textSubtle, fontSize: 12.5),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFilesList() {
    final c = MakawColors.of(context);
    return ListView.builder(
      padding: const EdgeInsets.only(bottom: 84),
      itemCount: _lrcFiles.length,
      itemBuilder: (_, i) {
        final f = _lrcFiles[i];
        final name = p.basename(f.path);
        return ListTile(
          leading: CircleAvatar(
            backgroundColor: c.surface,
            child: const Icon(Icons.subtitles_outlined, color: Color(0xFFF472B6)),
          ),
          title: Text(p.basenameWithoutExtension(f.path), style: TextStyle(color: c.textPrimary, fontSize: 14, fontWeight: FontWeight.w500)),
          subtitle: Text(name, style: TextStyle(color: c.textMuted, fontSize: 11.5)),
          trailing: Icon(Icons.chevron_right, color: c.textSubtle),
          onTap: () async {
            final content = await f.readAsString();
            if (!mounted) return;
            setState(() {
              _selectedFile = f;
              _selectedFileContent = content;
            });
          },
        );
      },
    );
  }

  Widget _buildDbList() {
    final c = MakawColors.of(context);
    return ListView.builder(
      padding: const EdgeInsets.only(bottom: 84),
      itemCount: _groups.length,
      itemBuilder: (_, i) {
        final g = _groups[i];
        return ListTile(
          leading: CircleAvatar(
            backgroundColor: c.surface,
            child: const Icon(Icons.music_note, color: Color(0xFFF472B6)),
          ),
          title: Text(g.title, style: TextStyle(color: c.textPrimary, fontSize: 14)),
          subtitle: Text(g.artist ?? '', style: TextStyle(color: c.textMuted, fontSize: 12)),
          trailing: Icon(Icons.chevron_right, color: c.textSubtle),
          onTap: () async {
            final lines = g.items.any((l) => l.startMs != null)
                ? await LyricService.linesForSong(g.songId)
                : g.items;
            if (!mounted) return;
            setState(() {
              _selectedGroup = g;
              _selectedLines = lines;
            });
          },
        );
      },
    );
  }

  Widget _buildFileDetail() {
    final c = MakawColors.of(context);
    final file = _selectedFile!;
    final parsed = LrcStorageService.parseLrc(_selectedFileContent);
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 12, 8),
          child: Row(
            children: [
              Expanded(
                child: Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    ActionChip(
                      backgroundColor: c.surface,
                      avatar: const Icon(Icons.copy_all, size: 15, color: Color(0xFFF472B6)),
                      label: Text('Copy .lrc', style: TextStyle(color: c.textPrimary, fontSize: 12)),
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: _selectedFileContent));
                        _toast('Copied .lrc content');
                      },
                    ),
                    ActionChip(
                      backgroundColor: c.surface,
                      avatar: Icon(Icons.notes, size: 15, color: c.textSecondary),
                      label: Text('Copy Text', style: TextStyle(color: c.textPrimary, fontSize: 12)),
                      onPressed: () {
                        final plain = parsed.isNotEmpty
                            ? parsed.map((l) => l.text).join('\n')
                            : _selectedFileContent;
                        Clipboard.setData(ClipboardData(text: plain));
                        _toast('Copied plain lyrics');
                      },
                    ),
                    ActionChip(
                      backgroundColor: c.surface,
                      avatar: const Icon(Icons.edit_note, size: 15, color: Color(0xFF818CF8)),
                      label: Text('Edit', style: TextStyle(color: c.textPrimary, fontSize: 12)),
                      onPressed: () => _editRawFile(file),
                    ),
                  ],
                ),
              ),
              IconButton(
                icon: const Icon(Icons.delete_outline, color: Color(0xFFF87171)),
                onPressed: () async {
                  try {
                    await file.delete();
                  } catch (_) {}
                  setState(() {
                    _selectedFile = null;
                    _selectedFileContent = '';
                  });
                  await _load();
                },
              ),
            ],
          ),
        ),
        Divider(color: c.divider, height: 1),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: parsed.isEmpty
                ? SelectableText(
                    _selectedFileContent,
                    style: TextStyle(color: c.textPrimary, fontSize: 14.5, height: 1.7),
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: parsed
                        .map((l) => Padding(
                              padding: const EdgeInsets.symmetric(vertical: 6),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    _fmtTime(l.time.inMilliseconds),
                                    style: TextStyle(color: c.textSubtle, fontSize: 12, fontFamily: 'monospace'),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Text(l.text, style: TextStyle(color: c.textPrimary, fontSize: 14.5, height: 1.5)),
                                  ),
                                ],
                              ),
                            ))
                        .toList(),
                  ),
          ),
        ),
      ],
    );
  }

  Future<void> _editRawFile(File file) async {
    final ctrl = TextEditingController(text: _selectedFileContent);
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        final c = MakawColors.of(ctx);
        final editorHeight = (MediaQuery.of(ctx).size.height * 0.42).clamp(160.0, 360.0);
        return AlertDialog(
          backgroundColor: c.surface,
          title: Text('Edit ${p.basename(file.path)}', style: TextStyle(color: c.textPrimary, fontSize: 15)),
          content: SizedBox(
            width: double.maxFinite,
            height: editorHeight,
            child: TextField(
              controller: ctrl,
              maxLines: null,
              expands: true,
              style: TextStyle(color: c.textPrimary, fontSize: 12.5, fontFamily: 'monospace'),
              decoration: const InputDecoration(border: OutlineInputBorder()),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Save')),
          ],
        );
      },
    );
    if (saved == true) {
      await file.writeAsString(ctrl.text);
      if (mounted) {
        setState(() => _selectedFileContent = ctrl.text);
        _toast('Saved ${p.basename(file.path)}');
      }
    }
  }

  Widget _buildDbDetail() {
    final c = MakawColors.of(context);
    final g = _selectedGroup!;
    final s = g.items.first;
    final hasTimed = _selectedLines.any((l) => l.startMs != null);
    final asLrc = hasTimed
        ? LrcStorageService.formatLrc(
            lines: _selectedLines
                .where((l) => l.startMs != null)
                .map((l) => LrcLine(Duration(milliseconds: l.startMs!), l.text))
                .toList(),
            title: s.songTitle,
            artist: s.artist ?? '',
          )
        : s.text;

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 12, 8),
          child: Row(
            children: [
              Expanded(
                child: Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    ActionChip(
                      backgroundColor: c.surface,
                      avatar: const Icon(Icons.copy_all, size: 15, color: Color(0xFFF472B6)),
                      label: Text(hasTimed ? 'Copy .lrc' : 'Copy Text', style: TextStyle(color: c.textPrimary, fontSize: 12)),
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: asLrc));
                        _toast('Copied lyrics');
                      },
                    ),
                    ActionChip(
                      backgroundColor: c.surface,
                      avatar: const Icon(Icons.save_alt, size: 15, color: Color(0xFF10B981)),
                      label: Text('Export .lrc', style: TextStyle(color: c.textPrimary, fontSize: 12)),
                      onPressed: () async {
                        final path = await LrcStorageService.saveLyricsForSong(
                          songPath: '',
                          title: s.songTitle,
                          artist: s.artist ?? '',
                          syncedLines: hasTimed
                              ? _selectedLines
                                  .where((l) => l.startMs != null)
                                  .map((l) => LrcLine(Duration(milliseconds: l.startMs!), l.text))
                                  .toList()
                              : [],
                          plainText: hasTimed ? '' : s.text,
                        );
                        _toast('Saved ${p.basename(path)}');
                        await _load();
                      },
                    ),
                  ],
                ),
              ),
              IconButton(
                icon: const Icon(Icons.delete_outline, color: Color(0xFFF87171)),
                onPressed: () async {
                  await LyricService.deleteSong(s.songId);
                  setState(() {
                    _selectedGroup = null;
                    _selectedLines = [];
                  });
                  await _load();
                },
              ),
            ],
          ),
        ),
        Divider(color: c.divider, height: 1),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: !hasTimed
                ? SelectableText(s.text, style: TextStyle(color: c.textPrimary, fontSize: 15, height: 1.7))
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: _selectedLines
                        .map((l) => Padding(
                              padding: const EdgeInsets.symmetric(vertical: 6),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    _fmtTime(l.startMs ?? 0),
                                    style: TextStyle(color: c.textSubtle, fontSize: 12, fontFamily: 'monospace'),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Text(l.text, style: TextStyle(color: c.textPrimary, fontSize: 14, height: 1.5)),
                                  ),
                                ],
                              ),
                            ))
                        .toList(),
                  ),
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

class _SongGroup {
  final String songId;
  final String title;
  final String? artist;
  final List<Lyric> items;
  _SongGroup(this.songId, this.title, this.artist, this.items);
}
