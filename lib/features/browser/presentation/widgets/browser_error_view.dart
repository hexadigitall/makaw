import 'package:flutter/material.dart';
import '../../../../core/theme/makaw_theme.dart';

/// Clean fallback canvas shown in place of the webview on DNS failures,
/// connection drops, or SSL handshake timeouts.
class BrowserErrorView extends StatelessWidget {
  final String failedUrl;
  final String errorMessage;
  final VoidCallback onRetry;

  /// Non-null while an automatic retry is scheduled (e.g.
  /// "Retrying automatically in 15s (attempt 2/5)…").
  final String? autoRetryLabel;
  final VoidCallback? onCancelAutoRetry;

  const BrowserErrorView({
    Key? key,
    required this.failedUrl,
    required this.errorMessage,
    required this.onRetry,
    this.autoRetryLabel,
    this.onCancelAutoRetry,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final c = MakawColors.of(context);
    return Container(
      color: c.bg,
      padding: const EdgeInsets.all(32),
      width: double.infinity,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            width: 72,
            height: 72,
            decoration: BoxDecoration(
              color: c.surface,
              borderRadius: BorderRadius.circular(36),
            ),
            child: Icon(Icons.wifi_off_rounded, size: 36, color: c.textSubtle),
          ),
          const SizedBox(height: 20),
          Text(
            'This site can\u2019t be reached',
            style: TextStyle(color: c.textPrimary, fontSize: 18, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          Text(
            failedUrl,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: c.textMuted, fontSize: 13),
          ),
          const SizedBox(height: 12),
          Text(
            errorMessage.isNotEmpty ? errorMessage : 'Check your network connection or DNS settings.',
            textAlign: TextAlign.center,
            style: TextStyle(color: c.textSubtle, fontSize: 12),
          ),
          if (autoRetryLabel != null) ...[
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: c.surface,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: c.border),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.autorenew_rounded, size: 16, color: c.textMuted),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      autoRetryLabel!,
                      style: TextStyle(color: c.textMuted, fontSize: 12),
                    ),
                  ),
                  if (onCancelAutoRetry != null)
                    TextButton(
                      onPressed: onCancelAutoRetry,
                      child: const Text('Stop'),
                    ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 24),
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: c.accent,
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
            ),
            onPressed: onRetry,
            icon: Icon(Icons.refresh, size: 18, color: c.isDark ? Colors.black : Colors.white),
            label: Text('Try Again', style: TextStyle(color: c.isDark ? Colors.black : Colors.white, fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
  }
}