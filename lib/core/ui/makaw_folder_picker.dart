import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:permission_handler/permission_handler.dart';

import '../platform/file_exclusion_filter.dart';
import '../platform/platform_paths.dart';

/// Universal folder picker for Makaw tools.
///
/// On Android 11+, Android's Storage Access Framework (`ACTION_OPEN_DOCUMENT_TREE`,
/// invoked by `FilePicker.platform.getDirectoryPath()`) refuses root storage
/// (`/storage/emulated/0`), `Download`, and other common folders with
/// "Can't use this folder" even when the app already holds
/// `MANAGE_EXTERNAL_STORAGE` (All Files Access).
///
/// [MakawFolderPicker] bypasses SAF on Android by opening a direct `dart:io`
/// filesystem browser over `/storage/emulated/0` and any mounted external
/// volumes, with full folder creation (CRUD) and All Files Access guidance when
/// needed. On desktop (Windows/macOS/Linux), it uses the native OS directory
/// dialog unless [forceInAppPicker] is true.
class MakawFolderPicker {
  static Future<String?> pickDirectory(
    BuildContext context, {
    String title = 'Choose Folder',
    String? initialPath,
    bool forceInAppPicker = false,
  }) async {
    if (!forceInAppPicker && !kIsWeb && !Platform.isAndroid && !Platform.isIOS) {
      return FilePicker.platform.getDirectoryPath(
        dialogTitle: title,
        initialDirectory: initialPath,
      );
    }

    if (!context.mounted) return null;

    var hasAllFilesAccess = true;
    if (!kIsWeb && Platform.isAndroid && !forceInAppPicker) {
      hasAllFilesAccess = await _ensureAndroidAllFilesAccess();
    }
    if (!context.mounted) return null;

    final startPath = _resolveInitialPath(initialPath);
    return Navigator.of(context).push<String>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => _MakawFolderPickerPage(
          title: title,
          initialPath: startPath,
          initialHasAllFilesAccess: hasAllFilesAccess,
          isAndroidDevice: !kIsWeb && Platform.isAndroid,
        ),
      ),
    );
  }

  static Future<bool> _ensureAndroidAllFilesAccess() async {
    try {
      var status = await Permission.manageExternalStorage.status;
      if (status.isGranted) return true;
      status = await Permission.manageExternalStorage.request();
      return status.isGranted;
    } catch (_) {
      return true;
    }
  }

  static String _resolveInitialPath(String? candidate) {
    if (candidate != null && candidate.trim().isNotEmpty) {
      final dir = Directory(candidate.trim());
      if (dir.existsSync()) return dir.path;
      final parent = dir.parent;
      if (parent.existsSync()) return parent.path;
    }
    final root = PlatformPaths.storageRoot();
    if (root.isNotEmpty && Directory(root).existsSync()) return root;
    return Directory.current.path;
  }

  /// Discovers quick-access storage roots (Internal Storage, Download,
  /// Documents, plus any mounted external SD/USB volumes on Android).
  static List<({String label, String path, IconData icon})> discoverQuickRoots({
    bool? androidOverride,
  }) {
    final isAndroid = androidOverride ?? (!kIsWeb && Platform.isAndroid);
    final seen = <String>{};
    final out = <({String label, String path, IconData icon})>[];

    void addIfExists(String label, String path, IconData icon) {
      if (path.isEmpty || !seen.add(path)) return;
      try {
        if (Directory(path).existsSync()) {
          out.add((label: label, path: path, icon: icon));
        }
      } catch (_) {}
    }

    if (isAndroid) {
      addIfExists('Internal Storage', '/storage/emulated/0', Icons.smartphone_rounded);
      addIfExists('Download', '/storage/emulated/0/Download', Icons.download_rounded);
      addIfExists('Documents', '/storage/emulated/0/Documents', Icons.description_outlined);
      addIfExists('Projects', '/storage/emulated/0/Projects', Icons.code_rounded);
      try {
        final storageDir = Directory('/storage');
        if (storageDir.existsSync()) {
          for (final entity in storageDir.listSync(followLinks: false)) {
            if (entity is! Directory) continue;
            final name = p.basename(entity.path);
            if (name == 'emulated' || name == 'self' || name == 'enc_emulated') {
              continue;
            }
            addIfExists('Storage ($name)', entity.path, Icons.sd_storage_rounded);
          }
        }
      } catch (_) {}
      return out;
    }

    for (final root in PlatformPaths.quickAccessRoots()) {
      final icon = switch (root.kind) {
        'downloads' => Icons.download_rounded,
        'documents' => Icons.description_outlined,
        'home' => Icons.home_rounded,
        _ => Icons.storage_rounded,
      };
      addIfExists(root.label, root.path, icon);
    }
    return out;
  }
}

class _MakawFolderPickerPage extends StatefulWidget {
  final String title;
  final String initialPath;
  final bool initialHasAllFilesAccess;
  final bool isAndroidDevice;

  const _MakawFolderPickerPage({
    required this.title,
    required this.initialPath,
    required this.initialHasAllFilesAccess,
    required this.isAndroidDevice,
  });

  @override
  State<_MakawFolderPickerPage> createState() => _MakawFolderPickerPageState();
}

class _MakawFolderPickerPageState extends State<_MakawFolderPickerPage> {
  static const _bg = Color(0xFF0F172A);
  static const _surface = Color(0xFF1E293B);
  static const _border = Color(0xFF334155);
  static const _accent = Color(0xFF38BDF8);
  static const _teal = Color(0xFF14B8A6);
  static const _muted = Color(0xFF94A3B8);

  late String _currentPath;
  late bool _hasAllFilesAccess;
  late List<({String label, String path, IconData icon})> _quickRoots;

  List<Directory> _dirs = const [];
  List<File> _files = const [];
  bool _loading = true;
  String? _error;
  bool _showHidden = false;

  @override
  void initState() {
    super.initState();
    _currentPath = widget.initialPath;
    _hasAllFilesAccess = widget.initialHasAllFilesAccess;
    _quickRoots = MakawFolderPicker.discoverQuickRoots();
    _loadCurrentDir();
  }

  Future<void> _loadCurrentDir() async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _error = null;
    });

    final dirs = <Directory>[];
    final files = <File>[];
    String? err;

    try {
      final dir = Directory(_currentPath);
      if (!await dir.exists()) {
        err = 'Folder does not exist: $_currentPath';
      } else {
        await for (final entity in dir.list(followLinks: false)) {
          final path = entity.path;
          if (FileExclusionFilter.isPrivateManagedPath(path)) continue;
          final name = p.basename(path);
          if (!_showHidden && name.startsWith('.')) continue;
          if (entity is Directory) {
            dirs.add(entity);
          } else if (entity is File) {
            if (FileExclusionFilter.shouldExclude(path)) continue;
            files.add(entity);
          }
        }
        dirs.sort((a, b) => p.basename(a.path).toLowerCase().compareTo(p.basename(b.path).toLowerCase()));
        files.sort((a, b) => p.basename(a.path).toLowerCase().compareTo(p.basename(b.path).toLowerCase()));
      }
    } on FileSystemException catch (e) {
      err = e.osError?.message.isNotEmpty == true
          ? 'Cannot open folder: ${e.osError!.message}'
          : 'Cannot open folder: ${e.message}';
    } catch (e) {
      err = 'Cannot open folder: $e';
    }

    if (!mounted) return;
    setState(() {
      _dirs = dirs;
      _files = files;
      _error = err;
      _loading = false;
    });
  }

  void _navigateTo(String path) {
    if (path.isEmpty) return;
    setState(() => _currentPath = path);
    _loadCurrentDir();
  }

  bool get _canGoUp {
    final parent = Directory(_currentPath).parent.path;
    return parent != _currentPath;
  }

  void _goUp() {
    if (!_canGoUp) return;
    _navigateTo(Directory(_currentPath).parent.path);
  }

  Future<void> _requestAllFilesAccess() async {
    try {
      final res = await Permission.manageExternalStorage.request();
      final granted = res.isGranted;
      if (!granted) {
        await openAppSettings();
      }
      if (!mounted) return;
      final refreshed = await Permission.manageExternalStorage.status;
      setState(() => _hasAllFilesAccess = refreshed.isGranted);
      await _loadCurrentDir();
    } catch (_) {}
  }

  Future<void> _createNewFolder() async {
    final createdPath = await showDialog<String>(
      context: context,
      builder: (_) => _FolderNameDialog(parentPath: _currentPath),
    );
    if (createdPath != null && mounted) {
      _navigateTo(createdPath);
    }
  }

  Future<void> _promptGoToPath() async {
    final picked = await showDialog<String>(
      context: context,
      builder: (_) => _GoToPathDialog(initialPath: _currentPath),
    );
    if (picked != null && mounted) {
      _navigateTo(picked);
    }
  }

  void _selectCurrentFolder() {
    Navigator.of(context).pop(_currentPath);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _bg,
      appBar: AppBar(
        backgroundColor: _surface,
        leading: IconButton(
          icon: const Icon(Icons.close_rounded, color: Colors.white),
          tooltip: 'Cancel',
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Text(widget.title, style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w600)),
        actions: [
          IconButton(
            icon: const Icon(Icons.create_new_folder_outlined, color: _teal),
            tooltip: 'New Folder',
            onPressed: _createNewFolder,
          ),
          IconButton(
            icon: Icon(_showHidden ? Icons.visibility_rounded : Icons.visibility_off_outlined, color: _muted),
            tooltip: _showHidden ? 'Hide hidden folders' : 'Show hidden folders',
            onPressed: () {
              setState(() => _showHidden = !_showHidden);
              _loadCurrentDir();
            },
          ),
          IconButton(
            icon: const Icon(Icons.edit_location_alt_outlined, color: _muted),
            tooltip: 'Go to Path',
            onPressed: _promptGoToPath,
          ),
        ],
      ),
      body: Column(
        children: [
          if (widget.isAndroidDevice && !_hasAllFilesAccess)
            Material(
              color: const Color(0xFF422006),
              child: InkWell(
                onTap: _requestAllFilesAccess,
                child: const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  child: Row(
                    children: [
                      Icon(Icons.admin_panel_settings_outlined, color: Color(0xFFFBBF24), size: 18),
                      SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Grant "All Files Access" for full read/write across device storage.',
                          style: TextStyle(color: Color(0xFFFEF3C7), fontSize: 12),
                        ),
                      ),
                      Text('Enable', style: TextStyle(color: Color(0xFFFBBF24), fontSize: 12, fontWeight: FontWeight.w700)),
                    ],
                  ),
                ),
              ),
            ),
          if (_quickRoots.isNotEmpty)
            Container(
              height: 46,
              color: _surface,
              child: ListView.separated(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                scrollDirection: Axis.horizontal,
                itemCount: _quickRoots.length,
                separatorBuilder: (_, __) => const SizedBox(width: 8),
                itemBuilder: (context, idx) {
                  final root = _quickRoots[idx];
                  final active = _currentPath == root.path;
                  return ActionChip(
                    avatar: Icon(root.icon, size: 15, color: active ? Colors.black : _accent),
                    label: Text(
                      root.label,
                      style: TextStyle(
                        color: active ? Colors.black : Colors.white,
                        fontSize: 12,
                        fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                      ),
                    ),
                    backgroundColor: active ? _accent : _bg,
                    side: BorderSide(color: active ? _accent : _border),
                    onPressed: () => _navigateTo(root.path),
                  );
                },
              ),
            ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: const BoxDecoration(
              color: Color(0xFF141D2F),
              border: Border(
                top: BorderSide(color: _border, width: 0.6),
                bottom: BorderSide(color: _border, width: 0.6),
              ),
            ),
            child: Row(
              children: [
                IconButton(
                  visualDensity: VisualDensity.compact,
                  icon: Icon(Icons.arrow_upward_rounded, color: _canGoUp ? Colors.white : const Color(0xFF475569), size: 19),
                  tooltip: 'Parent folder',
                  onPressed: _canGoUp ? _goUp : null,
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    reverse: true,
                    child: Text(
                      _currentPath,
                      style: const TextStyle(color: Color(0xFFE2E8F0), fontSize: 12.5, fontFamily: 'monospace'),
                    ),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator(color: _accent))
                : _error != null
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.folder_off_outlined, color: Color(0xFFF87171), size: 42),
                              const SizedBox(height: 12),
                              Text(_error!, textAlign: TextAlign.center, style: const TextStyle(color: _muted, fontSize: 13)),
                              const SizedBox(height: 12),
                              if (_canGoUp)
                                OutlinedButton.icon(
                                  onPressed: _goUp,
                                  icon: const Icon(Icons.arrow_upward_rounded, size: 16),
                                  label: const Text('Go Up'),
                                ),
                            ],
                          ),
                        ),
                      )
                    : (_dirs.isEmpty && _files.isEmpty)
                        ? const Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.folder_open_rounded, color: Color(0xFF475569), size: 46),
                                SizedBox(height: 10),
                                Text('Empty folder', style: TextStyle(color: _muted, fontSize: 14)),
                                SizedBox(height: 4),
                                Text('Tap "Use This Folder" below to select it', style: TextStyle(color: Color(0xFF64748B), fontSize: 12)),
                              ],
                            ),
                          )
                        : ListView(
                            padding: const EdgeInsets.symmetric(vertical: 6),
                            children: [
                              for (final d in _dirs)
                                ListTile(
                                  dense: true,
                                  leading: const Icon(Icons.folder_rounded, color: Color(0xFFFBBF24), size: 22),
                                  title: Text(
                                    p.basename(d.path),
                                    style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w500),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  trailing: const Icon(Icons.chevron_right_rounded, color: _muted, size: 20),
                                  onTap: () => _navigateTo(d.path),
                                ),
                              if (_files.isNotEmpty) ...[
                                Padding(
                                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                                  child: Text(
                                    'FILES IN THIS FOLDER (${_files.length})',
                                    style: const TextStyle(color: Color(0xFF64748B), fontSize: 10.5, fontWeight: FontWeight.w700, letterSpacing: 0.6),
                                  ),
                                ),
                                for (final f in _files.take(40))
                                  ListTile(
                                    dense: true,
                                    enabled: false,
                                    leading: const Icon(Icons.insert_drive_file_outlined, color: Color(0xFF475569), size: 19),
                                    title: Text(
                                      p.basename(f.path),
                                      style: const TextStyle(color: Color(0xFF64748B), fontSize: 13),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                              ],
                            ],
                          ),
          ),
          SafeArea(
            top: false,
            child: Container(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
              decoration: const BoxDecoration(
                color: _surface,
                border: Border(top: BorderSide(color: _border, width: 0.7)),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text('Selected folder', style: TextStyle(color: _muted, fontSize: 11)),
                        const SizedBox(height: 2),
                        Text(
                          p.basename(_currentPath).isEmpty ? _currentPath : p.basename(_currentPath),
                          style: const TextStyle(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w700),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: _teal,
                      foregroundColor: Colors.black,
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    onPressed: _error == null ? _selectCurrentFolder : null,
                    icon: const Icon(Icons.check_rounded, size: 18),
                    label: const Text('Use This Folder', style: TextStyle(fontWeight: FontWeight.w700)),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _FolderNameDialog extends StatefulWidget {
  final String parentPath;
  const _FolderNameDialog({required this.parentPath});

  @override
  State<_FolderNameDialog> createState() => _FolderNameDialogState();
}

class _FolderNameDialogState extends State<_FolderNameDialog> {
  final _ctrl = TextEditingController();
  String? _validationError;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final name = _ctrl.text.trim();
    if (name.isEmpty || name == '.' || name == '..' || name.contains('/') || name.contains('\\')) {
      setState(() => _validationError = 'Enter a valid folder name');
      return;
    }
    final target = p.join(widget.parentPath, name);
    try {
      final dir = Directory(target);
      if (!await dir.exists()) {
        await dir.create(recursive: false);
      }
      if (mounted) Navigator.of(context).pop(dir.path);
    } catch (e) {
      if (mounted) setState(() => _validationError = 'Could not create folder: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: const Color(0xFF1E293B),
      title: const Text('New Folder', style: TextStyle(color: Colors.white, fontSize: 16)),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Inside ${widget.parentPath}',
            style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11.5),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _ctrl,
            autofocus: true,
            style: const TextStyle(color: Colors.white, fontSize: 14),
            decoration: InputDecoration(
              hintText: 'Folder name',
              hintStyle: const TextStyle(color: Color(0xFF64748B)),
              errorText: _validationError,
              filled: true,
              fillColor: const Color(0xFF0F172A),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: const BorderSide(color: Color(0xFF334155)),
              ),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel', style: TextStyle(color: Color(0xFF94A3B8))),
        ),
        ElevatedButton(
          style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF14B8A6), foregroundColor: Colors.black),
          onPressed: _submit,
          child: const Text('Create'),
        ),
      ],
    );
  }
}

class _GoToPathDialog extends StatefulWidget {
  final String initialPath;
  const _GoToPathDialog({required this.initialPath});

  @override
  State<_GoToPathDialog> createState() => _GoToPathDialogState();
}

class _GoToPathDialogState extends State<_GoToPathDialog> {
  late final TextEditingController _ctrl;
  String? _err;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: widget.initialPath);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: const Color(0xFF1E293B),
      title: const Text('Go to Folder Path', style: TextStyle(color: Colors.white, fontSize: 16)),
      content: TextField(
        controller: _ctrl,
        autofocus: true,
        style: const TextStyle(color: Colors.white, fontSize: 13),
        decoration: InputDecoration(
          hintText: '/storage/emulated/0/Projects',
          hintStyle: const TextStyle(color: Color(0xFF64748B)),
          errorText: _err,
          filled: true,
          fillColor: const Color(0xFF0F172A),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: const BorderSide(color: Color(0xFF334155)),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel', style: TextStyle(color: Color(0xFF94A3B8))),
        ),
        ElevatedButton(
          style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF38BDF8), foregroundColor: Colors.black),
          onPressed: () {
            final target = _ctrl.text.trim();
            if (target.isEmpty || !Directory(target).existsSync()) {
              setState(() => _err = 'Folder does not exist');
              return;
            }
            Navigator.of(context).pop(target);
          },
          child: const Text('Open'),
        ),
      ],
    );
  }
}
