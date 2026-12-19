import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../../../../core/theme/makaw_theme.dart';
import '../../data/services/makaw_trash_service.dart';
import '../../domain/file_action_contract.dart';

/// Recoverable Trash manager (`FA2`) for File Explorer, Media Library & Video Tool.
class TrashPage extends StatefulWidget {
  final MakawTrashService? trashService;
  final VoidCallback? onChanged;

  const TrashPage({
    super.key,
    this.trashService,
    this.onChanged,
  });

  @override
  State<TrashPage> createState() => _TrashPageState();
}

class _TrashPageState extends State<TrashPage> {
  MakawTrashService get _service => widget.trashService ?? MakawTrashService.instance;
  List<TrashedFileRecord> _items = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final items = await _service.listTrash();
    if (!mounted) return;
    setState(() {
      _items = items;
      _loading = false;
    });
  }

  Future<void> _restore(List<String> ids) async {
    final res = await _service.restoreFromTrash(ids);
    if (!mounted) return;
    widget.onChanged?.call();
    _toast(res.summaryMessage);
    await _load();
  }

  Future<void> _deleteForever(List<String> ids, String label) async {
    final c = MakawColors.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: c.popupBg,
        title: Text('Delete $label permanently?', style: TextStyle(color: c.textPrimary, fontSize: 16)),
        content: Text(
          'Permanently deleted items cannot be recovered from Trash.',
          style: TextStyle(color: c.textMuted, fontSize: 13),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text('Cancel', style: TextStyle(color: c.textMuted))),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete Forever', style: TextStyle(color: Colors.redAccent)),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final res = ids.isEmpty
        ? await _service.emptyTrash()
        : await _service.deletePermanently(ids);
    if (!mounted) return;
    widget.onChanged?.call();
    _toast(res.summaryMessage);
    await _load();
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), duration: const Duration(seconds: 2), behavior: SnackBarBehavior.floating),
    );
  }

  String _fmtBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1048576) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / 1048576).toStringAsFixed(1)} MB';
  }

  @override
  Widget build(BuildContext context) {
    final c = MakawColors.of(context);
    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(
        backgroundColor: c.surface,
        elevation: 0,
        leading: IconButton(
          icon: Icon(Icons.arrow_back_rounded, color: c.textPrimary),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Text(
          'Trash',
          style: TextStyle(color: c.textPrimary, fontSize: 18, fontWeight: FontWeight.w700),
        ),
        actions: [
          if (_items.isNotEmpty) ...[
            IconButton(
              icon: Icon(Icons.restore_from_trash_rounded, color: c.accentTeal),
              tooltip: 'Restore All',
              onPressed: () => _restore(_items.map((e) => e.id).toList()),
            ),
            IconButton(
              icon: const Icon(Icons.delete_forever_rounded, color: Colors.redAccent),
              tooltip: 'Empty Trash',
              onPressed: () => _deleteForever(const [], 'all Trash items'),
            ),
          ],
        ],
      ),
      body: _loading
          ? Center(child: CircularProgressIndicator(color: c.accent))
          : _items.isEmpty
              ? LayoutBuilder(
                  builder: (_, constraints) => SingleChildScrollView(
                    child: ConstrainedBox(
                      constraints: BoxConstraints(minHeight: constraints.maxHeight),
                      child: Center(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 16),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.delete_outline_rounded, size: 52, color: c.textSubtle),
                              const SizedBox(height: 12),
                              Text(
                                'Trash is empty',
                                style: TextStyle(color: c.textPrimary, fontSize: 16, fontWeight: FontWeight.w700),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                'Items moved to Trash from File Explorer, Lounge (Media Library), or Cinema (Video) can be restored here.',
                                textAlign: TextAlign.center,
                                style: TextStyle(color: c.textMuted, fontSize: 13),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.all(14),
                  itemCount: _items.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (_, i) {
                    final rec = _items[i];
                    return Container(
                      decoration: BoxDecoration(
                        color: c.surface,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: c.border),
                      ),
                      child: ListTile(
                        leading: Container(
                          width: 40,
                          height: 40,
                          decoration: BoxDecoration(
                            color: c.surfaceHigh,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Icon(
                            rec.isDirectory ? Icons.folder_rounded : Icons.insert_drive_file_outlined,
                            color: rec.isDirectory ? const Color(0xFFFBBF24) : c.accent,
                          ),
                        ),
                        title: Text(
                          rec.displayName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: c.textPrimary, fontSize: 14, fontWeight: FontWeight.w600),
                        ),
                        subtitle: Text(
                          'From ${p.dirname(rec.originalPath)} · ${_fmtBytes(rec.sizeBytes)}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: c.textMuted, fontSize: 11.5),
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              tooltip: 'Restore',
                              icon: Icon(Icons.restore_from_trash_rounded, color: c.accentTeal),
                              onPressed: () => _restore([rec.id]),
                            ),
                            IconButton(
                              tooltip: 'Delete forever',
                              icon: const Icon(Icons.delete_forever_rounded, color: Colors.redAccent),
                              onPressed: () => _deleteForever([rec.id], '"${rec.displayName}"'),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
    );
  }
}
