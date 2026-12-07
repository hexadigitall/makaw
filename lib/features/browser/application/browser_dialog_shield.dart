import 'browser_navigation_policy.dart';

/// Decision returned by [BrowserDialogShield] when a page opens a JS dialog.
enum DialogShieldDecision {
  allow,
  allowWithSuppressOption,
  suppress,
}

/// Pure-Dart burst and origin-suppression guard for JavaScript dialogs
/// (`alert`, `confirm`, `prompt`, and `beforeunload`) across browser tabs.
class BrowserDialogShield {
  final Duration window;
  final int promptSuppressAfter;
  final int autoSuppressAt;
  final DateTime Function() _now;

  final Map<int, Map<String, List<DateTime>>> _recentByTab = {};
  final Map<int, Set<String>> _suppressedByTab = {};

  BrowserDialogShield({
    this.window = const Duration(seconds: 8),
    this.promptSuppressAfter = 2,
    this.autoSuppressAt = 4,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  /// Normalizes a page URL into a lowercase `scheme://host` origin key.
  static String normalizeOrigin(String url) {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return 'unknown';
    final uri = Uri.tryParse(trimmed);
    if (uri == null || uri.host.isEmpty) return 'unknown';
    final scheme = uri.scheme.isEmpty ? 'https' : uri.scheme.toLowerCase();
    return '$scheme://${uri.host.toLowerCase()}';
  }

  /// Evaluates whether the incoming JS dialog for [tabId] + [url] should run,
  /// offer a "Don't allow more dialogs" checkbox, or be suppressed immediately.
  DialogShieldDecision evaluate({required int tabId, required String url}) {
    final origin = normalizeOrigin(url);
    final suppressed = _suppressedByTab[tabId];
    if (suppressed != null && suppressed.contains(origin)) {
      return DialogShieldDecision.suppress;
    }

    final currentNow = _now();
    final cutoff = currentNow.subtract(window);
    final byOrigin = _recentByTab.putIfAbsent(tabId, () => {});
    final list = byOrigin.putIfAbsent(origin, () => []);
    list.removeWhere((ts) => ts.isBefore(cutoff));
    list.add(currentNow);

    if (list.length >= autoSuppressAt) {
      _suppressedByTab.putIfAbsent(tabId, () => <String>{}).add(origin);
      return DialogShieldDecision.suppress;
    }
    if (list.length >= promptSuppressAfter) {
      return DialogShieldDecision.allowWithSuppressOption;
    }
    return DialogShieldDecision.allow;
  }

  /// Explicitly suppresses subsequent dialogs from [url]'s origin in [tabId].
  void suppressOrigin({required int tabId, required String url}) {
    final origin = normalizeOrigin(url);
    _suppressedByTab.putIfAbsent(tabId, () => <String>{}).add(origin);
  }

  /// Resets recorded burst timestamps and origin suppressions for [tabId]
  /// (for instance when navigating cleanly to a new page).
  void resetTab(int tabId) {
    _recentByTab.remove(tabId);
    _suppressedByTab.remove(tabId);
  }

  /// Releases all tracking state associated with a closed tab.
  void removeTab(int tabId) => resetTab(tabId);

  /// Prevents untrusted / spam pages from trapping Back/close with
  /// `beforeunload` prompts, while letting trusted workspace apps ask.
  static bool shouldAutoAllowBeforeUnload(String url) {
    return !BrowserNavigationPolicy.isTrustedHost(url);
  }
}
