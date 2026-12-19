import 'dart:async';

import 'package:flutter/material.dart';

import '../../../../core/services/privacy_gate_service.dart';
import '../../../../core/theme/makaw_theme.dart';
import '../../../../core/ui/makaw_toast.dart';
import '../../../../core/ui/privacy_gate_dialog.dart';
import '../../data/services/vault_service.dart';
import '../../domain/vault_models.dart';

/// Full Vault tool. Always reachable from Home's Private tile, whether it
/// holds files or not. Mirrors the PY3 privacy gate: the content is concealed
/// whenever the gate session locks or expires.
class VaultPage extends StatefulWidget {
  const VaultPage({
    super.key,
    required this.service,
    this.onOpenFile,
    this.onEntriesRestored,
    this.onEntriesRemoved,
  });

  final VaultService service;
  final Future<void> Function(String absolutePath)? onOpenFile;
  final Future<void> Function(List<String> restoredAbsolutePaths)?
      onEntriesRestored;
  final Future<void> Function(List<String> removedAbsolutePaths)?
      onEntriesRemoved;

  @override
  State<VaultPage> createState() => _VaultPageState();
}

class _VaultPageState extends State<VaultPage> with WidgetsBindingObserver {
  final TextEditingController _searchController = TextEditingController();
  VaultCategory? _selectedCategory;
  String _query = '';
  bool _selecting = false;
  final Set<String> _selectedIds = {};
  bool _busy = false;
  bool _lastUnlocked = privacyGateService.isUnlocked;
  Timer? _gateTimer;

  VaultService get _service => widget.service;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _service.addListener(_onVaultChanged);
    privacyGateService.addListener(_onGateChanged);
    _gateTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (!mounted) return;
      final unlocked = privacyGateService.isUnlocked;
      if (unlocked != _lastUnlocked) {
        _lastUnlocked = unlocked;
        if (!unlocked) {
          _selecting = false;
          _selectedIds.clear();
        }
        setState(() {});
      }
    });
    unawaited(_initialize());
  }

  Future<void> _initialize() async {
    try {
      await _service.ensureInitialized();
    } catch (_) {}
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _gateTimer?.cancel();
    _service.removeListener(_onVaultChanged);
    privacyGateService.removeListener(_onGateChanged);
    _searchController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        privacyGateService.isUnlocked) {
      unawaited(_service.reconcile());
    }
  }

  void _onVaultChanged() {
    if (!mounted) return;
    setState(() {
      final existing = _service.entries.map((e) => e.id).toSet();
      _selectedIds.removeWhere((id) => !existing.contains(id));
      if (_selecting && _selectedIds.isEmpty) {
        _selecting = false;
      }
    });
  }

  void _onGateChanged() {
    if (!mounted) return;
    final unlocked = privacyGateService.isUnlocked;
    if (unlocked == _lastUnlocked) return;
    _lastUnlocked = unlocked;
    setState(() {
      if (!unlocked) {
        _selecting = false;
        _selectedIds.clear();
      }
    });
  }

  List<VaultEntry> _visibleEntries() {
    final query = _query.trim().toLowerCase();
    return _service.entriesIn(_selectedCategory).where((entry) {
      if (query.isEmpty) return true;
      return entry.name.toLowerCase().contains(query);
    }).toList(growable: false);
  }

  List<VaultEntry> _selectedEntries() {
    return _service.entries
        .where((entry) => _selectedIds.contains(entry.id))
        .toList(growable: false);
  }

  bool _allVisibleSelected(List<VaultEntry> visible) {
    return visible.isNotEmpty &&
        visible.every((entry) => _selectedIds.contains(entry.id));
  }

  bool _ensureUnlocked() {
    if (privacyGateService.isUnlocked) {
      privacyGateService.touch();
      return true;
    }
    _lastUnlocked = false;
    setState(() {
      _selecting = false;
      _selectedIds.clear();
    });
    return false;
  }

  Future<void> _unlock() async {
    final ok = await showPrivacyGate(context);
    if (ok && mounted) {
      setState(() {
        _lastUnlocked = true;
      });
    }
  }

  void _setCategory(VaultCategory? category) {
    setState(() {
      _selectedCategory = category;
      _pruneSelectionToVisible();
    });
  }

  void _onSearchChanged(String value) {
    setState(() {
      _query = value;
      _pruneSelectionToVisible();
    });
  }

  void _pruneSelectionToVisible() {
    final visibleIds = _visibleEntries().map((e) => e.id).toSet();
    _selectedIds.removeWhere((id) => !visibleIds.contains(id));
    if (_selecting && _selectedIds.isEmpty) {
      _selecting = false;
    }
  }

  void _enterSelection({bool selectAll = false}) {
    if (!_ensureUnlocked()) return;
    final visible = _visibleEntries();
    if (visible.isEmpty) return;
    setState(() {
      _selecting = true;
      _selectedIds.clear();
      if (selectAll) {
        _selectedIds.addAll(visible.map((e) => e.id));
      }
    });
  }

  void _toggleSelectAll() {
    if (!_ensureUnlocked()) return;
    final visible = _visibleEntries();
    if (visible.isEmpty) return;
    setState(() {
      if (_allVisibleSelected(visible)) {
        _selectedIds.clear();
        _selecting = false;
      } else {
        _selectedIds
          ..clear()
          ..addAll(visible.map((e) => e.id));
      }
    });
  }

  void _toggleSelected(String id) {
    if (!_ensureUnlocked()) return;
    setState(() {
      if (_selectedIds.contains(id)) {
        _selectedIds.remove(id);
      } else {
        _selectedIds.add(id);
      }
      if (_selectedIds.isEmpty) _selecting = false;
    });
  }

  Future<void> _refresh() async {
    if (!_ensureUnlocked()) return;
    setState(() => _busy = true);
    try {
      await _service.reconcile();
    } catch (_) {}
    if (!mounted) return;
    setState(() => _busy = false);
  }

  Future<void> _openEntry(VaultEntry entry) async {
    if (!_ensureUnlocked()) return;
    final callback = widget.onOpenFile;
    if (callback == null) return;
    try {
      await callback(_service.absolutePath(entry));
    } catch (_) {
      if (mounted) {
        MakawToast.error(context, 'Could not open ${entry.name}');
      }
    }
  }

  Future<void> _confirmRemove(List<VaultEntry> entries) async {
    if (entries.isEmpty || !_ensureUnlocked()) return;
    final count = entries.length;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        final c = MakawColors.of(ctx);
        return AlertDialog(
          backgroundColor: c.popupBg,
          title: Text(
            'Delete from Vault?',
            style: TextStyle(color: c.textPrimary, fontSize: 16),
          ),
          content: Text(
            'Permanently delete $count file${count == 1 ? '' : 's'} from the Vault? This cannot be undone.',
            style: TextStyle(color: c.textSecondary, fontSize: 13),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text('Cancel', style: TextStyle(color: c.textMuted)),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFFDC2626),
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Delete'),
            ),
          ],
        );
      },
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    final result = await _service.removeEntries(
      entries.map((e) => e.id).toList(growable: false),
    );
    if (!mounted) return;
    setState(() {
      _busy = false;
      _selecting = false;
      _selectedIds.clear();
    });
    try {
      await widget.onEntriesRemoved?.call(result.removedPaths);
    } catch (_) {}
    if (!mounted) return;
    final removed = result.removedCount;
    if (result.failedCount > 0) {
      MakawToast.warning(
        context,
        'Removed $removed · ${result.failedCount} failed',
      );
    } else {
      MakawToast.success(
        context,
        'Removed $removed file${removed == 1 ? '' : 's'} from Vault',
      );
    }
  }

  Future<void> _confirmRestore(List<VaultEntry> entries) async {
    if (entries.isEmpty || !_ensureUnlocked()) return;
    final count = entries.length;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        final c = MakawColors.of(ctx);
        return AlertDialog(
          backgroundColor: c.popupBg,
          title: Text(
            'Restore to device?',
            style: TextStyle(color: c.textPrimary, fontSize: 16),
          ),
          content: Text(
            'Move $count file${count == 1 ? '' : 's'} out of the Vault to device storage? They will leave Vault and appear in Files, Iris (Gallery) and other apps.',
            style: TextStyle(color: c.textSecondary, fontSize: 13),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text('Cancel', style: TextStyle(color: c.textMuted)),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Restore'),
            ),
          ],
        );
      },
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    final result = await _service.restoreEntries(
      entries.map((e) => e.id).toList(growable: false),
    );
    if (!mounted) return;
    setState(() {
      _busy = false;
      _selecting = false;
      _selectedIds.clear();
    });
    try {
      await widget.onEntriesRestored?.call(result.restoredPaths);
    } catch (_) {}
    if (!mounted) return;
    final restored = result.restoredCount;
    if (result.failedCount > 0) {
      MakawToast.warning(
        context,
        'Restored $restored · ${result.failedCount} failed',
      );
    } else {
      MakawToast.success(
        context,
        'Restored $restored file${restored == 1 ? '' : 's'} to device storage',
      );
    }
  }

  Future<void> _showDetails(VaultEntry entry) async {
    if (!_ensureUnlocked()) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) {
        final c = MakawColors.of(ctx);
        return AlertDialog(
          backgroundColor: c.popupBg,
          title: Text(
            entry.name,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: c.textPrimary, fontSize: 15),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _detailRow(c, 'Category', entry.category.label),
              _detailRow(c, 'Size', _formatBytes(entry.sizeBytes)),
              _detailRow(c, 'Added', _formatDate(entry.addedAt)),
              _detailRow(c, 'Source', entry.source.label),
              if (entry.originalPath != null)
                _detailRow(c, 'Original', entry.originalPath!),
              _detailRow(c, 'Vault file', entry.relativePath),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text('Close', style: TextStyle(color: c.accent)),
            ),
          ],
        );
      },
    );
  }

  Widget _detailRow(MakawColors c, String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 76,
            child: Text(
              '$label:',
              style: TextStyle(color: c.textSubtle, fontSize: 12),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: TextStyle(color: c.textPrimary, fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = MakawColors.of(context);
    final unlocked = privacyGateService.isUnlocked;
    final visible = _visibleEntries();
    final hasEntries = _service.entries.isNotEmpty;
    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(
        backgroundColor: c.surface,
        foregroundColor: c.textPrimary,
        elevation: 0,
        leading: IconButton(
          icon: Icon(
            _selecting ? Icons.close_rounded : Icons.arrow_back_rounded,
            color: c.textPrimary,
          ),
          tooltip: _selecting ? 'Cancel selection' : 'Back',
          onPressed: () {
            if (_selecting) {
              setState(() {
                _selecting = false;
                _selectedIds.clear();
              });
            } else {
              Navigator.of(context).maybePop();
            }
          },
        ),
        title: Text(
          _selecting ? '${_selectedIds.length} selected' : 'Vault',
          style: TextStyle(
            color: c.textPrimary,
            fontSize: 18,
            fontWeight: FontWeight.w700,
          ),
        ),
        actions: _buildAppBarActions(c, unlocked, visible, hasEntries),
      ),
      body: !unlocked ? _buildLocked(c) : _buildBody(c, visible),
      bottomNavigationBar:
          unlocked && _selecting ? _buildSelectionBar(c) : null,
    );
  }

  List<Widget> _buildAppBarActions(
    MakawColors c,
    bool unlocked,
    List<VaultEntry> visible,
    bool hasEntries,
  ) {
    if (!unlocked) return const [];
    if (_selecting) {
      final allSelected = _allVisibleSelected(visible);
      return [
        IconButton(
          icon: Icon(
            allSelected ? Icons.deselect_rounded : Icons.select_all_rounded,
            color: c.textPrimary,
          ),
          tooltip: allSelected ? 'Deselect all' : 'Select all',
          onPressed: visible.isEmpty ? null : _toggleSelectAll,
        ),
      ];
    }
    return [
      IconButton(
        icon: Icon(Icons.refresh_rounded, color: c.textMuted),
        tooltip: 'Refresh',
        onPressed: _busy ? null : _refresh,
      ),
      PopupMenuButton<String>(
        icon: Icon(Icons.more_vert_rounded, color: c.textPrimary),
        color: c.popupBg,
        onSelected: (opt) {
          if (opt == 'select_all') {
            _enterSelection(selectAll: true);
          } else if (opt == 'restore_all') {
            unawaited(_confirmRestore(_service.entries.toList(growable: false)));
          } else if (opt == 'delete_all') {
            unawaited(_confirmRemove(_service.entries.toList(growable: false)));
          } else if (opt == 'lock') {
            privacyGateService.lockNow();
          }
        },
        itemBuilder: (_) => [
          PopupMenuItem(
            value: 'select_all',
            enabled: hasEntries,
            child: const ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.checklist_rounded, size: 20),
              title: Text('Select all'),
            ),
          ),
          PopupMenuItem(
            value: 'restore_all',
            enabled: hasEntries,
            child: const ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.restore_rounded, size: 20),
              title: Text('Restore all to device'),
            ),
          ),
          PopupMenuItem(
            value: 'delete_all',
            enabled: hasEntries,
            child: const ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Icon(
                Icons.delete_outline_rounded,
                size: 20,
                color: Colors.redAccent,
              ),
              title: Text(
                'Delete all from Vault',
                style: TextStyle(color: Colors.redAccent),
              ),
            ),
          ),
          const PopupMenuDivider(),
          const PopupMenuItem(
            value: 'lock',
            child: ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.lock_rounded, size: 20),
              title: Text('Lock now'),
            ),
          ),
        ],
      ),
    ];
  }

  Widget _buildLocked(MakawColors c) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 78,
              height: 78,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: const Color(0xFF9333EA).withValues(alpha: 0.16),
                border: Border.all(
                  color: const Color(0xFFC084FC).withValues(alpha: 0.5),
                ),
              ),
              child: const Icon(
                Icons.lock_rounded,
                color: Color(0xFFC084FC),
                size: 36,
              ),
            ),
            const SizedBox(height: 18),
            Text(
              'Vault is locked',
              style: TextStyle(
                color: c.textPrimary,
                fontSize: 18,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Authenticate with your Makaw PIN to view private files.',
              textAlign: TextAlign.center,
              style: TextStyle(color: c.textMuted, fontSize: 13),
            ),
            const SizedBox(height: 20),
            FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFF9333EA),
                foregroundColor: Colors.white,
              ),
              onPressed: _unlock,
              icon: const Icon(Icons.lock_open_rounded, size: 18),
              label: const Text('Unlock Vault'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBody(MakawColors c, List<VaultEntry> visible) {
    if (_service.isLoading && !_service.isInitialized) {
      return const Center(child: CircularProgressIndicator());
    }
    return Column(
      children: [
        _buildHero(c),
        _buildSearchAndFilters(c),
        Expanded(child: _buildList(c, visible)),
      ],
    );
  }

  Widget _buildHero(MakawColors c) {
    final accent = c.isDark ? const Color(0xFFC084FC) : const Color(0xFF7E22CE);
    final total = _service.totalCount;
    final size = _formatBytes(_service.totalBytes);
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 12, 12, 4),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: c.isDark
              ? const [Color(0xFF1E1B4B), Color(0xFF2E1065)]
              : const [Color(0xFFF3E8FF), Color(0xFFEDE9FE)],
        ),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: accent.withValues(alpha: 0.35)),
      ),
      child: Row(
        children: [
          Container(
            width: 46,
            height: 46,
            decoration: BoxDecoration(
              color: accent.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: accent.withValues(alpha: 0.45)),
            ),
            child: Icon(Icons.shield_rounded, color: accent, size: 24),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Private Vault',
                  style: TextStyle(
                    color: c.textPrimary,
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '$total item${total == 1 ? '' : 's'}  ·  $size',
                  style: TextStyle(color: c.textSecondary, fontSize: 12),
                ),
                const SizedBox(height: 4),
                Text(
                  'Stored in app-private storage. Hidden from Perch (Home), Lounge (Media Library), Iris (Gallery) and Search.',
                  style: TextStyle(color: c.textMuted, fontSize: 11, height: 1.3),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSearchAndFilters(MakawColors c) {
    final accent = c.isDark ? const Color(0xFFC084FC) : const Color(0xFF7E22CE);
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
          child: TextField(
            controller: _searchController,
            style: TextStyle(color: c.textPrimary, fontSize: 13),
            decoration: InputDecoration(
              hintText: 'Search Vault...',
              hintStyle: TextStyle(color: c.textMuted, fontSize: 13),
              prefixIcon: Icon(Icons.search_rounded, color: c.textMuted, size: 19),
              suffixIcon: _query.isEmpty
                  ? null
                  : IconButton(
                      icon: Icon(Icons.clear_rounded, color: c.textMuted, size: 17),
                      tooltip: 'Clear search',
                      onPressed: () {
                        _searchController.clear();
                        _onSearchChanged('');
                      },
                    ),
              filled: true,
              fillColor: c.surface,
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(vertical: 9),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide.none,
              ),
            ),
            onChanged: _onSearchChanged,
          ),
        ),
        SizedBox(
          height: 40,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            children: [
              _categoryChip(
                c,
                accent,
                null,
                'All',
                _service.totalCount,
              ),
              for (final category in VaultCategory.values)
                _categoryChip(
                  c,
                  accent,
                  category,
                  category.label,
                  _service.countIn(category),
                ),
            ],
          ),
        ),
        const SizedBox(height: 4),
      ],
    );
  }

  Widget _categoryChip(
    MakawColors c,
    Color accent,
    VaultCategory? category,
    String label,
    int count,
  ) {
    final selected = _selectedCategory == category;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: ChoiceChip(
        label: Text('$label ($count)'),
        selected: selected,
        showCheckmark: false,
        onSelected: (_) => _setCategory(category),
        selectedColor: accent.withValues(alpha: 0.22),
        backgroundColor: c.surface,
        side: BorderSide(
          color: selected ? accent : c.border,
          width: selected ? 1.2 : 0.7,
        ),
        labelStyle: TextStyle(
          color: selected ? accent : c.textSecondary,
          fontSize: 12,
          fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
        ),
        visualDensity: VisualDensity.compact,
      ),
    );
  }

  Widget _buildList(MakawColors c, List<VaultEntry> visible) {
    if (_service.entries.isEmpty) {
      return _buildEmptyState(c, allEmpty: true);
    }
    if (visible.isEmpty) {
      return _buildEmptyState(c, allEmpty: false);
    }
    return RefreshIndicator(
      color: const Color(0xFFC084FC),
      backgroundColor: c.surface,
      onRefresh: _refresh,
      child: ListView.builder(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 20),
        itemCount: visible.length,
        itemBuilder: (_, index) => _buildEntryTile(c, visible[index]),
      ),
    );
  }

  Widget _buildEmptyState(MakawColors c, {required bool allEmpty}) {
    final accent = c.isDark ? const Color(0xFFC084FC) : const Color(0xFF7E22CE);
    final title = allEmpty
        ? 'Your Vault is empty'
        : 'Nothing in this view';
    final message = allEmpty
        ? 'Files downloaded in Incognito and videos you move to the Vault stay here, hidden from Iris (Gallery), Perch (Home), Lounge (Media Library) and Search.'
        : 'Try another category or clear the search.';
    return RefreshIndicator(
      color: accent,
      backgroundColor: c.surface,
      onRefresh: _refresh,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.symmetric(horizontal: 28),
        children: [
          const SizedBox(height: 70),
          Icon(
            allEmpty ? Icons.lock_outline_rounded : Icons.search_off_rounded,
            size: 64,
            color: c.textSubtle,
          ),
          const SizedBox(height: 16),
          Text(
            title,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: c.textPrimary,
              fontSize: 17,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            message,
            textAlign: TextAlign.center,
            style: TextStyle(color: c.textMuted, fontSize: 12.5, height: 1.4),
          ),
        ],
      ),
    );
  }

  Widget _buildEntryTile(MakawColors c, VaultEntry entry) {
    final style = _CategoryStyle.of(entry.category);
    final selected = _selectedIds.contains(entry.id);
    final accent = c.isDark ? const Color(0xFFC084FC) : const Color(0xFF7E22CE);
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: selected
            ? accent.withValues(alpha: 0.12)
            : c.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: selected
              ? accent.withValues(alpha: 0.55)
              : c.border,
          width: selected ? 1.2 : 0.7,
        ),
      ),
      child: Material(
        type: MaterialType.transparency,
        borderRadius: BorderRadius.circular(12),
        clipBehavior: Clip.antiAlias,
        child: ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          leading: Container(
            width: 46,
            height: 46,
            decoration: BoxDecoration(
              color: style.color.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: style.color.withValues(alpha: 0.35)),
            ),
            child: Icon(style.icon, color: style.color, size: 22),
          ),
          title: Text(
            entry.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: c.textPrimary,
              fontSize: 14,
              fontWeight: FontWeight.w600,
            ),
          ),
          subtitle: Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(
              '${entry.category.label}  ·  ${_formatBytes(entry.sizeBytes)}'
              '${entry.source == VaultSource.incognitoDownload ? '  ·  Incognito' : ''}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: c.textMuted, fontSize: 11.5),
            ),
          ),
          trailing: _selecting
              ? Checkbox(
                  value: selected,
                  onChanged: (_) => _toggleSelected(entry.id),
                  activeColor: accent,
                )
              : PopupMenuButton<String>(
                  icon: Icon(
                    Icons.more_vert_rounded,
                    color: c.textSubtle,
                    size: 20,
                  ),
                  color: c.popupBg,
                  onSelected: (opt) {
                    if (opt == 'open') {
                      unawaited(_openEntry(entry));
                    } else if (opt == 'restore') {
                      unawaited(_confirmRestore([entry]));
                    } else if (opt == 'delete') {
                      unawaited(_confirmRemove([entry]));
                    } else if (opt == 'details') {
                      unawaited(_showDetails(entry));
                    }
                  },
                  itemBuilder: (_) => [
                    const PopupMenuItem(value: 'open', child: Text('Open')),
                    const PopupMenuItem(value: 'restore', child: Text('Restore')),
                    const PopupMenuItem(
                      value: 'delete',
                      child: Text(
                        'Delete permanently',
                        style: TextStyle(color: Colors.redAccent),
                      ),
                    ),
                    const PopupMenuDivider(),
                    const PopupMenuItem(value: 'details', child: Text('Details')),
                  ],
                ),
          onTap: () {
            if (_selecting) {
              _toggleSelected(entry.id);
            } else {
              unawaited(_openEntry(entry));
            }
          },
          onLongPress: () {
            if (!_ensureUnlocked()) return;
            setState(() {
              if (!_selecting) {
                _selecting = true;
                _selectedIds
                  ..clear()
                  ..add(entry.id);
              } else {
                _selectedIds.add(entry.id);
              }
            });
          },
        ),
      ),
    );
  }

  Widget _buildSelectionBar(MakawColors c) {
    final count = _selectedIds.length;
    return SafeArea(
      top: false,
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
        decoration: BoxDecoration(
          color: c.surface,
          border: Border(top: BorderSide(color: c.border, width: 0.7)),
        ),
        child: Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: count == 0 || _busy
                    ? null
                    : () => unawaited(_confirmRestore(_selectedEntries())),
                icon: const Icon(Icons.restore_rounded, size: 18),
                label: Text(count == 0 ? 'Restore' : 'Restore ($count)'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFFDC2626),
                  foregroundColor: Colors.white,
                ),
                onPressed: count == 0 || _busy
                    ? null
                    : () => unawaited(_confirmRemove(_selectedEntries())),
                icon: const Icon(Icons.delete_outline_rounded, size: 18),
                label: Text(count == 0 ? 'Delete' : 'Delete ($count)'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CategoryStyle {
  const _CategoryStyle(this.icon, this.color);

  final IconData icon;
  final Color color;

  static const _video = _CategoryStyle(
    Icons.play_circle_outline_rounded,
    Color(0xFFF87171),
  );
  static const _photo = _CategoryStyle(
    Icons.photo_library_outlined,
    Color(0xFF38BDF8),
  );
  static const _music = _CategoryStyle(
    Icons.music_note_rounded,
    Color(0xFFF472B6),
  );
  static const _document = _CategoryStyle(
    Icons.description_outlined,
    Color(0xFFFBBF24),
  );
  static const _other = _CategoryStyle(
    Icons.inventory_2_outlined,
    Color(0xFF94A3B8),
  );

  static _CategoryStyle of(VaultCategory category) {
    switch (category) {
      case VaultCategory.video:
        return _video;
      case VaultCategory.photo:
        return _photo;
      case VaultCategory.music:
        return _music;
      case VaultCategory.document:
        return _document;
      case VaultCategory.other:
        return _other;
    }
  }
}

String _formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) {
    return '${(bytes / 1024).toStringAsFixed(1)} KB';
  }
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
  return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
}

String _formatDate(DateTime date) {
  final month = date.month.toString().padLeft(2, '0');
  final day = date.day.toString().padLeft(2, '0');
  final hour = date.hour.toString().padLeft(2, '0');
  final minute = date.minute.toString().padLeft(2, '0');
  return '${date.year}-$month-$day $hour:$minute';
}
