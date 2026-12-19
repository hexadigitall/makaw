import 'package:flutter/material.dart';
import '../../../../core/theme/makaw_theme.dart';
import '../../domain/ecosystem.dart';

/// Desktop-only Root Portal shell.
///
/// A collapsible far-left main menu that starts collapsed to a slim icon rail
/// (with the Makaw logo at the top). The collapse toggle expands it into a
/// labelled drawer; in both states the menu *pushes* the content area to the
/// right rather than overlaying it. Each entry routes directly to a root
/// workspace; there are no intermediate hub screens.
class DesktopPortalShell extends StatefulWidget {
  final Widget child;
  final void Function(String ecosystemId) onOpenEcosystem;
  final void Function() onGoHome;
  final String? excludeEcosystemId;

  const DesktopPortalShell({
    super.key,
    required this.child,
    required this.onOpenEcosystem,
    required this.onGoHome,
    this.excludeEcosystemId,
  });

  @override
  State<DesktopPortalShell> createState() => _DesktopPortalShellState();
}

class _DesktopPortalShellState extends State<DesktopPortalShell> {
  bool _expanded = false;

  static const double _collapsedWidth = 72;
  static const double _expandedWidth = 240;

  List<MakawSystem> get _ecosystems => [
        for (final e in MakawSystem.values)
          if (e.id != widget.excludeEcosystemId) e,
      ];

  void _toggle() => setState(() => _expanded = !_expanded);

  @override
  Widget build(BuildContext context) {
    final c = MakawColors.of(context);
    final width = _expanded ? _expandedWidth : _collapsedWidth;
    // Hosted pages can be pushed onto the Navigator without any Material
    // ancestor, so provide one here for the rail's inked interactions.
    return Material(
      color: Colors.transparent,
      child: Row(
        children: [
          // Collapsible main menu (pushes content, never overlays).
          AnimatedContainer(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOut,
            width: width,
            height: double.infinity,
            color: c.surface,
            child: _expanded ? _buildExpandedMenu(c) : _buildCollapsedMenu(c),
          ),
          VerticalDivider(width: 1, thickness: 1, color: c.border),
          Expanded(child: widget.child),
        ],
      ),
    );
  }

  Widget _buildCollapsedMenu(MakawColors c) {
    return Column(
      children: [
        const SizedBox(height: 8),
        _buildLogoButton(c, iconOnly: true),
        const SizedBox(height: 16),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            children: [
              for (final e in _ecosystems) _buildCollapsedItem(c, e),
            ],
          ),
        ),
        _buildToggleButton(c, expanded: false),
        const SizedBox(height: 12),
      ],
    );
  }

  Widget _buildExpandedMenu(MakawColors c) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 8),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: _buildLogoButton(c, iconOnly: false),
        ),
        const SizedBox(height: 8),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Text(
            'ECOSYSTEMS',
            style: TextStyle(
              color: c.textSubtle,
              fontSize: 11,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.8,
            ),
          ),
        ),
        const SizedBox(height: 8),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            children: [
              for (final e in _ecosystems) _buildExpandedItem(c, e),
            ],
          ),
        ),
        _buildToggleButton(c, expanded: true),
        const SizedBox(height: 12),
      ],
    );
  }

  Widget _buildLogoButton(MakawColors c, {required bool iconOnly}) {
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: widget.onGoHome,
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: iconOnly ? 0 : 8, vertical: 6),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Image.asset('assets/makaw_logo_28.png', width: 32, height: 32, fit: BoxFit.contain),
            if (!iconOnly) ...[
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Makaw',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: 'Outfit',
                    color: c.textPrimary,
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildCollapsedItem(MakawColors c, MakawSystem e) {
    return Tooltip(
      message: e.dualLabel,
      waitDuration: const Duration(milliseconds: 400),
      child: Semantics(
        button: true,
        label: e.dualLabel,
        child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => widget.onOpenEcosystem(e.id),
          child: Container(
            height: 44,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [Icon(e.icon, color: c.textMuted, size: 22)],
            ),
          ),
        ),
        ),
      ),
    );
  }

  Widget _buildExpandedItem(MakawColors c, MakawSystem e) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Semantics(
        button: true,
        label: e.dualLabel,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => widget.onOpenEcosystem(e.id),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                Icon(e.icon, color: c.textMuted, size: 20),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        e.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: c.textSecondary, fontSize: 13.5, fontWeight: FontWeight.w600),
                      ),
                      if (e.alias != e.name)
                        Text(
                          e.alias,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: c.textSubtle, fontSize: 10.5),
                        ),
                    ],
                  ),
                ),
                Icon(Icons.chevron_right, color: c.textSubtle, size: 18),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildToggleButton(MakawColors c, {required bool expanded}) {
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: _toggle,
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(expanded ? Icons.menu_open : Icons.menu, color: c.textSubtle, size: 20),
            if (expanded) ...[
              const SizedBox(width: 8),
              Text('Collapse', style: TextStyle(color: c.textMuted, fontSize: 13)),
            ],
          ],
        ),
      ),
    );
  }
}
