import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import '../../../../core/theme/makaw_theme.dart';
import '../../data/history_service.dart';
import '../../domain/history_item.dart';

class MakawHistoryPage extends StatefulWidget {
  final void Function(String url) onNavigate;

  const MakawHistoryPage({super.key, required this.onNavigate});

  @override
  State<MakawHistoryPage> createState() => _MakawHistoryPageState();
}

class _MakawHistoryPageState extends State<MakawHistoryPage> {
  List<HistoryItem> _allItems = [];
  bool _isLoading = true;
  String _searchQuery = '';
  final Set<String> _expanded = {};
  final _searchController = TextEditingController();
  final _searchFocus = FocusNode();

  @override
  void initState() {
    super.initState();
    _loadHistory();
  }

  @override
  void dispose() {
    _searchController.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  Future<void> _loadHistory() async {
    setState(() => _isLoading = true);
    try {
      final items = _searchQuery.isEmpty
          ? await HistoryService.getAll()
          : await HistoryService.search(_searchQuery);
      if (mounted) setState(() { _allItems = items; _isLoading = false; });
    } catch (_) {
      if (mounted) setState(() { _allItems = []; _isLoading = false; });
    }
  }

  /// Collapses legacy rows that differ only by tracking params / `www.` into a
  /// single entry per canonical URL, summing visits and keeping the newest hit.
  List<HistoryItem> get _items {
    final byUrl = <String, HistoryItem>{};
    for (final item in _allItems) {
      final key = HistoryService.normalizeUrl(item.url) ?? item.url;
      final existing = byUrl[key];
      if (existing == null) {
        byUrl[key] = HistoryItem(
          url: key,
          title: item.title,
          timestamp: item.timestamp,
          faviconUrl: item.faviconUrl,
          visitCount: item.visitCount,
          visitTimes: _mergedTimes(item.visitTimes, item.timestamp),
        );
        continue;
      }
      byUrl[key] = HistoryItem(
        url: key,
        title: existing.title.isEmpty ? item.title : existing.title,
        timestamp: existing.timestamp > item.timestamp ? existing.timestamp : item.timestamp,
        faviconUrl: existing.faviconUrl ?? item.faviconUrl,
        visitCount: existing.visitCount + item.visitCount,
        visitTimes: _mergedTimes(
          [...existing.visitTimes, ...item.visitTimes],
          existing.timestamp > item.timestamp ? existing.timestamp : item.timestamp,
        ),
      );
    }
    final items = byUrl.values.toList()
      ..sort((a, b) => b.timestamp.compareTo(a.timestamp));
    return items;
  }

  /// Dedupes visit timestamps and returns the newest first, capped at 10.
  List<int> _mergedTimes(List<int> times, int fallback) {
    final seen = <int>{};
    for (final t in times) {
      if (t > 0) seen.add(t);
    }
    if (seen.isEmpty && fallback > 0) seen.add(fallback);
    final sorted = seen.toList()..sort((a, b) => b.compareTo(a));
    return sorted.take(10).toList();
  }

  Map<String, List<HistoryItem>> get _groupedItems {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final yesterday = today.subtract(Duration(days: 1));
    final weekAgo = today.subtract(Duration(days: 7));

    final Map<String, List<HistoryItem>> groups = {};
    for (final item in _items) {
      final itemDate = item.dateTime;
      String label;
      if (!itemDate.isBefore(today)) {
        label = 'Today';
      } else if (!itemDate.isBefore(yesterday)) {
        label = 'Yesterday';
      } else if (!itemDate.isBefore(weekAgo)) {
        label = 'This Week';
      } else {
        label = 'Older';
      }
      groups.putIfAbsent(label, () => []);
      groups[label]!.add(item);
    }
    return groups;
  }

  String _formatTime(int timestamp) {
    final dt = DateTime.fromMillisecondsSinceEpoch(timestamp);
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final itemDate = DateTime(dt.year, dt.month, dt.day);

    final hour = dt.hour > 12 ? dt.hour - 12 : dt.hour == 0 ? 12 : dt.hour;
    final ampm = dt.hour >= 12 ? 'PM' : 'AM';
    final timeStr = '$hour:${dt.minute.toString().padLeft(2, '0')} $ampm';

    if (!itemDate.isBefore(today)) {
      return 'Today, $timeStr';
    } else if (!itemDate.isBefore(today.subtract(Duration(days: 1)))) {
      return 'Yesterday, $timeStr';
    } else {
      final months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
      return '${months[dt.month - 1]} ${dt.day}, $timeStr';
    }
  }

  void _showItemActions(HistoryItem item) {
    showModalBottomSheet(
      context: context,
      backgroundColor: MakawColors.of(context).surface,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(16))),
      builder: (ctx) {
        final c = MakawColors.of(ctx);
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                margin: const EdgeInsets.only(top: 8),
                width: 40, height: 4,
                decoration: BoxDecoration(color: c.borderStrong, borderRadius: BorderRadius.circular(2)),
              ),
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text(item.displayTitle,
                  style: TextStyle(color: c.textPrimary, fontSize: 15, fontWeight: FontWeight.w600),
                  maxLines: 1, overflow: TextOverflow.ellipsis,
                ),
              ),
              _actionTile(Icons.open_in_new, 'Open in New Tab', () {
                Navigator.of(ctx).pop();
                widget.onNavigate(item.url);
              }),
              _actionTile(Icons.content_copy, 'Copy Link', () {
                Clipboard.setData(ClipboardData(text: item.url));
                Navigator.of(ctx).pop();
                final mc = MakawColors.of(context);
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text('Link copied', style: TextStyle(color: mc.textPrimary)),
                    duration: const Duration(seconds: 1),
                    backgroundColor: mc.surfaceHigh,
                  ),
                );
              }),
              _actionTile(Icons.delete_outline, 'Delete', () async {
                Navigator.of(ctx).pop();
                await HistoryService.deleteByUrl(item.url);
                await _loadHistory();
              }, color: const Color(0xFFF87171)),
            ],
          ),
        );
      },
    );
  }

  Widget _actionTile(IconData icon, String label, VoidCallback onTap, {Color? color}) {
    final c = MakawColors.of(context);
    return ListTile(
      leading: Icon(icon, color: color ?? c.textSecondary, size: 22),
      title: Text(label, style: TextStyle(color: color ?? c.textPrimary, fontSize: 14)),
      onTap: onTap,
      dense: true,
    );
  }

  void _showClearBrowsingDataDialog() {
    bool clearHistory = true;
    bool clearCookies = false;
    bool clearCache = false;

    showDialog(
      context: context,
      builder: (ctx) {
        final c = MakawColors.of(ctx);
        return StatefulBuilder(
          builder: (ctx, setDlgState) {
            return AlertDialog(
              backgroundColor: c.surface,
              title: Text('Clear Browsing Data', style: TextStyle(color: c.textPrimary, fontSize: 18)),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _checkboxTile('Browsing history', clearHistory, (v) => setDlgState(() => clearHistory = v ?? false)),
                  _checkboxTile('Cookies and site data', clearCookies, (v) => setDlgState(() => clearCookies = v ?? false)),
                  _checkboxTile('Cached images and files', clearCache, (v) => setDlgState(() => clearCache = v ?? false)),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  child: Text('Cancel', style: TextStyle(color: c.textMuted)),
                ),
                TextButton(
                  onPressed: () async {
                    Navigator.of(ctx).pop();
                    if (clearHistory) {
                      await HistoryService.clearAll();
                      await _loadHistory();
                    }
                    if (clearCookies) {
                      try {
                        final cookieMgr = await _getCookieManager();
                        await cookieMgr?.deleteAllCookies();
                      } catch (_) {}
                    }
                    if (clearCache) {
                      // WebView cache is cleared from the main app
                    }
                    if (mounted) {
                      final mc = MakawColors.of(context);
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text('Browsing data cleared', style: TextStyle(color: mc.textPrimary)),
                          duration: const Duration(seconds: 1),
                          backgroundColor: mc.surfaceHigh,
                        ),
                      );
                    }
                  },
                  child: const Text('Clear', style: TextStyle(color: Color(0xFFF87171))),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Future<dynamic> _getCookieManager() async {
    try {
      final mgr = CookieManager.instance();
      return mgr;
    } catch (_) {
      return null;
    }
  }

  Widget _checkboxTile(String title, bool value, ValueChanged<bool?> onChanged) {
    final c = MakawColors.of(context);
    return CheckboxListTile(
      value: value,
      onChanged: onChanged,
      title: Text(title, style: TextStyle(color: c.textPrimary, fontSize: 14)),
      contentPadding: EdgeInsets.zero,
      controlAffinity: ListTileControlAffinity.leading,
      activeColor: const Color(0xFF00897B),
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
        title: TextField(
          controller: _searchController,
          focusNode: _searchFocus,
          style: TextStyle(color: c.textPrimary, fontSize: 16),
          decoration: InputDecoration(
            hintText: 'Search history',
            hintStyle: TextStyle(color: c.textSubtle, fontSize: 16),
            border: InputBorder.none,
            prefixIcon: Icon(Icons.search, color: c.textSubtle, size: 22),
            prefixIconConstraints: const BoxConstraints(minWidth: 40),
          ),
          onChanged: (v) {
            _searchQuery = v.trim();
            _loadHistory();
          },
        ),
        actions: [
          if (_searchQuery.isNotEmpty)
            IconButton(
              icon: Icon(Icons.close, color: c.textSecondary),
              onPressed: () {
                _searchController.clear();
                _searchQuery = '';
                _loadHistory();
                _searchFocus.unfocus();
              },
            ),
          IconButton(
            icon: const Icon(Icons.delete_sweep, color: Color(0xFFF87171)),
            onPressed: _items.isEmpty ? null : _showClearBrowsingDataDialog,
            tooltip: 'Clear browsing data',
          ),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator(color: Color(0xFF00897B)))
          : _items.isEmpty
              ? _buildEmptyState()
              : _buildGroupedList(),
    );
  }

  Widget _buildEmptyState() {
    final c = MakawColors.of(context);
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.history, size: 64, color: c.textSubtle),
          const SizedBox(height: 16),
          Text(
            _searchQuery.isNotEmpty ? 'No results found' : 'No browsing history',
            style: TextStyle(color: c.textMuted, fontSize: 16),
          ),
          const SizedBox(height: 8),
          Text(
            _searchQuery.isNotEmpty ? 'Try a different search' : 'Visit some websites to see history here',
            style: TextStyle(color: c.textSubtle, fontSize: 13),
          ),
        ],
      ),
    );
  }

  Widget _buildGroupedList() {
    final c = MakawColors.of(context);
    final groups = _groupedItems;
    final sectionOrder = ['Today', 'Yesterday', 'This Week', 'Older'];
    final sections = sectionOrder.where((s) => groups.containsKey(s)).toList();

    return RefreshIndicator(
      onRefresh: _loadHistory,
      color: const Color(0xFF00897B),
      backgroundColor: c.surface,
      child: ListView.builder(
        padding: EdgeInsets.only(bottom: MediaQuery.of(context).padding.bottom + 20),
        itemCount: sections.length,
        itemBuilder: (_, sectionIndex) {
          final section = sections[sectionIndex];
          final items = groups[section]!;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(16, sectionIndex == 0 ? 12 : 20, 16, 8),
                child: Text(
                  section.toUpperCase(),
                  style: const TextStyle(
                    color: Color(0xFF00897B),
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.2,
                  ),
                ),
              ),
              ...items.asMap().entries.map((entry) {
                final item = entry.value;
                return _buildHistoryTile(item);
              }),
            ],
          );
        },
      ),
    );
  }

  Widget _buildHistoryTile(HistoryItem item) {
    final c = MakawColors.of(context);
    final expanded = _expanded.contains(item.url);
    return Dismissible(
      key: ValueKey('history_${item.url}'),
      direction: DismissDirection.endToStart,
      background: Container(
        color: const Color(0xFFF87171).withValues(alpha: 0.85),
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 20),
        child: const Icon(Icons.delete_outline, color: Colors.white, size: 24),
      ),
      onDismissed: (_) async {
        setState(() => _allItems.removeWhere((e) {
          final key = HistoryService.normalizeUrl(e.url) ?? e.url;
          return key == item.url;
        }));
        await HistoryService.deleteByUrl(item.url);
      },
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: () {
            widget.onNavigate(item.url);
            Navigator.of(context).pop();
          },
          onLongPress: () => _showItemActions(item),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: c.surface,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: item.googleFaviconUrl.isNotEmpty
                            ? Image.network(
                                item.googleFaviconUrl,
                                width: 40,
                                height: 40,
                                fit: BoxFit.contain,
                                errorBuilder: (_, __, ___) => const Icon(Icons.language, color: Color(0xFF00897B), size: 22),
                              )
                            : const Icon(Icons.language, color: Color(0xFF00897B), size: 22),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            item.displayTitle,
                            style: TextStyle(color: c.textPrimary, fontSize: 14),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 3),
                          GestureDetector(
                            onTap: () => setState(() {
                              expanded ? _expanded.remove(item.url) : _expanded.add(item.url);
                            }),
                            behavior: HitTestBehavior.opaque,
                            child: Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    '${item.domain} \u00b7 ${_formatTime(item.timestamp)}'
                                    '${item.visitCount > 1 ? ' \u00b7 ${item.visitCount} visits' : ''}',
                                    style: TextStyle(color: c.textSubtle, fontSize: 12),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                Icon(
                                  expanded ? Icons.expand_less : Icons.expand_more,
                                  size: 16,
                                  color: c.textSubtle,
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton(
                      icon: Icon(Icons.more_vert, color: c.textSubtle, size: 18),
                      onPressed: () => _showItemActions(item),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                    ),
                  ],
                ),
                if (expanded)
                  Container(
                    margin: const EdgeInsets.only(left: 52, top: 8),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: c.surface,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          item.url,
                          style: TextStyle(color: c.textMuted, fontSize: 12),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          item.visitCount > 1
                              ? 'Visited ${item.visitCount} times'
                              : 'Visited ${_formatFullTime(item.timestamp)}',
                          style: TextStyle(color: c.textSubtle, fontSize: 12),
                        ),
                        if (item.visitCount > 1) ...[
                          const SizedBox(height: 6),
                          ...item.visitTimes.take(6).map((t) => Padding(
                                padding: const EdgeInsets.only(bottom: 2),
                                child: Row(
                                  children: [
                                    Icon(Icons.schedule,
                                        size: 12, color: c.textSubtle),
                                    const SizedBox(width: 6),
                                    Text(
                                      _formatFullTime(t),
                                      style: TextStyle(
                                          color: c.textMuted, fontSize: 12),
                                    ),
                                  ],
                                ),
                              )),
                        ],
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  String _formatFullTime(int timestamp) {
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    final dt = DateTime.fromMillisecondsSinceEpoch(timestamp);
    final hour = dt.hour > 12 ? dt.hour - 12 : dt.hour == 0 ? 12 : dt.hour;
    final ampm = dt.hour >= 12 ? 'PM' : 'AM';
    return '${months[dt.month - 1]} ${dt.day}, ${dt.year} at '
        '$hour:${dt.minute.toString().padLeft(2, '0')} $ampm';
  }
}
