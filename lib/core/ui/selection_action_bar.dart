import 'package:flutter/material.dart';

import '../theme/makaw_theme.dart';

/// One labeled batch action in a [SelectionActionBar]. A null [onTap]
/// renders the action disabled (e.g. Rename with ≠1 selection).
class SelectionAction {
  final String label;
  final IconData icon;
  final VoidCallback? onTap;

  /// Danger actions render in red; [filled] promotes them to a filled
  /// button (used for Delete so it is never missed off-screen).
  final bool danger;
  final bool filled;

  const SelectionAction({
    required this.label,
    required this.icon,
    required this.onTap,
    this.danger = false,
    this.filled = false,
  });
}

/// Shared multi-select action bar for Folio (Documents), Files, and Iris.
///
/// Replaces icon-only overflowing rows (where trailing actions such as
/// Delete were literally off-screen) with a count header plus wrapping
/// labeled action chips that are always fully visible.
class SelectionActionBar extends StatelessWidget {
  final String title;
  final VoidCallback onClose;
  final VoidCallback? onSelectAll;
  final List<SelectionAction> actions;

  const SelectionActionBar({
    super.key,
    required this.title,
    required this.onClose,
    required this.actions,
    this.onSelectAll,
  });

  @override
  Widget build(BuildContext context) {
    final c = MakawColors.of(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 6, 10, 10),
      color: c.surfaceAlt,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              IconButton(
                icon: Icon(Icons.close_rounded, color: c.textPrimary),
                tooltip: 'Close selection',
                onPressed: onClose,
              ),
              Expanded(
                child: Text(
                  title,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: c.textPrimary,
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (onSelectAll != null)
                TextButton.icon(
                  onPressed: onSelectAll,
                  icon: const Icon(Icons.select_all_rounded, size: 18),
                  label: const Text('Select all'),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: actions.map((a) => _chip(context, a)).toList(),
          ),
        ],
      ),
    );
  }

  Widget _chip(BuildContext context, SelectionAction action) {
    final c = MakawColors.of(context);
    final icon = Icon(action.icon, size: 18);
    if (action.danger && action.filled) {
      return FilledButton.icon(
        onPressed: action.onTap,
        icon: icon,
        label: Text(action.label),
        style: FilledButton.styleFrom(
          backgroundColor: Colors.redAccent,
          foregroundColor: Colors.white,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          visualDensity: VisualDensity.compact,
        ),
      );
    }
    final foreground = action.danger ? Colors.redAccent : c.textPrimary;
    return OutlinedButton.icon(
      onPressed: action.onTap,
      icon: icon,
      label: Text(action.label),
      style: OutlinedButton.styleFrom(
        foregroundColor: foreground,
        side: BorderSide(
          color: action.danger ? Colors.redAccent : c.borderStrong,
        ),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        visualDensity: VisualDensity.compact,
      ),
    );
  }
}
