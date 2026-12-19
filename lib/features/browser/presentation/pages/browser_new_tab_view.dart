import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../../core/brand/makaw_brand.dart';
import '../../../../core/theme/makaw_theme.dart';
import '../../data/models/suggestion_item.dart';
import '../../data/services/browser_search_service.dart';
import '../../data/services/suggestion_engine.dart';
import '../../domain/entities/recent_page_item.dart';
import '../widgets/new_tab_trace.dart';
import '../../../news/data/services/news_feed_service.dart';
import '../../../news/presentation/widgets/discover_news_feed_widget.dart';

/// One editable address field, with idle content, recents or suggestions below.
enum NewTabState { idle, focused, typing }

/// A modern, Chrome-style New Tab view for the Browser ecosystem.
///
/// Self-contained: it manages its own idle/focused/typing transitions and loads
/// recent searches + autocomplete through [BrowserSearchService]. Navigation is
/// delegated to the host via callbacks so the widget never needs to know how
/// tabs are opened or how the hub is switched.
class BrowserNewTabView extends StatefulWidget {
  final VoidCallback onOpenMenu;
  final VoidCallback onShowTabs;
  final VoidCallback onNewTab;

  /// Returns to the Makaw portal home. The NTP is the browser's root screen,
  /// so without this the portal is unreachable from the browser.
  final VoidCallback onGoHome;
  final Function(String queryOrUrl) onNavigate;
  final VoidCallback onOpenBookmarks;
  final VoidCallback? onEditShortcuts;
  final List<RecentPageItem> recentPages;
  final void Function(RecentPageItem page)? onRemoveRecentPage;
  final VoidCallback? onClearRecentPages;
  final List<(String, String)> shortcuts;

  /// Saved-login hosts (local, vault-unlocked only) used for omnibox
  /// completion. Each map has `host` and `username`.
  final List<Map<String, dynamic>> savedLogins;
  final int tabCount;
  final NewsFeedService? newsFeedService;
  final bool autofocus;

  /// Explicit Ctrl+L / Alt+D, not automatic desktop focus.
  final int focusRequest;
  final NewTabTrace? trace;

  /// Desktop has its own tab strip and deliberate keyboard focus policy.
  final bool isDesktop;

  const BrowserNewTabView({
    super.key,
    required this.onOpenMenu,
    required this.onShowTabs,
    required this.onNewTab,
    required this.onGoHome,
    required this.onNavigate,
    required this.onOpenBookmarks,
    this.onEditShortcuts,
    required this.recentPages,
    this.onRemoveRecentPage,
    this.onClearRecentPages,
    required this.shortcuts,
    this.savedLogins = const [],
    required this.tabCount,
    this.newsFeedService,
    this.autofocus = false,
    this.focusRequest = 0,
    this.trace,
    this.isDesktop = false,
  });

  @override
  State<BrowserNewTabView> createState() => _BrowserNewTabViewState();
}

class _BrowserNewTabViewState extends State<BrowserNewTabView>
    with WidgetsBindingObserver {
  NewTabState _state = NewTabState.idle;
  final TextEditingController _controller = TextEditingController();
  final FocusNode _focusNode = FocusNode();

  List<SearchSuggestion> _recentSearches = const [];
  List<SuggestionItem> _suggestions = const [];
  int _webSuggestionsGeneration = 0;
  Timer? _debounce;
  bool _typingLoading = false;
  bool _requestedRecents = false;
  int _shortcutsPageIndex = 0;
  bool _showDeferredFeed = false;
  late final PageController _shortcutsPageController = PageController();

  @override
  void initState() {
    super.initState();
    _focusNode.addListener(_onFocusChanged);
    if (widget.autofocus && !widget.isDesktop) _state = NewTabState.focused;
    if (widget.trace != null) {
      WidgetsBinding.instance.addObserver(this);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (widget.trace != null) {
        widget.trace?.mark(NewTabMark.editableFrame);
        didChangeMetrics();
      }
      if (!_showDeferredFeed && widget.newsFeedService != null) {
        setState(() => _showDeferredFeed = true);
      }
    });
  }

  @override
  void didChangeMetrics() {
    if (mounted && View.of(context).viewInsets.bottom > 0) {
      widget.trace?.mark(NewTabMark.imeInset);
    }
  }

  @override
  void didUpdateWidget(covariant BrowserNewTabView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.focusRequest != oldWidget.focusRequest) {
      _focusNode.requestFocus();
      _controller.selection = TextSelection(
        baseOffset: 0,
        extentOffset: _controller.text.length,
      );
    }
  }

  @override
  void dispose() {
    if (widget.trace != null) WidgetsBinding.instance.removeObserver(this);
    _shortcutsPageController.dispose();
    _debounce?.cancel();
    _focusNode.removeListener(_onFocusChanged);
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _onFocusChanged() {
    if (_focusNode.hasFocus && !_requestedRecents) {
      _requestedRecents = true;
      unawaited(_loadRecentSearches());
    }
    final next =
        _controller.text.isNotEmpty
            ? NewTabState.typing
            : _focusNode.hasFocus
            ? NewTabState.focused
            : NewTabState.idle;
    if (_state != next) setState(() => _state = next);
  }

  Future<void> _loadRecentSearches() async {
    final recents = await BrowserSearchService.getRecentSearches();
    if (!mounted) return;
    setState(() => _recentSearches = recents);
  }

  List<Map<String, dynamic>> _historyMaps() => [
        for (final page in widget.recentPages)
          {
            'url': page.url,
            'title': page.title,
            'time': page.visitedAt.toIso8601String(),
          },
      ];

  List<SuggestionItem> _rankSuggestions(String text, List<String> webSuggestions) {
    return SuggestionEngine.rank(
      query: text,
      history: _historyMaps(),
      shortcuts: widget.shortcuts,
      savedLogins: widget.savedLogins,
      searchSuggestions: webSuggestions,
    );
  }

  String? get _inlineCompletion {
    if (!_focusNode.hasFocus || _state != NewTabState.typing) return null;
    return SuggestionEngine.inlineCompletionFor(_controller.text, _suggestions);
  }

  void _acceptInlineCompletion(String completion) {
    _controller.text = completion;
    _controller.selection = TextSelection.collapsed(offset: completion.length);
    _onTextChanged(completion);
  }

  void _onTextChanged(String value) {
    _debounce?.cancel();
    if (value.isNotEmpty) widget.trace?.mark(NewTabMark.firstEdit);
    final text = value.trim();
    if (text.isEmpty) {
      _webSuggestionsGeneration++;
      setState(() {
        _state = NewTabState.focused;
        _suggestions = const [];
        _typingLoading = false;
      });
      return;
    }
    final generation = ++_webSuggestionsGeneration;
    final isUrl = SuggestionEngine.looksLikeUrl(text);
    setState(() {
      _state = NewTabState.typing;
      _typingLoading = !isUrl;
      _suggestions = _rankSuggestions(text, const []);
    });
    if (isUrl) return;
    _debounce = Timer(
      const Duration(milliseconds: 180),
      () => _fetchSuggestions(text, generation),
    );
  }

  Future<void> _fetchSuggestions(String text, int generation) async {
    final results = await BrowserSearchService.fetchSuggestions(text);
    if (!mounted ||
        _controller.text.trim() != text ||
        generation != _webSuggestionsGeneration) {
      return;
    }
    final web = results
        .map((s) => s.query)
        .where((q) => q.isNotEmpty)
        .take(6)
        .toList();
    setState(() {
      _typingLoading = false;
      _suggestions = _rankSuggestions(text, web);
    });
  }

  void _openSuggestion(SuggestionItem item) {
    if (item.source == SuggestionSource.search) {
      _submit(item.title);
    } else {
      _submit(item.url);
    }
  }

  void _submit([String? override]) {
    var query = (override ?? _controller.text).trim();
    if (query.isEmpty) return;
    if (override == null && !query.contains(' ')) {
      final top = SuggestionEngine.topNavigationSuggestion(_suggestions);
      if (top != null) query = top.url;
    }
    widget.trace?.mark(NewTabMark.submit);
    _debounce?.cancel();
    if (!SuggestionEngine.looksLikeUrl(query)) {
      BrowserSearchService.saveSearch(query);
    }
    setState(() => _state = NewTabState.idle);
    _controller.clear();
    _focusNode.unfocus();
    widget.onNavigate(query);
  }

  void _openArticle(String url) => widget.onNavigate(url);

  void _clearTyping() {
    _controller.clear();
    setState(() {
      _state = NewTabState.focused;
      _suggestions = const [];
      _typingLoading = false;
    });
    _focusNode.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final c = MakawColors.of(context);
    final desktop = widget.isDesktop;
    final idle = _state == NewTabState.idle;
    return ColoredBox(
      color: c.bg,
      child: Material(
        color: Colors.transparent,
        child: SafeArea(
          child: Column(
            children: [
              Container(
                color: c.isDark ? const Color(0xFF0B1120) : c.surface,
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                child: Row(
                  children: [
                    IconButton(
                      tooltip: idle ? MakawBrand.homeLabel : 'Back',
                      icon: Icon(
                        idle ? Icons.home_rounded : Icons.close,
                        color: c.textSecondary,
                      ),
                      onPressed:
                          idle
                              ? widget.onGoHome
                              : _state == NewTabState.typing
                              ? _clearTyping
                              : _exitInput,
                    ),
                    if (idle && !desktop)
                      TextButton(
                        onPressed: widget.onShowTabs,
                        child: Text(
                          widget.tabCount == 0 ? '+' : '${widget.tabCount}',
                        ),
                      ),
                    // Key the direct Row child: the field and IME connection must
                    // survive the tab counter disappearing when focus changes.
                    Expanded(
                      key: const ValueKey('address'),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        decoration: BoxDecoration(
                          color: c.isDark ? c.surface : c.surfaceAlt,
                          borderRadius: BorderRadius.circular(24),
                          border: Border.all(color: c.border),
                        ),
                        child: TextField(
                          key: const ValueKey('nt-omnibox-field'),
                          controller: _controller,
                          focusNode: _focusNode,
                          autofocus: widget.autofocus && !desktop,
                          onChanged: _onTextChanged,
                          onSubmitted: (_) => _submit(),
                          style: TextStyle(
                            color: c.textPrimary,
                            fontSize: 14,
                          ),
                          textInputAction: TextInputAction.go,
                          decoration: InputDecoration(
                            icon: Icon(
                              Icons.search,
                              size: 18,
                              color: c.textMuted,
                            ),
                            hintText: 'Search Google or type a URL',
                            hintStyle: TextStyle(
                              color: c.textMuted,
                              fontSize: 13,
                            ),
                            suffixIcon: _inlineCompletion == null
                                ? null
                                : Tooltip(
                                    message:
                                        'Complete to ${_inlineCompletion!}',
                                    child: InkWell(
                                      borderRadius: BorderRadius.circular(14),
                                      onTap: () => _acceptInlineCompletion(
                                        _inlineCompletion!,
                                      ),
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                          vertical: 6,
                                        ),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            ConstrainedBox(
                                              constraints: const BoxConstraints(
                                                maxWidth: 110,
                                              ),
                                              child: Text(
                                                _inlineCompletion!
                                                    .replaceFirst(
                                                      RegExp(
                                                        r'^https?://(www\.)?',
                                                      ),
                                                      '',
                                                    ),
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  color: c.textMuted,
                                                  fontSize: 12,
                                                ),
                                              ),
                                            ),
                                            const SizedBox(width: 2),
                                            Icon(
                                              Icons.north_east_rounded,
                                              size: 16,
                                              color: c.textMuted,
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                            border: InputBorder.none,
                          ),
                        ),
                      ),
                    ),
                    if (!idle && !desktop)
                      IconButton(
                        tooltip: 'New tab',
                        onPressed: widget.onNewTab,
                        icon: Icon(Icons.add, color: c.textSecondary),
                      ),
                    if (idle || desktop)
                      IconButton(
                        tooltip: 'Menu',
                        onPressed: widget.onOpenMenu,
                        icon: Icon(Icons.more_horiz, color: c.textPrimary),
                      ),
                  ],
                ),
              ),
              Expanded(
                child: switch (_state) {
                  NewTabState.focused => _buildRecentSearchesList(context),
                  NewTabState.typing => _buildSuggestionsList(context),
                  NewTabState.idle => SingleChildScrollView(
                    padding: EdgeInsets.symmetric(
                      horizontal: desktop ? 48 : 20,
                      vertical: desktop ? 16 : 8,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const SizedBox(height: 6),
                        _buildShortcutsGrid(context),
                        if (_showDeferredFeed && widget.newsFeedService != null) ...[
                          const SizedBox(height: 24),
                          _buildDiscoverHeader(context),
                          const SizedBox(height: 14),
                          DiscoverNewsFeedWidget(
                            service: widget.newsFeedService!,
                            onArticleSelected: _openArticle,
                          ),
                        ],
                        const SizedBox(height: 20),
                      ],
                    ),
                  ),
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDiscoverHeader(BuildContext context) {
    final c = MakawColors.of(context);
    return Row(
      children: [
        Container(
          width: 4,
          height: 16,
          decoration: BoxDecoration(
            color: c.accentTeal,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        const SizedBox(width: 10),
        Text(
          'Discover',
          style: TextStyle(
            color: c.textSecondary,
            fontSize: 13,
            fontWeight: FontWeight.w600,
            letterSpacing: 0.3,
          ),
        ),
      ],
    );
  }

  Widget _buildShortcutsGrid(BuildContext context) {
    final allTiles = <Widget>[
      for (final s in widget.shortcuts)
        _ShortcutTile(label: s.$1, url: s.$2, onTap: () => _submit(s.$2)),
      if (widget.onEditShortcuts != null)
        _ShortcutTile.edit(onTap: widget.onEditShortcuts!),
    ];
    if (allTiles.isEmpty) {
      return const SizedBox.shrink();
    }

    // Chunk into blocks of 9 items per view
    final pages = <List<Widget>>[];
    for (var i = 0; i < allTiles.length; i += 9) {
      pages.add(allTiles.sublist(i, math.min(i + 9, allTiles.length)));
    }

    if (pages.length <= 1) {
      return Wrap(spacing: 18, runSpacing: 14, children: pages[0]);
    }

    final isLandscape =
        MediaQuery.of(context).orientation == Orientation.landscape;
    final gridHeight = isLandscape ? 190.0 : 280.0;
    final safePageIndex = _shortcutsPageIndex.clamp(0, pages.length - 1);

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          height: gridHeight,
          child: PageView.builder(
            controller: _shortcutsPageController,
            itemCount: pages.length,
            onPageChanged: (idx) => setState(() => _shortcutsPageIndex = idx),
            itemBuilder: (ctx, pageIdx) {
              return Align(
                alignment: Alignment.topCenter,
                child: Wrap(
                  spacing: 18,
                  runSpacing: 14,
                  children: pages[pageIdx],
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 8),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: List.generate(
            pages.length,
            (idx) => AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              margin: const EdgeInsets.symmetric(horizontal: 3),
              width: safePageIndex == idx ? 16 : 6,
              height: 6,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(3),
                color:
                    safePageIndex == idx
                        ? MakawColors.of(context).accentTeal
                        : MakawColors.of(context).border,
              ),
            ),
          ),
        ),
      ],
    );
  }

  void _exitInput() {
    _webSuggestionsGeneration++;
    _debounce?.cancel();
    _controller.clear();
    setState(() {
      _state = NewTabState.idle;
      _suggestions = const [];
      _typingLoading = false;
    });
    _focusNode.unfocus();
  }

  Widget _buildRecentSearchesList(BuildContext context) {
    final c = MakawColors.of(context);
    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 12),
          Text(
            'Recent Searches',
            style: TextStyle(
              color: c.textMuted,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 8),
          if (_recentSearches.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Text(
                'Your recent searches will show up here.',
                style: TextStyle(
                  color: c.textSubtle,
                  fontSize: 13,
                ),
              ),
            )
          else
            ..._recentSearches.map(
              (r) => ListTile(
                leading: Icon(
                  Icons.history,
                  color: c.textMuted,
                  size: 20,
                ),
                title: Text(
                  r.query,
                  style: TextStyle(color: c.textPrimary, fontSize: 14),
                ),
                trailing: Icon(
                  Icons.north_west,
                  color: c.textSubtle,
                  size: 18,
                ),
                onTap: () => _submit(r.query),
              ),
            ),
          const SizedBox(height: 8),
        ],
      ),
    );
  }

  Widget _buildSuggestionsList(BuildContext context) {
    final c = MakawColors.of(context);
    final results = _suggestions;
    final query = _controller.text.trim();
    return ListView(
      children: [
        if (results.isEmpty && _typingLoading)
          Padding(
            padding: const EdgeInsets.all(24),
            child: Center(
              child: SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(
                  strokeWidth: 2.4,
                  color: c.textSubtle,
                ),
              ),
            ),
          )
        else if (results.isEmpty && query.isNotEmpty)
          ListTile(
            dense: true,
            leading: Icon(Icons.search, color: c.textMuted, size: 20),
            title: Text(
              'Search Google for "$query"',
              style: TextStyle(color: c.textPrimary, fontSize: 14),
            ),
            subtitle: Text(
              'Google Search',
              style: TextStyle(color: c.textSubtle, fontSize: 11),
            ),
            onTap: () => _submit(query),
          )
        else ...[
          if (_typingLoading)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
              child: LinearProgressIndicator(
                minHeight: 1.5,
                color: c.accentTeal,
                backgroundColor: c.border,
              ),
            ),
          ...results.map((s) => _buildSuggestionTile(context, s, c)),
        ],
      ],
    );
  }

  Widget _buildSuggestionTile(
    BuildContext context,
    SuggestionItem item,
    MakawColors c,
  ) {
    final icon = item.source == SuggestionSource.search
        ? Icons.search
        : item.source == SuggestionSource.navigate
            ? Icons.north_east_rounded
            : item.source == SuggestionSource.bookmark
                ? Icons.bookmark_outline_rounded
                : item.source == SuggestionSource.credential
                    ? Icons.key_rounded
                    : item.source == SuggestionSource.openTab
                        ? Icons.tab_rounded
                        : Icons.history_rounded;
    return ListTile(
      dense: true,
      leading: Icon(icon, color: c.textMuted, size: 20),
      title: Text(
        item.displayTitle,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(color: c.textPrimary, fontSize: 14),
      ),
      subtitle: Text(
        item.displaySubtitle,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(color: c.textSubtle, fontSize: 11),
      ),
      trailing: Icon(Icons.north_west, color: c.textSubtle, size: 16),
      onTap: () => _openSuggestion(item),
    );
  }
}

class _ShortcutTile extends StatelessWidget {
  final String? label;
  final String? url;
  final VoidCallback onTap;
  final bool isEdit;

  const _ShortcutTile({
    required this.label,
    required this.url,
    required this.onTap,
  }) : isEdit = false;

  const _ShortcutTile.edit({required this.onTap})
    : label = null,
      url = null,
      isEdit = true;

  @override
  Widget build(BuildContext context) {
    final c = MakawColors.of(context);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: SizedBox(
        width: 84,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 56,
              height: 56,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: c.isDark ? const Color(0xFF243247) : c.surface,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: c.border),
              ),
              child:
                  isEdit
                      ? Icon(
                        Icons.edit_outlined,
                        color: c.accent,
                        size: 22,
                      )
                      : _SiteIcon(url: url!, label: label!),
            ),
            const SizedBox(height: 10),
            Text(
              isEdit ? 'Edit' : (label ?? ''),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: c.textSecondary, fontSize: 11),
            ),
          ],
        ),
      ),
    );
  }
}

/// Favicon with smooth fallback: fetches the real high-res site favicon/thumbnail
/// from Google's favicon service, falling back to a colored initial-letter circle.
class _SiteIcon extends StatelessWidget {
  final String url;
  final String label;

  const _SiteIcon({required this.url, required this.label});

  @override
  Widget build(BuildContext context) {
    final uri = Uri.tryParse(url.startsWith('http') ? url : 'https://$url');
    final host = uri?.host.isNotEmpty == true ? uri!.host : label;
    final displayHost = host.toUpperCase();
    final letter =
        displayHost.isNotEmpty
            ? displayHost[0]
            : (label.isNotEmpty ? label[0].toUpperCase() : '?');
    final palette = [
      const Color(0xFF00635D),
      const Color(0xFF1E5B87),
      const Color(0xFF5C2B86),
      const Color(0xFF7A4E00),
      const Color(0xFF6B5B00),
      const Color(0xFF00703C),
      const Color(0xFF90140F),
      const Color(0xFF6B1F54),
      const Color(0xFF0062A3),
    ];
    final color = palette[displayHost.hashCode.abs() % palette.length];

    Widget fallbackLetter() {
      return Container(
        width: 36,
        height: 36,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        child: Text(
          letter,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 16,
            fontWeight: FontWeight.w700,
          ),
        ),
      );
    }

    if (host.isEmpty) return fallbackLetter();

    final targetUrl = url.startsWith('http') ? url : 'https://$url';
    final faviconUrl =
        'https://www.google.com/s2/favicons?sz=128&domain_url=${Uri.encodeComponent(targetUrl)}';

    return Container(
      width: 36,
      height: 36,
      alignment: Alignment.center,
      decoration: const BoxDecoration(
        color: Color(0x1AFFFFFF),
        shape: BoxShape.circle,
      ),
      child: ClipOval(
        child: Image.network(
          faviconUrl,
          width: 26,
          height: 26,
          fit: BoxFit.contain,
          errorBuilder: (_, __, ___) => fallbackLetter(),
          loadingBuilder: (context, child, progress) {
            if (progress == null) return child;
            return fallbackLetter();
          },
        ),
      ),
    );
  }
}
