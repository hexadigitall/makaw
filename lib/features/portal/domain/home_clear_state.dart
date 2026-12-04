/// Non-destructive state tracking for Makaw Home's Continue and Recent sections.
///
/// Clearing or dismissing items hides them from Home at a point in time without
/// deleting underlying Browser History, File Recents, Music queues, or Video resume
/// progress. Anything actively opened/played strictly *after* a section clear
/// watermark re-surfaces naturally.
class HomeClearState {
  int continueClearedAtMs;
  int recentClearedAtMs;
  final Set<String> dismissedIds;

  HomeClearState({
    this.continueClearedAtMs = 0,
    this.recentClearedAtMs = 0,
    Set<String>? dismissedIds,
  }) : dismissedIds = dismissedIds ?? <String>{};

  bool isContinueAllowed(String id, int? timestampMs) {
    if (dismissedIds.contains(id)) return false;
    if (continueClearedAtMs > 0) {
      if (timestampMs == null || timestampMs <= continueClearedAtMs) {
        return false;
      }
    }
    return true;
  }

  bool isRecentAllowed(
    String id,
    int? timestampMs, {
    String? linkedContinueId,
  }) {
    if (dismissedIds.contains(id)) return false;
    if (linkedContinueId != null && dismissedIds.contains(linkedContinueId)) {
      return false;
    }
    if (recentClearedAtMs > 0) {
      if (timestampMs == null || timestampMs <= recentClearedAtMs) {
        return false;
      }
    }
    return true;
  }

  void clearContinue({
    required int nowMs,
    Iterable<String> activeVideoPaths = const [],
    bool hasMusic = false,
  }) {
    continueClearedAtMs = nowMs;
    if (hasMusic) {
      dismissedIds.add('music_current');
    }
    for (final path in activeVideoPaths) {
      dismissedIds.add('video_$path');
      dismissedIds.add('video_tile_$path');
    }
  }

  void clearRecent({required int nowMs}) {
    recentClearedAtMs = nowMs;
  }

  void dismissItem(String id) {
    dismissedIds.add(id);
  }

  void markReopened(Iterable<String> ids) {
    for (final id in ids) {
      dismissedIds.remove(id);
    }
  }
}
