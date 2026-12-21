import 'package:flutter/material.dart';
import '../../../../core/ui/selection_action_bar.dart';
import '../../domain/entities/media_item.dart';

const _kAccentTeal = Color(0xFF00A7C2);

class MediaSnifferPage extends StatefulWidget {
  final List<MediaItem> items;
  final void Function(MediaItem) onDownload;
  final void Function(List<MediaItem>) onDownloadAll;
  final VoidCallback onClear;
  final void Function(MediaItem) onDelete;
  final void Function(MediaItem, String) onRename;
  final void Function(String) showToast;

  /// Splices the item's HLS/DASH segments into a single video file via ffmpeg.
  final void Function(MediaItem) onStitch;

  const MediaSnifferPage({
    super.key,
    required this.items,
    required this.onDownload,
    required this.onDownloadAll,
    required this.onClear,
    required this.onDelete,
    required this.onRename,
    required this.showToast,
    required this.onStitch,
  });

  static bool isAudioFormat(MediaFormat f) {
    final mime = f.mimeType.toLowerCase();
    final ct = (f.contentType ?? '').toLowerCase();
    final label = f.label.toLowerCase();
    if (mime.startsWith('audio/') || ct.startsWith('audio/')) return true;
    return label.contains('audio') ||
        label.contains('mp3') ||
        label.contains('m4a') ||
        label.contains('aac') ||
        label.contains('opus') ||
        label.contains('ogg') ||
        label.contains('flac');
  }

  static String formatSizeLabel(int? bytes) {
    if (bytes == null || bytes <= 0) return '';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }

  static String formatChipLabel(MediaFormat f) {
    final parts = <String>[f.label];
    if (isAudioFormat(f) && (f.bitrate ?? 0) > 0 && !f.label.toLowerCase().contains('kbps')) {
      parts.add('${(f.bitrate! / 1000).round()} kbps');
    }
    final size = formatSizeLabel(f.sizeBytes);
    if (size.isNotEmpty) parts.add(size);
    return parts.join(' · ');
  }

  @override
  State<MediaSnifferPage> createState() => _MediaSnifferPageState();
}

class _MediaSnifferPageState extends State<MediaSnifferPage> {
  bool _selectMode = false;
  late List<bool> _selected;
  late List<MediaItem> _items;

  @override
  void initState() {
    super.initState();
    _items = List.from(widget.items);
    _selected = List.filled(_items.length, false);
  }

  int get _selectedCount => _selected.where((s) => s).length;

  void _exitSelectMode() => setState(() {
    _selectMode = false;
    _selected = List<bool>.filled(_items.length, false);
  });

  List<MediaItem> get _selectedItems {
    final result = <MediaItem>[];
    for (var i = 0; i < _items.length && i < _selected.length; i++) {
      if (_selected[i]) result.add(_items[i]);
    }
    return result;
  }

  void _downloadSelected() {
    final items = _selectedItems;
    if (items.isEmpty) return;
    for (final item in items) {
      widget.onDownload(item);
    }
    widget.showToast(
      'Added ${items.length} item${items.length == 1 ? '' : 's'} to downloads',
    );
    _exitSelectMode();
  }

  void _deleteSelected() {
    final items = _selectedItems;
    if (items.isEmpty) return;
    for (final item in items) {
      widget.onDelete(item);
    }
    setState(() {
      _items.removeWhere(items.contains);
      _selected = List<bool>.filled(_items.length, false);
      _selectMode = false;
    });
    widget.showToast(
      'Removed ${items.length} item${items.length == 1 ? '' : 's'} from sniffer',
    );
  }

  List<MediaItem> _sections(String type) =>
      _items.where((m) => m.type == type).toList();

  IconData _typeIcon(String type) {
    switch (type) {
      case 'video': return Icons.videocam;
      case 'image': return Icons.image;
      case 'audio': return Icons.music_note;
      case 'document': return Icons.description;
      default: return Icons.insert_drive_file;
    }
  }

  Color _typeColor(String type) {
    switch (type) {
      case 'video': return const Color(0xFF818CF8);
      case 'image': return const Color(0xFF34D399);
      case 'audio': return const Color(0xFFFBBF24);
      case 'document': return const Color(0xFFF87171);
      default: return const Color(0xFF94A3B8);
    }
  }

  String _sectionLabel(String type) {
    switch (type) {
      case 'video': return 'Videos';
      case 'image': return 'Images';
      case 'document': return 'Documents';
      case 'audio': return 'Audio';
      default: return 'Other';
    }
  }

  IconData _sectionIcon(String type) {
    switch (type) {
      case 'video': return Icons.videocam;
      case 'image': return Icons.image;
      case 'document': return Icons.description;
      case 'audio': return Icons.music_note;
      default: return Icons.insert_drive_file;
    }
  }

  @override
  Widget build(BuildContext context) {
    final sectionTypes = ['video', 'image', 'document', 'audio'];
    final availableTypes = sectionTypes.where((t) => _sections(t).isNotEmpty).toList();

    return Container(
      height: MediaQuery.of(context).size.height,
      color: Theme.of(context).scaffoldBackgroundColor,
      child: Column(
        children: [
          if (_selectMode)
            Padding(
              padding: EdgeInsets.only(top: MediaQuery.of(context).padding.top),
              child: SelectionActionBar(
                title: '$_selectedCount selected',
                subtitle: _selectedCount < _items.length ? 'of ${_items.length} found' : null,
                onClose: _exitSelectMode,
                selectAllLabel: _selectedCount == _items.length && _items.isNotEmpty
                    ? 'Deselect all'
                    : 'Select all',
                onSelectAll: _items.isEmpty
                    ? null
                    : () => setState(() {
                          final all = _selectedCount == _items.length;
                          _selected = List<bool>.filled(_items.length, !all);
                        }),
                actions: [
                  SelectionAction(
                    label: 'Download',
                    icon: Icons.download_rounded,
                    tooltip: 'Download selected',
                    onTap: _selectedCount == 0 ? null : _downloadSelected,
                  ),
                  SelectionAction(
                    label: 'Delete',
                    icon: Icons.delete_outline_rounded,
                    tooltip: 'Delete selected',
                    danger: true,
                    filled: true,
                    onTap: _selectedCount == 0 ? null : _deleteSelected,
                  ),
                ],
              ),
            )
          else
            Container(
              padding: EdgeInsets.fromLTRB(4, MediaQuery.of(context).padding.top + 4, 4, 4),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surface,
                border: Border(bottom: BorderSide(color: Theme.of(context).cardColor, width: 0.5)),
              ),
              child: Row(
                children: [
                  IconButton(
                    icon: Icon(Icons.close, color: Theme.of(context).colorScheme.onSurface),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                  Text('Media Sniffer', style: TextStyle(color: Theme.of(context).colorScheme.onSurface, fontSize: 16, fontWeight: FontWeight.w600)),
                  Spacer(),
                  TextButton(
                    onPressed: () {
                      widget.onClear();
                      Navigator.of(context).pop();
                    },
                    child: Text('Clear', style: TextStyle(color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.6), fontSize: 14)),
                  ),
                  SizedBox(width: 4),
                  PopupMenuButton<String>(
                    icon: Icon(Icons.more_vert, color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.6)),
                    onSelected: (v) {
                      if (v == 'select') setState(() => _selectMode = true);
                      if (v == 'select_all') {
                        setState(() {
                          _selectMode = true;
                          _selected = List<bool>.filled(_items.length, _items.isNotEmpty);
                        });
                      }
                    },
                    itemBuilder: (_) => [
                      PopupMenuItem(value: 'select', child: Text('Select', style: TextStyle(color: Theme.of(context).colorScheme.onSurface))),
                      PopupMenuItem(value: 'select_all', child: Text('Select All', style: TextStyle(color: Theme.of(context).colorScheme.onSurface))),
                    ],
                  ),
                ],
              ),
            ),
          Expanded(
            child: _items.isEmpty
                ? Center(child: Text('No media found', style: TextStyle(color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.6))))
                : ListView(
                    padding: EdgeInsets.symmetric(vertical: 8),
                    children: [
                      for (final type in availableTypes) ...[
                        Padding(
                          padding: EdgeInsets.fromLTRB(16, 8, 16, 4),
                          child: Row(
                            children: [
                              Icon(_sectionIcon(type), size: 16, color: _typeColor(type)),
                              SizedBox(width: 6),
                              Text(_sectionLabel(type), style: TextStyle(color: Theme.of(context).colorScheme.onSurface, fontSize: 14, fontWeight: FontWeight.w600)),
                              Spacer(),
                              Text('${_sections(type).length}', style: TextStyle(color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.6), fontSize: 12)),
                            ],
                          ),
                        ),
                        for (final item in _sections(type))
                          _buildMediaItem(context, item),
                      ],
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildMediaItem(BuildContext context, MediaItem item) {
    final idx = _items.indexOf(item);
    final name = item.title.isNotEmpty ? item.title : item.url.split('/').last.split('?').first;
    final displayName = name.length > 45 ? '${name.substring(0, 45)}...' : name;

    return Container(
      margin: EdgeInsets.symmetric(horizontal: 12, vertical: 3),
      decoration: _selectMode
          ? null
          : BoxDecoration(
              color: Theme.of(context).cardColor,
              borderRadius: BorderRadius.circular(10),
            ),
      child: _selectMode
          ? Material(
              color: Theme.of(context).cardColor,
              borderRadius: BorderRadius.circular(10),
              clipBehavior: Clip.antiAlias,
              child: CheckboxListTile(
                dense: true,
                value: idx >= 0 && idx < _selected.length ? _selected[idx] : false,
                activeColor: _kAccentTeal,
                checkColor: Colors.white,
                onChanged: (v) {
                  if (idx < 0) return;
                  setState(() => _selected[idx] = v ?? false);
                },
                secondary: Icon(_typeIcon(item.type), color: _typeColor(item.type), size: 22),
                title: Text(displayName, style: TextStyle(color: Theme.of(context).colorScheme.onSurface, fontSize: 13)),
                subtitle: Text(item.url, style: TextStyle(color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.6), fontSize: 9), maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
            )
          : Padding(
              padding: EdgeInsets.all(10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(_typeIcon(item.type), color: _typeColor(item.type), size: 20),
                      SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(displayName, style: TextStyle(color: Theme.of(context).colorScheme.onSurface, fontSize: 13, fontWeight: FontWeight.w500)),
                            Row(
                              children: [
                                Expanded(
                                  child: Text(item.url, style: TextStyle(color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.6), fontSize: 9), maxLines: 1, overflow: TextOverflow.ellipsis),
                                ),
                                if ((item.segments?.isNotEmpty ?? false)) ...[
                                  Icon(Icons.hls_rounded, size: 13, color: _typeColor(item.type)),
                                  SizedBox(width: 3),
                                  Text('${item.segments!.length} segs', style: TextStyle(fontSize: 9, color: _typeColor(item.type))),
                                ],
                              ],
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        icon: Icon(Icons.edit, size: 16, color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.6)),
                        onPressed: () => _showRenameDialog(context, item),
                        constraints: BoxConstraints(minWidth: 32, minHeight: 32),
                        padding: EdgeInsets.all(4),
                        tooltip: 'Rename',
                      ),
                      IconButton(
                        icon: Icon(Icons.download, size: 18, color: _kAccentTeal),
                        onPressed: () {
                          widget.onDownload(item);
                          widget.showToast('Added to downloads');
                        },
                        constraints: BoxConstraints(minWidth: 32, minHeight: 32),
                        padding: EdgeInsets.all(4),
                        tooltip: 'Download',
                      ),
                      IconButton(
                        icon: Icon(Icons.delete_outline, size: 18, color: Colors.red.shade400),
                        onPressed: () {
                          widget.onDelete(item);
                          setState(() => _items.remove(item));
                        },
                        constraints: BoxConstraints(minWidth: 32, minHeight: 32),
                        padding: EdgeInsets.all(4),
                        tooltip: 'Delete',
                      ),
                      if ((item.segments?.isNotEmpty ?? false))
                        IconButton(
                          icon: Icon(Icons.smart_toy_outlined, size: 18, color: _typeColor(item.type)),
                          onPressed: () {
                            widget.onStitch(item);
                            widget.showToast('Stitching ${item.segments!.length} segments…');
                          },
                          constraints: BoxConstraints(minWidth: 32, minHeight: 32),
                          padding: EdgeInsets.all(4),
                          tooltip: 'Stitch with ffmpeg',
                        ),
                    ],
                  ),
                  if (item.formats.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    ..._buildGroupedFormatPickers(item),
                  ],
                ],
              ),
            ),
    );
  }

  List<Widget> _buildGroupedFormatPickers(MediaItem item) {
    final videoFormats = <MediaFormat>[
      for (final f in item.formats)
        if (!MediaSnifferPage.isAudioFormat(f)) f,
    ]..sort((a, b) => (b.height ?? 0).compareTo(a.height ?? 0));

    final audioFormats = <MediaFormat>[
      for (final f in item.formats)
        if (MediaSnifferPage.isAudioFormat(f)) f,
    ]..sort((a, b) => (b.bitrate ?? 0).compareTo(a.bitrate ?? 0));

    Widget buildGroup(
      String heading,
      IconData icon,
      Color accent,
      List<MediaFormat> list, {
      required bool audioGroup,
    }) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(icon, size: 12, color: accent),
              const SizedBox(width: 4),
              Text(
                heading,
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w700,
                  color: accent,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              for (final f in list)
                GestureDetector(
                  onTap: () {
                    widget.onDownload(MediaItem(
                      url: f.url,
                      type: audioGroup ? 'audio' : item.type,
                      title: item.title,
                      segments: f.segments,
                      variantLabel: f.label,
                      userRenamed: item.userRenamed,
                    ));
                    widget.showToast('Downloading ${f.label}');
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: const Color(0xFF1F2937),
                      borderRadius: BorderRadius.circular(7),
                      border: Border.all(
                        color: accent.withValues(alpha: 0.45),
                        width: 0.7,
                      ),
                    ),
                    child: Text(
                      MediaSnifferPage.formatChipLabel(f),
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: accent,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      );
    }

    final rows = <Widget>[];
    if (videoFormats.isNotEmpty) {
      rows.add(buildGroup(
        'Video',
        Icons.videocam_outlined,
        const Color(0xFF93C5FD),
        videoFormats,
        audioGroup: false,
      ));
    }
    if (audioFormats.isNotEmpty) {
      if (rows.isNotEmpty) rows.add(const SizedBox(height: 6));
      rows.add(buildGroup(
        'Audio',
        Icons.audiotrack_outlined,
        const Color(0xFFFBBF24),
        audioFormats,
        audioGroup: true,
      ));
    }
    return rows;
  }

  void _showRenameDialog(BuildContext context, MediaItem item) {
    final ctl = TextEditingController(text: item.title.isNotEmpty ? item.title : item.url.split('/').last.split('?').first);
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Theme.of(context).colorScheme.surface,
        title: Text('Rename', style: TextStyle(color: Theme.of(context).colorScheme.onSurface, fontSize: 16)),
        content: TextField(
          controller: ctl,
          autofocus: true,
          style: TextStyle(color: Theme.of(context).colorScheme.onSurface),
          decoration: InputDecoration(
            hintText: 'Enter new name',
            hintStyle: TextStyle(color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.6)),
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(), child: Text('Cancel', style: TextStyle(color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.6)))),
          TextButton(
            onPressed: () {
              final newName = ctl.text.trim();
              if (newName.isNotEmpty) {
                widget.onRename(item, newName);
                setState(() {
                  final idx = _items.indexOf(item);
                  if (idx >= 0) {
                    _items[idx] = MediaItem(
                      url: item.url,
                      type: item.type,
                      title: newName,
                      formats: item.formats,
                      segments: item.segments,
                      variantLabel: item.variantLabel,
                      userRenamed: true,
                    );
                  }
                });
              }
              Navigator.of(ctx).pop();
            },
            child: Text('Rename', style: TextStyle(color: _kAccentTeal)),
          ),
        ],
      ),
    );
  }
}
