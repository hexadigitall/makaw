import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/features/browser/application/browser_auto_reload_policy.dart';

void main() {
  group('BrowserAutoReloadPolicy', () {
    test('backoff ladder is 2s,5s,15s,30s,60s then stops', () {
      expect(BrowserAutoReloadPolicy.delayForAttempt(1),
          const Duration(seconds: 2));
      expect(BrowserAutoReloadPolicy.delayForAttempt(2),
          const Duration(seconds: 5));
      expect(BrowserAutoReloadPolicy.delayForAttempt(3),
          const Duration(seconds: 15));
      expect(BrowserAutoReloadPolicy.delayForAttempt(4),
          const Duration(seconds: 30));
      expect(BrowserAutoReloadPolicy.delayForAttempt(5),
          const Duration(seconds: 60));
      expect(BrowserAutoReloadPolicy.delayForAttempt(6), isNull);
      expect(BrowserAutoReloadPolicy.delayForAttempt(0), isNull);
    });

    test('only transient HTTP statuses retry', () {
      for (final s in [502, 503, 504]) {
        expect(BrowserAutoReloadPolicy.isRetryableHttpStatus(s), isTrue);
      }
      for (final s in [200, 400, 401, 403, 404, 500]) {
        expect(BrowserAutoReloadPolicy.isRetryableHttpStatus(s), isFalse);
      }
    });

    test('network-class errors retry, others do not', () {
      expect(
        BrowserAutoReloadPolicy.isRetryableLoadError(
          'WebResourceErrorType.internetDisconnected',
          'net::ERR_INTERNET_DISCONNECTED',
        ),
        isTrue,
      );
      expect(
        BrowserAutoReloadPolicy.isRetryableLoadError(
          'WebResourceErrorType.hostLookup',
          'net::ERR_NAME_NOT_RESOLVED',
        ),
        isTrue,
      );
      expect(
        BrowserAutoReloadPolicy.isRetryableLoadError(
          'unknown',
          'net::ERR_TIMED_OUT',
        ),
        isTrue,
      );
      expect(
        BrowserAutoReloadPolicy.isRetryableLoadError(
          'sslHandshake',
          'net::ERR_SSL_PROTOCOL_ERROR',
        ),
        isFalse,
      );
      expect(
        BrowserAutoReloadPolicy.isRetryableLoadError(
          'unknown',
          'net::ERR_ABORTED',
        ),
        isFalse,
      );
    });
  });
}
