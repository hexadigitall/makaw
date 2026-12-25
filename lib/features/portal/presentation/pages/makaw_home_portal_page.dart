import 'package:flutter/material.dart';
import '../../../../core/brand/makaw_brand.dart';
import '../../../../core/theme/makaw_theme.dart';
import '../../../../core/widgets/responsive.dart';
import '../../../../core/widgets/adaptive_container.dart';
import '../../domain/launcher_item.dart';
import '../../domain/home_activity.dart';
import '../../domain/home_quick_actions.dart';

/// The Makaw Home dashboard.
///
/// Home only surfaces real state: the top bar holds search + AI, then come
/// "Continue" and "Recent" lists built from actual app activity. When there is
/// nothing to show a section is omitted instead of rendering an empty card.
class MakawHomePortalPage extends StatelessWidget {
  final Function(String route) onNavigate;
  final void Function(String ecosystemId) onOpenEcosystem;
  final VoidCallback onOpenQrScanner;
  final VoidCallback onToggleIncognito;
  final VoidCallback? onOpenPrivateFolder;
  final VoidCallback onOpenAiAssistant;
  final VoidCallback onOpenSearch;
  final VoidCallback onNewTab;
  final List<HomeActivityItem> continueItems;
  final List<HomeActivityItem> recentItems;
  final VoidCallback? onClearContinue;
  final VoidCallback? onClearRecent;
  final void Function(HomeActivityItem item)? onDismissItem;
  final List<HomeQuickActionId>? quickActionIds;
  final ValueChanged<List<HomeQuickActionId>>? onQuickActionsChanged;
  final Widget? recentActivity;
  final Widget? playerWidget;
  final Widget? workspaceBar;

  const MakawHomePortalPage({
    Key? key,
    required this.onNavigate,
    required this.onOpenEcosystem,
    required this.onOpenQrScanner,
    required this.onToggleIncognito,
    this.onOpenPrivateFolder,
    required this.onOpenAiAssistant,
    required this.onOpenSearch,
    required this.onNewTab,
    this.continueItems = const [],
    this.recentItems = const [],
    this.onClearContinue,
    this.onClearRecent,
    this.onDismissItem,
    this.quickActionIds,
    this.onQuickActionsChanged,
    this.recentActivity,
    this.playerWidget,
    this.workspaceBar,
  }) : super(key: key);

  static _PortalPalette _paletteOf(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return isDark ? _PortalPalette.dark : _PortalPalette.light;
  }

  @override
  Widget build(BuildContext context) {
    final palette = _paletteOf(context);
    final bottomPad = MediaQuery.of(context).padding.bottom;
    return Scaffold(
      backgroundColor: palette.bg,
      body: SafeArea(
        bottom: false,
        child: AdaptiveContainer(
          child: SingleChildScrollView(
            physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
            padding: EdgeInsets.fromLTRB(
              Responsive.isMobile(context) ? 16 : 32,
              Responsive.isMobile(context) ? 12 : 24,
              Responsive.isMobile(context) ? 16 : 32,
              (Responsive.isMobile(context) ? 16 : 24) + bottomPad,
            ),
            child: Responsive.isDesktop(context)
                ? _buildDesktopLayout(context, palette)
                : _buildMobileLayout(context, palette),
          ),
        ),
      ),
    );
  }

  // ─── Top bar: identity + search + AI ──────────────────────────────────────
  Widget _buildTopBar(BuildContext context, _PortalPalette palette) {
    final isDesktop = Responsive.isDesktop(context);
    return Row(
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: Image.asset(
            'assets/makaw_logo_28.png',
            width: isDesktop ? 30 : 26,
            height: isDesktop ? 30 : 26,
            errorBuilder: (_, __, ___) => const SizedBox.shrink(),
          ),
        ),
        const SizedBox(width: 10),
        Text(
          'Makaw',
          style: TextStyle(
            fontFamily: 'Outfit',
            fontSize: isDesktop ? 24 : 20,
            fontWeight: FontWeight.bold,
            color: palette.textPrimary,
            letterSpacing: -0.3,
          ),
        ),
        const SizedBox(width: 16),
        Expanded(child: _buildUniversalSearchBar(context, palette)),
        const SizedBox(width: 8),
        _TopBarAction(
          icon: Icons.auto_awesome,
          tooltip: 'AI Assistant',
          gradient: true,
          onTap: onOpenAiAssistant,
        ),
        const SizedBox(width: 4),
        _TopBarAction(
          icon: Icons.settings_outlined,
          tooltip: 'Settings',
          onTap: () => onNavigate('settings'),
        ),
      ],
    );
  }

  Widget _buildUniversalSearchBar(BuildContext context, _PortalPalette palette) {
    return Material(
      color: palette.surface,
      borderRadius: BorderRadius.circular(24),
      child: InkWell(
        onTap: onOpenSearch,
        borderRadius: BorderRadius.circular(24),
        child: Container(
          height: Responsive.isDesktop(context) ? 44 : 40,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: palette.border),
          ),
          child: Row(
            children: [
              Icon(Icons.search, color: palette.textMuted, size: 18),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Search tools, files, and folders',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: palette.textSubtle, fontSize: 13),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ─── Desktop / tablet layout ──────────────────────────────────────────────
  Widget _buildDesktopLayout(BuildContext context, _PortalPalette palette) {
    final isWide = Responsive.isDesktop(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 4),
        _buildTopBar(context, palette),
        const SizedBox(height: 20),
        Text(
          'Browse · Build · Create — one workspace for the entire Makaw ecosystem.',
          style: TextStyle(color: palette.textMuted, fontSize: 13),
        ),
        const SizedBox(height: 22),
        if (continueItems.isNotEmpty) ...[
          _buildContinueSection(context, horizontal: true),
          const SizedBox(height: 20),
        ],
        if (playerWidget != null) ...[
          playerWidget!,
          const SizedBox(height: 20),
        ],
        _buildQuickActions(context),
        const SizedBox(height: 20),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              flex: 5,
              child: _buildLauncherHub(context, palette, desktopColumns: isWide ? 4 : 3),
            ),
            const SizedBox(width: 20),
            Expanded(
              flex: 3,
              child: recentItems.isNotEmpty
                  ? _buildRecentSection(context, palette)
                  : const SizedBox.shrink(),
            ),
          ],
        ),
        const SizedBox(height: 24),
      ],
    );
  }

  // ─── Mobile layout ────────────────────────────────────────────────────────
  Widget _buildMobileLayout(BuildContext context, _PortalPalette palette) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildTopBar(context, palette),
        const SizedBox(height: 18),
        if (continueItems.isNotEmpty) ...[
          _buildContinueSection(context),
          const SizedBox(height: 18),
        ],
        if (playerWidget != null) ...[
          playerWidget!,
          const SizedBox(height: 18),
        ],
        _buildQuickActions(context),
        const SizedBox(height: 16),
        _buildLauncherHub(context, palette),
        if (recentItems.isNotEmpty) ...[
          const SizedBox(height: 16),
          _buildRecentSection(context, palette),
        ],
        if (workspaceBar != null) ...[
          const SizedBox(height: 16),
          workspaceBar!,
        ],
        const SizedBox(height: 16),
      ],
    );
  }

  // ─── Continue ─────────────────────────────────────────────────────────────
  Widget _buildContinueSection(BuildContext context, {bool horizontal = false}) {
    final items = continueItems.take(horizontal ? 3 : 2).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _SectionHeader(
          title: 'Continue',
          icon: Icons.play_circle_outline,
          onClear: onClearContinue,
        ),
        const SizedBox(height: 10),
        if (horizontal)
          Row(
            children: [
              for (var i = 0; i < items.length; i++) ...[
                if (i > 0) const SizedBox(width: 12),
                Expanded(
                  child: _ActivityTile(
                    item: items[i],
                    elevated: true,
                    onDismiss: items[i].onDismiss ?? (onDismissItem != null ? () => onDismissItem!(items[i]) : null),
                  ),
                ),
              ],
            ],
          )
        else
          Column(
            children: [
              for (var i = 0; i < items.length; i++) ...[
                if (i > 0) const SizedBox(height: 8),
                _ActivityTile(
                  item: items[i],
                  elevated: true,
                  onDismiss: items[i].onDismiss ?? (onDismissItem != null ? () => onDismissItem!(items[i]) : null),
                ),
              ],
            ],
          ),
      ],
    );
  }

  // ─── Quick actions ────────────────────────────────────────────────────────
  Widget _buildQuickActions(BuildContext context) {
    final palette = _paletteOf(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final ids = (quickActionIds != null && quickActionIds!.length >= HomeQuickActionsStore.minPinned)
        ? quickActionIds!.take(HomeQuickActionsStore.maxPinned).toList()
        : HomeQuickActionsStore.defaultIds;
    final actions = ids.map((id) => _resolveQuickAction(id, isDark)).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (onQuickActionsChanged != null) ...[
          Row(
            children: [
              Text(
                'Quick Actions',
                style: TextStyle(
                  color: palette.textMuted,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const Spacer(),
              InkWell(
                onTap: () => _showCustomizeQuickActionsSheet(context, ids),
                borderRadius: BorderRadius.circular(10),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.tune_rounded, size: 13, color: palette.textMuted),
                      const SizedBox(width: 4),
                      Text(
                        'Customize',
                        style: TextStyle(
                          color: palette.textMuted,
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
        ],
        Row(
          children: [
            for (var i = 0; i < actions.length; i++) ...[
              if (i > 0) const SizedBox(width: 10),
              Expanded(child: _QuickActionButton(action: actions[i])),
            ],
          ],
        ),
      ],
    );
  }

  _QuickAction _resolveQuickAction(HomeQuickActionId id, bool isDark) {
    final spec = HomeQuickActionsStore.catalog[id]!;
    final VoidCallback handler = switch (id) {
      HomeQuickActionId.newTab => onNewTab,
      HomeQuickActionId.search => onOpenSearch,
      HomeQuickActionId.music => () => onNavigate('music'),
      HomeQuickActionId.video => () => onNavigate('player'),
      HomeQuickActionId.files => () => onNavigate('files'),
      HomeQuickActionId.media => () => onNavigate('media'),
      HomeQuickActionId.iris => () => onNavigate('iris'),
      HomeQuickActionId.documents => () => onNavigate('documents'),
      HomeQuickActionId.ai => onOpenAiAssistant,
      HomeQuickActionId.downloads => () => onNavigate('downloads'),
      HomeQuickActionId.studio => () => onOpenEcosystem('code_studio'),
      HomeQuickActionId.terminal => () => onOpenEcosystem('terminal'),
      HomeQuickActionId.incognito => onToggleIncognito,
    };
    return _QuickAction(spec.label, spec.icon, spec.colorFor(isDark), handler);
  }

  void _showCustomizeQuickActionsSheet(BuildContext context, List<HomeQuickActionId> currentIds) {
    final callback = onQuickActionsChanged;
    if (callback == null) return;
    final c = MakawColors.of(context);
    var draft = List<HomeQuickActionId>.from(currentIds);

    showModalBottomSheet<void>(
      context: context,
      backgroundColor: c.popupBg,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final isDark = Theme.of(ctx).brightness == Brightness.dark;
          final available = HomeQuickActionId.values.where((id) => !draft.contains(id)).toList();

          return DraggableScrollableSheet(
            initialChildSize: 0.72,
            maxChildSize: 0.9,
            minChildSize: 0.45,
            expand: false,
            builder: (_, sc) => Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 36,
                      height: 4,
                      decoration: BoxDecoration(color: c.borderStrong, borderRadius: BorderRadius.circular(2)),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Customize Quick Actions',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: c.textPrimary, fontSize: 16, fontWeight: FontWeight.w700),
                        ),
                      ),
                      TextButton(
                        onPressed: () {
                          setSheetState(() {
                            draft = List<HomeQuickActionId>.from(HomeQuickActionsStore.defaultIds);
                          });
                        },
                        child: const Text('Reset'),
                      ),
                      FilledButton(
                        onPressed: () {
                          callback(draft);
                          Navigator.of(ctx).pop();
                        },
                        child: const Text('Done'),
                      ),
                    ],
                  ),
                  Text(
                    'Pin ${HomeQuickActionsStore.minPinned} to ${HomeQuickActionsStore.maxPinned} actions on ${MakawBrand.homeLabel} (${draft.length}/${HomeQuickActionsStore.maxPinned} pinned).',
                    style: TextStyle(color: c.textMuted, fontSize: 12),
                  ),
                  const SizedBox(height: 12),
                  Expanded(
                    child: ListView(
                      controller: sc,
                      children: [
                        Text('Pinned order', style: TextStyle(color: c.textSecondary, fontSize: 12, fontWeight: FontWeight.w700)),
                        const SizedBox(height: 6),
                        for (var i = 0; i < draft.length; i++) ...[
                          Builder(
                            builder: (_) {
                              final id = draft[i];
                              final spec = HomeQuickActionsStore.catalog[id]!;
                              final canRemove = draft.length > HomeQuickActionsStore.minPinned;
                              return ListTile(
                                dense: true,
                                contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                                leading: Icon(spec.icon, color: spec.colorFor(isDark), size: 20),
                                title: Text(spec.label, style: TextStyle(color: c.textPrimary, fontSize: 14, fontWeight: FontWeight.w600)),
                                subtitle: Text(spec.description, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: c.textMuted, fontSize: 11.5)),
                                trailing: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    IconButton(
                                      tooltip: 'Move up',
                                      icon: const Icon(Icons.keyboard_arrow_up_rounded, size: 20),
                                      onPressed: i > 0
                                          ? () => setSheetState(() {
                                                final item = draft.removeAt(i);
                                                draft.insert(i - 1, item);
                                              })
                                          : null,
                                    ),
                                    IconButton(
                                      tooltip: 'Move down',
                                      icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 20),
                                      onPressed: i < draft.length - 1
                                          ? () => setSheetState(() {
                                                final item = draft.removeAt(i);
                                                draft.insert(i + 1, item);
                                              })
                                          : null,
                                    ),
                                    IconButton(
                                      tooltip: 'Unpin',
                                      icon: Icon(Icons.remove_circle_outline_rounded, size: 19, color: canRemove ? Colors.redAccent : c.textSubtle),
                                      onPressed: canRemove ? () => setSheetState(() => draft.removeAt(i)) : null,
                                    ),
                                  ],
                                ),
                              );
                            },
                          ),
                        ],
                        const Divider(height: 20),
                        Text('Available actions', style: TextStyle(color: c.textSecondary, fontSize: 12, fontWeight: FontWeight.w700)),
                        const SizedBox(height: 6),
                        for (final id in available)
                          Builder(
                            builder: (_) {
                              final spec = HomeQuickActionsStore.catalog[id]!;
                              final canAdd = draft.length < HomeQuickActionsStore.maxPinned;
                              return ListTile(
                                dense: true,
                                contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                                leading: Icon(spec.icon, color: spec.colorFor(isDark), size: 20),
                                title: Text(spec.label, style: TextStyle(color: c.textPrimary, fontSize: 14, fontWeight: FontWeight.w500)),
                                subtitle: Text(spec.description, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: c.textMuted, fontSize: 11.5)),
                                trailing: IconButton(
                                  tooltip: canAdd ? 'Pin action' : 'Maximum ${HomeQuickActionsStore.maxPinned} pinned',
                                  icon: Icon(Icons.add_circle_outline_rounded, size: 20, color: canAdd ? c.accent : c.textSubtle),
                                  onPressed: canAdd ? () => setSheetState(() => draft.add(id)) : null,
                                ),
                              );
                            },
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  // ─── Apps (launcher) ──────────────────────────────────────────────────────
  Widget _buildLauncherHub(BuildContext context, _PortalPalette palette, {int? desktopColumns}) {
    final launcherItems = _launcherItems(context);
    final isDesktop = Responsive.isDesktop(context);
    final columns = isDesktop ? (desktopColumns ?? 3) : 4;
    final tileSize = isDesktop ? 56.0 : 46.0;
    final iconSize = isDesktop ? 26.0 : 22.0;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: palette.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _SectionHeader(title: 'Apps', icon: Icons.apps_rounded),
          const SizedBox(height: 12),
          GridView.count(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            crossAxisCount: columns,
            mainAxisSpacing: 14,
            crossAxisSpacing: 10,
            childAspectRatio: isDesktop ? 0.92 : 0.78,
            children: launcherItems
                .map((item) => _buildGridTile(context, palette, item, tileSize, iconSize))
                .toList(),
          ),
        ],
      ),
    );
  }

  List<LauncherItem> _launcherItems(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return [
      LauncherItem(
        title: MakawBrand.studio,
        semanticLabel: MakawBrand.studioLabel,
        icon: Icons.code_rounded,
        accentColor: isDark ? const Color(0xFF818CF8) : const Color(0xFF4F46E5),
        onTap: () => onOpenEcosystem('code_studio'),
      ),
      LauncherItem(
        title: MakawBrand.shell,
        semanticLabel: MakawBrand.shellLabel,
        icon: Icons.terminal_rounded,
        accentColor: isDark ? const Color(0xFF22D3EE) : const Color(0xFF0891B2),
        onTap: () => onOpenEcosystem('terminal'),
      ),
      LauncherItem(
        title: MakawBrand.documents,
        semanticLabel: MakawBrand.documentsLabel,
        icon: Icons.edit_document,
        accentColor: isDark ? const Color(0xFFFBBF24) : const Color(0xFFD97706),
        onTap: () => onOpenEcosystem('documents'),
      ),
      LauncherItem(
        title: MakawBrand.media,
        semanticLabel: MakawBrand.mediaLabel,
        icon: Icons.video_collection_outlined,
        accentColor: isDark ? const Color(0xFFFB7185) : const Color(0xFFDC2626),
        onTap: () => onOpenEcosystem('media'),
      ),
      LauncherItem(
        title: MakawBrand.gallery,
        semanticLabel: MakawBrand.galleryLabel,
        icon: Icons.auto_fix_high_rounded,
        accentColor: isDark ? const Color(0xFF818CF8) : const Color(0xFF4F46E5),
        onTap: () => onNavigate('iris'),
      ),
      LauncherItem(
        title: MakawBrand.browser,
        semanticLabel: MakawBrand.browserLabel,
        icon: Icons.language_rounded,
        accentColor: isDark ? const Color(0xFF00A7C2) : const Color(0xFF0284C7),
        onTap: () => onOpenEcosystem('browser'),
      ),
      LauncherItem(
        title: MakawBrand.files,
        semanticLabel: MakawBrand.filesLabel,
        icon: Icons.folder_outlined,
        accentColor: isDark ? const Color(0xFF34D399) : const Color(0xFF059669),
        onTap: () => onOpenEcosystem('files'),
      ),
      LauncherItem(
        title: MakawBrand.vault,
        semanticLabel: MakawBrand.vaultLabel,
        icon: Icons.lock_rounded,
        accentColor: isDark ? const Color(0xFFA78BFA) : const Color(0xFF7C3AED),
        onTap: onOpenPrivateFolder ?? () => onOpenEcosystem('media'),
      ),
      LauncherItem(
        title: 'History',
        icon: Icons.history_rounded,
        accentColor: isDark ? const Color(0xFF94A3B8) : const Color(0xFF475569),
        onTap: () => onNavigate('history'),
      ),
      LauncherItem(
        title: 'Settings',
        icon: Icons.settings_outlined,
        accentColor: isDark ? const Color(0xFF94A3B8) : const Color(0xFF475569),
        onTap: () => onNavigate('settings'),
      ),
    ];
  }

  Widget _buildGridTile(
    BuildContext context,
    _PortalPalette palette,
    LauncherItem item,
    double tileSize,
    double iconSize,
  ) {
    final label = item.semanticLabel ?? item.title;
    return Semantics(
      button: true,
      label: label,
      child: Tooltip(
        message: label,
        waitDuration: const Duration(milliseconds: 500),
        child: InkWell(
          onTap: item.onTap,
          borderRadius: BorderRadius.circular(14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                width: tileSize,
                height: tileSize,
                decoration: BoxDecoration(
                  color: palette.surfaceHigh,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Icon(item.icon, color: item.accentColor, size: iconSize),
              ),
              const SizedBox(height: 6),
              Flexible(
                child: Text(
                  item.title,
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: palette.textSecondary,
                    fontSize: Responsive.isDesktop(context) ? 12 : 11,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ─── Recent ───────────────────────────────────────────────────────────────
  Widget _buildRecentSection(BuildContext context, _PortalPalette palette) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: palette.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _SectionHeader(
            title: 'Recent',
            icon: Icons.history_rounded,
            onClear: onClearRecent,
          ),
          const SizedBox(height: 8),
          for (final item in recentItems.take(6))
            _ActivityTile(
              item: item,
              onDismiss: item.onDismiss ?? (onDismissItem != null ? () => onDismissItem!(item) : null),
            ),
        ],
      ),
    );
  }
}

class _PortalPalette {
  final Color bg;
  final Color surface;
  final Color surfaceHigh;
  final Color border;
  final Color textPrimary;
  final Color textSecondary;
  final Color textMuted;
  final Color textSubtle;
  final Color chipBg;

  const _PortalPalette({
    required this.bg,
    required this.surface,
    required this.surfaceHigh,
    required this.border,
    required this.textPrimary,
    required this.textSecondary,
    required this.textMuted,
    required this.textSubtle,
    required this.chipBg,
  });

  static final dark = _PortalPalette(
    bg: const Color(0xFF0F172A),
    surface: MakawTheme.darkSurface,
    surfaceHigh: const Color(0xFF334155),
    border: Colors.white.withValues(alpha: 0.06),
    textPrimary: Colors.white,
    textSecondary: const Color(0xFFE2E8F0),
    textMuted: const Color(0xFF94A3B8),
    textSubtle: Colors.white54,
    chipBg: Colors.white.withValues(alpha: 0.08),
  );

  static final light = _PortalPalette(
    bg: MakawTheme.lightBg,
    surface: MakawTheme.lightSurface,
    surfaceHigh: const Color(0xFFE2E8F0),
    border: const Color(0xFFE2E8F0),
    textPrimary: const Color(0xFF0F172A),
    textSecondary: const Color(0xFF1E293B),
    textMuted: const Color(0xFF475569),
    textSubtle: const Color(0xFF64748B),
    chipBg: const Color(0xFFE2E8F0),
  );
}

class _SectionHeader extends StatelessWidget {
  final String title;
  final IconData icon;
  final VoidCallback? onClear;
  const _SectionHeader({required this.title, required this.icon, this.onClear});

  @override
  Widget build(BuildContext context) {
    final palette = MakawHomePortalPage._paletteOf(context);
    return Row(
      children: [
        Icon(icon, size: 15, color: palette.textMuted),
        const SizedBox(width: 6),
        Text(
          title,
          style: TextStyle(
            color: palette.textPrimary,
            fontSize: 13,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.2,
          ),
        ),
        const Spacer(),
        if (onClear != null)
          Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: onClear,
              borderRadius: BorderRadius.circular(10),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.close, size: 12, color: palette.textMuted),
                    const SizedBox(width: 4),
                    Text(
                      'Clear',
                      style: TextStyle(
                        color: palette.textMuted,
                        fontSize: 11,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _ActivityTile extends StatelessWidget {
  final HomeActivityItem item;
  final bool elevated;
  final VoidCallback? onDismiss;
  const _ActivityTile({required this.item, this.elevated = false, this.onDismiss});

  @override
  Widget build(BuildContext context) {
    final palette = MakawHomePortalPage._paletteOf(context);
    final title = item.title.trim().isEmpty ? 'Untitled' : item.title;
    final dismissCallback = onDismiss ?? item.onDismiss;

    final tileContent = Container(
      padding: EdgeInsets.symmetric(
          horizontal: elevated ? 14 : 10, vertical: elevated ? 12 : 9),
      decoration: elevated
          ? BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: palette.border),
            )
          : null,
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: item.accent.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(item.icon, size: 18, color: item.accent),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      color: palette.textPrimary,
                      fontSize: 13,
                      fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 2),
                Text(
                  item.subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: palette.textMuted, fontSize: 11),
                ),
              ],
            ),
          ),
          if (item.onSecondaryAction != null) ...[
            const SizedBox(width: 6),
            Tooltip(
              message: item.secondaryActionLabel ?? 'View details',
              child: InkWell(
                onTap: item.onSecondaryAction,
                borderRadius: BorderRadius.circular(12),
                child: Container(
                  padding: const EdgeInsets.all(5),
                  decoration: BoxDecoration(
                    color: palette.chipBg,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    item.secondaryActionIcon ?? Icons.history_rounded,
                    size: 13,
                    color: palette.textSecondary,
                  ),
                ),
              ),
            ),
          ],
          if (dismissCallback != null) ...[
            const SizedBox(width: 6),
            InkWell(
              onTap: dismissCallback,
              borderRadius: BorderRadius.circular(12),
              child: Container(
                padding: const EdgeInsets.all(5),
                decoration: BoxDecoration(
                  color: palette.chipBg,
                  shape: BoxShape.circle,
                ),
                child: Icon(Icons.close, size: 13, color: palette.textSecondary),
              ),
            ),
          ] else ...[
            Icon(Icons.chevron_right, size: 18, color: palette.textSubtle),
          ],
        ],
      ),
    );

    final card = Material(
      color: elevated ? palette.surface : Colors.transparent,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        onTap: item.onTap,
        borderRadius: BorderRadius.circular(14),
        child: tileContent,
      ),
    );

    if (dismissCallback == null) return card;

    return Dismissible(
      key: ValueKey('home_act_${item.id.isNotEmpty ? item.id : item.title}'),
      direction: DismissDirection.horizontal,
      dismissThresholds: const {
        DismissDirection.startToEnd: 0.15,
        DismissDirection.endToStart: 0.15,
      },
      movementDuration: const Duration(milliseconds: 100),
      resizeDuration: const Duration(milliseconds: 80),
      background: Container(
        alignment: Alignment.centerLeft,
        padding: const EdgeInsets.only(left: 16),
        decoration: BoxDecoration(
          color: Colors.redAccent.withValues(alpha: 0.85),
          borderRadius: BorderRadius.circular(14),
        ),
        child: const Icon(Icons.delete_outline, color: Colors.white, size: 20),
      ),
      secondaryBackground: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 16),
        decoration: BoxDecoration(
          color: Colors.redAccent.withValues(alpha: 0.85),
          borderRadius: BorderRadius.circular(14),
        ),
        child: const Icon(Icons.delete_outline, color: Colors.white, size: 20),
      ),
      onDismissed: (_) => dismissCallback(),
      child: card,
    );
  }
}

class _QuickAction {
  final String label;
  final IconData icon;
  final Color color;
  final VoidCallback onTap;
  const _QuickAction(this.label, this.icon, this.color, this.onTap);
}

class _QuickActionButton extends StatelessWidget {
  final _QuickAction action;
  const _QuickActionButton({required this.action});

  @override
  Widget build(BuildContext context) {
    final palette = MakawHomePortalPage._paletteOf(context);
    return Material(
      color: palette.surface,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        onTap: action.onTap,
        borderRadius: BorderRadius.circular(16),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: palette.border),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(action.icon, size: 20, color: action.color),
              const SizedBox(height: 6),
              Text(
                action.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    color: palette.textSecondary,
                    fontSize: 11,
                    fontWeight: FontWeight.w600),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TopBarAction extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final bool gradient;
  const _TopBarAction({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.gradient = false,
  });

  @override
  Widget build(BuildContext context) {
    final palette = MakawHomePortalPage._paletteOf(context);
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(20),
          child: Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(20),
              color: gradient ? null : palette.surface,
              gradient: gradient
                  ? const LinearGradient(
                      colors: [Color(0xFF3B82F6), Color(0xFF8B5CF6)])
                  : null,
              border: gradient ? null : Border.all(color: palette.border),
            ),
            child: Icon(
              icon,
              size: 19,
              color: gradient ? Colors.white : palette.textPrimary,
            ),
          ),
        ),
      ),
    );
  }
}
