import 'package:flutter/material.dart';

import 'makaw_toast.dart';

/// Outcome reported by a trash-restore callback used by
/// [showTrashUndoSnackBar].
class TrashUndoOutcome {
  final String message;
  final bool failed;

  const TrashUndoOutcome(this.message, {this.failed = false});
}

/// Shows the result of a Move-to-Trash batch with a one-tap Undo action that
/// restores the trashed items, or an Open Trash fallback when no trash ids
/// are available. Pages pass their own restore callback so core UI does not
/// depend on feature data services.
void showTrashUndoSnackBar(
  BuildContext context, {
  required String message,
  required List<String> trashIds,
  Future<TrashUndoOutcome> Function(List<String> trashIds)? onUndo,
  VoidCallback? onOpenTrash,
  Duration duration = const Duration(seconds: 6),
}) {
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  messenger.hideCurrentSnackBar();

  if (trashIds.isNotEmpty && onUndo != null) {
    messenger.showSnackBar(
      SnackBar(
        content: Text(message),
        duration: duration,
        behavior: SnackBarBehavior.floating,
        action: SnackBarAction(
          label: 'Undo',
          onPressed: () async {
            final outcome = await onUndo(trashIds);
            if (!context.mounted) return;
            if (outcome.failed) {
              MakawToast.error(context, outcome.message);
            } else {
              MakawToast.success(context, outcome.message);
            }
          },
        ),
      ),
    );
    return;
  }

  if (onOpenTrash != null) {
    messenger.showSnackBar(
      SnackBar(
        content: Text(message),
        duration: duration,
        behavior: SnackBarBehavior.floating,
        action: SnackBarAction(
          label: 'Open Trash',
          onPressed: onOpenTrash,
        ),
      ),
    );
    return;
  }

  messenger.showSnackBar(
    SnackBar(
      content: Text(message),
      duration: duration,
      behavior: SnackBarBehavior.floating,
    ),
  );
}
