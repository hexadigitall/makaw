import 'package:flutter/material.dart';

import '../theme/makaw_theme.dart';

/// Uniform modal bottom-sheet presentation for Makaw menus and options.
///
/// Fixes the two failure modes of ad-hoc `showModalBottomSheet` calls:
/// 1. default sheets cap at ~50% height, clipping long menus, and
/// 2. `isScrollControlled` sheets with a plain Column overflow off-screen
///    with no way to reach the bottom actions.
///
/// [builder] receives the DraggableScrollableSheet's own
/// [ScrollController] — pass it to your ListView/SingleChildScrollView so
/// drag-to-expand and scrolling stay in sync. Snap points let users park
/// the sheet at half, three-quarter, or near-full height.
Future<T?> showMakawBottomSheet<T>(
  BuildContext context, {
  required Widget Function(BuildContext context, ScrollController scrollController)
      builder,
  String? title,
  bool showCloseButton = true,
  double initialChildSize = 0.75,
  bool enableDrag = true,
}) {
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    enableDrag: enableDrag,
    backgroundColor: Colors.transparent,
    builder: (ctx) => DraggableScrollableSheet(
      initialChildSize: initialChildSize,
      minChildSize: 0.35,
      maxChildSize: 0.95,
      snap: true,
      snapSizes: const [0.5, 0.75, 0.95],
      expand: false,
      builder: (ctx, scrollController) {
        final colors = MakawColors.of(ctx);
        return Material(
          color: colors.surface,
          borderRadius:
              const BorderRadius.vertical(top: Radius.circular(20)),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Container(
                  width: 38,
                  height: 4,
                  decoration: BoxDecoration(
                    color: colors.borderStrong,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              if (title != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 4, 0),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: colors.textPrimary,
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      if (showCloseButton)
                        IconButton(
                          icon: const Icon(Icons.close_rounded, size: 20),
                          color: colors.textMuted,
                          tooltip: 'Close',
                          onPressed: () => Navigator.of(ctx).pop(),
                        ),
                    ],
                  ),
                ),
              Expanded(
                child: Padding(
                  // Keep form fields reachable when the keyboard opens.
                  padding: EdgeInsets.only(
                    bottom: MediaQuery.of(ctx).viewInsets.bottom,
                  ),
                  child: builder(ctx, scrollController),
                ),
              ),
            ],
          ),
        );
      },
    ),
  );
}
