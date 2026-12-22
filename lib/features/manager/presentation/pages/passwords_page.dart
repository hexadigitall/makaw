import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../../../core/services/privacy_gate_service.dart';
import '../../../../core/theme/makaw_theme.dart';
import '../../../../core/ui/makaw_folder_picker.dart';
import '../../../browser/data/services/import_service.dart';
import '../../../browser/data/services/password_generator_service.dart';
import '../../../browser/data/services/password_service.dart';

class PasswordsPage extends StatefulWidget {
  const PasswordsPage({super.key, this.service});

  final PasswordService? service;

  @override
  State<PasswordsPage> createState() => _PasswordsPageState();
}

class _PasswordsPageState extends State<PasswordsPage>
    with WidgetsBindingObserver {
  PasswordService get _service => widget.service ?? passwordService;

  List<PasswordEntry> _entries = [];
  bool _isLoading = true;
  bool _hasPin = true;
  bool _storageUnavailable = false;
  String _query = '';
  BuildContext? _entrySheetContext;
  final _searchController = TextEditingController();

  bool get _isLocked => _service.isLocked;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _service.addLockListener(_onServiceLockChanged);
    _checkLock();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _service.removeLockListener(_onServiceLockChanged);
    _searchController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Passwords session survives backgrounding (Chrome model); only process
    // detach or the explicit Lock button clears in-memory secrets.
    if (state == AppLifecycleState.detached) {
      _service.lock();
    }
  }

  void _onServiceLockChanged() {
    if (!mounted) return;
    if (_service.isLocked) {
      final sheetCtx = _entrySheetContext;
      _entrySheetContext = null;
      if (sheetCtx != null && sheetCtx.mounted) {
        Navigator.of(sheetCtx).pop();
      }
      setState(() {
        _entries = [];
        _query = '';
        _searchController.clear();
      });
    } else {
      setState(() {});
    }
  }

  Future<void> _checkLock() async {
    try {
      final configured = await _service.hasPin();
      if (!mounted) return;
      _hasPin = configured;
      _storageUnavailable = false;
      if (!_service.isLocked) {
        await _load();
        return;
      }
      setState(() => _isLoading = false);
      if (!configured) {
        // No app PIN: open silently like Chrome (device lock guards the
        // encrypted store). PIN setup is optional via the overflow menu.
        await _service.openSession();
        if (mounted) await _load();
      }
    } catch (_) {
      _service.lock();
      if (!mounted) return;
      setState(() {
        _entries = [];
        _storageUnavailable = true;
        _isLoading = false;
      });
    }
  }

  Future<void> _showCreatePinDialog() async {
    final created = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _CreatePinDialog(service: _service),
    );
    if (created == true && mounted) {
      setState(() {
        _hasPin = true;
        _storageUnavailable = false;
      });
      await _load();
    }
  }

  Future<void> _unlockWithFingerprint() async {
    final ok = await privacyGateService.authenticateWithDevice(
      reason: 'Unlock passwords',
    );
    if (!ok) {
      _toast('Authentication cancelled');
      return;
    }
    await _service.openSession();
    if (mounted) await _load();
  }

  Future<void> _showUnlockDialog() async {
    final unlocked = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _UnlockPinDialog(service: _service),
    );
    if (unlocked == true && mounted) {
      await _load();
    }
  }

  Future<void> _load() async {
    if (_isLocked) {
      if (mounted) {
        setState(() {
          _entries = [];
          _isLoading = false;
        });
      }
      return;
    }
    setState(() => _isLoading = true);
    try {
      var items = await _service.getAll();
      final q = _query.trim().toLowerCase();
      if (q.isNotEmpty) {
        items = items
            .where(
              (e) =>
                  e.domain.toLowerCase().contains(q) ||
                  e.username.toLowerCase().contains(q),
            )
            .toList();
      }
      if (mounted) {
        setState(() {
          _entries = _isLocked ? [] : items;
          _isLoading = false;
        });
      }
    } on PasswordVaultLockedException {
      if (mounted) {
        setState(() {
          _entries = [];
          _isLoading = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _entries = [];
          _isLoading = false;
        });
        _toast('Could not read saved passwords');
      }
    }
  }

  void _toast(String msg) {
    if (!mounted) return;
    final c = MakawColors.of(context);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg, style: TextStyle(color: c.textPrimary)),
        duration: const Duration(seconds: 2),
        backgroundColor: c.surfaceHigh,
      ),
    );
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
        title: _isLocked
            ? Text(
                'Passwords',
                style: TextStyle(color: c.textPrimary, fontSize: 17),
              )
            : TextField(
                controller: _searchController,
                style: TextStyle(color: c.textPrimary, fontSize: 16),
                decoration: InputDecoration(
                  hintText: 'Search passwords',
                  hintStyle: TextStyle(color: c.textSubtle, fontSize: 16),
                  border: InputBorder.none,
                  prefixIcon: Icon(
                    Icons.search,
                    color: c.textSubtle,
                    size: 22,
                  ),
                  prefixIconConstraints: const BoxConstraints(minWidth: 40),
                ),
                onChanged: (v) {
                  _query = v.trim();
                  _load();
                },
              ),
        actions: [
          if (_isLocked)
            IconButton(
              icon: const Icon(Icons.lock_open, color: Color(0xFFF472B6)),
              tooltip: _hasPin ? 'Unlock' : 'Set PIN',
              onPressed: _hasPin ? _showUnlockDialog : _showCreatePinDialog,
            )
          else ...[
            if (_query.isNotEmpty)
              IconButton(
                icon: Icon(Icons.close, color: c.textSecondary),
                onPressed: () {
                  _searchController.clear();
                  _query = '';
                  _load();
                },
              ),
            IconButton(
              icon: Icon(Icons.lock_outline, color: c.textSecondary),
              tooltip: 'Lock passwords',
              onPressed: _service.lock,
            ),
            IconButton(
              icon: const Icon(Icons.add, color: Color(0xFFF472B6)),
              tooltip: 'Add password',
              onPressed: _showAddDialog,
            ),
            PopupMenuButton<String>(
              icon: Icon(Icons.more_vert, color: c.textSecondary),
              tooltip: 'Import, export & PIN',
              onSelected: (value) {
                switch (value) {
                  case 'audit':
                    _showSecurityAudit();
                    break;
                  case 'import_csv':
                    _importFromBrowserCsv();
                    break;
                  case 'export_csv':
                    _exportToBrowserCsv();
                    break;
                  case 'change_pin':
                    _showChangePinDialog();
                    break;
                  case 'set_pin':
                    _showCreatePinDialog();
                    break;
                  case 'remove_pin':
                    _showRemovePinDialog();
                    break;
                }
              },
              itemBuilder: (_) => [
                const PopupMenuItem(
                  value: 'audit',
                  child: Row(
                    children: [
                      Icon(Icons.health_and_safety_outlined, size: 19),
                      SizedBox(width: 10),
                      Expanded(child: Text('Security audit')),
                    ],
                  ),
                ),
                const PopupMenuItem(
                  value: 'import_csv',
                  child: Row(
                    children: [
                      Icon(Icons.file_download_outlined, size: 19),
                      SizedBox(width: 10),
                      Expanded(child: Text('Import from browser (CSV)')),
                    ],
                  ),
                ),
                const PopupMenuItem(
                  value: 'export_csv',
                  child: Row(
                    children: [
                      Icon(Icons.file_upload_outlined, size: 19),
                      SizedBox(width: 10),
                      Expanded(child: Text('Export to browser (CSV)')),
                    ],
                  ),
                ),
                if (_hasPin)
                  const PopupMenuItem(
                    value: 'change_pin',
                    child: Row(
                      children: [
                        Icon(Icons.pin_outlined, size: 19),
                        SizedBox(width: 10),
                        Expanded(child: Text('Change PIN')),
                      ],
                    ),
                  )
                else
                  const PopupMenuItem(
                    value: 'set_pin',
                    child: Row(
                      children: [
                        Icon(Icons.pin_outlined, size: 19),
                        SizedBox(width: 10),
                        Expanded(child: Text('Set app PIN (optional)')),
                      ],
                    ),
                  ),
                if (_hasPin)
                  const PopupMenuItem(
                    value: 'remove_pin',
                    child: Row(
                      children: [
                        Icon(Icons.lock_open_outlined, size: 19),
                        SizedBox(width: 10),
                        Expanded(child: Text('Remove PIN')),
                      ],
                    ),
                  ),
              ],
            ),
          ],
        ],
      ),
      body: _isLoading
          ? const Center(
              child: CircularProgressIndicator(color: Color(0xFFF472B6)),
            )
          : _isLocked
          ? _buildLockedState()
          : _entries.isEmpty
          ? _buildEmptyState()
          : _buildList(),
    );
  }

  Widget _buildLockedState() {
    final c = MakawColors.of(context);
    final subtitle = _storageUnavailable
        ? 'Secure storage is unavailable. Saved passwords remain locked.'
        : _hasPin
        ? 'Use your fingerprint or PIN to view saved passwords'
        : 'Set an app PIN (optional) or unlock with your phone lock screen';
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.lock_outline, size: 72, color: c.textSubtle),
            const SizedBox(height: 20),
            Text(
              'Passwords are locked',
              style: TextStyle(color: c.textSecondary, fontSize: 17),
            ),
            const SizedBox(height: 8),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: TextStyle(color: c.textSubtle, fontSize: 13),
            ),
            const SizedBox(height: 24),
            if (_hasPin) ...[
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFFF472B6),
                  foregroundColor: Colors.black,
                ),
                onPressed: _unlockWithFingerprint,
                icon: const Icon(Icons.fingerprint_rounded),
                label: const Text('Unlock with fingerprint'),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: _showUnlockDialog,
                icon: const Icon(Icons.pin_outlined),
                label: const Text('Use PIN'),
              ),
            ] else
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFFF472B6),
                  foregroundColor: Colors.black,
                ),
                onPressed: _showCreatePinDialog,
                icon: const Icon(Icons.lock_open),
                label: const Text('Set PIN'),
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
            Icon(Icons.password, size: 64, color: c.textSubtle),
            const SizedBox(height: 16),
            Text(
              _query.isNotEmpty ? 'No results' : 'No saved passwords',
              style: TextStyle(color: c.textMuted, fontSize: 16),
            ),
            const SizedBox(height: 8),
            Text(
              'Saved login credentials will appear here',
              style: TextStyle(color: c.textSubtle, fontSize: 13),
              textAlign: TextAlign.center,
            ),
            if (_query.isEmpty) ...[
              const SizedBox(height: 20),
              OutlinedButton.icon(
                onPressed: _importFromBrowserCsv,
                icon: const Icon(Icons.file_download_outlined, size: 18),
                label: const Text('Import from browser (CSV)'),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildList() {
    final c = MakawColors.of(context);
    final health = PasswordService.analyzeHealth(_entries);
    final showHealth =
        _query.isEmpty && (health.weakCount > 0 || health.reusedCount > 0);
    return ListView.builder(
      padding: const EdgeInsets.only(bottom: 24),
      itemCount: _entries.length + (showHealth ? 1 : 0),
      itemBuilder: (_, rawIndex) {
        if (showHealth && rawIndex == 0) {
          final bits = <String>[
            if (health.weakCount > 0) '${health.weakCount} weak',
            if (health.reusedCount > 0) '${health.reusedCount} reused',
          ];
          return Container(
            margin: const EdgeInsets.fromLTRB(14, 10, 14, 4),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            decoration: BoxDecoration(
              color: const Color(0xFFF59E0B).withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: const Color(0xFFF59E0B).withValues(alpha: 0.4),
              ),
            ),
            child: Row(
              children: [
                const Icon(
                  Icons.shield_outlined,
                  size: 18,
                  color: Color(0xFFF59E0B),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Password health: ${bits.join(' · ')} — review logins to strengthen security',
                    style: TextStyle(color: c.textPrimary, fontSize: 12),
                  ),
                ),
              ],
            ),
          );
        }
        final e = _entries[rawIndex - (showHealth ? 1 : 0)];
        final isFlagged =
            health.weakIds.contains(e.id) || health.reusedIds.contains(e.id);
        return ListTile(
          leading: CircleAvatar(
            backgroundColor: c.surface,
            child: Text(
              e.domain.isNotEmpty ? e.domain[0].toUpperCase() : '?',
              style: const TextStyle(
                color: Color(0xFFF472B6),
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
          title: Row(
            children: [
              Expanded(
                child: Text(
                  e.domain,
                  style: TextStyle(color: c.textPrimary, fontSize: 14),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (isFlagged)
                const Padding(
                  padding: EdgeInsets.only(left: 6),
                  child: Icon(
                    Icons.warning_amber_rounded,
                    size: 15,
                    color: Color(0xFFF59E0B),
                  ),
                ),
            ],
          ),
          subtitle: Text(
            '${e.username}  •  ••••••••',
            style: TextStyle(color: c.textMuted, fontSize: 13),
          ),
          trailing: IconButton(
            icon: Icon(Icons.more_vert, color: c.textSubtle, size: 18),
            onPressed: () => _showEntrySheet(e),
          ),
          onTap: () => _showEntrySheet(e),
        );
      },
    );
  }

  Future<void> _importFromBrowserCsv() async {
    if (_isLocked) return;
    final importer = ImportService(passwords: _service);
    final preview = await importer.pickAndPreviewPasswordsCsv();
    if (!mounted || preview == null) return;
    if (preview.errors.isNotEmpty && preview.validRows.isEmpty) {
      _toast(preview.errors.first);
      return;
    }
    if (preview.validRows.isEmpty) {
      _toast('No valid logins found in CSV');
      return;
    }
    var updateExisting = false;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        final c = MakawColors.of(ctx);
        return StatefulBuilder(
          builder: (ctx, setDlgState) => AlertDialog(
            backgroundColor: c.surface,
            title: Text(
              'Import ${preview.validRows.length} passwords',
              style: TextStyle(color: c.textPrimary, fontSize: 17),
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Ready to import ${preview.validRows.length} login(s)'
                  '${preview.skippedInvalid > 0 ? " (${preview.skippedInvalid} unsupported/empty rows skipped)" : ""}.',
                  style: TextStyle(color: c.textMuted, fontSize: 13),
                ),
                const SizedBox(height: 12),
                CheckboxListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  value: updateExisting,
                  title: Text(
                    'Update matching existing logins',
                    style: TextStyle(color: c.textPrimary, fontSize: 13),
                  ),
                  subtitle: Text(
                    'When off, duplicates with the same site & username are skipped.',
                    style: TextStyle(color: c.textSubtle, fontSize: 11.5),
                  ),
                  onChanged: (v) =>
                      setDlgState(() => updateExisting = v ?? false),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: Text('Cancel', style: TextStyle(color: c.textMuted)),
              ),
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(true),
                child: const Text(
                  'Import',
                  style: TextStyle(color: Color(0xFFF472B6)),
                ),
              ),
            ],
          ),
        );
      },
    );
    if (confirmed != true || !mounted) return;
    try {
      final batch = await _service.importBatch(
        preview.validRows,
        updateExisting: updateExisting,
      );
      await _load();
      if (!mounted) return;
      _toast(
        'Imported ${batch.imported}'
        '${batch.updated > 0 ? ", updated ${batch.updated}" : ""}'
        '${batch.skipped > 0 ? ", skipped ${batch.skipped}" : ""}',
      );
    } on PasswordVaultLockedException {
      if (mounted) _toast('Passwords locked — unlock to finish import');
    } catch (_) {
      if (mounted) _toast('Could not import passwords');
    }
  }

  Future<void> _exportToBrowserCsv() async {
    if (_isLocked) return;
    final entries = await _service.getAll();
    if (!mounted) return;
    if (entries.isEmpty) {
      _toast('No saved passwords to export');
      return;
    }

    final action = await showDialog<String>(
      context: context,
      builder: (ctx) {
        final c = MakawColors.of(ctx);
        return AlertDialog(
          backgroundColor: c.surface,
          title: Text(
            'Export passwords (CSV)',
            style: TextStyle(color: c.textPrimary, fontSize: 17),
          ),
          content: Text(
            'Your ${entries.length} password(s) will be exported as an unencrypted Chrome/Firefox/Edge-compatible CSV file. Anyone who accesses that file can read them — delete it once imported.',
            style: TextStyle(color: c.textMuted, fontSize: 13),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text('Cancel', style: TextStyle(color: c.textMuted)),
            ),
            TextButton(
              onPressed: () => Navigator.of(ctx).pop('share'),
              child: const Text('Share CSV'),
            ),
            TextButton(
              onPressed: () => Navigator.of(ctx).pop('save'),
              child: const Text(
                'Save to folder',
                style: TextStyle(color: Color(0xFFF472B6)),
              ),
            ),
          ],
        );
      },
    );
    if (action == null || !mounted) return;

    final importer = ImportService(passwords: _service);
    if (action == 'save') {
      final dirPath = await _service.runWithExternalPickerLease(
        () => MakawFolderPicker.pickDirectory(
          context,
          title: 'Save passwords CSV',
        ),
      );
      if (dirPath == null || !mounted) return;
      try {
        final file = await importer.exportPasswordsToDirectory(Directory(dirPath));
        if (mounted) _toast('Saved ${p.basename(file.path)}');
      } catch (_) {
        if (mounted) _toast('Could not export passwords CSV');
      }
      return;
    }

    if (action == 'share') {
      File? tmpFile;
      try {
        final tempDir = await getTemporaryDirectory();
        tmpFile = await importer.exportPasswordsToDirectory(tempDir);
        final pathToShare = tmpFile.path;
        await _service.runWithExternalPickerLease(
          () => Share.shareXFiles(
            [XFile(pathToShare, mimeType: 'text/csv')],
            text: 'Makaw Passwords CSV',
          ),
        );
      } catch (_) {
        if (mounted) _toast('Could not share passwords CSV');
      } finally {
        try {
          if (tmpFile != null && tmpFile.existsSync()) {
            await tmpFile.delete();
          }
        } catch (_) {}
      }
    }
  }

  Future<void> _showChangePinDialog() async {
    if (_isLocked) return;
    final curCtl = TextEditingController();
    final newCtl = TextEditingController();
    final confirmCtl = TextEditingController();
    String? errorText;
    final changed = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        final c = MakawColors.of(ctx);
        return StatefulBuilder(
          builder: (ctx, setDlgState) => AlertDialog(
            backgroundColor: c.surface,
            title: Text(
              'Change PIN',
              style: TextStyle(color: c.textPrimary, fontSize: 17),
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextField(
                    controller: curCtl,
                    obscureText: true,
                    keyboardType: TextInputType.number,
                    style: TextStyle(color: c.textPrimary),
                    decoration: InputDecoration(
                      labelText: 'Current PIN',
                      labelStyle: TextStyle(color: c.textMuted),
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: newCtl,
                    obscureText: true,
                    keyboardType: TextInputType.number,
                    style: TextStyle(color: c.textPrimary),
                    decoration: InputDecoration(
                      labelText: 'New PIN (min 4 chars)',
                      labelStyle: TextStyle(color: c.textMuted),
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: confirmCtl,
                    obscureText: true,
                    keyboardType: TextInputType.number,
                    style: TextStyle(color: c.textPrimary),
                    decoration: InputDecoration(
                      labelText: 'Confirm new PIN',
                      labelStyle: TextStyle(color: c.textMuted),
                    ),
                  ),
                  if (errorText != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      errorText!,
                      style: const TextStyle(color: Color(0xFFF87171), fontSize: 12),
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: Text('Cancel', style: TextStyle(color: c.textMuted)),
              ),
              TextButton(
                onPressed: () async {
                  final next = newCtl.text.trim();
                  if (next.length < 4) {
                    setDlgState(() => errorText = 'PIN must be at least 4 characters');
                    return;
                  }
                  if (next != confirmCtl.text.trim()) {
                    setDlgState(() => errorText = 'New PINs do not match');
                    return;
                  }
                  final ok = await _service.changePin(curCtl.text, next);
                  if (!ok) {
                    setDlgState(() => errorText = 'Current PIN is incorrect');
                    return;
                  }
                  if (ctx.mounted) Navigator.of(ctx).pop(true);
                },
                child: const Text(
                  'Update PIN',
                  style: TextStyle(color: Color(0xFFF472B6)),
                ),
              ),
            ],
          ),
        );
      },
    );
    curCtl.dispose();
    newCtl.dispose();
    confirmCtl.dispose();
    if (changed == true && mounted) {
      _toast('PIN updated');
    }
  }

  Future<void> _showRemovePinDialog() async {
    if (_isLocked) return;
    final pinCtl = TextEditingController();
    String? errorText;
    final removed = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        final c = MakawColors.of(ctx);
        return StatefulBuilder(
          builder: (ctx, setDlgState) => AlertDialog(
            backgroundColor: c.surface,
            title: Text(
              'Remove PIN',
              style: TextStyle(color: c.textPrimary, fontSize: 17),
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Passwords will then unlock with your phone lock screen (fingerprint or device PIN) only.',
                  style: TextStyle(color: c.textMuted, fontSize: 13),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: pinCtl,
                  obscureText: true,
                  keyboardType: TextInputType.number,
                  style: TextStyle(color: c.textPrimary),
                  decoration: InputDecoration(
                    labelText: 'Current PIN',
                    labelStyle: TextStyle(color: c.textMuted),
                  ),
                ),
                if (errorText != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    errorText!,
                    style: const TextStyle(color: Color(0xFFF87171), fontSize: 12),
                  ),
                ],
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: Text('Cancel', style: TextStyle(color: c.textMuted)),
              ),
              TextButton(
                onPressed: () async {
                  final ok = await _service.removePin(pinCtl.text);
                  if (!ok) {
                    setDlgState(() => errorText = 'Current PIN is incorrect');
                    return;
                  }
                  if (ctx.mounted) Navigator.of(ctx).pop(true);
                },
                child: const Text(
                  'Remove PIN',
                  style: TextStyle(color: Color(0xFFF472B6)),
                ),
              ),
            ],
          ),
        );
      },
    );
    pinCtl.dispose();
    if (removed == true && mounted) {
      setState(() => _hasPin = false);
      _toast('PIN removed');
      await _load();
    }
  }

  void _showSecurityAudit() {
    final audit = PasswordHealthAudit.auditEntries(_entries);
    final byId = {for (final e in _entries) e.id: e};
    final httpEntries = _entries.where((e) {
      try {
        return Uri.parse(e.url).scheme.toLowerCase() == 'http';
      } catch (_) {
        return false;
      }
    }).toList();
    final scoreColor = audit.healthScore >= 80
        ? const Color(0xFF10B981)
        : audit.healthScore >= 50
            ? const Color(0xFFF59E0B)
            : const Color(0xFFF87171);
    Widget group(String title, List<String> ids) {
      final rows = ids
          .map((id) => byId[id])
          .whereType<PasswordEntry>()
          .toList();
      if (rows.isEmpty) return const SizedBox.shrink();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 14, 18, 4),
            child: Text(title,
                style: TextStyle(
                    color: MakawColors.of(context).textMuted,
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.8)),
          ),
          for (final e in rows)
            ListTile(
              dense: true,
              title: Text(e.domain,
                  style: TextStyle(
                      color: MakawColors.of(context).textPrimary,
                      fontSize: 13)),
              subtitle: Text(e.username,
                  style: TextStyle(
                      color: MakawColors.of(context).textMuted,
                      fontSize: 11.5)),
              onTap: () {
                Navigator.of(context).pop();
                _showEditDialog(e);
              },
            ),
        ],
      );
    }

    showModalBottomSheet(
      context: context,
      backgroundColor: MakawColors.of(context).surface,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) {
        final c = MakawColors.of(ctx);
        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(
                maxHeight: MediaQuery.of(context).size.height * 0.8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 16, 8, 4),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text('Security audit',
                            style: TextStyle(
                                color: c.textPrimary,
                                fontSize: 16,
                                fontWeight: FontWeight.w800)),
                      ),
                      IconButton(
                        icon: Icon(Icons.close_rounded, color: c.textMuted),
                        onPressed: () => Navigator.of(ctx).pop(),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 0, 18, 4),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text('${audit.healthScore}',
                          style: TextStyle(
                              color: scoreColor,
                              fontSize: 40,
                              fontWeight: FontWeight.w900)),
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8, left: 4),
                        child: Text('/100 vault health',
                            style: TextStyle(
                                color: c.textMuted, fontSize: 13)),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 0, 18, 4),
                  child: Text(audit.summary,
                      style: TextStyle(color: c.textSecondary, fontSize: 12.5)),
                ),
                Flexible(
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        group('WEAK PASSWORDS', audit.weakIds),
                        group('REUSED PASSWORDS', audit.reusedIds),
                        group(
                          'HTTP-ONLY LOGINS',
                          httpEntries.map((e) => e.id).toList(),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 10),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _showAddDialog() async {
    if (_isLocked) return;
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => _PasswordEditorDialog(service: _service),
    );
    if (saved == true && mounted) {
      await _load();
    }
  }

  void _showEntrySheet(PasswordEntry e) {
    if (_isLocked) return;
    bool reveal = false;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: MakawColors.of(context).surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final c = MakawColors.of(ctx);
          _entrySheetContext = ctx;
          if (_isLocked) {
            return const SizedBox.shrink();
          }
          return SafeArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  margin: const EdgeInsets.only(top: 8),
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: c.borderStrong,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                  child: Text(
                    e.domain,
                    style: TextStyle(
                      color: c.textPrimary,
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    reveal ? e.password : '••••••••',
                    style: TextStyle(
                      color: c.textMuted,
                      fontSize: 13,
                    ),
                  ),
                ),
                _actionTile(
                  reveal ? Icons.visibility_off : Icons.visibility,
                  reveal ? 'Hide password' : 'Reveal password',
                  () => setSheetState(() => reveal = !reveal),
                ),
                _actionTile(Icons.content_copy, 'Copy username', () {
                  Clipboard.setData(ClipboardData(text: e.username));
                  Navigator.of(ctx).pop();
                  _toast('Username copied');
                }),
                _actionTile(Icons.lock_outline, 'Copy password', () {
                  Clipboard.setData(ClipboardData(text: e.password));
                  Navigator.of(ctx).pop();
                  _toast('Password copied');
                }),
                _actionTile(Icons.edit_outlined, 'Edit', () {
                  Navigator.of(ctx).pop();
                  _showEditDialog(e);
                }),
                _actionTile(
                  Icons.delete_outline,
                  'Delete',
                  () async {
                    try {
                      await _service.delete(e.id);
                      if (ctx.mounted) Navigator.of(ctx).pop();
                      await _load();
                    } catch (_) {
                      _toast('Could not delete password');
                    }
                  },
                  color: const Color(0xFFF87171),
                ),
              ],
            ),
          );
        },
      ),
    ).whenComplete(() => _entrySheetContext = null);
  }

  Widget _actionTile(
    IconData icon,
    String label,
    VoidCallback onTap, {
    Color? color,
  }) {
    final c = MakawColors.of(context);
    return ListTile(
      leading: Icon(icon, color: color ?? c.textSecondary, size: 22),
      title: Text(
        label,
        style: TextStyle(color: color ?? c.textPrimary, fontSize: 14),
      ),
      onTap: onTap,
      dense: true,
    );
  }

  Future<void> _showEditDialog(PasswordEntry e) async {
    if (_isLocked) return;
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => _PasswordEditorDialog(service: _service, existing: e),
    );
    if (saved == true && mounted) {
      await _load();
    }
  }
}

class _CreatePinDialog extends StatefulWidget {
  const _CreatePinDialog({required this.service});

  final PasswordService service;

  @override
  State<_CreatePinDialog> createState() => _CreatePinDialogState();
}

class _CreatePinDialogState extends State<_CreatePinDialog> {
  final _pinCtl = TextEditingController();
  final _confirmCtl = TextEditingController();
  String? _errorText;

  @override
  void dispose() {
    _pinCtl.dispose();
    _confirmCtl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = MakawColors.of(context);
    return AlertDialog(
      backgroundColor: c.surface,
      title: Text(
        'Set an app PIN (optional)',
        style: TextStyle(color: c.textPrimary, fontSize: 18),
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Optional extra lock (at least 4 digits). Without a PIN, saved passwords unlock with your phone lock screen.',
            style: TextStyle(color: c.textMuted, fontSize: 13),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('create-pin-field'),
            controller: _pinCtl,
            autofocus: true,
            obscureText: true,
            keyboardType: TextInputType.number,
            style: TextStyle(color: c.textPrimary),
            decoration: InputDecoration(
              labelText: 'PIN',
              labelStyle: TextStyle(color: c.textMuted),
              hintText: '••••',
              hintStyle: TextStyle(color: c.textSubtle),
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            key: const Key('confirm-pin-field'),
            controller: _confirmCtl,
            obscureText: true,
            keyboardType: TextInputType.number,
            style: TextStyle(color: c.textPrimary),
            decoration: InputDecoration(
              labelText: 'Confirm PIN',
              labelStyle: TextStyle(color: c.textMuted),
              hintText: '••••',
              hintStyle: TextStyle(color: c.textSubtle),
            ),
          ),
          if (_errorText != null) ...[
            const SizedBox(height: 8),
            Text(
              _errorText!,
              style: const TextStyle(color: Color(0xFFF87171), fontSize: 12),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () {
            _pinCtl.clear();
            _confirmCtl.clear();
            Navigator.of(context).pop(false);
          },
          child: Text(
            'Cancel',
            style: TextStyle(color: c.textMuted),
          ),
        ),
        TextButton(
          onPressed: () async {
            final pin = _pinCtl.text.trim();
            final confirm = _confirmCtl.text.trim();
            if (pin.length < 4) {
              setState(() => _errorText = 'PIN must be at least 4 digits');
              return;
            }
            if (pin != confirm) {
              setState(() => _errorText = 'PINs do not match');
              return;
            }
            try {
              await widget.service.setPin(pin);
              _pinCtl.clear();
              _confirmCtl.clear();
              if (context.mounted) Navigator.of(context).pop(true);
            } catch (_) {
              widget.service.lock();
              if (mounted) {
                setState(
                  () => _errorText =
                      'Could not save PIN in secure storage. Passwords stay locked.',
                );
              }
            }
          },
          child: const Text(
            'Set PIN',
            style: TextStyle(color: Color(0xFFF472B6)),
          ),
        ),
      ],
    );
  }
}

class _UnlockPinDialog extends StatefulWidget {
  const _UnlockPinDialog({required this.service});

  final PasswordService service;

  @override
  State<_UnlockPinDialog> createState() => _UnlockPinDialogState();
}

class _UnlockPinDialogState extends State<_UnlockPinDialog> {
  final _ctl = TextEditingController();
  String? _errorText;

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = MakawColors.of(context);
    return AlertDialog(
      backgroundColor: c.surface,
      title: Text(
        'Enter PIN',
        style: TextStyle(color: c.textPrimary, fontSize: 18),
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            key: const Key('unlock-pin-field'),
            controller: _ctl,
            autofocus: true,
            obscureText: true,
            keyboardType: TextInputType.number,
            style: TextStyle(color: c.textPrimary),
            decoration: InputDecoration(
              hintText: '••••',
              hintStyle: TextStyle(color: c.textSubtle),
            ),
          ),
          if (_errorText != null) ...[
            const SizedBox(height: 8),
            Text(
              _errorText!,
              style: const TextStyle(color: Color(0xFFF87171), fontSize: 12),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () {
            _ctl.clear();
            Navigator.of(context).pop(false);
          },
          child: Text(
            'Cancel',
            style: TextStyle(color: c.textMuted),
          ),
        ),
        TextButton(
          onPressed: () async {
            try {
              final unlocked = await widget.service.unlockWithPin(_ctl.text);
              if (unlocked) {
                _ctl.clear();
                if (context.mounted) Navigator.of(context).pop(true);
              } else if (mounted) {
                setState(() => _errorText = 'Incorrect PIN');
              }
            } catch (_) {
              widget.service.lock();
              if (mounted) {
                setState(
                  () => _errorText =
                      'Secure storage unavailable. Passwords remain locked.',
                );
              }
            }
          },
          child: const Text(
            'Unlock',
            style: TextStyle(color: Color(0xFFF472B6)),
          ),
        ),
      ],
    );
  }
}

class _PasswordEditorDialog extends StatefulWidget {
  const _PasswordEditorDialog({required this.service, this.existing});

  final PasswordService service;
  final PasswordEntry? existing;

  @override
  State<_PasswordEditorDialog> createState() => _PasswordEditorDialogState();
}

class _PasswordEditorDialogState extends State<_PasswordEditorDialog> {
  late final TextEditingController _domainCtl;
  late final TextEditingController _userCtl;
  late final TextEditingController _passCtl;
  bool _obscurePass = true;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    _domainCtl = TextEditingController(text: widget.existing?.domain ?? '');
    _userCtl = TextEditingController(text: widget.existing?.username ?? '');
    _passCtl = TextEditingController(text: widget.existing?.password ?? '');
  }

  @override
  void dispose() {
    _domainCtl.dispose();
    _userCtl.dispose();
    _passCtl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = MakawColors.of(context);
    final existing = widget.existing;
    return AlertDialog(
      backgroundColor: c.surface,
      title: Text(
        existing == null ? 'Add password' : 'Edit password',
        style: TextStyle(color: c.textPrimary, fontSize: 18),
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _domainCtl,
            style: TextStyle(color: c.textPrimary),
            decoration: InputDecoration(
              labelText: 'Domain',
              labelStyle: TextStyle(color: c.textMuted),
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _userCtl,
            style: TextStyle(color: c.textPrimary),
            decoration: InputDecoration(
              labelText: 'Username',
              labelStyle: TextStyle(color: c.textMuted),
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _passCtl,
            obscureText: _obscurePass,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              labelText: 'Password',
              labelStyle: TextStyle(color: c.textMuted),
              suffixIcon: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    icon: Icon(
                      _obscurePass ? Icons.visibility : Icons.visibility_off,
                      size: 18,
                      color: c.textMuted,
                    ),
                    tooltip: _obscurePass ? 'Show password' : 'Hide password',
                    onPressed: () =>
                        setState(() => _obscurePass = !_obscurePass),
                  ),
                  IconButton(
                    icon: const Icon(
                      Icons.auto_fix_high_rounded,
                      size: 18,
                      color: Color(0xFFF472B6),
                    ),
                    tooltip: 'Generate strong password',
                    onPressed: () => setState(() {
                      _passCtl.text = PasswordService.generateStrongPassword();
                      _obscurePass = false;
                    }),
                  ),
                ],
              ),
            ),
          ),
          if (_passCtl.text.isNotEmpty) ...[
            const SizedBox(height: 6),
            Builder(builder: (_) {
              final strength =
                  PasswordGeneratorService.classifyStrength(_passCtl.text);
              final bits = PasswordGeneratorService.estimateEntropyBits(
                  _passCtl.text);
              final strengthColor = strength.score >= 3
                  ? const Color(0xFF10B981)
                  : strength.score == 2
                      ? const Color(0xFFF59E0B)
                      : const Color(0xFFF87171);
              return Text(
                'Strength: ${strength.label} · $bits bits',
                style: TextStyle(color: strengthColor, fontSize: 12),
              );
            }),
          ],
          if (_errorText != null) ...[
            const SizedBox(height: 8),
            Text(
              _errorText!,
              style: const TextStyle(color: Color(0xFFF87171), fontSize: 12),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(
            'Cancel',
            style: TextStyle(color: c.textMuted),
          ),
        ),
        TextButton(
          onPressed: () async {
            final domain = _domainCtl.text.trim();
            final user = _userCtl.text.trim();
            final pass = _passCtl.text;
            if (domain.isEmpty || user.isEmpty || pass.isEmpty) {
              setState(
                () => _errorText = 'Domain, username, and password are required',
              );
              return;
            }
            try {
              if (existing == null) {
                final url =
                    domain.contains('://') ? domain : 'https://$domain';
                await widget.service.save(url, user, pass);
              } else {
                final url = domain == existing.domain && existing.url.isNotEmpty
                    ? existing.url
                    : (domain.contains('://') ? domain : 'https://$domain');
                await widget.service.update(
                  existing.id,
                  url: url,
                  username: user,
                  password: pass,
                );
              }
              if (context.mounted) Navigator.of(context).pop(true);
            } catch (_) {
              if (mounted) {
                setState(() => _errorText = 'Could not save password');
              }
            }
          },
          child: const Text(
            'Save',
            style: TextStyle(color: Color(0xFFF472B6)),
          ),
        ),
      ],
    );
  }
}
