/// Pure policy for browser auto-reload: when a main-frame load fails for a
/// transient network reason (or the server answers 502/503/504), Makaw
/// keeps retrying with exponential backoff so a site that comes back is
/// picked up without the user babysitting the Retry button. Deterministic
/// failures (HTTP 4xx, rendered error pages, user navigation away) never
/// enter the retry loop. Zero Flutter UI dependencies.
class BrowserAutoReloadPolicy {
  BrowserAutoReloadPolicy._();

  /// Backoff schedule per attempt (1-based attempt index).
  static const List<Duration> delays = [
    Duration(seconds: 2),
    Duration(seconds: 5),
    Duration(seconds: 15),
    Duration(seconds: 30),
    Duration(seconds: 60),
  ];

  static const int maxAttempts = 5;

  static Duration? delayForAttempt(int attempt) {
    if (attempt < 1 || attempt > maxAttempts) return null;
    return delays[attempt - 1];
  }

  /// HTTP statuses worth retrying: the origin is temporarily unavailable
  /// and may recover. Other statuses mean the server responded
  /// definitively — reloading would just fail identically.
  static bool isRetryableHttpStatus(int status) =>
      status == 502 || status == 503 || status == 504;

  /// True for transient connectivity failures reported by the WebView
  /// (DNS, connection drops, timeouts, empty responses). Certificate,
  /// policy and rendering errors are deliberately excluded.
  static bool isRetryableLoadError(String type, String description) {
    final hay = '${type.toLowerCase()} ${description.toLowerCase()}';
    const needles = [
      'internet_disconnected',
      'name_not_resolved',
      'timed_out',
      'timeout',
      'connection',
      'network',
      'address_unreachable',
      'empty_response',
      'host_lookup',
      'failed_to_connect',
    ];
    return needles.any(hay.contains);
  }
}
